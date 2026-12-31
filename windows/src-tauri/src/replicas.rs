// Mochi at rest on the displays the live island is not on — the Mac's
// IslandReplicas (IslandReplica.swift), in "Every display" and in "Custom".
//
// There is exactly one live island: it owns every view, the carry, the drop
// zone and the sounds, and it goes where `displays::plan` sends it. On each of
// the other allowed displays the plan names, a resting copy draws the island
// at rest and nothing more — the shape, a passive Mochi, what the compact bar
// keeps on its right — in a window of its own, exactly the size of the spot
// that display keeps (`anchor::resting_rect`). A click on one brings the live
// island over and opens it there (`claim`), as the Mac's does: the island page
// puts away what it can, then asks `island::move_to` for the display.
//
// The display the live island is on keeps its copy too, hidden, and drawing
// nothing (`Layout::live`). The Mac closes that one and makes another on the
// display the island left, which costs a panel; here it would cost a webview
// started at every crossing of the pointer, and a copy late to appear on the
// display just left.
//
// What a copy costs. Each is a webview, so one exists only while it is wanted:
// built off the main thread — a webview built inside a command comes up blank —
// in the island's own WebView2 environment, with the island's browser
// arguments and no data directory of its own, since a profile of its own would
// be a whole set of Edge processes per copy (whatsapp.rs). Destroyed the moment
// it is not: Notchy off, parked under the welcome, a mode without copies, the
// live island arriving on its display. Its page (src/replica/) draws at twenty
// frames a second at most, and not at all while nothing of it is on screen.
//
// The turn of the year is the exception: every display has it, each where that
// display keeps its island. The live island's page says when it starts and
// what is on it (`set_year`); until it says it is over, every copy has the
// window an open card has, plays the showing in it, and lets every click
// through to what is under it.
//
// They never take the keyboard: built unfocused and unfocusable, never given
// focus, and nothing here answers a focus event — with multiwebview that once
// stormed the foreground between hidden windows (web::keep_hosting).
//
// On Linux each is a layer-shell surface of its own, put on its display's
// output once, before it is first mapped, and anchored the way the island
// anchors itself there (platform::make_replica_surface, place_replica).
// Without layer-shell it is what the island is then: an ordinary
// always-on-top window that refuses focus, placed by coordinates the window
// manager may or may not honour.

use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Condvar, Mutex, Once};

use serde::Serialize;
use tauri::{
    AppHandle, Emitter, Manager, PhysicalPosition, PhysicalSize, WebviewUrl, WebviewWindowBuilder,
};

use crate::island;
use crate::log;
use crate::monitors::{self, Attached, RectPayload};
use crate::platform;
use crate::settings::Settings;

#[path = "replica_place.rs"]
mod place;
pub use place::Spot;

/// Every copy's label starts with this: what capabilities/default.json grants
/// IPC by, as the glob `replica-*`. A number follows, never reused, so a copy
/// built again for a display cannot meet the one still being destroyed.
pub const PREFIX: &str = "replica-";

#[derive(Serialize, Clone, Copy, PartialEq, Debug)]
pub struct SizePayload {
    pub width: f64,
    pub height: f64,
}

/// What a copy's page is told about where it is: `ReplicaLayout` in
/// src/core/replica.ts.
#[derive(Serialize, Clone, PartialEq, Debug)]
#[serde(rename_all = "camelCase")]
pub struct Layout {
    /// The display's key (monitors.rs).
    pub key: String,
    /// The spot that display keeps: its own, or the default every display
    /// starts from (`Settings::position_on`).
    pub position: String,
    /// The display's size, and its work area inside it, in its own logical
    /// px from its own top-left — what the position resolves against.
    pub screen: SizePayload,
    pub work: RectPayload,
    /// The resting island's footprint there, in the same space: the window.
    pub rest: RectPayload,
    /// The window an open card has there, in the same space: the copy's own for
    /// the turn of the year.
    pub panel: RectPayload,
    /// The live island is on this display now: the copy steps aside, its
    /// window hidden, and draws nothing until the island leaves.
    pub live: bool,
}

/// One copy wanted on one display.
#[derive(Clone, PartialEq, Debug)]
struct Want {
    layout: Layout,
    /// The window, physical px: x, y, width, height.
    frame: (i32, i32, u32, u32),
    spot: Spot,
    /// The same for the turn of the year.
    panel: ((i32, i32, u32, u32), Spot),
    /// The display's frame in its own logical px: which output, on Wayland.
    output: (i32, i32, i32, i32),
}

/// One copy that exists, or is being built.
struct Replica {
    label: String,
    want: Want,
    /// Placed on its display at least once: it may be shown.
    placed: bool,
    /// What its page last said: whether it has anything on screen.
    shown: bool,
    /// Its window is the year's, and the mouse goes through it.
    year: bool,
}

struct Registry {
    copies: Vec<Replica>,
    /// The island as the copies draw it, as its page last sent it: for a copy
    /// whose page loads after that.
    resting: Option<serde_json::Value>,
    /// The turn of the year, while it is on: `YearOn` in src/core/replica.ts.
    year: Option<serde_json::Value>,
}

static REGISTRY: Mutex<Registry> =
    Mutex::new(Registry { copies: Vec::new(), resting: None, year: None });

/// Labels are never reused (see `PREFIX`).
static SERIAL: AtomicU64 = AtomicU64::new(1);

/// The worker's doorbell: set by `request`, cleared by the worker as it syncs.
static DIRTY: Mutex<bool> = Mutex::new(false);
static WAKE: Condvar = Condvar::new();
static START: Once = Once::new();

/// What a copy's page boots from: `ReplicaBoot` in src/core/bridge.ts.
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Boot {
    layout: Layout,
    resting: Option<serde_json::Value>,
    year: Option<serde_json::Value>,
    settings: Settings,
    /// Whether Jarvis is on this computer at all — jarvis.rs `allowed`.
    jarvis: bool,
}

/// The copies are to be brought up to date: built, moved or destroyed to match
/// the displays, the settings, the switch and where the live island is now.
///
/// From anywhere, the main thread included: it only rings the worker, which
/// does the rest on a thread of its own — building a webview waits on the main
/// thread, and a command waiting on the worker would never see it finish.
/// Several rings before it wakes are one sync.
pub fn request(app: &AppHandle) {
    START.call_once(|| {
        let handle = app.clone();
        let started =
            std::thread::Builder::new().name("replicas".into()).spawn(move || run(&handle));
        if let Err(err) = started {
            log::line(format!("thread replicas failed to start — {err}"));
        }
    });
    *DIRTY.lock().unwrap() = true;
    WAKE.notify_one();
}

/// The worker: asleep on the condvar, costing nothing, until it is rung.
fn run(app: &AppHandle) {
    loop {
        {
            let mut dirty = DIRTY.lock().unwrap();
            while !*dirty {
                dirty = WAKE.wait(dirty).unwrap();
            }
            *dirty = false;
        }
        sync(app);
    }
}

/// One copy on each display that should have one, at that display's spot,
/// and none anywhere else — the Mac's `IslandReplicas.sync`.
fn sync(app: &AppHandle) {
    let wanted = wanted(app);
    // Decided under the lock, done outside it: building a window waits on the
    // main thread, which may be waiting for this lock in a command.
    let (gone, moved, new) = {
        let mut registry = REGISTRY.lock().unwrap();
        let mut gone = Vec::new();
        registry.copies.retain(|c| {
            let keep = wanted.iter().any(|w| w.layout.key == c.want.layout.key);
            if !keep {
                gone.push(c.label.clone());
            }
            keep
        });
        let mut moved = Vec::new();
        let mut new = Vec::new();
        for want in wanted {
            match registry.copies.iter_mut().find(|c| c.want.layout.key == want.layout.key) {
                Some(copy) => {
                    if copy.want != want {
                        copy.want = want.clone();
                        moved.push((copy.label.clone(), want));
                    }
                }
                None => {
                    let label = format!("{PREFIX}{}", SERIAL.fetch_add(1, Ordering::Relaxed));
                    registry.copies.push(Replica {
                        label: label.clone(),
                        want: want.clone(),
                        placed: false,
                        shown: false,
                        year: false,
                    });
                    new.push((label, want));
                }
            }
        }
        (gone, moved, new)
    };
    for label in gone {
        discard(app, &label);
    }
    for (label, want) in moved {
        place(app, &label, &want, false);
        let _ = app.emit_to(label.as_str(), "replica-layout", &want.layout);
    }
    for (label, want) in new {
        if build(app, &label, &want) {
            log::line(format!("resting copy on {}", want.layout.key));
            place(app, &label, &want, true);
        } else {
            REGISTRY.lock().unwrap().copies.retain(|c| c.label != label);
        }
    }
}

/// The copies the island should have now: one on each display the plan rests
/// one on, and the live island's own, stepped aside — none at all while
/// Notchy is off or parked under the welcome, in a mode without copies, or
/// with nowhere but the live island's display to put one.
fn wanted(app: &AppHandle) -> Vec<Want> {
    let Some(shared) = app.try_state::<crate::Shared>() else { return Vec::new() };
    if !crate::island_live(app) {
        return Vec::new();
    }
    let list = monitors::attached(app);
    let twin = shared.gate.twin();
    // The walkthrough shows one island, and the copy it makes: the displays
    // that have one of their own have theirs back when it ends.
    if shared.gate.alone() {
        return twin
            .and_then(|t| list.iter().find(|d| d.key == t.key).map(|d| want_for(d, t.position, false)))
            .into_iter()
            .collect();
    }
    let Some(plan) = island::plan_now(app, &list) else { return Vec::new() };
    if plan.resting.is_empty() && twin.is_none() {
        return Vec::new();
    }
    let mut on: Vec<(usize, bool)> = plan.resting.iter().map(|&i| (i, false)).collect();
    if !plan.resting.is_empty() {
        on.extend(plan.live.map(|i| (i, true)));
    }
    // Split in two in the hand: the half that stayed is a copy like the others,
    // on the display the island was lifted off.
    if let Some(i) = twin.and_then(|t| list.iter().position(|d| d.key == t.key)) {
        on.retain(|&(k, _)| k != i);
        on.push((i, false));
    }
    let positions: Vec<(usize, bool, String)> = {
        let settings = shared.settings.lock().unwrap();
        on.into_iter()
            .filter(|&(i, _)| i < list.len())
            .map(|(i, live)| (i, live, settings.position_on(&list[i].key)))
            .collect()
    };
    positions.into_iter().map(|(i, live, position)| want_for(&list[i], position, live)).collect()
}

/// A copy on `d`, at `position`: the resting island's footprint there, in the
/// display's logical px for the page and in physical px for the window
/// (replica_place.rs). `live`: the live island is there.
fn want_for(d: &Attached, position: String, live: bool) -> Want {
    let (screen, work) = d.layout();
    let f = d.frame();
    let placed = place::place(&position, screen, work, (f.x, f.y), d.scale());
    Want {
        layout: Layout {
            key: d.key.clone(),
            position,
            screen: SizePayload { width: screen.w, height: screen.h },
            work: work.into(),
            rest: placed.rest.into(),
            panel: placed.panel.into(),
            live,
        },
        frame: placed.frame,
        spot: placed.spot,
        panel: (placed.panel_frame, placed.panel_spot),
        output: island::logical_frame(d),
    }
}

/// Same dance as the settings page: dev builds are served by Vite.
fn page_url(app: &AppHandle) -> WebviewUrl {
    #[cfg(dev)]
    if let Some(mut base) = app.config().build.dev_url.clone() {
        base.set_path("/replica.html");
        return WebviewUrl::External(base);
    }
    let _ = app;
    WebviewUrl::App("replica.html".into())
}

/// A copy's window, hidden until it has been placed and its page has drawn.
/// On the worker's thread, never the main one (see the top of this file).
fn build(app: &AppHandle, label: &str, want: &Want) -> bool {
    let rest = want.layout.rest;
    let builder = WebviewWindowBuilder::new(app, label, page_url(app))
        // The island's arguments exactly: WebView2 fixes them with the first
        // webview, and one that asks for others comes up blank (lib.rs).
        .additional_browser_args(crate::BROWSER_ARGS)
        .title("Notchy")
        .inner_size(rest.width.max(1.0), rest.height.max(1.0))
        .decorations(false)
        .transparent(true)
        .shadow(false)
        // GTK holds a window it may not resize at its natural size, far larger
        // than a resting bar (island.rs, #44). Undecorated, nothing offers the
        // user a way to resize it anyway.
        .resizable(cfg!(target_os = "linux"))
        .maximizable(false)
        .minimizable(false)
        .closable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        // Hidden until placed, and never focused: a webview focused as it is
        // created takes the foreground with it (lib.rs, the welcome's window).
        .visible(false)
        .focused(false)
        .focusable(false)
        // A file dropped on a copy is nobody's.
        .disable_drag_drop_handler();
    #[cfg(target_os = "linux")]
    let builder = builder.visible_on_all_workspaces(true);
    match builder.build() {
        Ok(win) => {
            crate::web::keep_hosting(&win);
            // Destroyed when it is no longer wanted, and only then: a stray
            // close would leave the registry holding a copy that is not there.
            win.on_window_event(|event| {
                if let tauri::WindowEvent::CloseRequested { api, .. } = event {
                    api.prevent_close();
                }
            });
            true
        }
        Err(err) => {
            log::line(format!("resting copy {label} could not be built — {err}"));
            false
        }
    }
}

/// Puts a copy's window where its display keeps the island, on the main thread
/// (GTK will be touched nowhere else). The first time, it becomes a surface of
/// its own on its output, which has to happen before it is first shown. Then
/// it is shown if its page has asked to be — and hidden at once, without
/// waiting for its page, when the live island has just arrived on its display.
///
/// While the year turns it is the window of an open card, which takes no click:
/// most of it is nothing at all, over whatever the user has there.
fn place(app: &AppHandle, label: &str, want: &Want, first: bool) {
    let handle = app.clone();
    let name = label.to_string();
    let want = want.clone();
    let queued = app.run_on_main_thread(move || {
        let Some(win) = handle.get_window(&name) else { return };
        if first {
            platform::make_replica_surface(&win, want.output);
        }
        // Asked of the registry, not of `want`: a later sync, or the turn of
        // the year, may already have changed what this one queued.
        let (shown, live, year, turned, want) = {
            let mut registry = REGISTRY.lock().unwrap();
            let on = registry.year.is_some();
            let Some(copy) = registry.copies.iter_mut().find(|c| c.label == name) else { return };
            copy.placed = true;
            let live = copy.want.layout.live;
            let year = on && !live;
            let turned = std::mem::replace(&mut copy.year, year) != year;
            (copy.shown, live, year, turned, copy.want.clone())
        };
        let ((x, y, w, h), spot) = if year { want.panel } else { (want.frame, want.spot) };
        if turned {
            let _ = win.set_ignore_cursor_events(year);
        }
        platform::place_replica(&win, spot);
        let _ = win.set_size(PhysicalSize::new(w, h));
        let _ = win.set_position(PhysicalPosition::new(x, y));
        // Moving across displays can rescale the window: re-assert the size.
        let _ = win.set_size(PhysicalSize::new(w, h));
        if live {
            let _ = win.hide();
        } else if shown {
            reveal(&win);
        }
    });
    if let Err(err) = queued {
        log::line(format!("resting copy {label} could not be placed — {err}"));
    }
}

/// On screen, without the keyboard — the window is unfocusable — and back out
/// of Alt-Tab, which tao's showing it has just undone (platform/windows.rs).
fn reveal(win: &tauri::Window) {
    let _ = win.show();
    platform::reassert_above(win);
}

/// Gone, with its webview: no longer wanted.
fn discard(app: &AppHandle, label: &str) {
    platform::forget_replica(label);
    if let Some(win) = app.get_webview_window(label) {
        if let Err(err) = win.destroy() {
            log::line(format!("resting copy {label} could not be closed — {err}"));
        }
    }
}

/// What a copy's page boots from, or None for a page that is not a copy any
/// more — destroyed while it loaded.
pub fn boot(label: &str, settings: Settings) -> Option<Boot> {
    let registry = REGISTRY.lock().unwrap();
    let copy = registry.copies.iter().find(|c| c.label == label)?;
    Some(Boot {
        layout: copy.want.layout.clone(),
        resting: registry.resting.clone(),
        year: registry.year.clone(),
        settings,
        jarvis: crate::jarvis::allowed(),
    })
}

/// A copy's page has something on screen, or nothing: its window is shown —
/// once it has been placed, and not while the live island is on its display —
/// or hidden.
pub fn shown(app: &AppHandle, label: &str, shown: bool) {
    let may = {
        let mut registry = REGISTRY.lock().unwrap();
        let Some(copy) = registry.copies.iter_mut().find(|c| c.label == label) else { return };
        copy.shown = shown;
        copy.placed && !copy.want.layout.live
    };
    let Some(win) = app.get_window(label) else { return };
    if !shown {
        let _ = win.hide();
    } else if may {
        reveal(&win);
    }
}

/// A copy was clicked: the island page is asked to come over to its display.
/// The page decides — a card being written in stays where it is — and asks
/// `island::move_to` for the display if it comes.
pub fn claim(app: &AppHandle, label: &str) {
    if let Some(key) = clicked(app, label) {
        let _ = app.emit_to(island::WINDOW_LABEL, "summon", key);
    }
}

/// The display of a copy that was clicked, while the island can answer for it.
fn clicked(app: &AppHandle, label: &str) -> Option<String> {
    let key = REGISTRY
        .lock()
        .unwrap()
        .copies
        .iter()
        .find(|c| c.label == label && !c.want.layout.live)
        .map(|c| c.want.layout.key.clone())?;
    crate::island_live(app).then_some(key)
}

/// Where a copy was right-clicked, on its display, in that display's logical px.
#[derive(Serialize, Clone)]
struct MenuAt {
    key: String,
    x: f64,
    y: f64,
}

/// A right click on a copy: the island's page puts up the menu of the displays
/// there, as it does on the island itself.
pub fn menu(app: &AppHandle, label: &str, x: f64, y: f64) {
    if let Some(key) = clicked(app, label) {
        let _ = app.emit_to(island::WINDOW_LABEL, "island-menu", MenuAt { key, x, y });
    }
}

/// The island as the copies draw it, from its page: kept for a copy that boots
/// later, and passed on to every copy there is.
pub fn set_resting(app: &AppHandle, resting: serde_json::Value) {
    let labels: Vec<String> = {
        let mut registry = REGISTRY.lock().unwrap();
        registry.resting = Some(resting.clone());
        registry.copies.iter().map(|c| c.label.clone()).collect()
    };
    for label in labels {
        let _ = app.emit_to(label.as_str(), "replica-state", &resting);
    }
}

/// The turn of the year, from the live island's page: on, with what is on the
/// card, or cut short, or over (None). Every copy hears it, and one that boots
/// while it is on starts with it.
pub fn set_year(app: &AppHandle, year: Option<serde_json::Value>) {
    let (turned, copies) = {
        let mut registry = REGISTRY.lock().unwrap();
        let turned = registry.year.is_some() != year.is_some();
        registry.year = year.clone();
        let copies: Vec<(String, Want)> =
            registry.copies.iter().map(|c| (c.label.clone(), c.want.clone())).collect();
        (turned, copies)
    };
    for (label, want) in copies {
        // Told first: the page is ready for its new window when it gets it.
        let _ = app.emit_to(label.as_str(), "replica-year", &year);
        if turned {
            place(app, &label, &want, false);
        }
    }
}

/// The copies on screen, for the watchdog to keep on top and on the virtual
/// desktop the user is on, as it keeps the island.
pub fn windows(app: &AppHandle) -> Vec<tauri::Window> {
    let labels: Vec<String> = {
        let registry = REGISTRY.lock().unwrap();
        registry
            .copies
            .iter()
            .filter(|c| c.placed && c.shown && !c.want.layout.live)
            .map(|c| c.label.clone())
            .collect()
    };
    labels.iter().filter_map(|label| app.get_window(label)).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_label_is_one_the_capability_grants_and_tauri_accepts() {
        let label = format!("{PREFIX}{}", 17);
        // capabilities/default.json grants `replica-*`.
        assert!(label.starts_with("replica-"));
        // Tauri takes alphanumerics, `-`, `/`, `:` and `_`.
        assert!(label.chars().all(|c| c.is_ascii_alphanumeric() || "-/:_".contains(c)));
    }
}
