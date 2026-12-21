//! The ring on a real machine: its thread, its window, and the `Host` the
//! engine asks (engine.rs).
//!
//! One thread owns the engine and hears everything through one channel: the
//! trigger from the mouse hook or the shortcut, clicks and keys while the
//! ring is open, the page saying it has painted. While the ring is open that
//! thread also wakes sixty times a second to follow the pointer — the Mac's
//! display link — and while it is closed it sleeps on the channel: nothing of
//! a closed ring runs, here or in the page.
//!
//! The window covers the display the ring opened on, as the Mac's panel does,
//! and never takes the keyboard or the foreground: it is built unfocusable
//! and never focused (replicas.rs says why that matters with several
//! webviews). Keys reach the ring through a keyboard hook that exists only
//! while the ring has asked for them (input_windows.rs), so the app the user
//! was in keeps the caret it had, and bringing another forward afterwards is
//! one step rather than a negotiation.
//!
//! Under Wayland nothing outside a window says where the pointer is, so the
//! order is the other way round there (`Message::Summon`): the desktop's
//! shortcut puts the window up empty, the page says where the pointer is the
//! moment its surface is under it, and the ring opens at that point. From
//! then on the window reports the pointer and its page the keys.
//!
//! It listens when Settings says so (`appRing` in settings.json, `apply`),
//! and in a debug build when NOTCHY_RING names a trigger.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

use tauri::{AppHandle, Emitter, Manager, PhysicalPosition, PhysicalSize, WebviewUrl, WebviewWindowBuilder};

use super::catalog as c;
use super::engine::{self, Appearance, Choice, FanButton, FanRun, Host, RingCore};
use super::fans::{self, MascotAction, Presence};
use super::input;
use super::geometry::{Point, Rect};
use super::gesture::{Input, Source};
use super::items::{self, Composition, Group, Item, Kind, Mascot, Pin, Titles};
use super::navigator::Key;
use super::prefs::{RingPin, RingSettings};
use super::actions;
use super::apps;
use super::protocol::{RingFanItem, RingLine, RingPatch, RingSnapshot};
use super::windows::Window as RingWindow;
use std::collections::HashMap;
use crate::{i18n, log, monitors};

/// The ring's window and webview. Named in capabilities/default.json.
pub const WINDOW_LABEL: &str = "app-ring";

/// What the ring's thread hears.
pub enum Message {
    /// A trigger went down or came up: where, in physical pixels, and when.
    Trigger { source: Source, down: bool, x: f64, y: f64, t: f64 },
    /// Another button went down while the ring is open, in physical pixels.
    Click { x: f64, y: f64, right: bool },
    /// The same from the ring's own page, in its own pixels.
    PageClick { x: f64, y: f64, right: bool },
    Key(Key),
    /// Ctrl+, while the ring has the keyboard.
    OpenSettings,
    /// The listener was put back: a release may have gone unheard.
    InputReset,
    /// The page has drawn the ring it was last shown.
    Painted(u64),
    /// The ring's page has loaded and is listening.
    PageReady,
    /// The desktop's shortcut went down or came up, where nothing says where
    /// the pointer is (Wayland): when.
    Summon { down: bool, t: f64 },
    /// Where the pointer is over the ring's own window, and how large that
    /// is, in its pixels (Wayland).
    SurfacePointer { x: f64, y: f64, width: f64, height: f64 },
    /// The island's pills, or what is playing, changed.
    Pills,
    /// A window's picture, taken for opening `generation`.
    Picture { handle: u64, url: String, generation: u64 },
    /// The wheel turned over the ring's page, in rows (positive: down).
    Wheel(f64),
    /// An entry of the menu was chosen, by its id, or the menu was put away.
    Menu(Option<String>),
    /// Debug: open the ring in the middle of the main display, for clicking.
    Preview,
    /// Notchy was turned off, or is quitting.
    Close,
}

/// What the island's page says of its pills — `RingPills` in
/// windows/src/core/appRing/protocol.ts. Only what the controller reads; the
/// ring's page is handed the whole of it, as it came.
#[derive(serde::Deserialize, Clone, Debug, Default)]
#[serde(rename_all = "camelCase")]
struct Pills {
    #[serde(default)]
    pills: Vec<Pill>,
    #[serde(default)]
    music: Music,
    #[serde(default, rename = "whatsappNeedsQR")]
    whatsapp_needs_qr: bool,
    #[serde(default)]
    unread: usize,
    /// For each pill that can be written to: the people recently written
    /// with, as the island knows them now. A pill that is here with nobody
    /// still offers "New message…".
    #[serde(default)]
    people: std::collections::HashMap<String, Vec<Person>>,
}

/// Somebody on a fan: who they are, and their face.
#[derive(serde::Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase", default)]
struct Person {
    /// Their id on their service, which is what choosing them hands back.
    id: String,
    name: String,
    initials: String,
    /// Their picture, as an image address, when the service has one.
    avatar: Option<String>,
    accent: Option<String>,
}

#[derive(serde::Deserialize, Clone, Debug, Default)]
#[serde(rename_all = "camelCase")]
struct Pill {
    id: String,
    #[serde(default)]
    title: String,
    #[serde(default)]
    presence: String,
}

#[derive(serde::Deserialize, Clone, Debug, Default)]
#[serde(rename_all = "camelCase", default)]
struct Music {
    has_track: bool,
    playing: bool,
    title: Option<String>,
    artist: Option<String>,
    artwork: Option<String>,
    skip_back: u32,
    skip_forward: u32,
}

/// The last the island said, kept whether or not a ring is listening, so one
/// that starts later knows what the island already told.
static PILLS: Mutex<Option<(serde_json::Value, Pills)>> = Mutex::new(None);

static SENDER: OnceLock<Mutex<Option<Sender<Message>>>> = OnceLock::new();
static OPEN: AtomicBool = AtomicBool::new(false);
/// A menu is up over the ring. Read by the hook: while it is, other buttons
/// go to the ring's window, whose page is where the menu is.
static MENU: AtomicBool = AtomicBool::new(false);

/// Whether a menu is up over the ring.
pub fn menu_open() -> bool {
    MENU.load(Ordering::Relaxed)
}

/// One line of a slot's menu, as the page draws it.
#[derive(serde::Serialize, Clone, Debug)]
struct MenuEntry {
    id: &'static str,
    /// In the user's language already.
    title: String,
    checked: bool,
    /// A rule above this entry.
    separator: bool,
}

/// A slot's menu: where the pointer was, in the page's own pixels, and what
/// it offers.
#[derive(serde::Serialize, Clone, Debug)]
struct MenuShown {
    x: f64,
    y: f64,
    entries: Vec<MenuEntry>,
}
static START: OnceLock<Instant> = OnceLock::new();

/// Hands the ring's thread something to hear. Nothing happens when there is
/// no ring: the hook and the page may outlive it by a moment.
pub fn send(message: Message) {
    if let Some(slot) = SENDER.get() {
        if let Ok(guard) = slot.lock() {
            if let Some(tx) = guard.as_ref() {
                let _ = tx.send(message);
            }
        }
    }
}

/// Whether the ring is on screen. Read by the hook for every button, so it
/// is a flag rather than a question to the thread.
pub fn is_open() -> bool {
    OPEN.load(Ordering::Relaxed)
}

/// Seconds since the ring's clock started: what presses are dated with.
pub fn now() -> f64 {
    START.get_or_init(Instant::now).elapsed().as_secs_f64()
}

/// Starts the ring's thread, once. The window is built by it, off the main
/// thread, where a webview built inside a command would come up blank.
pub fn start(app: &AppHandle) {
    let slot = SENDER.get_or_init(|| Mutex::new(None));
    let Ok(mut guard) = slot.lock() else { return };
    if guard.is_some() {
        return;
    }
    let (tx, rx) = mpsc::channel();
    *guard = Some(tx);
    drop(guard);
    let _ = now();
    let app = app.clone();
    let spawned = std::thread::Builder::new().name("app-ring".into()).spawn(move || run(app, rx));
    if let Err(err) = spawned {
        log::line(format!("app ring: no thread — {err}"));
    }
}

/// A display in the ring's terms: where its window goes, and how the
/// pointer's pixels become the ring's.
#[derive(Clone, Copy, Debug)]
struct Space {
    /// The display, in physical pixels.
    x: f64,
    y: f64,
    width: f64,
    height: f64,
    scale: f64,
    /// Its work area, in the ring's space.
    work: Rect,
}

impl Space {
    fn to_ring(&self, x: f64, y: f64) -> Point {
        Point { x: (x - self.x) / self.scale, y: (y - self.y) / self.scale }
    }
}

/// The display a physical point is on, or the main one.
fn space_at(app: &AppHandle, x: f64, y: f64) -> Option<Space> {
    let attached = monitors::attached(app);
    let found = attached.iter().find(|m| m.holds(x, y)).or_else(|| attached.first())?;
    let frame = found.frame();
    let (_, work) = found.layout();
    Some(Space {
        x: frame.x,
        y: frame.y,
        width: frame.w,
        height: frame.h,
        scale: found.scale().max(0.1),
        work: Rect { x: work.x, y: work.y, width: work.w, height: work.h },
    })
}

struct Machine {
    app: AppHandle,
    space: Option<Space>,
    /// When the window is to be hidden: the page's own fade first.
    hide_at: Option<Instant>,
    /// The press that opened the ring, to say how long the first frame took.
    pressed_at: Option<Instant>,
    /// How much of that had gone when the page was told what to draw.
    told_after: Option<Duration>,
    /// A ring being drawn out of sight: since when, and until when at most.
    rehearsing: Option<(Instant, Instant)>,
    /// A ring asked for and not yet opened: its window is up, waiting to be
    /// told where the pointer is.
    summons: Option<Summons>,
    /// The page's own size, as it last said.
    page_size: Option<(f64, f64)>,
    showing: u64,
    pills: Pills,
    /// Whether the output has a volume to set, asked when the pointer
    /// arrives on Now Playing rather than for every frame it stays there.
    has_volume: bool,
    /// The ring's settings as they were when it last opened.
    prefs: RingSettings,
    /// What the menu that is up is about.
    menu: Option<Item>,
    /// The people the open fan was built with. Kept until another fan opens:
    /// a list refreshed meanwhile is for the next time, since one that
    /// changed under the pointer would move every button after it.
    fan_people: Vec<Person>,
}

/// A press that came without a place (`Message::Summon`).
struct Summons {
    source: Source,
    /// When it went down, and when it came back up if it already has.
    t: f64,
    up: Option<f64>,
    since: Instant,
}

/// How long a summoned ring waits to be told where the pointer is before it
/// opens in the middle of its window: a pointer that is on another display
/// will never be reported by this one.
const SUMMONS_WAIT: Duration = Duration::from_millis(300);

/// How long a rehearsal may wait for the page to say it has drawn.
const REHEARSAL_LIMIT: Duration = Duration::from_secs(6);
/// And how long it goes on after that: the frames of a ring arriving.
const REHEARSAL_TAIL: Duration = Duration::from_millis(400);

impl Machine {
    /// Has the page draw a ring where nobody sees it, as soon as it says it
    /// is listening.
    ///
    /// The first ring a page draws costs what no later one does. Under X, on
    /// a display with no graphics card, it was on screen 2.2 s after the
    /// press, and the ones after it in 70 to 150 ms — as quick after half a
    /// minute of nothing as straight away. Showing the empty window ahead of
    /// time changed nothing: it is the drawing that is slow, not the window.
    /// So the page draws what a press would show, on a window the size it
    /// will have, beyond the corner every display starts from; the first
    /// ring anyone sees then takes 0.5 to 0.7 s there. What is left of it was
    /// not moved by keeping the window mapped out of sight instead of hidden,
    /// nor by leaving a pixel of the rehearsal on the screen: both were tried
    /// and measured. Windows' first ring is as quick as its tenth and
    /// rehearses nothing (`input::rehearses`).
    ///
    /// Under Wayland a window cannot be put off the screen, and there the
    /// first ring was worse: asked for and held three seconds, it never
    /// appeared. So the rehearsal is on the screen and is not seen — the page
    /// draws it all but transparent (appRing/main.ts) and the window lets the
    /// pointer through for as long as it lasts.
    fn rehearse(&mut self, core: &RingCore) {
        if !input::rehearses() || core.is_open() || self.hide_at.is_some() || self.rehearsing.is_some() || self.summons.is_some() {
            return;
        }
        let Some(win) = self.window() else { return };
        let on_screen = input::page_says();
        let space = if on_screen {
            self.page_space()
        } else {
            let attached = monitors::attached(&self.app);
            let Some(main) = attached.first() else { return };
            let frame = main.frame();
            let Some(space) = space_at(&self.app, frame.x + frame.w / 2.0, frame.y + frame.h / 2.0) else { return };
            space
        };
        let snapshot = engine::rehearsal(self, space.work);
        if on_screen {
            input::takes_pointer(false);
        } else {
            let (width, height) = (space.width.round().max(1.0), space.height.round().max(1.0));
            let _ = win.set_position(PhysicalPosition::new(-(width as i32) - 64, -(height as i32) - 64));
            let _ = win.set_size(PhysicalSize::new(width as u32, height as u32));
        }
        let _ = win.show();
        self.tell_pills();
        self.emit("ring-show", snapshot);
        let now = Instant::now();
        // Nobody waits on one that is in nobody's way: it gets longer there.
        let limit = if on_screen { REHEARSAL_LIMIT * 4 } else { REHEARSAL_LIMIT };
        self.rehearsing = Some((now, now + limit));
    }

    /// Puts a rehearsal away, drawn or not: a press does not wait for one.
    fn end_rehearsal(&mut self) {
        if self.rehearsing.take().is_none() {
            return;
        }
        self.emit("ring-hide", false);
        if let Some(win) = self.window() {
            let _ = win.hide();
        }
        if input::page_says() {
            input::takes_pointer(true);
        }
    }

    /// A press with no place: the window goes up empty, and the ring opens
    /// when it is told where the pointer is (`begin`).
    fn summon(&mut self, source: Source, t: f64) {
        self.pressed_at = Some(Instant::now());
        self.read_prefs();
        input::forget_pointer();
        self.summons = Some(Summons { source, t, up: None, since: Instant::now() });
        self.hide_at = None;
        if let Some(win) = self.ensure_window() {
            let _ = win.show();
        }
    }

    /// The ring's window as the space the ring is laid out in: the page's
    /// own pixels, from its own corner.
    fn page_space(&self) -> Space {
        let (width, height) = self.page_size.unwrap_or_else(|| {
            let main = monitors::attached(&self.app).first().map(|m| (m.frame(), m.scale().max(0.1)));
            main.map(|(f, scale)| (f.w / scale, f.h / scale)).unwrap_or((1280.0, 800.0))
        });
        Space { x: 0.0, y: 0.0, width, height, scale: 1.0, work: Rect { x: 0.0, y: 0.0, width, height } }
    }

    /// Hands the page the island's pills as they were last said.
    fn tell_pills(&self) {
        if let Ok(guard) = PILLS.lock() {
            if let Some((raw, _)) = guard.as_ref() {
                self.emit("ring-pills", raw.clone());
            }
        }
    }

    fn put_menu_away(&mut self) {
        if self.menu.take().is_some() {
            MENU.store(false, Ordering::Relaxed);
            self.emit("ring-menu", None::<MenuShown>);
        }
    }

    /// What a slot's menu offers — `AppRingController.showMenu`. Empty for a
    /// slot that has none.
    fn menu_for(&self, item: &Item) -> Vec<MenuEntry> {
        let lang = self.language();
        let entry = |id: &'static str, key: &str| MenuEntry { id, title: i18n::t(&lang, key), checked: false, separator: false };
        let after_rule = |mut e: MenuEntry| {
            e.separator = true;
            e
        };
        match item.kind {
            Kind::App => {
                let id = item.app_id.as_deref().unwrap_or(&item.id);
                let mut entries = if item.is_running {
                    vec![entry("open", "Show"), entry("hide", "Minimize"), entry("quit", "Quit")]
                } else {
                    vec![entry("open", "Open")]
                };
                let pinned = self.prefs.pinned.iter().any(|p| p.id == id);
                let mut ruled = false;
                // What the taskbar keeps is on the ring already.
                if item.group != Group::Start || pinned {
                    let mut keep = after_rule(entry("keep", "Keep in Ring"));
                    keep.checked = pinned;
                    entries.push(keep);
                    ruled = true;
                }
                // The file manager is the one fixed point: it stays.
                if id != apps::home_id() {
                    let remove = entry("remove", "Remove from Ring");
                    entries.push(if ruled { remove } else { after_rule(remove) });
                }
                // Where the program is: a file to show on Windows. On Linux
                // an app is a launcher entry, and its folder says nothing.
                if cfg!(windows) && (item.path.is_some() || std::path::Path::new(id).is_absolute()) {
                    entries.push(after_rule(entry("reveal", "Show in File Explorer")));
                }
                entries
            }
            Kind::Folder => vec![entry("open", "Open"), entry("remove", "Remove from Ring")],
            Kind::Trash => vec![entry("open", "Open")],
            Kind::Notchy => vec![entry("settings", "Radial menu settings…")],
            Kind::Clipboard => vec![entry("open", "Open"), entry("settings", "Radial menu settings…")],
            Kind::Mascot => vec![entry("open", "Open"), entry("remove", "Remove from Ring")],
            Kind::More => Vec::new(),
        }
    }

    /// Changes the ring's settings from the ring itself: saved, and said to
    /// every page, the way Settings' own changes are.
    fn change_settings(&mut self, change: impl FnOnce(&mut RingSettings)) {
        let Some(shared) = self.app.try_state::<crate::Shared>() else { return };
        let updated = {
            let Ok(mut settings) = shared.settings.lock() else { return };
            change(&mut settings.app_ring);
            settings.clone()
        };
        self.prefs = updated.app_ring.clone();
        if let Err(err) = crate::settings::save(&updated) {
            log::line(format!("app ring: could not save its settings — {err}"));
        }
        let _ = self.app.emit("settings-changed", updated);
    }

    /// The ring's settings as they are now.
    fn read_prefs(&mut self) {
        if let Some(shared) = self.app.try_state::<crate::Shared>() {
            if let Ok(settings) = shared.settings.lock() {
                self.prefs = settings.app_ring.clone();
            }
        }
    }

    /// Takes in what the island last said, and hands the page its copy.
    fn read_pills(&mut self) {
        let Ok(guard) = PILLS.lock() else { return };
        let Some((raw, pills)) = guard.as_ref() else { return };
        self.pills = pills.clone();
        let raw = raw.clone();
        drop(guard);
        self.emit("ring-pills", raw);
    }

    fn pill(&self, id: &str) -> Option<&Pill> {
        self.pills.pills.iter().find(|p| p.id == id)
    }

    /// What a pill's fan needs to know, right now. `people` is how many
    /// faces it has: the open fan's own count, or what the island knows now.
    fn context(&self, pill: &str, people: Option<usize>) -> fans::Context {
        let mut c = fans::Context {
            presence: self.pill(pill).map(|p| Presence::named(&p.presence)).unwrap_or_default(),
            ..Default::default()
        };
        if let Some(known) = self.pills.people.get(pill) {
            c.composes = true;
            c.people = people.unwrap_or(known.len());
        }
        if pill == fans::MUSIC {
            c.has_track = self.pills.music.has_track;
            c.has_volume = self.has_volume;
        }
        if pill == fans::WHATSAPP {
            c.needs_qr = self.pills.whatsapp_needs_qr;
        }
        if pill == fans::NOTIFICATIONS {
            c.unread = self.pills.unread;
        }
        c
    }

    /// A pill's fan as the ring draws it, with `people` for its faces. Same
    /// buttons in the same order every time it is asked, so one rebuilt
    /// after a press moves nothing.
    fn buttons(&self, pill: &str, people: &[Person]) -> Vec<FanButton> {
        fans::fan(pill, &self.context(pill, Some(people.len())))
            .into_iter()
            .filter_map(|entry| {
                if entry.action == MascotAction::Person {
                    let person = people.get(entry.index)?;
                    return Some(FanButton {
                        face: RingFanItem {
                            id: format!("person:{}", entry.index),
                            title: person.name.clone(),
                            translatable: false,
                            symbol: None,
                            icon: person.avatar.clone(),
                            available: entry.available,
                            initials: Some(person.initials.clone()),
                            accent: person.accent.clone(),
                            window: None,
                        },
                        keeps_open: false,
                        run: FanRun::Mascot { action: entry.action.raw().to_string(), person: Some(person.id.clone()) },
                    });
                }
                Some(self.button(entry))
            })
            .collect()
    }

    /// One of a fan's own buttons — everything but a face.
    fn button(&self, entry: fans::Entry) -> FanButton {
        let music = &self.pills.music;
        // The symbol as things stand: what a press of Play / Pause would do,
        // and how far each skip goes.
        let symbol = match entry.action {
            MascotAction::PlayPause => if music.playing { "pause.fill" } else { "play.fill" }.to_string(),
            MascotAction::SeekBack => fans::seek_symbol(music.skip_back, false),
            MascotAction::SeekForward => fans::seek_symbol(music.skip_forward, true),
            other => other.icon().to_string(),
        };
        FanButton {
            face: RingFanItem {
                id: entry.action.raw().to_string(),
                title: entry.action.title().to_string(),
                translatable: true,
                symbol: Some(symbol),
                icon: None,
                available: entry.available,
                initials: None,
                accent: None,
                window: None,
            },
            keeps_open: entry.action.keeps_open(),
            run: FanRun::Mascot { action: entry.action.raw().to_string(), person: None },
        }
    }

    fn language(&self) -> String {
        i18n::current()
    }

    fn window(&self) -> Option<tauri::WebviewWindow> {
        self.app.get_webview_window(WINDOW_LABEL)
    }

    fn emit<T: serde::Serialize + Clone>(&self, event: &str, payload: T) {
        let _ = self.app.emit_to(WINDOW_LABEL, event, payload);
    }

    /// Builds the window if there is none. Hidden, unfocused and unfocusable,
    /// in the island's own WebView2 environment with the island's arguments.
    fn ensure_window(&self) -> Option<tauri::WebviewWindow> {
        if let Some(win) = self.window() {
            return Some(win);
        }
        let builder = WebviewWindowBuilder::new(&self.app, WINDOW_LABEL, WebviewUrl::App("app-ring.html".into()))
            .additional_browser_args(crate::BROWSER_ARGS)
            .title("Notchy")
            .inner_size(400.0, 400.0)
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
        match builder.build() {
            Ok(win) => {
                crate::web::keep_hosting(&win);
                input::prepare(&win);
                win.on_window_event(|event| {
                    if let tauri::WindowEvent::CloseRequested { api, .. } = event {
                        api.prevent_close();
                    }
                });
                Some(win)
            }
            Err(err) => {
                log::line(format!("app ring: no window — {err}"));
                None
            }
        }
    }

    fn hide_window(&mut self) {
        self.hide_at = None;
        self.summons = None;
        if let Some(win) = self.window() {
            let _ = win.hide();
        }
    }
}

impl Host for Machine {
    fn now(&self) -> f64 {
        now()
    }

    fn work_area(&mut self, _at: Point) -> Option<Rect> {
        // The display was chosen when the press arrived, with the pixels it
        // arrived in (`Space`).
        self.ensure_window()?;
        self.space.map(|s| s.work)
    }

    fn windows(&mut self, composition: &Composition) -> HashMap<String, Vec<RingWindow>> {
        if !self.prefs.show_windows {
            return HashMap::new();
        }
        // Listed by `compose` a moment ago, with the running apps.
        let listed = apps::windows();
        let mut out = HashMap::new();
        for item in composition.slots.iter().flatten().filter(|i| i.kind == Kind::App && i.is_running) {
            if let Some(windows) = listed.get(item.app_id.as_deref().unwrap_or(&item.id)) {
                if !windows.is_empty() {
                    out.insert(item.id.clone(), windows.clone());
                }
            }
        }
        out
    }

    fn notifications(&mut self, composition: &Composition) -> HashMap<String, String> {
        let counts = apps::notifications();
        if counts.is_empty() {
            return HashMap::new();
        }
        let mut out = HashMap::new();
        for item in composition.slots.iter().flatten().filter(|i| i.kind == Kind::App) {
            let id = item.app_id.as_deref().unwrap_or(&item.id);
            if let Some(label) = counts.get(id).or_else(|| counts.get(&format!("{id}.desktop"))) {
                out.insert(item.id.clone(), label.clone());
            }
        }
        out
    }

    fn capture(&mut self, windows: &[RingWindow], generation: u64) {
        let handles: Vec<u64> = windows.iter().map(|w| w.handle).collect();
        // One thread per fan: a picture can take a window a while to draw,
        // and the ring follows the pointer meanwhile.
        let _ = std::thread::Builder::new().name("app-ring-pictures".into()).spawn(move || {
            apps::init_thread();
            for handle in handles {
                if let Some(url) = apps::picture(handle) {
                    send(Message::Picture { handle, url, generation });
                }
            }
        });
    }

    fn compose(&mut self) -> Composition {
        self.read_prefs();
        let lang = self.language();
        let home = apps::home(&lang);
        let titles = Titles {
            trash: i18n::t(&lang, "Trash"),
            notchy: "Notchy".to_string(),
            clipboard: i18n::t(&lang, "Clipboard"),
        };
        // The pills that are switched on, in the order the island lists them.
        let mascots: Vec<Mascot> = self
            .pills
            .pills
            .iter()
            .map(|p| Mascot { pill_id: p.id.clone(), title: if p.title.is_empty() { p.id.clone() } else { p.title.clone() } })
            .collect();
        let hidden = self.prefs.hidden.iter().cloned().collect();
        let options = self.prefs.options();
        // Listed afresh each time the ring opens: what is pinned and what is
        // running are whatever they are at that moment.
        let dock = if options.show_dock { apps::pinned() } else { Vec::new() };
        let running = apps::running();
        let pins: Vec<Pin> = self
            .prefs
            .pinned
            .iter()
            .map(|p| Pin { kind: "app".to_string(), id: p.id.clone(), path: p.path.clone(), title: p.title.clone() })
            .collect();
        items::compose(&home, &dock, &[], &running, &pins, &hidden, options, &titles, &mascots)
    }

    fn icon(&mut self, item: &Item) -> Option<String> {
        match item.kind {
            Kind::App | Kind::Folder => {
                // A running app's own program first: a shortcut's icon wears
                // the shell's little arrow.
                let program = item.app_id.as_deref().filter(|id| std::path::Path::new(id).is_absolute());
                program
                    .and_then(apps::icon)
                    .or_else(|| item.path.as_deref().and_then(apps::icon))
                    // An app nothing on disk draws: what its window carries.
                    .or_else(|| apps::window_icon(item.app_id.as_deref().unwrap_or(&item.id)))
            }
            Kind::Trash => apps::bin_icon(),
            Kind::Notchy => apps::own_icon(),
            // Drawn by the page on a tile of its own, as the mascots are.
            Kind::Clipboard | Kind::Mascot | Kind::More => None,
        }
    }

    fn appearance(&mut self) -> Appearance {
        // The system's own light or dark, as the Mac's ring follows the Mac's.
        let dark = self.window().and_then(|w| w.theme().ok()).map(|t| t != tauri::Theme::Light).unwrap_or(true);
        Appearance {
            look: self.prefs.look(),
            dark,
            accent: self.prefs.accent_hex().map(str::to_string),
            // The page asks the system itself (prefers-reduced-motion).
            reduce_motion: false,
        }
    }

    fn is_down(&mut self, source: Source) -> bool {
        input::trigger_down(source)
    }

    fn notchy_fan_count(&mut self) -> usize {
        actions::sanitized(&self.prefs.notchy_actions).len()
    }

    fn notchy_fan(&mut self) -> Vec<FanButton> {
        let music = self.pill(fans::MUSIC).is_some();
        actions::sanitized(&self.prefs.notchy_actions)
            .into_iter()
            .map(|name| FanButton {
                face: RingFanItem {
                    id: name.to_string(),
                    title: actions::title(name).unwrap_or(name).to_string(),
                    translatable: true,
                    symbol: actions::icon(name).map(str::to_string),
                    icon: None,
                    // The player's three need Now Playing switched on; the
                    // agents panel is the Mac's.
                    available: name != "agents" && (!actions::needs_music(name) || music),
                    initials: None,
                    accent: None,
                    window: None,
                },
                keeps_open: false,
                run: FanRun::Action(name.to_string()),
            })
            .collect()
    }

    fn clipboard_fan(&mut self) -> Vec<FanButton> {
        let Some(shared) = self.app.try_state::<crate::Shared>() else { return Vec::new() };
        let memory = shared.clipboard.memory();
        if memory.is_empty() {
            return Vec::new();
        }
        let face = |id: String, title: String, translatable: bool, symbol: &str| RingFanItem {
            id,
            title,
            translatable,
            symbol: Some(symbol.to_string()),
            icon: None,
            available: true,
            initials: None,
            accent: None,
            window: None,
        };
        // The manager first, always in the same place; then the newest phrases.
        let mut fan = vec![FanButton {
            face: face("clipboard".into(), "Clipboard Manager".into(), true, "doc.on.clipboard"),
            keeps_open: false,
            run: FanRun::Action("clipboard".into()),
        }];
        fan.extend(memory.iter().take(super::catalog::CLIPBOARD_FAN_PHRASES).map(|p| FanButton {
            face: face(format!("phrase:{}", p.id), crate::clipboard::memory::title(&p.text).to_string(), false, "quote.opening"),
            keeps_open: false,
            run: FanRun::Phrase(p.id.clone()),
        }));
        fan
    }

    fn mascot_fan_count(&mut self, pill: &str) -> usize {
        fans::fan(pill, &self.context(pill, None)).len()
    }

    fn open_mascot_fan(&mut self, pill: &str) -> Vec<FanButton> {
        // Read once, as the fan opens, and kept for as long as it is.
        self.fan_people =
            self.pills.people.get(pill).map(|p| p.iter().take(fans::PEOPLE_ON_FAN).cloned().collect()).unwrap_or_default();
        let people = self.fan_people.clone();
        self.buttons(pill, &people)
    }

    fn refresh_mascot_fan(&mut self, pill: &str) -> Vec<FanButton> {
        let people = self.fan_people.clone();
        self.buttons(pill, &people)
    }

    /// What the centre says under a mascot's name: what is playing, or why
    /// the mascot is asleep.
    fn mascot_status(&mut self, pill: &str) -> Option<RingLine> {
        if pill == fans::MUSIC {
            let music = &self.pills.music;
            let title = music.title.as_deref().filter(|t| !t.is_empty());
            return Some(match (music.has_track, title) {
                (true, Some(title)) => {
                    let text = match music.artist.as_deref().filter(|a| !a.is_empty()) {
                        Some(artist) => format!("{title} — {artist}"),
                        None => title.to_string(),
                    };
                    RingLine { text, translatable: false }
                }
                _ => RingLine { text: "Nothing playing.".to_string(), translatable: true },
            });
        }
        let offline = self.pill(pill).is_some_and(|p| Presence::named(&p.presence) == Presence::Offline);
        offline.then(|| RingLine { text: "Not connected.".to_string(), translatable: true })
    }

    /// The cover of what is loaded, for the centre while Now Playing has it.
    fn mascot_artwork(&mut self, pill: &str) -> Option<String> {
        let music = &self.pills.music;
        (pill == fans::MUSIC && music.has_track).then(|| music.artwork.clone()).flatten()
    }

    fn warm(&mut self, pill: &str) {
        if pill == fans::MUSIC {
            self.has_volume = crate::volume::level_now().is_some();
        }
        // The people a message service's fan shows are the island's to ask
        // for, as the pointer arrives, so they are there when it opens.
        if self.pills.people.contains_key(pill) {
            let _ = self.app.emit_to(crate::island::WINDOW_LABEL, "ring-warm", pill.to_string());
        }
    }

    fn show(&mut self, snapshot: &RingSnapshot) {
        let (Some(space), Some(win)) = (self.space, self.ensure_window()) else { return };
        self.hide_at = None;
        self.showing = snapshot.seq;
        // Where the page says where the pointer is, the window is a surface
        // the compositor sized and placed: there is nothing to move.
        if !input::page_says() {
            let _ = win.set_position(PhysicalPosition::new(space.x.round() as i32, space.y.round() as i32));
            let _ = win.set_size(PhysicalSize::new(space.width.round().max(1.0) as u32, space.height.round().max(1.0) as u32));
        }
        // Shown before it is told what to draw: a hidden page draws nothing,
        // and it emptied itself when it was last put away, so there is no
        // old ring to flash.
        let _ = win.show();
        input::above(&win);
        // The pills first, each time: a page that loaded after the island
        // last spoke would otherwise draw mascots it knows nothing about.
        self.tell_pills();
        self.emit("ring-show", snapshot.clone());
        self.told_after = self.pressed_at.map(|at| at.elapsed());
        OPEN.store(true, Ordering::Relaxed);
    }

    fn patch(&mut self, patch: &RingPatch) {
        self.emit("ring-patch", patch.clone());
    }

    fn hide(&mut self, animated: bool) {
        OPEN.store(false, Ordering::Relaxed);
        self.put_menu_away();
        self.emit("ring-hide", animated);
        let wait = if animated { c::CLOSE_DURATION + 0.04 } else { 0.0 };
        self.hide_at = Some(Instant::now() + Duration::from_secs_f64(wait));
    }

    fn keys(&mut self, on: bool) {
        input::keys(on);
    }

    fn sound(&mut self, name: &str) {
        // The island's page plays every sound, once (core/sound.ts).
        let _ = self.app.emit_to(crate::island::WINDOW_LABEL, "ring-sound", name.to_string());
    }

    fn beep(&mut self) {
        input::beep();
    }

    fn run(&mut self, choice: Choice) {
        match choice {
            Choice::Open(item) => match item.kind {
                Kind::Trash => apps::open_bin(),
                // The island owns the Clipboard Manager's window, as it owns
                // the Notchy slot's actions.
                Kind::Clipboard => {
                    let _ = self.app.emit_to(crate::island::WINDOW_LABEL, "ring-do", serde_json::json!({ "action": "clipboard" }));
                }
                _ => apps::activate(item.app_id.as_deref().unwrap_or(&item.id), item.path.as_deref()),
            },
            Choice::Window { window, .. } => apps::raise_window(window.handle),
            // The island runs what belongs to it: its actions, its cards.
            Choice::Action(action) => {
                let _ = self.app.emit_to(crate::island::WINDOW_LABEL, "ring-do", serde_json::json!({ "action": action }));
            }
            Choice::Mascot { pill, action, person } => {
                let _ = self.app.emit_to(
                    crate::island::WINDOW_LABEL,
                    "ring-do",
                    serde_json::json!({ "pill": pill, "mascot": action, "person": person }),
                );
            }
            Choice::Phrase(id) => {
                if let Some(shared) = self.app.try_state::<crate::Shared>() {
                    shared.clipboard.copy_phrase(&id);
                }
            }
            Choice::Hide(item) => apps::minimize(item.app_id.as_deref().unwrap_or(&item.id)),
            Choice::Quit(item) => apps::quit(item.app_id.as_deref().unwrap_or(&item.id)),
            Choice::Reveal(item) => {
                // The program itself rather than the shortcut that opens it.
                let program = item.app_id.as_deref().filter(|id| std::path::Path::new(id).is_absolute());
                if let Some(path) = program.or(item.path.as_deref()) {
                    apps::reveal(path);
                }
            }
            Choice::Card(pill) => {
                let _ = self.app.emit_to(crate::island::WINDOW_LABEL, "ring-do", serde_json::json!({ "card": pill }));
            }
            Choice::Settings => {
                let _ = self.app.emit_to(crate::island::WINDOW_LABEL, "ring-do", serde_json::json!({ "settings": "radial" }));
            }
        }
    }

    fn run_kept(&mut self, pill: &str, action: &str) -> Option<RingLine> {
        // The volume is this side's own to set, and what it was set to is
        // what the centre says for a moment.
        let steps = match MascotAction::named(action) {
            Some(MascotAction::VolumeUp) => Some(1),
            Some(MascotAction::VolumeDown) => Some(-1),
            _ => None,
        };
        if let Some(steps) = steps {
            let level = crate::volume::level_now()?;
            let next = fans::volume(level as f64, steps);
            crate::volume::set_level_now(next as f32);
            let text = format!("{} {} %", i18n::t(&self.language(), "Volume"), (next * 100.0).round() as i64);
            return Some(RingLine { text, translatable: false });
        }
        // The rest is the player's, which the island holds.
        let _ = self.app.emit_to(
            crate::island::WINDOW_LABEL,
            "ring-do",
            serde_json::json!({ "pill": pill, "mascot": action, "kept": true }),
        );
        None
    }

    fn previous_app(&mut self) {
        apps::previous_app();
    }

    fn log(&mut self, line: String) {
        log::line(format!("app ring: {line}"));
    }
}

fn run(app: AppHandle, rx: Receiver<Message>) {
    let mut core = RingCore::default();
    let mut host = Machine {
        app,
        space: None,
        hide_at: None,
        pressed_at: None,
        told_after: None,
        rehearsing: None,
        summons: None,
        page_size: None,
        showing: 0,
        pills: Pills::default(),
        has_volume: false,
        prefs: RingSettings::default(),
        menu: None,
        fan_people: Vec::new(),
    };
    host.read_prefs();
    core.set_double_press(host.prefs.double_press);
    // The first press should not be the one that draws every icon: listing
    // the apps once now fills what `apps` keeps.
    for item in host.compose().slots.iter().flatten() {
        let _ = host.icon(item);
    }
    apps::init_thread();
    // Apps say what they have waiting when it changes: listened for from
    // now, not from the first ring.
    apps::watch_notifications();
    // Built ahead of the first press, which would otherwise wait for a webview.
    host.ensure_window();
    host.read_pills();

    loop {
        // Asleep on the channel while there is nothing to follow or to hide.
        let busy = core.is_open() || host.hide_at.is_some() || host.rehearsing.is_some() || host.summons.is_some();
        let message = if busy {
            match rx.recv_timeout(Duration::from_millis(16)) {
                Ok(m) => Some(m),
                Err(RecvTimeoutError::Timeout) => None,
                Err(RecvTimeoutError::Disconnected) => break,
            }
        } else {
            match rx.recv() {
                Ok(m) => Some(m),
                Err(_) => break,
            }
        };

        if let Some(message) = message {
            hear(&mut core, &mut host, message);
        }
        // Under a menu the aim stays where it was: the pointer is on the
        // menu, not pointing at the ring.
        if core.is_open() && host.menu.is_none() {
            if let (Some(space), Some((x, y))) = (host.space, input::cursor()) {
                core.tick(&mut host, space.to_ring(x, y));
            }
        }
        if host.hide_at.is_some_and(|at| Instant::now() >= at) {
            host.hide_window();
        }
        if host.rehearsing.is_some_and(|(_, until)| Instant::now() >= until) {
            host.end_rehearsal();
        }
        if host.summons.as_ref().is_some_and(|s| s.since.elapsed() >= SUMMONS_WAIT) {
            begin(&mut core, &mut host, None);
        }

    }
}

/// Opens a summoned ring: where the page says the pointer is, or in the
/// middle of the window when nobody said. A release that came meanwhile
/// follows the press, so that a tap is still a tap.
fn begin(core: &mut RingCore, host: &mut Machine, at: Option<Point>) {
    let Some(summons) = host.summons.take() else { return };
    let space = host.page_space();
    host.space = Some(space);
    let p = at.unwrap_or(Point { x: space.width / 2.0, y: space.height / 2.0 });
    core.set_double_press(host.prefs.double_press);
    core.input(host, Input::Press(summons.source, p, summons.t));
    if let Some(up) = summons.up {
        core.input(host, Input::Release(summons.source, p, up));
    }
    // Nothing to open after all: the window does not stay up over the screen.
    if !core.is_open() && host.hide_at.is_none() {
        host.hide_window();
    }
}

/// Where the pointer is in the ring's space, as far as anybody knows.
fn pointer_now(host: &Machine) -> Option<Point> {
    let space = host.space?;
    let (x, y) = input::cursor()?;
    Some(space.to_ring(x, y))
}

fn hear(core: &mut RingCore, host: &mut Machine, message: Message) {
    // A press does not wait for a rehearsal, and a ring that is turned off
    // has none to finish.
    if matches!(message, Message::Trigger { down: true, .. } | Message::Summon { down: true, .. } | Message::Preview | Message::Close) {
        host.end_rehearsal();
    }
    match message {
        Message::Trigger { source, down, x, y, t } => {
            if down && !core.is_open() {
                // The display under the press becomes the ring's.
                host.space = space_at(&host.app, x, y);
                host.pressed_at = Some(Instant::now());
                host.read_prefs();
                core.set_double_press(host.prefs.double_press);
            }
            let Some(space) = host.space else { return };
            let p = space.to_ring(x, y);
            core.input(host, if down { Input::Press(source, p, t) } else { Input::Release(source, p, t) });
        }
        Message::Click { x, y, right } => {
            let Some(space) = host.space else { return };
            click(core, host, space.to_ring(x, y), right);
        }
        Message::PageClick { x, y, right } => click(core, host, Point { x, y }, right),
        Message::Key(key) => {
            if host.menu.is_some() {
                // The menu's keys are the menu's: Escape puts it away, the
                // arrows and Return are the page's to follow.
                match key {
                    Key::Escape => host.put_menu_away(),
                    Key::Up => host.emit("ring-menu-key", "up"),
                    Key::Down => host.emit("ring-menu-key", "down"),
                    Key::Enter => host.emit("ring-menu-key", "enter"),
                    _ => {}
                }
                return;
            }
            core.key(host, key);
        }
        Message::Menu(choice) => chose(core, host, choice),
        Message::OpenSettings => core.open_settings(host),
        Message::InputReset => core.input_was_reset(host),
        Message::Painted(engine::REHEARSAL) => {
            if let Some((began, _)) = host.rehearsing {
                log::line(format!("app ring: rehearsed, drawn {} ms after it was asked for", began.elapsed().as_millis()));
                host.rehearsing = Some((began, Instant::now() + REHEARSAL_TAIL));
            }
        }
        Message::Painted(seq) => {
            if seq == host.showing {
                if let Some(at) = host.pressed_at.take() {
                    let told = host.told_after.take().unwrap_or_default().as_millis();
                    log::line(format!(
                        "app ring: painted {} ms after the press, {told} of them before the page was told",
                        at.elapsed().as_millis()
                    ));
                }
            }
        }
        Message::PageReady => host.rehearse(core),
        Message::Summon { down: true, t } => {
            if core.is_open() {
                // Pressed again while the ring waits for a click.
                if let Some(p) = pointer_now(host).or(host.space.map(|s| Point { x: s.width / 2.0, y: s.height / 2.0 })) {
                    core.input(host, Input::Press(Source::Shortcut, p, t));
                }
            } else if host.summons.is_none() {
                host.summon(Source::Shortcut, t);
            }
        }
        Message::Summon { down: false, t } => {
            if let Some(summons) = host.summons.as_mut() {
                // Let go before the ring could open: kept for `begin`.
                summons.up = Some(t);
                return;
            }
            if let Some(p) = pointer_now(host).or(host.space.map(|s| Point { x: s.width / 2.0, y: s.height / 2.0 })) {
                core.input(host, Input::Release(Source::Shortcut, p, t));
            }
        }
        Message::SurfacePointer { x, y, width, height } => {
            host.page_size = Some((width, height));
            if host.summons.is_some() {
                begin(core, host, Some(Point { x, y }));
            }
        }
        Message::Pills => {
            host.read_pills();
            core.pills_changed(host);
        }
        Message::Picture { handle, url, generation } => core.preview_arrived(host, handle, url, generation),
        Message::Wheel(rows) => core.wheel(host, rows),
        Message::Preview => {
            if core.is_open() {
                core.close(host, false, "preview");
            }
            if input::page_says() {
                // No place to put it yet: the page says where the pointer is.
                host.summon(Source::Button, now());
                return;
            }
            let attached = monitors::attached(&host.app);
            let Some(main) = attached.first() else { return };
            let frame = main.frame();
            let (x, y) = (frame.x + frame.w / 2.0, frame.y + frame.h / 2.0);
            host.space = space_at(&host.app, x, y);
            host.pressed_at = Some(Instant::now());
            let Some(space) = host.space else { return };
            core.input(host, Input::Press(Source::Button, space.to_ring(x, y), now()));
        }
        Message::Close => core.close(host, false, "turned off"),
    }
}

fn click(core: &mut RingCore, host: &mut Machine, p: Point, right: bool) {
    // A click anywhere while a menu is up puts the menu away and does no more,
    // as a click outside a menu does everywhere. (With the hook installed
    // the page hears it first and says so itself.)
    if host.menu.is_some() {
        host.put_menu_away();
        return;
    }
    let Some(slot) = core.click(host, p, right) else { return };
    let Some(item) = core.item_at(slot).cloned() else { return };
    let entries = host.menu_for(&item);
    if entries.is_empty() {
        return;
    }
    core.wait_under_menu(host);
    host.menu = Some(item);
    MENU.store(true, Ordering::Relaxed);
    host.emit("ring-menu", Some(MenuShown { x: p.x, y: p.y, entries }));
}

/// An entry of the menu was chosen, or the menu was put away.
fn chose(core: &mut RingCore, host: &mut Machine, choice: Option<String>) {
    let Some(item) = host.menu.clone() else { return };
    host.put_menu_away();
    let Some(choice) = choice else { return };
    let id = item.app_id.clone().unwrap_or_else(|| item.id.clone());
    match choice.as_str() {
        "open" => match item.kind {
            Kind::Mascot => {
                if let Some(pill) = items::pill_of_mascot(&item.id) {
                    core.choose(host, Choice::Card(pill.to_string()));
                }
            }
            _ => core.choose(host, Choice::Open(item)),
        },
        "hide" => core.choose(host, Choice::Hide(item)),
        "quit" => core.choose(host, Choice::Quit(item)),
        "reveal" => core.choose(host, Choice::Reveal(item)),
        "settings" => core.choose(host, Choice::Settings),
        // Kept, or let go of: the ring stays, as it does on the Mac.
        "keep" => host.change_settings(|ring| {
            if ring.pinned.iter().any(|p| p.id == id) {
                ring.pinned.retain(|p| p.id != id);
            } else {
                ring.hidden.retain(|h| *h != id);
                ring.pinned.push(RingPin { id: id.clone(), path: item.path.clone(), title: item.title.clone() });
            }
        }),
        "remove" => {
            let gone = if item.kind == Kind::App { id.clone() } else { item.id.clone() };
            host.change_settings(|ring| {
                ring.pinned.retain(|p| p.id != gone);
                if !ring.hidden.contains(&gone) {
                    ring.hidden.push(gone.clone());
                }
            });
            core.close(host, true, "removed from ring");
        }
        _ => {}
    }
}

/// The ring's page starting up: the settings, for its language and the
/// characters the pills wear.
#[tauri::command]
pub fn ring_boot(shared: tauri::State<crate::Shared>, webview: tauri::Webview) -> Option<crate::settings::Settings> {
    if webview.label() != WINDOW_LABEL {
        return None;
    }
    // Asked once the page's listeners are in place: from here on, a ring it
    // is shown is a ring it draws.
    send(Message::PageReady);
    Some(shared.settings.lock().unwrap().clone())
}

/// An app as Settings lists it: `AppRingPin` in the page's catalogue.
#[derive(serde::Serialize)]
pub struct RingApp {
    id: String,
    path: Option<String>,
    title: String,
}

/// Settings › Radial menu, "Add App…": the apps that are open now. Off the
/// main thread: it asks every window whose it is.
#[tauri::command]
pub async fn ring_running_apps() -> Vec<RingApp> {
    tauri::async_runtime::spawn_blocking(|| {
        apps::init_thread();
        apps::running().into_iter().map(|a| RingApp { id: a.app_id, path: a.path, title: a.title }).collect()
    })
    .await
    .unwrap_or_default()
}

/// "Choose…": a program or a shortcut picked on disk, as the ring would know it.
#[tauri::command]
pub async fn ring_describe_app(path: String) -> Option<RingApp> {
    tauri::async_runtime::spawn_blocking(move || {
        apps::init_thread();
        apps::describe(&path).map(|(id, path, title)| RingApp { id, path: Some(path), title })
    })
    .await
    .ok()
    .flatten()
}

/// The ring's page: an entry of the menu was clicked (its id), or the menu
/// was put away by a click elsewhere (nothing).
#[tauri::command]
pub fn ring_menu(webview: tauri::Webview, id: Option<String>) {
    if webview.label() == WINDOW_LABEL {
        send(Message::Menu(id));
    }
}

/// Whether the ring can be opened on this machine at all: always on
/// Windows; on Linux, where there is an X server to listen through.
/// Settings keeps the pane away where it cannot.
#[tauri::command(async)]
pub fn ring_available() -> bool {
    input::available()
}

/// "Show the ring": in the middle of the main display, for clicking.
#[tauri::command]
pub fn ring_show() {
    send(Message::Preview);
}

/// The island's page: its pills and what is playing, whenever they change.
#[tauri::command]
pub fn ring_pills(webview: tauri::Webview, pills: serde_json::Value) {
    if webview.label() != crate::island::WINDOW_LABEL {
        return;
    }
    let Ok(parsed) = serde_json::from_value::<Pills>(pills.clone()) else { return };
    if let Ok(mut guard) = PILLS.lock() {
        *guard = Some((pills, parsed));
    }
    send(Message::Pills);
}

/// The wheel turned over the ring's page: the list of an app's windows scrolls.
#[tauri::command]
pub fn ring_wheel(webview: tauri::Webview, rows: f64) {
    if webview.label() == WINDOW_LABEL && rows.is_finite() {
        send(Message::Wheel(rows));
    }
}

/// The ring's page says it has drawn opening `seq`.
#[tauri::command]
pub fn ring_painted(webview: tauri::Webview, seq: u64) {
    if webview.label() == WINDOW_LABEL {
        send(Message::Painted(seq));
    }
}

/// A button went down on the ring's page. Only heard where no hook swallows
/// the click first.
#[tauri::command]
pub fn ring_click(webview: tauri::Webview, x: f64, y: f64, right: bool) {
    if webview.label() == WINDOW_LABEL {
        send(Message::PageClick { x, y, right });
    }
}

/// A key went down on the ring's page, as the DOM names it. The same rule
/// as the keyboard hook's and X's grab: Ctrl+, opens the ring's settings,
/// any other chord is nobody's, and what is left is the ring's.
#[tauri::command]
pub fn ring_key(webview: tauri::Webview, key: String, ctrl: bool, alt: bool, meta: bool) {
    if webview.label() != WINDOW_LABEL || !input::page_says() {
        return;
    }
    if let Some(message) = key_said(&key, ctrl, alt || meta) {
        send(message);
    }
}

fn key_said(key: &str, ctrl: bool, other: bool) -> Option<Message> {
    if ctrl && !other && key == "," {
        return Some(Message::OpenSettings);
    }
    if ctrl || other {
        return None;
    }
    let key = match key {
        "ArrowLeft" => Key::Left,
        "ArrowRight" => Key::Right,
        "ArrowUp" => Key::Up,
        "ArrowDown" => Key::Down,
        "Enter" => Key::Enter,
        "Escape" => Key::Escape,
        "Tab" => Key::Tab,
        "Backspace" => Key::Backspace,
        // One character is what the key typed; a longer name is a key that
        // types nothing (Shift, F5, Home).
        typed if typed.chars().count() == 1 => Key::Text(typed.to_string()),
        _ => return None,
    };
    Some(Message::Key(key))
}

/// What Settings needs to know of how the ring is opened on this machine.
#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RingTriggers {
    /// A mouse button can open it, and the app in front can be told apart
    /// and brought back.
    mouse: bool,
    /// The shortcut is the desktop's to bind: Settings shows it, and the
    /// system's own settings change it.
    desktop_shortcut: bool,
    /// The keys the desktop bound, in its own words.
    described: Option<String>,
    /// Why it bound none.
    refused: Option<String>,
}

/// Settings › Radial menu, before it draws its rows.
#[tauri::command(async)]
pub fn ring_triggers() -> RingTriggers {
    let desktop = input::desktop_owns_shortcut();
    let (described, refused) = input::shortcut_standing();
    RingTriggers { mouse: !desktop, desktop_shortcut: desktop, described, refused }
}

/// Whether the ring's page is the one to say which keys were typed.
#[tauri::command]
pub fn ring_page_says(webview: tauri::Webview) -> bool {
    webview.label() == WINDOW_LABEL && input::page_says()
}

/// The ring's shortcut was registered, or let go of: the input layer keeps
/// its key, to tell whether it is still held.
pub fn set_shortcut(accelerator: Option<&str>) {
    input::set_shortcut(accelerator);
}

/// Whether the desktop binds the ring's shortcut, rather than the plugin.
pub fn desktop_owns_shortcut() -> bool {
    input::desktop_owns_shortcut()
}

/// Asks the desktop for the ring's shortcut, or lets go of it.
pub fn ask_desktop_for_shortcut(accelerator: Option<&str>) {
    let description = i18n::t(&i18n::current(), "Open the radial menu");
    input::ask_desktop(accelerator, description);
}

/// Where the pointer is, for a trigger that does not say: the shortcut's.
pub fn pointer() -> Option<(f64, f64)> {
    input::cursor()
}

/// Whether NOTCHY_RING took over what the ring listens for: a debug run keeps
/// what it asked for, whatever settings.json says.
static DEBUG_LISTENS: AtomicBool = AtomicBool::new(false);

/// Makes the ring listen as the settings say: started the first time it is
/// switched on, deaf — and put away — when it or Notchy is switched off.
/// Called at launch and whenever the settings are saved.
pub fn apply(app: &AppHandle, settings: &crate::settings::Settings) {
    if DEBUG_LISTENS.load(Ordering::Relaxed) {
        return;
    }
    let ring = &settings.app_ring;
    let on = settings.enabled && ring.enabled;
    if on {
        start(app);
        input::pass_through(ring.pass_through.iter().map(|app| app.id.clone()).collect());
        input::listen(ring.middle_button, ring.side());
    } else {
        input::listen(false, 0);
        send(Message::Close);
    }
}

/// Debug builds: NOTCHY_RING names what opens the ring — `middle`, `x1`,
/// `x2` — and `preview` opens it once, a few seconds in, for a screenshot.
pub fn debug_start(app: &AppHandle) {
    if !cfg!(debug_assertions) {
        return;
    }
    let Ok(spec) = std::env::var("NOTCHY_RING") else { return };
    // Set and empty is not asked for: Settings stays in charge.
    if spec.trim().is_empty() {
        return;
    }
    DEBUG_LISTENS.store(true, Ordering::Relaxed);
    start(app);
    for word in spec.split(',') {
        match word.trim() {
            "preview" => {
                std::thread::spawn(|| {
                    std::thread::sleep(Duration::from_secs(8));
                    send(Message::Preview);
                });
            }
            _ => {}
        }
    }
    let has = |word: &str| spec.split(',').any(|w| w.trim() == word);
    input::listen(has("middle"), if has("x2") { 2 } else if has("x1") { 1 } else { 0 });
    log::line(format!("app ring: listening for {spec}"));
}
