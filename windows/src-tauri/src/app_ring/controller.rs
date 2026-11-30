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
//! So far a shell: Explorer, the bin, Notchy and the pills' mascots stand on
//! it, and it listens only when NOTCHY_RING names a trigger (debug builds).
//! The taskbar's apps, the running ones, Settings and the fans' contents
//! follow, each on this.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

use tauri::{AppHandle, Emitter, Manager, PhysicalPosition, PhysicalSize, WebviewUrl, WebviewWindowBuilder};

use super::catalog as c;
use super::engine::{Appearance, Choice, FanButton, Host, RingCore};
use super::input;
use super::geometry::{Point, Rect};
use super::gesture::{Input, Source};
use super::items::{self, Composition, Home, Item, Kind, Options, Titles};
use super::navigator::Key;
use super::protocol::{RingLine, RingPatch, RingSnapshot};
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
    /// Debug: open the ring in the middle of the main display, for clicking.
    Preview,
    /// Notchy was turned off, or is quitting.
    Close,
}

static SENDER: OnceLock<Mutex<Option<Sender<Message>>>> = OnceLock::new();
static OPEN: AtomicBool = AtomicBool::new(false);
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
    showing: u64,
}

impl Machine {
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

    fn compose(&mut self) -> Composition {
        let lang = self.language();
        let home = Home {
            app_id: input::HOME_ID.to_string(),
            path: input::home_path(),
            title: i18n::t(&lang, input::HOME_TITLE),
        };
        let titles = Titles { trash: i18n::t(&lang, "Trash"), notchy: "Notchy".to_string() };
        items::compose(&home, &[], &[], &[], &[], &Default::default(), Options::default(), &titles, &[])
    }

    fn icon(&mut self, _item: &Item) -> Option<String> {
        None
    }

    fn appearance(&mut self) -> Appearance {
        Appearance { look: "glass", dark: true, accent: None, reduce_motion: false }
    }

    fn is_down(&mut self, source: Source) -> bool {
        input::trigger_down(source)
    }

    fn notchy_fan_count(&mut self) -> usize {
        0
    }

    fn notchy_fan(&mut self) -> Vec<FanButton> {
        Vec::new()
    }

    fn mascot_fan_count(&mut self, _pill: &str) -> usize {
        0
    }

    fn open_mascot_fan(&mut self, _pill: &str) -> Vec<FanButton> {
        Vec::new()
    }

    fn refresh_mascot_fan(&mut self, _pill: &str) -> Vec<FanButton> {
        Vec::new()
    }

    fn mascot_status(&mut self, _pill: &str) -> Option<RingLine> {
        None
    }

    fn mascot_artwork(&mut self, _pill: &str) -> Option<String> {
        None
    }

    fn warm(&mut self, _pill: &str) {}

    fn show(&mut self, snapshot: &RingSnapshot) {
        let (Some(space), Some(win)) = (self.space, self.ensure_window()) else { return };
        self.hide_at = None;
        self.showing = snapshot.seq;
        let _ = win.set_position(PhysicalPosition::new(space.x.round() as i32, space.y.round() as i32));
        let _ = win.set_size(PhysicalSize::new(space.width.round().max(1.0) as u32, space.height.round().max(1.0) as u32));
        // Shown before it is told what to draw: a hidden page draws nothing,
        // and it emptied itself when it was last put away, so there is no
        // old ring to flash.
        let _ = win.show();
        input::above(&win);
        self.emit("ring-show", snapshot.clone());
        OPEN.store(true, Ordering::Relaxed);
    }

    fn patch(&mut self, patch: &RingPatch) {
        self.emit("ring-patch", patch.clone());
    }

    fn hide(&mut self, animated: bool) {
        OPEN.store(false, Ordering::Relaxed);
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
                Kind::Trash => input::open_bin(),
                _ => match item.path.as_deref() {
                    Some(path) => {
                        crate::platform::open_application(std::path::Path::new(path));
                    }
                    None => log::line(format!("app ring: nothing to open for {}", item.id)),
                },
            },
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
            Choice::Card(pill) => {
                let _ = self.app.emit_to(crate::island::WINDOW_LABEL, "ring-do", serde_json::json!({ "card": pill }));
            }
            Choice::Settings => {
                let _ = self.app.emit_to(crate::island::WINDOW_LABEL, "ring-do", serde_json::json!({ "settings": "radial" }));
            }
        }
    }

    fn run_kept(&mut self, pill: &str, action: &str) -> Option<RingLine> {
        let _ = self.app.emit_to(
            crate::island::WINDOW_LABEL,
            "ring-do",
            serde_json::json!({ "pill": pill, "mascot": action, "kept": true }),
        );
        None
    }

    fn previous_app(&mut self) {
        input::previous_app();
    }

    fn log(&mut self, line: String) {
        log::line(format!("app ring: {line}"));
    }
}

fn run(app: AppHandle, rx: Receiver<Message>) {
    let mut core = RingCore::default();
    let mut host = Machine { app, space: None, hide_at: None, pressed_at: None, showing: 0 };
    // Built ahead of the first press, which would otherwise wait for a webview.
    host.ensure_window();

    loop {
        // Asleep on the channel while there is nothing to follow or to hide.
        let message = if core.is_open() || host.hide_at.is_some() {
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
        if core.is_open() {
            if let (Some(space), Some((x, y))) = (host.space, input::cursor()) {
                core.tick(&mut host, space.to_ring(x, y));
            }
        }
        if host.hide_at.is_some_and(|at| Instant::now() >= at) {
            host.hide_window();
        }
    }
}

fn hear(core: &mut RingCore, host: &mut Machine, message: Message) {
    match message {
        Message::Trigger { source, down, x, y, t } => {
            if down && !core.is_open() {
                // The display under the press becomes the ring's.
                host.space = space_at(&host.app, x, y);
                host.pressed_at = Some(Instant::now());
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
            core.key(host, key);
        }
        Message::OpenSettings => core.open_settings(host),
        Message::InputReset => core.input_was_reset(host),
        Message::Painted(seq) => {
            if seq == host.showing {
                if let Some(at) = host.pressed_at.take() {
                    log::line(format!("app ring: painted {} ms after the press", at.elapsed().as_millis()));
                }
            }
        }
        Message::Preview => {
            if core.is_open() {
                core.close(host, false, "preview");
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
    // A right click names a slot for a menu; the menus come with the apps.
    let _ = core.click(host, p, right);
}

/// The ring's page starting up: the settings, for its language and the
/// characters the pills wear.
#[tauri::command]
pub fn ring_boot(shared: tauri::State<crate::Shared>, webview: tauri::Webview) -> Option<crate::settings::Settings> {
    (webview.label() == WINDOW_LABEL).then(|| shared.settings.lock().unwrap().clone())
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

/// Debug builds: NOTCHY_RING names what opens the ring — `middle`, `x1`,
/// `x2` — and `preview` opens it once, a few seconds in, for a screenshot.
pub fn debug_start(app: &AppHandle) {
    if !cfg!(debug_assertions) {
        return;
    }
    let Ok(spec) = std::env::var("NOTCHY_RING") else { return };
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
