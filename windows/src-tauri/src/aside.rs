// The little window beside the island: the words of the walkthrough, low on
// the display it takes place on; the map of the displays that comes up where
// the island has just been put down; the menu of a right click on it — the
// Mac's DragTourCaption, IslandDisplayChip and IslandDisplayMenu, each a window
// of its own there too.
//
// It is not drawn on the island's page because of what the island's window is
// at those moments. During the walkthrough it is a surface a whole display
// wide that the mouse goes through, except over the island; and at rest it is
// exactly the island's own footprint, with no room beside it.
//
// One window at most, and only while there is something in it: a webview built
// off the main thread in the island's WebView2 environment, as the resting
// copies are (replicas.rs has the reasons), and destroyed a second after it has
// faded. Its page (src/aside/) knows no more than it is told: the island's page
// sends what to draw, already in the user's language, and hears which button
// was pressed.
//
// It takes no keyboard. The map and the menu go away on a click anywhere else
// and on Escape, which a window that never has the focus cannot hear: a short
// poll reads both, for as long as one of them is up. A menu of the system's own
// would need its owner in the foreground to be put away at all, which this app
// never is; the ring's menu is drawn for the same reason (src/appRing/menu.ts).

use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Mutex;
use std::time::Duration;

use serde::{Deserialize, Serialize};
use tauri::{
    AppHandle, Emitter, Manager, PhysicalPosition, PhysicalSize, WebviewUrl, WebviewWindowBuilder,
};

use crate::island;
use crate::log;
use crate::monitors::{self, Attached};
use crate::platform;
use crate::replicas::Spot;

/// Every label starts with this, and capabilities/default.json grants IPC by
/// the glob `aside-*`. A number follows, never reused: see `replicas::PREFIX`.
pub const PREFIX: &str = "aside-";

/// The room around what is drawn, for its shadow: `ASIDE_ROOM` in
/// src/aside/room.ts, logical px.
const ROOM: f64 = 24.0;

/// How long its page takes to fade it out (style.css), with a little over, and
/// how much longer the window is kept in case it is wanted again.
const FADE: Duration = Duration::from_millis(400);
const KEEP: Duration = Duration::from_millis(900);

/// How often the map and the menu look for a click elsewhere or Escape.
const LOOK: Duration = Duration::from_millis(30);

/// Where it goes: a rectangle in the logical px of the display named `key`,
/// from that display's own top-left.
#[derive(Deserialize, Clone, PartialEq, Debug)]
pub struct Place {
    pub key: String,
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

/// What its page draws: `AsideShown` in src/core/bridge.ts.
#[derive(Serialize, Clone)]
pub struct Shown {
    kind: String,
    state: serde_json::Value,
    on: bool,
}

/// Where its window goes, worked out from the display it is on.
#[derive(Clone, PartialEq, Debug)]
struct Frame {
    /// Physical px: x, y, width, height.
    at: (i32, i32, u32, u32),
    spot: Spot,
    /// The display's frame in its own logical px: which output, on Wayland.
    output: (i32, i32, i32, i32),
}

struct Aside {
    label: String,
    key: String,
    frame: Frame,
    shown: Shown,
    /// Placed on its display at least once, and drawn by its page: it may be
    /// on screen.
    placed: bool,
    drawn: bool,
    /// Which showing or hiding this is, for what was set going by an earlier one.
    turn: u64,
}

static ASIDE: Mutex<Option<Aside>> = Mutex::new(None);
static SERIAL: AtomicU64 = AtomicU64::new(1);

/// The window for `place` on a display whose frame is `f`, work area at `work`
/// (logical, inside it) and scale `s`.
fn frame_of(place: &Place, f: (f64, f64), work: (f64, f64), s: f64, output: (i32, i32, i32, i32)) -> Frame {
    let (x, y) = (place.x - ROOM, place.y - ROOM);
    let (w, h) = (place.width + 2.0 * ROOM, place.height + 2.0 * ROOM);
    Frame {
        at: (
            (f.0 + x * s).round() as i32,
            (f.1 + y * s).round() as i32,
            (w * s).round().max(1.0) as u32,
            (h * s).round().max(1.0) as u32,
        ),
        spot: Spot::Free { x: x - work.0, y: y - work.1 },
        output,
    }
}

fn frame_on(d: &Attached, place: &Place) -> Frame {
    let f = d.frame();
    let (_, work) = d.layout();
    frame_of(place, (f.x, f.y), (work.x, work.y), d.scale(), island::logical_frame(d))
}

/// Up, at `place`, drawing `state` — or already up, and told what to draw now.
pub fn show(app: &AppHandle, kind: String, place: Place, state: serde_json::Value) {
    let list = monitors::attached(app);
    let Some(display) = list.iter().find(|d| d.key == place.key) else { return };
    let frame = frame_on(display, &place);
    let shown = Shown { kind: kind.clone(), state, on: true };
    let (gone, new, moved, label, turn, up) = {
        let mut slot = ASIDE.lock().unwrap();
        // A Wayland surface belongs to one output for good: another display is
        // another window.
        let gone = match slot.as_ref() {
            Some(a) if a.key != place.key => slot.take().map(|a| a.label),
            _ => None,
        };
        match slot.as_mut() {
            Some(a) => {
                let moved = a.frame != frame;
                let up = !a.shown.on || a.shown.kind != kind;
                a.frame = frame;
                a.shown = shown.clone();
                if up {
                    a.turn += 1;
                }
                (gone, false, moved, a.label.clone(), a.turn, up)
            }
            None => {
                let label = format!("{PREFIX}{}", SERIAL.fetch_add(1, Ordering::Relaxed));
                *slot = Some(Aside {
                    label: label.clone(),
                    key: place.key,
                    frame,
                    shown: shown.clone(),
                    placed: false,
                    drawn: false,
                    turn: 0,
                });
                (gone, true, true, label, 0, true)
            }
        }
    };
    if let Some(old) = gone {
        discard(app, &old);
    }
    if new {
        let handle = app.clone();
        let name = label.clone();
        // Building waits on the main thread, where a command may be running.
        let started = std::thread::Builder::new().name("aside".into()).spawn(move || {
            if !build(&handle, &name) {
                forget(&name);
            } else if is(&name) {
                put(&handle, &name, true);
            } else {
                // Not wanted any more by the time it was there.
                discard(&handle, &name);
            }
        });
        if let Err(err) = started {
            log::line(format!("thread aside failed to start — {err}"));
            forget(&label);
            return;
        }
    } else {
        if moved || up {
            put(app, &label, false);
        }
        let _ = app.emit_to(label.as_str(), "aside-state", &shown);
    }
    if up && kind != "tour" && platform::CURSOR_POLL {
        watch(app, kind, label, turn);
    }
}

/// Fades, and is gone a little after — unless it is wanted again first. Only
/// what is up as `kind`: the map must not take the words away with it.
pub fn hide(app: &AppHandle, kind: &str) {
    let (label, turn, shown) = {
        let mut slot = ASIDE.lock().unwrap();
        let Some(a) = slot.as_mut().filter(|a| a.shown.on && a.shown.kind == kind) else { return };
        a.shown.on = false;
        a.turn += 1;
        (a.label.clone(), a.turn, a.shown.clone())
    };
    let _ = app.emit_to(label.as_str(), "aside-state", &shown);
    let handle = app.clone();
    let _ = std::thread::Builder::new().name("aside-fade".into()).spawn(move || {
        std::thread::sleep(FADE);
        if !still(&label, turn) {
            return;
        }
        if let Some(win) = handle.get_window(&label) {
            let _ = win.hide();
        }
        std::thread::sleep(KEEP);
        let over = {
            let mut slot = ASIDE.lock().unwrap();
            let over = slot.as_ref().is_some_and(|a| a.label == label && a.turn == turn);
            if over {
                *slot = None;
            }
            over
        };
        if over {
            discard(&handle, &label);
        }
    });
}

/// What the page draws first, or None for a page that is not wanted any more.
pub fn boot(label: &str) -> Option<Shown> {
    ASIDE.lock().unwrap().as_ref().filter(|a| a.label == label).map(|a| a.shown.clone())
}

/// The page has drawn it: the window can be seen.
pub fn drawn(app: &AppHandle, label: &str) {
    let may = {
        let mut slot = ASIDE.lock().unwrap();
        let Some(a) = slot.as_mut().filter(|a| a.label == label) else { return };
        a.drawn = true;
        a.placed && a.shown.on
    };
    if may {
        if let Some(win) = app.get_window(label) {
            reveal(&win);
        }
    }
}

/// A button in it: said to the island's page, which is what put it there.
pub fn press(app: &AppHandle, label: &str, kind: &str, name: &str) {
    if is(label) {
        say(app, kind, name);
    }
}

#[derive(Serialize, Clone)]
struct Press<'a> {
    kind: &'a str,
    name: &'a str,
}

fn say(app: &AppHandle, kind: &str, name: &str) {
    let _ = app.emit_to(island::WINDOW_LABEL, "aside-press", Press { kind, name });
}

/// The window while it is on screen, for the watchdog to keep it over the
/// island's surface, which it stands on during the walkthrough.
pub fn windows(app: &AppHandle) -> Vec<tauri::Window> {
    let label = ASIDE
        .lock()
        .unwrap()
        .as_ref()
        .filter(|a| a.placed && a.drawn && a.shown.on)
        .map(|a| a.label.clone());
    label.and_then(|label| app.get_window(&label)).into_iter().collect()
}

/// Whether the menu is up: the island stays on the display it was clicked on,
/// wherever the pointer goes on its way to it (`island::plan_live`).
pub fn menu_up() -> bool {
    ASIDE.lock().unwrap().as_ref().is_some_and(|a| a.shown.on && a.shown.kind == "menu")
}

fn is(label: &str) -> bool {
    ASIDE.lock().unwrap().as_ref().is_some_and(|a| a.label == label)
}

fn still(label: &str, turn: u64) -> bool {
    ASIDE.lock().unwrap().as_ref().is_some_and(|a| a.label == label && a.turn == turn)
}

fn forget(label: &str) {
    let mut slot = ASIDE.lock().unwrap();
    if slot.as_ref().is_some_and(|a| a.label == label) {
        *slot = None;
    }
}

/// Same dance as the settings page: dev builds are served by Vite.
fn page_url(app: &AppHandle) -> WebviewUrl {
    #[cfg(dev)]
    if let Some(mut base) = app.config().build.dev_url.clone() {
        base.set_path("/aside.html");
        return WebviewUrl::External(base);
    }
    let _ = app;
    WebviewUrl::App("aside.html".into())
}

/// Hidden until it has been placed and its page has drawn. Every line of it is
/// a resting copy's, for the same reasons (`replicas::build`).
fn build(app: &AppHandle, label: &str) -> bool {
    let builder = WebviewWindowBuilder::new(app, label, page_url(app))
        .additional_browser_args(crate::BROWSER_ARGS)
        .title("Notchy")
        .inner_size(400.0, 160.0)
        .decorations(false)
        .transparent(true)
        .shadow(false)
        .resizable(cfg!(target_os = "linux"))
        .maximizable(false)
        .minimizable(false)
        .closable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .visible(false)
        .focused(false)
        .focusable(false)
        .disable_drag_drop_handler();
    #[cfg(target_os = "linux")]
    let builder = builder.visible_on_all_workspaces(true);
    match builder.build() {
        Ok(win) => {
            crate::web::keep_hosting(&win);
            win.on_window_event(|event| {
                if let tauri::WindowEvent::CloseRequested { api, .. } = event {
                    api.prevent_close();
                }
            });
            true
        }
        Err(err) => {
            log::line(format!("the window beside the island could not be built — {err}"));
            false
        }
    }
}

/// Puts the window where it goes, on the main thread, and shows it if it may be
/// seen by then (`replicas::place`).
fn put(app: &AppHandle, label: &str, first: bool) {
    let handle = app.clone();
    let name = label.to_string();
    let queued = app.run_on_main_thread(move || {
        let Some(win) = handle.get_window(&name) else { return };
        // What is wanted now, not what was when this was queued.
        let (frame, may) = {
            let mut slot = ASIDE.lock().unwrap();
            let Some(a) = slot.as_mut().filter(|a| a.label == name) else { return };
            // Told to move before it was there: the first placing is the one
            // that makes a surface of it.
            if !first && !a.placed {
                return;
            }
            a.placed = true;
            (a.frame.clone(), a.drawn && a.shown.on)
        };
        if first {
            platform::make_replica_surface(&win, frame.output);
        }
        platform::place_replica(&win, frame.spot);
        let (x, y, w, h) = frame.at;
        let _ = win.set_size(PhysicalSize::new(w, h));
        let _ = win.set_position(PhysicalPosition::new(x, y));
        // Moving across displays can rescale the window: re-assert the size.
        let _ = win.set_size(PhysicalSize::new(w, h));
        if may {
            reveal(&win);
        }
    });
    if let Err(err) = queued {
        log::line(format!("the window beside the island could not be placed — {err}"));
    }
}

fn reveal(win: &tauri::Window) {
    let _ = win.show();
    platform::reassert_above(win);
}

fn discard(app: &AppHandle, label: &str) {
    platform::forget_replica(label);
    if let Some(win) = app.get_webview_window(label) {
        if let Err(err) = win.destroy() {
            log::line(format!("the window beside the island could not be closed — {err}"));
        }
    }
}

/// A click anywhere else, or Escape, puts the menu away, and the map as it
/// would a menu: `IslandDisplayChip.watch`.
fn watch(app: &AppHandle, kind: String, label: String, turn: u64) {
    let app = app.clone();
    let _ = std::thread::Builder::new().name("aside-watch".into()).spawn(move || {
        let mut held = platform::any_button_down();
        loop {
            std::thread::sleep(LOOK);
            let at = {
                let slot = ASIDE.lock().unwrap();
                let Some(a) = slot.as_ref().filter(|a| a.label == label && a.turn == turn) else { return };
                a.frame.at
            };
            let down = platform::any_button_down();
            let pressed = down && !held;
            held = down;
            let elsewhere = pressed && platform::cursor_physical().is_some_and(|p| !covers(at, p));
            if elsewhere || platform::escape_down() {
                say(&app, &kind, "away");
                return;
            }
        }
    });
}

/// Whether `p` is on the window: its margins too, which take the mouse.
fn covers((x, y, w, h): (i32, i32, u32, u32), p: (f64, f64)) -> bool {
    let (x, y) = (x as f64, y as f64);
    p.0 >= x && p.0 < x + w as f64 && p.1 >= y && p.1 < y + h as f64
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(x: f64, y: f64) -> Place {
        Place { key: "A".into(), x, y, width: 560.0, height: 100.0 }
    }

    #[test]
    fn its_window_leaves_room_for_the_shadow_all_round() {
        let f = frame_of(&at(680.0, 900.0), (0.0, 0.0), (0.0, 0.0), 1.0, (0, 0, 1920, 1080));
        assert_eq!(f.at, (656, 876, 608, 148));
        assert_eq!(f.spot, Spot::Free { x: 656.0, y: 876.0 });
    }

    /// On a second display at 150 %, its place is in that display's pixels,
    /// from its corner; Wayland counts from the work area.
    #[test]
    fn it_goes_on_the_display_it_names() {
        let f = frame_of(&at(100.0, 200.0), (1920.0, -40.0), (0.0, 48.0), 1.5, (1280, -27, 1707, 960));
        assert_eq!(f.at, (1920 + 114, -40 + 264, 912, 222));
        assert_eq!(f.spot, Spot::Free { x: 76.0, y: 128.0 });
    }

    #[test]
    fn a_click_on_it_is_not_a_click_elsewhere() {
        let at = (656, 876, 608, 148);
        assert!(covers(at, (656.0, 876.0)));
        assert!(covers(at, (1263.0, 1023.0)));
        assert!(!covers(at, (1264.0, 900.0)));
        assert!(!covers(at, (700.0, 875.0)));
    }

    #[test]
    fn a_label_is_one_the_capability_grants_and_tauri_accepts() {
        let label = format!("{PREFIX}{}", 17);
        assert!(label.starts_with("aside-"));
        assert!(label.chars().all(|c| c.is_ascii_alphanumeric() || "-/:_".contains(c)));
    }
}
