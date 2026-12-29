// WhatsApp — the Tauri half of WhatsAppWebController.swift.
//
// WhatsApp has no API for a personal account, so this is WhatsApp Web itself,
// in a window of its own that stays hidden except while the QR code is being
// scanned, or somebody has asked to see a conversation.
// `shared/whatsapp-bridge.js`, the same file the Mac injects, is what turns the
// page into a message source: it takes the notifications the page would draw,
// tells the page it is in a background tab so nothing is marked read, fetches
// the sound of a voice message, and types replies in.
//
// The page gets no IPC at all, on purpose. A capability for web.whatsapp.com
// would make it a remote origin that can reach the app's commands. Instead the
// bridge keeps its events in an outbox and rings by flipping an invisible
// character on the end of the page title; the title change is heard here, and
// the outbox is drained with an eval whose result comes back to Rust.
//
// The welcome never shows that window: it asks for the QR code itself, as a
// picture, and draws it on a screen of its own (`link`).
//
// The window exists only while it has something to do: the pill on and this
// machine linked, or a sign-in under way. It runs on a WebView2 profile of its
// own, and a profile is a whole set of Edge processes; it used to be built at
// launch for everyone, WhatsApp off included, and kept on about:blank. Built
// off the main thread (`ensure`), since WebView2 deadlocks building a window
// inside a command, and destroyed when it is no longer wanted. The profile,
// and the link in it, stay on disk between the two.

use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{LazyLock, Mutex};
use std::time::{Duration, Instant};

use serde_json::json;
use tauri::{AppHandle, Manager, Url, WebviewUrl, WebviewWindow, WebviewWindowBuilder};
use tokio::sync::oneshot;

use crate::log;
use crate::message_proto::{
    base64_decode, base64_encode, mime_for, whatsapp_display_name, whatsapp_events, whatsapp_is_summary,
    whatsapp_keeps_in_webview, whatsapp_message_id, AtoAudio, WhatsAppEvent, KIND_DIRECT, WHATSAPP_URL,
};
use crate::messages;
use crate::missed;
use crate::secrets;

pub const LABEL: &str = "whatsapp";

/// The bridge, the one the Mac bundles.
const BRIDGE: &str = include_str!("../../../shared/whatsapp-bridge.js");

/// Edge's own user agent. WhatsApp Web turns away a browser it does not know,
/// and WebView2's default names itself as embedded.
const USER_AGENT: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 \
     (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36 Edg/140.0.0.0";

const SUPERVISOR_POLL: Duration = Duration::from_secs(5);
/// Long enough for a reply with a few files; the bridge gives up on each step
/// well before this.
const SEND_TIMEOUT: Duration = Duration::from_secs(120);
/// How long a page being linked has to come up with a code.
const CODE_TIMEOUT: Duration = Duration::from_secs(60);
/// How long a page that may have been scanned is given to show its chats after
/// the screen with the code has gone — the Mac's `lingerTimeout`.
const LINGER_TIMEOUT: Duration = Duration::from_secs(180);
/// A little over what the bridge gives WhatsApp's servers.
const MEDIA_TIMEOUT: Duration = Duration::from_secs(70);

/// Whether the page is meant to be running, as last applied.
static RUNNING: AtomicBool = AtomicBool::new(false);
/// What the page last said about itself, for the status dot.
static PAGE_STATE: Mutex<&'static str> = Mutex::new("disconnected");
/// Replies waiting for the bridge to say how they went, by request id.
static PENDING: LazyLock<Mutex<HashMap<String, oneshot::Sender<Result<(), String>>>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));
/// Voice messages waiting for their sound, by request id.
static MEDIA: LazyLock<Mutex<HashMap<String, oneshot::Sender<Result<Vec<u8>, String>>>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));
/// The few played most recently, so a second press does not fetch one again.
static CLIPS: LazyLock<Mutex<Vec<(String, Vec<u8>)>>> = LazyLock::new(|| Mutex::new(Vec::new()));
/// The newest notification per conversation: its key is what opens that exact
/// chat when a reply goes out.
static LAST_KEY: LazyLock<Mutex<HashMap<String, String>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));
/// True while the window is up for the sign-in, which is when it hides itself
/// once linked. Opened on a conversation, it stays until it is closed.
static SIGNING_IN: AtomicBool = AtomicBool::new(false);
/// The conversation the window was opened for, and the notification that opens
/// it, until it is on screen: the page may still be loading, or asking for the
/// QR code first.
static WANTED: Mutex<Option<(String, Option<String>)>> = Mutex::new(None);

/// A phone being linked from the welcome.
struct Linking {
    /// The screen is up, and every code goes to it.
    wanted: bool,
    /// The page is asking to be scanned.
    at_code: bool,
    /// It was, and has taken the code down: scanned, most likely.
    left_code: bool,
    /// Nothing came in time. A new try loads the page again.
    failed: bool,
    /// When the wait is over: for a code while the screen is up, for the chats
    /// once it has gone.
    until: Option<Instant>,
}

static LINKING: Mutex<Linking> =
    Mutex::new(Linking { wanted: false, at_code: false, left_code: false, failed: false, until: None });

impl Linking {
    /// The page has to run for it: somebody is looking at the code, or has just
    /// scanned one and left.
    fn needs_page(&self) -> bool {
        self.wanted || self.until.is_some()
    }

    fn over(&mut self) {
        self.wanted = false;
        self.left_code = false;
        self.failed = false;
        self.until = None;
    }
}

// ── Window ───────────────────────────────────────────────────────────────────

/// Serialises building the window: the supervisor and a sign-in can both
/// find it missing at once.
static BUILDING: Mutex<()> = Mutex::new(());

/// The window, built hidden on about:blank if it does not exist yet. Never
/// on the main thread, where WebView2 deadlocks building a window inside a
/// command or comes up blank.
fn ensure(app: &AppHandle) -> Option<WebviewWindow> {
    let _building = BUILDING.lock().unwrap();
    if let Some(win) = window(app) {
        return Some(win);
    }
    build(app);
    window(app)
}

/// The window is no longer wanted: gone, with its profile's processes. Not
/// `close`, which the window answers by hiding itself (`build`).
fn discard(app: &AppHandle) {
    if let Some(win) = window(app) {
        if let Err(err) = win.destroy() {
            log::line(format!("whatsapp window could not be closed — {err}"));
        }
    }
}

/// The window, hidden, holding about:blank.
fn build(app: &AppHandle) {
    let data_dir = app
        .path()
        .app_local_data_dir()
        .map(|dir| dir.join("whatsapp-webview"))
        .ok();
    let Ok(blank) = Url::parse("about:blank") else { return };

    let ring = app.clone();
    let mut builder = WebviewWindowBuilder::new(app, LABEL, WebviewUrl::External(blank))
        // Must match the island's, or the window comes up blank with no error.
        .additional_browser_args(crate::BROWSER_ARGS)
        .title("WhatsApp")
        .inner_size(1000.0, 720.0)
        .min_inner_size(640.0, 480.0)
        .resizable(true)
        .skip_taskbar(false)
        .visible(false)
        // Never focused while hidden, which is nearly always (see the welcome's
        // window in lib.rs).
        .focused(false)
        .center()
        .user_agent(USER_AGENT)
        .initialization_script(BRIDGE)
        .on_navigation(|target| {
            if whatsapp_keeps_in_webview(target.as_str()) {
                return true;
            }
            // Refused. A web address opens in the browser, escaped for the
            // command line the system opens it with, as the pages' do; nothing
            // else reaches the system at all — WhatsAppWebController only ever
            // opens a `safeWebURL`.
            if crate::web::safe_web_url(target) {
                crate::web::open_with_system(target);
            }
            false
        })
        .on_document_title_changed(move |window, _title| {
            // The bridge's doorbell, or WhatsApp's own unread count changing.
            // Either way, whatever is waiting is collected; an empty outbox
            // costs one eval.
            drain(&ring, &window);
        });
    if let Some(dir) = data_dir {
        // Its own profile, so unlinking can clear it without signing anyone
        // out of ChatGPT in the other window.
        builder = builder.data_directory(dir);
    }

    match builder.build() {
        Ok(win) => {
            crate::web::keep_hosting(&win);
            let hidden = win.clone();
            win.on_window_event(move |event| {
                if let tauri::WindowEvent::CloseRequested { api, .. } = event {
                    // Hidden: the user closing the sign-in, or a conversation.
                    // Whether it is still wanted is the supervisor's to say
                    // (`apply`).
                    api.prevent_close();
                    SIGNING_IN.store(false, Ordering::SeqCst);
                    *WANTED.lock().unwrap() = None;
                    let _ = hidden.hide();
                    set_shown(&hidden, false);
                }
            });
        }
        Err(err) => log::line(format!("whatsapp window failed: {err}")),
    }
}

fn window(app: &AppHandle) -> Option<WebviewWindow> {
    app.get_webview_window(LABEL)
}

fn set_shown(win: &WebviewWindow, shown: bool) {
    let _ = win.eval(format!("window.__notchy && window.__notchy.setShown({shown})"));
}

fn navigate(win: &WebviewWindow, url: &str) {
    if let Ok(parsed) = Url::parse(url) {
        let _ = win.navigate(parsed);
    }
}

// ── Supervisor ───────────────────────────────────────────────────────────────

/// Whether this machine has been linked to a phone at least once.
pub fn is_linked() -> bool {
    secrets::get(messages::WHATSAPP_LINKED_KEY).is_some_and(|v| v == "1")
}

/// Keeps the page running exactly while the pill is on and the machine is
/// linked (or a sign-in is under way), and blank otherwise. Polls a setting,
/// not the network.
pub fn start(app: AppHandle) {
    tauri::async_runtime::spawn(async move {
        loop {
            watch_linking(&app);
            settle(&app);
            tokio::time::sleep(SUPERVISOR_POLL).await;
        }
    });
}

/// Serialises starting and stopping the page: the supervisor, and the welcome's
/// screen coming and going.
static SETTLING: Mutex<()> = Mutex::new(());

/// Starts or stops the page, as things stand. Never on the main thread, which
/// building the window needs.
fn settle(app: &AppHandle) {
    let _settling = SETTLING.lock().unwrap();
    let linked = !messages::held_back(messages::WHATSAPP)
        && messages::pill_enabled(app, messages::WHATSAPP_PILL)
        && is_linked();
    // Read before `apply`, not inside its call: the lock would be held for as
    // long as the window takes to build.
    let linking = LINKING.lock().unwrap().needs_page();
    apply(app, linked || linking);
}

fn apply(app: &AppHandle, wanted: bool) {
    let was = RUNNING.load(Ordering::SeqCst);
    if wanted == was {
        return;
    }
    if wanted {
        // Built here, on the supervisor's thread, the first time it is wanted.
        let Some(win) = ensure(app) else { return };
        RUNNING.store(true, Ordering::SeqCst);
        LINKING.lock().unwrap().at_code = false;
        set_state(app, "connecting", None);
        navigate(&win, WHATSAPP_URL);
        log::line("whatsapp: page started");
    } else {
        // A window on screen is somebody linking, or reading; leave it alone.
        if window(app).is_some_and(|win| win.is_visible().unwrap_or(false)) {
            return;
        }
        RUNNING.store(false, Ordering::SeqCst);
        discard(app);
        set_state(app, "disconnected", None);
        log::line("whatsapp: page stopped");
    }
}

fn set_state(app: &AppHandle, state: &'static str, detail: Option<String>) {
    {
        let mut current = PAGE_STATE.lock().unwrap();
        if *current == state && detail.is_none() {
            return;
        }
        *current = state;
    }
    messages::emit_status(app, messages::WHATSAPP, state, detail);
}

/// Shows the page for the QR code, starting it first if need be. The window
/// hides itself once the phone has scanned.
pub fn show_login(app: &AppHandle) {
    *WANTED.lock().unwrap() = None;
    SIGNING_IN.store(true, Ordering::SeqCst);
    present(app);
}

/// Shows the page on one conversation: the one Notchy is linked with, which is
/// where WhatsApp keeps it. Unlike the sign-in window it stays until it is
/// closed. `key` is the notification the message came from.
pub fn show_conversation(app: &AppHandle, chat: &str, key: Option<String>) {
    let chat = chat.trim();
    if chat.is_empty() {
        return;
    }
    SIGNING_IN.store(false, Ordering::SeqCst);
    *WANTED.lock().unwrap() = Some((chat.to_string(), key));
    present(app);
}

/// Opens the conversation that is waiting, once, and only when the page has its
/// chats on screen.
fn open_wanted(win: &WebviewWindow) {
    if *PAGE_STATE.lock().unwrap() != "connected" {
        return;
    }
    let Some((chat, key)) = WANTED.lock().unwrap().take() else { return };
    // Said again: a page that has loaded since the window came up has not
    // heard it, and one nobody is looking at closes the chat it opened.
    set_shown(win, true);
    let request = json!({ "chat": chat, "key": key.unwrap_or_default() });
    // The window is up with every chat in it, which is as near as it gets when
    // the conversation cannot be found.
    let _ = win.eval(format!("window.__notchy && window.__notchy.open({request})"));
}

/// Puts the page in front of everything, starting it first if need be.
///
/// From a command, so on the main thread: the rest happens on a thread of its
/// own, which may have to build the window first.
fn present(app: &AppHandle) {
    let app = app.clone();
    let started = std::thread::Builder::new().name("whatsapp-window".into()).spawn(move || {
        let Some(win) = ensure(&app) else {
            log::line("whatsapp window missing");
            return;
        };
        if !RUNNING.swap(true, Ordering::SeqCst) {
            navigate(&win, WHATSAPP_URL);
            set_state(&app, "connecting", None);
        }
        // Where it was put, if it is already up.
        if !win.is_visible().unwrap_or(false) {
            let _ = win.center();
        }
        let _ = win.show();
        let _ = win.unminimize();
        crate::web::bring_up(&win);
        set_shown(&win, true);
        open_wanted(&win);
    });
    if let Err(err) = started {
        log::line(format!("thread whatsapp-window failed to start — {err}"));
    }
}

/// Links a phone without the window: the page loads out of sight, and its QR
/// code goes to the welcome, each new one as it comes, until the phone has
/// scanned one or `stop_linking`. The Mac's `link`.
pub fn link(app: &AppHandle) {
    if *PAGE_STATE.lock().unwrap() == "connected" {
        return;
    }
    let again = {
        let mut linking = LINKING.lock().unwrap();
        let again = linking.failed;
        linking.over();
        linking.wanted = true;
        linking.until = Some(Instant::now() + CODE_TIMEOUT);
        again
    };
    on_a_thread("whatsapp-link", app, move |app| {
        let running = RUNNING.load(Ordering::SeqCst);
        settle(app);
        if !running {
            return;
        }
        let Some(win) = window(app) else { return };
        if again {
            LINKING.lock().unwrap().at_code = false;
            set_state(app, "connecting", None);
            navigate(&win, WHATSAPP_URL);
        } else {
            // A page already asking to be scanned says so only once.
            show_code(&win);
        }
    });
}

/// The screen with the code has gone. Without a scan the page goes too — but a
/// phone may have just scanned it, and the chats take a while to load: then it
/// is given the time to say so.
pub fn stop_linking(app: &AppHandle) {
    {
        let mut linking = LINKING.lock().unwrap();
        if !linking.wanted {
            return;
        }
        let scanned = linking.left_code;
        linking.over();
        if scanned {
            linking.until = Some(Instant::now() + LINGER_TIMEOUT);
        }
    }
    on_a_thread("whatsapp-link", app, |app| {
        if let Some(win) = window(app) {
            show_code(&win);
        }
        settle(app);
    });
}

/// Tells the page whether its codes are wanted, as things stand.
fn show_code(win: &WebviewWindow) {
    let wanted = LINKING.lock().unwrap().wanted;
    let _ = win.eval(format!("window.__notchy && window.__notchy.showCode({wanted})"));
}

/// Gives up on what took too long.
fn watch_linking(app: &AppHandle) {
    {
        let mut linking = LINKING.lock().unwrap();
        if !linking.until.is_some_and(|until| Instant::now() >= until) {
            return;
        }
        let waiting = linking.wanted;
        linking.until = None;
        if !waiting {
            return;
        }
        linking.failed = true;
    }
    log::line("whatsapp: no code to scan");
    set_state(app, "failed", Some("WhatsApp Web did not load".to_string()));
}

/// Runs `work` away from the main thread, which cannot build the window.
fn on_a_thread(name: &str, app: &AppHandle, work: impl FnOnce(&AppHandle) + Send + 'static) {
    let app = app.clone();
    if let Err(err) = std::thread::Builder::new().name(name.into()).spawn(move || work(&app)) {
        log::line(format!("thread {name} failed to start — {err}"));
    }
}

/// Unlinks this machine: the window goes and its profile is cleared — through
/// WebView2, which is what knows where in it the link is kept, so the window
/// is built for that if it is not up.
pub fn sign_out(app: &AppHandle) {
    let _ = secrets::set(messages::WHATSAPP_LINKED_KEY, "");
    missed::forgot_secret(messages::WHATSAPP_LINKED_KEY);
    CLIPS.lock().unwrap().clear();
    RUNNING.store(false, Ordering::SeqCst);
    SIGNING_IN.store(false, Ordering::SeqCst);
    LAST_KEY.lock().unwrap().clear();
    *WANTED.lock().unwrap() = None;
    set_state(app, "disconnected", None);
    log::line("whatsapp: signed out");
    let app = app.clone();
    let started = std::thread::Builder::new().name("whatsapp-sign-out".into()).spawn(move || {
        let mut cleared = false;
        if let Some(win) = ensure(&app) {
            let _ = win.hide();
            cleared = crate::platform::clear_profile_and_wait(win.as_ref(), Duration::from_secs(15));
            if !cleared {
                log::line("whatsapp: the profile could not be confirmed cleared");
                navigate(&win, "about:blank");
            }
        }
        // Kept, if the clear could not be confirmed: a window destroyed half
        // way through clearing could leave the link behind. Kept too if a new
        // sign-in has started meanwhile.
        if cleared && !RUNNING.load(Ordering::SeqCst) {
            discard(&app);
        }
    });
    if let Err(err) = started {
        log::line(format!("thread whatsapp-sign-out failed to start — {err}"));
    }
}

// ── Events ───────────────────────────────────────────────────────────────────

fn drain(app: &AppHandle, win: &WebviewWindow) {
    let app = app.clone();
    let _ = win.eval_with_callback(
        "(window.__notchy ? window.__notchy.drain() : [])",
        move |raw| {
            for event in whatsapp_events(&raw) {
                handle(&app, event);
            }
        },
    );
}

fn handle(app: &AppHandle, event: WhatsAppEvent) {
    match event {
        WhatsAppEvent::State("connected") => {
            {
                let mut linking = LINKING.lock().unwrap();
                linking.over();
                linking.at_code = false;
            }
            if !is_linked() {
                let _ = secrets::set(messages::WHATSAPP_LINKED_KEY, "1");
            }
            set_state(app, "connected", None);
            if let Some(win) = window(app) {
                // Linked: the sign-in window has done its job.
                if SIGNING_IN.load(Ordering::SeqCst) && win.is_visible().unwrap_or(false) {
                    let handle = win.clone();
                    tauri::async_runtime::spawn(async move {
                        tokio::time::sleep(Duration::from_millis(1200)).await;
                        // Unless it was turned to a conversation meanwhile.
                        if SIGNING_IN.swap(false, Ordering::SeqCst) {
                            let _ = handle.hide();
                            set_shown(&handle, false);
                        }
                    });
                }
                open_wanted(&win);
            }
        }
        WhatsAppEvent::State("qr") => {
            let wanted = {
                let mut linking = LINKING.lock().unwrap();
                linking.at_code = true;
                linking.left_code = false;
                linking.failed = false;
                // With the screen gone, not a scan after all: a new code, for
                // nobody. The supervisor stops the page.
                linking.until = linking.wanted.then(|| Instant::now() + CODE_TIMEOUT);
                linking.wanted
            };
            set_state(
                app,
                "failed",
                Some("Scan the QR code in Settings to connect WhatsApp.".to_string()),
            );
            if wanted {
                // A page just loaded has not been asked yet.
                if let Some(win) = window(app) {
                    show_code(&win);
                }
            }
        }
        WhatsAppEvent::State(_) => {
            let wanted = {
                let mut linking = LINKING.lock().unwrap();
                if linking.wanted {
                    linking.left_code |= linking.at_code;
                    linking.until = (!linking.left_code).then(|| Instant::now() + CODE_TIMEOUT);
                }
                linking.at_code = false;
                linking.wanted
            };
            if wanted {
                messages::emit_whatsapp_code(app, None);
            }
        }
        WhatsAppEvent::Code { image } => {
            {
                let mut linking = LINKING.lock().unwrap();
                if !linking.wanted {
                    return;
                }
                linking.until = None;
            }
            messages::emit_whatsapp_code(app, Some(image));
        }
        WhatsAppEvent::Message { key, chat, body, timestamp_ms, voice, sent_at_ms, quiet } => {
            let summary = whatsapp_is_summary(&chat);
            if !summary {
                LAST_KEY.lock().unwrap().insert(chat.clone(), key.clone());
            }
            missed::saw(messages::WHATSAPP, sent_at_ms);
            let body = body.trim().to_string();
            let name = whatsapp_display_name(&chat).unwrap_or_else(|| "WhatsApp".to_string());
            // Words say who wrote them, in a group. A voice message is its
            // sound, so the card says who is speaking and where, as
            // Mattermost's does.
            let speaker = voice.as_ref().and_then(|voice| voice.from.clone());
            let untold = voice.is_some().then(|| crate::i18n::t(&crate::i18n::current(), "Voice message"));
            let message = messages::MessageEvent {
                id: whatsapp_message_id(&key),
                source: messages::WHATSAPP,
                kind: KIND_DIRECT,
                channel: speaker.is_some().then(|| name.clone()),
                sender: speaker.unwrap_or(name),
                conversation_id: if summary { None } else { Some(chat) },
                text: Some(body.clone()).filter(|text| untold.is_none() && !text.is_empty()),
                body: match &untold {
                    Some(says) => format!("\u{1F3A4} {says}"),
                    None if body.is_empty() => "📎 Sent a file".to_string(),
                    None => body,
                },
                timestamp_ms,
                link: Some(WHATSAPP_URL.to_string()),
                audio: voice.map(|voice| AtoAudio {
                    attachment_id: voice.id.clone(),
                    storage_file_id: voice.id,
                    file_name: format!("{}.ogg", untold.unwrap_or_default()),
                    content_type: voice.mime,
                    duration_seconds: voice.seconds,
                    transcript_status: "none",
                    transcript: None,
                }),
                photo: None,
                files: Vec::new(),
            };
            if quiet {
                messages::emit_quiet_message(app, message);
            } else {
                messages::emit_message(app, message);
            }
        }
        WhatsAppEvent::Media { request_id, base64 } => {
            let sound = base64_decode(&base64).filter(|bytes| !bytes.is_empty());
            heard(&request_id, sound.ok_or_else(|| "it came empty".to_string()));
        }
        WhatsAppEvent::MediaFailed { request_id, reason } => heard(&request_id, Err(reason)),
        // The page is back. The ledger is asked now, before the live messages
        // move it on; the page waits for WhatsApp to finish delivering by
        // itself.
        WhatsAppEvent::Resuming => {
            if let (Some(since), Some(win)) = (missed::connected(messages::WHATSAPP, "linked"), window(app)) {
                let _ = win.eval(format!(
                    "window.__notchy && void window.__notchy.catchUp({{ since: {since} }})"
                ));
            }
        }
        WhatsAppEvent::CaughtUp => {
            missed::settled(messages::WHATSAPP);
            log::line("whatsapp: caught up");
        }
        WhatsAppEvent::Sent { request_id } => finish(request_id, Ok(())),
        WhatsAppEvent::SendFailed { request_id, reason } => {
            log::line(format!("whatsapp: send failed: {reason}"));
            finish(request_id, Err("WhatsApp did not take the reply".to_string()));
        }
        // Read or answered on the phone: done with on the island too, the way
        // the Ato console and the Mattermost app clear their cards.
        WhatsAppEvent::Settled { chat } => messages::emit_settled(app, messages::WHATSAPP, &chat),
    }
}

fn finish(request_id: Option<String>, result: Result<(), String>) {
    let Some(id) = request_id else { return };
    if let Some(waiting) = PENDING.lock().unwrap().remove(&id) {
        let _ = waiting.send(result);
    }
}

// ── Voice messages ───────────────────────────────────────────────────────────

fn heard(request_id: &str, sound: Result<Vec<u8>, String>) {
    if let Some(waiting) = MEDIA.lock().unwrap().remove(request_id) {
        let _ = waiting.send(sound);
    }
}

/// A voice message's audio, whole, for the card's player and for writing it
/// down. The page fetches it, because the key to it is the page's; WhatsApp is
/// not told that anybody listened. Kept for the six most recent.
/// `WhatsAppWebController.voiceNoteData` on the Mac.
pub async fn voice_note_bytes(app: &AppHandle, id: String) -> Result<Vec<u8>, String> {
    if let Some((_, clip)) = CLIPS.lock().unwrap().iter().find(|(known, _)| *known == id) {
        return Ok(clip.clone());
    }
    let say = |english: &str| crate::i18n::t(&crate::i18n::current(), english);
    if *PAGE_STATE.lock().unwrap() != "connected" {
        return Err(say("WhatsApp is not connected"));
    }
    let win = window(app).ok_or_else(|| say("WhatsApp is not connected"))?;

    let request_id = new_request_id();
    let request = json!({ "requestId": request_id, "id": id });
    let (tx, rx) = oneshot::channel();
    MEDIA.lock().unwrap().insert(request_id.clone(), tx);
    let asked = win.eval(format!("window.__notchy && void window.__notchy.media({request})"));
    let sound = match asked {
        Err(err) => Err(err.to_string()),
        Ok(()) => match tokio::time::timeout(MEDIA_TIMEOUT, rx).await {
            Ok(Ok(sound)) => sound,
            _ => Err("no answer from the page".to_string()),
        },
    };
    MEDIA.lock().unwrap().remove(&request_id);
    let sound = sound.map_err(|reason| {
        log::line(format!("whatsapp: audio failed: {reason}"));
        say("Couldn't load the audio")
    })?;
    let mut clips = CLIPS.lock().unwrap();
    clips.insert(0, (id, sound.clone()));
    clips.truncate(6);
    Ok(sound)
}

/// Unlike any other this run.
fn new_request_id() -> String {
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    format!("w{nanos}")
}

// ── Replies ──────────────────────────────────────────────────────────────────

/// Replies in a conversation by driving the page: open it, type, send, then
/// attach each file and send that.
pub async fn send_reply(
    app: AppHandle,
    conversation_id: String,
    message: String,
    attachments: Vec<String>,
) -> Result<(), String> {
    let chat = conversation_id.trim().to_string();
    if chat.is_empty() {
        return Err("There is nowhere to reply to this one.".to_string());
    }
    if *PAGE_STATE.lock().unwrap() != "connected" {
        return Err("WhatsApp is not connected".to_string());
    }
    let Some(win) = window(&app) else {
        return Err("WhatsApp is not connected".to_string());
    };

    let mut files = Vec::new();
    for path in &attachments {
        let name = std::path::Path::new(path)
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .unwrap_or_else(|| "file".to_string());
        let bytes = std::fs::read(path).map_err(|_| format!("Could not read {name}"))?;
        files.push(json!({ "name": name, "mime": mime_for(&name), "base64": base64_encode(&bytes) }));
    }

    let request_id = new_request_id();
    let key = LAST_KEY.lock().unwrap().get(&chat).cloned().unwrap_or_default();
    let request = json!({
        "requestId": request_id,
        "chat": chat,
        "key": key,
        "text": message,
        "files": files,
    });

    let (tx, rx) = oneshot::channel();
    PENDING.lock().unwrap().insert(request_id.clone(), tx);
    if win
        .eval(format!("window.__notchy && window.__notchy.send({request})"))
        .is_err()
    {
        PENDING.lock().unwrap().remove(&request_id);
        return Err("WhatsApp did not take the reply".to_string());
    }

    match tokio::time::timeout(SEND_TIMEOUT, rx).await {
        Ok(Ok(result)) => result,
        _ => {
            PENDING.lock().unwrap().remove(&request_id);
            Err("WhatsApp did not take the reply".to_string())
        }
    }
}
