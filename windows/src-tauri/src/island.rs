// Island window: which display it is on and where on it, the three window
// sizes (full panel / wake strip / resting bar), carrying it somewhere else,
// click-through and the cursor poll.
//
// There is no notch on a PC, so the island is a black shape drawn against one
// edge of a display — bottom right by default, next to the clock — inside a
// borderless, transparent, always-on-top window that never takes focus. Which
// display is the displays mode's (displays.rs); where on it is that display's
// own spot, or the `position` every display starts from.

use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::Duration;

use serde::Serialize;
use tauri::{AppHandle, Emitter, Manager, Monitor, PhysicalPosition, PhysicalSize, Webview, Window};

use crate::anchor::{self, Point, Side};
use crate::displays::{self, DisplayInfo};
use crate::monitors::{self, Attached};
use crate::platform::{self, alt_down, cursor_physical, escape_down, left_button_down};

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

/// A docked island hidden: the strip it folds into along the side, as wide as
/// the Mac's (`islandSize`, hidden as a tab) and as long as the tab. Unlike the
/// wake strip it is drawn — black against the bezel — so it is the window too.
pub const DOCK_STRIP_W: f64 = 4.0;

/// How far a docked tab's handle reaches under it — `HANDLE_REACH` in
/// core/grab.ts and `tab::HANDLE_REACH`, which the arc's ink stays inside; it
/// never leaves the tab's width, so nothing is kept past its inner side.
const HANDLE_SLOP: f64 = 0.0;
const HANDLE_BAND: f64 = crate::tab::HANDLE_REACH;

/// The window a docked island rests in: the tab and its handle. The twin of
/// `dockRestSize` in core/fold.ts, which draws inside it.
pub const DOCK_REST_W: f64 = anchor::METRICS.tab.w + HANDLE_SLOP;
pub const DOCK_REST_H: f64 = anchor::METRICS.tab.h + HANDLE_BAND;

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

/// Where the island was put: one of the six spots, against a side, or anywhere
/// at all.
///
/// A dropped point and a dock are kept as fractions of the display's work area
/// rather than as pixels, so a display that changes resolution still finds the
/// island where it was put.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Placement {
    Preset(Edge, Align),
    /// The island's resting centre, as a fraction of the work area.
    Free { fx: f64, fy: f64 },
    /// Standing against a side as a tab; `fy` is the tab's centre, as a
    /// fraction of the work area's height.
    Dock { side: Side, fy: f64 },
}

/// Reads any of the three. `left:0.42` is a dock and `free:0.734,0.882` a
/// dropped point — asked in that order, as `anchor::resolve` asks; anything else
/// goes through `parse_position`, which already lands on the default when it
/// does not recognise what it was given.
pub fn parse_placement(position: &str) -> Placement {
    if let Some(d) = anchor::parse_dock(position) {
        return Placement::Dock { side: d.side, fy: d.fy };
    }
    if let Some(p) = anchor::parse_free(position) {
        return Placement::Free { fx: p.fx, fy: p.fy };
    }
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
#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct ScreenInfo {
    /// The display's key (monitors.rs): which of `display_positions` the
    /// island sits by, here. The page reads the same map with it.
    pub key: String,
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

impl IslandRect {
    /// Over the island, or close enough: a small entry margin means the flag is
    /// already off by the time a moving cursor reaches a button.
    fn near(&self, x: f64, y: f64) -> bool {
        self.w > 0.0
            && x >= self.x - HIT_MARGIN
            && x <= self.x + self.w + HIT_MARGIN
            && y >= self.y - HIT_MARGIN
            && y <= self.y + self.h + HIT_MARGIN
    }
}

/// The island in the hand, from the moment it lifts until it has landed.
///
/// For that long the island's window is a surface over the whole of one
/// display, and lets every click through: the page draws the carried island
/// and the zones on it, where the pointer is (`begin_carry`). No window of its
/// own for the zones, as the Mac has — a second always-on-top window would be
/// a second WebView2, a whole set of Edge processes, for the length of a drag.
#[derive(Clone, Debug)]
pub struct Carry {
    /// The display it was picked up on: what `displays::after_drop` swaps out.
    pub from: Option<String>,
    /// The carried island's centre, from the pointer, in logical px. The drop
    /// is aimed with both, as the Mac's is.
    pub offset: (f64, f64),
    /// The displays as they were at the lift. A carry does not outlive a change
    /// to them: the watchdog abandons it, as the Mac's `abandonCarry` does.
    pub displays: Vec<Attached>,
    /// Which of them the surface covers now. Windows moves it to the display
    /// under the pointer as it crosses; Linux has no pointer outside its own
    /// surface to follow, so a carry stays on the one output it began on.
    pub surface: usize,
    pub phase: CarryPhase,
    /// What the drop came to, once it has: said again to an end that arrives
    /// after it, so a page whose pointer-up lost the race to the poll's button
    /// still hears where the island went.
    pub dropped: Option<Dropped>,
    /// Split in two (Alt held): the half that stayed, on the display the carry
    /// began on. A resting copy stands for it there while the surface is over
    /// another display (`replicas::wanted`).
    pub twin: Option<Twin>,
    /// The walkthrough's own surface (src/island/dragTour.ts): the page moves
    /// the island on it by itself. The poll carries nothing — it only gives the
    /// mouse to the island and takes it back — and nothing is stored.
    pub demo: bool,
    /// On that surface, whether the person's own copies are put away: they are
    /// while it shows, and come back once it is their turn.
    pub alone: bool,
}

/// Where the half that stayed rests: which display, and the spot on it.
#[derive(Clone, PartialEq, Debug)]
pub struct Twin {
    pub key: String,
    pub position: String,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum CarryPhase {
    /// Following the pointer.
    Carrying,
    /// Put down: the page glides it into its spot on the surface, then asks for
    /// the window back (`settle_carry`). The number tells one landing from the
    /// next, for the timer that settles a landing nobody finished.
    Landing(u64),
}

/// What the page is told when the island lifts: the display the surface covers
/// and where the pointer is on it, both in that display's logical pixels.
#[derive(Serialize, Clone)]
pub struct CarryStart {
    pub screen: ScreenInfo,
    pub pointer: CursorPayload,
    /// The display it was picked up on, and every display's key, the main one
    /// first: what the page works out the free ones from.
    pub from: Option<String>,
    pub keys: Vec<String>,
}

/// What a drop came to: the spot stored for the display it was let go on, and
/// whether the page can glide the island there on the surface it is drawn on.
#[derive(Serialize, Clone, Debug)]
pub struct Dropped {
    pub position: String,
    pub screen: ScreenInfo,
    pub glide: bool,
    /// Not put down: sent back to where it was picked up. Nothing was stored.
    pub home: bool,
    /// A duplicate was put down, and the other half stayed where it was.
    pub copied: bool,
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
    /// Set from the lift until the island has landed — see `Carry`.
    pub carry: Mutex<Option<Carry>>,
    /// The key of the display the island was last placed on: where it stays
    /// while that display is attached and allowed (`live`), and what the
    /// watchdog compares the pointer's display against.
    pub live: Mutex<Option<String>>,
    /// Where the window was last put, physical px — x, y, width, height. Where
    /// the page's pointer is on the screen, where nothing else can say (Wayland).
    pub placed: Mutex<Option<(i32, i32, u32, u32)>>,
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
            carry: Mutex::new(None),
            live: Mutex::new(None),
            placed: Mutex::new(None),
        }
    }

    /// Whether the island is in the hand, or landing from it: the window is the
    /// carry's surface, and nothing else may move it, size it or decide what it
    /// lets through.
    pub fn carrying(&self) -> bool {
        self.carry.lock().unwrap().is_some()
    }

    /// Whether the window is the walkthrough's surface (`begin_stage`).
    pub fn on_stage(&self) -> bool {
        self.carry.lock().unwrap().as_ref().is_some_and(|c| c.demo)
    }

    /// The walkthrough shows one island: no copy but the one it makes.
    pub fn alone(&self) -> bool {
        self.carry.lock().unwrap().as_ref().is_some_and(|c| c.demo && c.alone)
    }

    /// The half that stayed, while the island in the hand is split in two.
    pub fn twin(&self) -> Option<Twin> {
        self.carry.lock().unwrap().as_ref().and_then(|c| c.twin.clone())
    }

    /// The click-through a cursor tick should push over the walkthrough's
    /// surface: the island takes the mouse, the rest of the display does not.
    /// `None` when nothing changes, as in `cursor_click_through`.
    fn stage_click_through(&self, on_island: bool) -> Option<bool> {
        let ignore = !on_island;
        (self.ignoring.swap(ignore, Ordering::Relaxed) != ignore).then_some(ignore)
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
    ///
    /// In the hand it is Live whatever else is true: on Windows the poll is
    /// what carries it, and what notices the button coming up.
    pub fn settle(&self, collapsed: bool) {
        self.set_mode(if !collapsed || self.carrying() {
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

// ── Which display ─────────────────────────────────────────────────────────────

/// The display the live island is on, and where it sits there.
#[derive(Clone)]
pub struct Live {
    pub display: Attached,
    /// That display's own spot, or the default (`Settings::position_on`).
    pub position: String,
}

/// The display the island is on: the one it was last placed on, while that one
/// is still attached and allowed, and otherwise where `displays::plan` sends it
/// — the display under the pointer, or the first allowed. What everything that
/// places the island asks.
pub fn live(app: &AppHandle) -> Option<Live> {
    plan_live(app, false, monitors::attached(app))
}

/// The watchdog's question: is the island where the pointer says it should be?
///
/// The same plan with the lock let go while nothing holds it: a card open, the
/// island in the hand, or its menu up, keeps it where it is (parity IC-G18) —
/// moving it then would take it out from under the hand — and the main display never
/// follows at all. A display that went away is left either way. `list` is the
/// displays as the watchdog has just read them.
fn follow(app: &AppHandle, list: Vec<Attached>) -> Option<Live> {
    plan_live(app, true, list)
}

fn plan_live(app: &AppHandle, follow: bool, list: Vec<Attached>) -> Option<Live> {
    let shared = app.try_state::<crate::Shared>()?;
    let locked = !follow
        || !shared.gate.collapsed.load(Ordering::Relaxed)
        || shared.gate.carrying()
        || crate::aside::menu_up();
    let (plan, remembered) = plan_for(&shared, &list, locked)?;
    let display = list.into_iter().nth(plan.live?)?;
    if remembered.as_deref() != Some(display.key.as_str()) {
        *shared.gate.live.lock().unwrap() = Some(display.key.clone());
        // Another display has the live island: the copies resting on the
        // others change with it (replicas.rs).
        crate::replicas::request(app);
    }
    let position = shared.settings.lock().unwrap().position_on(&display.key);
    Some(Live { display, position })
}

/// Which display has the live island and which rest a copy, as things stand —
/// moving nothing: the display it was last placed on while that one is
/// attached and allowed, otherwise where `displays::plan` would send it. What
/// the resting copies are laid out by (replicas.rs).
pub fn plan_now(app: &AppHandle, list: &[Attached]) -> Option<displays::Plan> {
    let shared = app.try_state::<crate::Shared>()?;
    plan_for(&shared, list, true).map(|(plan, _)| plan)
}

/// `displays::plan` over `list`, with the display the island was last placed
/// on — which is handed back as well, for whoever is about to move it.
fn plan_for(
    shared: &crate::Shared,
    list: &[Attached],
    locked: bool,
) -> Option<(displays::Plan, Option<String>)> {
    if list.is_empty() {
        return None;
    }
    // Read once, and let go of before anything else is locked.
    let (mode, selection) = {
        let s = shared.settings.lock().unwrap();
        (s.display_mode(), s.display_set())
    };
    let keys: Vec<String> = list.iter().map(|d| d.key.clone()).collect();
    // The rules were written in the Mac's y-up space; a PC's monitors are
    // y-down, and flipped they keep their top row (`displays::y_up`).
    let shown: Vec<DisplayInfo> = list
        .iter()
        .map(|d| DisplayInfo { id: None, frame: displays::y_up(d.frame()), name: String::new() })
        .collect();
    let cursor = cursor_physical().map(|(x, y)| displays::y_up_point(Point { x, y }));
    let remembered = shared.gate.live.lock().unwrap().clone();
    let live_on = remembered.as_ref().and_then(|k| keys.iter().position(|key| key == k));
    let plan = displays::plan(&shown, &keys, mode, &selection, cursor, live_on, locked);
    Some((plan, remembered))
}

/// A resting copy on `key`'s display was clicked, and the island page, having
/// put away what it could, asks to come over (replicas.rs, `claim`): the live
/// island goes to that display, at the spot it keeps, and the page is told
/// where it is now, so it can open there — the Mac's `summonIsland(to:)`.
///
/// Only to a display the island may be on, and not out of the hand.
pub fn move_to(app: &AppHandle, key: &str) -> Option<ScreenInfo> {
    let shared = app.try_state::<crate::Shared>()?;
    if !crate::island_live(app) || shared.gate.carrying() {
        return None;
    }
    let list = monitors::attached(app);
    let at = list.iter().position(|d| d.key == key)?;
    let allowed = {
        let s = shared.settings.lock().unwrap();
        let keys: Vec<String> = list.iter().map(|d| d.key.clone()).collect();
        displays::allowed(&keys, s.display_mode(), &s.display_set()).contains(&at)
    };
    if !allowed {
        return None;
    }
    *shared.gate.live.lock().unwrap() = Some(key.to_string());
    crate::log::line(format!("the island goes to {key}, where its resting copy was clicked"));
    let collapsed = shared.gate.collapsed.load(Ordering::Relaxed);
    apply_geometry(app, collapsed);
    refresh_click_through(app, &shared.gate);
    crate::web::reanchor(app);
    crate::replicas::request(app);
    Some(info_of(&list[at]))
}

/// What the page is told about a display: its key, and where it is, in its own
/// logical pixels.
pub fn info_of(d: &Attached) -> ScreenInfo {
    let m = &d.monitor;
    let scale = m.scale_factor();
    let p = m.position();
    let s = m.size();
    let a = m.work_area();
    ScreenInfo {
        key: d.key.clone(),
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

/// The display the island is on, for the page.
pub fn screen_info(app: &AppHandle) -> ScreenInfo {
    match live(app) {
        Some(l) => info_of(&l.display),
        None => ScreenInfo {
            key: String::new(),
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
/// keeps it by default. Out in the open, or against a side, there is no edge to
/// hang it from, so it sits near the top. `size` is the window's logical size.
pub fn welcome_origin(app: &AppHandle, size: (f64, f64)) -> Option<(i32, i32)> {
    let live = live(app)?;
    let m = &live.display.monitor;
    let scale = m.scale_factor();
    let w = (size.0 * scale).round() as i32;
    let h = (size.1 * scale).round() as i32;
    let work = m.work_area();
    let anchor = match parse_placement(&live.position) {
        Placement::Preset(edge, _) => {
            let (_, ay, _, ah) = placement_area(m, edge);
            Some((edge, ay, ah))
        }
        Placement::Free { .. } | Placement::Dock { .. } => None,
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
        // Against a side it is the tab, read the way the Mac reads it to place
        // a window beside it: in the upper half, what opens hangs under it.
        Placement::Dock { side, fy } => {
            let (aw, ah) = (screen.work_width, screen.work_height);
            let tab = crate::tab::live();
            let g = anchor::dock_geometry(side, fy, aw, ah, &anchor::METRICS.with_tab(tab));
            let centre = g.win_y + g.off_y;
            RestingBar::Free {
                top: centre - tab.h / 2.0,
                bottom: centre + tab.h / 2.0,
                grows_down: centre < ah / 2.0,
            }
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

/// Places and sizes the window, on the display the island is on (`live`), at
/// that display's spot.
///
/// `collapsed` is the island saying it has nothing open; the `always_visible`
/// preference says it never folds away. Together they pick one of the three
/// sizes in `Fold` — and the two smaller ones both park the cursor poll, which
/// is the point of shrinking at all.
///
/// Not while the island is in the hand: the window is the carry's surface until
/// it has landed, and `settle_carry` places it then.
pub fn apply_geometry(app: &AppHandle, collapsed: bool) {
    let Some(shared) = app.try_state::<crate::Shared>() else { return };
    if shared.gate.carrying() {
        return;
    }
    let Some(win) = window(app) else { return };
    let always_visible = shared.settings.lock().unwrap().always_visible;
    // `live` already falls back from the display the island was on to the one
    // under the pointer and from there to the first allowed, so None here means
    // the OS reported no displays at all. There is nothing to place the island
    // against, and leaving it where it was is the only answer — but it leaves a
    // line, because from the outside this is the island having vanished.
    let Some(live) = live(app) else {
        crate::log::line("no display to place the island on — leaving it where it is".to_string());
        return;
    };
    let m = &live.display.monitor;

    let scale = m.scale_factor();
    let fold = fold_of(collapsed, always_visible);
    // Wayland puts a layer surface on an output of its own choosing unless it
    // is told which: the one the island is on. A no-op everywhere else.
    platform::set_layer_monitor(&win, logical_frame(&live.display));

    let (x, y, pw, ph, lw, lh) = match parse_placement(&live.position) {
        Placement::Preset(edge, align) => {
            let (lw, lh) = preset_size(fold);
            let pw = (lw * scale).round().max(1.0) as u32;
            let ph = (lh * scale).round().max(1.0) as u32;

            let area = placement_area(m, edge);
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
        Placement::Dock { side, fy } => {
            // Against a side, in the work area: a vertical taskbar is a bezel
            // the tab stands against rather than one it covers.
            let a = m.work_area();
            let (aw, ah) = (a.size.width as f64 / scale, a.size.height as f64 / scale);
            let (lw, lh, lx, ly) = dock_window(side, fy, aw, ah, fold);
            platform::set_layer_side(&win, side, ly);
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
        *shared.gate.rest_size.lock().unwrap() = (lw, lh);
    }
    *shared.gate.placed.lock().unwrap() = Some((x, y, pw, ph));

    // GTK never sizes a non-resizable window below its natural size (200 px
    // here), so on Linux the 6 px wake strip would stay a 200 px block. tao
    // re-applies the config's `resizable: false` after the first configure, so
    // this is asked every time, just before the resize. Undecorated, the window
    // still offers the user nothing to resize it by. (Found by @YossiYad, #44.)
    #[cfg(target_os = "linux")]
    let _ = win.set_resizable(true);
    #[cfg(target_os = "linux")]
    platform::place(&win, x, y, pw, ph);
    let _ = win.set_size(PhysicalSize::new(pw, ph));
    let _ = win.set_position(PhysicalPosition::new(x, y));
    // Moving across displays can rescale the window: re-assert the physical size.
    let _ = win.set_size(PhysicalSize::new(pw, ph));
    let _ = win.set_always_on_top(true);
}

/// The window of a docked island, in logical px inside the work area — width,
/// height, x, y — for one fold.
///
/// Open, it is the panel `anchor::dock_geometry` centres on the tab, against
/// the bezel and clamped to the work area. At rest it is the tab and its
/// handle, and hidden the strip along the side, both from the tab's top. The
/// handle hangs under the tab, as on the Mac, but never out of the work area:
/// a tab at the bottom of the screen would put it over the taskbar, and a
/// window there takes the clicks meant for the clock. So it is cut short
/// instead, which on a Mac never comes up — the Dock is not where its clock is.
fn dock_window(side: Side, fy: f64, aw: f64, ah: f64, fold: Fold) -> (f64, f64, f64, f64) {
    // The tab the page is drawing: as tall as what it holds (tab.rs).
    let tab = crate::tab::live();
    let g = anchor::dock_geometry(side, fy, aw, ah, &anchor::METRICS.with_tab(tab));
    let tab_top = g.win_y + g.off_y - tab.h / 2.0;
    let against = |w: f64| if side == Side::Left { 0.0 } else { aw - w };
    match fold {
        Fold::Panel => (PANEL_W, PANEL_H, g.win_x, g.win_y),
        Fold::Strip => (DOCK_STRIP_W, tab.h, against(DOCK_STRIP_W), tab_top),
        Fold::Bar => {
            let h = (tab.h + HANDLE_BAND).min(ah - tab_top).max(tab.h);
            (DOCK_REST_W, h, against(DOCK_REST_W), tab_top)
        }
    }
}

/// A display's frame in its own logical pixels, rounded — what GDK measures an
/// output in, and so what tells Wayland which output a surface belongs on.
pub(crate) fn logical_frame(d: &Attached) -> (i32, i32, i32, i32) {
    let (f, s) = (d.frame(), d.scale());
    (
        (f.x / s).round() as i32,
        (f.y / s).round() as i32,
        (f.w / s).round() as i32,
        (f.h / s).round() as i32,
    )
}

// ── Carrying the island ───────────────────────────────────────────────────────
//
// Pressed in the middle of an open card's header, on the resting island or on a
// docked tab's handle, and moved 4 px: the page lifts it (core/grab.ts), folds
// it into its resting bar under the hand and asks for `begin_carry`. From then
// on the window is a surface over the whole of the display under the pointer,
// letting every click through, and the page draws the carried island and the
// zones on it. Let go, and `end_carry` works out where it landed — the same
// `drop_position` the Mac stores, from the pointer and the carried centre — and
// keeps it for that display; the page glides the island into its spot and then
// asks for the window back, `settle_carry`.
//
// On Windows the poll carries it: it reads the cursor and the button sixty
// times a second already, so it tells the page where the pointer is, moves the
// surface to the next display as the pointer crosses, and puts the island down
// itself if the page's pointer-up never arrives. Linux has no global cursor and
// no pointer outside its own surface, so there the page drives the whole carry
// from its own events, and a carry stays on the output it began on.

/// How long a landing may take before Rust gives the window back by itself —
/// for a page that reloaded mid-glide, or is gone.
const LANDING_LIMIT: Duration = Duration::from_millis(2000);

/// How long the half that stays takes to get home (`mitosis`'s split, and a
/// little over).
const PARTING: Duration = Duration::from_millis(600);

/// Tells one landing from the next, for the timer above.
static LANDINGS: AtomicU64 = AtomicU64::new(1);

/// Picks the island up.
///
/// `offset` is where the carried island's centre is from the pointer, and
/// `pointer` where the press is inside the window — both logical px. The
/// pointer is only read where the OS cannot say where the cursor is (Linux),
/// and is turned into the screen's pixels by where the window was put.
pub fn begin_carry(app: &AppHandle, offset: (f64, f64), pointer: (f64, f64)) -> Option<CarryStart> {
    let shared = app.try_state::<crate::Shared>()?;
    // Out of the walkthrough's surface it can be taken like any other time:
    // that surface becomes the carry's.
    if !crate::is_enabled(app) || (shared.gate.carrying() && !shared.gate.on_stage()) {
        return None;
    }
    let win = window(app)?;
    let displays = monitors::attached(app);
    if displays.is_empty() {
        return None;
    }
    let from = shared.gate.live.lock().unwrap().clone();
    let at = match cursor_physical() {
        Some(at) => at,
        None => {
            let (x, y, _, _) = (*shared.gate.placed.lock().unwrap())?;
            let scale = win.scale_factor().unwrap_or(1.0);
            (x as f64 + pointer.0 * scale, y as f64 + pointer.1 * scale)
        }
    };
    let under = displays.iter().position(|d| d.holds(at.0, at.1));
    let on = from.as_ref().and_then(|k| displays.iter().position(|d| &d.key == k));
    // Windows follows the pointer; Linux keeps the output the window is on,
    // which is the only one its surface can be told about.
    let surface = if platform::CURSOR_POLL { under.or(on) } else { on.or(under) }.unwrap_or(0);
    let display = displays[surface].clone();

    // Windows: through to whatever is behind it before it grows. A surface the
    // size of the display that took the mouse would take every click on it,
    // and the poll reads the pointer without the window's help. Linux reads the
    // pointer from the page alone, so there the surface takes it — the button
    // is down for as long as that lasts — and lets it go the moment the button
    // comes up (`end_carry`).
    if platform::CURSOR_POLL {
        let_through(app, &win, &shared.gate);
    } else {
        platform::set_input_region(&win, None);
    }
    cover(&win, &shared.gate, &display);
    let keys = keys_of(&displays);
    let staged = {
        let mut slot = shared.gate.carry.lock().unwrap();
        let staged = slot.is_some();
        *slot = Some(Carry {
            from: from.clone(),
            offset,
            displays,
            surface,
            phase: CarryPhase::Carrying,
            dropped: None,
            twin: None,
            demo: false,
            alone: false,
        });
        staged
    };
    // The walkthrough's copy was only ever shown, and theirs are back.
    if staged {
        crate::replicas::request(app);
    }
    // The poll carries it on Windows, and a resting island has parked it.
    shared.gate.set_mode(Watch::Live);

    let f = display.frame();
    let scale = display.scale();
    Some(CarryStart {
        screen: info_of(&display),
        pointer: CursorPayload { x: (at.0 - f.x) / scale, y: (at.1 - f.y) / scale },
        from,
        keys,
    })
}

fn keys_of(displays: &[Attached]) -> Vec<String> {
    displays.iter().map(|d| d.key.clone()).collect()
}

/// Alt pressed or let go with the island in the hand: the page split it in two,
/// or joined it again. `position` is where the half that stayed rests — the
/// walkthrough's, which stores none — or, from a real carry, wherever that
/// display keeps the island.
pub fn split_carry(app: &AppHandle, split: bool, position: Option<String>) {
    let Some(shared) = app.try_state::<crate::Shared>() else { return };
    {
        let mut slot = shared.gate.carry.lock().unwrap();
        let Some(c) = slot.as_mut() else { return };
        if c.phase != CarryPhase::Carrying {
            return;
        }
        // The walkthrough's island is on the display it is shown on, wherever it
        // set out from.
        let here = if c.demo { Some(c.displays[c.surface].key.clone()) } else { c.from.clone() };
        let twin = here.filter(|_| split).map(|key| {
            let position = position
                .unwrap_or_else(|| shared.settings.lock().unwrap().position_on(&key));
            Twin { key, position }
        });
        if c.twin == twin {
            return;
        }
        c.twin = twin;
    }
    if !split {
        crate::replicas::request(app);
        return;
    }
    // The page draws the half until it is home, and until the surface leaves
    // that display: the copy's window comes up under it once it is there. The
    // copies are worked out when it does, so a pair joined in between has none.
    let handle = app.clone();
    let _ = std::thread::Builder::new().name("parting".into()).spawn(move || {
        std::thread::sleep(PARTING);
        crate::replicas::request(&handle);
    });
}

/// The walkthrough begins, or takes its surface again after a real carry: the
/// window is the whole of the display the live island is on, and stays so until
/// `settle_carry`. Nothing it does there is stored.
pub fn begin_stage(app: &AppHandle, alone: bool) -> Option<CarryStart> {
    let shared = app.try_state::<crate::Shared>()?;
    if !crate::is_enabled(app) {
        return None;
    }
    // Not out of the hand; after a drop, yes: that is how it goes on.
    let held = shared
        .gate
        .carry
        .lock()
        .unwrap()
        .as_ref()
        .is_some_and(|c| !c.demo && c.phase == CarryPhase::Carrying);
    if held {
        return None;
    }
    let win = window(app)?;
    let displays = monitors::attached(app);
    if displays.is_empty() {
        return None;
    }
    let from = shared.gate.live.lock().unwrap().clone();
    let surface =
        from.as_ref().and_then(|k| displays.iter().position(|d| &d.key == k)).unwrap_or(0);
    let display = displays[surface].clone();
    let from = Some(display.key.clone());
    let keys = keys_of(&displays);
    let_through(app, &win, &shared.gate);
    cover(&win, &shared.gate, &display);
    *shared.gate.carry.lock().unwrap() = Some(Carry {
        from: from.clone(),
        offset: (0.0, 0.0),
        displays,
        surface,
        phase: CarryPhase::Carrying,
        dropped: None,
        twin: None,
        demo: true,
        alone,
    });
    shared.gate.set_mode(Watch::Live);
    crate::replicas::request(app);
    Some(CarryStart { screen: info_of(&display), pointer: CursorPayload { x: 0.0, y: 0.0 }, from, keys })
}

/// The walkthrough's surface over another display, as the island crosses to it.
pub fn stage_onto(app: &AppHandle, key: &str) -> Option<ScreenInfo> {
    let shared = app.try_state::<crate::Shared>()?;
    let win = window(app)?;
    let display = {
        let mut slot = shared.gate.carry.lock().unwrap();
        let c = slot.as_mut().filter(|c| c.demo)?;
        let next = c.displays.iter().position(|d| d.key == key)?;
        c.surface = next;
        c.displays[next].clone()
    };
    cover(&win, &shared.gate, &display);
    Some(info_of(&display))
}

/// The window lets everything through: the poll's click-through on Windows,
/// an empty input region on Linux — before the surface shrinks, so no click
/// lands on it in between.
fn let_through(app: &AppHandle, win: &Window, gate: &PollGate) {
    if platform::CURSOR_POLL {
        set_ignore_cursor(app, true);
        gate.note_ignoring(true);
    } else {
        platform::set_input_region(win, Some((0.0, 0.0, 0.0, 0.0)));
    }
}

/// Makes the window the whole of one display: the carry's surface.
fn cover(win: &Window, gate: &PollGate, d: &Attached) {
    let f = d.frame();
    let (x, y, w, h) = (f.x as i32, f.y as i32, f.w.max(1.0) as u32, f.h.max(1.0) as u32);
    platform::set_layer_monitor(win, logical_frame(d));
    platform::set_layer_fill(win);
    #[cfg(target_os = "linux")]
    let _ = win.set_resizable(true);
    let _ = win.set_size(PhysicalSize::new(w, h));
    let _ = win.set_position(PhysicalPosition::new(x, y));
    // Across displays the scale can change under it: re-assert the size.
    let _ = win.set_size(PhysicalSize::new(w, h));
    *gate.placed.lock().unwrap() = Some((x, y, w, h));
}

/// What the poll needs of a carry, sixty times a second.
struct CarryView {
    phase: CarryPhase,
    surface: usize,
    displays: Vec<Attached>,
    demo: bool,
}

fn carry_view(gate: &PollGate) -> Option<CarryView> {
    let slot = gate.carry.lock().unwrap();
    let c = slot.as_ref()?;
    Some(CarryView { phase: c.phase, surface: c.surface, displays: c.displays.clone(), demo: c.demo })
}

/// The pointer crossed onto another display mid-carry: the surface goes with
/// it, and the page hears which display it is drawing on now.
fn carry_onto(app: &AppHandle, next: usize) {
    let Some(shared) = app.try_state::<crate::Shared>() else { return };
    let Some(win) = window(app) else { return };
    let display = {
        let mut slot = shared.gate.carry.lock().unwrap();
        let Some(c) = slot.as_mut() else { return };
        // Asked again by a tick that ran before the last move landed.
        if c.phase != CarryPhase::Carrying || c.demo || c.surface == next || next >= c.displays.len() {
            return;
        }
        c.surface = next;
        c.displays[next].clone()
    };
    cover(&win, &shared.gate, &display);
    let _ = app.emit_to(WINDOW_LABEL, "carry-surface", info_of(&display));
}

/// Puts the island down where it was let go.
///
/// `point` is the page's pointer on the surface, in logical px — only read
/// where the OS cannot say where the cursor is (Linux). Harmless if the island
/// is not in the hand: the page's pointer-up and the poll's button can both
/// arrive, and the second is told what the first came to.
pub fn end_carry(app: &AppHandle, point: Option<(f64, f64)>) -> Option<Dropped> {
    finish_carry(app, point, false)
}

/// Escape, with the island in the hand: it goes back to where it was picked up,
/// and nothing is stored — the Mac's `goHome`.
pub fn cancel_carry(app: &AppHandle) -> Option<Dropped> {
    finish_carry(app, None, true)
}

fn finish_carry(app: &AppHandle, point: Option<(f64, f64)>, cancelled: bool) -> Option<Dropped> {
    let shared = app.try_state::<crate::Shared>()?;
    let landing = LANDINGS.fetch_add(1, Ordering::Relaxed);
    let carry = {
        let mut slot = shared.gate.carry.lock().unwrap();
        // The walkthrough's island is nobody's to put down.
        let c = slot.as_mut().filter(|c| !c.demo)?;
        if c.phase != CarryPhase::Carrying {
            return c.dropped.clone();
        }
        c.phase = CarryPhase::Landing(landing);
        c.clone()
    };
    let win = window(app);
    if let Some(win) = &win {
        let_through(app, win, &shared.gate);
    }
    if cancelled {
        return go_home(app, &carry, landing);
    }
    let surface = &carry.displays[carry.surface];
    let at = match (cursor_physical(), point) {
        (Some(at), _) => at,
        (None, Some((x, y))) => {
            let f = surface.frame();
            (f.x + x * surface.scale(), f.y + y * surface.scale())
        }
        // Nowhere to say it was let go: it goes back where it was.
        (None, None) => {
            abandon_carry(app);
            place_again(app);
            return None;
        }
    };
    // The display it was let go over; in the gap between two, the one it was
    // being carried on.
    let target_i = carry.displays.iter().position(|d| d.holds(at.0, at.1)).unwrap_or(carry.surface);
    let target = &carry.displays[target_i];
    let keys = keys_of(&carry.displays);
    // Split in two and let go where there already is one — the display it came
    // from included: there is nothing to put down there, and it joins the half
    // that stayed.
    if carry.twin.is_some() {
        let taken = {
            let s = shared.settings.lock().unwrap();
            displays::occupied(&keys, s.display_mode(), &s.display_set(), carry.from.as_deref())
        };
        if taken.contains(&target.key) {
            return go_home(app, &carry, landing);
        }
    }
    let copied = carry.twin.is_some();
    let (screen, work) = target.layout();
    let f = target.frame();
    let scale = target.scale();
    let pointer = Point { x: (at.0 - f.x) / scale, y: (at.1 - f.y) / scale };
    let centre = Point { x: pointer.x + carry.offset.0, y: pointer.y + carry.offset.1 };
    let position = stored_drop(pointer, centre, screen, work);

    let updated = {
        let mut s = shared.settings.lock().unwrap();
        s.display_positions.insert(target.key.clone(), position.clone());
        let (was, chosen, from) = (s.display_mode(), s.display_set(), carry.from.as_deref());
        // Put down on a display outside the choice: the drop wins. A duplicate
        // adds its display to those that had one.
        let (mode, selection) = if copied {
            displays::duplicating(was, &chosen, &keys, from, &target.key)
        } else {
            displays::after_drop(was, &chosen, &keys, from, &target.key)
        };
        s.display_mode = mode.name().to_string();
        s.display_selection = selection.into_iter().collect();
        s.mirror_screen();
        s.clone()
    };
    if let Err(err) = crate::settings::save(&updated) {
        crate::log::line(format!("could not save the island's new place — {err}"));
    }
    *shared.gate.live.lock().unwrap() = Some(target.key.clone());
    crate::log::line(format!(
        "{} on {} at {position}",
        if copied { "duplicated" } else { "dropped" },
        target.key
    ));
    // The half that stayed is an ordinary resting copy from here on.
    if let Some(c) = shared.gate.carry.lock().unwrap().as_mut() {
        c.twin = None;
    }
    let _ = app.emit("settings-changed", updated);
    // A spot of its own on that display, maybe another display, maybe another
    // choice of displays: the resting copies follow.
    crate::replicas::request(app);

    // Let go on the display the surface covers, the page glides the island into
    // its spot there; over another, the window has to move first, so it lands.
    let dropped = Dropped {
        position,
        screen: info_of(target),
        glide: target_i == carry.surface,
        home: false,
        copied,
    };
    landed(app, landing, dropped)
}

/// Back to where it was picked up: nothing is stored, the surface goes over that
/// display again if it had left it, and the page flies the island to its spot
/// there. Two halves join on the way, so the resting copy goes at once.
fn go_home(app: &AppHandle, carry: &Carry, landing: u64) -> Option<Dropped> {
    let shared = app.try_state::<crate::Shared>()?;
    let home = carry
        .from
        .as_ref()
        .and_then(|k| carry.displays.iter().position(|d| &d.key == k))
        .unwrap_or(carry.surface);
    let display = carry.displays[home].clone();
    if let Some(c) = shared.gate.carry.lock().unwrap().as_mut() {
        c.twin = None;
        c.surface = home;
    }
    if home != carry.surface {
        if let Some(win) = window(app) {
            cover(&win, &shared.gate, &display);
        }
    }
    if carry.twin.is_some() {
        crate::replicas::request(app);
    }
    let position = shared.settings.lock().unwrap().position_on(&display.key);
    crate::log::line(format!("back to {} at {position}", display.key));
    let dropped =
        Dropped { position, screen: info_of(&display), glide: true, home: true, copied: false };
    landed(app, landing, dropped)
}

/// Tells the page what the drop came to, and gives the window back by itself if
/// the page never asks for it.
fn landed(app: &AppHandle, landing: u64, dropped: Dropped) -> Option<Dropped> {
    let shared = app.try_state::<crate::Shared>()?;
    if let Some(c) = shared.gate.carry.lock().unwrap().as_mut() {
        c.dropped = Some(dropped.clone());
    }
    let _ = app.emit_to(WINDOW_LABEL, "island-dropped", dropped.clone());

    let handle = app.clone();
    let _ = std::thread::Builder::new().name("landing".into()).spawn(move || {
        std::thread::sleep(LANDING_LIMIT);
        let on_main = handle.clone();
        let _ = handle.run_on_main_thread(move || {
            let Some(shared) = on_main.try_state::<crate::Shared>() else { return };
            let stale = {
                let mut slot = shared.gate.carry.lock().unwrap();
                let stale = slot.as_ref().is_some_and(|c| c.phase == CarryPhase::Landing(landing));
                if stale {
                    *slot = None;
                }
                stale
            };
            if stale {
                crate::log::line("a landing nobody finished — the island goes back by itself".to_string());
                place_again(&on_main);
            }
        });
    });
    Some(dropped)
}

/// The glide is over: the window becomes the island's again, at its new spot.
/// `collapsed` is what the page now wants it to be — the fold it would have
/// asked for with `set_collapsed`.
pub fn settle_carry(app: &AppHandle, collapsed: bool) {
    let Some(shared) = app.try_state::<crate::Shared>() else { return };
    let carry = shared.gate.carry.lock().unwrap().take();
    // The walkthrough ends on the display its surface is over.
    if let Some(c) = carry.as_ref().filter(|c| c.demo) {
        *shared.gate.live.lock().unwrap() = c.displays.get(c.surface).map(|d| d.key.clone());
    }
    shared.gate.collapsed.store(collapsed, Ordering::Relaxed);
    place_again(app);
    if carry.is_some_and(|c| c.demo || c.twin.is_some()) {
        crate::replicas::request(app);
    }
}

/// The displays changed mid-carry. A taskbar sliding out, or one moved, only
/// moves the work area, and the zones are drawn again for it; a display gone,
/// added, moved or rescaled takes the surface and the zones with it, and the
/// island goes back where it was.
fn carry_displays_changed(app: &AppHandle, now: Vec<Attached>) {
    let Some(shared) = app.try_state::<crate::Shared>() else { return };
    let surface = {
        let mut slot = shared.gate.carry.lock().unwrap();
        let Some(c) = slot.as_mut() else { return };
        let same = c.displays.len() == now.len()
            && c.displays.iter().zip(&now).all(|(a, b)| {
                a.key == b.key && a.frame() == b.frame() && a.scale() == b.scale()
            });
        if same {
            c.displays = now;
            Some(c.displays[c.surface].clone())
        } else {
            None
        }
    };
    match surface {
        Some(display) => {
            let _ = app.emit_to(WINDOW_LABEL, "carry-surface", info_of(&display));
        }
        None => {
            if abandon_carry(app) {
                place_again(app);
            }
        }
    }
}

/// A carry that cannot finish — the island switched off, the displays changed
/// under it: the page is told to stop drawing it, and the caller puts the
/// window back where it was. Whether there was one.
pub fn abandon_carry(app: &AppHandle) -> bool {
    let Some(shared) = app.try_state::<crate::Shared>() else { return false };
    let Some(carry) = shared.gate.carry.lock().unwrap().take() else { return false };
    if carry.demo || carry.twin.is_some() {
        crate::replicas::request(app);
    }
    crate::log::line("carry abandoned".to_string());
    let _ = app.emit_to(WINDOW_LABEL, "carry-abandoned", ());
    true
}

/// The window back to the island, at its spot, with the mouse and the poll
/// settled for it.
fn place_again(app: &AppHandle) {
    let Some(shared) = app.try_state::<crate::Shared>() else { return };
    let collapsed = shared.gate.collapsed.load(Ordering::Relaxed);
    apply_geometry(app, collapsed);
    refresh_click_through(app, &shared.gate);
    shared.gate.settle(collapsed);
    crate::web::reanchor(app);
}

/// What a drop at `pointer`, carrying the island's resting centre at `centre`,
/// is stored as, in the logical pixels of the display it landed on: `screen` is
/// that display's size and `work` its work area, both from its top-left.
///
/// `anchor::drop_position`, the Mac's rule: the zone under the pointer when
/// there is one, the carried centre otherwise. PC metrics and rules.
fn stored_drop(pointer: Point, centre: Point, screen: anchor::Size, work: anchor::Rect) -> String {
    anchor::drop_position(pointer, centre, screen, work, &anchor::METRICS, &anchor::RULES_PC)
}

/// The display the island is on, as the watchdog compares it: which one, and
/// its place, size, work area and scale. Any change means placing it again —
/// the work area included, because a bottom-anchored island rests on the
/// taskbar, so moving it, resizing it or turning auto-hide on moves the island.
type ScreenKey = (String, (i32, i32, u32, u32), (i32, i32, u32, u32), u64);

fn screen_key(d: &Attached) -> ScreenKey {
    let m = &d.monitor;
    let (p, s, a) = (m.position(), m.size(), m.work_area());
    (
        d.key.clone(),
        (p.x, p.y, s.width, s.height),
        (a.position.x, a.position.y, a.size.width, a.size.height),
        m.scale_factor().to_bits(),
    )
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
        // Where the pointer was last said to be on a carry's surface, whether
        // Alt was last said to be held over it, and Escape as it was last read:
        // one already down when the island lifts was meant for something else.
        let mut carried = (f64::MIN, f64::MIN);
        let mut split: Option<bool> = None;
        let mut escape = true;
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
            // where the island actually spends its life. And the pointer moves
            // to another display, which in the modes that follow it is where
            // the island goes — but not while a card is open or it is in the
            // hand (`follow`).
            if watching {
                // Every page hears of a change to the displays themselves, and
                // the resting copies are laid out on them again.
                let (displays, displays_changed) = monitors::refresh(&app);
                if displays_changed {
                    crate::replicas::request(&app);
                }
                if gate.carrying() {
                    if displays_changed {
                        let handle = app.clone();
                        let _ = app.run_on_main_thread(move || carry_displays_changed(&handle, displays));
                    }
                } else if let Some(now) = follow(&app, displays) {
                    let now_key = screen_key(&now.display);
                    if last_screen.as_ref() != Some(&now_key) {
                        let first = last_screen.is_none();
                        last_screen = Some(now_key);
                        if !first {
                            crate::log::line(format!(
                                "display layout changed — repositioning on {}",
                                now.display.key
                            ));
                            // With the screen, not bare: a dropped point is a
                            // fraction of the work area, and the display's key
                            // says which spot is its own, so the page cannot
                            // draw the island until it knows both.
                            let info = info_of(&now.display);
                            let _ = app.emit_to(WINDOW_LABEL, "screen-changed", info);
                        }
                    }
                }
            }

            let Some(win) = window(&app) else { continue };

            // Windows gives a window no lasting place in the stacking order and
            // no membership of more than one virtual desktop, so the island has
            // to be put back by hand. Both are no-ops on the platforms whose
            // compositors promise it instead.
            if watching {
                // The resting copies are always-on-top windows too, with the
                // same two ways of being lost (replicas.rs).
                let copies = crate::replicas::windows(&app);
                let foreground = platform::foreground_window();
                if foreground != last_foreground {
                    last_foreground = foreground;
                    // The copies first, so the island is the one left on top:
                    // a carry's surface covers their displays.
                    for copy in &copies {
                        platform::reassert_above(copy);
                    }
                    platform::reassert_above(&win);
                    // The words and the map are beside the island, and over
                    // its surface while it is the whole display.
                    for aside in crate::aside::windows(&app) {
                        platform::reassert_above(&aside);
                    }
                    // Where the keyboard goes back to when the island lets go,
                    // if it has it or may take it now (web.rs).
                    crate::web::foreground_moved(&app, foreground);
                }
                platform::follow_virtual_desktop(&win);
                for beside in copies.iter().chain(&crate::aside::windows(&app)) {
                    platform::follow_virtual_desktop(beside);
                }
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

            // In the hand, the poll is what carries it, ahead of everything
            // below: the window is the surface, and lets every click through
            // until the island has landed.
            if let Some(carry) = carry_view(&gate) {
                // The walkthrough moves the island itself. All it needs from
                // here is the mouse over the island and nowhere else, so it can
                // be taken at any moment and everything around it still works.
                if carry.demo {
                    split = None;
                    escape = true;
                    let d = &carry.displays[carry.surface];
                    let (f, scale) = (d.frame(), d.scale());
                    let r = *gate.rect.lock().unwrap();
                    if let Some(ignore) =
                        gate.stage_click_through(r.near((cx - f.x) / scale, (cy - f.y) / scale))
                    {
                        let _ = win.set_ignore_cursor_events(ignore);
                    }
                    continue;
                }
                if carry.phase != CarryPhase::Carrying {
                    // Landing: the page glides it, then asks for the window back.
                    continue;
                }
                let pressed = escape_down();
                if pressed && !escape {
                    escape = true;
                    let handle = app.clone();
                    let _ = app.run_on_main_thread(move || {
                        let _ = cancel_carry(&handle);
                    });
                    continue;
                }
                escape = pressed;
                // Said on a change alone, and ahead of the button: let go with
                // Alt still down, the drop is a duplicate's.
                let alt = alt_down();
                if split != Some(alt) {
                    split = Some(alt);
                    let _ = win.emit("carry-split", alt);
                }
                if !left_button_down() {
                    // The page's pointer-up is the drop. This is for the one it
                    // never hears — capture lost to a window that moved under it.
                    let handle = app.clone();
                    let _ = app.run_on_main_thread(move || {
                        let _ = end_carry(&handle, None);
                    });
                    continue;
                }
                if let Some(next) = carry.displays.iter().position(|d| d.holds(cx, cy)) {
                    if next != carry.surface {
                        let handle = app.clone();
                        let _ = app.run_on_main_thread(move || carry_onto(&handle, next));
                    }
                }
                let d = &carry.displays[carry.surface];
                let (f, scale) = (d.frame(), d.scale());
                let at = ((cx - f.x) / scale, (cy - f.y) / scale);
                if at != carried {
                    carried = at;
                    let _ = win.emit("cursor", CursorPayload { x: at.0, y: at.1 });
                }
                continue;
            }
            carried = (f64::MIN, f64::MIN);
            split = None;
            escape = true;

            // A pointer that has not moved has nothing new to say, and each of
            // the window's position, scale and size below is a question the
            // main thread has to wake up to answer: three times a tick, sixty
            // ticks a second, while the mouse sat still. It is the same answer
            // the move filter further down would give, a step earlier — but for
            // a window that moved under a still pointer, so the full path still
            // runs four times a second whatever the pointer does.
            if last_physical == Some((cx, cy)) && ticks % 15 != 0 {
                continue;
            }
            last_physical = Some((cx, cy));

            let Ok(origin) = win.outer_position() else { continue };
            let scale = win.scale_factor().unwrap_or(1.0);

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
            // shape.
            let r = *gate.rect.lock().unwrap();
            let on_island = r.near(x, y);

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
///
/// Nothing while the island is in the hand: the carry decides what its surface
/// lets through, and `settle_carry` comes back here once it has landed.
pub fn refresh_click_through(app: &AppHandle, gate: &PollGate) {
    // The walkthrough's surface takes the mouse over the island alone: the
    // poll's to say on Windows, the region's here.
    let stage = !platform::CURSOR_POLL && gate.on_stage();
    if gate.carrying() && !stage {
        return;
    }
    let asleep = gate.asleep();
    if platform::CURSOR_POLL {
        set_ignore_cursor(app, asleep);
        gate.note_ignoring(asleep);
        return;
    }
    let Some(win) = window(app) else { return };
    let region = if gate.collapsed.load(Ordering::Relaxed) && !stage {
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

    /// What a drop is stored as on a PC: `anchor::drop_position`, with the PC's
    /// metrics and rules.
    mod dropping {
        use super::*;
        use crate::anchor::{Rect, Size};

        /// A 1080p screen with a 40 px taskbar along the bottom, the same as
        /// the Swift suite's.
        const SCREEN: Size = Size { w: 1920.0, h: 1080.0 };
        const WORK: Rect = Rect { x: 0.0, y: 0.0, w: 1920.0, h: 1040.0 };

        /// Let go with the island centred on the pointer.
        fn drop_at(x: f64, y: f64) -> String {
            stored_drop(Point { x, y }, Point { x, y }, SCREEN, WORK)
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

        /// Against a side it docks there, where the pointer is along it.
        #[test]
        fn let_go_against_a_side_it_docks_there() {
            assert_eq!(drop_at(4.0, 520.0), "left:0.5");
            assert_eq!(parse_placement(&drop_at(4.0, 520.0)), Placement::Dock { side: Side::Left, fy: 0.5 });
            assert_eq!(drop_at(1915.0, 100.0), "right:0.0962");
        }

        /// The pointer says which zone, the carried centre where it lands out
        /// in the open — the Mac's two points, not one.
        #[test]
        fn the_pointer_aims_and_the_centre_lands() {
            // Held by its right end, the bar is let go with the pointer in the
            // bottom-right zone and its centre well outside it: the zone wins.
            let pointer = Point { x: 1890.0, y: 1020.0 };
            let centre = Point { x: 1760.0, y: 1020.0 };
            assert_eq!(stored_drop(pointer, centre, SCREEN, WORK), "bottom-right");
            // Out in the open, what is stored is where the island is, not the hand.
            let pointer = Point { x: 700.0, y: 500.0 };
            let centre = Point { x: 600.0, y: 500.0 };
            assert_eq!(stored_drop(pointer, centre, SCREEN, WORK), "free:0.3125,0.4808");
        }

        /// One written by a newer build, or by hand, reads as somewhere.
        #[test]
        fn anything_unknown_lands_in_the_default_corner() {
            assert_eq!(parse_placement("left:0.4"), Placement::Dock { side: Side::Left, fy: 0.4 });
            assert_eq!(parse_placement("left:banana"), Placement::Preset(Edge::Bottom, Align::Right));
            assert_eq!(parse_placement("free:banana"), Placement::Preset(Edge::Bottom, Align::Right));
            assert_eq!(parse_placement("free:2,-1"), Placement::Free { fx: 1.0, fy: 0.0 });
        }

        /// Hugging means touching: square corners a few pixels short of the
        /// edge read as a mistake, so the resting bar Settings keeps clear of
        /// is flush against it too.
        #[test]
        fn a_free_island_near_the_top_rests_flush_against_it() {
            let screen = ScreenInfo {
                key: "w:test".into(),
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

        /// A docked island's windows — open, at rest and hidden — against
        /// either side, in the work area's logical px.
        #[test]
        fn a_docked_island_stands_against_its_side() {
            let (aw, ah) = (1920.0, 1040.0);
            let tab = anchor::METRICS.tab;
            // Halfway down the left: the tab's top is half a tab above the middle.
            let (w, h, x, y) = dock_window(Side::Left, 0.5, aw, ah, Fold::Bar);
            assert_eq!((w, h, x), (DOCK_REST_W, DOCK_REST_H, 0.0));
            assert_eq!(y, ah / 2.0 - tab.h / 2.0);
            // Hidden, the strip along the same side, from the same top.
            assert_eq!(dock_window(Side::Left, 0.5, aw, ah, Fold::Strip), (DOCK_STRIP_W, tab.h, 0.0, y));
            // On the right, flush with the right edge.
            let (w, _, x, _) = dock_window(Side::Right, 0.5, aw, ah, Fold::Bar);
            assert_eq!(x + w, aw);
            // Open, the panel against the bezel and centred on the tab.
            let (pw, ph, px, py) = dock_window(Side::Right, 0.5, aw, ah, Fold::Panel);
            assert_eq!((pw, ph), (PANEL_W, PANEL_H));
            assert_eq!(px + pw, aw);
            assert_eq!(py + ph / 2.0, ah / 2.0);
            // At the very bottom the handle is cut short rather than hung over
            // the taskbar, whose clicks the window would take.
            let (_, h, _, y) = dock_window(Side::Left, 1.0, aw, ah, Fold::Bar);
            assert_eq!(y + h, ah);
            assert_eq!(h, tab.h);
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
