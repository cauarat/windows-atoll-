// Message sources — the Rust side of MattermostClient.swift and
// AtoClient.swift.
//
// These are not pollers. Both hold a socket open, so they sit beside
// `integrations.rs` rather than inside it: `spawn()` there is a ticker that
// declines to work while paused, which is the wrong shape for a connection
// that has to be torn down and rebuilt.
//
// What they share with the pollers is the contract: emit an event and let the
// island own the badge, the sound and the pop-up. Nothing connects until the
// user has switched the pill on and stored credentials.
//
// Everything decided purely by its inputs lives in `message_proto`, where it
// is unit-tested. This file is the part that needs a running app.

use std::sync::atomic::Ordering;
use std::sync::Mutex;

use serde::Serialize;
use tauri::{AppHandle, Emitter, Manager};

use crate::integrations::PAUSED;
use crate::island::WINDOW_LABEL;
use crate::ONBOARDING_LABEL;

/// A message that arrived. One shape for both sources, so the island never
/// switches on a source string — the mistake Atoll had to undo after the same
/// `switch` drifted apart across four files.
#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct MessageEvent {
    /// The source's own id, used to drop duplicates when a reconnect replays
    /// history.
    pub id: String,
    /// "mattermost", "ato" or "whatsapp".
    pub source: &'static str,
    /// "directMessage", "mention", "channel" or "generic".
    pub kind: &'static str,
    pub sender: String,
    /// None for a direct message, where the sender is the conversation.
    pub channel: Option<String>,
    /// What a reply is addressed to: a Mattermost channel, an Ato conversation.
    pub conversation_id: Option<String>,
    pub body: String,
    /// Milliseconds since the epoch, which is what JS `Date` wants.
    pub timestamp_ms: i64,
    pub link: Option<String>,
    /// A voice message, when that is what this was. `body`
    /// then holds its transcript, or says it is a voice message while there
    /// is none, so the list, the pill and the ticker need to know nothing
    /// about audio.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub audio: Option<crate::message_proto::AtoAudio>,
    /// A photo, when one came — from Mattermost or Ato. `body` then says so,
    /// with what was written beside it; the card draws the photo itself.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub photo: Option<crate::message_proto::MessagePhoto>,
    /// What the sender wrote, exactly — None when they wrote nothing: a voice
    /// message, a photo alone, a file. What Copy puts on the clipboard.
    /// `body` cannot stand in for it: it is what the card *says*, and for
    /// those it says "📷 Photo" or "📎 Sent a file". `InboxMessage.text` on
    /// the Mac.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    /// Every file that came with it, in the order the service lists them —
    /// the photo and the voice note among them when there is one. The card
    /// draws only those two; Copy hands on all of them, which for a PDF or a
    /// spreadsheet is the only thing the island does with it. Empty when
    /// nothing came, or when the service has not said yet.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub files: Vec<crate::message_proto::MessageFile>,
}

/// A message already on the island, changed — a voice message's transcript
/// arriving after it. Never announced again: the id is what the island keys on.
#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct MessageUpdate {
    pub id: String,
    pub body: String,
    pub audio: Option<crate::message_proto::AtoAudio>,
    /// Left off when the update is not about a photo, so a transcript
    /// arriving never takes one away.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub photo: Option<crate::message_proto::MessagePhoto>,
    /// Left off when the update is not about the files — the post's files
    /// arriving after it, from a server that left them out.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub files: Option<Vec<crate::message_proto::MessageFile>>,
}

/// A conversation answered or read somewhere other than Notchy — from the
/// console, the app, another device — so what is waiting here from it is done
/// with. The island marks those read, as `MessageInbox` does on the Mac.
#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct MessageSettled {
    pub source: &'static str,
    pub conversation_id: String,
}

/// Where a source stands. Drives the dot in settings and the pill's idle card.
#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct ConnectionStatus {
    pub source: &'static str,
    /// "disconnected", "connecting", "connected" or "failed".
    pub state: &'static str,
    /// The username when connected, the reason when failed.
    pub detail: Option<String>,
}

/// The settings window, which draws the same dots the island does.
const SETTINGS_LABEL: &str = "settings";

pub const MATTERMOST: &str = "mattermost";
pub const ATO: &str = "ato";
pub const WHATSAPP: &str = "whatsapp";

/// Pill ids, which are contract values exactly like every other pill id.
pub const MATTERMOST_PILL: &str = "integration_mattermost";
pub const ATO_PILL: &str = "integration_ato";
pub const WHATSAPP_PILL: &str = "integration_whatsapp";

/// Credential Manager keys, alongside the ones `integrations.ts` already maps.
pub const MATTERMOST_URL_KEY: &str = "mattermost-url";
/// Actuar's own server, which is where a Notchy signs in until somebody types
/// another address — `MattermostSettings.defaultServerURL` on the Mac, and
/// `MATTERMOST_SERVER` in core/state.ts for the pages.
pub const MATTERMOST_SERVER: &str = "https://team.actuar.group";
pub const MATTERMOST_LOGIN_KEY: &str = "mattermost-login";
pub const MATTERMOST_PASSWORD_KEY: &str = "mattermost-password";
pub const MATTERMOST_TOKEN_KEY: &str = "mattermost-token";
pub const ATO_EMAIL_KEY: &str = "ato-email";
pub const ATO_PASSWORD_KEY: &str = "ato-password";
pub const ATO_TOKEN_KEY: &str = "ato-token";
pub const ATO_TOKEN_ID_KEY: &str = "ato-token-id";
/// The Agenda's own session with the commercial panel. Its account is Ato's:
/// the panel signs in with the same Actuar e-mail and password.
pub const AGENDA_TOKEN_KEY: &str = "agenda-token";
pub const AGENDA_TOKEN_ID_KEY: &str = "agenda-token-id";
/// Not a secret: "1" once this machine has been linked to a phone. Kept with
/// the others because `integrations.ts` reads a pill's "configured" from here.
/// The WhatsApp session itself lives in the page's own WebView2 profile.
pub const WHATSAPP_LINKED_KEY: &str = "whatsapp-linked";

/// The Mattermost address typed, or the default while none is.
pub fn mattermost_server() -> String {
    crate::secrets::get(MATTERMOST_URL_KEY).unwrap_or_else(|| MATTERMOST_SERVER.to_string())
}

/// ClickMassa's keys, kept only so a fresh start can delete what an older
/// build left in the Credential Manager — one of them is a password.
pub const RETIRED_CLICKMASSA_KEYS: [&str; 4] =
    ["clickmassa-url", "clickmassa-email", "clickmassa-password", "clickmassa-token"];

/// What was said to the island before its window was listening, in order;
/// None once it is. An event nobody hears is gone, and a message is not a
/// thing to lose: the ones missed overnight are asked for within a second of
/// connecting, which on a slow start is before the window has loaded.
static EARLY: Mutex<Option<Vec<(&'static str, serde_json::Value)>>> = Mutex::new(Some(Vec::new()));

fn tell_island<T: Serialize + Clone>(app: &AppHandle, event: &'static str, payload: T) {
    if let Ok(mut early) = EARLY.lock() {
        if let Some(waiting) = early.as_mut() {
            waiting.extend(serde_json::to_value(payload).ok().map(|payload| (event, payload)));
            return;
        }
    }
    let _ = app.emit_to(WINDOW_LABEL, event, payload);
}

/// The island's window hears messages from here on, starting with the ones it
/// was not there for.
pub fn island_listens(app: &AppHandle) {
    // Told while the lock is held, so nothing new gets in ahead of them.
    let Ok(mut early) = EARLY.lock() else { return };
    for (event, payload) in early.take().into_iter().flatten() {
        let _ = app.emit_to(WINDOW_LABEL, event, payload);
    }
}

pub fn emit_message(app: &AppHandle, message: MessageEvent) {
    tell_island(app, "message", message);
}

/// The messages one post became, or the ones that came while nobody was
/// listening, in order. All of them are taken in; only the last is announced,
/// because they are one thing that happened — `announcing` in
/// `MessageInbox.ingest` on the Mac.
pub fn emit_messages(app: &AppHandle, arrived: Vec<MessageEvent>) {
    let last = arrived.len().saturating_sub(1);
    for (index, message) in arrived.into_iter().enumerate() {
        if index == last {
            emit_message(app, message);
        } else {
            emit_quiet_message(app, message);
        }
    }
}

/// One of several, and not the last of them.
pub fn emit_quiet_message(app: &AppHandle, message: MessageEvent) {
    tell_island(app, "message", QuietMessage { message, quiet: true });
}

/// A message the island takes in without a sound and without opening.
#[derive(Serialize, Clone, Debug)]
struct QuietMessage {
    #[serde(flatten)]
    message: MessageEvent,
    quiet: bool,
}

pub fn emit_message_update(app: &AppHandle, update: MessageUpdate) {
    tell_island(app, "message-updated", update);
}

pub fn emit_settled(app: &AppHandle, source: &'static str, conversation_id: &str) {
    let settled = MessageSettled { source, conversation_id: conversation_id.to_string() };
    tell_island(app, "message-settled", settled);
}

/// Where each source stands, as last said: for a page that was not there to
/// hear it (`standing`).
static STANDING: Mutex<Vec<ConnectionStatus>> = Mutex::new(Vec::new());

/// Every window that draws a source's status hears this.
///
/// The island paints the one on the pill, the settings window the one beside
/// the credentials. Addressing only the island left Settings with no live
/// status at all: it fell back to what was stored, so a failure it had once
/// latched stayed on screen however the credentials changed -- see the note
/// above the `message-status` listener in settings/main.ts. The welcome's rows
/// are the third to listen.
pub fn emit_status(app: &AppHandle, source: &'static str, state: &'static str, detail: Option<String>) {
    let status = ConnectionStatus { source, state, detail };
    {
        let mut standing = STANDING.lock().unwrap();
        standing.retain(|known| known.source != source);
        standing.push(status.clone());
    }
    for window in [WINDOW_LABEL, SETTINGS_LABEL, ONBOARDING_LABEL] {
        let _ = app.emit_to(window, "message-status", status.clone());
    }
    // An account that can bring a voice message is an account that will, so
    // what writes it down is fetched before the first one is waiting on it.
    if state == "connected" && matches!(source, ATO | MATTERMOST | WHATSAPP) {
        tauri::async_runtime::spawn(crate::voice_text::prepare(app.path().resource_dir().ok()));
    }
}

/// Where every source that has said anything stands.
pub fn standing() -> Vec<ConnectionStatus> {
    STANDING.lock().unwrap().clone()
}

/// The QR code WhatsApp Web is showing, as a picture, for the welcome to draw;
/// None once it is no longer the one to scan. Links whoever scans it to this
/// machine, so it goes to that one window, while it is asked for, and is never
/// written anywhere.
pub fn emit_whatsapp_code(app: &AppHandle, image: Option<String>) {
    let _ = app.emit_to(ONBOARDING_LABEL, "whatsapp-code", image);
}

// ── Under the welcome ────────────────────────────────────────────────────────

/// The sources signed in to from the first-run welcome. Everything is paused
/// under it, these excepted: somebody is waiting to hear how it went.
static ASKED_FOR: Mutex<Vec<&'static str>> = Mutex::new(Vec::new());

/// Lets `source` run under the welcome.
pub fn ask_for(source: &'static str) {
    let mut asked = ASKED_FOR.lock().unwrap();
    if !asked.contains(&source) {
        asked.push(source);
    }
}

/// The welcome is over, or Notchy was switched off: the master switch alone
/// decides again.
pub fn forget_asked() {
    ASKED_FOR.lock().unwrap().clear();
}

/// Whether `source` has to stay quiet: Notchy is off or waiting under the
/// welcome, and nobody has asked for this one there.
pub fn held_back(source: &'static str) -> bool {
    PAUSED.load(Ordering::Relaxed) && !ASKED_FOR.lock().unwrap().contains(&source)
}

/// True when the user has this source's pill switched on.
///
/// Asked before any socket is opened: a source that is off holds no socket and
/// makes no request.
pub fn pill_enabled(app: &AppHandle, pill_id: &str) -> bool {
    app.try_state::<crate::Shared>()
        .map(|shared| {
            let settings = shared.settings.lock().unwrap();
            settings.active_integrations.iter().any(|x| x == pill_id)
        })
        .unwrap_or(false)
}
