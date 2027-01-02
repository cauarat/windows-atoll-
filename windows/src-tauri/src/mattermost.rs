// Mattermost — the Rust side of MattermostClient.swift.
//
// Talks to a Mattermost server directly over its v4 REST + WebSocket API. There
// is no helper daemon: username and password go in, `posted` events come out,
// and the island owns the badge, the sound and the pop-up.
//
// Everything decided purely by its inputs — address normalisation, the backoff
// curve, which posts are worth the notch — lives in `message_proto`, where it is
// unit-tested. What is left here is the part that needs a socket and a clock.
//
// Three details are worth knowing before changing anything:
//
//   * the session token comes back in the **`Token` response header** of
//     `/users/login`, not in the body, which is the User;
//   * we are not connected when the socket opens. Mattermost only confirms the
//     authentication challenge by sending `hello`, and claiming success earlier
//     shows a green dot to someone whose password is about to be rejected;
//   * `data.post` and `data.mentions` arrive as JSON **strings** inside the
//     event and need a second decode.

use std::collections::hash_map::DefaultHasher;
use std::collections::HashMap;
use std::hash::{Hash, Hasher};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{LazyLock, Mutex};
use std::time::{Duration, Instant};

use futures_util::future::join;
use futures_util::{SinkExt, StreamExt};
use serde_json::{json, Value};
use tauri::AppHandle;
use tokio_tungstenite::tungstenite::Message as WsMessage;

use crate::log;
use crate::message_proto as proto;
use crate::messages;
use crate::missed;
use crate::missed_proto as owed;
use crate::secrets;

// ── Timings, matching the Swift client's ─────────────────────────────────────

/// What fetching a file gets instead of REQUEST_TIMEOUT. See `download_client`.
const DOWNLOAD_TIMEOUT: Duration = Duration::from_secs(120);
/// What sending one gets: a deadline for the whole of it, so it has to leave a
/// slow link the time a video takes. 100 MB in fifteen minutes is under 1 Mbit/s.
const UPLOAD_TIMEOUT: Duration = Duration::from_secs(15 * 60);
/// And how long that may go without reaching anybody, so a dead server is not
/// fifteen minutes of "Sending…".
const UPLOAD_CONNECT_TIMEOUT: Duration = Duration::from_secs(20);
const REQUEST_TIMEOUT: Duration = Duration::from_secs(20);
/// Our own liveness check: a Wi-Fi drop leaves a read hanging rather than
/// erroring, so something has to go out over the socket on its own.
const PING_INTERVAL: Duration = Duration::from_secs(30);
/// Silence this long is a dead socket. The server answers every ping, so a
/// live one never goes past `PING_INTERVAL` and a moment; after a sleep,
/// though, sending into a connection the other end has forgotten can go on
/// succeeding for many minutes, with nothing ever coming back.
const IDLE_LIMIT: Duration = Duration::from_secs(80);
/// A socket can sit in CONNECTING forever after a sleep — no open, no close, no
/// error, just silence. Without this the client looks alive and receives
/// nothing.
const OPEN_DEADLINE: Duration = Duration::from_secs(20);
/// How long a read waits before we come up for air. This is what makes the ping,
/// the open deadline and `disconnect()` land promptly on a quiet socket.
const READ_TICK: Duration = Duration::from_secs(5);
/// How often the supervisor looks again while the pill is off or unconfigured.
/// Nothing reaches the network on these passes.
const IDLE_POLL: Duration = Duration::from_secs(5);

/// reqwest sends no `User-Agent` unless it is asked to, and a request with none
/// is the shape bot protection turns away -- the lesson ClickMassa learned
/// before it was retired, and Mattermost Cloud sits behind a CDN too. `URLSession`
/// on the Mac always sends one, which is why this never showed up there.
const USER_AGENT: &str = concat!("Coucou/", env!("CARGO_PKG_VERSION"));

/// No more than one sign-in a minute with the same credentials. A session lasts
/// about a month, so this costs an honest connection nothing.
const MIN_LOGIN_INTERVAL: Duration = Duration::from_secs(60);

/// Lets the mm-verificar-style self-test work here too: a message you send
/// yourself carrying this marker is allowed through, so the whole chain —
/// server, socket, filter, notch, sound — can be checked without needing
/// another person to be around.
const SELF_TEST_MARKER: &str = "[mm-notify-autoteste]";

/// Shown when an attachment-only post has no text of its own. A blank peek is
/// worse than saying what happened.
const FILE_ONLY_BODY: &str = "📎 Sent a file";

// ── Lifetime ─────────────────────────────────────────────────────────────────

/// Every attempt gets a number, so a socket we have already walked away from
/// cannot schedule a second reconnect, and `disconnect()` needs nothing but an
/// increment to orphan whatever is in flight.
static GENERATION: AtomicU64 = AtomicU64::new(0);

/// Channels that alert even without a mention, by internal or display name.
/// Empty — the default — means direct messages and mentions only, which is what
/// makes this usable in a busy workspace.
static MONITORED: LazyLock<Mutex<Vec<String>>> = LazyLock::new(|| Mutex::new(Vec::new()));

/// Which look at what was missed is the current one: a new connection starts
/// another, and the one before it stops.
static CATCH_UP: AtomicU64 = AtomicU64::new(0);

/// When the last sign-in actually went out, and what it was sent with.
static LAST_LOGIN: Mutex<Option<(Instant, u64)>> = Mutex::new(None);

/// Starts (or restarts) the connection loop.
///
/// Safe to call again: the new generation orphans the previous supervisor, so
/// there is never more than one socket.
pub fn start(app: AppHandle) {
    let generation: u64 = GENERATION.fetch_add(1, Ordering::SeqCst) + 1;
    tauri::async_runtime::spawn(async move {
        supervise(app, generation).await;
    });
}

/// Starts the supervisor again, after throwing the stored session away.
///
/// For a person pressing Sign In. A supervisor parked on a failure notices a
/// new password within `IDLE_POLL` on its own, but someone who has just typed
/// one is owed an answer now — and the stale token has to go first, or it is
/// tried before the password, fails, and reports the new password as wrong.
pub fn sign_in_now(app: AppHandle) {
    let _ = secrets::clear(messages::MATTERMOST_TOKEN_KEY);
    start(app);
}

/// Tears the connection down. Nothing reconnects until `start` is called again.
pub fn disconnect() {
    GENERATION.fetch_add(1, Ordering::SeqCst);
}

/// `disconnect`, plus the status the island needs to grey its dot.
pub fn stop(app: &AppHandle) {
    disconnect();
    messages::emit_status(app, messages::MATTERMOST, "disconnected", None);
}

/// Replaces the monitored-channel list. A leading `#` is dropped, because people
/// copy whichever form they are looking at.
pub fn set_monitored_channels(channels: Vec<String>) {
    let cleaned: Vec<String> = channels
        .into_iter()
        .map(|channel| channel.trim().trim_start_matches('#').trim().to_string())
        .filter(|channel| !channel.is_empty())
        .collect();
    if let Ok(mut guard) = MONITORED.lock() {
        *guard = cleaned;
    }
}

pub fn monitored_channels() -> Vec<String> {
    match MONITORED.lock() {
        Ok(guard) => (*guard).clone(),
        Err(_) => Vec::new(),
    }
}

fn current(generation: u64) -> bool {
    GENERATION.load(Ordering::SeqCst) == generation
}

// ── Supervisor ───────────────────────────────────────────────────────────────

/// How a session ended, and therefore what the supervisor does next.
enum Outcome {
    /// This supervisor has been replaced, or the app is shutting down.
    Stopped,
    /// The pill went off, or the app was paused. Go back to waiting, quietly.
    Idle,
    /// Wrong credentials will not fix themselves. Stop, rather than hammer the
    /// server until it rate-limits us.
    Fatal(String),
    Retry { reason: String, saw_hello: bool },
}

async fn supervise(app: AppHandle, generation: u64) {
    let mut attempt: u32 = 0;
    let mut announced_idle: bool = false;

    loop {
        if !current(generation) {
            return;
        }

        // A source that is off holds no socket and makes no request, which is
        // the same rule the master switch in `integrations` enforces.
        if !ready(&app) {
            if !announced_idle {
                announced_idle = true;
                messages::emit_status(&app, messages::MATTERMOST, "disconnected", None);
            }
            tokio::time::sleep(IDLE_POLL).await;
            continue;
        }
        announced_idle = false;
        // What this attempt is about to use, so a failure can wait for it to
        // change rather than for a timer.
        let attempted: Option<(String, String, String)> = credentials();

        match session(&app, generation).await {
            Outcome::Stopped => return,
            Outcome::Idle => {
                attempt = 0;
            }
            Outcome::Fatal(reason) => {
                // Whatever went wrong, the stored session is worthless. Left in
                // place it is tried before the password on the next attempt and
                // fails, which reports a corrected password as the wrong one.
                let _ = secrets::clear(messages::MATTERMOST_TOKEN_KEY);
                attempt = 0;
                log::line(format!("mattermost: {reason}"));
                messages::emit_status(&app, messages::MATTERMOST, "failed", Some(reason));

                // This used to `return`. One refused sign-in therefore ended
                // Mattermost for the lifetime of the process: `start` is called
                // once, from setup, so correcting the password in Settings
                // changed nothing because nothing was still looking at it.
                //
                // Waiting is still right — a wrong password does not fix itself,
                // and retrying it on a timer is how a login flood starts — but
                // it is waiting, not dying. Ato does the same next door,
                // and ClickMassa did before it.
                if !park_until_changed(&app, &attempted, generation).await {
                    return;
                }
            }
            Outcome::Retry { reason, saw_hello } => {
                // A session that got as far as `hello` was a working one; only a
                // run of failures should push the delay up.
                if saw_hello {
                    attempt = 0;
                }
                log::line(format!("mattermost: {reason}"));
                messages::emit_status(&app, messages::MATTERMOST, "failed", Some(reason));

                let delay: Duration = proto::backoff_delay(attempt, proto::clock_jitter());
                attempt = attempt.saturating_add(1);
                tokio::time::sleep(delay).await;
            }
        }
    }
}

/// True when the user has switched the pill on, the app is not paused, and there
/// is something to connect to.
fn ready(app: &AppHandle) -> bool {
    switched_on(app) && credentials().is_some()
}

/// The pill is on and the app is not paused: the cheap half of `ready`, a flag
/// and a setting, with none of its three reads of the credential store.
fn switched_on(app: &AppHandle) -> bool {
    !messages::held_back(messages::MATTERMOST)
        && messages::pill_enabled(app, messages::MATTERMOST_PILL)
}

/// Waits for the stored credentials to change, or for the pill to go off.
///
/// Returns false when the supervisor should unwind: it has been replaced, or
/// the app is going away.
async fn park_until_changed(
    app: &AppHandle,
    failed_with: &Option<(String, String, String)>,
    generation: u64,
) -> bool {
    loop {
        tokio::time::sleep(IDLE_POLL).await;
        if !current(generation) {
            return false;
        }
        // Off, paused or emptied: the main loop has something to say about each
        // of those, so hand it back rather than deciding here.
        if !ready(app) {
            return true;
        }
        if credentials().as_ref() != failed_with.as_ref() {
            return true;
        }
    }
}

/// The server address, login and password, or None while there is no login or
/// password, or the address typed is not one. Reported as "not configured"
/// rather than as a failure.
fn credentials() -> Option<(String, String, String)> {
    let base: String = proto::normalized_base(&messages::mattermost_server())?;
    let login: String = secrets::get(messages::MATTERMOST_LOGIN_KEY)?;
    let password: String = secrets::get(messages::MATTERMOST_PASSWORD_KEY)?;
    Some((base, login, password))
}

// ── One session ──────────────────────────────────────────────────────────────

/// Everything a running connection needs to turn an event into a message.
#[derive(Clone)]
struct Session {
    base: String,
    token: String,
    own_id: String,
    username: String,
    /// Team id → URL slug, for permalinks.
    team_slugs: HashMap<String, String>,
    fallback_team: Option<String>,
}

async fn session(app: &AppHandle, generation: u64) -> Outcome {
    let Some((base, login, password)) = credentials() else {
        return Outcome::Fatal("Enter the server address, username and password".to_string());
    };

    messages::emit_status(app, messages::MATTERMOST, "connecting", None);

    // Fatal, like bad credentials: a client that will not build is a machine
    // misconfiguration, and retrying it every few seconds fixes nothing.
    let http: reqwest::Client = match client() {
        Ok(http) => http,
        Err(err) => return Outcome::Fatal(err),
    };
    let session: Session = match open_session(&http, &base, &login, &password).await {
        Ok(session) => session,
        Err(err) => {
            return if err.fatal {
                Outcome::Fatal(err.text)
            } else {
                Outcome::Retry { reason: err.text, saw_hello: false }
            };
        }
    };

    if !current(generation) {
        return Outcome::Stopped;
    }

    let ws_url: String = format!("{}/api/v4/websocket", proto::websocket_scheme(&session.base));
    let stream = match tokio_tungstenite::connect_async(ws_url).await {
        Ok((stream, _response)) => stream,
        // Never the error text: a self-hosted address can carry credentials.
        Err(_) => {
            return Outcome::Retry { reason: "Server unreachable".to_string(), saw_hello: false }
        }
    };
    let (mut write, mut read) = stream.split();

    // The token goes in the challenge, not in an upgrade header: sending both
    // makes an authentication failure ambiguous.
    let challenge: String = json!({
        "seq": 1,
        "action": "authentication_challenge",
        "data": { "token": session.token.clone() }
    })
    .to_string();
    if write.send(WsMessage::text(challenge)).await.is_err() {
        return Outcome::Retry { reason: "Could not authenticate".to_string(), saw_hello: false };
    }

    // Still connecting. Only `hello` makes this connected.
    let mut saw_hello: bool = false;
    let opened_at = tokio::time::Instant::now();
    let mut last_ping = tokio::time::Instant::now();
    let mut last_frame = tokio::time::Instant::now();
    // When the credentials were last found still stored. Asked once a read
    // tick, not on every frame: a busy workspace sends several a second —
    // typing, presence — and each used to cost three credential-store reads.
    // Signing out still disconnects within a tick, as it did when nothing was
    // arriving.
    let mut credentials_seen = tokio::time::Instant::now();

    loop {
        if !current(generation) {
            return Outcome::Stopped;
        }
        let stale = credentials_seen.elapsed() >= READ_TICK;
        if !switched_on(app) || (stale && credentials().is_none()) {
            messages::emit_status(app, messages::MATTERMOST, "disconnected", None);
            return Outcome::Idle;
        }
        if stale {
            credentials_seen = tokio::time::Instant::now();
        }

        match tokio::time::timeout(READ_TICK, read.next()).await {
            // Nothing arrived in this tick, which is the normal case.
            Err(_elapsed) => {
                if !saw_hello && opened_at.elapsed() >= OPEN_DEADLINE {
                    return Outcome::Retry {
                        reason: "Server did not answer".to_string(),
                        saw_hello: false,
                    };
                }
                if last_frame.elapsed() >= IDLE_LIMIT {
                    return Outcome::Retry { reason: "Connection went quiet".to_string(), saw_hello };
                }
                if last_ping.elapsed() >= PING_INTERVAL {
                    last_ping = tokio::time::Instant::now();
                    if write.send(WsMessage::Ping(Default::default())).await.is_err() {
                        return Outcome::Retry {
                            reason: "Connection lost".to_string(),
                            saw_hello,
                        };
                    }
                }
            }
            Ok(None) | Ok(Some(Err(_))) => {
                return Outcome::Retry { reason: "Connection lost".to_string(), saw_hello };
            }
            Ok(Some(Ok(message))) => {
                last_frame = tokio::time::Instant::now();
                let text: String = match message {
                    WsMessage::Text(text) => text.to_string(),
                    WsMessage::Binary(bytes) => String::from_utf8_lossy(&bytes).to_string(),
                    WsMessage::Close(_) => {
                        return Outcome::Retry {
                            reason: "Connection lost".to_string(),
                            saw_hello,
                        };
                    }
                    // Ping, pong and raw frames: tungstenite answers pings for
                    // us on the next read.
                    _ => continue,
                };

                match handle_frame(app, &session, &text) {
                    Incoming::Hello => {
                        if !saw_hello {
                            saw_hello = true;
                            log::line("mattermost: connected");
                            messages::emit_status(
                                app,
                                messages::MATTERMOST,
                                "connected",
                                Some(session.username.clone()),
                            );
                            catch_up(app, &session, generation);
                        }
                    }
                    Incoming::AuthFailed(reason) => {
                        // The stored session was refused. Drop it so the next
                        // attempt logs in from the password instead of replaying
                        // a dead token.
                        let _ = secrets::set(messages::MATTERMOST_TOKEN_KEY, "");
                        return Outcome::Fatal(reason);
                    }
                    Incoming::Ignored => {}
                }
            }
        }
    }
}

// ── Events ───────────────────────────────────────────────────────────────────

enum Incoming {
    Ignored,
    Hello,
    AuthFailed(String),
}

fn handle_frame(app: &AppHandle, session: &Session, text: &str) -> Incoming {
    let Ok(frame) = serde_json::from_str::<Value>(text) else {
        return Incoming::Ignored;
    };

    let event: Option<&str> = frame.get("event").and_then(Value::as_str);

    // A reply to an action — the authentication challenge, for instance —
    // carries no `event`, which is how it is told apart from a real event.
    if event.is_none() {
        let status: Option<&str> = frame.get("status").and_then(Value::as_str);
        let error: Option<&Value> = frame.get("error");
        if status == Some("FAIL") || error.is_some() {
            let reason: String = error
                .and_then(|value| value.get("message"))
                .and_then(Value::as_str)
                .filter(|message| !message.is_empty())
                .unwrap_or("Authentication failed")
                .to_string();
            return Incoming::AuthFailed(reason);
        }
        return Incoming::Ignored;
    }

    if event == Some("hello") {
        return Incoming::Hello;
    }
    // A channel you opened on another device: what was waiting on the island
    // from it is done with, the way its badge goes everywhere else. Older
    // servers say one channel at a time; newer ones batch them.
    if event == Some("channel_viewed") || event == Some("multiple_channels_viewed") {
        let data = frame.get("data");
        if let Some(channel) = data.and_then(|d| d.get("channel_id")).and_then(Value::as_str) {
            if !channel.is_empty() {
                messages::emit_settled(app, messages::MATTERMOST, channel);
            }
        }
        if let Some(times) = data.and_then(|d| d.get("channel_times")).and_then(Value::as_object) {
            for channel in times.keys().filter(|c| !c.is_empty()) {
                messages::emit_settled(app, messages::MATTERMOST, channel);
            }
        }
        return Incoming::Ignored;
    }
    if event != Some("posted") {
        return Incoming::Ignored;
    }

    let Some(data) = frame.get("data") else {
        return Incoming::Ignored;
    };
    // `post` is a JSON string inside the event, not an object.
    let Some(post) = proto::decode_nested_json(data.get("post").and_then(Value::as_str)) else {
        return Incoming::Ignored;
    };

    missed::saw(messages::MATTERMOST, post.get("create_at").and_then(Value::as_i64));

    // Your reply, from the app or another device, answers what was waiting on
    // the island from that channel.
    if post_text(&post, "user_id") == session.own_id && !is_self_test(&post) {
        let channel = post_text(&post, "channel_id");
        if !channel.is_empty() {
            messages::emit_settled(app, messages::MATTERMOST, channel);
        }
        return Incoming::Ignored;
    }

    let arrived = post_events(session, &post, data);
    let first = arrived.first().cloned();
    messages::emit_messages(app, arrived);
    if let Some(first) = first {
        ask_for_files(app, session, &post, &first);
    }
    Incoming::Ignored
}

fn post_text<'a>(post: &'a Value, key: &str) -> &'a str {
    post.get(key).and_then(Value::as_str).unwrap_or_default()
}

fn is_self_test(post: &Value) -> bool {
    post_text(post, "message").contains(SELF_TEST_MARKER)
}

/// Which kind of message a post is for you, or None when it is not one for
/// the island. `data` is what the socket says beside a post.
fn post_kind(session: &Session, post: &Value, data: &Value) -> Option<&'static str> {
    let sender_id = post_text(post, "user_id");
    if sender_id == session.own_id {
        // Never alert on your own messages — including ones sent from another
        // device, which arrive over this same socket. The self-test marker is
        // the single exception.
        return is_self_test(post).then_some(proto::KIND_DIRECT);
    }
    // `mentions` is a JSON string too, and absent when nobody is mentioned.
    let mentions: Vec<String> =
        match proto::decode_nested_json(data.get("mentions").and_then(Value::as_str)) {
            Some(Value::Array(items)) => items
                .iter()
                .filter_map(|item| item.as_str().map(|id| id.to_string()))
                .collect(),
            _ => Vec::new(),
        };
    // An ordinary message in an ordinary channel stays silent.
    proto::classify_post(
        sender_id,
        &session.own_id,
        post.get("type").and_then(Value::as_str),
        data.get("channel_type").and_then(Value::as_str),
        data.get("channel_name").and_then(Value::as_str),
        data.get("channel_display_name").and_then(Value::as_str),
        &mentions,
        &monitored_channels(),
    )
}

/// The files the server listed with the post itself.
fn listed_files(post: &Value) -> &[Value] {
    post.get("metadata")
        .and_then(|meta| meta.get("files"))
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or(&[])
}

/// What a post is on the island, in order — nothing when it is not one for
/// it. Heard live or found afterwards, it goes through here.
fn post_events(session: &Session, post: &Value, data: &Value) -> Vec<messages::MessageEvent> {
    let id = post_text(post, "id").to_string();
    if id.is_empty() {
        return Vec::new();
    }
    let Some(kind) = post_kind(session, post, data) else { return Vec::new() };
    let message_text = post_text(post, "message");

    let sender: String = post
        .get("props")
        .and_then(|props| props.get("override_username"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|name| !name.is_empty())
        .map(|name| name.to_string())
        .or_else(|| {
            data.get("sender_name")
                .and_then(Value::as_str)
                .map(|name| name.trim_matches(|c: char| c == '@' || c.is_whitespace()).to_string())
                .filter(|name| !name.is_empty())
        })
        .unwrap_or_else(|| "Mattermost".to_string());

    let is_direct: bool = kind == proto::KIND_DIRECT;
    let channel: Option<String> = if is_direct {
        // The sender is the conversation; a channel name would be noise.
        None
    } else {
        data.get("channel_display_name")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|name| !name.is_empty())
            .map(|name| name.to_string())
    };

    let conversation_id: Option<String> = post
        .get("channel_id")
        .and_then(Value::as_str)
        .filter(|channel_id| !channel_id.is_empty())
        .map(|channel_id| channel_id.to_string());

    // Mattermost stamps in milliseconds, which is already what JS `Date` wants.
    let timestamp_ms: i64 = post.get("create_at").and_then(Value::as_i64).unwrap_or_else(now_ms);

    let link: Option<String> =
        permalink(session, data.get("team_id").and_then(Value::as_str), &id);

    let listed = listed_files(post);

    // Several voice messages on one post, or one beside words or a photo:
    // each audio gets a card, and so a player and a transcript, of its own.
    // One post is still one thing that happened, so only the last of them —
    // the one the card opens on — is announced.
    let has_text = !message_text.trim().is_empty();
    let mut arrived: Vec<messages::MessageEvent> = Vec::new();
    for (part, files) in proto::mattermost_parts(listed, has_text).iter().enumerate() {
        // The words are the first one's; the audios after it are audios.
        let Some(content) = part_content(post, &id, files, if part == 0 { message_text } else { "" })
        else {
            continue;
        };
        arrived.push(messages::MessageEvent {
            id: proto::mattermost_part_id(&id, part, files),
            source: messages::MATTERMOST,
            kind,
            sender: sender.clone(),
            channel: channel.clone(),
            conversation_id: conversation_id.clone(),
            body: content.body,
            // One more for each part, so a list by time keeps them in the
            // order they were attached.
            timestamp_ms: timestamp_ms + part as i64,
            link: link.clone(),
            audio: content.audio,
            photo: content.photo,
            text: content.text,
            files: proto::mattermost_files(files),
        });
    }

    arrived
}

/// A server that left the files out of the post: ask about them, and put them
/// — and the photo, when one is — on the card once they are known. One that
/// lists none for a post that has some counts the same. `first` is what the
/// card says until the lookup answers — and after, if it finds no photo: the
/// update replaces the body whole.
fn ask_for_files(app: &AppHandle, session: &Session, post: &Value, first: &messages::MessageEvent) {
    let unlisted: Vec<String> = post
        .get("file_ids")
        .and_then(Value::as_array)
        .filter(|_| listed_files(post).is_empty())
        .map(|ids| ids.iter().filter_map(|v| v.as_str().map(str::to_string)).collect())
        .unwrap_or_default();
    if !unlisted.is_empty() {
        look_up_files(app.clone(), session.base.clone(), session.token.clone(),
                      post_text(post, "id").to_string(), unlisted,
                      first.text.clone().unwrap_or_default(), first.body.clone());
    }
}

// ── What came while nobody was listening ────────────────────────────────────

/// Asks for what was written while Notchy was closed, the computer asleep or
/// the network down: the socket never repeats it. Best effort, and owed until
/// it works — see `missed_proto`.
fn catch_up(app: &AppHandle, session: &Session, generation: u64) {
    let turn = CATCH_UP.fetch_add(1, Ordering::SeqCst) + 1;
    let Some(since) = missed::connected(messages::MATTERMOST, &session.own_id) else { return };
    let app = app.clone();
    let session = session.clone();
    tauri::async_runtime::spawn(async move {
        for delay in owed::ATTEMPTS {
            tokio::time::sleep(Duration::from_secs(delay)).await;
            if !catching_up(&app, turn, generation) {
                return;
            }
            // Why it failed is the connection's to say, not this one's.
            if bring_in_missed(&app, &session, since, turn, generation).await.unwrap_or(false) {
                missed::settled(messages::MATTERMOST);
                return;
            }
        }
        log::line("mattermost: could not ask for what was missed");
    });
}

fn catching_up(app: &AppHandle, turn: u64, generation: u64) -> bool {
    CATCH_UP.load(Ordering::SeqCst) == turn && current(generation) && switched_on(app)
}

/// False, or a refusal, when the server could not be asked, with nothing put
/// on the island: the next attempt starts over.
async fn bring_in_missed(
    app: &AppHandle,
    session: &Session,
    since: i64,
    turn: u64,
    generation: u64,
) -> Result<bool, Refusal> {
    use reqwest::Method;

    let user: Value = people_json(Method::GET, "api/v4/users/me", &[], None).await?;
    let Some(me) = owed::Me::from_user(&user) else { return Ok(false) };
    let Value::Array(channels) = my_channels().await? else { return Ok(false) };
    let newest: Option<i64> = channels.iter().filter_map(|c| c.get("last_post_at")?.as_i64()).max();

    let mut teams: Vec<&String> = session.team_slugs.keys().collect();
    teams.sort_unstable();
    let mut members: Vec<Value> = Vec::new();
    for team in teams.into_iter().filter(|team| proto::is_mattermost_id(team)) {
        let path = format!("api/v4/users/me/teams/{team}/channels/members");
        let Value::Array(rows) = people_json(Method::GET, &path, &[], None).await? else { return Ok(false) };
        members.extend(rows);
    }

    let monitored: Vec<String> = monitored_channels();
    let readings = owed::mattermost_readings(&channels, &members, since, |channel| {
        proto::matches_monitored(
            channel.get("name").and_then(Value::as_str),
            channel.get("display_name").and_then(Value::as_str),
            &monitored,
        )
    });
    // Each with what the socket would have said beside it.
    let mut found: Vec<(Value, Value)> = Vec::new();
    for reading in readings {
        let channel = &reading.channel;
        let id = post_text(channel, "id");
        if !proto::is_mattermost_id(id) {
            continue;
        }
        let after = reading.after.to_string();
        let path = format!("api/v4/channels/{id}/posts");
        let page: Value = people_json(Method::GET, &path, &[("since", &after)], None).await?;
        let Some(posts) = page.get("posts").and_then(Value::as_object) else { return Ok(false) };
        let known: Vec<owed::Post> = posts
            .values()
            .map(|post| owed::Post {
                id: post_text(post, "id").to_string(),
                author: post_text(post, "user_id").to_string(),
                created_at: post.get("create_at").and_then(Value::as_i64).unwrap_or(0),
                deleted_at: post.get("delete_at").and_then(Value::as_i64).unwrap_or(0),
                self_test: is_self_test(post),
            })
            .collect();
        for post in owed::mattermost_waiting(&known, reading.after, &me.id).iter().filter_map(|id| posts.get(id)) {
            let mentions = owed::mattermost_mentions(post_text(post, "message"), &me)
                .then(|| json!([me.id]).to_string());
            let data = json!({
                "channel_name": channel.get("name"),
                "channel_display_name": channel.get("display_name"),
                "channel_type": channel.get("type"),
                "team_id": channel.get("team_id"),
                "mentions": mentions,
            });
            if post_kind(session, post, &data).is_some() {
                found.push((post.clone(), data));
            }
        }
    }
    let written = |post: &Value| post.get("create_at").and_then(Value::as_i64).unwrap_or(0);
    found.sort_by(|(a, _), (b, _)| (written(a), post_text(a, "id")).cmp(&(written(b), post_text(b, "id"))));
    found.drain(..found.len().saturating_sub(owed::LIMIT));

    let names: HashMap<String, String> = usernames(&found).await;
    if !catching_up(app, turn, generation) {
        return Ok(false);
    }
    missed::saw(messages::MATTERMOST, newest);

    // Everything waits on the island; the sound and the card are for the
    // newest, once. One the socket told meanwhile is dropped by its id.
    let mut arrived: Vec<messages::MessageEvent> = Vec::new();
    let mut unlisted: Vec<(Value, messages::MessageEvent)> = Vec::new();
    for (post, mut data) in found {
        if let Some(name) = names.get(post_text(&post, "user_id")) {
            data["sender_name"] = json!(name);
        }
        let events = post_events(session, &post, &data);
        if let Some(first) = events.first() {
            unlisted.push((post, first.clone()));
        }
        arrived.extend(events);
    }
    if !arrived.is_empty() {
        let voices = arrived.iter().filter(|event| event.audio.is_some()).count();
        log::line(format!("mattermost: {} missed message(s) brought in, {voices} voice", unlisted.len()));
    }
    messages::emit_messages(app, arrived);
    for (post, first) in &unlisted {
        ask_for_files(app, session, post, first);
    }
    Ok(true)
}

/// Who wrote these posts, by id. A name that cannot be had costs the name,
/// not the message.
async fn usernames(posts: &[(Value, Value)]) -> HashMap<String, String> {
    let mut ids: Vec<&str> = posts.iter().map(|(post, _)| post_text(post, "user_id")).collect();
    ids.sort_unstable();
    ids.dedup();
    if ids.is_empty() {
        return HashMap::new();
    }
    let people = people_json(reqwest::Method::POST, "api/v4/users/ids", &[], Some(&json!(ids))).await;
    people
        .ok()
        .as_ref()
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .map(|person| (post_text(person, "id").to_string(), post_text(person, "username").to_string()))
        .filter(|(id, name)| !id.is_empty() && !name.is_empty())
        .collect()
}

/// What one part of a post is on the card.
struct PartContent {
    body: String,
    audio: Option<proto::AtoAudio>,
    photo: Option<proto::MessagePhoto>,
    text: Option<String>,
}

/// Works out one part of a post — see `message_proto::mattermost_parts` — or
/// None when it has nothing to say. `MattermostClient.inboxMessage` on the Mac.
fn part_content(post: &Value, post_id: &str, files: &[Value], text: &str) -> Option<PartContent> {
    let mut trimmed: &str = text.trim();
    // The server sends what each file is with the post itself, sizes included
    // — so a photo is known, and the card the right height, before a byte of
    // it has been fetched.
    let mut photo: Option<proto::MessagePhoto> = proto::mattermost_photo(files, trimmed);
    // No photo among the files: a picture written into the message — a GIF
    // from the picker is `![title](https://media0.giphy.com/…)` — is drawn
    // instead of its Markdown, with the words beside it as caption.
    let written: Option<(proto::MessagePhoto, Option<String>)> = if photo.is_none() {
        let metadata: Option<&Value> = post.get("metadata");
        proto::mattermost_image(
            text,
            post_id,
            metadata.and_then(|meta| meta.get("images")),
            metadata.and_then(|meta| meta.get("embeds")),
        )
    } else {
        None
    };
    let beside: String;
    if let Some((picture, words)) = written {
        photo = Some(picture);
        beside = words.unwrap_or_default();
        trimmed = beside.as_str();
    }
    // A voice message, or any audio file, gets the player.
    let audio: Option<proto::AtoAudio> =
        if photo.is_none() { proto::mattermost_audio(files) } else { None };
    let body: String = if let Some(photo) = &photo {
        photo_body(photo)
    } else if audio.is_some() {
        voice_body()
    } else if !trimmed.is_empty() {
        trimmed.to_string()
    } else if post
        .get("file_ids")
        .and_then(Value::as_array)
        .map(|files| !files.is_empty())
        .unwrap_or(false)
    {
        FILE_ONLY_BODY.to_string()
    } else {
        // Neither text nor files: nothing worth opening the notch for.
        return None;
    };

    Some(PartContent {
        body,
        audio,
        photo,
        text: Some(trimmed.to_string()).filter(|text| !text.is_empty()),
    })
}

// ── Photos ───────────────────────────────────────────────────────────────────

/// What the list, the pill and the ticker say for a photo: that it is one, and
/// what was written with it. `MattermostClient.cardBody(for:)` on the Mac.
pub(crate) fn photo_body(photo: &proto::MessagePhoto) -> String {
    match &photo.caption {
        Some(caption) => format!("\u{1F4F7} {caption}"),
        None => format!(
            "\u{1F4F7} {}",
            crate::i18n::t(&crate::i18n::current(), if photo.is_gif() { "GIF" } else { "Photo" })
        ),
    }
}

/// What the list, the pill and the ticker say for a voice message until it has
/// been written out here (`voice_text`): Mattermost never transcribes.
/// `VoiceTranscripts.voiceMessage` on the Mac.
fn voice_body() -> String {
    format!("\u{1F3A4} {}", crate::i18n::t(&crate::i18n::current(), "Voice message"))
}

/// When to ask what a post's files are, in seconds from the start: at once,
/// and a few times more while the server says nothing. A dropped connection
/// is usually back within half a minute, and until it answers a voice message
/// has no player. The delays of `MattermostClient.lookUpFiles` on the Mac.
const FILE_LOOKUPS: [u64; 4] = [0, 2, 8, 30];

/// What a server says of these files — the ones it answered about.
async fn file_infos(http: &reqwest::Client, base: &str, token: &str, file_ids: &[String]) -> Vec<Value> {
    let mut infos: Vec<Value> = Vec::new();
    for file_id in file_ids.iter().take(10).filter(|id| proto::is_mattermost_id(id)) {
        let url = format!("{base}/api/v4/files/{file_id}/info");
        let Ok(response) = http.get(&url).bearer_auth(token).send().await else { continue };
        if response.status().as_u16() != 200 {
            continue;
        }
        if let Ok(info) = response.json::<Value>().await {
            infos.push(info);
        }
    }
    infos
}

/// Asks a server that left a post's files out of it what they are, and puts
/// them on the card — with the photo, when one is among them. `body` is what
/// the card says meanwhile, kept when no photo turns up: an update replaces it.
fn look_up_files(
    app: AppHandle,
    base: String,
    token: String,
    post_id: String,
    file_ids: Vec<String>,
    caption: String,
    body: String,
) {
    tauri::async_runtime::spawn(async move {
        let Ok(http) = client() else { return };
        let mut infos: Vec<Value> = Vec::new();
        for delay in FILE_LOOKUPS {
            tokio::time::sleep(Duration::from_secs(delay)).await;
            infos = file_infos(&http, &base, &token, &file_ids).await;
            if !infos.is_empty() {
                break;
            }
        }
        let files = proto::mattermost_files(&infos);
        if files.is_empty() {
            crate::log::line("mattermost: gave up asking what a post's files are");
            return;
        }
        let photo = proto::mattermost_photo(&infos, &caption);
        // The photo wins over audio here too, as on the post that listed them.
        let audio = if photo.is_none() { proto::mattermost_audio(&infos) } else { None };
        let body = match (&photo, &audio) {
            (Some(photo), _) => photo_body(photo),
            (None, Some(_)) => voice_body(),
            (None, None) => body,
        };
        messages::emit_message_update(
            &app,
            messages::MessageUpdate {
                id: post_id,
                body,
                audio,
                photo,
                files: Some(files),
            },
        );
    });
}

/// The photo itself: the server's preview for the card, the original for
/// opening. One without a preview is fetched whole either way, which the card
/// keeps within `PHOTO_MAX_INLINE_BYTES`. A picture written into a message
/// (`remote_url`) is asked of the server's image route instead — see
/// `message_proto::mattermost_image_route` — and has no preview: the card,
/// opening it and copying it all take the same bytes. A server without an
/// image proxy refuses that route with a 400 (Mattermost 9.3 on), and the
/// picture then comes from where it lives, as Mattermost itself loads it
/// there: see `message_proto::mattermost_direct_image`.
///
/// A stored session lasts about a month; a 401 logs in again and tries once
/// more, the way a reply does. `MattermostClient.photoData` on the Mac.
pub async fn photo_bytes(file_id: String, original: bool, has_preview: bool, remote_url: Option<String>)
    -> Result<Vec<u8>, String> {
    let failed = || crate::i18n::t(&crate::i18n::current(), "Couldn't load the photo");
    let Some((base, login, password)) = credentials() else {
        return Err("Mattermost is not configured".to_string());
    };
    let server = Server { base: &base, login: &login, password: &password };
    if let Some(remote) = remote_url.as_deref() {
        let Some(route) = proto::mattermost_image_route(remote, &base) else { return Err(failed()) };
        let limit: usize = proto::PHOTO_MAX_INLINE_BYTES as usize;
        return match authorized_bytes(&route, limit, &server).await {
            Err(Refused::Status(400)) => match proto::mattermost_direct_image(remote, &base) {
                Some((direct, true)) => authorized_bytes(&direct, limit, &server).await.map_err(|r| r.text(failed)),
                Some((direct, false)) => public_bytes(&direct, limit).await.ok_or_else(failed),
                None => Err(failed()),
            },
            answer => answer.map_err(|r| r.text(failed)),
        };
    }
    if !proto::is_mattermost_id(&file_id) {
        return Err(failed());
    }
    let whole: bool = original || !has_preview;
    let limit: usize = if whole { 200 * 1024 * 1024 } else { proto::PHOTO_MAX_INLINE_BYTES as usize };
    let url: String = if whole {
        format!("{base}/api/v4/files/{file_id}")
    } else {
        format!("{base}/api/v4/files/{file_id}/preview")
    };
    authorized_bytes(&url, limit, &server).await.map_err(|r| r.text(failed))
}

/// The server and how to log in to it again.
struct Server<'a> {
    base: &'a str,
    login: &'a str,
    password: &'a str,
}

/// Why `authorized_bytes` came back without any.
enum Refused {
    /// The server's answer, other than 200 — or 0 when there was none to read.
    Status(u16),
    /// Logging in again failed, in words the person can act on.
    LogIn(String),
}

impl Refused {
    fn text(self, failed: impl Fn() -> String) -> String {
        match self {
            Refused::Status(_) => failed(),
            Refused::LogIn(text) => text,
        }
    }
}

/// A GET with the stored session, logging in again once on a 401. A photo is
/// not a 20-second request, so it takes the download client.
async fn authorized_bytes(url: &str, limit: usize, server: &Server<'_>) -> Result<Vec<u8>, Refused> {
    let http: reqwest::Client = download_client().map_err(|_| Refused::Status(0))?;
    let mut token: String = secrets::get(messages::MATTERMOST_TOKEN_KEY).unwrap_or_default();
    for attempt in 0..2 {
        let response = http.get(url).bearer_auth(&token).send().await.map_err(|_| Refused::Status(0))?;
        let status: u16 = response.status().as_u16();
        if status == 401 && attempt == 0 {
            token = log_in(&http, server.base, server.login, server.password)
                .await
                .map_err(|err| Refused::LogIn(err.text))?;
            continue;
        }
        if status != 200 {
            return Err(Refused::Status(status));
        }
        let bytes = response.bytes().await.map_err(|_| Refused::Status(0))?;
        if bytes.is_empty() || bytes.len() > limit {
            return Err(Refused::Status(0));
        }
        return Ok(bytes.to_vec());
    }
    Err(Refused::Status(401))
}

/// A GET that carries nothing of the session — no token, no cookie store —
/// follows only HTTPS redirects, and stops reading at `limit`: the address
/// came from a message, not from the person. `MattermostClient.publicGET` on
/// the Mac.
async fn public_bytes(url: &str, limit: usize) -> Option<Vec<u8>> {
    let http: reqwest::Client = reqwest::Client::builder()
        .timeout(DOWNLOAD_TIMEOUT)
        .user_agent(USER_AGENT)
        .redirect(reqwest::redirect::Policy::custom(|attempt| {
            if attempt.url().scheme() != "https" || attempt.previous().len() > 5 {
                attempt.stop()
            } else {
                attempt.follow()
            }
        }))
        .build()
        .ok()?;
    let mut response = http.get(url).send().await.ok()?;
    if response.status().as_u16() != 200 || response.content_length().is_some_and(|n| n > limit as u64) {
        return None;
    }
    let mut bytes: Vec<u8> = Vec::new();
    while let Some(chunk) = response.chunk().await.ok()? {
        bytes.extend_from_slice(&chunk);
        if bytes.len() > limit {
            return None;
        }
    }
    (!bytes.is_empty()).then_some(bytes)
}

/// Any file on a post, whole — what Copy hands on. The same route, and the
/// same retry on a stale session, as a photo's original.
/// `MattermostClient.fileData` on the Mac.
pub async fn file_bytes(file_id: String) -> Result<Vec<u8>, String> {
    photo_bytes(file_id, true, false, None).await
}

/// The few voice messages played most recently, so a second press does not
/// download one again.
static CLIPS: LazyLock<Mutex<Vec<(String, Vec<u8>)>>> = LazyLock::new(|| Mutex::new(Vec::new()));

/// A voice message's audio, whole, for the card's player — the file itself,
/// fetched with the session like any other file on a post. Kept for the six
/// most recent. `MattermostClient.voiceNoteData` on the Mac.
pub async fn voice_note_bytes(file_id: String) -> Result<Vec<u8>, String> {
    if let Some(clip) = CLIPS.lock().ok().and_then(|clips| {
        clips.iter().find(|(id, _)| *id == file_id).map(|(_, bytes)| bytes.clone())
    }) {
        return Ok(clip);
    }
    let failed = || crate::i18n::t(&crate::i18n::current(), "Couldn't load the audio");
    if !proto::is_mattermost_id(&file_id) {
        return Err(failed());
    }
    let bytes = file_bytes(file_id.clone()).await.map_err(|_| failed())?;
    if let Ok(mut clips) = CLIPS.lock() {
        clips.insert(0, (file_id, bytes.clone()));
        clips.truncate(6);
    }
    Ok(bytes)
}

/// The original, in whatever the computer opens images with. Written to the
/// temporary folder — it may be tens of megabytes, and the viewer needs a file
/// anyway — under its own name, in a folder named by its id, so two photos
/// both called `image.png` do not open as one.
pub async fn open_photo(file_id: String, name: String, mime_type: String, remote_url: Option<String>)
    -> Result<(), String> {
    let failed = || crate::i18n::t(&crate::i18n::current(), "Couldn't open the photo");
    let file = original_photo_file(file_id, &name, &mime_type, remote_url).await.map_err(|_| failed())?;
    let Some(path) = file.to_str() else { return Err(failed()) };
    crate::platform::open_url(path);
    Ok(())
}

/// The original on disk, fetched the first time it is asked for — what
/// opening the photo and copying it both hand on. `InboxPhotoStore.originalFile`
/// on the Mac.
pub async fn original_photo_file(file_id: String, name: &str, mime_type: &str, remote_url: Option<String>)
    -> Result<std::path::PathBuf, String> {
    let failed = || crate::i18n::t(&crate::i18n::current(), "Couldn't load the photo");
    if !proto::is_mattermost_id(&file_id) {
        return Err(failed());
    }
    let file = photo_path(&file_id, name, mime_type);
    if !file.exists() {
        let bytes = photo_bytes(file_id, true, false, remote_url).await.map_err(|_| failed())?;
        crate::message_copy::write_file(&file, &bytes).map_err(|_| failed())?;
    }
    Ok(file)
}

/// Where a photo's original goes, whichever service it came from.
pub(crate) fn photo_path(file_id: &str, name: &str, mime_type: &str) -> std::path::PathBuf {
    crate::message_copy::local_file(
        file_id,
        &safe_photo_name(name, mime_type),
        &std::env::temp_dir().join("Notchy Photos"),
        "photo.jpg",
    )
}

/// A name the file system will take: the last component only, nothing
/// Windows refuses in a file name, and an extension the viewer can go by.
fn safe_photo_name(name: &str, mime_type: &str) -> String {
    let last: &str = name.rsplit(['/', '\\']).next().unwrap_or("");
    let mut clean: String = last
        .chars()
        .map(|c| if c.is_control() || "<>:\"|?*".contains(c) { '-' } else { c })
        .collect();
    clean = clean.trim_matches(|c: char| c == '.' || c.is_whitespace()).to_string();
    if clean.is_empty() {
        clean = "photo".to_string();
    }
    // None, or one no viewer would know: a made-up name can end in `16.14`.
    if !proto::has_photo_extension(&clean) {
        let ext = mime_type.to_lowercase().strip_prefix("image/").map(str::to_string)
            .filter(|ext| proto::PHOTO_EXTENSIONS.contains(&ext.as_str()))
            .unwrap_or_else(|| "jpg".to_string());
        clean = format!("{clean}.{}", if ext == "jpeg" { "jpg" } else { ext.as_str() });
    }
    clean
}

/// `{server}/{team}/pl/{post}`. A direct message carries no team id, but the
/// permalink route resolves the post whichever team slug is in the path.
fn permalink(session: &Session, team_id: Option<&str>, post_id: &str) -> Option<String> {
    let slug: String = team_id
        .map(str::trim)
        .filter(|id| !id.is_empty())
        .and_then(|id| session.team_slugs.get(id).cloned())
        .or_else(|| session.fallback_team.clone())?;
    Some(format!("{}/{}/pl/{}", session.base, slug, post_id))
}

fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|elapsed| elapsed.as_millis() as i64)
        .unwrap_or(0)
}

// ── REST ─────────────────────────────────────────────────────────────────────

struct ClientError {
    text: String,
    /// Nothing we retry will help — wrong password, wrong address.
    fatal: bool,
    /// The token was refused, so a caller holding one may log in again.
    unauthorized: bool,
}

impl ClientError {
    fn fatal(text: &str) -> Self {
        Self { text: text.to_string(), fatal: true, unauthorized: false }
    }

    fn retry(text: &str) -> Self {
        Self { text: text.to_string(), fatal: false, unauthorized: false }
    }

    fn unauthorized(text: &str) -> Self {
        Self { text: text.to_string(), fatal: false, unauthorized: true }
    }

    fn status(code: u16) -> Self {
        Self { text: format!("Server returned {code}"), fatal: false, unauthorized: false }
    }
}

/// Built, never defaulted.
///
/// `build()` can fail — a malformed system proxy, a bad `no_proxy`, a TLS
/// backend that will not start — and `unwrap_or_default()` read as if it handled
/// that. It did the opposite: `Client::default()` is `Client::new()`, which is
/// `build().expect(…)`. Under `panic = "abort"` the fallback path took the whole
/// process down in silence, from a supervisor that runs whether or not the
/// island is open. Now it is a message.
fn client() -> Result<reqwest::Client, String> {
    reqwest::Client::builder()
        .timeout(REQUEST_TIMEOUT)
        .user_agent(USER_AGENT)
        .build()
        .map_err(|err| format!("Could not create the HTTP client: {err}"))
}

/// A second client, for fetching the files on a post.
///
/// `REQUEST_TIMEOUT` is 20 seconds and reqwest's `timeout` is a **total**
/// request deadline, not an idle one — a 15 MB file on a slow link would be
/// cut off mid-transfer and reported as unreachable. This one gives it room.
fn download_client() -> Result<reqwest::Client, String> {
    reqwest::Client::builder()
        .timeout(DOWNLOAD_TIMEOUT)
        .user_agent(USER_AGENT)
        .build()
        .map_err(|err| format!("Could not create the download client: {err}"))
}

/// And one for sending them, which is the slower way round on most links.
fn upload_client() -> Result<reqwest::Client, String> {
    reqwest::Client::builder()
        .timeout(UPLOAD_TIMEOUT)
        .connect_timeout(UPLOAD_CONNECT_TIMEOUT)
        .user_agent(USER_AGENT)
        .build()
        .map_err(|err| format!("Could not create the upload client: {err}"))
}

/// Reuses the stored session while it lasts; a Mattermost session is good for
/// about a month, so logging in on every launch would be rude to the server.
async fn open_session(
    http: &reqwest::Client,
    base: &str,
    login: &str,
    password: &str,
) -> Result<Session, ClientError> {
    if let Some(stored) = secrets::get(messages::MATTERMOST_TOKEN_KEY) {
        match fetch_me(http, base, &stored).await {
            Ok(Some((own_id, username))) => {
                let ((team_slugs, fallback_team), ()) =
                    join(load_teams(http, base, &stored), load_file_limit(http, base, &stored)).await;
                return Ok(Session {
                    base: base.to_string(),
                    token: stored,
                    own_id,
                    username,
                    team_slugs,
                    fallback_team,
                });
            }
            // Expired or revoked: fall through to a fresh login.
            Ok(None) => {}
            Err(err) => return Err(err),
        }
    }

    let token: String = log_in(http, base, login, password).await?;
    let Some((own_id, username)) = fetch_me(http, base, &token).await? else {
        return Err(ClientError::fatal("Signed in, but the server would not accept the session"));
    };
    let ((team_slugs, fallback_team), ()) =
        join(load_teams(http, base, &token), load_file_limit(http, base, &token)).await;
    Ok(Session { base: base.to_string(), token, own_id, username, team_slugs, fallback_team })
}

/// Which kind of transport failure, without the address the error carries.
///
/// This build trusts webpki's compiled-in roots rather than the Windows
/// certificate store, so a corporate proxy or a private CA that Windows is
/// perfectly happy with still fails here — and told as "Server unreachable" it
/// is indistinguishable from the server being down.
fn transport_kind(error: &reqwest::Error) -> &'static str {
    if error.is_timeout() {
        "timed out"
    } else if error.is_connect() {
        "could not connect: DNS, TLS or proxy"
    } else if error.is_request() {
        "the request was rejected before it was sent"
    } else {
        "other"
    }
}

/// A number that changes when the credentials do.
///
/// A hash, not the values: this is held in memory for as long as the app runs,
/// and nothing here needs to be able to read it back.
fn credentials_fingerprint(base: &str, login: &str, password: &str) -> u64 {
    let mut hasher = DefaultHasher::new();
    base.hash(&mut hasher);
    login.hash(&mut hasher);
    password.hash(&mut hasher);
    hasher.finish()
}

/// Holds the next sign-in until `MIN_LOGIN_INTERVAL` has passed — unless what
/// is being signed in with has changed since the last one.
///
/// The button somebody presses repeatedly is the one they press when it does
/// not seem to be working, and every press going straight out is how a login
/// flood starts. The server answers a flood with 429, which reads as a rejected
/// password and sends people changing one that was always right. So a person
/// correcting a typo never waits, and a person pressing the same thing again
/// does. The Mac learned this in 49f9bfe; Windows never got it.
async fn wait_for_login_window(fingerprint: u64) {
    // Read and dropped before the await: a std Mutex held across one would make
    // this future non-Send.
    let last: Option<(Instant, u64)> = LAST_LOGIN.lock().ok().and_then(|guard| *guard);
    if let Some((at, previous)) = last {
        if previous == fingerprint {
            let remaining = MIN_LOGIN_INTERVAL.saturating_sub(at.elapsed());
            if remaining > Duration::ZERO {
                tokio::time::sleep(remaining).await;
            }
        }
    }
    if let Ok(mut guard) = LAST_LOGIN.lock() {
        *guard = Some((Instant::now(), fingerprint));
    }
}

/// Mattermost names its failures in the body: `{"id":"…","message":"…"}`.
///
/// The id is the only thing that separates a wrong password from an account
/// waiting on a second factor, and it used to be dropped with the response —
/// every error branch read the status and let the body fall.
async fn server_error_id(response: reqwest::Response) -> String {
    response
        .json::<Value>()
        .await
        .ok()
        .and_then(|body| body.get("id").and_then(Value::as_str).map(str::to_string))
        .unwrap_or_default()
}

/// Wraps `proto::login_failure` — which decides what to say and whether it is
/// worth another go — in the error this module passes around.
///
/// The decision itself lives there because it is made by its inputs alone, and
/// that is where such things are unit-tested.
fn login_error(status: u16, id: &str) -> ClientError {
    let (text, fatal) = proto::login_failure(status, id);
    ClientError { text, fatal, unauthorized: false }
}

/// POST /api/v4/users/login. The session token comes back in the `Token`
/// response **header**; the body is the User.
async fn log_in(
    http: &reqwest::Client,
    base: &str,
    login: &str,
    password: &str,
) -> Result<String, ClientError> {
    let url: String = format!("{base}/api/v4/users/login");
    let body: Value = json!({ "login_id": login, "password": password });

    wait_for_login_window(credentials_fingerprint(base, login, password)).await;

    let response = match http.post(&url).json(&body).send().await {
        Ok(response) => response,
        // Never the error text: it carries the address, which may hold a secret.
        // Its shape carries none, and is the difference between a server that is
        // off and a certificate this build will not trust.
        Err(error) => {
            let kind = transport_kind(&error);
            log::line(format!("mattermost: login did not reach the server — {kind}"));
            return Err(ClientError::retry("Server unreachable"));
        }
    };

    let status: u16 = response.status().as_u16();
    if status != 200 {
        let id: String = server_error_id(response).await;
        // An error id is a Mattermost error code, never anything that was typed.
        log::line(format!("mattermost: login refused — {status} {id}"));
        return Err(login_error(status, &id));
    }

    let token: String = response
        .headers()
        .get("Token")
        .and_then(|value| value.to_str().ok())
        .map(str::trim)
        .filter(|token| !token.is_empty())
        .unwrap_or_default()
        .to_string();
    if token.is_empty() {
        return Err(ClientError::fatal("Signed in, but the server sent no session token"));
    }

    // A month of not asking for the password again.
    let _ = secrets::set(messages::MATTERMOST_TOKEN_KEY, &token);
    Ok(token)
}

/// GET /api/v4/users/me. `Ok(None)` means the token is no longer good, so the
/// caller logs in again rather than treating it as a failure.
async fn fetch_me(
    http: &reqwest::Client,
    base: &str,
    token: &str,
) -> Result<Option<(String, String)>, ClientError> {
    if token.is_empty() {
        return Ok(None);
    }
    let url: String = format!("{base}/api/v4/users/me");

    let response = match http
        .get(&url)
        .header("Authorization", format!("Bearer {token}"))
        .send()
        .await
    {
        Ok(response) => response,
        Err(_) => return Err(ClientError::retry("Server unreachable")),
    };

    match response.status().as_u16() {
        200 => {}
        401 | 403 => return Ok(None),
        404 => return Err(ClientError::fatal("No Mattermost API at that address")),
        other => return Err(ClientError::status(other)),
    }

    let Ok(user) = response.json::<Value>().await else {
        return Err(ClientError::fatal("That address did not answer like a Mattermost server"));
    };
    let own_id: String = user.get("id").and_then(Value::as_str).unwrap_or_default().to_string();
    if own_id.is_empty() {
        return Err(ClientError::fatal("That address did not answer like a Mattermost server"));
    }
    let username: String =
        user.get("username").and_then(Value::as_str).unwrap_or_default().to_string();

    Ok(Some((own_id, username)))
}

/// Best effort: teams only affect permalinks, so every failure here is silent.
async fn load_teams(
    http: &reqwest::Client,
    base: &str,
    token: &str,
) -> (HashMap<String, String>, Option<String>) {
    let mut slugs: HashMap<String, String> = HashMap::new();
    let mut fallback: Option<String> = None;

    let url: String = format!("{base}/api/v4/users/me/teams");
    let Ok(response) = http
        .get(&url)
        .header("Authorization", format!("Bearer {token}"))
        .send()
        .await
    else {
        return (slugs, fallback);
    };
    if !response.status().is_success() {
        return (slugs, fallback);
    }
    let Ok(Value::Array(teams)) = response.json::<Value>().await else {
        return (slugs, fallback);
    };

    for team in teams {
        let id: &str = team.get("id").and_then(Value::as_str).unwrap_or_default();
        // The URL slug, not the display name.
        let name: &str = team.get("name").and_then(Value::as_str).unwrap_or_default();
        if id.is_empty() || name.is_empty() {
            continue;
        }
        if fallback.is_none() {
            fallback = Some(name.to_string());
        }
        slugs.entry(id.to_string()).or_insert_with(|| name.to_string());
    }

    // The people's calls build direct conversations' addresses with it.
    if let Some(team) = &fallback {
        if let Ok(mut guard) = DIRECT_TEAM.lock() {
            *guard = Some((base.to_string(), team.clone()));
        }
    }
    (slugs, fallback)
}

/// The largest file the server takes, once it has said so — `maxFileSize` on
/// the Mac. Kept beside the address that said it, so another server's word is
/// never taken for this one's.
static MAX_FILE_SIZE: Mutex<Option<(String, u64)>> = Mutex::new(None);

/// Best effort: without it the page goes by what a server takes until somebody
/// changes it, and a file past the real limit comes back as a 413.
async fn load_file_limit(http: &reqwest::Client, base: &str, token: &str) {
    let Ok(response) = http
        .get(format!("{base}/api/v4/config/client?format=old"))
        .bearer_auth(token)
        .send()
        .await
    else {
        return;
    };
    if !response.status().is_success() {
        return;
    }
    let config: Value = response.json().await.unwrap_or(Value::Null);
    if let Ok(mut guard) = MAX_FILE_SIZE.lock() {
        *guard = proto::max_file_size(&config).map(|most| (base.to_string(), most));
    }
}

/// What the server in force said it takes, if it has.
pub fn max_file_size() -> Option<u64> {
    let base: String = proto::normalized_base(&messages::mattermost_server())?;
    let guard = MAX_FILE_SIZE.lock().ok()?;
    guard.as_ref().filter(|(server, _)| *server == base).map(|(_, most)| *most)
}

/// Posts a reply into a channel, for the reply box on the notification card.
///
/// A stored session lasts about a month, so it may well be stale by the time
/// someone answers — a 401 logs in again and retries once rather than handing
/// back a failure the person can do nothing about, with their card still open.
pub async fn send_reply(
    channel_id: String,
    message: String,
    attachments: Vec<String>,
) -> Result<(), String> {
    let text: String = message.trim().to_string();
    // Files alone are a reply. Only a genuinely empty one is a no-op — before
    // attachments existed this read `text.is_empty()` alone, which would now
    // report success for a screenshot and send nothing.
    if text.is_empty() && attachments.is_empty() {
        return Ok(());
    }
    let channel_id: String = channel_id.trim().to_string();
    if channel_id.is_empty() {
        return Err("No conversation to reply to".to_string());
    }

    let Some((base, login, password)) = credentials() else {
        return Err("Mattermost is not configured".to_string());
    };
    let http: reqwest::Client = client()?;
    let uploads: reqwest::Client = upload_client()?;
    let token: String = secrets::get(messages::MATTERMOST_TOKEN_KEY).unwrap_or_default();

    // Uploading first and posting second is Mattermost's order: the post
    // carries ids, so a failed upload must stop the whole reply rather than
    // quietly sending the text without what it was about.
    match send_once(&http, &uploads, &base, &token, &channel_id, &text, &attachments).await {
        Ok(()) => return Ok(()),
        Err(err) => {
            if !err.unauthorized {
                return Err(err.text);
            }
        }
    }

    let fresh: String = log_in(&http, &base, &login, &password).await.map_err(|err| err.text)?;
    send_once(&http, &uploads, &base, &fresh, &channel_id, &text, &attachments)
        .await
        .map_err(|err| err.text)
}

/// One upload-then-post attempt, so the 401 retry can repeat the whole thing.
async fn send_once(
    http: &reqwest::Client,
    uploads: &reqwest::Client,
    base: &str,
    token: &str,
    channel_id: &str,
    text: &str,
    attachments: &[String],
) -> Result<(), ClientError> {
    let mut file_ids: Vec<String> = Vec::with_capacity(attachments.len());
    // Sequential on purpose: a reply is a handful of files, and several large
    // uploads at once on a slow link is how you collect a rate limit the send
    // path has no backoff for.
    for path in attachments {
        file_ids.push(upload_file(uploads, base, token, channel_id, path).await?);
    }
    post_message(http, base, token, channel_id, text, &file_ids).await
}

/// `POST /api/v4/files` — one file, one id back.
async fn upload_file(
    http: &reqwest::Client,
    base: &str,
    token: &str,
    channel_id: &str,
    path: &str,
) -> Result<String, ClientError> {
    if token.is_empty() {
        return Err(ClientError::unauthorized("Not signed in"));
    }

    let name: String = std::path::Path::new(path)
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .unwrap_or_else(|| "file".to_string());

    let bytes: Vec<u8> = match std::fs::read(path) {
        Ok(bytes) => bytes,
        Err(_) => return Err(ClientError::fatal(&format!("Could not read {name}"))),
    };

    let part = match reqwest::multipart::Part::bytes(bytes).file_name(name.clone()).mime_str(
        proto::mime_for(&name),
    ) {
        Ok(part) => part,
        Err(_) => return Err(ClientError::fatal(&format!("Could not attach {name}"))),
    };
    let form = reqwest::multipart::Form::new()
        .text("channel_id", channel_id.to_string())
        .part("files", part);

    let response = match http
        .post(format!("{base}/api/v4/files"))
        .header("Authorization", format!("Bearer {token}"))
        .multipart(form)
        .send()
        .await
    {
        Ok(response) => response,
        Err(_) => return Err(ClientError::retry("Could not reach the server")),
    };

    match response.status().as_u16() {
        200 | 201 => {
            let body: Value = response.json().await.unwrap_or(Value::Null);
            body.get("file_infos")
                .and_then(|infos| infos.get(0))
                .and_then(|info| info.get("id"))
                .and_then(|id| id.as_str())
                .filter(|id| !id.is_empty())
                .map(|id| id.to_string())
                .ok_or_else(|| {
                    ClientError::fatal(&format!("Server accepted {name} but returned no file id"))
                })
        }
        401 | 403 => Err(ClientError::unauthorized("Session expired")),
        413 => Err(ClientError::fatal(&format!("{name} is larger than the server allows"))),
        other => Err(ClientError::status(other)),
    }
}
async fn post_message(
    http: &reqwest::Client,
    base: &str,
    token: &str,
    channel_id: &str,
    message: &str,
    file_ids: &[String],
) -> Result<(), ClientError> {
    if token.is_empty() {
        return Err(ClientError::unauthorized("Not signed in"));
    }
    let url: String = format!("{base}/api/v4/posts");
    let mut body: Value = json!({ "channel_id": channel_id, "message": message });
    // Omitted rather than sent empty: some server versions reject [].
    if !file_ids.is_empty() {
        body["file_ids"] = json!(file_ids);
    }

    let response = match http
        .post(&url)
        .header("Authorization", format!("Bearer {token}"))
        .json(&body)
        .send()
        .await
    {
        Ok(response) => response,
        Err(_) => return Err(ClientError::retry("Could not reach the server")),
    };

    match response.status().as_u16() {
        200 | 201 => Ok(()),
        401 | 403 => Err(ClientError::unauthorized("Session expired")),
        other => Err(ClientError::status(other)),
    }
}

// ── People (writing to somebody new) ─────────────────────────────────────────
//
// `MattermostClient`'s "People" section on the Mac. Until this, a message
// could only go into the channel another one had arrived from; these are the
// people most recently written with, the people a name finds, and the direct
// channel with one of them — made by the server on the first message if there
// was none. The rules are compose.rs's; this is the asking.

use crate::compose::{self, Recipient};

/// Whose session it is, kept once asked: the server and login it was asked
/// with, and the user's id.
static OWN_ID: Mutex<Option<(String, String, String)>> = Mutex::new(None);

/// The server and the team slug a direct conversation's address is built
/// with — the first of the user's teams, as the connection loads them
/// (`load_teams`). The people are asked through their own calls, which never
/// see the connection's session, so this is how Open finds a team.
static DIRECT_TEAM: Mutex<Option<(String, String)>> = Mutex::new(None);

/// The team slug known for `base`, if the connection has loaded one.
fn direct_team(base: &str) -> Option<String> {
    let guard = DIRECT_TEAM.lock().ok()?;
    let (server, team) = guard.as_ref()?;
    (server == base).then(|| team.clone())
}

/// Why a call for people came back without any: the server's answer, when
/// there was one to read, and words for the card.
struct Refusal {
    status: u16,
    text: String,
}

impl Refusal {
    fn new(status: u16, text: &str) -> Self {
        Self { status, text: text.to_string() }
    }
}

/// A JSON call with the stored session, logging in again once on a 401, the
/// way `send_reply` and `authorized_bytes` do.
async fn people_json(
    method: reqwest::Method,
    path: &str,
    query: &[(&str, &str)],
    body: Option<&Value>,
) -> Result<Value, Refusal> {
    let Some((base, login, password)) = credentials() else {
        return Err(Refusal::new(0, "Mattermost is not configured"));
    };
    let http: reqwest::Client = client().map_err(|text| Refusal { status: 0, text })?;
    let mut token: String = secrets::get(messages::MATTERMOST_TOKEN_KEY).unwrap_or_default();
    for attempt in 0..2 {
        if token.is_empty() {
            token = log_in(&http, &base, &login, &password)
                .await
                .map_err(|err| Refusal { status: 401, text: err.text })?;
        }
        let mut request = http
            .request(method.clone(), format!("{base}/{path}"))
            .header("Authorization", format!("Bearer {token}"));
        if !query.is_empty() {
            request = request.query(query);
        }
        if let Some(body) = body {
            request = request.json(body);
        }
        let response = match request.send().await {
            Ok(response) => response,
            Err(_) => return Err(Refusal::new(0, "Could not reach the server")),
        };
        let status: u16 = response.status().as_u16();
        match status {
            200 | 201 => {
                return response
                    .json::<Value>()
                    .await
                    .map_err(|_| Refusal::new(status, "Unexpected response from server"));
            }
            // A stored session lasts about a month: stale by now, perhaps.
            401 if attempt == 0 => token.clear(),
            401 | 403 => return Err(Refusal::new(status, "Session expired")),
            other => return Err(Refusal { status: other, text: format!("Server returned {other}") }),
        }
    }
    Err(Refusal::new(401, "Session expired"))
}

/// The signed-in user's id: known once asked, asked for otherwise.
async fn own_id() -> Result<String, Refusal> {
    let Some((base, login, _)) = credentials() else {
        return Err(Refusal::new(0, "Mattermost is not configured"));
    };
    if let Ok(guard) = OWN_ID.lock() {
        if let Some((server, who, id)) = guard.as_ref() {
            if *server == base && *who == login {
                return Ok(id.clone());
            }
        }
    }
    let me: Value = people_json(reqwest::Method::GET, "api/v4/users/me", &[], None).await?;
    let id: String = me.get("id").and_then(Value::as_str).unwrap_or_default().to_string();
    if id.is_empty() {
        return Err(Refusal::new(0, "Unexpected response from server"));
    }
    if let Ok(mut guard) = OWN_ID.lock() {
        *guard = Some((base, login, id.clone()));
    }
    Ok(id)
}

fn deleted(person: &Value) -> bool {
    person.get("delete_at").and_then(Value::as_i64).unwrap_or(0) != 0
}

/// One of the server's users as somebody to write to. `place` is the server
/// and team their direct conversation's address is built with, when known.
fn recipient(person: &Value, channel_id: Option<&str>, place: Option<(&str, &str)>) -> Option<Recipient> {
    let text = |key: &str| person.get(key).and_then(Value::as_str).unwrap_or_default();
    let id: &str = text("id");
    if id.is_empty() {
        return None;
    }
    let username: &str = text("username");
    let name: String =
        compose::mattermost_display_name(text("first_name"), text("last_name"), text("nickname"), username);
    let mut person = Recipient::new("mattermost", id, name);
    person.detail = format!("@{username}");
    person.conversation_id = channel_id.map(str::to_string);
    person.avatar_key = Some(id.to_string());
    // What the direct card's Open opens.
    person.external_url = place.and_then(|(base, team)| compose::mattermost_direct_url(base, team, username));
    Some(person)
}

/// The server and team a direct conversation's address is built with, once
/// the connection has loaded the teams.
fn direct_place() -> Option<(String, String)> {
    let (base, _, _) = credentials()?;
    let team: String = direct_team(&base)?;
    Some((base, team))
}

/// Every channel the user is in, direct ones included.
async fn my_channels() -> Result<Value, Refusal> {
    let refusal = match people_json(
        reqwest::Method::GET,
        "api/v4/users/me/channels",
        &[("include_deleted", "false")],
        None,
    )
    .await
    {
        Err(refusal) if refusal.status == 404 => refusal,
        answered => return answered,
    };
    // Before 6.1 the list is per team, and any team answers with the direct
    // channels too.
    let teams: Value = people_json(reqwest::Method::GET, "api/v4/users/me/teams", &[], None).await?;
    let mut ids: Vec<&str> = teams
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|team| team.get("id").and_then(Value::as_str))
        .filter(|id| id.chars().all(|c| c.is_ascii_alphanumeric()))
        .collect();
    ids.sort_unstable();
    let Some(team) = ids.first() else { return Err(refusal) };
    people_json(reqwest::Method::GET, &format!("api/v4/users/me/teams/{team}/channels"), &[], None).await
}

/// The people most recently written with, newest first: the direct channels
/// that have had a post, each with the person on its other end
/// (`compose::mattermost_recents`).
pub async fn recent_people(limit: usize) -> Result<Vec<Recipient>, String> {
    let me: String = own_id().await.map_err(|r| r.text)?;
    let channels: Value = my_channels().await.map_err(|r| r.text)?;
    let list: Vec<compose::MattermostChannel> = channels
        .as_array()
        .into_iter()
        .flatten()
        .map(|channel| {
            let text = |key: &str| channel.get(key).and_then(Value::as_str).unwrap_or_default().to_string();
            compose::MattermostChannel {
                id: text("id"),
                name: text("name"),
                kind: text("type"),
                last_post_at: channel.get("last_post_at").and_then(Value::as_i64).unwrap_or(0),
            }
        })
        .collect();
    let recent: Vec<(String, String)> = compose::mattermost_recents(&list, &me, limit);
    if recent.is_empty() {
        return Ok(Vec::new());
    }

    let place: Option<(String, String)> = direct_place();
    let ids: Vec<&str> = recent.iter().map(|(user, _)| user.as_str()).collect();
    let users: Value = people_json(reqwest::Method::POST, "api/v4/users/ids", &[], Some(&json!(ids)))
        .await
        .map_err(|r| r.text)?;
    // By id, never by position: the server answers in an order of its own,
    // and a name on the wrong id is a message to the wrong person.
    let by_id: HashMap<&str, &Value> = users
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|person| Some((person.get("id")?.as_str()?, person)))
        .collect();
    Ok(recent
        .iter()
        .filter_map(|(user, channel)| {
            let person: &Value = by_id.get(user.as_str())?;
            if deleted(person) {
                return None;
            }
            recipient(person, Some(channel), place.as_ref().map(|(b, t)| (b.as_str(), t.as_str())))
        })
        .collect())
}

/// People whose name or handle answers to `term`, as the server ranks them.
/// Not the signed-in user, not a deactivated account, not a bot.
pub async fn search_people(term: String) -> Result<Vec<Recipient>, String> {
    let me: String = own_id().await.map_err(|r| r.text)?;
    let place: Option<(String, String)> = direct_place();
    let body: Value = json!({ "term": term, "allow_inactive": false, "limit": compose::SEARCH_LIMIT });
    let found: Value = people_json(reqwest::Method::POST, "api/v4/users/search", &[], Some(&body))
        .await
        .map_err(|r| r.text)?;
    Ok(found
        .as_array()
        .into_iter()
        .flatten()
        .filter(|person| {
            let id = person.get("id").and_then(Value::as_str).unwrap_or_default();
            let bot = person.get("is_bot").and_then(Value::as_bool).unwrap_or(false);
            id != me && !deleted(person) && !bot
        })
        .filter_map(|person| recipient(person, None, place.as_ref().map(|(b, t)| (b.as_str(), t.as_str()))))
        .collect())
}

/// The direct channel with somebody, made by the server if there was none
/// (the same call answers with the one that exists).
async fn direct_channel(user_id: &str) -> Result<String, String> {
    let me: String = own_id().await.map_err(|r| r.text)?;
    let channel: Value =
        people_json(reqwest::Method::POST, "api/v4/channels/direct", &[], Some(&json!([me, user_id])))
            .await
            .map_err(|r| r.text)?;
    let id: String = channel.get("id").and_then(Value::as_str).unwrap_or_default().to_string();
    if id.is_empty() {
        return Err("Unexpected response from server".to_string());
    }
    Ok(id)
}

/// Writes to a person rather than into a conversation: the channel is the one
/// they already share, or is made now.
pub async fn send_to(person: Recipient, message: String, attachments: Vec<String>) -> Result<(), String> {
    let channel: String = match person.conversation_id.filter(|id| !id.trim().is_empty()) {
        Some(known) => known,
        None => direct_channel(&person.id).await?,
    };
    send_reply(channel, message, attachments).await
}

/// Somebody's profile picture, as the server has it.
pub async fn avatar(user_id: String) -> Result<Vec<u8>, String> {
    // It goes into the address: nothing but what an id is made of.
    if user_id.is_empty() || !user_id.chars().all(|c| c.is_ascii_alphanumeric()) {
        return Err("No picture".to_string());
    }
    let Some((base, login, password)) = credentials() else {
        return Err("Mattermost is not configured".to_string());
    };
    let server = Server { base: &base, login: &login, password: &password };
    authorized_bytes(&format!("{base}/api/v4/users/{user_id}/image"), 4 * 1024 * 1024, &server)
        .await
        .map_err(|refused| refused.text(|| "No picture".to_string()))
}
