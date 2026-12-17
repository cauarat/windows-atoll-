// Ato — the Rust port of AtoClient.swift.
//
// Ato is Actuar's support inbox, inside novo.actuar.com, and it took over from
// ClickMassa. It speaks two protocols: REST for signing in, finding out who you
// are and replying, and a SignalR hub that pushes every conversation in the
// workspace. This file is the running half; everything decided purely by its
// inputs lives in `message_proto`, where it is unit-tested against frames
// captured off the real hub.
//
// What was learned the hard way, and is not decoration:
//
// 1. **The filter.** The hub carries the whole workspace — every agent, and
//    the bot talking to customers before anyone is assigned.
//    `message_proto::ato_should_notify` is what keeps the island from opening
//    for the whole company's WhatsApp, and the `atoNotify*` settings which of
//    the console's lists (Minha caixa, Pendentes, Acompanhando…) the person
//    wants. Mentions and Reclame AQUI come on events of their own, and their
//    cards cannot be answered: a reply would reach the customer.
//
// 2. **Sign-in is Actuar's, and it is rate-limited like any other.** The
//    session is held and reused, refreshed through `/Auth/Refresh` ahead of its
//    two-hour expiry, and a full sign-in happens at most once a minute however
//    badly the socket behaves.
//
// 3. **Listening never changes your presence.** The console's `Heartbeat` is
//    what marks an agent online, and this client never invokes it.
//
// Nothing here connects, and nothing reaches the network, until the user has
// switched the Ato pill on and stored an email and a password.

use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{LazyLock, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use futures_util::{SinkExt, StreamExt};
use serde_json::{json, Value};
use tauri::AppHandle;
use tokio_tungstenite::tungstenite::Message as WsMessage;

use crate::integrations::PAUSED;
use crate::log;
use crate::message_proto::{
    ato_conversation_link, ato_display_name, ato_hub_url, ato_memberships, ato_message_id,
    ato_engagement, ato_needs_answerer_lookup, ato_normalized_email, ato_password_digest, ato_should_notify, backoff_delay, clock_jitter,
    ato_read_states, ato_read_states_url, ato_settles,
    ato_storage_object_id, jwt_expiry_secs, mime_for, percent_encode, signalr_records,
    ato_apply_transcribed, ato_is_attachment_preview, ato_latest_customer_message_url,
    ato_files, ato_object_url, ato_storage_object_url, ato_tenant_id, ato_voice_note, AtoAudio,
    ato_complaint_message_id, ato_complaint_notice, ato_first_mention, ato_follows,
    ato_following_url, ato_mention_is_for_me, ato_mention_message_id, ato_mention_url,
    AtoBellEntry, AtoInboxView, AtoMention, AtoViews, KIND_GENERIC, KIND_MENTION,
    AtoEngagement, AtoMembership, AtoUpdate, ATO_SENDER_AGENT, ATO_ENGAGEMENT_LIFETIME_SECS, ATO_ACCOUNTS, ATO_APP, ATO_CHAT_UPLOAD_FOLDER, ATO_MAX_UPLOAD_BYTES,
    ATO_STORAGE_SERVICE, ATO_SUPPORT_SERVICE, ATO_USER_SERVICE, KIND_DIRECT,
    SIGNALR_HANDSHAKE, SIGNALR_PING,
};
use crate::messages;
use crate::secrets;

// ── Timings, matching the Swift client's ─────────────────────────────────────

const REQUEST_TIMEOUT: Duration = Duration::from_secs(20);
/// How long the hub has to answer the handshake.
const OPEN_DEADLINE: Duration = Duration::from_secs(20);
/// SignalR's server pings every 15 seconds; this much silence is three missed.
const IDLE_LIMIT: Duration = Duration::from_secs(45);
/// The server drops a client it has not heard from in 30 seconds.
const PING_INTERVAL: Duration = Duration::from_secs(15);
const POLL_SLICE: Duration = Duration::from_secs(2);
const IDLE_POLL: Duration = Duration::from_secs(5);
const UNCONFIGURED_POLL: Duration = Duration::from_secs(15);
/// The floor between two full sign-ins.
const MIN_LOGIN_INTERVAL: Duration = Duration::from_secs(60);
/// How long before a token's `exp` to trade it for the next one.
const REFRESH_LEAD_SECS: i64 = 10 * 60;
/// A stored token with less than this left is not worth opening a socket on.
const USABLE_FOR_SECS: i64 = 5 * 60;

const USER_AGENT: &str =
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) \
     Chrome/124.0.0.0 Safari/537.36";

// ── State ────────────────────────────────────────────────────────────────────

/// Who we are, from `/Agents/me`, plus the names worth putting on a card.
#[derive(Clone, Debug, Default)]
struct Session {
    token: String,
    memberships: Vec<AtoMembership>,
    queue_names: HashMap<String, String>,
    username: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct Config {
    email: String,
    password: String,
}

static GENERATION: AtomicU64 = AtomicU64::new(0);
static STOPPED: AtomicBool = AtomicBool::new(true);
static SESSION: Mutex<Option<Session>> = Mutex::new(None);
static LAST_LOGIN: Mutex<Option<Instant>> = Mutex::new(None);
static BYPASS_LOGIN_FLOOR: AtomicBool = AtomicBool::new(false);

/// Contact names by id: an update names the contact by id only, and the same
/// few people write again and again.
static CONTACTS: LazyLock<Mutex<HashMap<String, String>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));
/// Conversations you replied to, by lowercased id, with when — see
/// `message_proto::ato_engagement`. On disk as well as here: a restart between
/// your reply and the customer's answer must not make the answer someone
/// else's. Ids only, nothing anyone said.
static ENGAGED: LazyLock<Mutex<HashMap<String, i64>>> =
    LazyLock::new(|| Mutex::new(load_engaged()));

/// Conversations already asked about this session, so a busy one costs one
/// request rather than one per message.
static ANSWERER_CHECKED: LazyLock<Mutex<std::collections::HashSet<String>>> =
    LazyLock::new(|| Mutex::new(std::collections::HashSet::new()));

/// The last customer message already announced, per conversation.
static ANNOUNCED: LazyLock<Mutex<HashMap<String, String>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

/// Open conversations you follow (Acompanhando), lowercased: loaded with the
/// session, kept by `onConversationFollowersChanged` after.
static FOLLOWED: LazyLock<Mutex<std::collections::HashSet<String>>> =
    LazyLock::new(|| Mutex::new(std::collections::HashSet::new()));
/// Colleagues' names by lowercased agent id, for a mention's card.
static AGENTS: LazyLock<Mutex<HashMap<String, String>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));
/// Mentions and bell entries already carded — their events can repeat.
static NOTICES: LazyLock<Mutex<std::collections::HashSet<String>>> =
    LazyLock::new(|| Mutex::new(std::collections::HashSet::new()));

/// Uploads get longer than a request: a 25 MB file on a slow line.
static UPLOADS: LazyLock<reqwest::Client> = LazyLock::new(|| {
    reqwest::Client::builder()
        .timeout(Duration::from_secs(120))
        .build()
        .unwrap_or_default()
});

static HTTP: LazyLock<reqwest::Client> = LazyLock::new(|| {
    reqwest::Client::builder()
        .timeout(REQUEST_TIMEOUT)
        .build()
        .unwrap_or_default()
});

// ── Public surface ───────────────────────────────────────────────────────────

/// Starts the Ato supervisor. Safe at boot: it connects nothing until the pill
/// is on and the credentials are there. Calling it again replaces the running
/// supervisor rather than adding a second one.
pub fn start(app: AppHandle) {
    STOPPED.store(false, Ordering::SeqCst);
    let generation = GENERATION.fetch_add(1, Ordering::SeqCst) + 1;
    tauri::async_runtime::spawn(async move {
        supervise(app, generation).await;
    });
}

/// Starts again now, throwing the stored session away and skipping the
/// sign-in floor once. Only for a person pressing Sign in.
pub fn sign_in_now(app: AppHandle) {
    // Both halves: a refresh would otherwise bring back the session of
    // whoever was signed in before.
    forget_session();
    let _ = secrets::set(messages::ATO_TOKEN_ID_KEY, "");
    BYPASS_LOGIN_FLOOR.store(true, Ordering::SeqCst);
    start(app);
}

#[allow(dead_code)]
pub fn disconnect() {
    STOPPED.store(true, Ordering::SeqCst);
    GENERATION.fetch_add(1, Ordering::SeqCst);
}

/// Replies to a conversation from the card.
///
/// Files go the console's way: each is uploaded to the storage service's chat
/// folder first, which answers a `StorageObjectId`, and the one message then
/// carries the text and every file as `Attachments`. A voice message is an
/// audio file among them, as it is there.
pub async fn send_reply(
    conversation_id: String,
    message: String,
    attachments: Vec<String>,
) -> Result<(), String> {
    let text = message.trim().to_string();
    if text.is_empty() && attachments.is_empty() {
        return Ok(());
    }
    let conversation_id = conversation_id.trim().to_string();
    if conversation_id.is_empty() {
        return Err("There is nowhere to reply to this one.".to_string());
    }
    let Some(config) = configuration() else {
        return Err("Not signed in to Ato".to_string());
    };

    // Read up front, so a file that cannot go is said before anything has.
    let mut files = Vec::new();
    for path in &attachments {
        let name = std::path::Path::new(path)
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .unwrap_or_else(|| "file".to_string());
        let bytes = std::fs::read(path).map_err(|_| format!("Could not read {name}"))?;
        if bytes.len() > ATO_MAX_UPLOAD_BYTES {
            return Err(format!("{name} is larger than Ato takes (25 MB)"));
        }
        files.push(PendingFile { mime: mime_for(&name), name, bytes });
    }

    // What has been uploaded survives a token running out halfway.
    let mut uploaded: Vec<Value> = Vec::new();
    let client_id = client_message_id();
    let token = usable_token().unwrap_or_default();
    let sent = match send_once(&token, &conversation_id, &client_id, &text, &files, &mut uploaded).await {
        Ok(()) => Ok(()),
        Err(error) if error.unauthorized => {
            // Two hours is short enough to run out between a card arriving and
            // the reply being typed.
            BYPASS_LOGIN_FLOOR.store(true, Ordering::SeqCst);
            let token = fresh_token(&config).await.map_err(|e| e.text)?;
            send_once(&token, &conversation_id, &client_id, &text, &files, &mut uploaded)
                .await
                .map_err(|e| e.text)
        }
        Err(error) => Err(error.text),
    };
    // Answered from the card: the customer's next word is yours, without
    // waiting for the echo on the hub to say so.
    if sent.is_ok() {
        set_engaged(&conversation_id, true);
    }
    sent
}

// ── Read in the console ──────────────────────────────────────────────────────

/// When you last read a conversation in the console, for the island.
#[derive(serde::Serialize, Clone, Debug, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ReadState {
    pub conversation_id: String,
    pub last_read_ms: i64,
}

/// Said once per session: a query the service refuses would otherwise write
/// the same line every half minute.
static READ_STATES_REFUSED: AtomicBool = AtomicBool::new(false);

/// At most this many conversations asked about at once — the island holds
/// fifty messages, and the filter is one clause per conversation.
const READ_STATES_LIMIT: usize = 25;

/// When you last read each of these conversations in the console: opening one
/// there stamps `LastReadOnUtc` on your agent state, and nothing on the hub
/// says so. The island asks every so often while something from Ato is
/// waiting, and clears what was read after it arrived — the way the console's
/// own unread badge goes. Empty when not signed in, or when Ato did not answer.
pub async fn read_states(conversation_ids: Vec<String>) -> Result<Vec<ReadState>, String> {
    let agent_ids: Vec<String> = SESSION
        .lock()
        .ok()
        .and_then(|guard| guard.as_ref().map(|s| s.memberships.iter().map(|m| m.agent_id.clone()).collect()))
        .unwrap_or_default();
    // Ids go into an OData filter: only a GUID's characters, and only so many.
    let ids: Vec<String> = conversation_ids
        .into_iter()
        .map(|id| id.trim().to_string())
        .filter(|id| !id.is_empty() && id.len() <= 64 && id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-'))
        .take(READ_STATES_LIMIT)
        .collect();
    let Some(url) = ato_read_states_url(&agent_ids, &ids) else { return Ok(Vec::new()) };
    let Some(token) = usable_token() else { return Ok(Vec::new()) };

    let response = get(&token, &url).await.map_err(|error| error.text)?;
    if response.status().as_u16() != 200 {
        if !READ_STATES_REFUSED.swap(true, Ordering::SeqCst) {
            log::line(format!("ato: read states answered {}", response.status().as_u16()));
        }
        return Ok(Vec::new());
    }
    let page = response.json::<Value>().await.map_err(|error| error.to_string())?;
    // Of several rows for one conversation — one per workspace you are an
    // agent in — the latest read wins.
    let mut latest: HashMap<String, i64> = HashMap::new();
    for (conversation_id, read_at) in ato_read_states(&page) {
        let Some(ms) = iso8601_millis(&read_at) else { continue };
        let entry = latest.entry(conversation_id).or_insert(ms);
        if ms > *entry {
            *entry = ms;
        }
    }
    Ok(latest
        .into_iter()
        .map(|(conversation_id, last_read_ms)| ReadState { conversation_id, last_read_ms })
        .collect())
}

// ── Conversations you are answering ──────────────────────────────────────────

/// Asks Ato who answered this conversation last.
async fn last_answerer_is_me(token: &str, session: &Session, update: &AtoUpdate) -> bool {
    let Some(membership) = session.memberships.iter().find(|m| {
        update.workspace_id.as_deref().is_some_and(|w| w.eq_ignore_ascii_case(&m.workspace_id))
    }) else {
        return false;
    };
    let url = format!(
        "{ATO_SUPPORT_SERVICE}/OData/Messages?$filter={}&$orderby={}&$top=1&$select=SenderId",
        percent_encode(&format!(
            "ConversationId eq {} and SenderType eq 'Agent'",
            update.conversation_id
        )),
        percent_encode("AddedOnUtc desc"),
    );
    let Ok(response) = get(token, &url).await else { return false };
    if response.status().as_u16() != 200 {
        return false;
    }
    let Ok(page) = response.json::<Value>().await else { return false };
    page.pointer("/value/0/SenderId")
        .and_then(Value::as_str)
        .is_some_and(|id| id.eq_ignore_ascii_case(&membership.agent_id))
}

fn engaged_path() -> std::path::PathBuf {
    crate::settings::local_dir().join("ato-engaged.json")
}

fn load_engaged() -> HashMap<String, i64> {
    let now = now_millis() / 1_000;
    std::fs::read(engaged_path())
        .ok()
        .and_then(|bytes| serde_json::from_slice::<HashMap<String, i64>>(&bytes).ok())
        .unwrap_or_default()
        .into_iter()
        .filter(|(_, at)| now - at < ATO_ENGAGEMENT_LIFETIME_SECS)
        .collect()
}

fn set_engaged(conversation_id: &str, on: bool) {
    let key = conversation_id.to_lowercase();
    let now = now_millis() / 1_000;
    let Ok(mut map) = ENGAGED.lock() else { return };
    if on {
        map.insert(key, now);
    } else if map.remove(&key).is_none() {
        return;
    }
    map.retain(|_, at| now - *at < ATO_ENGAGEMENT_LIFETIME_SECS);
    if let Ok(json) = serde_json::to_vec(&*map) {
        if crate::platform::ensure_private_dir(&crate::settings::local_dir()).is_ok() {
            let _ = std::fs::write(engaged_path(), json);
        }
    }
}

struct PendingFile {
    name: String,
    mime: &'static str,
    bytes: Vec<u8>,
}

async fn send_once(
    token: &str,
    conversation_id: &str,
    client_id: &str,
    text: &str,
    files: &[PendingFile],
    uploaded: &mut Vec<Value>,
) -> Result<(), ClientError> {
    while uploaded.len() < files.len() {
        let file = &files[uploaded.len()];
        let id = upload_file(token, file).await?;
        uploaded.push(json!({
            "StorageFileId": id,
            "FileName": file.name,
            "ContentType": file.mime,
            "SizeBytes": file.bytes.len(),
        }));
    }
    post_reply(token, conversation_id, client_id, text, uploaded).await
}

/// `POST /FileUpload/Upload?folder=19`: the file and its content type as form
/// fields, answering the `StorageObjectId` a message attaches.
async fn upload_file(token: &str, file: &PendingFile) -> Result<String, ClientError> {
    if token.is_empty() {
        return Err(ClientError::unauthorized("Not signed in to Ato"));
    }
    let part = reqwest::multipart::Part::bytes(file.bytes.clone())
        .file_name(file.name.clone())
        .mime_str(file.mime)
        .map_err(|e| ClientError::new(format!("Ato did not accept {}: {e}", file.name)))?;
    let form = reqwest::multipart::Form::new()
        .part("file", part)
        .text("contentType", file.mime.to_string());
    let sent = UPLOADS
        .post(format!("{ATO_STORAGE_SERVICE}/FileUpload/Upload?folder={ATO_CHAT_UPLOAD_FOLDER}"))
        .header("Accept", "application/json")
        .header("Authorization", format!("Bearer {token}"))
        .header("User-Agent", USER_AGENT)
        .header("Origin", ATO_APP)
        .header("Referer", format!("{ATO_APP}/"))
        .multipart(form)
        .send()
        .await;
    let response = match sent {
        Ok(response) => response,
        Err(error) => return Err(ClientError::transport(format!("Could not send: {error}"))),
    };
    match response.status().as_u16() {
        200 | 201 => {
            let body = response.text().await.unwrap_or_default();
            ato_storage_object_id(&body)
                .ok_or_else(|| ClientError::new(format!("Ato did not accept {}", file.name)))
        }
        401 => Err(ClientError::unauthorized("Session expired")),
        413 => Err(ClientError::new(format!("{} is larger than Ato takes (25 MB)", file.name))),
        _ => Err(ClientError::new(format!("Ato did not accept {}", file.name))),
    }
}

// ── Supervisor ───────────────────────────────────────────────────────────────

enum Outcome {
    Stop,
    Retry { reason: String, was_connected: bool },
    Fatal(ClientError),
}

async fn supervise(app: AppHandle, generation: u64) {
    let mut attempt: u32 = 0;
    let mut announced: Option<(&'static str, Option<String>)> = None;

    loop {
        if is_stale(generation) {
            break;
        }

        if PAUSED.load(Ordering::Relaxed) || !messages::pill_enabled(&app, messages::ATO_PILL) {
            announce(&app, &mut announced, "disconnected", None);
            if !sleep_unless_stale(IDLE_POLL, generation).await {
                break;
            }
            continue;
        }

        let Some(config) = configuration() else {
            announce(&app, &mut announced, "failed",
                     Some("Add your Actuar email and password".to_string()));
            if !sleep_unless_stale(UNCONFIGURED_POLL, generation).await {
                break;
            }
            continue;
        };

        announce(&app, &mut announced, "connecting", None);

        match run_attempt(&app, &config, generation, &mut announced).await {
            Outcome::Stop => continue,
            Outcome::Retry { reason, was_connected } => {
                announce(&app, &mut announced, "failed", Some(reason));
                if was_connected {
                    attempt = 0;
                }
                let delay = backoff_delay(attempt, clock_jitter());
                attempt = attempt.saturating_add(1);
                if !sleep_unless_stale(delay, generation).await {
                    break;
                }
            }
            Outcome::Fatal(error) => {
                forget_session();
                attempt = 0;
                announce(&app, &mut announced, "failed", Some(error.text.clone()));
                log::line(format!("ato: {}", error.text));

                if let Some(wait) = error.retry_after {
                    if !sleep_unless_stale(wait + Duration::from_secs(1), generation).await {
                        break;
                    }
                    continue;
                }
                // A wrong password does not fix itself; sit still until the
                // credentials actually change.
                if !park_until_changed(&app, &config, generation).await {
                    break;
                }
            }
        }
    }

    if STOPPED.load(Ordering::SeqCst) {
        announce(&app, &mut announced, "disconnected", None);
    }
}

async fn park_until_changed(app: &AppHandle, failed_with: &Config, generation: u64) -> bool {
    loop {
        if !sleep_unless_stale(UNCONFIGURED_POLL, generation).await {
            return false;
        }
        if PAUSED.load(Ordering::Relaxed) || !messages::pill_enabled(app, messages::ATO_PILL) {
            return true;
        }
        if configuration().as_ref() != Some(failed_with) {
            return true;
        }
    }
}

async fn run_attempt(
    app: &AppHandle,
    config: &Config,
    generation: u64,
    announced: &mut Option<(&'static str, Option<String>)>,
) -> Outcome {
    let token = match fresh_token(config).await {
        Ok(token) => token,
        Err(error) if error.transport => {
            return Outcome::Retry { reason: error.text, was_connected: false }
        }
        Err(error) => return Outcome::Fatal(error),
    };

    let session = match load_session(&token, &config.email).await {
        Ok(session) => session,
        Err(error) if error.unauthorized => {
            // Refused outright: forget it, and the next pass signs in again.
            forget_session();
            return Outcome::Retry { reason: error.text, was_connected: false };
        }
        Err(error) if error.transport => {
            return Outcome::Retry { reason: error.text, was_connected: false }
        }
        Err(error) => return Outcome::Fatal(error),
    };
    if let Ok(mut guard) = SESSION.lock() {
        *guard = Some(session.clone());
    }

    if is_stale(generation) {
        return Outcome::Stop;
    }
    run_socket(app, config, &session, generation, announced).await
}

// ── The hub ──────────────────────────────────────────────────────────────────

async fn run_socket(
    app: &AppHandle,
    config: &Config,
    session: &Session,
    generation: u64,
    announced: &mut Option<(&'static str, Option<String>)>,
) -> Outcome {
    let url = ato_hub_url(&session.token);
    let opened = tokio::time::timeout(OPEN_DEADLINE, tokio_tungstenite::connect_async(url)).await;
    let mut stream = match opened {
        Err(_) => return Outcome::Retry { reason: "Server did not answer".into(), was_connected: false },
        Ok(Err(error)) => {
            return Outcome::Retry {
                reason: format!("Could not open the socket: {error}"),
                was_connected: false,
            }
        }
        Ok(Ok((stream, _response))) => stream,
    };

    if stream.send(WsMessage::text(SIGNALR_HANDSHAKE.to_string())).await.is_err() {
        return Outcome::Retry { reason: "Could not greet the server".into(), was_connected: false };
    }

    let mut connected = false;
    let started = Instant::now();
    let mut last_frame = Instant::now();
    let mut last_ping = Instant::now();
    let mut token = session.token.clone();

    loop {
        if is_stale(generation)
            || PAUSED.load(Ordering::Relaxed)
            || !messages::pill_enabled(app, messages::ATO_PILL)
        {
            let _ = stream.close(None).await;
            return Outcome::Stop;
        }

        if !connected && started.elapsed() >= OPEN_DEADLINE {
            return Outcome::Retry { reason: "Server did not answer".into(), was_connected: false };
        }

        if connected && last_ping.elapsed() >= PING_INTERVAL {
            last_ping = Instant::now();
            if stream.send(WsMessage::text(SIGNALR_PING.to_string())).await.is_err() {
                return Outcome::Retry { reason: "Connection closed".into(), was_connected: true };
            }
        }

        // The open socket was authorised when it opened; renewing the token
        // keeps REST calls and the next connection working without a gap.
        if connected && expires_within(&token, REFRESH_LEAD_SECS) {
            match fresh_token(config).await {
                Ok(next) => token = next,
                Err(error) => {
                    forget_session();
                    return Outcome::Retry { reason: error.text, was_connected: true };
                }
            }
        }

        let received = tokio::time::timeout(POLL_SLICE, stream.next()).await;
        let message = match received {
            Err(_) => {
                if last_frame.elapsed() >= IDLE_LIMIT {
                    return Outcome::Retry {
                        reason: "Connection went quiet".into(),
                        was_connected: connected,
                    };
                }
                continue;
            }
            Ok(None) => return Outcome::Retry { reason: "Connection closed".into(), was_connected: connected },
            Ok(Some(Err(error))) => {
                return Outcome::Retry { reason: format!("{error}"), was_connected: connected }
            }
            Ok(Some(Ok(message))) => message,
        };
        last_frame = Instant::now();

        let text: String = match message {
            WsMessage::Text(value) => value.to_string(),
            WsMessage::Binary(bytes) => String::from_utf8_lossy(&bytes).to_string(),
            WsMessage::Ping(payload) => {
                let _ = stream.send(WsMessage::Pong(payload)).await;
                continue;
            }
            WsMessage::Pong(_) | WsMessage::Frame(_) => continue,
            WsMessage::Close(_) => {
                return Outcome::Retry { reason: "Connection closed".into(), was_connected: connected }
            }
        };

        for record in signalr_records(&text) {
            let Ok(value) = serde_json::from_str::<Value>(record) else { continue };

            if !connected {
                // The first record answers the handshake: `{}` or an error.
                if let Some(error) = value.get("error").and_then(Value::as_str) {
                    forget_session();
                    return Outcome::Retry { reason: error.to_string(), was_connected: false };
                }
                connected = true;
                last_ping = Instant::now();
                announce(app, announced, "connected", Some(session.username.clone()));
                log::line(format!("ato: connected, {} workspace(s)", session.memberships.len()));
                continue;
            }

            match value.get("type").and_then(Value::as_i64) {
                Some(1) => {
                    let Some(argument) = value.pointer("/arguments/0") else { continue };
                    match value.get("target").and_then(Value::as_str) {
                        Some("onConversationUpdated") => handle_update(app, session, &token, argument),
                        // Reaches a connection only for conversations it has
                        // joined, which this one never does — taken when it
                        // comes, polled for when not.
                        Some("onMessageTranscribed") => handle_transcribed(app, argument),
                        Some("onConversationFollowersChanged") => handle_followers(session, argument),
                        Some("onMentionCreated") => handle_mention(app, session, &token, argument),
                        Some("onNotificationCreated") | Some("onNotificationUpdated") => {
                            handle_bell(app, session, argument)
                        }
                        _ => {}
                    }
                }
                Some(7) => {
                    let reason = value
                        .get("error")
                        .and_then(Value::as_str)
                        .unwrap_or("Connection closed")
                        .to_string();
                    return Outcome::Retry { reason, was_connected: true };
                }
                _ => {}
            }
        }
    }
}

fn handle_update(app: &AppHandle, session: &Session, token: &str, argument: &Value) {
    let Some(update) = AtoUpdate::from_value(argument) else { return };

    // Before the rule: your own reply is what makes the customer's next
    // message yours, and it arrives on this same stream.
    match ato_engagement(&update, &session.memberships) {
        AtoEngagement::Engage => set_engaged(&update.conversation_id, true),
        AtoEngagement::Release => set_engaged(&update.conversation_id, false),
        AtoEngagement::Keep => {}
    }
    let key = update.conversation_id.to_lowercase();
    // Any agent speaking settles it on the stream from here on, so an earlier
    // "not yours" answer for this conversation is stale.
    if update.last_message_sender_type == Some(ATO_SENDER_AGENT) {
        if let Ok(mut checked) = ANSWERER_CHECKED.lock() {
            checked.remove(&key);
        }
    }
    // Answered from the console — by you or a colleague — or closed: what was
    // waiting on the island for this conversation is done with, the way the
    // console unbolds it. Before the rule below, which drops an agent's
    // message without looking at it.
    if ato_settles(&update) {
        messages::emit_settled(app, messages::ATO, &update.conversation_id);
    }
    let engaged: std::collections::HashSet<String> = ENGAGED
        .lock()
        .map(|map| map.keys().cloned().collect())
        .unwrap_or_default();
    let followed = FOLLOWED.lock().map(|set| set.clone()).unwrap_or_default();
    let chosen = enabled_views(app);
    if !ato_should_notify(&update, &session.memberships, &engaged, &followed, &chosen) {
        let mine_on = chosen.contains(&AtoInboxView::Mine);
        let ask = ANSWERER_CHECKED
            .lock()
            .map(|mut checked| {
                let ask = ato_needs_answerer_lookup(&update, &session.memberships, &engaged, &checked, mine_on);
                if ask {
                    checked.insert(key.clone());
                }
                ask
            })
            .unwrap_or(false);
        if ask {
            let app = app.clone();
            let session = session.clone();
            let token = token.to_string();
            let argument = argument.clone();
            tauri::async_runtime::spawn(async move {
                if last_answerer_is_me(&token, &session, &update).await {
                    set_engaged(&update.conversation_id, true);
                    handle_update(&app, &session, &token, &argument);
                }
            });
        }
        return;
    }

    // The same customer message comes back on every later change to the
    // conversation — a queue set, a tag added. Announced once.
    let stamp = update.last_message_on_utc.clone().unwrap_or_default();
    if let Ok(mut announced) = ANNOUNCED.lock() {
        if announced.get(&update.conversation_id) == Some(&stamp) {
            return;
        }
        announced.insert(update.conversation_id.clone(), stamp);
    }

    let membership = session
        .memberships
        .iter()
        .find(|m| Some(m.workspace_id.to_lowercase()) == update.workspace_id.as_ref().map(|w| w.to_lowercase()));
    let mine = match (&update.assigned_to_agent_id, membership) {
        (Some(assigned), Some(m)) => assigned.eq_ignore_ascii_case(&m.agent_id),
        _ => false,
    };
    // The queue is only worth showing when it is why you are being told.
    let channel = if mine {
        None
    } else {
        update.queue_id.as_ref().and_then(|q| session.queue_names.get(&q.to_lowercase()).cloned())
    };

    let app = app.clone();
    let token = token.to_string();
    tauri::async_runtime::spawn(async move {
        let sender = contact_name(&token, update.contact_id.as_deref())
            .await
            .unwrap_or_else(|| "Ato".to_string());
        // The preview says too little to go on: `[anexo]` names no file, and
        // when Ato started writing the file's name after it every voice
        // message went back to being words, with no player. So the message is
        // always asked about — one request per message announced — and what
        // it carries decides, not how Ato happens to preview it this month.
        let page = ato_announced_row(
            latest_customer_message(&token, &update.conversation_id).await,
            update.last_message_preview.as_deref(),
            update.last_message_on_utc.as_deref(),
        );
        let audio = page.as_ref().and_then(ato_voice_note);
        let files = page.as_ref().map(ato_files).unwrap_or_default();
        // `[anexo]` is Ato saying a file came, not the customer saying it.
        let text = if ato_is_attachment_preview(update.last_message_preview.as_deref()) {
            None
        } else {
            update.last_message_preview.as_deref().map(str::trim)
                .filter(|text| !text.is_empty()).map(str::to_string)
        };
        let body = match &audio {
            Some(audio) => voice_body(audio),
            None => update
                .last_message_preview
                .clone()
                .unwrap_or_else(|| "\u{1F4CE} Sent a file".to_string()),
        };
        let id = ato_message_id(&update);
        if let Some(audio) = &audio {
            remember_voice_note(&id, &update.conversation_id, audio);
        }
        let timestamp_ms = update
            .last_message_on_utc
            .as_deref()
            .and_then(iso8601_millis)
            .unwrap_or_else(now_millis);

        messages::emit_message(
            &app,
            messages::MessageEvent {
                id: id.clone(),
                source: messages::ATO,
                kind: KIND_DIRECT,
                sender,
                channel,
                conversation_id: Some(update.conversation_id.clone()),
                body,
                timestamp_ms,
                link: Some(ato_conversation_link(Some(&update.conversation_id))),
                audio: audio.clone(),
                photo: None,
                text,
                files,
            },
        );
        if audio.as_ref().is_some_and(AtoAudio::is_pending) {
            follow_transcript(app, token, id, update.conversation_id.clone());
        }
    });
}

// ── The lists you chose, mentions, the bell ──────────────────────────────────

/// The inbox lists the person wants the island for, read on every event so a
/// switch counts from the next message on.
fn enabled_views(app: &AppHandle) -> AtoViews {
    use tauri::Manager;
    app.try_state::<crate::Shared>()
        .map(|shared| {
            let settings = shared.settings.lock().unwrap();
            [
                (AtoInboxView::Mine, settings.ato_notify_mine),
                (AtoInboxView::Pending, settings.ato_notify_pending),
                (AtoInboxView::Mentions, settings.ato_notify_mentions),
                (AtoInboxView::ReclameAqui, settings.ato_notify_reclame_aqui),
                (AtoInboxView::Following, settings.ato_notify_following),
            ]
            .into_iter()
            .filter_map(|(view, on)| on.then_some(view))
            .collect()
        })
        .unwrap_or_else(|| AtoInboxView::DEFAULTS.into_iter().collect())
}

/// Keeps Acompanhando current. The event lists every follower, so the answer
/// replaces whatever was known.
fn handle_followers(session: &Session, argument: &Value) {
    let Some((conversation, follows)) = ato_follows(argument, &session.memberships) else { return };
    if let Ok(mut followed) = FOLLOWED.lock() {
        if follows {
            followed.insert(conversation);
        } else {
            followed.remove(&conversation);
        }
    }
}

/// A colleague named you in an internal note. The event says only where; the
/// note itself is one request away, the console's own.
fn handle_mention(app: &AppHandle, session: &Session, token: &str, argument: &Value) {
    let mention = AtoMention::from_value(argument);
    if !ato_mention_is_for_me(&mention, &session.memberships) {
        return;
    }
    log::line(format!(
        "ato: mention {}",
        mention.message_mention_id.as_deref().or(mention.message_id.as_deref()).unwrap_or("?")
    ));
    if !enabled_views(app).contains(&AtoInboxView::Mentions) {
        return;
    }
    let (Some(conversation), Some(agent)) =
        (mention.conversation_id.clone(), mention.mentioned_agent_id.clone())
    else {
        return;
    };

    let app = app.clone();
    let token = token.to_string();
    tauri::async_runtime::spawn(async move {
        let row = match get(&token, &ato_mention_url(&agent, &conversation)).await {
            Ok(response) if response.status().as_u16() == 200 => {
                response.json::<Value>().await.ok().as_ref().and_then(ato_first_mention)
            }
            _ => None,
        };
        let id = ato_mention_message_id(&mention, row.as_ref());
        if !NOTICES.lock().map(|mut seen| seen.insert(id.clone())).unwrap_or(false) {
            return;
        }
        let author = agent_name(&token, row.as_ref().and_then(|r| r.sender_id.as_deref())).await;
        let contact = contact_name(&token, row.as_ref().and_then(|r| r.contact_id.as_deref())).await;
        let text = row.as_ref().and_then(|r| r.body.clone());
        let body = text.clone().unwrap_or_else(|| {
            crate::i18n::t(&crate::i18n::current(), "You were mentioned in an internal note")
        });
        messages::emit_message(
            &app,
            messages::MessageEvent {
                id,
                source: messages::ATO,
                kind: KIND_MENTION,
                sender: author.unwrap_or_else(|| "Ato".to_string()),
                channel: contact,
                // None on purpose: the note is internal, and a reply typed on
                // the card would go to the customer.
                conversation_id: None,
                body,
                timestamp_ms: now_millis(),
                link: Some(ato_conversation_link(Some(&conversation))),
                audio: None,
                photo: None,
                text,
                files: Vec::new(),
            },
        );
    });
}

/// An entry on your own bell. Only the Reclame AQUI ones become cards:
/// assignments already arrive as the customer's messages, and the rest are the
/// console's housekeeping.
fn handle_bell(app: &AppHandle, session: &Session, argument: &Value) {
    let entry = AtoBellEntry::from_value(argument);
    let Some(notice) = ato_complaint_notice(&entry, &session.memberships) else { return };
    log::line(format!("ato: Reclame AQUI notice {}", notice.kind as i64));
    if !enabled_views(app).contains(&AtoInboxView::ReclameAqui) {
        return;
    }
    let id = ato_complaint_message_id(&entry);
    if !NOTICES.lock().map(|mut seen| seen.insert(id.clone())).unwrap_or(false) {
        return;
    }
    messages::emit_message(
        app,
        messages::MessageEvent {
            id,
            source: messages::ATO,
            kind: KIND_GENERIC,
            sender: "Reclame AQUI".to_string(),
            channel: notice.external_id.as_ref().map(|ra| format!("RA {ra}")),
            // Nothing to answer: the case is worked in the console.
            conversation_id: None,
            body: crate::i18n::t(&crate::i18n::current(), notice.kind.sentence()),
            timestamp_ms: entry
                .last_event_on_utc
                .as_deref()
                .and_then(iso8601_millis)
                .unwrap_or_else(now_millis),
            link: Some(ato_conversation_link(Some(&notice.conversation_id))),
            audio: None,
            photo: None,
            text: None,
            files: Vec::new(),
        },
    );
}

/// The open conversations you follow in every workspace — the console's
/// Acompanhando. Best effort: without it, following still starts counting
/// from the next change the hub reports.
async fn load_followed(token: &str, memberships: &[AtoMembership]) {
    let mut ids = std::collections::HashSet::new();
    for membership in memberships {
        let url = ato_following_url(&membership.workspace_id, &membership.agent_id);
        let Ok(response) = get(token, &url).await else { continue };
        if response.status().as_u16() != 200 {
            continue;
        }
        let Ok(page) = response.json::<Value>().await else { continue };
        for row in page.get("value").and_then(Value::as_array).into_iter().flatten() {
            if let Some(id) = row.get("ConversationId").and_then(Value::as_str) {
                ids.insert(id.to_lowercase());
            }
        }
    }
    if let Ok(mut followed) = FOLLOWED.lock() {
        *followed = ids;
    }
}

/// A colleague's name, for the card a mention of you makes.
async fn agent_name(token: &str, agent_id: Option<&str>) -> Option<String> {
    let agent_id = agent_id?;
    let key = agent_id.to_lowercase();
    if let Some(known) = AGENTS.lock().ok()?.get(&key).cloned() {
        return Some(known);
    }
    let url = format!(
        "{ATO_SUPPORT_SERVICE}/OData/Agents?$filter={}&$select=AgentId,DisplayName&$top=1",
        percent_encode(&format!("AgentId eq {agent_id}"))
    );
    let response = get(token, &url).await.ok()?;
    if response.status().as_u16() != 200 {
        return None;
    }
    let page: Value = response.json().await.ok()?;
    let name = page
        .pointer("/value/0/DisplayName")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|name| !name.is_empty())?
        .to_string();
    if let Ok(mut agents) = AGENTS.lock() {
        agents.insert(key, name.clone());
    }
    Some(name)
}

// ── Voice messages ───────────────────────────────────────────────────────────

/// Voice notes on the island, by message id, with their conversation — what
/// a transcript arriving later is matched against. A few dozen at most.
static VOICE_NOTES: LazyLock<Mutex<Vec<(String, String, AtoAudio)>>> =
    LazyLock::new(|| Mutex::new(Vec::new()));
/// Messages whose transcript is being asked about, so one is followed once.
static FOLLOWING: LazyLock<Mutex<std::collections::HashSet<String>>> =
    LazyLock::new(|| Mutex::new(std::collections::HashSet::new()));
/// The last few clips played, so a second press does not download again.
static CLIPS: LazyLock<Mutex<Vec<(String, Vec<u8>)>>> = LazyLock::new(|| Mutex::new(Vec::new()));
/// The tenant the storage service wants beside a file's id. Sign-in answers
/// it; a session restored from the Credential Manager asks the profile.
static TENANT: Mutex<Option<String>> = Mutex::new(None);

/// What the list, the pill and the ticker say for a voice message: what was
/// said once Ato has it, and that it is a voice message until then.
fn voice_body(audio: &AtoAudio) -> String {
    audio.transcript.clone().unwrap_or_else(|| {
        format!("\u{1F3A4} {}", crate::i18n::t(&crate::i18n::current(), "Voice message"))
    })
}

fn remember_voice_note(id: &str, conversation_id: &str, audio: &AtoAudio) {
    if let Ok(mut notes) = VOICE_NOTES.lock() {
        notes.retain(|(known, _, _)| known != id);
        notes.insert(0, (id.to_string(), conversation_id.to_string(), audio.clone()));
        notes.truncate(50);
    }
}

/// The fetched page, when its message is the one the update announced — or
/// None. `AtoRules.announcedRow` on the Mac.
///
/// Every announced message is looked up, whatever its preview says. A preview
/// that stands in for a file trusts the newest customer message, as it always
/// has. One with words in it only takes the row when the row was added at the
/// moment the update says the message was — within five seconds — so a text
/// message never wears the PDF the customer sent an hour before.
fn ato_announced_row(page: Option<Value>, preview: Option<&str>, announced: Option<&str>) -> Option<Value> {
    let page = page?;
    let row = page.pointer("/value/0")?;
    if ato_is_attachment_preview(preview) {
        return Some(page);
    }
    let added = row.get("AddedOnUtc").and_then(Value::as_str).and_then(iso8601_millis)?;
    let announced = announced.and_then(iso8601_millis)?;
    ((added - announced).abs() <= 5_000).then_some(page)
}

/// The customer's newest message with its files, as the OData page it comes
/// in, or None when Ato could not be asked.
async fn latest_customer_message(token: &str, conversation_id: &str) -> Option<Value> {
    let response = get(token, &ato_latest_customer_message_url(conversation_id)).await.ok()?;
    if response.status().as_u16() != 200 {
        return None;
    }
    response.json::<Value>().await.ok()
}

fn apply_voice_note(app: &AppHandle, id: &str, audio: AtoAudio) {
    if let Ok(mut notes) = VOICE_NOTES.lock() {
        if let Some(entry) = notes.iter_mut().find(|(known, _, _)| known == id) {
            if entry.2 == audio {
                return;
            }
            entry.2 = audio.clone();
        }
    }
    messages::emit_message_update(
        app,
        messages::MessageUpdate {
            id: id.to_string(),
            body: voice_body(&audio),
            audio: Some(audio),
            photo: None,
            files: None,
        },
    );
}

/// Asks again while Ato is still transcribing: it does that after the message
/// has arrived, and the event that says it is done only reaches connections
/// that joined the conversation. Backs off, and gives up after about two
/// minutes — the audio plays regardless.
fn follow_transcript(app: AppHandle, token: String, id: String, conversation_id: String) {
    let fresh = FOLLOWING.lock().map(|mut set| set.insert(id.clone())).unwrap_or(false);
    if !fresh {
        return;
    }
    tauri::async_runtime::spawn(async move {
        for delay in [4u64, 8, 15, 30, 60] {
            tokio::time::sleep(Duration::from_secs(delay)).await;
            let current = VOICE_NOTES.lock().ok().and_then(|notes| {
                notes.iter().find(|(known, _, _)| *known == id).map(|(_, _, audio)| audio.clone())
            });
            let Some(current) = current.filter(AtoAudio::is_pending) else { break };
            let token = usable_token().unwrap_or_else(|| token.clone());
            let fresh = latest_customer_message(&token, &conversation_id).await;
            let Some(fresh) = fresh.as_ref().and_then(ato_voice_note) else { continue };
            if !fresh.attachment_id.eq_ignore_ascii_case(&current.attachment_id) {
                continue;
            }
            let done = !fresh.is_pending();
            apply_voice_note(&app, &id, fresh);
            if done {
                break;
            }
        }
        if let Ok(mut set) = FOLLOWING.lock() {
            set.remove(&id);
        }
    });
}

fn handle_transcribed(app: &AppHandle, event: &Value) {
    let updates: Vec<(String, AtoAudio)> = VOICE_NOTES
        .lock()
        .map(|notes| {
            notes
                .iter()
                .filter_map(|(id, _, audio)| ato_apply_transcribed(event, audio).map(|a| (id.clone(), a)))
                .collect()
        })
        .unwrap_or_default();
    for (id, audio) in updates {
        apply_voice_note(app, &id, audio);
    }
}

async fn tenant_id(token: &str) -> Option<String> {
    if let Some(known) = TENANT.lock().ok().and_then(|t| t.clone()) {
        return Some(known);
    }
    let response = get(token, &format!("{ATO_USER_SERVICE}/UserProfile/GetByAuthPersonAsync")).await.ok()?;
    if response.status().as_u16() != 200 {
        return None;
    }
    let tenant = ato_tenant_id(&response.json::<Value>().await.ok()?)?;
    if let Ok(mut known) = TENANT.lock() {
        *known = Some(tenant.clone());
    }
    Some(tenant)
}

/// The audio itself, for the card to play. The last few are kept, so a
/// second press does not download it again.
pub async fn voice_note_bytes(storage_file_id: String) -> Result<Vec<u8>, String> {
    if let Some(clip) = CLIPS.lock().ok().and_then(|clips| {
        clips.iter().find(|(id, _)| *id == storage_file_id).map(|(_, bytes)| bytes.clone())
    }) {
        return Ok(clip);
    }
    let bytes = stored_file(&storage_file_id, "Couldn't load the audio").await?;
    if let Ok(mut clips) = CLIPS.lock() {
        clips.insert(0, (storage_file_id, bytes.clone()));
        clips.truncate(6);
    }
    Ok(bytes)
}

/// Any file on a customer's message, whole — what Copy hands on. Not kept
/// here: the copy writes it to disk, and that is what is reused.
/// `AtoClient.fileData` on the Mac.
pub async fn file_bytes(storage_file_id: String) -> Result<Vec<u8>, String> {
    stored_file(&storage_file_id, "Couldn't copy the file").await
}

/// A file off the storage service, the way the console's player fetches one.
///
/// The service answers a short-lived address for the file rather than the
/// file — the console puts that address straight into an `<audio>` tag — so
/// it is fetched with no credentials of ours on it.
async fn stored_file(storage_file_id: &str, failure: &str) -> Result<Vec<u8>, String> {
    let failed = || crate::i18n::t(&crate::i18n::current(), failure);
    let token = usable_token().ok_or_else(failed)?;
    let tenant = tenant_id(&token).await.ok_or_else(failed)?;
    let response = get(&token, &ato_storage_object_url(storage_file_id, &tenant))
        .await
        .map_err(|_| failed())?;
    if response.status().as_u16() != 200 {
        return Err(failed());
    }
    let answer = response.json::<Value>().await.map_err(|_| failed())?;
    let url = ato_object_url(&answer).ok_or_else(failed)?;
    let file = HTTP.get(&url).header("User-Agent", USER_AGENT).send().await.map_err(|_| failed())?;
    if !file.status().is_success() {
        return Err(failed());
    }
    let bytes = file.bytes().await.map_err(|_| failed())?.to_vec();
    if bytes.is_empty() || bytes.len() > ATO_MAX_UPLOAD_BYTES {
        return Err(failed());
    }
    Ok(bytes)
}

// ── Who we are ───────────────────────────────────────────────────────────────

async fn load_session(token: &str, email: &str) -> Result<Session, ClientError> {
    let response = get(token, &format!("{ATO_SUPPORT_SERVICE}/Agents/me")).await?;
    let status = response.status().as_u16();
    match status {
        200 => {}
        401 | 403 => return Err(ClientError::unauthorized("Session expired")),
        other => return Err(ClientError::new(format!("Server returned {other}"))),
    }
    let body: Value = response
        .json()
        .await
        .map_err(|_| ClientError::new("Unexpected response from server"))?;
    let memberships = ato_memberships(&body);
    if memberships.is_empty() {
        return Err(ClientError::new("This account is not an agent in any Ato workspace"));
    }

    // Best effort: a card without a queue name is still a card.
    let mut queue_names = HashMap::new();
    for membership in &memberships {
        let url = format!(
            "{ATO_SUPPORT_SERVICE}/OData/Queues?$filter={}&$select=QueueId,Name",
            percent_encode(&format!("WorkspaceId eq {}", membership.workspace_id))
        );
        let Ok(response) = get(token, &url).await else { continue };
        if response.status().as_u16() != 200 {
            continue;
        }
        let Ok(page) = response.json::<Value>().await else { continue };
        for row in page.get("value").and_then(Value::as_array).into_iter().flatten() {
            if let (Some(id), Some(name)) = (
                row.get("QueueId").and_then(Value::as_str),
                row.get("Name").and_then(Value::as_str),
            ) {
                queue_names.insert(id.to_lowercase(), name.to_string());
            }
        }
    }

    load_followed(token, &memberships).await;

    let username = memberships
        .first()
        .and_then(|m| m.display_name.clone())
        .unwrap_or_else(|| email.to_string());
    Ok(Session { token: token.to_string(), memberships, queue_names, username })
}

async fn contact_name(token: &str, contact_id: Option<&str>) -> Option<String> {
    let contact_id = contact_id?;
    if let Some(known) = CONTACTS.lock().ok()?.get(contact_id).cloned() {
        return Some(known);
    }
    let url = format!(
        "{ATO_SUPPORT_SERVICE}/OData/Contacts?$filter={}&$select=ContactId,DisplayName,PhoneE164",
        percent_encode(&format!("ContactId eq {contact_id}"))
    );
    let response = get(token, &url).await.ok()?;
    if response.status().as_u16() != 200 {
        return None;
    }
    let page: Value = response.json().await.ok()?;
    let row = page.pointer("/value/0")?;
    let name = ato_display_name(row.get("DisplayName").and_then(Value::as_str)).or_else(|| {
        row.get("PhoneE164").and_then(Value::as_str).map(|phone| format!("+{phone}"))
    })?;
    if let Ok(mut contacts) = CONTACTS.lock() {
        contacts.insert(contact_id.to_string(), name.clone());
    }
    Some(name)
}

// ── Tokens ───────────────────────────────────────────────────────────────────

/// A token good for at least a few more minutes: the stored one, a refreshed
/// one, or a fresh sign-in, in that order of preference.
async fn fresh_token(config: &Config) -> Result<String, ClientError> {
    if let Some(token) = usable_token() {
        if !expires_within(&token, REFRESH_LEAD_SECS) {
            return Ok(token);
        }
    }
    if let Some(token_id) = secrets::get(messages::ATO_TOKEN_ID_KEY) {
        if let Ok(token) = refresh(&token_id).await {
            return Ok(token);
        }
    }
    wait_for_login_window().await;
    sign_in(config).await
}

fn usable_token() -> Option<String> {
    let token = secrets::get(messages::ATO_TOKEN_KEY)?;
    (!expires_within(&token, USABLE_FOR_SECS)).then_some(token)
}

fn expires_within(token: &str, seconds: i64) -> bool {
    match jwt_expiry_secs(token) {
        Some(exp) => exp - now_millis() / 1_000 <= seconds,
        None => true,
    }
}

async fn sign_in(config: &Config) -> Result<String, ClientError> {
    if let Ok(mut guard) = LAST_LOGIN.lock() {
        *guard = Some(Instant::now());
    }
    let email = ato_normalized_email(&config.email);
    let sent = HTTP
        .post(format!("{ATO_USER_SERVICE}/Auth/Login"))
        .header("Accept", "application/json")
        .header("User-Agent", USER_AGENT)
        .header("Origin", ATO_ACCOUNTS)
        .header("Referer", format!("{ATO_ACCOUNTS}/"))
        .json(&json!({
            "Email": email,
            "Password": ato_password_digest(&email, &config.password),
            "Origin": "actuar",
        }))
        .send()
        .await;
    let response = match sent {
        Ok(response) => response,
        Err(error) => return Err(ClientError::transport(format!("Server unreachable: {error}"))),
    };

    match response.status().as_u16() {
        200 | 201 => store_session(response).await,
        400 | 401 => Err(ClientError::new("Wrong email or password")),
        403 => Err(ClientError::new("This account cannot sign in")),
        429 => Err(ClientError::waiting(
            "Too many sign-in attempts — not a password problem. Try again in a minute.",
            MIN_LOGIN_INTERVAL,
        )),
        status @ 500..=599 => Err(ClientError::waiting(
            format!("Server returned {status}"),
            MIN_LOGIN_INTERVAL,
        )),
        other => Err(ClientError::new(format!("Server returned {other}"))),
    }
}

/// `/Auth/Refresh`: the `TokenId` for a new two-hour token.
async fn refresh(token_id: &str) -> Result<String, ClientError> {
    let mut request = HTTP
        .post(format!("{ATO_USER_SERVICE}/Auth/Refresh"))
        .header("Accept", "application/json")
        .header("User-Agent", USER_AGENT)
        .header("Origin", ATO_APP)
        .header("Referer", format!("{ATO_APP}/"))
        .json(&json!({ "TokenId": token_id, "AppSource": "Actuar" }));
    if let Some(token) = secrets::get(messages::ATO_TOKEN_KEY) {
        request = request.header("Authorization", format!("Bearer {token}"));
    }
    let response = request
        .send()
        .await
        .map_err(|error| ClientError::transport(format!("Server unreachable: {error}")))?;
    match response.status().as_u16() {
        200 | 201 => store_session(response).await,
        _ => Err(ClientError::unauthorized("Session expired")),
    }
}

async fn store_session(response: reqwest::Response) -> Result<String, ClientError> {
    let body: Value = response
        .json()
        .await
        .map_err(|_| ClientError::new("Signed in, but could not read the account"))?;
    // Signed in but handed no token: an account linked to several people asks
    // the browser which one to be, and that is not a choice to make for them.
    let token = body
        .get("Token")
        .and_then(Value::as_str)
        .filter(|t| !t.is_empty())
        .ok_or_else(|| ClientError::new("Signed in, but could not read the account"))?;
    let _ = secrets::set(messages::ATO_TOKEN_KEY, token);
    if let Some(token_id) = body.get("TokenId").and_then(Value::as_str) {
        let _ = secrets::set(messages::ATO_TOKEN_ID_KEY, token_id);
    }
    if let (Some(tenant), Ok(mut known)) = (ato_tenant_id(&body), TENANT.lock()) {
        *known = Some(tenant);
    }
    Ok(token.to_string())
}

fn forget_session() {
    if let Ok(mut guard) = SESSION.lock() {
        *guard = None;
    }
    let _ = secrets::set(messages::ATO_TOKEN_KEY, "");
}

async fn wait_for_login_window() {
    if BYPASS_LOGIN_FLOOR.swap(false, Ordering::SeqCst) {
        return;
    }
    let waited: Option<Duration> = {
        let guard = LAST_LOGIN.lock().ok();
        guard.and_then(|g| g.map(|at| at.elapsed()))
    };
    let Some(waited) = waited else { return };
    let remaining = MIN_LOGIN_INTERVAL.saturating_sub(waited);
    if remaining > Duration::ZERO {
        tokio::time::sleep(remaining).await;
    }
}

// ── Sending ──────────────────────────────────────────────────────────────────

/// The console's own route and body: a `ClientMessageId` it can match its echo
/// against. The reply returns as an update whose last sender is an agent,
/// which the filter drops, so nothing comes back as a card.
async fn post_reply(
    token: &str,
    conversation_id: &str,
    client_id: &str,
    text: &str,
    attachments: &[Value],
) -> Result<(), ClientError> {
    if token.is_empty() {
        return Err(ClientError::unauthorized("Not signed in to Ato"));
    }
    let mut body = json!({ "ClientMessageId": client_id });
    if !text.is_empty() {
        body["Body"] = json!(text);
    }
    if !attachments.is_empty() {
        body["Attachments"] = json!(attachments);
    }
    let sent = HTTP
        .post(format!(
            "{ATO_SUPPORT_SERVICE}/Conversations/{}/messages",
            percent_encode(conversation_id)
        ))
        .header("Accept", "application/json")
        .header("Authorization", format!("Bearer {token}"))
        .header("User-Agent", USER_AGENT)
        .header("Origin", ATO_APP)
        .header("Referer", format!("{ATO_APP}/"))
        .json(&body)
        .send()
        .await;
    let response = match sent {
        Ok(response) => response,
        Err(error) => return Err(ClientError::transport(format!("Could not send: {error}"))),
    };
    match response.status().as_u16() {
        200 | 201 | 204 => Ok(()),
        401 => Err(ClientError::unauthorized("Session expired")),
        403 => Err(ClientError::new("Ato did not let this account reply to that conversation")),
        404 => Err(ClientError::new("That conversation no longer exists in Ato")),
        422 => Err(ClientError::new(
            "Ato refused the reply — the conversation may be closed or assigned to someone else",
        )),
        other => Err(ClientError::new(format!("Server returned {other}"))),
    }
}

/// A version-4-shaped id from the clock, so nothing needs a UUID crate. Only
/// ever compared with itself, by the console, to match a reply to its echo.
fn client_message_id() -> String {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let mixed = nanos ^ (u128::from(clock_jitter()) << 64) ^ 0x9e37_79b9_7f4a_7c15_f39c_c060_5ced_c834;
    let hex = format!("{mixed:032x}");
    format!(
        "{}-{}-4{}-a{}-{}",
        &hex[0..8], &hex[8..12], &hex[13..16], &hex[17..20], &hex[20..32]
    )
}

async fn get(token: &str, url: &str) -> Result<reqwest::Response, ClientError> {
    HTTP.get(url)
        .header("Accept", "application/json")
        .header("Authorization", format!("Bearer {token}"))
        .header("User-Agent", USER_AGENT)
        .header("Origin", ATO_APP)
        .header("Referer", format!("{ATO_APP}/"))
        .send()
        .await
        .map_err(|error| ClientError::transport(format!("Server unreachable: {error}")))
}

// ── Errors ───────────────────────────────────────────────────────────────────

#[derive(Clone, Debug)]
struct ClientError {
    text: String,
    retry_after: Option<Duration>,
    unauthorized: bool,
    transport: bool,
}

impl ClientError {
    fn new(text: impl Into<String>) -> Self {
        Self { text: text.into(), retry_after: None, unauthorized: false, transport: false }
    }
    fn waiting(text: impl Into<String>, retry_after: Duration) -> Self {
        Self { text: text.into(), retry_after: Some(retry_after), unauthorized: false, transport: false }
    }
    fn unauthorized(text: impl Into<String>) -> Self {
        Self { text: text.into(), retry_after: None, unauthorized: true, transport: false }
    }
    fn transport(text: impl Into<String>) -> Self {
        Self { text: text.into(), retry_after: None, unauthorized: false, transport: true }
    }
}

// ── Configuration and small helpers ──────────────────────────────────────────

fn configuration() -> Option<Config> {
    let email = secrets::get(messages::ATO_EMAIL_KEY)?;
    let password = secrets::get(messages::ATO_PASSWORD_KEY)?;
    Some(Config { email, password })
}

fn is_stale(generation: u64) -> bool {
    GENERATION.load(Ordering::SeqCst) != generation
}

async fn sleep_unless_stale(total: Duration, generation: u64) -> bool {
    let mut left = total;
    while left > Duration::ZERO {
        if is_stale(generation) {
            return false;
        }
        let slice = if left < POLL_SLICE { left } else { POLL_SLICE };
        tokio::time::sleep(slice).await;
        left = left.saturating_sub(slice);
    }
    !is_stale(generation)
}

fn announce(
    app: &AppHandle,
    announced: &mut Option<(&'static str, Option<String>)>,
    state: &'static str,
    detail: Option<String>,
) {
    let next = (state, detail);
    if announced.as_ref() == Some(&next) {
        return;
    }
    messages::emit_status(app, messages::ATO, next.0, next.1.clone());
    *announced = Some(next);
}

fn now_millis() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

/// Days from 1970-01-01 to a proleptic-Gregorian date (Howard Hinnant's
/// `days_from_civil`).
fn days_from_civil(year: i64, month: i64, day: i64) -> i64 {
    let year = if month <= 2 { year - 1 } else { year };
    let era = if year >= 0 { year } else { year - 399 } / 400;
    let year_of_era = year - era * 400;
    let shifted_month = (month + 9) % 12;
    let day_of_year = (153 * shifted_month + 2) / 5 + day - 1;
    let day_of_era = year_of_era * 365 + year_of_era / 4 - year_of_era / 100 + day_of_year;
    era * 146_097 + day_of_era - 719_468
}

/// `2026-11-15T19:33:53Z` and `…19:33:54.8855382Z` — .NET writes up to seven
/// fractional digits; the first three are kept. Always UTC from Ato.
fn iso8601_millis(text: &str) -> Option<i64> {
    let text = text.trim().trim_end_matches(['Z', 'z']);
    let (date, clock) = text.split_once('T')?;
    let mut d = date.split('-');
    let year: i64 = d.next()?.parse().ok()?;
    let month: i64 = d.next()?.parse().ok()?;
    let day: i64 = d.next()?.parse().ok()?;
    let mut c = clock.split(':');
    let hour: i64 = c.next()?.parse().ok()?;
    let minute: i64 = c.next()?.parse().ok()?;
    let seconds = c.next().unwrap_or("0");
    let (whole, fraction) = seconds.split_once('.').unwrap_or((seconds, ""));
    let second: i64 = whole.parse().ok()?;
    let mut millis: i64 = 0;
    for (index, character) in fraction.chars().take(3).enumerate() {
        millis += i64::from(character.to_digit(10)?) * 10i64.pow(2 - index as u32);
    }
    let secs = days_from_civil(year, month, day) * 86_400 + hour * 3_600 + minute * 60 + second;
    Some(secs * 1_000 + millis)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// `AtoRulesTests.swift`'s `announcedRow` checks.
    #[test]
    fn ato_takes_only_the_announced_message() {
        let page = |id: &str, added: &str| {
            serde_json::json!({"value": [{"MessageId": id, "AddedOnUtc": added, "Attachments": []}]})
        };
        let file_row = || Some(page("m", "2026-11-15T19:33:52.8123456Z"));
        let old_row = || Some(page("m0", "2026-11-15T18:10:00Z"));
        let announced = Some("2026-11-15T19:33:53Z");
        let taken = |row: Option<Value>, preview: &str| {
            ato_announced_row(row, Some(preview), announced)
                .and_then(|p| p.pointer("/value/0/MessageId").and_then(Value::as_str).map(str::to_string))
                .unwrap_or_else(|| "none".to_string())
        };
        assert_eq!(taken(old_row(), "[anexo]"), "m0", "a file's preview takes the newest message, as before");
        assert_eq!(taken(file_row(), "🎤 Áudio"), "m", "any preview takes the message added when it was announced");
        assert_eq!(taken(file_row(), "Arquivo: nota.mp3"), "m", "a preview in a new format still finds the file");
        assert_eq!(taken(old_row(), "Oi, tudo bem?"), "none", "words never take an older message's file");
        assert_eq!(taken(None, "[anexo]"), "none", "no row is no row");
        assert_eq!(
            taken(Some(serde_json::json!({"value": []})), "[anexo]"),
            "none",
            "an empty page is no row"
        );
    }

    #[test]
    fn reads_dotnet_timestamps() {
        assert_eq!(iso8601_millis("2026-11-15T19:33:53Z"), Some(1_794_771_233_000));
        assert_eq!(iso8601_millis("2026-11-15T19:33:54.8855382Z"), Some(1_794_771_234_885));
        assert_eq!(iso8601_millis("not a date"), None);
    }

    #[test]
    fn client_message_ids_look_like_uuids() {
        let id = client_message_id();
        assert_eq!(id.len(), 36);
        assert_eq!(id.matches('-').count(), 4);
        assert_eq!(&id[14..15], "4");
    }
}

// ── People (writing to somebody) ─────────────────────────────────────────────
//
// `AtoClient`'s "People" section on the Mac. A message can only be written
// into a conversation that is yours: the people you are talking with are your
// own open conversations, and a contact found by name comes with the way to
// them — a conversation of yours, or the console for the rest. Starting a
// WhatsApp conversation takes one of the company's approved templates, which
// is the console's dialog and not something a text field can stand in for.

use crate::compose::{self, Reach, Recipient};

/// The rows of one OData page, or None for anything but a 200 that parses.
async fn odata_rows(token: &str, entity: &str, query: &[(&'static str, String)]) -> Option<Vec<Value>> {
    let asked: Vec<String> = query.iter().map(|(name, value)| format!("{name}={}", percent_encode(value))).collect();
    let url = format!("{ATO_SUPPORT_SERVICE}/OData/{entity}?{}", asked.join("&"));
    let response = get(token, &url).await.ok()?;
    if response.status().as_u16() != 200 {
        return None;
    }
    let page: Value = response.json().await.ok()?;
    Some(page.get("value")?.as_array()?.clone())
}

/// Who we are: the running session's answer, or asked for when there is none.
async fn known_memberships(token: &str, config: &Config) -> Result<Vec<AtoMembership>, String> {
    let running = SESSION.lock().ok().and_then(|session| session.as_ref().map(|s| s.memberships.clone()));
    if let Some(known) = running.filter(|m| !m.is_empty()) {
        return Ok(known);
    }
    load_session(token, &config.email).await.map(|session| session.memberships).map_err(|err| err.text)
}

fn person_name(name: Option<&str>, phone: Option<&str>) -> String {
    ato_display_name(name).or_else(|| phone.map(|p| format!("+{p}"))).unwrap_or_else(|| "Ato".to_string())
}

/// The console, opened on its "new conversation" dialog with a contact
/// already chosen — the route its own customer pages use.
fn new_conversation_link(contact_id: &str) -> String {
    format!("{ATO_APP}/support/workspace?newConversation=1&contact={}", percent_encode(contact_id))
}

async fn people_token() -> Result<(String, Config), String> {
    let Some(config) = configuration() else {
        return Err("Not signed in to Ato".to_string());
    };
    let token = fresh_token(&config).await.map_err(|err| err.text)?;
    Ok((token, config))
}

/// The people you are talking with: your own open conversations, newest
/// first (the console's "Minha caixa"), one per contact. Each can be written
/// to — the conversation is yours.
pub async fn recent_people(limit: usize) -> Result<Vec<Recipient>, String> {
    let (token, config) = people_token().await?;
    let mut seen = std::collections::HashSet::new();
    let mut out: Vec<Recipient> = Vec::new();
    for membership in known_memberships(&token, &config).await? {
        let query = compose::ato_mine_query(&membership.workspace_id, &membership.agent_id, limit * 2);
        let Some(rows) = odata_rows(&token, "Conversations", &query).await else { continue };
        for row in rows {
            let text = |value: Option<&Value>| value.and_then(Value::as_str).map(str::to_string);
            let (Some(contact), Some(conversation)) = (text(row.get("ContactId")), text(row.get("ConversationId")))
            else {
                continue;
            };
            if !seen.insert(contact.to_lowercase()) {
                continue;
            }
            let who = row.get("Contact");
            let name = text(who.and_then(|w| w.get("DisplayName")));
            let phone = text(who.and_then(|w| w.get("PhoneE164")));
            let mut person = Recipient::new("ato", &contact, person_name(name.as_deref(), phone.as_deref()));
            person.detail = phone.map(|p| format!("+{p}")).unwrap_or_default();
            // What the direct card's Open opens: the conversation in the console.
            person.external_url = Some(ato_conversation_link(Some(&conversation)));
            person.conversation_id = Some(conversation);
            out.push(person);
        }
    }
    out.truncate(limit);
    Ok(out)
}

/// Contacts whose name contains `term`, each with the way to them: a
/// conversation of yours to write into, or the console for the rest —
/// somebody else's conversation to take over, or a new one to start.
pub async fn search_people(term: String) -> Result<Vec<Recipient>, String> {
    let (token, config) = people_token().await?;
    let query = compose::ato_contact_search_query(&term, compose::SEARCH_LIMIT);
    let Some(contacts) = odata_rows(&token, "Contacts", &query).await else {
        return Err("Unexpected response from server".to_string());
    };
    let text = |row: &Value, key: &str| row.get(key).and_then(Value::as_str).map(str::to_string);
    let ids: Vec<String> = contacts.iter().filter_map(|row| text(row, "ContactId")).collect();
    if ids.is_empty() {
        return Ok(Vec::new());
    }

    let mine = known_memberships(&token, &config).await?;
    let mut open: Vec<compose::OpenConversation> = Vec::new();
    for membership in &mine {
        let query = compose::ato_open_conversations_query(&membership.workspace_id, &ids);
        let Some(rows) = odata_rows(&token, "Conversations", &query).await else { continue };
        open.extend(rows.iter().filter_map(|row| {
            Some(compose::OpenConversation {
                id: text(row, "ConversationId")?,
                contact_id: text(row, "ContactId")?,
                assigned_to: text(row, "AssignedToAgentId"),
            })
        }));
    }
    let agents: Vec<String> = mine.iter().map(|m| m.agent_id.clone()).collect();
    let reach = compose::ato_reach(&ids, &open, &agents);

    Ok(contacts
        .iter()
        .filter_map(|row| {
            let contact = text(row, "ContactId")?;
            let phone = text(row, "PhoneE164");
            let mut person =
                Recipient::new("ato", &contact, person_name(text(row, "DisplayName").as_deref(), phone.as_deref()));
            person.detail = phone.map(|p| format!("+{p}")).unwrap_or_default();
            match reach.get(&contact.to_lowercase()).cloned().unwrap_or(Reach::Start) {
                Reach::Write(conversation) => {
                    person.external_url = Some(ato_conversation_link(Some(&conversation)));
                    person.conversation_id = Some(conversation);
                }
                Reach::Open(conversation) => {
                    person.can_write = false;
                    person.external_url = Some(ato_conversation_link(Some(&conversation)));
                }
                Reach::Start => {
                    person.can_write = false;
                    person.external_url = Some(new_conversation_link(&contact));
                }
            }
            Some(person)
        })
        .collect())
}

/// Writes to a contact, into the conversation of yours they came with.
pub async fn send_to(person: Recipient, message: String, attachments: Vec<String>) -> Result<(), String> {
    match person.conversation_id.filter(|id| person.can_write && !id.trim().is_empty()) {
        Some(conversation) => send_reply(conversation, message, attachments).await,
        None => Err("Open it in Ato to start the conversation.".to_string()),
    }
}
