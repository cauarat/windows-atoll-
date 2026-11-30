//! What the ring hears on Linux.
//!
//! Under X11, a passive grab of the middle button, or a side button, on the root window:
//! the one way X lets a program take a click away from the app under the
//! pointer. The press and its release then come here and nowhere else, which
//! is exactly what the ring needs — and unlike a hook that swallows, the
//! server keeps telling the truth about what is held. While the ring has
//! asked for the keyboard, the keyboard is grabbed too, so the app the user
//! was in keeps its focus and gets its keys back the moment the ring closes.
//!
//! One connection, shared: a thread sleeps in `wait_for_event` on it, and the
//! ring's own thread asks it where the pointer is and what windows there are
//! (apps_linux.rs). Nothing runs while nothing is pressed.
//!
//! Under Wayland there is no such grab, and no asking where the pointer is:
//! `x()` answers None there. What opens the ring is the desktop's own global
//! shortcut (portal_linux.rs), its window is a layer surface over the whole
//! output, and that window says where the pointer is and its page which
//! keys were typed — a surface is told both while it is on the screen, and
//! nothing else is.
//! That takes a compositor with layer surfaces (`Way::Desktop`) and a desktop
//! whose portal offers global shortcuts (`available`); where either is
//! missing the ring cannot be opened and Settings keeps its pane away.

use std::sync::atomic::{AtomicBool, AtomicU8, Ordering};
use std::sync::{Mutex, OnceLock};

use x11rb::connection::Connection;
use x11rb::protocol::xproto::{ButtonIndex, ConnectionExt, EventMask, GrabMode, GrabStatus, KeyButMask, ModMask, Window};
use x11rb::protocol::Event;
use x11rb::rust_connection::RustConnection;

use super::controller::{self, Message};
use super::gesture::Source;
use super::navigator::Key;
use super::portal;
use crate::{log, platform};

/// The X server, as the ring knows it.
pub(super) struct X {
    pub conn: RustConnection,
    pub root: Window,
    /// The keyboard's map, read once: the first keycode, how many symbols
    /// each has, and the symbols.
    keymap: (u8, usize, Vec<u32>),
}

static X11: OnceLock<Option<X>> = OnceLock::new();

/// The connection, made the first time it is asked for. None under Wayland,
/// or with no display to reach.
pub(super) fn x() -> Option<&'static X> {
    X11.get_or_init(connect).as_ref()
}

/// How the ring hears on this machine.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Way {
    /// X's grabs.
    X,
    /// The desktop's shortcut and the ring's own page.
    Desktop,
    /// Neither: no ring.
    Nothing,
}

fn way() -> Way {
    if x().is_some() {
        Way::X
    } else if on_wayland() && platform::has_layer_surfaces() {
        Way::Desktop
    } else {
        Way::Nothing
    }
}

/// Whether there is anything to listen with here: X, or under Wayland a
/// desktop whose portal binds shortcuts. Asks the session bus the first
/// time, so it is for a thread that may wait (`ring_available`).
pub fn available() -> bool {
    match way() {
        Way::X => true,
        Way::Desktop => portal::available(),
        Way::Nothing => false,
    }
}

fn on_wayland() -> bool {
    std::env::var("XDG_SESSION_TYPE").map(|t| t == "wayland").unwrap_or(false) || std::env::var_os("WAYLAND_DISPLAY").is_some()
}

fn connect() -> Option<X> {
    // A Wayland session often has an X server too, for old apps, and a grab
    // there hears only those apps' windows: not what the ring needs.
    if on_wayland() {
        return None;
    }
    let (conn, screen) = x11rb::connect(None).ok()?;
    let (root, first, last) = {
        let setup = conn.setup();
        (setup.roots.get(screen)?.root, setup.min_keycode, setup.max_keycode)
    };
    let map = conn.get_keyboard_mapping(first, last.saturating_sub(first).saturating_add(1)).ok()?.reply().ok()?;
    Some(X { conn, root, keymap: (first, map.keysyms_per_keycode as usize, map.keysyms) })
}

/// Starts the thread that hears what the grabs deliver, once.
fn hear() {
    static STARTED: AtomicBool = AtomicBool::new(false);
    if STARTED.swap(true, Ordering::Relaxed) {
        return;
    }
    let spawned = std::thread::Builder::new().name("app-ring-input".into()).spawn(|| {
        let Some(x) = x() else { return };
        loop {
            match x.conn.wait_for_event() {
                Ok(Event::ButtonPress(e)) => button(e.detail, true, e.root_x, e.root_y),
                Ok(Event::ButtonRelease(e)) => button(e.detail, false, e.root_x, e.root_y),
                Ok(Event::KeyPress(e)) => key(x, e.detail, e.state),
                Ok(_) => {}
                Err(err) => {
                    log::line(format!("app ring: the X connection ended — {err}"));
                    break;
                }
            }
        }
    });
    if let Err(err) = spawned {
        log::line(format!("app ring: no input thread — {err}"));
    }
}

// MARK: The buttons

/// X numbers the middle button 2, and the two side buttons 8 and 9: 4 to 7
/// are the wheel.
const MIDDLE: u8 = 2;
const BACK: u8 = 8;
const FORWARD: u8 = 9;

/// What is grabbed now: the middle button, and a side button (0, 1 or 2).
static GRABBED: Mutex<(bool, u8)> = Mutex::new((false, 0));
/// The trigger buttons that are down, by bit: 1 the middle, 2 the side.
static HELD: AtomicU8 = AtomicU8::new(0);

fn side_button(side: u8) -> Option<u8> {
    match side {
        1 => Some(BACK),
        2 => Some(FORWARD),
        _ => None,
    }
}

/// Which mouse buttons open the ring. Neither: nothing is grabbed.
pub fn listen(middle: bool, side: u8) {
    let Some(x) = x() else { return };
    let Ok(mut grabbed) = GRABBED.lock() else { return };
    let mut wanted: Vec<u8> = Vec::new();
    if middle {
        wanted.push(MIDDLE);
    }
    wanted.extend(side_button(side));
    let mut held: Vec<u8> = Vec::new();
    if grabbed.0 {
        held.push(MIDDLE);
    }
    held.extend(side_button(grabbed.1));

    for button in held.iter().filter(|b| !wanted.contains(b)) {
        let _ = x.conn.ungrab_button(ButtonIndex::from(*button), x.root, ModMask::ANY);
    }
    for button in wanted.iter().filter(|b| !held.contains(b)) {
        // Whatever modifiers are down: a ring that only opened with Caps
        // Lock off would be a ring that sometimes does not open.
        let asked = x.conn.grab_button(
            false,
            x.root,
            EventMask::BUTTON_PRESS | EventMask::BUTTON_RELEASE,
            GrabMode::ASYNC,
            GrabMode::ASYNC,
            x11rb::NONE,
            x11rb::NONE,
            ButtonIndex::from(*button),
            ModMask::ANY,
        );
        // Refused when another program already holds the same button.
        if let Some(err) = asked.ok().and_then(|cookie| cookie.check().err()) {
            log::line(format!("app ring: button {button} is somebody else's — {err}"));
        }
    }
    let _ = x.conn.flush();
    *grabbed = (middle, side.min(2));
    HELD.store(0, Ordering::Relaxed);
    if middle || side != 0 {
        hear();
    }
}

fn button(detail: u8, down: bool, x: i16, y: i16) {
    let grabbed = GRABBED.lock().map(|g| *g).unwrap_or((false, 0));
    let (source, bit) = if detail == MIDDLE && grabbed.0 {
        (Source::Middle, 1u8)
    } else if Some(detail) == side_button(grabbed.1) {
        (Source::Side, 2u8)
    } else {
        return;
    };
    if down {
        HELD.fetch_or(bit, Ordering::Relaxed);
    } else {
        HELD.fetch_and(!bit, Ordering::Relaxed);
    }
    controller::send(Message::Trigger { source, down, x: x as f64, y: y as f64, t: controller::now() });
}

/// Whether what a held ring was opened by is still down. Every press and
/// release of a grabbed button comes here, so the record is the truth.
pub fn trigger_down(source: Source) -> bool {
    match source {
        Source::Middle => HELD.load(Ordering::Relaxed) & 1 != 0,
        Source::Side => HELD.load(Ordering::Relaxed) & 2 != 0,
        // Under X the shortcut's release is the plugin's to report; under
        // Wayland the desktop says whether it is still down.
        _ => x().is_some() || portal::held(),
    }
}

/// Where the pointer is: in the screen's pixels under X, and under Wayland
/// in the ring's own, as its page last said.
pub fn cursor() -> Option<(f64, f64)> {
    let Some(x) = x() else { return POINTER.lock().ok().and_then(|p| *p) };
    let pointer = x.conn.query_pointer(x.root).ok()?.reply().ok()?;
    Some((pointer.root_x as f64, pointer.root_y as f64))
}

// MARK: What the ring's own window says, under Wayland

/// Where the pointer was last seen over the ring's window, in its pixels.
static POINTER: Mutex<Option<(f64, f64)>> = Mutex::new(None);

/// Whether the ring's own window is what says where the pointer is, and its
/// page which keys were typed.
pub fn page_says() -> bool {
    way() == Way::Desktop
}

/// The ring's window takes the pointer, or lets it through: a rehearsal on
/// the screen is in nobody's way.
pub fn takes_pointer(takes: bool) {
    if way() != Way::Desktop {
        return;
    }
    let Some(win) = WINDOW.lock().ok().and_then(|w| w.clone()) else { return };
    let target = win.clone();
    let _ = win.run_on_main_thread(move || {
        use tauri::Manager;
        if let Some(window) = target.app_handle().get_window(target.label()) {
            platform::ring_takes_pointer(&window, takes);
        }
    });
}

fn pointer_said(x: f64, y: f64) {
    if let Ok(mut pointer) = POINTER.lock() {
        *pointer = Some((x, y));
    }
}

/// Before the ring's surface is put up again: where the pointer was the last
/// time says nothing of where it is now.
pub fn forget_pointer() {
    if let Ok(mut pointer) = POINTER.lock() {
        *pointer = None;
    }
}

/// Whether the ring's shortcut is the desktop's to bind rather than the
/// plugin's to register.
pub fn desktop_owns_shortcut() -> bool {
    way() == Way::Desktop
}

/// Asks the desktop for the ring's shortcut, or lets go of it. `description`
/// is what the desktop shows the user beside it.
pub fn ask_desktop(accelerator: Option<&str>, description: String) {
    if way() == Way::Desktop {
        portal::want(accelerator.is_some(), accelerator, description);
    }
}

/// How the desktop's shortcut stands: the keys it bound, in its own words,
/// and why it bound none.
pub fn shortcut_standing() -> (Option<String>, Option<String>) {
    if way() != Way::Desktop {
        return (None, None);
    }
    let standing = portal::standing();
    (standing.described, standing.refused)
}

// MARK: The keyboard

/// The ring's window, for what has to be asked of it later.
static WINDOW: Mutex<Option<tauri::WebviewWindow>> = Mutex::new(None);

/// The ring takes the keyboard, or gives it back.
pub fn keys(on: bool) {
    let Some(x) = x() else {
        // Under Wayland the keyboard is the surface's to be given: asked of
        // the compositor, and the page says what was typed.
        let Some(win) = WINDOW.lock().ok().and_then(|w| w.clone()) else { return };
        let target = win.clone();
        let _ = win.run_on_main_thread(move || {
            use tauri::Manager;
            let Some(window) = target.app_handle().get_window(target.label()) else { return };
            platform::ring_takes_keyboard(&window, on);
            if on {
                let _ = target.set_focus();
            }
        });
        return;
    };
    KEYS_WANTED.store(on, Ordering::Relaxed);
    if on {
        hear();
        if let Err(why) = grab_keyboard(x) {
            // Opened by its shortcut, the ring asks while those keys are
            // still down, and they are the shortcut's own grab: the server
            // gives the keyboard to nobody else until they come up. Asked
            // again until then, for as long as the ring still wants it.
            let spawned = std::thread::Builder::new().name("app-ring-keys".into()).spawn(move || {
                let mut why = why;
                for _ in 0..60 {
                    std::thread::sleep(std::time::Duration::from_millis(50));
                    if !KEYS_WANTED.load(Ordering::Relaxed) {
                        return;
                    }
                    match grab_keyboard(x) {
                        Ok(()) => {
                            // Given just as the ring stopped wanting it.
                            if !KEYS_WANTED.load(Ordering::Relaxed) {
                                let _ = x.conn.ungrab_keyboard(x11rb::CURRENT_TIME);
                                let _ = x.conn.flush();
                            }
                            return;
                        }
                        Err(again) => why = again,
                    }
                }
                log::line(format!("app ring: the keyboard was not given — {why}"));
            });
            if let Err(err) = spawned {
                log::line(format!("app ring: the keyboard was not given — {err}"));
            }
        }
    } else {
        let _ = x.conn.ungrab_keyboard(x11rb::CURRENT_TIME);
    }
    let _ = x.conn.flush();
}

/// Whether the ring still wants the keyboard: what a grab that had to wait
/// asks before it takes it.
static KEYS_WANTED: AtomicBool = AtomicBool::new(false);

fn grab_keyboard(x: &X) -> Result<(), String> {
    let cookie = x.conn.grab_keyboard(false, x.root, x11rb::CURRENT_TIME, GrabMode::ASYNC, GrabMode::ASYNC).map_err(|e| e.to_string())?;
    let reply = cookie.reply().map_err(|e| e.to_string())?;
    if reply.status == GrabStatus::SUCCESS {
        let _ = x.conn.flush();
        Ok(())
    } else {
        Err(format!("{:?}", reply.status))
    }
}

// The keys the ring knows by name, as X names them.
const XK_BACKSPACE: u32 = 0xff08;
const XK_TAB: u32 = 0xff09;
const XK_RETURN: u32 = 0xff0d;
const XK_ESCAPE: u32 = 0xff1b;
const XK_LEFT: u32 = 0xff51;
const XK_UP: u32 = 0xff52;
const XK_RIGHT: u32 = 0xff53;
const XK_DOWN: u32 = 0xff54;
const XK_KP_ENTER: u32 = 0xff8d;
const XK_COMMA: u32 = 0x2c;

/// The symbol a key stands for, with or without Shift.
fn keysym(x: &X, code: u8, shifted: bool) -> u32 {
    let (first, per, symbols) = (&x.keymap.0, x.keymap.1, &x.keymap.2);
    if code < *first || per == 0 {
        return 0;
    }
    let at = (code - *first) as usize * per;
    let plain = symbols.get(at).copied().unwrap_or(0);
    let upper = if per > 1 { symbols.get(at + 1).copied().unwrap_or(0) } else { 0 };
    if shifted && upper != 0 {
        upper
    } else {
        plain
    }
}

/// What a symbol types: Latin-1 as itself, anything else X gives by its
/// Unicode number. None for a key that types nothing.
fn typed(symbol: u32) -> Option<char> {
    match symbol {
        0x20..=0x7e | 0xa0..=0xff => char::from_u32(symbol),
        0x0100_0100..=0x0110_ffff => char::from_u32(symbol - 0x0100_0000),
        _ => None,
    }
}

fn key(x: &X, code: u8, state: KeyButMask) {
    let control = state.contains(KeyButMask::CONTROL);
    let other = state.contains(KeyButMask::MOD1) || state.contains(KeyButMask::MOD4);
    // Caps Lock upper-cases letters and nothing else; for telling names
    // apart it is the same as Shift, and names are matched whatever the case.
    let shifted = state.contains(KeyButMask::SHIFT) != state.contains(KeyButMask::LOCK);
    let symbol = keysym(x, code, shifted);
    if control && !other && keysym(x, code, false) == XK_COMMA {
        controller::send(Message::OpenSettings);
        return;
    }
    if control || other {
        return;
    }
    let key = match symbol {
        XK_LEFT => Key::Left,
        XK_RIGHT => Key::Right,
        XK_UP => Key::Up,
        XK_DOWN => Key::Down,
        XK_RETURN | XK_KP_ENTER => Key::Enter,
        XK_ESCAPE => Key::Escape,
        XK_TAB => Key::Tab,
        XK_BACKSPACE => Key::Backspace,
        other => match typed(other) {
            Some(ch) => Key::Text(ch.to_string()),
            None => return,
        },
    };
    controller::send(Message::Key(key));
}

// MARK: The rest of what the controller asks

/// The ring's shortcut is the plugin's to hear; nothing to keep here.
pub fn set_shortcut(_accelerator: Option<&str>) {}

/// The apps that keep their middle click. Not yet: a grab takes the button
/// from every app alike, and handing one press back means grabbing in step
/// with the pointer, which comes with knowing whose window is under it.
pub fn pass_through(_ids: Vec<String>) {}

pub fn beep() {
    if let Some(x) = x() {
        let _ = x.conn.bell(0);
        let _ = x.conn.flush();
    }
}

/// The ring's window as X should treat it: no frame, no place in the window
/// manager's lists, exactly where it is put — a panel or a top bar must not
/// push it aside, since the ring is drawn where the pointer was in that
/// window's own pixels. Asked before the window is first shown.
pub fn prepare(win: &tauri::WebviewWindow) {
    if x().is_none() {
        // Under Wayland: a layer surface over the whole of its output, which
        // has to be decided before it is first shown too.
        if let Ok(mut window) = WINDOW.lock() {
            *window = Some(win.clone());
        }
        let target = win.clone();
        let _ = win.run_on_main_thread(move || {
            use tauri::Manager;
            let Some(window) = target.app_handle().get_window(target.label()) else { return };
            if !platform::make_ring_surface(&window) {
                log::line("app ring: its window could not be made a layer surface");
            }
        });
        // And where the pointer is over it, from the compositor's own mouth.
        platform::watch_ring_pointer(win, |x, y, width, height| {
            pointer_said(x, y);
            controller::send(Message::SurfacePointer { x, y, width, height });
        });
        return;
    }
    let target = win.clone();
    let _ = win.run_on_main_thread(move || {
        use gtk::prelude::*;
        let Ok(window) = target.gtk_window() else { return };
        window.realize();
        if let Some(surface) = window.window() {
            surface.set_override_redirect(true);
        }
    });
}

/// Whether a page that has just loaded draws a ring nobody sees before the
/// first press asks for one (controller.rs `rehearse`): the first ring
/// WebKit draws costs seconds where the second costs a fraction of one.
/// Under X it is drawn off the screen, under Wayland on it and transparent.
pub fn rehearses() -> bool {
    way() != Way::Nothing
}

/// Over everything: a window the manager does not manage is raised by hand.
pub fn above(win: &tauri::WebviewWindow) {
    // A layer surface is above everything by the compositor's own rules.
    if x().is_none() {
        return;
    }
    let target = win.clone();
    let _ = win.run_on_main_thread(move || {
        use gtk::prelude::*;
        if let Some(surface) = target.gtk_window().ok().and_then(|w| w.window()) {
            surface.raise();
        }
    });
}
