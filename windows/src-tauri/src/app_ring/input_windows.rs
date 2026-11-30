//! What the ring hears on Windows.
//!
//! A low-level mouse hook for the trigger — the middle button, a side button —
//! because nothing else can take a click away from the app under the pointer,
//! and a low-level keyboard hook that exists only while the ring has asked
//! for the keyboard. Both live on one thread of their own, which is all a
//! low-level hook needs: a thread with a message loop. It sleeps in
//! `GetMessageW` and is woken by Windows for each event the hooks are for.
//!
//! The mouse hook is installed only while a mouse button is a trigger.
//! Windows offers no mask for it, so every move of the pointer crosses into
//! this thread while it is; `mouse_proc` returns at once for anything that is
//! not a button. The keyboard hook costs nothing while the ring is closed,
//! since it is not there.
//!
//! The one rule that matters is `ButtonGate`'s: a release goes where its
//! press went.

use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU8, Ordering};
use std::sync::{mpsc, Mutex, Once};
use std::time::Duration;

use windows::Win32::Foundation::{LPARAM, LRESULT, WPARAM};
use windows::Win32::System::Diagnostics::Debug::MessageBeep;
use windows::Win32::System::Threading::GetCurrentThreadId;
use windows::Win32::UI::Input::KeyboardAndMouse::{
    GetAsyncKeyState, GetKeyState, GetKeyboardLayout, ToUnicodeEx, VK_BACK, VK_CAPITAL, VK_CONTROL, VK_DOWN,
    VK_ESCAPE, VK_LEFT, VK_LWIN, VK_MENU, VK_OEM_COMMA, VK_RETURN, VK_RIGHT, VK_RWIN, VK_SHIFT, VK_TAB, VK_UP,
};
use windows::Win32::UI::WindowsAndMessaging::{
    CallNextHookEx, GetForegroundWindow, GetMessageW, GetWindowThreadProcessId, PeekMessageW, PostThreadMessageW,
    SetWindowsHookExW, UnhookWindowsHookEx, HC_ACTION, HHOOK, KBDLLHOOKSTRUCT, MB_OK, MSG, MSLLHOOKSTRUCT,
    PM_NOREMOVE, WH_KEYBOARD_LL, WH_MOUSE_LL, WM_APP, WM_KEYDOWN, WM_LBUTTONDOWN, WM_LBUTTONUP, WM_MBUTTONDOWN,
    WM_MBUTTONUP, WM_RBUTTONDOWN, WM_RBUTTONUP, WM_SYSKEYDOWN, WM_USER, WM_XBUTTONDOWN, WM_XBUTTONUP,
};

use super::controller::{self, Message};
use super::gesture::{ButtonGate, Decision, Source};
use super::navigator::Key;
use crate::{log, platform};

/// The system's own "no", which is what the Mac's beep is.
pub fn beep() {
    unsafe {
        let _ = MessageBeep(MB_OK);
    }
}

pub fn cursor() -> Option<(f64, f64)> {
    platform::cursor_physical()
}

/// Nothing has to be found first here: the hooks are always there to install.
pub fn available() -> bool {
    true
}

/// The ring's window needs nothing more than how it is built.
pub fn prepare(_win: &tauri::WebviewWindow) {}

/// The hooks say where the pointer is and which keys were typed: the page
/// has nothing to add (input_linux.rs, under Wayland).
pub fn page_says() -> bool {
    false
}

pub fn forget_pointer() {}

pub fn takes_pointer(_takes: bool) {}

/// The shortcut is the plugin's here, never a desktop's.
pub fn desktop_owns_shortcut() -> bool {
    false
}

pub fn ask_desktop(_accelerator: Option<&str>, _description: String) {}

pub fn shortcut_standing() -> (Option<String>, Option<String>) {
    (None, None)
}

/// Nor a ring drawn ahead of time (controller.rs `rehearse`): its first is on
/// screen in under a tenth of a second as it is.
pub fn rehearses() -> bool {
    false
}

/// Keeps the ring's window over everything, without giving it the foreground.
pub fn above(win: &tauri::WebviewWindow) {
    platform::reassert_above(&win.as_ref().window());
}

// MARK: Which buttons

const MIDDLE: i64 = 1;
const X1: i64 = 2;
const X2: i64 = 3;
const LEFT: i64 = 4;
const RIGHT: i64 = 5;

/// The middle button opens the ring.
static MIDDLE_TRIGGER: AtomicBool = AtomicBool::new(false);
/// The side button that opens the ring: 0 for none, 1 or 2.
static SIDE_TRIGGER: AtomicU8 = AtomicU8::new(0);
static WANT_KEYS: AtomicBool = AtomicBool::new(false);
/// The virtual key of the ring's shortcut, 0 for none or one not known here.
static SHORTCUT_KEY: AtomicU32 = AtomicU32::new(0);
static GATE: Mutex<Option<ButtonGate>> = Mutex::new(None);
/// The other buttons the ring took the press of, by bit.
static TAKEN: AtomicU32 = AtomicU32::new(0);
/// The keys the ring took the press of.
static KEYS_TAKEN: Mutex<Vec<u32>> = Mutex::new(Vec::new());

/// The apps that keep their middle click, by id.
static KEEP_THEIR_CLICK: Mutex<Vec<String>> = Mutex::new(Vec::new());

/// Which apps the trigger is let through to.
pub fn pass_through(ids: Vec<String>) {
    if let Ok(mut kept) = KEEP_THEIR_CLICK.lock() {
        *kept = ids;
    }
}

/// Whether the window under a point belongs to an app that keeps its click.
fn keeps_its_click(x: i32, y: i32) -> bool {
    let Ok(kept) = KEEP_THEIR_CLICK.lock() else { return false };
    if kept.is_empty() {
        return false;
    }
    super::apps::app_under(x, y).is_some_and(|id| kept.contains(&id))
}

/// Which mouse buttons open the ring. Neither: the mouse hook goes away.
pub fn listen(middle: bool, side: u8) {
    MIDDLE_TRIGGER.store(middle, Ordering::Relaxed);
    SIDE_TRIGGER.store(side.min(2), Ordering::Relaxed);
    poke();
}

/// The ring takes the keyboard, or gives it back.
pub fn keys(on: bool) {
    WANT_KEYS.store(on, Ordering::Relaxed);
    poke();
}

/// The ring's shortcut, as it was registered: its last word is the key that
/// is held, which is what "still down" is asked of.
pub fn set_shortcut(accelerator: Option<&str>) {
    let key = accelerator.and_then(|a| a.rsplit('+').next()).map(str::trim).map(virtual_key).unwrap_or(0);
    SHORTCUT_KEY.store(key, Ordering::Relaxed);
}

/// The virtual key an accelerator's last word names, or 0.
fn virtual_key(name: &str) -> u32 {
    let upper = name.to_uppercase();
    match upper.as_str() {
        "SPACE" => 0x20,
        "TAB" => 0x09,
        "ENTER" | "RETURN" => 0x0D,
        "ESCAPE" | "ESC" => 0x1B,
        "BACKSPACE" => 0x08,
        "UP" | "ARROWUP" => 0x26,
        "DOWN" | "ARROWDOWN" => 0x28,
        "LEFT" | "ARROWLEFT" => 0x25,
        "RIGHT" | "ARROWRIGHT" => 0x27,
        _ => {
            let mut chars = upper.chars();
            match (chars.next(), chars.next()) {
                // A letter or a digit is its own code.
                (Some(c), None) if c.is_ascii_alphanumeric() => c as u32,
                // F1 is 0x70, and they run on from there.
                (Some('F'), Some(_)) => upper[1..].parse::<u32>().ok().filter(|n| (1..=24).contains(n)).map_or(0, |n| 0x6F + n),
                _ => 0,
            }
        }
    }
}

/// Whether what a held ring was opened by is still down.
///
/// Asked of the hook's own record, not of Windows. A press the hook swallows
/// never reaches the system's key state, so `GetAsyncKeyState` answers "up"
/// for a button that is being held — the first run on a real desktop turned
/// every held ring into a quick press, thirty milliseconds in, and then
/// ignored the release when it came. The hook sees every press and release
/// of the trigger, swallowed or not, which makes it the one that knows.
///
/// What it cannot know is a release that never reached it at all. Putting
/// the hook back clears the record and closes a held ring (`sync`), and a
/// record left stale is corrected by the next press and release.
pub fn trigger_down(source: Source) -> bool {
    let id = match source {
        Source::Middle => MIDDLE,
        Source::Side => {
            if SIDE_TRIGGER.load(Ordering::Relaxed) == 2 { X2 } else { X1 }
        }
        // The shortcut's key is the system's to swallow, not the hook's, so
        // the system's own state is right about it.
        Source::Shortcut => {
            let key = SHORTCUT_KEY.load(Ordering::Relaxed);
            return key == 0 || unsafe { (GetAsyncKeyState(key as i32) as u16 & 0x8000) != 0 };
        }
        _ => return true,
    };
    match GATE.lock() {
        Ok(guard) => guard.as_ref().is_some_and(|gate| gate.owns(id)),
        Err(_) => true,
    }
}

fn wants_mouse() -> bool {
    MIDDLE_TRIGGER.load(Ordering::Relaxed) || SIDE_TRIGGER.load(Ordering::Relaxed) != 0
}

// MARK: The thread

static THREAD: AtomicU32 = AtomicU32::new(0);
const SYNC: u32 = WM_APP + 0x52;

/// Tells the hooks' thread to match what is wanted now.
fn poke() {
    // Nothing wanted and no thread yet: a ring that is switched off starts none.
    if THREAD.load(Ordering::Relaxed) == 0 && !wants_mouse() && !WANT_KEYS.load(Ordering::Relaxed) {
        return;
    }
    static ONCE: Once = Once::new();
    ONCE.call_once(|| {
        let (ready, is_ready) = mpsc::channel();
        let spawned = std::thread::Builder::new().name("app-ring-input".into()).spawn(move || unsafe {
            let mut msg = MSG::default();
            // Asking once is what gives a thread its queue; posts made before
            // it exists are lost.
            let _ = PeekMessageW(&mut msg, None, WM_USER, WM_USER, PM_NOREMOVE);
            THREAD.store(GetCurrentThreadId(), Ordering::Relaxed);
            let _ = ready.send(());
            let (mut mouse, mut keyboard): (Option<HHOOK>, Option<HHOOK>) = (None, None);
            sync(&mut mouse, &mut keyboard);
            loop {
                let got = GetMessageW(&mut msg, None, 0, 0);
                if got.0 <= 0 {
                    break;
                }
                if msg.message == SYNC {
                    sync(&mut mouse, &mut keyboard);
                }
            }
        });
        if spawned.is_ok() {
            let _ = is_ready.recv_timeout(Duration::from_secs(2));
        }
    });
    let thread = THREAD.load(Ordering::Relaxed);
    if thread != 0 {
        unsafe {
            let _ = PostThreadMessageW(thread, SYNC, WPARAM(0), LPARAM(0));
        }
    }
}

/// On the hooks' thread: installs what is wanted and is not there, removes
/// what is there and no longer wanted.
unsafe fn sync(mouse: &mut Option<HHOOK>, keyboard: &mut Option<HHOOK>) {
    match (wants_mouse(), mouse.is_some()) {
        (true, false) => match SetWindowsHookExW(WH_MOUSE_LL, Some(mouse_proc), None, 0) {
            Ok(hook) => {
                *mouse = Some(hook);
                // A hook put back may have missed a release.
                if let Ok(mut gate) = GATE.lock() {
                    *gate = Some(ButtonGate::default());
                }
                TAKEN.store(0, Ordering::Relaxed);
                controller::send(Message::InputReset);
            }
            Err(err) => log::line(format!("app ring: no mouse hook — {err}")),
        },
        (false, true) => {
            if let Some(hook) = mouse.take() {
                let _ = UnhookWindowsHookEx(hook);
            }
        }
        _ => {}
    }
    match (WANT_KEYS.load(Ordering::Relaxed), keyboard.is_some()) {
        (true, false) => match SetWindowsHookExW(WH_KEYBOARD_LL, Some(key_proc), None, 0) {
            Ok(hook) => *keyboard = Some(hook),
            Err(err) => log::line(format!("app ring: no keyboard hook — {err}")),
        },
        (false, true) => {
            if let Some(hook) = keyboard.take() {
                let _ = UnhookWindowsHookEx(hook);
            }
            if let Ok(mut taken) = KEYS_TAKEN.lock() {
                taken.clear();
            }
        }
        _ => {}
    }
}

// MARK: The mouse

unsafe extern "system" fn mouse_proc(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    if code == HC_ACTION as i32 {
        let message = wparam.0 as u32;
        // Moves and the wheel, which is nearly everything: straight on.
        if matches!(
            message,
            WM_MBUTTONDOWN | WM_MBUTTONUP | WM_XBUTTONDOWN | WM_XBUTTONUP | WM_LBUTTONDOWN | WM_LBUTTONUP
                | WM_RBUTTONDOWN | WM_RBUTTONUP
        ) {
            let info = &*(lparam.0 as *const MSLLHOOKSTRUCT);
            if button(message, info) {
                return LRESULT(1);
            }
        }
    }
    CallNextHookEx(None, code, wparam, lparam)
}

/// One button event. True when the ring takes it from the app underneath.
fn button(message: u32, info: &MSLLHOOKSTRUCT) -> bool {
    let (id, down) = match message {
        WM_MBUTTONDOWN => (MIDDLE, true),
        WM_MBUTTONUP => (MIDDLE, false),
        WM_XBUTTONDOWN | WM_XBUTTONUP => {
            let which = (info.mouseData >> 16) & 0xffff;
            (if which == 2 { X2 } else { X1 }, message == WM_XBUTTONDOWN)
        }
        WM_LBUTTONDOWN => (LEFT, true),
        WM_LBUTTONUP => (LEFT, false),
        WM_RBUTTONDOWN => (RIGHT, true),
        _ => (RIGHT, false),
    };
    let (x, y) = (info.pt.x as f64, info.pt.y as f64);
    let open = controller::is_open();

    let source = match id {
        MIDDLE if MIDDLE_TRIGGER.load(Ordering::Relaxed) => Some(Source::Middle),
        X1 if SIDE_TRIGGER.load(Ordering::Relaxed) == 1 => Some(Source::Side),
        X2 if SIDE_TRIGGER.load(Ordering::Relaxed) == 2 => Some(Source::Side),
        _ => None,
    };
    if let Some(source) = source {
        let Ok(mut guard) = GATE.lock() else { return false };
        let gate = guard.get_or_insert_with(ButtonGate::default);
        // An app the user lets keep its middle click, under the pointer:
        // asked only as the button goes down, and only while the ring is shut.
        let kept = down && !open && keeps_its_click(info.pt.x, info.pt.y);
        let decision = if down { gate.trigger_down(id, open, kept) } else { gate.up(id) };
        return match decision {
            Decision::Pass => false,
            Decision::Swallow { report } => {
                if report {
                    controller::send(Message::Trigger { source, down, x, y, t: controller::now() });
                }
                true
            }
        };
    }

    // Any other button is the ring's only while the ring is open, and its
    // release goes where its press went.
    let bit = 1u32 << id;
    if down {
        // A menu is up: the click is for the ring's window, where the menu
        // is drawn, and the page says what was clicked.
        if !open || controller::menu_open() {
            return false;
        }
        TAKEN.fetch_or(bit, Ordering::Relaxed);
        controller::send(Message::Click { x, y, right: id == RIGHT });
        true
    } else {
        TAKEN.fetch_and(!bit, Ordering::Relaxed) & bit != 0
    }
}

// MARK: The keyboard

unsafe extern "system" fn key_proc(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    if code == HC_ACTION as i32 && WANT_KEYS.load(Ordering::Relaxed) {
        let info = &*(lparam.0 as *const KBDLLHOOKSTRUCT);
        let message = wparam.0 as u32;
        let taken = if message == WM_KEYDOWN || message == WM_SYSKEYDOWN { key_down(info) } else { key_up(info.vkCode) };
        if taken {
            return LRESULT(1);
        }
    }
    CallNextHookEx(None, code, wparam, lparam)
}

fn held(key: windows::Win32::UI::Input::KeyboardAndMouse::VIRTUAL_KEY) -> bool {
    unsafe { (GetAsyncKeyState(key.0 as i32) as u16 & 0x8000) != 0 }
}

/// A key went down while the ring has the keyboard. True when it was the ring's.
fn key_down(info: &KBDLLHOOKSTRUCT) -> bool {
    let vk = info.vkCode;
    let (control, alt) = (held(VK_CONTROL), held(VK_MENU));
    let windows_key = held(VK_LWIN) || held(VK_RWIN);
    // AltGr arrives as Control and Alt together, and types letters — except
    // while the ring's own shortcut is what is being held, whose key repeats
    // for as long as it is and types nothing.
    let alt_gr = control && alt && !held_shortcut(vk);

    let message = if control && !alt && vk == VK_OEM_COMMA.0 as u32 {
        Some(Message::OpenSettings)
    } else if windows_key || ((control || alt) && !alt_gr) {
        // Somebody else's shortcut, or the ring's own being held.
        None
    } else {
        let key = match vk {
            v if v == VK_LEFT.0 as u32 => Some(Key::Left),
            v if v == VK_RIGHT.0 as u32 => Some(Key::Right),
            v if v == VK_UP.0 as u32 => Some(Key::Up),
            v if v == VK_DOWN.0 as u32 => Some(Key::Down),
            v if v == VK_RETURN.0 as u32 => Some(Key::Enter),
            v if v == VK_ESCAPE.0 as u32 => Some(Key::Escape),
            v if v == VK_TAB.0 as u32 => Some(Key::Tab),
            v if v == VK_BACK.0 as u32 => Some(Key::Backspace),
            _ => typed(info, alt_gr).map(Key::Text),
        };
        key.map(Message::Key)
    };
    let Some(message) = message else { return false };
    if let Ok(mut taken) = KEYS_TAKEN.lock() {
        if !taken.contains(&vk) {
            taken.push(vk);
        }
    }
    controller::send(message);
    true
}

/// Whether a key going down is the ring's own shortcut repeating.
fn held_shortcut(vk: u32) -> bool {
    let key = SHORTCUT_KEY.load(Ordering::Relaxed);
    key != 0 && key == vk
}

fn key_up(vk: u32) -> bool {
    let Ok(mut taken) = KEYS_TAKEN.lock() else { return false };
    match taken.iter().position(|k| *k == vk) {
        Some(at) => {
            taken.swap_remove(at);
            true
        }
        None => false,
    }
}

/// What a key types, in the layout of the app that has the keyboard. None
/// for a key that types nothing — a modifier, a function key, a dead key.
fn typed(info: &KBDLLHOOKSTRUCT, alt_gr: bool) -> Option<String> {
    let mut state = [0u8; 256];
    if held(VK_SHIFT) {
        state[VK_SHIFT.0 as usize] = 0x80;
    }
    if unsafe { GetKeyState(VK_CAPITAL.0 as i32) } & 1 != 0 {
        state[VK_CAPITAL.0 as usize] = 1;
    }
    if alt_gr {
        state[VK_CONTROL.0 as usize] = 0x80;
        state[VK_MENU.0 as usize] = 0x80;
    }
    let mut buffer = [0u16; 8];
    let count = unsafe {
        let layout = GetKeyboardLayout(GetWindowThreadProcessId(GetForegroundWindow(), None));
        // Bit 2: leave the keyboard's own state alone, so a dead key the app
        // is in the middle of is not eaten.
        ToUnicodeEx(info.vkCode, info.scanCode, &state, &mut buffer, 0b100, Some(layout))
    };
    if count <= 0 {
        return None;
    }
    let text = String::from_utf16_lossy(&buffer[..count as usize]);
    (!text.is_empty() && text.chars().all(|ch| !ch.is_control())).then_some(text)
}
