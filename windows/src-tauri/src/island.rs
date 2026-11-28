// Island window: placement on the chosen display, the two window sizes
// (full panel / invisible wake strip), click-through and the cursor poll.
//
// There is no notch on a PC, so the island is a black shape drawn against one
// edge of the chosen display — bottom right by default, next to the clock —
// inside a borderless, transparent, always-on-top window that never takes focus.
// Which of the six spots it uses is the `position` preference.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::Duration;

use serde::Serialize;
use tauri::{AppHandle, Emitter, Manager, Monitor, PhysicalPosition, PhysicalSize, Webview, Window};

use crate::anchor::{self, Point, Rect, Size};
use crate::platform::{self, cursor_physical, left_button_down};

/// The two axes of a named spot. They live in anchor.rs with the rest of the
/// position arithmetic, and are named here as well because the platform code
/// anchors the window by them.
pub use crate::anchor::{Align, Edge};

/// Logical size of the full window — the largest island view, like the macOS
/// panel. The height holds the AI Agents dashboard, which is the one view that
/// breaks the 160 law; the window is transparent and click-through everywhere
/// the island is not, so what is not the island is never seen. Kept in step
/// with `PANEL_W`/`PANEL_H` in src/core/layout.ts, by way of `anchor::METRICS`.
pub const PANEL_W: f64 = anchor::METRICS.panel.w;
pub const PANEL_H: f64 = anchor::METRICS.panel.h;
/// Logical size of the invisible strip that wakes the island when it is hidden.
pub const STRIP_W: f64 = 240.0;
pub const STRIP_H: f64 = 6.0;

/// What the island's window is at any moment.
///
/// Three sizes, and only one of them is ever the whole panel. The bar is how an
/// island that never folds away still costs nothing: the window shrinks to
/// exactly the compact bar, so the cursor poll parks on the same condvar a
/// folded island parks it on, and what is left on screen is Mochi in its corner
/// rather than six invisible pixels.
///
/// Mirrored by `foldFor` in src/core/fold.ts, which decides where the page
/// draws the island inside the window this sizes.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Fold {
    /// Open: the full panel, with the island drawn somewhere inside it.
    Panel,
    /// Retracted into the screen edge, leaving the invisible wake strip.
    Strip,
    /// Resting: the window *is* the compact bar, Mochi and all.
    Bar,
}

/// Which of the three, from the two flags the page and the settings between
/// them decide. Whether a *folded* window is the strip or the bar also depends
/// on the placement — out in the open there is no edge to retract into — and
/// that half is in `apply_geometry`, where the work area is already resolved.
pub fn fold_of(collapsed: bool, always_visible: bool) -> Fold {
    if !collapsed {
        Fold::Panel
    } else if always_visible {
        Fold::Bar
    } else {
        Fold::Strip
    }
}

pub const WINDOW_LABEL: &str = "island";

/// Margin around the island that still counts as "on the island", in logical px.
/// Wider than the macOS 6 pt because a click must never be swallowed.
const HIT_MARGIN: f64 = 14.0;

/// How far a bottom-anchored island is lifted off the edge, in logical px.
///
/// Not a design inset — it is invisible at 2 px. An auto-hidden taskbar is not
/// subtracted from the work area, so without this the wake strip would land in
/// the very bottom row of the screen, which is the row that pops the taskbar
/// back out. Mochi would then be woken and immediately covered. The PC's
/// `bottom_gap` in anchor.rs, which the page and the table agree on.
const BOTTOM_GAP: f64 = anchor::RULES_PC.bottom_gap;

/// Splits the `position` preference into its two axes. Anything unknown — an
/// empty string, a value from a newer build — falls back to the default rather
/// than leaving the island somewhere nobody can reach it. The rule is
/// `anchor::edge_of` and `align_of`, the page's `edgeOf` and `alignOf`.
pub fn parse_position(position: &str) -> (Edge, Align) {
    (anchor::edge_of(position), anchor::align_of(position))
}

/// The island's resting footprint in logical px — what a drop is aiming with.
/// `COMPACT_W` and `NOTCH_H` in src/core/layout.ts, by way of `anchor::METRICS`.
const REST_W: f64 = anchor::METRICS.rest.w;
const REST_H: f64 = anchor::METRICS.rest.h;

/// Where the island was put: one of the six spots, or anywhere at all.
///
/// Where it is dropped is kept as a fraction of the display's work area rather
/// than as pixels — the same pair on another display is the same place, so the
/// island reappears where it was put on whichever screen the cursor is on.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Placement {
    Preset(Edge, Align),
    /// The island's resting centre, as a fraction of the work area.
    Free { fx: f64, fy: f64 },
}

/// Reads either form. `free:0.734,0.882` is a dropped point; anything else goes
/// through `parse_position`, which already lands on the default when it does
/// not recognise what it was given.
pub fn parse_placement(position: &str) -> Placement {
    if let Some(p) = anchor::parse_free(position) {
        return Placement::Free { fx: p.fx, fy: p.fy };
    }
    // TODO(dock placement): a dock — `left:0.42` — parses (`anchor::parse_dock`),
    // but nothing here can stand the island against a side as a tab yet. Until
    // something can, it goes where an older build puts one: `parse_position`
    // reads it as the bottom right corner, which is a place rather than nowhere.
    let (edge, align) = parse_position(position);
    Placement::Preset(edge, align)
}

#[derive(Serialize, Clone)]
pub struct CursorPayload {
    pub x: f64,
    pub y: f64,
}

/// Sent to the page as camelCase, which is what `ScreenInfo` in bridge.ts reads.
/// It went out as `work_width` for as long as it existed: `rename_all` on
/// `BootInfo` does not reach the structs nested inside it, so the page read
/// `workWidth` as undefined and every `free:` position resolved to NaN.
#[derive(Serialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct ScreenInfo {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
    pub scale: f64,
    /// The work area — the display less whatever the taskbar keeps — in the
    /// same logical pixels. A dropped point is a fraction *of this*, so the
    /// front end needs it to draw the island where Rust put the window.
    pub work_x: f64,
    pub work_y: f64,
    pub work_width: f64,
    pub work_height: f64,
}

/// The island shape in window-logical coordinates, pushed by the front end.
/// The poll thread owns the click-through decision so it lands in the same 16 ms
/// tick as the cursor read — an IPC round trip here loses clicks.
#[derive(Clone, Copy, Default)]
pub struct IslandRect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

/// A drag in flight.
///
/// `grab` is the cursor's offset from the window origin in physical pixels,
/// fixed at the moment the island came unstuck — carrying the offset rather
/// than re-reading it is what keeps the island still under the pointer instead
/// of creeping toward one corner over a long drag.
#[derive(Clone, Copy)]
pub struct DragGrab {
    /// Window origin when the island came unstuck, physical px. What the page
    /// moves the island by on Wayland is measured from here.
    pub origin_x: i32,
    pub origin_y: i32,
    pub grab_x: i32,
    pub grab_y: i32,
    /// The island's resting centre inside the window, logical px. Handed over by
    /// the front end at the start, because only it knows what it has drawn.
    pub centre_x: f64,
    pub centre_y: f64,
}

/// What the poll thread should be doing.
///
/// There used to be two of these, and they were a bool: reading the cursor at
/// 60 Hz, or parked on the condvar costing nothing. The trouble was that
/// everything else the thread does was tied to the fast half — the only watcher
/// of the display layout, the only chance to put the island back on top — and a
/// resting island parks. So the island spent all its time in the one mode where
/// nobody was looking after it.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Watch {
    /// Nothing at all. Coucou is switched off, or standby has folded the island
    /// away to answer nothing until a message arrives. This is the mode the
    /// "0 % CPU while hidden" promise is about, and it is untouched.
    Parked,
    /// The island has nothing open but is still on screen and still has to
    /// answer. No cursor reading — hovering is the DOM's job once the window is
    /// this small — just the cheap checks that keep it reachable: the display
    /// layout, the top of the topmost band, the virtual desktop. Twice a second,
    /// which is the cadence Linux has always used for the display watch alone.
    Resting,
    /// The island is open and the cursor decides everything, 60 Hz.
    Live,
}

/// Wakes / parks the cursor poll thread so a hidden island costs literally nothing.
pub struct PollGate {
    mode: Mutex<Watch>,
    cv: Condvar,
    pub collapsed: AtomicBool,
    /// Standby: while folded away, the island takes no mouse at all, so only a
    /// message can bring it back. Mirrors `Settings::standby`.
    pub standby: AtomicBool,
    /// Always visible: the island never folds away, so a collapsed window is
    /// the resting bar rather than the wake strip. Mirrors
    /// `Settings::always_visible`, and read by `refresh_click_through`, which
    /// has the gate and not the settings.
    pub always_visible: AtomicBool,
    /// The collapsed window's logical size, as `apply_geometry` last sized it.
    ///
    /// Kept because `refresh_click_through` has to hand the mouse exactly that
    /// rectangle and no more, and the two collapsed sizes are not the same
    /// shape. Not "the whole window": if the window ever fails to shrink — GTK
    /// refuses a non-resizable window below its natural size, #44 — the rest of
    /// it must not swallow clicks meant for the screen behind it.
    pub rest_size: Mutex<(f64, f64)>,
    pub rect: Mutex<IslandRect>,
    /// Mirrors the window flag so we only call into the OS when it changes.
    ignoring: AtomicBool,
    /// Set while the island has been picked up and is following the cursor.
    pub drag: Mutex<Option<DragGrab>>,
}

impl PollGate {
    pub fn new() -> Self {
        Self {
            mode: Mutex::new(Watch::Parked),
            cv: Condvar::new(),
            collapsed: AtomicBool::new(true),
            standby: AtomicBool::new(false),
            always_visible: AtomicBool::new(false),
            rest_size: Mutex::new((STRIP_W, STRIP_H)),
            rect: Mutex::new(IslandRect::default()),
            ignoring: AtomicBool::new(false),
            drag: Mutex::new(None),
        }
    }

    pub fn set_rect(&self, rect: IslandRect) {
        *self.rect.lock().unwrap() = rect;
    }

    /// Records the flag we just pushed to the window, so the next poll tick
    /// compares against what is really there rather than what it last set.
    pub fn note_ignoring(&self, ignoring: bool) {
        self.ignoring.store(ignoring, Ordering::Relaxed);
    }

    /// True when the island is folded away and standby says to leave it that way.
    ///
    /// Folded away, which a resting bar is not: it is on screen, in its corner,
    /// waiting to be hovered. The settings window puts standby out when always
    /// visible goes on, and this is the half that holds for a settings.json
    /// hand-edited to say both — a visible Mochi that answered nothing would be
    /// an app that looks running and is not.
    pub fn asleep(&self) -> bool {
        self.standby.load(Ordering::Relaxed)
            && self.collapsed.load(Ordering::Relaxed)
            && !self.always_visible.load(Ordering::Relaxed)
    }

    /// Whether a collapsed window should be taking the mouse: the answer
    /// `refresh_click_through` gives where there is a cursor poll, asked again
    /// by the resting tick.
    ///
    /// Collapsed, because an open island is the cursor tick's to decide shape by
    /// shape. Not asleep, because standby is the one collapsed state that
    /// answers nothing. The resting bar and an awake wake strip both say yes,
    /// and take the mouse whole.
    pub fn wants_mouse_at_rest(&self) -> bool {
        self.collapsed.load(Ordering::Relaxed) && !self.asleep()
    }

    /// The click-through one cursor tick should push, if any.
    ///
    /// `None` while the island is collapsed. A tick can begin on the open island
    /// and end after `set_collapsed` has shrunk the window: it blocks on
    /// `outer_position` and `inner_size`, round trips to the main thread, which
    /// is busy running that very command. It then measures the pointer against
    /// the panel's island, finds it elsewhere, and turns the bar click-through —
    /// after `refresh_click_through` has handed it the mouse, and with no cursor
    /// tick left to take it back, because a resting island has none. A bar the
    /// mouse falls straight through, until a message happens to open it. A
    /// collapsed window takes the mouse whole or not at all, and that is
    /// `refresh_click_through`'s decision, never a cursor tick's.
    ///
    /// `None` as well when nothing changes, so the OS hears only of a change.
    pub fn cursor_click_through(&self, on_island: bool, dragging: bool) -> Option<bool> {
        if self.collapsed.load(Ordering::Relaxed) {
            return None;
        }
        let ignore = !(on_island || dragging);
        if self.ignoring.load(Ordering::Relaxed) == ignore {
            return None;
        }
        self.ignoring.store(ignore, Ordering::Relaxed);
        Some(ignore)
    }

    pub fn set_mode(&self, mode: Watch) {
        let mut guard = self.mode.lock().unwrap();
        *guard = mode;
        self.cv.notify_all();
    }

    /// What the poll is doing right now. The loop reads its mode from `tick`,
    /// which hands it over with the sleep; this is for anyone asking from
    /// outside, which today is the test that pins the three modes down.
    pub fn mode(&self) -> Watch {
        *self.mode.lock().unwrap()
    }

    /// The mode an island that has just collapsed — or just stopped being
    /// collapsed — wants, from everything else the gate already knows.
    ///
    /// One function because the answer has three inputs and every caller used to
    /// pass only one of them. Folded away under standby is the one collapsed
    /// state with nothing left to watch for: the island takes no mouse there and
    /// only a message reopens it, so there is no reachability left to protect.
    pub fn settle(&self, collapsed: bool) {
        self.set_mode(if !collapsed {
            Watch::Live
        } else if self.asleep() {
            Watch::Parked
        } else {
            Watch::Resting
        });
    }

    /// One beat of the poll: block while parked, otherwise sleep for `period`,
    /// and say which mode to run the tick in.
    ///
    /// The sleep is the condvar's rather than the thread's so that `set_mode`
    /// cuts it short — an island that has just been opened must not wait out the
    /// rest of a resting tick before anything reads the cursor.
    ///
    /// Reading the mode *after* the sleep rather than before is the other half.
    /// The loop used to test the gate and then sleep on the answer, so an island
    /// told to rest while the thread was sleeping still got one whole cursor tick
    /// afterwards — and that tick, with the pointer already gone, set
    /// click-through on the resting bar and then parked. A bar on screen that the
    /// mouse falls straight through, with no poll left to take it back.
    fn tick(&self, period: Duration) -> Watch {
        let mut guard = self.mode.lock().unwrap();
        while *guard == Watch::Parked {
            guard = self.cv.wait(guard).unwrap();
        }
        // A spurious wake just means an early tick, which costs one monitor query.
        let (guard, _) = self.cv.wait_timeout(guard, period).unwrap();
        *guard
    }
}

/// The island's window: placement, size, click-through, focus.
///
/// A plain `Window` rather than a `WebviewWindow`, because the island's window
/// holds more than one webview — its own page, and ChatGPT and the site
/// (web.rs) — and Tauri hands out a `WebviewWindow` only for a window with a
/// single webview of the same label: `get_webview_window("island")` is None as
/// soon as the pages exist.
pub fn window(app: &AppHandle) -> Option<Window> {
    app.get_window(WINDOW_LABEL)
}

/// The island's own webview, the page in index.html: for what is about the
/// page rather than the window — the keyboard, the microphone.
pub fn webview(app: &AppHandle) -> Option<Webview> {
    app.get_webview(WINDOW_LABEL)
}

fn monitor_contains(m: &Monitor, x: f64, y: f64) -> bool {
    let p = m.position();
    let s = m.size();
    x >= p.x as f64
        && x < (p.x + s.width as i32) as f64
        && y >= p.y as f64
        && y < (p.y + s.height as i32) as f64
}

/// The display the island lives on: the primary one, or the one under the cursor.
fn target_monitor(app: &AppHandle, pref: &str) -> Option<Monitor> {
    let monitors = app.available_monitors().ok()?;
    if pref == "cursor" {
        if let Some((cx, cy)) = cursor_physical() {
            if let Some(m) = monitors.iter().find(|m| monitor_contains(m, cx, cy)) {
                return Some(m.clone());
            }
        }
    }
    app.primary_monitor()
        .ok()
        .flatten()
        .or_else(|| monitors.into_iter().next())
}

pub fn screen_info(app: &AppHandle, pref: &str) -> ScreenInfo {
    match target_monitor(app, pref) {
        Some(m) => {
            let scale = m.scale_factor();
            let p = m.position();
            let s = m.size();
            let a = m.work_area();
            ScreenInfo {
                x: p.x as f64 / scale,
                y: p.y as f64 / scale,
                width: s.width as f64 / scale,
                height: s.height as f64 / scale,
                scale,
                work_x: a.position.x as f64 / scale,
                work_y: a.position.y as f64 / scale,
                work_width: a.size.width as f64 / scale,
                work_height: a.size.height as f64 / scale,
            }
        }
        None => ScreenInfo {
            x: 0.0,
            y: 0.0,
            width: 1920.0,
            height: 1080.0,
            scale: 1.0,
            work_x: 0.0,
            work_y: 0.0,
            work_width: 1920.0,
            work_height: 1080.0,
        },
    }
}

/// The rectangle the island is placed inside, in physical pixels.
///
/// At the top that is the whole display, exactly as it has always been: the
/// island sits against the very edge of the screen, over a taskbar docked up
/// there, the way the Mac island sits in the notch.
///
/// At the bottom it is the work area instead, so the island rests on top of the
/// taskbar rather than covering the clock and the tray — which is the whole
/// point of putting it down there.
fn placement_area(m: &Monitor, edge: Edge) -> (i32, i32, i32, i32) {
    match edge {
        Edge::Top => {
            let p = m.position();
            let s = m.size();
            (p.x, p.y, s.width as i32, s.height as i32)
        }
        Edge::Bottom => {
            let a = m.work_area();
            (a.position.x, a.position.y, a.size.width as i32, a.size.height as i32)
        }
    }
}

/// Clear air between the island's resting bar and the welcome's window, in
/// logical px — where the Mac's hangs under the notch.
const WELCOME_GAP: f64 = 12.0;

/// How far below the display's top the welcome sits when there is no edge to
/// hang it from, in logical px.
const WELCOME_FALLBACK_TOP: f64 = 60.0;

/// Where the welcome's window goes, in physical px: centred across the work
/// area of the island's display, and hung off the island's resting bar — under
/// it when the island is at the top, the way the Mac's hangs under the notch,
/// and standing on it when the island is at the bottom, which is where a PC
/// keeps it by default. Out in the open there is no edge to hang it from, so it
/// sits near the top. `size` is the window's logical size.
pub fn welcome_origin(
    app: &AppHandle,
    pref: &str,
    position: &str,
    size: (f64, f64),
) -> Option<(i32, i32)> {
    let m = target_monitor(app, pref)?;
    let scale = m.scale_factor();
    let w = (size.0 * scale).round() as i32;
    let h = (size.1 * scale).round() as i32;
    let work = m.work_area();
    let anchor = match parse_placement(position) {
        Placement::Preset(edge, _) => {
            let (_, ay, _, ah) = placement_area(&m, edge);
            Some((edge, ay, ah))
        }
        Placement::Free { .. } => None,
    };
    let work_y = (work.position.y, work.size.height as i32);
    let y = welcome_top(anchor, m.position().y, work_y, h, scale);
    Some((work.position.x + (work.size.width as i32 - w) / 2, y))
}

/// Where the island's resting bar is, up and down, for a window that opens
/// beside it — in logical px from the top of the work area.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum RestingBar {
    /// Along the top of the display, over any taskbar up there: what opens
    /// beside it hangs under it.
    Top { bottom: f64 },
    /// Along the bottom of the work area: what opens beside it stays above it.
    Bottom { top: f64 },
    /// Dropped out in the open. `grows_down` from the upper half, where the
    /// island opens downward.
    Free { top: f64, bottom: f64, grows_down: bool },
}

/// The resting bar of an island at `position` on `screen`'s display — the
/// rectangle `apply_geometry` gives it when nothing is open, which Settings
/// keeps clear of, as the Mac's hangs under the island wherever it got to.
pub fn resting_bar(screen: &ScreenInfo, position: &str) -> RestingBar {
    match parse_placement(position) {
        // At the top the island sits against the display's edge, not the work area's.
        Placement::Preset(Edge::Top, _) => RestingBar::Top {
            bottom: screen.y + REST_H - screen.work_y,
        },
        Placement::Preset(Edge::Bottom, _) => RestingBar::Bottom {
            top: screen.work_height - BOTTOM_GAP - REST_H,
        },
        Placement::Free { fx, fy } => {
            let (aw, ah) = (screen.work_width, screen.work_height);
            let g = anchor::free_geometry(fx, fy, aw, ah, &anchor::METRICS);
            let top = g.win_y + if g.grow == Edge::Top { g.off_y } else { g.off_y - REST_H };
            RestingBar::Free { top, bottom: top + REST_H, grows_down: g.grow == Edge::Top }
        }
    }
}

/// The vertical half of `welcome_origin`, all in physical px: `anchor` is the
/// island's edge with the placement area it rests in, `work` the work area's
/// top and height, `h` the window's height.
///
/// Split out because above-or-below is the part that is easy to get backwards,
/// and this way it is checked without a screen.
fn welcome_top(
    anchor: Option<(Edge, i32, i32)>,
    display_top: i32,
    work: (i32, i32),
    h: i32,
    scale: f64,
) -> i32 {
    let gap = (WELCOME_GAP * scale).round() as i32;
    let bar = (REST_H * scale).round() as i32;
    let y = match anchor {
        Some((Edge::Top, ay, _)) => ay + bar + gap,
        Some((Edge::Bottom, ay, ah)) => {
            ay + ah - (BOTTOM_GAP * scale).round() as i32 - bar - gap - h
        }
        None => display_top + (WELCOME_FALLBACK_TOP * scale).round() as i32,
    };
    // Never off the work area; on a display too short for it, the top wins.
    let (work_top, work_h) = work;
    y.min(work_top + work_h - h).max(work_top)
}

/// The logical size of a window in one of the six named spots, per fold.
fn preset_size(fold: Fold) -> (f64, f64) {
    match fold {
        Fold::Panel => (PANEL_W, PANEL_H),
        Fold::Strip => (STRIP_W, STRIP_H),
        Fold::Bar => (REST_W, REST_H),
    }
}

/// Where a window `size` physical px across goes inside its placement area,
/// for one of the six named spots.
///
/// Split out because the three folds differ in nothing but size, and a corner
/// that holds for the panel has to hold for the wake strip and for the resting
/// bar — which is a thing that can be checked without a screen. `area` is
/// `placement_area`'s rectangle: origin and extent, in physical px.
fn preset_origin(
    edge: Edge,
    align: Align,
    area: (i32, i32, i32, i32),
    size: (u32, u32),
    scale: f64,
) -> (i32, i32) {
    let (ax, ay, aw, ah) = area;
    let (pw, ph) = size;
    let x = match align {
        Align::Left => ax,
        Align::Centre => ax + (aw - pw as i32) / 2,
        Align::Right => ax + aw - pw as i32,
    };
    let y = match edge {
        Edge::Top => ay,
        Edge::Bottom => ay + ah - ph as i32 - (BOTTOM_GAP * scale).round() as i32,
    };
    (x, y)
}

/// Places and sizes the window.
///
/// `collapsed` is the island saying it has nothing open; `always_visible` is
/// the preference saying it never folds away. Together they pick one of the
/// three sizes in `Fold` — and the two smaller ones both park the cursor poll,
/// which is the point of shrinking at all.
pub fn apply_geometry(
    app: &AppHandle,
    pref: &str,
    position: &str,
    collapsed: bool,
    always_visible: bool,
) {
    let Some(win) = window(app) else { return };
    // `target_monitor` already falls back from the preference to the primary
    // display and from there to whichever one it can see, so None here means the
    // OS reported no displays at all. There is nothing to place the island
    // against, and leaving it where it was is the only answer — but it leaves a
    // line, because from the outside this is the island having vanished.
    let Some(m) = target_monitor(app, pref) else {
        crate::log::line("no display to place the island on — leaving it where it is".to_string());
        return;
    };

    let scale = m.scale_factor();
    let fold = fold_of(collapsed, always_visible);

    let (x, y, pw, ph, lw, lh) = match parse_placement(position) {
        Placement::Preset(edge, align) => {
            let (lw, lh) = preset_size(fold);
            let pw = (lw * scale).round().max(1.0) as u32;
            let ph = (lh * scale).round().max(1.0) as u32;

            let area = placement_area(&m, edge);
            let (x, y) = preset_origin(edge, align, area, (pw, ph), scale);

            // Wayland places a layer surface itself and ignores set_position, so
            // the anchor is how the island moves there. A no-op everywhere else.
            platform::set_layer_anchor(&win, edge, align);
            (x, y, pw, ph, lw, lh)
        }
        Placement::Free { fx, fy } => {
            // A floating island takes the work area whichever half it is in,
            // and one dropped near its top or bottom is pressed flush against
            // that edge of it (`anchor::free_geometry`). Not over the taskbar:
            // there is nothing to be gained by covering it and a row of pixels
            // to lose if it does — and a drop near enough a corner or the
            // middle of an edge to want the bezel itself became that preset.
            let a = m.work_area();
            let (aw, ah) = (a.size.width as f64 / scale, a.size.height as f64 / scale);
            let g = anchor::free_geometry(fx, fy, aw, ah, &anchor::METRICS);

            // Folding away depends on whether there is an edge to fold into.
            //
            // Dropped along one, the island retracts into it and leaves the
            // invisible wake strip, exactly as a named corner does. Out in the
            // open there is no bezel to disappear behind, so it stays as the
            // resting pill where it was put — small enough that the window
            // still parks the cursor poll, and visible enough to find again
            // and pick up. `Fold::Bar` is that same pill asked for on purpose.
            // The page decides the same way, in `foldFor`.
            let cx = g.win_x + g.off_x;
            let hugging = anchor::hug(fy, ah, &anchor::METRICS);
            let (lw, lh, lx, ly) = match (fold, hugging) {
                (Fold::Panel, _) => (PANEL_W, PANEL_H, g.win_x, g.win_y),
                (Fold::Strip, Some(edge)) => {
                    let y = if edge == Edge::Top { 0.0 } else { ah - STRIP_H };
                    (STRIP_W, STRIP_H, cx - STRIP_W / 2.0, y)
                }
                (Fold::Strip, None) | (Fold::Bar, _) => {
                    let top = if g.grow == Edge::Top { g.off_y } else { g.off_y - REST_H };
                    (REST_W, REST_H, cx - REST_W / 2.0, g.win_y + top)
                }
            };

            platform::set_layer_free(&win, lx, ly);
            (
                a.position.x + (lx * scale).round() as i32,
                a.position.y + (ly * scale).round() as i32,
                (lw * scale).round().max(1.0) as u32,
                (lh * scale).round().max(1.0) as u32,
                lw,
                lh,
            )
        }
    };

    // What the mouse may be handed while the window is this small. Written here
    // rather than worked out again in `refresh_click_through`, which has the
    // gate and neither the monitor nor the placement.
    if fold != Fold::Panel {
        if let Some(shared) = app.try_state::<crate::Shared>() {
            *shared.gate.rest_size.lock().unwrap() = (lw, lh);
        }
    }

    // GTK never sizes a non-resizable window below its natural size (200 px
    // here), so on Linux the 6 px wake strip would stay a 200 px block. tao
    // re-applies the config's `resizable: false` after the first configure, so
    // this is asked every time, just before the resize. Undecorated, the window
    // still offers the user nothing to resize it by. (Found by @YossiYad, #44.)
    #[cfg(target_os = "linux")]
    let _ = win.set_resizable(true);
    let _ = win.set_size(PhysicalSize::new(pw, ph));
    let _ = win.set_position(PhysicalPosition::new(x, y));
    // Moving across displays can rescale the window: re-assert the physical size.
    let _ = win.set_size(PhysicalSize::new(pw, ph));
    let _ = win.set_always_on_top(true);
}

// ── Picking the island up ─────────────────────────────────────────────────────
//
// Holding the resting island unsticks it; from then on the window follows the
// pointer until the button comes up. On Windows the poll thread owns the move,
// for the reason written above `IslandRect`: it already reads the cursor and
// the button sixty times a second, and an IPC round trip per frame would show
// as the island lagging behind the pointer. Where there is no global cursor
// (Wayland) the page drives it instead, through `drag_island`.

/// Picks the island up.
///
/// Both points are in the window's own logical pixels: `centre` is the resting
/// island's centre as the page has drawn it, `pointer` is where the press
/// landed. Window coordinates rather than screen ones because that is what both
/// platforms can say without guessing — Windows reads them off the cursor poll,
/// Wayland off the DOM event — and the window origin here turns them into the
/// screen pixels the rest of the drag works in.
pub fn begin_drag(app: &AppHandle, gate: &PollGate, centre: (f64, f64), pointer: (f64, f64)) {
    let Some(win) = window(app) else { return };
    let Ok(origin) = win.outer_position() else { return };
    let scale = win.scale_factor().unwrap_or(1.0);
    *gate.drag.lock().unwrap() = Some(DragGrab {
        origin_x: origin.x,
        origin_y: origin.y,
        grab_x: (pointer.0 * scale).round() as i32,
        grab_y: (pointer.1 * scale).round() as i32,
        centre_x: centre.0,
        centre_y: centre.1,
    });
    // A picked-up island keeps the mouse wherever the pointer goes. Without
    // this the first frame that leaves the island shape would hand the drag to
    // whatever is underneath and the island would be dropped mid-air.
    set_ignore_cursor(app, false);
    gate.note_ignoring(false);
    // And it needs the poll thread, which a collapsed window has parked.
    //
    // The resting island is exactly the one you can pick up — an open card is
    // full of things to press — so on Windows every drag starts from a parked
    // poll, and the poll is what moves the window and what sees the button come
    // back up. Left asleep, the hold would light the ring, play the sound and
    // then hold an island that never moved. `finish_drag` parks it again.
    gate.set_mode(Watch::Live);
}

/// Moves a picked-up island so the grabbed point sits under `cursor`, in
/// physical screen pixels. The Windows path: the poll thread already has them.
pub fn drag_to(app: &AppHandle, gate: &PollGate, cursor: (f64, f64)) {
    let grab = { *gate.drag.lock().unwrap() };
    let Some(grab) = grab else { return };
    place_window(app, cursor.0.round() as i32 - grab.grab_x, cursor.1.round() as i32 - grab.grab_y);
}

/// Puts the window at a point in physical screen pixels, by whichever of the
/// two routes this system has: coordinates, or — on Wayland, where a layer
/// surface is placed by the compositor and `set_position` is ignored — margins
/// off the top-left of its output.
fn place_window(app: &AppHandle, x: i32, y: i32) {
    let Some(win) = window(app) else { return };
    let _ = win.set_position(PhysicalPosition::new(x, y));
    if let Some(m) = win.current_monitor().ok().flatten() {
        let a = m.work_area();
        let scale = m.scale_factor();
        platform::set_layer_free(
            &win,
            (x - a.position.x) as f64 / scale,
            (y - a.position.y) as f64 / scale,
        );
    }
}

/// Moves a picked-up island by how far the pointer has travelled since the
/// press, in logical pixels. The Wayland path, where there is no global cursor
/// to read: a delta, because the window keeps moving out from under the
/// pointer, so its own coordinates say nothing about where the hand went.
pub fn drag_by(app: &AppHandle, gate: &PollGate, dx: f64, dy: f64) {
    let grab = { *gate.drag.lock().unwrap() };
    let Some(grab) = grab else { return };
    let Some(win) = window(app) else { return };
    let scale = win.scale_factor().unwrap_or(1.0);
    place_window(
        app,
        grab.origin_x + (dx * scale).round() as i32,
        grab.origin_y + (dy * scale).round() as i32,
    );
}

/// Puts the island down: works out where it landed, writes it to the settings
/// and places the window there properly.
///
/// Dropping on another display switches `screen` to "cursor". The point is kept
/// as a fraction, so from then on the island shows up at the same spot on
/// whichever display the pointer is on — which is what dropping it over there
/// was asking for.
pub fn finish_drag(app: &AppHandle) {
    let Some(shared) = app.try_state::<crate::Shared>() else { return };
    let grab = { shared.gate.drag.lock().unwrap().take() };
    let Some(grab) = grab else { return };
    let Some(win) = window(app) else { return };
    let Ok(origin) = win.outer_position() else { return };
    let scale = win.scale_factor().unwrap_or(1.0);

    // Where the resting island ended up, in physical screen pixels.
    let cx = origin.x as f64 + grab.centre_x * scale;
    let cy = origin.y as f64 + grab.centre_y * scale;

    let Ok(monitors) = app.available_monitors() else { return };
    let Some(m) = monitors.iter().find(|m| monitor_contains(m, cx, cy)).cloned().or_else(|| {
        // Dropped in the gap between two displays, or off the end of one: keep
        // the island on the display it was already on rather than nowhere.
        let pref = shared.settings.lock().unwrap().screen.clone();
        target_monitor(app, &pref)
    }) else {
        return;
    };

    // The drop in the monitor's own logical pixels, from its top-left — the
    // space `anchor::drop_position` works in, with the work area inside it.
    let m_scale = m.scale_factor();
    let (mp, ms, a) = (m.position(), m.size(), m.work_area());
    let screen = Size { w: ms.width as f64 / m_scale, h: ms.height as f64 / m_scale };
    let work = Rect {
        x: (a.position.x - mp.x) as f64 / m_scale,
        y: (a.position.y - mp.y) as f64 / m_scale,
        w: a.size.width as f64 / m_scale,
        h: a.size.height as f64 / m_scale,
    };
    let at = Point { x: (cx - mp.x as f64) / m_scale, y: (cy - mp.y as f64) / m_scale };
    let position = stored_drop(at, screen, work);

    // Read before the write lock, never inside it: resolving the preference
    // goes back out to the monitor list, and this mutex is held all over.
    let pref = { shared.settings.lock().unwrap().screen.clone() };
    // Landed somewhere other than the display the preference points at: the
    // island is meant to be over there now, so let it follow the cursor.
    let moved_display = !same_monitor(app, &pref, &m);
    let settings = {
        let mut s = shared.settings.lock().unwrap();
        s.position = position;
        if moved_display {
            s.screen = "cursor".into();
        }
        s.clone()
    };
    if let Err(err) = crate::settings::save(&settings) {
        crate::log::line(format!("could not save the island's new place — {err}"));
    }
    let collapsed = shared.gate.collapsed.load(Ordering::Relaxed);
    apply_geometry(app, &settings.screen, &settings.position, collapsed, settings.always_visible);
    refresh_click_through(app, &shared.gate);
    // Back to resting if that is where the drag found it: `begin_drag` woke the
    // poll to carry the island, and a window that is still the bar or the strip
    // must not be left polling at 60 Hz for the rest of the session.
    shared.gate.settle(collapsed);
    let _ = app.emit("settings-changed", settings);
}

/// What a drop at `at` is stored as, in the logical pixels of the display it
/// landed on: `screen` is that display's size and `work` its work area, both
/// from its top-left.
///
/// The point is the island's resting centre where it was let go, and it is both
/// of the points `anchor::drop_position` asks for: the island is carried by the
/// spot it was picked up at, so what the zones light up for and where the
/// centre was carried to are one point.
fn stored_drop(at: Point, screen: Size, work: Rect) -> String {
    let position = anchor::drop_position(at, at, screen, work, &anchor::METRICS, &anchor::RULES_PC);
    // TODO(dock placement): let go along a side, the island is meant to dock
    // there — but `parse_placement` cannot place a dock yet and would send it
    // to the bottom right corner, a jump nobody asked for. Until it can, the
    // island stays where it was let go, as the point the drop would have been
    // anywhere else, exactly as it did before there were docks.
    if anchor::is_dock(&position) {
        return anchor::free_position(at, work);
    }
    position
}

/// Whether the display the island was dropped on is the one `screen` already
/// means, so the preference is only rewritten when the drop really moved it.
fn same_monitor(app: &AppHandle, pref: &str, dropped: &Monitor) -> bool {
    match target_monitor(app, pref) {
        Some(m) => m.position() == dropped.position() && m.size() == dropped.size(),
        None => true,
    }
}

/// Position, size, work area and scale of the monitor the island lives on. Any
/// change here means the island has to be placed again — the work area included,
/// because a bottom-anchored island rests on the taskbar, so moving it, resizing
/// it or turning auto-hide on moves the island too.
type ScreenKey = (i32, i32, u32, u32, i32, i32, u32, u32, u64);

fn current_screen_key(app: &AppHandle) -> Option<ScreenKey> {
    let pref = app
        .try_state::<crate::Shared>()
        .map(|s| s.settings.lock().unwrap().screen.clone())
        .unwrap_or_else(|| "primary".into());
    let m = target_monitor(app, &pref)?;
    let p = m.position();
    let size = m.size();
    let a = m.work_area();
    Some((
        p.x,
        p.y,
        size.width,
        size.height,
        a.position.x,
        a.position.y,
        a.size.width,
        a.size.height,
        m.scale_factor().to_bits(),
    ))
}

/// Emits `cursor` (window-logical coordinates) at ~60 Hz while the island is
/// visible. Parked on a condvar the rest of the time.
pub fn spawn_cursor_poll(app: AppHandle, gate: Arc<PollGate>) {
    let started = std::thread::Builder::new().name("cursor-poll".into()).spawn(move || {
        let mut was_down = false;
        // Remembered across wakes so a display change while hidden is noticed the
        // moment the island comes back.
        let mut last_screen: Option<ScreenKey> = None;
        // Without a cursor to read (Linux) the loop only watches the display
        // layout, and twice a second is plenty for that: waking at 60 Hz just to
        // find no cursor costs CPU for nothing. A resting island is the same
        // case for the opposite reason — the window is too small to hit-test and
        // hovering it is the DOM's job — so both land on the slow tick.
        const FAST: Duration = Duration::from_millis(16);
        const SLOW: Duration = Duration::from_millis(500);
        // Only ever compared against itself: a change of foreground window is the
        // one cheap signal that the stacking order may have been rearranged.
        let mut last_foreground = platform::foreground_window();
        let mut last = (f64::MIN, f64::MIN);
        // The cursor as the OS reported it, before any window arithmetic.
        let mut last_physical: Option<(f64, f64)> = None;
        let mut ticks: u32 = 0;
        let mut was_fast = false;
        let mut period = SLOW;
        // Whether this rest has already had to give the window the mouse back:
        // the log says so once per rest rather than twice a second.
        let mut repaired = false;
        loop {
            let mode = gate.tick(period);
            if mode == Watch::Parked {
                period = SLOW;
                continue;
            }
            let fast = mode == Watch::Live && platform::CURSOR_POLL;
            period = if fast { FAST } else { SLOW };
            // Coming back to the fast tick, the window has just moved and grown:
            // the remembered point was measured against the old origin, and
            // keeping it would filter out the first real reading.
            if fast != was_fast {
                last = (f64::MIN, f64::MIN);
                last_physical = None;
                was_fast = fast;
            }

            // The watchdog's own cadence: twice a second, whichever tick we are
            // on. Everything under it is a question for the OS — a monitor
            // query, a cross-process COM call — and none of it gets more
            // interesting sixty times a second than it does twice.
            ticks = ticks.wrapping_add(1);
            let watching = !fast || ticks % 30 == 0;

            // Monitors get plugged in, unplugged, rearranged and rescaled, and
            // an island pinned to coordinates that no longer exist is an island
            // nobody can reach. Checked in the resting tick above all, which is
            // where the island actually spends its life.
            if watching {
                let now = current_screen_key(&app);
                if now.is_some() && now != last_screen {
                    let first = last_screen.is_none();
                    last_screen = now;
                    if !first {
                        crate::log::line("display layout changed — repositioning".to_string());
                        // With the screen, not bare: a dropped point is a
                        // fraction of the work area, so the page cannot
                        // draw the island until it knows the new one.
                        let pref = app
                            .try_state::<crate::Shared>()
                            .map(|s| s.settings.lock().unwrap().screen.clone())
                            .unwrap_or_else(|| "primary".into());
                        let info = screen_info(&app, &pref);
                        let _ = app.emit_to(WINDOW_LABEL, "screen-changed", info);
                    }
                }
            }

            let Some(win) = window(&app) else { continue };

            // Windows gives a window no lasting place in the stacking order and
            // no membership of more than one virtual desktop, so the island has
            // to be put back by hand. Both are no-ops on the platforms whose
            // compositors promise it instead.
            if watching {
                let foreground = platform::foreground_window();
                if foreground != last_foreground {
                    last_foreground = foreground;
                    platform::reassert_above(&win);
                    // Where the keyboard goes back to when the island lets go,
                    // if it has it or may take it now (web.rs).
                    crate::web::foreground_moved(&app, foreground);
                }
                platform::follow_virtual_desktop(&win);
            }

            // Everything below reads the cursor, and the resting tick is exactly
            // the mode that does not. What it does instead is keep the resting
            // window reachable. A bar, or a strip that is not asleep, takes the
            // mouse whole, and down here nothing else would ever notice if it
            // stopped: hovering is the page's job, and a click-through window
            // hands the page nothing to hear. So this asks the window itself —
            // not the mirror, which is only what was last pushed — and gives the
            // mouse back to a window something left click-through. A cursor tick
            // gone stale across `set_collapsed` did exactly that (see
            // `cursor_click_through`); whatever does it next is caught here too,
            // within half a second.
            if !fast {
                if platform::CURSOR_POLL
                    && gate.wants_mouse_at_rest()
                    && platform::is_click_through(&win) == Some(true)
                {
                    let _ = win.set_ignore_cursor_events(false);
                    gate.note_ignoring(false);
                    if !repaired {
                        repaired = true;
                        crate::log::line(
                            "resting island had been left click-through — taking the mouse back"
                                .to_string(),
                        );
                    }
                }
                continue;
            }
            repaired = false;

            let Some((cx, cy)) = cursor_physical() else { continue };
            let dragging = { gate.drag.lock().unwrap().is_some() };

            // A pointer that has not moved has nothing new to say, and each of
            // the window's position, scale and size below is a question the
            // main thread has to wake up to answer: three times a tick, sixty
            // ticks a second, while the mouse sat still. It is the same answer
            // the move filter further down would give, a step earlier — but for
            // a window that moved under a still pointer, so the full path still
            // runs four times a second whatever the pointer does.
            if !dragging && last_physical == Some((cx, cy)) && ticks % 15 != 0 {
                continue;
            }
            last_physical = Some((cx, cy));

            let Ok(origin) = win.outer_position() else { continue };
            let scale = win.scale_factor().unwrap_or(1.0);

            // A picked-up island follows the pointer from here, ahead of the
            // move filter below: a drag that creeps a pixel at a time is
            // still a drag, and it must not be the one thing that stutters.
            if dragging {
                if left_button_down() {
                    drag_to(&app, &gate, (cx, cy));
                    continue;
                }
                let handle = app.clone();
                let _ = app.run_on_main_thread(move || finish_drag(&handle));
                continue;
            }

            let x = (cx - origin.x as f64) / scale;
            let y = (cy - origin.y as f64) / scale;
            let size = match win.inner_size() {
                Ok(s) => (s.width as f64 / scale, s.height as f64 / scale),
                Err(_) => (PANEL_W, PANEL_H),
            };
            if (x - last.0).abs() < 1.0 && (y - last.1).abs() < 1.0 {
                continue;
            }
            last = (x, y);

            // Click-through: the window only takes the mouse over the island
            // shape. A small entry margin means the flag is already off by the
            // time a moving cursor reaches a button.
            let r = *gate.rect.lock().unwrap();
            let on_island = r.w > 0.0
                && x >= r.x - HIT_MARGIN
                && x <= r.x + r.w + HIT_MARGIN
                && y >= r.y - HIT_MARGIN
                && y <= r.y + r.h + HIT_MARGIN;

            // A file being dragged has to be able to find us. WS_EX_TRANSPARENT
            // — what click-through is on Windows — hides the window from
            // WindowFromPoint, so OLE finds no drop target and shows the "no
            // drop" cursor. macOS has no such problem: AppKit delivers drags to
            // registered destinations whatever ignoresMouseEvents says. So while
            // a button is held anywhere over the panel, the whole panel takes
            // the mouse, which also makes the drop zone as forgiving as the Mac's.
            // A press may be the start of a drag: make sure the drop target is
            // ours before the file arrives.
            let down = left_button_down();
            if down && !was_down {
                let handle = app.clone();
                let _ = app.run_on_main_thread(move || platform::unblock_webview_drops(&handle));
            }
            was_down = down;

            let dragging = down
                && x >= 0.0
                && x <= size.0
                && y >= 0.0
                && y <= size.1;

            // Gone stale: this tick began on the open island, and the window has
            // shrunk to the bar or the strip since. Everything it measured was
            // the panel, so it has nothing to say about click-through — see
            // `cursor_click_through` — or about where the cursor is.
            if gate.collapsed.load(Ordering::Relaxed) {
                continue;
            }
            if let Some(ignore) = gate.cursor_click_through(on_island, dragging) {
                let _ = win.set_ignore_cursor_events(ignore);
            }

            let _ = win.emit("cursor", CursorPayload { x, y });
        }
    });
    if let Err(err) = started {
        crate::log::line(format!("thread cursor-poll failed to start — {err}"));
    }
}

/// The input region a collapsed window hands the mouse.
///
/// All of itself, because a collapsed window *is* whatever it shrank to — the
/// wake strip, or the resting bar. Never "the whole window" by asking the OS:
/// if the window ever fails to shrink (GTK refuses a non-resizable window below
/// its natural size, #44) the rest of it must not swallow clicks meant for the
/// screen behind it, so this takes the size `apply_geometry` asked for.
///
/// Nothing at all in standby: the point of the mode is that hovering the edge
/// does nothing and only a message reopens the island.
fn collapsed_region(asleep: bool, rest: (f64, f64)) -> (f64, f64, f64, f64) {
    if asleep {
        (0.0, 0.0, 0.0, 0.0)
    } else {
        (0.0, 0.0, rest.0, rest.1)
    }
}

/// Re-applies click-through after the window or the island changed shape.
///
/// With the cursor poll (Windows) the window takes the mouse again and the next
/// tick decides from the cursor. Without it (Linux) the input region is set to
/// the island itself, or to the whole of whatever the window shrank to while
/// collapsed — the wake strip, or the resting bar.
///
/// In standby neither hands the strip anything: the point of the mode is that
/// hovering the edge does nothing and only a message reopens the island.
pub fn refresh_click_through(app: &AppHandle, gate: &PollGate) {
    let asleep = gate.asleep();
    if platform::CURSOR_POLL {
        set_ignore_cursor(app, asleep);
        gate.note_ignoring(asleep);
        return;
    }
    let Some(win) = window(app) else { return };
    let region = if gate.collapsed.load(Ordering::Relaxed) {
        let rest = *gate.rest_size.lock().unwrap();
        Some(collapsed_region(asleep, rest))
    } else {
        let r = *gate.rect.lock().unwrap();
        if r.w <= 0.0 {
            // Nothing drawn yet: nothing takes the mouse.
            Some((0.0, 0.0, 0.0, 0.0))
        } else {
            let x0 = (r.x - HIT_MARGIN).max(0.0);
            let y0 = (r.y - HIT_MARGIN).max(0.0);
            let x1 = r.x + r.w + HIT_MARGIN;
            let y1 = r.y + r.h + HIT_MARGIN;
            Some((x0, y0, x1 - x0, y1 - y0))
        }
    };
    platform::set_input_region(&win, region);
}

pub fn set_ignore_cursor(app: &AppHandle, ignore: bool) {
    if let Some(win) = window(app) {
        let _ = win.set_ignore_cursor_events(ignore);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // The anchor arithmetic itself — the six spots, a dropped point, a dock —
    // is tested in anchor.rs, against the table the Swift suite writes. What is
    // left here is what this file adds to it.

    /// What a drop is stored as on a PC: `anchor::drop_position`, less the
    /// docks nothing here can place yet.
    mod dropping {
        use super::*;

        /// A 1080p screen with a 40 px taskbar along the bottom, the same as
        /// the Swift suite's.
        const SCREEN: Size = Size { w: 1920.0, h: 1080.0 };
        const WORK: Rect = Rect { x: 0.0, y: 0.0, w: 1920.0, h: 1040.0 };

        fn drop_at(x: f64, y: f64) -> String {
            stored_drop(Point { x, y }, SCREEN, WORK)
        }

        #[test]
        fn the_six_spots_still_snap() {
            for (x, y, want) in [
                (150.0, 16.0, "top-left"),
                (960.0, 16.0, "top-centre"),
                (1770.0, 16.0, "top-right"),
                (150.0, 1024.0, "bottom-left"),
                (960.0, 1024.0, "bottom-centre"),
                (1770.0, 1024.0, "bottom-right"),
            ] {
                assert_eq!(drop_at(x, y), want);
            }
        }

        /// The thing the zones must not do: an island let go along an edge but
        /// nowhere near a spot is still free, or free placement along that
        /// edge would have been quietly taken away.
        #[test]
        fn the_open_field_and_the_edges_between_the_spots_stay_free() {
            assert_eq!(drop_at(700.0, 500.0), "free:0.3646,0.4808");
            assert_eq!(drop_at(600.0, 16.0), "free:0.3125,0.0154");
        }

        /// TODO(dock placement): `left:0.5` once a dock can be placed.
        #[test]
        fn let_go_against_a_side_it_stays_where_it_was_let_go() {
            assert_eq!(drop_at(4.0, 520.0), "free:0.0021,0.5");
            assert!(matches!(parse_placement(&drop_at(4.0, 520.0)), Placement::Free { .. }));
            assert_eq!(drop_at(1915.0, 100.0), "free:0.9974,0.0962");
        }

        /// One written by a build that can place it, read by one that cannot.
        #[test]
        fn a_dock_lands_in_the_corner_an_older_build_puts_it_in() {
            assert_eq!(parse_placement("left:0.4"), Placement::Preset(Edge::Bottom, Align::Right));
            assert_eq!(parse_placement("free:banana"), Placement::Preset(Edge::Bottom, Align::Right));
            assert_eq!(parse_placement("free:2,-1"), Placement::Free { fx: 1.0, fy: 0.0 });
        }

        /// Hugging means touching: square corners a few pixels short of the
        /// edge read as a mistake, so the resting bar Settings keeps clear of
        /// is flush against it too.
        #[test]
        fn a_free_island_near_the_top_rests_flush_against_it() {
            let screen = ScreenInfo {
                x: 0.0,
                y: 0.0,
                width: SCREEN.w,
                height: SCREEN.h,
                scale: 1.0,
                work_x: 0.0,
                work_y: 0.0,
                work_width: WORK.w,
                work_height: WORK.h,
            };
            assert_eq!(
                resting_bar(&screen, "free:0.4,0.02"),
                RestingBar::Free { top: 0.0, bottom: REST_H, grows_down: true },
            );
            assert_eq!(
                resting_bar(&screen, "free:0.7,0.985"),
                RestingBar::Free { top: WORK.h - REST_H, bottom: WORK.h, grows_down: false },
            );
        }
    }

    /// The window the island rests in when it never folds away.
    ///
    /// The point of the resting bar is that it costs what a folded island cost:
    /// the window is small, so `set_collapsed` parks the cursor poll on the
    /// same condvar either way. What must not happen is the bar landing
    /// anywhere but the corner the panel and the wake strip land in.
    mod resting_bar {
        use super::*;

        /// 1920x1080 with a 40 px taskbar along the bottom, at 1x.
        const SCREEN: (i32, i32, i32, i32) = (0, 0, 1920, 1080);
        const WORK: (i32, i32, i32, i32) = (0, 0, 1920, 1040);

        fn px(fold: Fold) -> (u32, u32) {
            let (w, h) = preset_size(fold);
            (w as u32, h as u32)
        }

        #[test]
        fn the_preference_is_what_picks_the_bar() {
            // Open is open: the panel, whatever the preference says.
            assert_eq!(fold_of(false, false), Fold::Panel);
            assert_eq!(fold_of(false, true), Fold::Panel);
            // Folded. Off, it retracts into the edge and leaves the strip; on,
            // it never folds at all and the window is the bar it rests as.
            assert_eq!(fold_of(true, false), Fold::Strip);
            assert_eq!(fold_of(true, true), Fold::Bar);
        }

        /// Both small sizes park the poll, which is the whole reason to shrink.
        #[test]
        fn resting_is_as_small_as_folding() {
            let (bw, bh) = preset_size(Fold::Bar);
            let (pw, ph) = preset_size(Fold::Panel);
            assert!(bw * bh < pw * ph / 10.0);
            assert_eq!((bw, bh), (REST_W, REST_H));
        }

        /// Bottom right, next to the clock: the bar sits above the taskbar with
        /// the same 2 px of air the panel and the strip leave.
        #[test]
        fn the_bar_rests_in_the_corner_the_panel_opens_from() {
            let right = |fold| {
                let (pw, ph) = px(fold);
                preset_origin(Edge::Bottom, Align::Right, WORK, (pw, ph), 1.0)
            };
            let (bar_x, bar_y) = right(Fold::Bar);
            assert_eq!(bar_x, 1920 - REST_W as i32);
            assert_eq!(bar_y, 1040 - REST_H as i32 - BOTTOM_GAP as i32);
            // Flush with the panel's own right edge and bottom gap: opening is
            // the bar growing, not the island jumping and then growing.
            assert_eq!(bar_x + REST_W as i32, right(Fold::Panel).0 + PANEL_W as i32);
            assert_eq!(bar_y + REST_H as i32, right(Fold::Panel).1 + PANEL_H as i32);
            // And with the strip it replaces.
            assert_eq!(bar_x + REST_W as i32, right(Fold::Strip).0 + STRIP_W as i32);
        }

        /// At the top the island sits against the bezel itself, over a taskbar
        /// docked up there — so the whole display, and no gap.
        #[test]
        fn the_top_corners_press_against_the_bezel() {
            let (pw, ph) = px(Fold::Bar);
            assert_eq!(preset_origin(Edge::Top, Align::Left, SCREEN, (pw, ph), 1.0), (0, 0));
            assert_eq!(
                preset_origin(Edge::Top, Align::Right, SCREEN, (pw, ph), 1.0),
                (1920 - REST_W as i32, 0),
            );
            let centre = preset_origin(Edge::Top, Align::Centre, SCREEN, (pw, ph), 1.0);
            assert_eq!(centre.0 + REST_W as i32 / 2, 960);
        }

        /// Click-through while collapsed: the window hands the mouse all of
        /// itself, because all of itself is the island.
        #[test]
        fn a_collapsed_window_is_its_own_hit_area() {
            // The bar: every pixel of it, or Mochi would sit there with a dead
            // strip across most of its width — which is what the hard-coded
            // STRIP_W, STRIP_H region used to give it on Linux.
            assert_eq!(
                collapsed_region(false, preset_size(Fold::Bar)),
                (0.0, 0.0, REST_W, REST_H),
            );
            assert_eq!(
                collapsed_region(false, preset_size(Fold::Strip)),
                (0.0, 0.0, STRIP_W, STRIP_H),
            );
            // Standby: folded away and deaf, so not one pixel of it.
            assert_eq!(collapsed_region(true, preset_size(Fold::Strip)), (0.0, 0.0, 0.0, 0.0));
        }

        /// Standby and always visible, both set — which the settings window
        /// does not allow and a hand-edited settings.json does.
        ///
        /// The state machine already answers it: always visible keeps the
        /// island out of `hidden`, so it is never folded away and standby has
        /// no fold to hold. `asleep` has to say the same, or the bar would take
        /// the mouse, refuse the hover and open on a click all at once.
        #[test]
        fn a_resting_bar_is_not_folded_and_so_not_asleep() {
            let gate = PollGate::new();
            gate.collapsed.store(true, Ordering::Relaxed);
            gate.standby.store(true, Ordering::Relaxed);
            assert!(gate.asleep(), "folded away with standby on is asleep");
            gate.always_visible.store(true, Ordering::Relaxed);
            assert!(!gate.asleep(), "resting in its corner is not folded away");
        }

        /// What the poll does in each of the island's three lives.
        ///
        /// The middle one is the point. There used to be two modes, and a
        /// collapsed island took the parked one — which also parked the only
        /// watcher of the display layout, the only chance to put the window back
        /// on top of the topmost band, and the only thing that could follow the
        /// user to another virtual desktop. The island spent its whole life in
        /// the one mode where nothing was looking after it.
        #[test]
        fn a_resting_island_is_watched_and_a_hidden_one_is_not() {
            let gate = PollGate::new();

            gate.collapsed.store(false, Ordering::Relaxed);
            gate.settle(false);
            assert_eq!(gate.mode(), Watch::Live, "open, the cursor decides everything");

            gate.collapsed.store(true, Ordering::Relaxed);
            gate.settle(true);
            assert_eq!(
                gate.mode(),
                Watch::Resting,
                "folded but on screen, something still has to keep it reachable"
            );

            // Standby is the one collapsed state with nothing left to watch for:
            // the island answers no mouse there, so there is no reachability to
            // protect and the thread can cost nothing again.
            gate.standby.store(true, Ordering::Relaxed);
            gate.settle(true);
            assert_eq!(gate.mode(), Watch::Parked, "folded away and deaf is parked");

            // …unless it never folds away, in which case standby has no fold to
            // hold and the bar is still on screen waiting to be hovered.
            gate.always_visible.store(true, Ordering::Relaxed);
            gate.settle(true);
            assert_eq!(gate.mode(), Watch::Resting, "a resting bar is watched, standby or not");
        }

        /// The bar that froze. The island closes, the page collapses the
        /// window, and a cursor tick that began on the open panel ends after
        /// it — blocked on the main thread while `set_collapsed` ran there. It
        /// measured the panel, so the pointer is "off the island", and it used
        /// to turn the bar click-through just after `refresh_click_through` had
        /// handed it the mouse. No cursor tick runs at rest to undo it.
        #[test]
        fn a_stale_cursor_tick_leaves_the_resting_bar_the_mouse() {
            let gate = PollGate::new();
            gate.collapsed.store(false, Ordering::Relaxed);
            gate.note_ignoring(true);

            // `set_collapsed(true)`: shrunk, and handed the mouse whole.
            gate.collapsed.store(true, Ordering::Relaxed);
            gate.note_ignoring(false);

            // The tick that began before it, with the pointer somewhere else.
            assert_eq!(gate.cursor_click_through(false, false), None, "a stale tick pushes nothing");
            assert!(
                !gate.ignoring.load(Ordering::Relaxed),
                "and the bar still takes the mouse"
            );
        }

        /// Open, the cursor still decides, and the OS only hears of a change.
        #[test]
        fn an_open_island_still_follows_the_cursor() {
            let gate = PollGate::new();
            gate.collapsed.store(false, Ordering::Relaxed);
            gate.note_ignoring(false);

            assert_eq!(gate.cursor_click_through(true, false), None, "on the island, already taking it");
            assert_eq!(gate.cursor_click_through(false, false), Some(true), "off it, the mouse goes through");
            assert_eq!(gate.cursor_click_through(false, false), None, "and that is said once");
            assert_eq!(
                gate.cursor_click_through(false, true),
                Some(false),
                "a button held over the panel takes it back, for a file on its way in"
            );
            assert_eq!(gate.cursor_click_through(true, false), None, "back on the island, nothing to change");
        }

        /// What the resting tick keeps: every collapsed island that is awake
        /// takes the mouse, and the one that is asleep does not.
        #[test]
        fn a_resting_island_wants_the_mouse_unless_it_is_asleep() {
            let gate = PollGate::new();
            gate.collapsed.store(false, Ordering::Relaxed);
            assert!(!gate.wants_mouse_at_rest(), "open, that is the cursor tick's to decide");

            gate.collapsed.store(true, Ordering::Relaxed);
            assert!(gate.wants_mouse_at_rest(), "the wake strip takes the mouse");
            gate.always_visible.store(true, Ordering::Relaxed);
            assert!(gate.wants_mouse_at_rest(), "and so does the resting bar");

            gate.standby.store(true, Ordering::Relaxed);
            assert!(gate.wants_mouse_at_rest(), "standby has no fold to hold on a bar");
            gate.always_visible.store(false, Ordering::Relaxed);
            assert!(!gate.wants_mouse_at_rest(), "folded away in standby, only a message brings it back");
        }

        /// A display the island is not at the origin of, at 200%: the bar has
        /// to be placed in that display's pixels, not in the primary's.
        #[test]
        fn a_second_display_at_two_x_still_gets_its_own_corner() {
            let area = (1920, 0, 2560, 1400);
            let (w, h) = preset_size(Fold::Bar);
            let (pw, ph) = ((w * 2.0) as u32, (h * 2.0) as u32);
            let (x, y) = preset_origin(Edge::Bottom, Align::Right, area, (pw, ph), 2.0);
            assert_eq!(x, 1920 + 2560 - pw as i32);
            assert_eq!(y, 1400 - ph as i32 - (BOTTOM_GAP * 2.0) as i32);
        }
    }
}

#[cfg(test)]
mod welcome_tests {
    use super::*;

    /// A 1080p display with a 40 px taskbar along the bottom, at 100 %.
    const WORK: (i32, i32) = (0, 1040);

    #[test]
    fn it_hangs_under_an_island_at_the_top() {
        // At the top the placement area is the whole display.
        let y = welcome_top(Some((Edge::Top, 0, 1080)), 0, WORK, 620, 1.0);
        assert_eq!(y, REST_H as i32 + WELCOME_GAP as i32);
    }

    #[test]
    fn it_stands_on_an_island_at_the_bottom() {
        // At the bottom it is the work area, which the island rests on.
        let y = welcome_top(Some((Edge::Bottom, 0, 1040)), 0, WORK, 620, 1.0);
        assert_eq!(y + 620, 1040 - BOTTOM_GAP as i32 - REST_H as i32 - WELCOME_GAP as i32);
    }

    #[test]
    fn out_in_the_open_it_sits_near_the_top() {
        assert_eq!(welcome_top(None, 0, WORK, 620, 1.0), WELCOME_FALLBACK_TOP as i32);
    }

    #[test]
    fn it_never_leaves_the_work_area() {
        // 1366×768 at 125 %: a work area shorter than the window. The top wins.
        assert_eq!(welcome_top(Some((Edge::Bottom, 0, 720)), 0, (0, 720), 775, 1.25), 0);
        // A taskbar along the top: the welcome stays clear of it.
        assert!(welcome_top(Some((Edge::Top, 0, 1080)), 0, (48, 1032), 620, 1.0) >= 48);
    }

    #[test]
    fn the_gap_scales_with_the_display() {
        let y = welcome_top(Some((Edge::Top, 0, 2160)), 0, (0, 2080), 1240, 2.0);
        assert_eq!(y, (REST_H * 2.0) as i32 + (WELCOME_GAP * 2.0) as i32);
    }
}
