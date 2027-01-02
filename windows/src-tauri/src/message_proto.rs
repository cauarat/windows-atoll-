// The parts of the message clients that are pure functions.
//
// Split out deliberately. Everything here is decided by its inputs alone, so it
// is unit-tested against real frames — and these are the decisions that hurt
// when wrong: get Ato's filter backwards and the notch either stays silent or
// shows the whole company's conversations.
//
// Ported from AtoRules.swift, SignalRConnection.swift and
// MattermostClient.swift.

use std::time::Duration;

use serde_json::Value;

// ── Addresses ────────────────────────────────────────────────────────────────

/// Trims a server address the way someone actually pastes it and returns a base
/// with no trailing slash.
///
/// A missing scheme becomes https. An empty or host-less string returns None,
/// which callers report as "not configured" rather than as a failure.
pub fn normalized_base(raw: &str) -> Option<String> {
    // Order matters: trimming slashes first turns a bare "https://" into
    // "https:", which then looks scheme-less and becomes "https://https:".
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }

    let with_scheme = if trimmed.contains("://") {
        trimmed.to_string()
    } else {
        format!("https://{trimmed}")
    };

    // A host is what makes it an address; without one there is nothing to
    // connect to however well-formed the rest looks.
    url_host(&with_scheme)?;

    let cleaned = with_scheme.trim_end_matches('/').to_string();
    (!cleaned.is_empty()).then_some(cleaned)
}

/// Host of a URL, without pulling in a URL parser for one field.
fn url_host(url: &str) -> Option<String> {
    let after_scheme = url.split_once("://")?.1;
    let authority = after_scheme
        .split(['/', '?', '#'])
        .next()
        .unwrap_or_default();
    let host = authority.rsplit_once('@').map_or(authority, |(_, h)| h);
    let host = host.split(':').next().unwrap_or_default();
    (!host.is_empty()).then(|| host.to_string())
}

/// http(s) base to ws(s), for socket endpoints.
pub fn websocket_scheme(base: &str) -> String {
    if let Some(rest) = base.strip_prefix("https://") {
        format!("wss://{rest}")
    } else if let Some(rest) = base.strip_prefix("http://") {
        format!("ws://{rest}")
    } else {
        base.to_string()
    }
}

// ── Reconnect ────────────────────────────────────────────────────────────────

/// 1s doubling to 30s, with jitter.
///
/// The jitter is not decoration: when a network comes back both clients wake at
/// once, and without it they retry in lockstep forever.
pub fn backoff_delay(attempt: u32, jitter_source: u64) -> Duration {
    const FLOOR_MS: u64 = 1_000;
    const CEILING_MS: u64 = 30_000;

    let exponential = FLOOR_MS.saturating_mul(1u64 << attempt.min(5));
    let capped = exponential.min(CEILING_MS);
    let jitter = jitter_source % (capped / 4 + 1);
    Duration::from_millis(capped + jitter)
}

/// Jitter taken from the clock, so nothing needs a random-number dependency.
pub fn clock_jitter() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| u64::from(d.subsec_nanos()))
        .unwrap_or(0)
}

// ── Ato: addresses ───────────────────────────────────────────────────────────
//
// Fixed rather than typed in: Ato is one Actuar product, not a panel each
// customer hosts, and these are the hosts the novo.actuar.com console itself is
// built against. Same values as `AtoEndpoints` in AtoRules.swift.

/// Sign-in and token refresh.
pub const ATO_USER_SERVICE: &str = "https://userservice-api.prd.o.actuar.cloud";
/// The inbox: agents, conversations, messages, and the `SupportHub`.
pub const ATO_SUPPORT_SERVICE: &str = "https://supportservice-api.prd.o.actuar.cloud";
/// The console people actually open.
pub const ATO_APP: &str = "https://novo.actuar.com";
/// Where a file goes before a message can carry it: `FileUpload/Upload`
/// answers a `StorageObjectId`, and the message names it.
pub const ATO_STORAGE_SERVICE: &str = "https://storageservice-api.prd.o.actuar.cloud";
/// The `Chat` case of the console's storage folder enum.
pub const ATO_CHAT_UPLOAD_FOLDER: &str = "19";
/// The console refuses a file over 25 MB before uploading it; so does this.
pub const ATO_MAX_UPLOAD_BYTES: usize = 26_214_400;

/// The `StorageObjectId` an upload answered, or None when it answered none —
/// which the console treats as a failed upload.
pub fn ato_storage_object_id(body: &str) -> Option<String> {
    let value: Value = serde_json::from_str(body).ok()?;
    let id = value.get("StorageObjectId")?.as_str()?.trim();
    if id.is_empty() {
        None
    } else {
        Some(id.to_string())
    }
}
/// The page the sign-in requests come from, for `Origin`/`Referer`.
pub const ATO_ACCOUNTS: &str = "https://accounts.actuar.com";

/// `wss://…/SupportHub?access_token=…` — the console's own route, with the
/// token in the query because a WebSocket cannot carry headers.
pub fn ato_hub_url(token: &str) -> String {
    let host = ATO_SUPPORT_SERVICE.trim_start_matches("https://");
    format!("wss://{host}/SupportHub?access_token={}", percent_encode(token))
}

/// The console, opened on one conversation.
pub fn ato_conversation_link(conversation_id: Option<&str>) -> String {
    match conversation_id.filter(|id| !id.is_empty()) {
        Some(id) => format!("{ATO_APP}/support/workspace?conversation={}", percent_encode(id)),
        None => format!("{ATO_APP}/support/workspace"),
    }
}

/// Percent-encodes everything outside RFC 3986's unreserved set.
pub fn percent_encode(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    for byte in value.as_bytes() {
        let b = *byte;
        if b.is_ascii_alphanumeric() || b == b'-' || b == b'.' || b == b'_' || b == b'~' {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

// ── Ato: sign-in ─────────────────────────────────────────────────────────────

/// What `/Auth/Login` takes as `Password`: `md5(lowercased email + password)`,
/// hex — the panel's `encryptMd5`, computed before anything is sent. Not a
/// security measure on our side, only the format the server expects.
pub fn ato_password_digest(email: &str, password: &str) -> String {
    use md5::{Digest, Md5};
    let input = format!("{}{password}", ato_normalized_email(email));
    let digest = Md5::digest(input.as_bytes());
    digest.iter().map(|b| format!("{b:02x}")).collect()
}

/// Lowercased and trimmed, as the panel sends it.
pub fn ato_normalized_email(email: &str) -> String {
    email.trim().to_lowercase()
}

/// When a bearer token stops working, in seconds since the epoch, from its own
/// `exp` claim.
pub fn jwt_expiry_secs(token: &str) -> Option<i64> {
    let payload = token.split('.').nth(1)?;
    let bytes = base64_decode(payload)?;
    let claims: Value = serde_json::from_slice(&bytes).ok()?;
    claims.get("exp").and_then(|v| v.as_f64()).map(|v| v as i64)
}

/// Base64, of either alphabet and padded or not: a JWT's claims, and the sound
/// the WhatsApp page hands over. Two dozen lines rather than a crate.
pub fn base64_decode(text: &str) -> Option<Vec<u8>> {
    fn value(c: u8) -> Option<u32> {
        match c {
            b'A'..=b'Z' => Some(u32::from(c - b'A')),
            b'a'..=b'z' => Some(u32::from(c - b'a') + 26),
            b'0'..=b'9' => Some(u32::from(c - b'0') + 52),
            b'-' | b'+' => Some(62),
            b'_' | b'/' => Some(63),
            _ => None,
        }
    }
    let mut out = Vec::with_capacity(text.len() * 3 / 4);
    let mut buffer: u32 = 0;
    let mut bits = 0;
    for c in text.bytes().filter(|c| *c != b'=') {
        buffer = (buffer << 6) | value(c)?;
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push((buffer >> bits) as u8);
            buffer &= (1 << bits) - 1;
        }
    }
    Some(out)
}

// ── Ato: SignalR framing ─────────────────────────────────────────────────────

/// SignalR's JSON protocol ends every message with this byte, and one frame
/// can carry several.
pub const SIGNALR_SEPARATOR: char = '\u{1e}';
/// The handshake a client opens with.
pub const SIGNALR_HANDSHAKE: &str = "{\"protocol\":\"json\",\"version\":1}\u{1e}";
/// The ping a client must send: the server drops a connection it has not
/// heard from in 30 seconds.
pub const SIGNALR_PING: &str = "{\"type\":6}\u{1e}";

/// The JSON records in one frame.
pub fn signalr_records(frame: &str) -> Vec<&str> {
    frame
        .split(SIGNALR_SEPARATOR)
        .filter(|record| !record.trim().is_empty())
        .collect()
}

// ── Ato: who gets notified ───────────────────────────────────────────────────

/// Ato's enums arrive as numbers. Values read off the console's own
/// definitions (`It`, `St` in its bundle), not guessed.
pub const ATO_SENDER_CUSTOMER: i64 = 1;
pub const ATO_SENDER_AGENT: i64 = 2;
pub const ATO_STATUS_CLOSED: i64 = 4;
pub const ATO_STATUS_ARCHIVED: i64 = 5;

/// The fields of an `onConversationUpdated` argument that decide anything.
///
/// Not `onMessagePosted`: that only reaches connections that joined the
/// conversation. A listener that has joined nothing sees a customer write only
/// as this update, with the text in `lastMessagePreview` — and it is the event
/// the console itself rings its bell on.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct AtoUpdate {
    pub conversation_id: String,
    pub workspace_id: Option<String>,
    pub contact_id: Option<String>,
    pub status_type: Option<i64>,
    pub assigned_to_agent_id: Option<String>,
    pub queue_id: Option<String>,
    pub last_message_on_utc: Option<String>,
    pub last_message_preview: Option<String>,
    pub last_message_sender_type: Option<i64>,
    /// The customer's contact id, or — when an agent spoke last — that
    /// agent's `AgentId`, which is how your own reply is recognised.
    pub last_message_sender_id: Option<String>,
}

impl AtoUpdate {
    pub fn from_value(value: &Value) -> Option<AtoUpdate> {
        let text = |key: &str| {
            value
                .get(key)
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|v| !v.is_empty())
                .map(str::to_string)
        };
        Some(AtoUpdate {
            conversation_id: text("conversationId")?,
            workspace_id: text("workspaceId"),
            contact_id: text("contactId"),
            status_type: value.get("statusType").and_then(Value::as_i64),
            assigned_to_agent_id: text("assignedToAgentId"),
            queue_id: text("queueId"),
            last_message_on_utc: text("lastMessageOnUtc"),
            last_message_preview: text("lastMessagePreview"),
            last_message_sender_type: value.get("lastMessageSenderType").and_then(Value::as_i64),
            last_message_sender_id: text("lastMessageSenderId"),
        })
    }
}

/// One row of `GET /Agents/me`: who you are in one workspace.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct AtoMembership {
    pub agent_id: String,
    pub workspace_id: String,
    pub display_name: Option<String>,
    pub queue_ids: Vec<String>,
}

/// Reads `GET /Agents/me`. Rows missing either id are skipped rather than
/// failing the whole answer.
pub fn ato_memberships(body: &Value) -> Vec<AtoMembership> {
    body.as_array()
        .map(|rows| {
            rows.iter()
                .filter_map(|row| {
                    Some(AtoMembership {
                        agent_id: row.get("AgentId")?.as_str()?.to_string(),
                        workspace_id: row.get("WorkspaceId")?.as_str()?.to_string(),
                        display_name: row
                            .get("DisplayName")
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .filter(|v| !v.is_empty())
                            .map(str::to_string),
                        queue_ids: row
                            .get("QueueIds")
                            .and_then(Value::as_array)
                            .map(|ids| {
                                ids.iter().filter_map(Value::as_str).map(str::to_string).collect()
                            })
                            .unwrap_or_default(),
                    })
                })
                .collect()
        })
        .unwrap_or_default()
}

/// The lists the console's inbox splits conversations into — the ones a
/// person can choose to be told about. `key()` is what `settings.json` names
/// the switch by, and what the Mac's Defaults call it: never rename one.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum AtoInboxView {
    /// Minha caixa: assigned to you — and, here, the unassigned ones you have
    /// been answering.
    Mine,
    /// Pendentes: nobody's yet, waiting in a team you are in. Everyone in that
    /// team sees the same ones.
    Pending,
    /// Menções: a colleague named you in an internal note.
    Mentions,
    /// Reclame AQUI: the bell's complaint notices addressed to you.
    ReclameAqui,
    /// Acompanhando (under Mais visões): conversations you follow, whoever has
    /// them.
    Following,
}

impl AtoInboxView {
    /// What someone who never chose gets: what is theirs, not their team's.
    pub const DEFAULTS: [AtoInboxView; 2] = [AtoInboxView::Mine, AtoInboxView::Mentions];
}

pub type AtoViews = std::collections::HashSet<AtoInboxView>;

/// Whether an update is a customer's new message that belongs to you.
///
/// The hub streams the whole workspace — every conversation, every agent, and
/// the bot talking to customers before anyone is assigned. So, the rule the
/// console uses for its own alerts and the one ClickMassa used before it:
/// the customer spoke last, the conversation is open, and it is yours —
/// assigned to you, unassigned and waiting in one of your queues, unassigned
/// and one you have been answering (`engaged`, see `ato_engagement`), or one
/// you follow.
///
/// The answering way in is the one Ato's own rule lacks. Each time a customer
/// writes after a pause the bot triages them again, files the conversation
/// into whichever queue they pick and leaves it unassigned, so an agent can be
/// mid-conversation with someone who is, by Ato's books, nobody's. Being the
/// last agent who replied is what "yours" means then.
///
/// Which of those ways counts is the person's choice (`enabled`): the queue is
/// the team's, and a team of ten does not all want the bell for each other's
/// customers.
pub fn ato_should_notify(
    update: &AtoUpdate,
    memberships: &[AtoMembership],
    engaged: &std::collections::HashSet<String>,
    following: &std::collections::HashSet<String>,
    enabled: &AtoViews,
) -> bool {
    ato_views(update, memberships, engaged, following)
        .iter()
        .any(|view| enabled.contains(view))
}

/// The inbox lists a customer's new message lands in, as the console files
/// them (its `$filter` per view): empty when it is not a customer's message,
/// the conversation is over, or none of it is yours. Only the conversation
/// lists — a mention and a Reclame AQUI notice come on events of their own.
pub fn ato_views(
    update: &AtoUpdate,
    memberships: &[AtoMembership],
    engaged: &std::collections::HashSet<String>,
    following: &std::collections::HashSet<String>,
) -> AtoViews {
    let mut views = AtoViews::new();
    if update.last_message_sender_type != Some(ATO_SENDER_CUSTOMER) {
        return views;
    }
    if matches!(update.status_type, Some(ATO_STATUS_CLOSED) | Some(ATO_STATUS_ARCHIVED)) {
        return views;
    }
    // Without knowing who we are there is no "mine", and notifying on
    // everything would be worse than notifying on nothing.
    let Some(workspace) = update.workspace_id.as_deref() else { return views };
    let Some(membership) =
        memberships.iter().find(|m| m.workspace_id.eq_ignore_ascii_case(workspace))
    else {
        return views;
    };

    let key = update.conversation_id.to_lowercase();
    if following.contains(&key) {
        views.insert(AtoInboxView::Following);
    }
    if let Some(assigned) = update.assigned_to_agent_id.as_deref() {
        if assigned.eq_ignore_ascii_case(&membership.agent_id) {
            views.insert(AtoInboxView::Mine);
        }
        return views;
    }
    if let Some(queue) = update.queue_id.as_deref() {
        if membership.queue_ids.iter().any(|q| q.eq_ignore_ascii_case(queue)) {
            views.insert(AtoInboxView::Pending);
        }
    }
    if engaged.contains(&key) {
        views.insert(AtoInboxView::Mine);
    }
    views
}

// ── Mentions, the bell, and what you follow ──────────────────────────────────

/// The `onMentionCreated` argument: a colleague named you in an internal note.
/// Reaches every agent in the workspace — the console rings its bell only when
/// `mentionedAgentId` is its own, and so does this. Every field is optional:
/// the shape is read off what the console uses, not captured.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct AtoMention {
    pub conversation_id: Option<String>,
    pub workspace_id: Option<String>,
    pub mentioned_agent_id: Option<String>,
    pub message_id: Option<String>,
    pub message_mention_id: Option<String>,
}

fn ato_text(value: &Value, key: &str) -> Option<String> {
    value
        .get(key)
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|v| !v.is_empty())
        .map(str::to_string)
}

impl AtoMention {
    pub fn from_value(value: &Value) -> AtoMention {
        AtoMention {
            conversation_id: ato_text(value, "conversationId"),
            workspace_id: ato_text(value, "workspaceId"),
            mentioned_agent_id: ato_text(value, "mentionedAgentId"),
            message_id: ato_text(value, "messageId"),
            message_mention_id: ato_text(value, "messageMentionId"),
        }
    }
}

/// Whether a mention names you — in the workspace it was made in, when it
/// says which.
pub fn ato_mention_is_for_me(mention: &AtoMention, memberships: &[AtoMembership]) -> bool {
    let (Some(agent), Some(_)) = (&mention.mentioned_agent_id, &mention.conversation_id) else {
        return false;
    };
    memberships.iter().any(|m| {
        m.agent_id.eq_ignore_ascii_case(agent)
            && mention.workspace_id.as_deref().is_none_or(|w| w.eq_ignore_ascii_case(&m.workspace_id))
    })
}

/// The note a mention was made in, off `OData/MessageMentions?$expand=Message`.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct AtoMentionRow {
    pub message_mention_id: Option<String>,
    pub message_id: Option<String>,
    pub body: Option<String>,
    pub sender_id: Option<String>,
    pub contact_id: Option<String>,
}

/// The first row of an OData page of mentions.
pub fn ato_first_mention(page: &Value) -> Option<AtoMentionRow> {
    let row = page.pointer("/value/0")?;
    Some(AtoMentionRow {
        message_mention_id: ato_text(row, "MessageMentionId"),
        message_id: ato_text(row, "MessageId"),
        body: row.get("Message").and_then(|m| ato_text(m, "Body")),
        sender_id: row.get("Message").and_then(|m| ato_text(m, "SenderId")),
        contact_id: row.get("Conversation").and_then(|c| ato_text(c, "ContactId")),
    })
}

/// One card per mention, stable across a repeat of the event.
pub fn ato_mention_message_id(mention: &AtoMention, row: Option<&AtoMentionRow>) -> String {
    let id = mention
        .message_mention_id
        .clone()
        .or_else(|| row.and_then(|r| r.message_mention_id.clone()))
        .or_else(|| mention.message_id.clone())
        .or_else(|| row.and_then(|r| r.message_id.clone()))
        .or_else(|| mention.conversation_id.clone())
        .unwrap_or_default();
    format!("ato-mention:{}", id.to_lowercase())
}

/// The console's query for the newest mention of you in one conversation,
/// with the note it was made in.
pub fn ato_mention_url(agent_id: &str, conversation_id: &str) -> String {
    format!(
        "{ATO_SUPPORT_SERVICE}/OData/MessageMentions?$filter={}&$orderby={}&$top=1&$expand={}",
        percent_encode(&format!(
            "MentionedAgentId eq {agent_id} and ConversationId eq {conversation_id}"
        )),
        percent_encode("AddedOnUtc desc"),
        percent_encode("Message($select=Body,SenderId),Conversation($select=ContactId)"),
    )
}

/// The `onNotificationCreated` / `onNotificationUpdated` argument: one entry
/// of an agent's own bell.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct AtoBellEntry {
    pub notification_id: Option<String>,
    pub workspace_id: Option<String>,
    pub agent_id: Option<String>,
    pub kind: Option<i64>,
    pub conversation_id: Option<String>,
    pub details_json: Option<String>,
    pub last_event_on_utc: Option<String>,
}

impl AtoBellEntry {
    pub fn from_value(value: &Value) -> AtoBellEntry {
        AtoBellEntry {
            notification_id: ato_text(value, "notificationId"),
            workspace_id: ato_text(value, "workspaceId"),
            agent_id: ato_text(value, "agentId"),
            kind: value.get("type").and_then(Value::as_i64),
            conversation_id: ato_text(value, "conversationId"),
            details_json: ato_text(value, "detailsJson"),
            last_event_on_utc: ato_text(value, "lastEventOnUtc"),
        }
    }
}

/// The console's `NotificationType`s for a complaint, the ones its own alert
/// rings for. 22 (nobody can take a case) is an admin's problem and 18
/// (backlog import) is history, so neither is here.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AtoComplaintKind {
    New = 17,
    ReturnedToTriage = 19,
    DeadlineAtRisk = 20,
    DeadlineLate = 21,
    ConsumerReplied = 23,
}

impl AtoComplaintKind {
    pub fn from_type(kind: i64) -> Option<AtoComplaintKind> {
        match kind {
            17 => Some(AtoComplaintKind::New),
            19 => Some(AtoComplaintKind::ReturnedToTriage),
            20 => Some(AtoComplaintKind::DeadlineAtRisk),
            21 => Some(AtoComplaintKind::DeadlineLate),
            23 => Some(AtoComplaintKind::ConsumerReplied),
            _ => None,
        }
    }

    /// The console's own words, as the catalogue key — translated where drawn.
    pub fn sentence(self) -> &'static str {
        match self {
            AtoComplaintKind::New => "New complaint on Reclame AQUI",
            AtoComplaintKind::ReturnedToTriage => "A Reclame AQUI case went back to triage",
            AtoComplaintKind::DeadlineAtRisk => "A Reclame AQUI case's deadline is about to be missed",
            AtoComplaintKind::DeadlineLate => "A Reclame AQUI case missed a deadline",
            AtoComplaintKind::ConsumerReplied => "Consumer's rejoinder on a Reclame AQUI case",
        }
    }
}

/// A Reclame AQUI notice off the bell, ready to word.
#[derive(Debug, Clone, PartialEq)]
pub struct AtoComplaintNotice {
    pub kind: AtoComplaintKind,
    pub conversation_id: String,
    /// The case's number on Reclame AQUI itself, when the notice says.
    pub external_id: Option<String>,
}

/// The complaint notice in a bell entry addressed to you, or None — for
/// someone else's bell, any other kind of entry, or one that names no
/// conversation to open.
pub fn ato_complaint_notice(entry: &AtoBellEntry, memberships: &[AtoMembership]) -> Option<AtoComplaintNotice> {
    let kind = entry.kind.and_then(AtoComplaintKind::from_type)?;
    let agent = entry.agent_id.as_deref()?;
    let conversation_id = entry.conversation_id.clone()?;
    let mine = memberships.iter().any(|m| {
        m.agent_id.eq_ignore_ascii_case(agent)
            && entry.workspace_id.as_deref().is_none_or(|w| w.eq_ignore_ascii_case(&m.workspace_id))
    });
    if !mine {
        return None;
    }
    Some(AtoComplaintNotice {
        kind,
        conversation_id,
        external_id: ato_external_id(entry.details_json.as_deref()),
    })
}

/// `detailsJson.externalId` — the case's number on Reclame AQUI, which the
/// console shows as "RA 12345". A number or a string, as it comes.
pub fn ato_external_id(details: Option<&str>) -> Option<String> {
    let object: Value = serde_json::from_str(details?).ok()?;
    let value = object.get("externalId").or_else(|| object.get("ExternalId"))?;
    match value {
        Value::String(text) => Some(text.trim().to_string()).filter(|t| !t.is_empty()),
        Value::Number(number) => Some(number.to_string()),
        _ => None,
    }
}

/// One id per bell event: an entry the hub sends again unchanged keeps it, and
/// a new event on the same entry gets its own.
pub fn ato_complaint_message_id(entry: &AtoBellEntry) -> String {
    let id = entry
        .notification_id
        .clone()
        .or_else(|| entry.conversation_id.clone())
        .unwrap_or_default();
    format!(
        "ato-ra:{}:{}:{}",
        id,
        entry.kind.unwrap_or(0),
        entry.last_event_on_utc.clone().unwrap_or_default()
    )
}

/// An `onConversationFollowersChanged` argument read: the conversation, by
/// lowercased id, and whether you are among its followers now — the event
/// lists them all, not the change.
pub fn ato_follows(change: &Value, memberships: &[AtoMembership]) -> Option<(String, bool)> {
    let conversation = ato_text(change, "conversationId")?.to_lowercase();
    let follows = change
        .get("followers")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|f| f.get("agentId").and_then(Value::as_str))
        .any(|agent| memberships.iter().any(|m| m.agent_id.eq_ignore_ascii_case(agent)));
    Some((conversation, follows))
}

/// The console's own query for the open conversations you follow in one
/// workspace — its "Acompanhando" view, ids only.
pub fn ato_following_url(workspace_id: &str, agent_id: &str) -> String {
    format!(
        "{ATO_SUPPORT_SERVICE}/OData/Conversations?$filter={}&$select=ConversationId&$top=500",
        percent_encode(&format!(
            "WorkspaceId eq {workspace_id} and StatusType ne 'Closed' and StatusType ne 'Archived' \
             and AgentStates/any(s: s/AgentId eq {agent_id} and s/FollowingSinceUtc ne null)"
        )),
    )
}

/// What an update says about whether you are answering this conversation.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AtoEngagement {
    /// You just replied: it is yours until someone else takes it.
    Engage,
    /// A colleague took it, or it is over.
    Release,
    /// Nothing either way.
    Keep,
}

/// Read off every update — your own reply arrives as one whose last sender is
/// an agent with your id.
pub fn ato_engagement(update: &AtoUpdate, memberships: &[AtoMembership]) -> AtoEngagement {
    let Some(workspace) = update.workspace_id.as_deref() else { return AtoEngagement::Keep };
    let Some(membership) =
        memberships.iter().find(|m| m.workspace_id.eq_ignore_ascii_case(workspace))
    else {
        return AtoEngagement::Keep;
    };
    if matches!(update.status_type, Some(ATO_STATUS_CLOSED) | Some(ATO_STATUS_ARCHIVED)) {
        return AtoEngagement::Release;
    }
    if let Some(assigned) = update.assigned_to_agent_id.as_deref() {
        if !assigned.eq_ignore_ascii_case(&membership.agent_id) {
            return AtoEngagement::Release;
        }
    }
    if update.last_message_sender_type == Some(ATO_SENDER_AGENT)
        && update
            .last_message_sender_id
            .as_deref()
            .is_some_and(|id| id.eq_ignore_ascii_case(&membership.agent_id))
    {
        return AtoEngagement::Engage;
    }
    AtoEngagement::Keep
}

/// Whether an update says what was waiting here for a conversation is done
/// with: the customer has been answered — by you from the console, or by a
/// colleague — or the conversation was closed or archived. The console shows
/// the same by taking it out of Pendentes and unbolding it in Minha caixa.
///
/// Not the bot, the AI or the system speaking: an out-of-hours auto-reply
/// leaves the customer waiting for a person exactly as before. And not a
/// reassignment on its own: a followed conversation is still followed when a
/// colleague takes it, and its message is still unanswered.
/// `AtoRules.settles` on the Mac.
pub fn ato_settles(update: &AtoUpdate) -> bool {
    matches!(update.status_type, Some(ATO_STATUS_CLOSED) | Some(ATO_STATUS_ARCHIVED))
        || update.last_message_sender_type == Some(ATO_SENDER_AGENT)
}

/// The console's query for when you last read each of these conversations —
/// its `ConversationAgentStates`, one row per agent per conversation, the
/// entity its "unread" chip filters on. None when there is nothing to ask.
/// Every agent id you have, one per workspace: a message does not say which
/// workspace it came from. `AtoRules.readStateQuery` on the Mac.
pub fn ato_read_states_url(agent_ids: &[String], conversation_ids: &[String]) -> Option<String> {
    if agent_ids.is_empty() || conversation_ids.is_empty() {
        return None;
    }
    let agents = agent_ids.iter().map(|id| format!("AgentId eq {id}")).collect::<Vec<_>>().join(" or ");
    let conversations = conversation_ids
        .iter()
        .map(|id| format!("ConversationId eq {id}"))
        .collect::<Vec<_>>()
        .join(" or ");
    Some(format!(
        "{ATO_SUPPORT_SERVICE}/OData/ConversationAgentStates?$filter={}&$select=ConversationId,LastReadOnUtc&$top=100",
        percent_encode(&format!("({agents}) and ({conversations}) and LastReadOnUtc ne null")),
    ))
}

/// Every row of a page of agent states that says when: lowercased
/// conversation id and the time as the service wrote it. A row without a
/// time is a conversation never opened and is left out. Several rows for one
/// conversation — one per workspace you are an agent in — all come back; the
/// caller, which can read the dates, keeps the latest.
/// `AtoRules.readStates(inPage:)` on the Mac.
pub fn ato_read_states(page: &Value) -> Vec<(String, String)> {
    page.get("value")
        .and_then(Value::as_array)
        .map(|rows| {
            rows.iter()
                .filter_map(|row| {
                    let id = row.get("ConversationId")?.as_str()?.trim().to_lowercase();
                    let read = row.get("LastReadOnUtc")?.as_str()?.trim().to_string();
                    (!id.is_empty() && !read.is_empty()).then_some((id, read))
                })
                .collect()
        })
        .unwrap_or_default()
}

/// Whether it is worth asking Ato who answered this conversation last.
///
/// Your reply is seen on the hub only while Notchy is running; one sent before
/// it started, or from the console elsewhere, would leave the customer's answer
/// looking like nobody's. So for exactly the case the other rules cannot settle
/// — a customer, an open conversation in your workspace, nobody assigned, not
/// your queue, not already known either way — the client looks once.
///
/// Only worth it while Minha caixa is chosen: the answer can only make a
/// conversation yours, and yours is not wanted then.
pub fn ato_needs_answerer_lookup(
    update: &AtoUpdate,
    memberships: &[AtoMembership],
    engaged: &std::collections::HashSet<String>,
    checked: &std::collections::HashSet<String>,
    mine_enabled: bool,
) -> bool {
    if !mine_enabled
        || update.last_message_sender_type != Some(ATO_SENDER_CUSTOMER)
        || update.assigned_to_agent_id.is_some()
        || matches!(update.status_type, Some(ATO_STATUS_CLOSED) | Some(ATO_STATUS_ARCHIVED))
    {
        return false;
    }
    let Some(workspace) = update.workspace_id.as_deref() else { return false };
    let Some(membership) =
        memberships.iter().find(|m| m.workspace_id.eq_ignore_ascii_case(workspace))
    else {
        return false;
    };
    if let Some(queue) = update.queue_id.as_deref() {
        if membership.queue_ids.iter().any(|q| q.eq_ignore_ascii_case(queue)) {
            return false;
        }
    }
    let key = update.conversation_id.to_lowercase();
    !engaged.contains(&key) && !checked.contains(&key)
}

/// How long an answered conversation stays yours without another reply, in
/// seconds: a week covers a customer who comes back days later.
pub const ATO_ENGAGEMENT_LIFETIME_SECS: i64 = 7 * 24 * 3600;

/// One id per customer message, stable across the repeats: the hub sends an
/// update for every change to a conversation, and several carry the same last
/// message. Its time is what tells a new one from a repeat.
pub fn ato_message_id(update: &AtoUpdate) -> String {
    format!(
        "ato:{}:{}",
        update.conversation_id,
        update.last_message_on_utc.as_deref().unwrap_or("")
    )
}

/// WhatsApp push names arrive as Ato stores them: `~cato`. The tilde is
/// WhatsApp saying "not in your contacts", which is noise on a card.
pub fn ato_display_name(raw: Option<&str>) -> Option<String> {
    let name = raw?.trim().trim_start_matches('~').trim();
    (!name.is_empty()).then(|| name.to_string())
}

// ── Ato: voice messages ──────────────────────────────────────────────────────
//
// The twin of the voice-message half of `AtoRules.swift`. The hub previews a
// file-only message as a bracketed word (`[anexo]`), so the client asks for
// the message itself the way the console's thread does, and an audio file on
// it becomes this. Field names, the transcription enum and the routes come
// from the novo.actuar.com bundle.

/// A voice message on a card: enough to fetch it, say how long it is, and
/// show what was said once Ato has transcribed it.
#[derive(serde::Serialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AtoAudio {
    /// `MessageAttachmentId` — what `onMessageTranscribed` names.
    pub attachment_id: String,
    /// What the storage service is asked for to get the file itself.
    pub storage_file_id: String,
    pub file_name: String,
    pub content_type: String,
    pub duration_seconds: Option<f64>,
    /// "none", "pending", "ready", "failed" or "skipped".
    pub transcript_status: &'static str,
    /// Set only when the status is "ready".
    pub transcript: Option<String>,
}

impl AtoAudio {
    pub fn is_pending(&self) -> bool {
        self.transcript_status == "pending"
    }
}

/// Whether a preview stands in for a file rather than saying anything: none
/// at all, one short bracketed word such as `[anexo]`, or — since the end of
/// November 2026 — that word with the file's name after it
/// (`[anexo] 5511… - 2026-11-30 16-14.mp3`). A preview with words in it is
/// the words, even one that opens on a tag like `[urgente]`.
pub fn ato_is_attachment_preview(preview: Option<&str>) -> bool {
    let text = preview.unwrap_or("").trim();
    if text.is_empty() {
        return true;
    }
    let Some(inner) = text.strip_prefix('[') else {
        return false;
    };
    let Some(close) = inner.find(']') else {
        return false;
    };
    let tag = &inner[..close];
    if tag.is_empty() || tag.chars().count() > 30 || tag.contains('[') || tag.contains('\n') {
        return false;
    }
    let rest = inner[close + 1..].trim();
    // `[anexo]` is Ato's own word for a file, whatever follows it — a name
    // with no extension included. Another tag needs a file's name after it.
    rest.is_empty() || tag.to_lowercase() == "anexo" || ato_looks_like_file_name(rest)
}

/// One line ending in a short extension with a letter in it: `.mp3`,
/// `.jpeg`, `.m4a` — not the full stop ending a sentence, nor `2.0`.
fn ato_looks_like_file_name(text: &str) -> bool {
    if text.contains('\n') {
        return false;
    }
    let Some((stem, ext)) = text.rsplit_once('.') else {
        return false;
    };
    !stem.is_empty()
        && (1..=5).contains(&ext.chars().count())
        && ext.chars().all(|c| c.is_ascii_alphanumeric())
        && ext.chars().any(|c| c.is_ascii_alphabetic())
}

/// The file's name in a preview such as `[anexo] nota.mp3`, when it says one.
/// `AtoRules.previewedFileName` on the Mac.
pub fn ato_previewed_file_name(preview: Option<&str>) -> Option<&str> {
    if !ato_is_attachment_preview(preview) {
        return None;
    }
    let name = preview?.split_once(']')?.1.trim();
    (!name.is_empty()).then_some(name)
}

/// What the customer wrote, or None when the preview only stands in for a
/// file: `[anexo]` is Ato saying one came, not the customer saying it.
/// `AtoRules.words` on the Mac.
pub fn ato_words(preview: Option<&str>) -> Option<String> {
    if ato_is_attachment_preview(preview) {
        return None;
    }
    preview.map(|text| text.trim().to_string())
}

/// Whether a preview is of a voice message, by the name of its file — known
/// before the file itself is. `AtoRules.previewsVoice` on the Mac.
pub fn ato_previews_voice(preview: Option<&str>) -> bool {
    ato_previewed_file_name(preview).is_some_and(|name| ato_is_audio(None, Some(name)))
}

/// The last few things the customer said in a conversation, with their files
/// — the console's thread query, narrowed. A few rather than one: by the time
/// Ato is asked, the message announced may no longer be the newest.
pub fn ato_latest_customer_message_url(conversation_id: &str) -> String {
    format!(
        "{ATO_SUPPORT_SERVICE}/OData/Messages?$filter={}&$orderby={}&$top=5&$expand=Attachments",
        percent_encode(&format!(
            "ConversationId eq {conversation_id} and SenderType eq 'Customer'"
        )),
        percent_encode("AddedOnUtc desc"),
    )
}

/// When to ask again about a file Ato could not say anything about yet — the
/// request failed, or the message was announced before its file was attached —
/// in seconds from one attempt to the next. `AtoRules.fileLookupDelays`.
pub const ATO_FILE_LOOKUP_DELAYS: [u64; 5] = [2, 5, 15, 30, 60];
/// From this attempt on the lookup counts as `settled`: 22 seconds in.
pub const ATO_FILE_LOOKUP_SETTLES: usize = 2;

fn ato_rows(page: &Value) -> impl Iterator<Item = &Value> {
    page.get("value").and_then(Value::as_array).into_iter().flatten()
}

fn ato_attachments(row: &Value) -> impl Iterator<Item = &Value> {
    row.get("Attachments").and_then(Value::as_array).into_iter().flatten()
}

/// The message the update announced, among the last few, as a page of its own
/// — or None when it is not there yet. `AtoRules.announcedRow` on the Mac,
/// held to the same answers by `tests/fixtures/ato-announced-row.json`.
///
/// Every announced message is looked up, whatever its preview says. It is the
/// row added at the moment the update says the message was, within five
/// seconds, so a text message never wears the PDF the customer sent an hour
/// before, and each of two voice messages in a row gets its own audio.
///
/// A preview that stands in for a file asks for a row with files on it, and
/// trusts the file name in the preview over the clock, up to two minutes.
/// `settled` is for a lookup made well after the announcement: the message is
/// certainly there by then, so the newest one with a file is it, however late
/// its clock says it came. Never one from before the announcement: that file
/// belongs to an earlier message.
pub fn ato_announced_row(
    page: &Value,
    preview: Option<&str>,
    announced: Option<&str>,
    settled: bool,
) -> Option<Value> {
    let announced = announced.and_then(iso8601_millis);
    let added = |row: &Value| row.get("AddedOnUtc").and_then(Value::as_str).and_then(iso8601_millis);
    let apart = |row: &Value| match (announced, added(row)) {
        (Some(announced), Some(added)) => (added - announced).abs(),
        _ => i64::MAX,
    };
    let nearest = |rows: &[&Value], within: i64| {
        rows.iter().copied().min_by_key(|row| apart(row)).filter(|row| apart(row) <= within).cloned()
    };
    let one = |row: Value| serde_json::json!({ "value": [row] });

    let rows: Vec<&Value> = ato_rows(page).collect();
    if !ato_is_attachment_preview(preview) {
        return nearest(&rows, 5_000).map(one);
    }
    let filed: Vec<&Value> = rows
        .into_iter()
        .filter(|row| ato_attachments(row).next().is_some())
        .filter(|row| match (announced, added(row)) {
            (Some(announced), Some(added)) => added - announced >= -120_000,
            _ => true,
        })
        .collect();
    if let Some(name) = ato_previewed_file_name(preview) {
        let named: Vec<&Value> = filed
            .iter()
            .copied()
            .filter(|row| {
                ato_attachments(row).any(|file| file.get("FileName").and_then(Value::as_str) == Some(name))
            })
            .collect();
        if let Some(row) = nearest(&named, if settled { i64::MAX } else { 120_000 }) {
            return Some(one(row));
        }
    }
    nearest(&filed, 5_000).or_else(|| filed.first().filter(|_| settled).map(|row| (*row).clone())).map(one)
}

/// The voice note with this attachment id, wherever it is among the last few
/// messages — what a transcript asked about later is found by.
pub fn ato_voice_note_by_id(page: &Value, attachment_id: &str) -> Option<AtoAudio> {
    ato_rows(page)
        .filter_map(|row| ato_voice_note(&serde_json::json!({ "value": [row] })))
        .find(|note| note.attachment_id.eq_ignore_ascii_case(attachment_id))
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
pub fn iso8601_millis(text: &str) -> Option<i64> {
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

/// Extensions WhatsApp, phones and browsers record voice in, for a file whose
/// content type did not come through. `InboxAudio.audioExtensions`.
const AUDIO_EXTENSIONS: [&str; 11] =
    ["ogg", "oga", "opus", "mp3", "m4a", "aac", "wav", "amr", "weba", "caf", "flac"];

/// Whether a file is a voice message or other audio — the one rule every
/// source uses, so a file that plays on an Ato card plays on a Mattermost one
/// too. `InboxAudio.isAudio` on the Mac.
pub fn is_audio(content_type: Option<&str>, file_name: Option<&str>) -> bool {
    let kind = content_type.unwrap_or("").to_lowercase();
    if kind.starts_with("audio/") {
        return true;
    }
    // A WhatsApp voice note has been seen as `video/ogg`, and some gateways
    // send everything as octet-stream: the name decides then.
    if !kind.is_empty() && !kind.ends_with("/ogg") && kind != "application/octet-stream" {
        return false;
    }
    let ext = file_name
        .and_then(|name| name.rsplit_once('.').map(|(_, ext)| ext.to_lowercase()))
        .unwrap_or_default();
    AUDIO_EXTENSIONS.contains(&ext.as_str())
}

/// `is_audio`, the rule every source shares — `AtoRules.isAudio`.
pub fn ato_is_audio(content_type: Option<&str>, file_name: Option<&str>) -> bool {
    is_audio(content_type, file_name)
}

/// `TranscriptionStatusType`: OData spells it out, the hub sends the number.
/// None 0, Pending 1, Completed 2, Failed 3, Skipped 4 — the console's table.
/// Returns the card's status, and the text only once it is `Completed` and
/// has words in it — the console's rule.
pub fn ato_transcript(status: Option<&Value>, text: Option<&str>) -> (&'static str, Option<String>) {
    let code = match status {
        Some(Value::Number(n)) => n.as_i64().unwrap_or(0),
        Some(Value::String(name)) => match name.to_lowercase().as_str() {
            "pending" => 1,
            "completed" => 2,
            "failed" => 3,
            "skipped" => 4,
            _ => 0,
        },
        _ => 0,
    };
    match code {
        1 => ("pending", None),
        3 => ("failed", None),
        4 => ("skipped", None),
        2 => {
            let words = text.unwrap_or("").trim();
            if words.is_empty() {
                ("none", None)
            } else {
                ("ready", Some(words.to_string()))
            }
        }
        _ => ("none", None),
    }
}

/// The first audio file on the first message of an OData page, or None when
/// it carries none.
pub fn ato_voice_note(page: &Value) -> Option<AtoAudio> {
    let files = page.pointer("/value/0/Attachments")?.as_array()?;
    files.iter().find_map(|file| {
        let text = |key: &str| file.get(key).and_then(Value::as_str);
        if !ato_is_audio(text("ContentType"), text("FileName")) {
            return None;
        }
        let storage = text("StorageFileId").filter(|id| !id.is_empty())?;
        let (status, transcript) =
            ato_transcript(file.get("TranscriptionStatusType"), text("TranscriptText"));
        Some(AtoAudio {
            attachment_id: text("MessageAttachmentId").unwrap_or(storage).to_string(),
            storage_file_id: storage.to_string(),
            file_name: text("FileName").unwrap_or("").to_string(),
            content_type: text("ContentType").unwrap_or("").to_string(),
            duration_seconds: file.get("DurationSeconds").and_then(Value::as_f64).filter(|s| *s > 0.0),
            transcript_status: status,
            transcript,
        })
    })
}

/// The first photo on the first message of an OData page, or None when it
/// carries none — or when it carries a voice message, which is what the card
/// plays then. `AtoRules.photo(in:caption:)` on the Mac.
///
/// Ato says how large the file is but not the picture, and keeps no smaller
/// copy of it: the size stays zero until the photo is here and the card has
/// measured it, and what the card fetches is the file itself. `caption` is
/// what the customer wrote with it.
pub fn ato_photo(page: &Value, caption: Option<&str>) -> Option<MessagePhoto> {
    if ato_voice_note(page).is_some() {
        return None;
    }
    let photos: Vec<&Value> = page
        .pointer("/value/0/Attachments")?
        .as_array()?
        .iter()
        .filter(|file| {
            let text = |key: &str| file.get(key).and_then(Value::as_str);
            text("StorageFileId").is_some_and(|id| !id.is_empty())
                && is_photo_type(text("ContentType"), text("FileName"))
        })
        .collect();
    let first: &Value = photos.first()?;
    let text = |key: &str| first.get(key).and_then(Value::as_str);
    Some(MessagePhoto {
        file_id: text("StorageFileId")?.to_string(),
        name: text("FileName").unwrap_or("").to_string(),
        mime_type: bare_type(text("ContentType")),
        pixel_width: 0,
        pixel_height: 0,
        has_preview: false,
        byte_count: first.get("SizeBytes").and_then(Value::as_u64).unwrap_or(0),
        mini_preview: None,
        caption: caption.filter(|words| !words.is_empty()).map(str::to_string),
        more: (photos.len() - 1) as u32,
        remote_url: None,
    })
}

/// Every file on the first message of an OData page, the voice note included
/// — what Copy hands on. One with no storage id cannot be fetched and is left
/// out. `AtoRules.files(in:)` on the Mac.
pub fn ato_files(page: &Value) -> Vec<MessageFile> {
    let Some(files) = page.pointer("/value/0/Attachments").and_then(Value::as_array) else {
        return Vec::new();
    };
    files
        .iter()
        .filter_map(|file| {
            let text = |key: &str| file.get(key).and_then(Value::as_str);
            let storage = text("StorageFileId").filter(|id| !id.is_empty())?;
            Some(MessageFile {
                file_id: storage.to_string(),
                name: text("FileName").unwrap_or("").to_string(),
                mime_type: text("ContentType").unwrap_or("").to_string(),
                byte_count: file.get("SizeBytes").and_then(Value::as_u64).unwrap_or(0),
            })
        })
        .collect()
}

/// A voice note with an `onMessageTranscribed` event applied, or None when
/// the event is about some other file.
pub fn ato_apply_transcribed(event: &Value, audio: &AtoAudio) -> Option<AtoAudio> {
    let attachment = event.get("messageAttachmentId").and_then(Value::as_str)?;
    if !attachment.eq_ignore_ascii_case(&audio.attachment_id) {
        return None;
    }
    let (status, transcript) = ato_transcript(
        event.get("transcriptionStatusType"),
        event.get("transcriptText").and_then(Value::as_str),
    );
    let mut updated = audio.clone();
    updated.transcript_status = status;
    updated.transcript = transcript;
    if let Some(seconds) = event.get("durationSeconds").and_then(Value::as_f64).filter(|s| *s > 0.0) {
        updated.duration_seconds = Some(seconds);
    }
    Some(updated)
}

/// `StorageObject/GetObject` for one file. Both are required: without the
/// tenant it answers 400.
pub fn ato_storage_object_url(storage_file_id: &str, tenant_id: &str) -> String {
    format!(
        "{ATO_STORAGE_SERVICE}/StorageObject/GetObject?id={}&tenantId={}",
        percent_encode(storage_file_id),
        percent_encode(tenant_id),
    )
}

/// Where `GetObject` says the file can be downloaded from — a web address,
/// nothing else.
pub fn ato_object_url(body: &Value) -> Option<String> {
    let url = body.get("Url")?.as_str()?.trim();
    let lower = url.to_lowercase();
    (lower.starts_with("https://") || lower.starts_with("http://")).then(|| url.to_string())
}

/// The tenant on a sign-in answer or on `UserProfile/GetByAuthPersonAsync` —
/// the token itself does not carry it.
pub fn ato_tenant_id(body: &Value) -> Option<String> {
    let tenant = body.get("TenantId")?.as_str()?.trim();
    (!tenant.is_empty()).then(|| tenant.to_string())
}

// ── A file that came with a message ─────────────────────────────────────────

/// A file that came with a message — a PDF, a spreadsheet, a photo, a voice
/// note: enough to fetch it and hand it on under the name it was sent with.
/// The twin of `InboxFile.swift`. Comes back from the island whole when it
/// is copied, which is why it deserializes too.
#[derive(serde::Serialize, serde::Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct MessageFile {
    /// What the service is asked for to get the file: a Mattermost file id,
    /// an Ato storage file id.
    pub file_id: String,
    /// As the sender's machine named it. Possibly empty, possibly a path.
    pub name: String,
    #[serde(default)]
    pub mime_type: String,
    /// As the service measured it; zero when it did not say.
    #[serde(default)]
    pub byte_count: u64,
}

/// Every file on a post (`metadata.files`, or what `/files/{id}/info`
/// answered), photos included, in the order the post lists them — what Copy
/// hands on. One whose id could not go in an API path is left out.
/// `InboxFile.mattermost(files:)` on the Mac.
pub fn mattermost_files(files: &[Value]) -> Vec<MessageFile> {
    files
        .iter()
        .filter_map(|file| {
            let text = |key: &str| file.get(key).and_then(Value::as_str);
            let id = text("id").filter(|id| is_mattermost_id(id))?;
            Some(MessageFile {
                file_id: id.to_string(),
                name: text("name").unwrap_or("").to_string(),
                mime_type: text("mime_type").unwrap_or("").to_string(),
                byte_count: file.get("size").and_then(Value::as_u64).unwrap_or(0),
            })
        })
        .collect()
}

// ── A photo on the card ─────────────────────────────────────────────────────

/// A photo on a message card: enough to lay it out before it has arrived,
/// fetch it, and open it whole — the twin of `InboxPhoto.swift`.
#[derive(serde::Serialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct MessagePhoto {
    /// What the preview and the original are fetched by.
    pub file_id: String,
    pub name: String,
    pub mime_type: String,
    /// As the server measured them; zero when it did not say. Known before a
    /// byte of the photo is here, which is what lets the card be the right
    /// height from the moment it opens. Ato never says: the card measures its
    /// photos once they arrive (`inboxPhoto.ts`).
    pub pixel_width: u32,
    pub pixel_height: u32,
    /// Whether the server keeps a smaller copy for showing.
    pub has_preview: bool,
    pub byte_count: u64,
    /// A tiny JPEG, base64, drawn blurred while the photo is on its way. Kept
    /// as the server sent it — the card makes a data URL of it — and dropped
    /// if it is anything but base64.
    pub mini_preview: Option<String>,
    /// What was written with it; None when the photo came alone.
    pub caption: Option<String>,
    /// Other photos on the same post.
    pub more: u32,
    /// Where the picture lives when it is not one of the post's files: one
    /// written into the message — what Mattermost's GIF picker sends — or a
    /// bare link to one. None for a file; `file_id` is then only the card's
    /// key for it. `InboxPhoto.remoteURL` on the Mac.
    pub remote_url: Option<String>,
}

impl MessagePhoto {
    /// A GIF, by its type or its name — `InboxPhoto.isGIF`.
    pub fn is_gif(&self) -> bool {
        self.mime_type.eq_ignore_ascii_case("image/gif") || self.name.to_lowercase().ends_with(".gif")
    }
}

/// What the card can draw. Raster only, as on the Mac.
pub const PHOTO_EXTENSIONS: [&str; 10] =
    ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "bmp", "tif", "tiff"];

/// The most fetched to show a photo the server made no preview of.
pub const PHOTO_MAX_INLINE_BYTES: u64 = 25 * 1024 * 1024;

/// By extension first, by MIME type when there is none — `InboxPhoto.isPhoto`.
pub fn is_photo(name: &str, extension: Option<&str>, mime_type: Option<&str>) -> bool {
    let own: String = match extension.filter(|ext| !ext.is_empty()) {
        Some(ext) => ext.to_lowercase(),
        None => std::path::Path::new(name)
            .extension()
            .and_then(|ext| ext.to_str())
            .unwrap_or("")
            .to_lowercase(),
    };
    if !own.is_empty() {
        return PHOTO_EXTENSIONS.contains(&own.as_str());
    }
    match mime_type.map(str::to_lowercase) {
        Some(mime) => mime
            .strip_prefix("image/")
            .map(|sub| PHOTO_EXTENSIONS.contains(&sub))
            .unwrap_or(false),
        None => false,
    }
}

/// The other way round, for a service whose type is the sender's own app's
/// and whose names are not to be relied on: WhatsApp gives a photo no name at
/// all, and one made up on the way can end in anything — `… 16.14`. The type
/// decides whenever it says something; the name, when there is no type or it
/// is the one that says nothing. `InboxPhoto.isPhoto(contentType:fileName:)`.
pub fn is_photo_type(content_type: Option<&str>, file_name: Option<&str>) -> bool {
    let kind = bare_type(content_type);
    if !kind.is_empty() && kind != "application/octet-stream" {
        return kind.strip_prefix("image/").is_some_and(|sub| PHOTO_EXTENSIONS.contains(&sub));
    }
    has_photo_extension(file_name.unwrap_or(""))
}

/// Whether a name ends the way a picture's does.
pub fn has_photo_extension(name: &str) -> bool {
    std::path::Path::new(name)
        .extension()
        .and_then(|ext| ext.to_str())
        .is_some_and(|ext| PHOTO_EXTENSIONS.contains(&ext.to_lowercase().as_str()))
}

/// `image/jpeg` out of `Image/JPEG; name=foto`. `InboxPhoto.bareType`.
pub fn bare_type(content_type: Option<&str>) -> String {
    content_type.unwrap_or("").split(';').next().unwrap_or("").trim().to_lowercase()
}

/// Mattermost ids are 26 letters and digits; anything else does not go in a
/// URL path.
pub fn is_mattermost_id(id: &str) -> bool {
    !id.is_empty() && id.len() <= 64 && id.bytes().all(|b| b.is_ascii_alphanumeric())
}

/// The first audio file on a post — a voice message recorded in the
/// Mattermost app, an .mp3 someone forwarded — or None when none is one.
///
/// Mattermost does not transcribe, so there is no transcript to wait for: the
/// card shows the player and the file's name under it. A photo is never taken
/// for audio, whatever its type says. `InboxAudio.mattermost(files:)`.
pub fn mattermost_audio(files: &[Value]) -> Option<AtoAudio> {
    files.iter().find(|file| is_mattermost_audio(file)).map(|file| {
        let text = |key: &str| file.get(key).and_then(Value::as_str).unwrap_or("").to_string();
        AtoAudio {
            attachment_id: text("id"),
            storage_file_id: text("id"),
            file_name: text("name"),
            content_type: text("mime_type"),
            duration_seconds: None,
            transcript_status: "none",
            transcript: None,
        }
    })
}

fn is_mattermost_audio(file: &Value) -> bool {
    let text = |key: &str| file.get(key).and_then(Value::as_str);
    let name = text("name").unwrap_or("");
    let extension = text("extension").filter(|ext| !ext.is_empty());
    let ext = extension.map(str::to_string).unwrap_or_else(|| {
        std::path::Path::new(name)
            .extension()
            .and_then(|ext| ext.to_str())
            .unwrap_or("")
            .to_string()
    });
    let named = if name.is_empty() { format!("audio.{ext}") } else { name.to_string() };
    text("id").is_some_and(is_mattermost_id)
        && !is_photo(name, text("extension"), text("mime_type"))
        && is_audio(text("mime_type"), Some(&named))
}

/// One post's files, as the messages it is shown as.
///
/// A card has one player, and what is said under it is one voice message's
/// words. So each audio on a post is a message of its own, after the text and
/// the files that came with them, the way WhatsApp sends them: before this,
/// only the first of several could be heard, and none beside a photo. A post
/// with no audio, or with one and nothing else, is one message.
///
/// `has_text` is whether anything was written. The first group may then be
/// empty: the words alone. `InboxAudio.mattermostParts` on the Mac.
pub fn mattermost_parts(files: &[Value], has_text: bool) -> Vec<Vec<Value>> {
    let (audios, others): (Vec<Value>, Vec<Value>) =
        files.iter().cloned().partition(is_mattermost_audio);
    let has_more = has_text || !others.is_empty();
    if audios.is_empty() || (audios.len() == 1 && !has_more) {
        return vec![files.to_vec()];
    }
    let mut parts: Vec<Vec<Value>> = Vec::new();
    if has_more {
        parts.push(others);
    }
    parts.extend(audios.into_iter().map(|audio| vec![audio]));
    parts
}

/// The id of one of those messages. The first keeps the post's, which is what
/// a reconnect that replays history is recognised by; the others say which
/// file they are, so they are recognised too.
/// `InboxAudio.mattermostPartID` on the Mac.
pub fn mattermost_part_id(post: &str, part: usize, files: &[Value]) -> String {
    if part == 0 {
        return post.to_string();
    }
    match files.first().and_then(|file| file.get("id")).and_then(Value::as_str) {
        Some(file) => format!("{post}/{file}"),
        None => format!("{post}/{part}"),
    }
}

/// The first photo among a post's files (`metadata.files`, or what
/// `/files/{id}/info` answered), or None when none is one. `caption` is the
/// post's own text, already trimmed.
pub fn mattermost_photo(files: &[Value], caption: &str) -> Option<MessagePhoto> {
    let photos: Vec<&Value> = files
        .iter()
        .filter(|file| {
            let id = file.get("id").and_then(Value::as_str).unwrap_or("");
            !id.is_empty()
                && is_photo(
                    file.get("name").and_then(Value::as_str).unwrap_or(""),
                    file.get("extension").and_then(Value::as_str),
                    file.get("mime_type").and_then(Value::as_str),
                )
        })
        .collect();
    let first: &Value = photos.first()?;
    let number = |key: &str| first.get(key).and_then(Value::as_u64).unwrap_or(0);
    let mini_preview: Option<String> = first
        .get("mini_preview")
        .and_then(Value::as_str)
        .filter(|raw| {
            !raw.is_empty()
                && raw.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'/' | b'='))
        })
        .map(str::to_string);
    Some(MessagePhoto {
        file_id: first.get("id").and_then(Value::as_str).unwrap_or("").to_string(),
        name: first.get("name").and_then(Value::as_str).unwrap_or("photo").to_string(),
        mime_type: first.get("mime_type").and_then(Value::as_str).unwrap_or("").to_string(),
        pixel_width: number("width").min(u32::MAX as u64) as u32,
        pixel_height: number("height").min(u32::MAX as u64) as u32,
        has_preview: first.get("has_preview_image").and_then(Value::as_bool).unwrap_or(false),
        byte_count: number("size"),
        mini_preview,
        caption: if caption.is_empty() { None } else { Some(caption.to_string()) },
        more: (photos.len() - 1) as u32,
        remote_url: None,
    })
}

// ── Mattermost: a picture written into the message ──────────────────────────

/// A picture written into a message's text as Markdown — `MarkdownImage` on
/// the Mac. `start` and `end` are in characters.
#[derive(Clone, Debug, PartialEq)]
pub struct MarkdownImage {
    pub alt: String,
    pub url: String,
    pub start: usize,
    pub end: usize,
}

/// Every `![alt](url)` in `text` — with an optional `"title"` after the
/// address — whose address is http or https. The same steps as
/// `InboxPhoto.markdownImages`, character for character.
pub fn markdown_images(text: &str) -> Vec<MarkdownImage> {
    let chars: Vec<char> = text.chars().collect();
    let mut found: Vec<MarkdownImage> = Vec::new();
    let mut i: usize = 0;
    while i + 1 < chars.len() {
        if chars[i] != '!' || chars[i + 1] != '[' {
            i += 1;
            continue;
        }
        let start = i;
        // The alt text: up to the first `]`, on one line.
        let mut j = i + 2;
        while j < chars.len() && chars[j] != ']' && chars[j] != '\n' {
            j += 1;
        }
        if !(j + 1 < chars.len() && chars[j] == ']' && chars[j + 1] == '(') {
            i += 2;
            continue;
        }
        let alt: String = chars[i + 2..j].iter().collect();
        j += 2;
        while j < chars.len() && chars[j] == ' ' {
            j += 1;
        }
        // The address: up to whitespace or the closing parenthesis.
        let url_start = j;
        while j < chars.len() && chars[j] != ')' && !chars[j].is_whitespace() {
            j += 1;
        }
        let url: String = chars[url_start..j].iter().collect();
        while j < chars.len() && chars[j] == ' ' {
            j += 1;
        }
        // An optional title, in double quotes.
        if j < chars.len() && chars[j] == '"' {
            j += 1;
            while j < chars.len() && chars[j] != '"' && chars[j] != '\n' {
                j += 1;
            }
            if j < chars.len() && chars[j] == '"' {
                j += 1;
            }
            while j < chars.len() && chars[j] == ' ' {
                j += 1;
            }
        }
        if !(j < chars.len() && chars[j] == ')' && is_web_address(&url)) {
            i += 2;
            continue;
        }
        found.push(MarkdownImage { alt: alt.trim().to_string(), url, start, end: j + 1 });
        i = j + 1;
    }
    found
}

/// http or https, with a host — `InboxPhoto.isWebAddress`.
pub fn is_web_address(raw: &str) -> bool {
    let lower = raw.to_lowercase();
    let rest: &str = if let Some(rest) = lower.strip_prefix("https://") {
        rest
    } else if let Some(rest) = lower.strip_prefix("http://") {
        rest
    } else {
        return false;
    };
    matches!(rest.chars().next(), Some(first) if first != '/' && first != '?' && first != '#')
}

/// The extension an address's path ends in, lowercased; "" when none.
pub fn address_extension(raw: &str) -> String {
    let path: &str = raw.split(['?', '#']).next().unwrap_or("");
    let last: &str = path.rsplit('/').next().unwrap_or("");
    match last.rfind('.') {
        Some(dot) if dot > 0 => last[dot + 1..].to_lowercase(),
        _ => String::new(),
    }
}

/// The picture on a post with no photo among its files: the first one
/// written into the message as Markdown, or failing that the first bare link
/// the server recognised as one (`metadata.embeds`, type "image"). With it,
/// what was written beside it — the message with every picture taken out,
/// trimmed; None when the picture was all there was.
/// `InboxPhoto.mattermostImage` on the Mac.
pub fn mattermost_image(message: &str, post_id: &str, images: Option<&Value>, embeds: Option<&Value>)
    -> Option<(MessagePhoto, Option<String>)> {
    if !is_mattermost_id(post_id) {
        return None;
    }
    let info = |url: &str| images.and_then(|all| all.get(url));
    let format_of = |url: &str| -> String {
        info(url).and_then(|i| i.get("format")).and_then(Value::as_str).unwrap_or("").to_lowercase()
    };
    let drawable = |url: &str| -> bool {
        let format = format_of(url);
        // Known to be something else — an SVG, mostly — is left as text.
        if !format.is_empty() {
            return PHOTO_EXTENSIONS.contains(&format.as_str());
        }
        let ext = address_extension(url);
        ext.is_empty() || PHOTO_EXTENSIONS.contains(&ext.as_str())
    };

    let chars: Vec<char> = message.chars().collect();
    let pictures: Vec<MarkdownImage> =
        markdown_images(message).into_iter().filter(|picture| drawable(&picture.url)).collect();
    let (url, alt, others, rest): (String, String, usize, String) = if let Some(first) = pictures.first() {
        let mut kept: String = String::new();
        let mut at: usize = 0;
        for picture in &pictures {
            kept.extend(&chars[at..picture.start]);
            at = picture.end;
        }
        kept.extend(&chars[at..]);
        (first.url.clone(), first.alt.clone(), pictures.len() - 1, kept)
    } else {
        let links: Vec<String> = embeds
            .and_then(Value::as_array)
            .map(|all| {
                all.iter()
                    .filter(|embed| embed.get("type").and_then(Value::as_str) == Some("image"))
                    .filter_map(|embed| embed.get("url").and_then(Value::as_str))
                    .filter(|url| is_web_address(url) && drawable(url))
                    .map(str::to_string)
                    .collect()
            })
            .unwrap_or_default();
        let first = links.first()?.clone();
        let rest = message.replace(first.as_str(), "");
        (first, String::new(), links.len() - 1, rest)
    };
    let text: String = rest.trim().to_string();

    let number = |key: &str| -> u32 {
        info(&url).and_then(|i| i.get(key)).and_then(Value::as_u64).unwrap_or(0).min(u32::MAX as u64) as u32
    };
    let format = format_of(&url);
    let ext = address_extension(&url);
    let kind: Option<String> = if !format.is_empty() {
        Some(format)
    } else if PHOTO_EXTENSIONS.contains(&ext.as_str()) {
        Some(ext)
    } else {
        None
    };
    // Named by its alt text, which says more than Giphy's "200.gif".
    let base: &str = if alt.is_empty() { "image" } else { alt.as_str() };
    let name: String = match &kind {
        Some(kind) => format!("{base}.{}", if kind == "jpeg" { "jpg" } else { kind.as_str() }),
        None => base.to_string(),
    };
    let mime_type: String = match &kind {
        Some(kind) => format!("image/{}", if kind == "jpg" { "jpeg" } else { kind.as_str() }),
        None => String::new(),
    };
    let caption: Option<String> = if text.is_empty() { None } else { Some(text) };
    Some((
        MessagePhoto {
            file_id: format!("img{post_id}"),
            name,
            mime_type,
            pixel_width: number("width"),
            pixel_height: number("height"),
            has_preview: false,
            byte_count: 0,
            mini_preview: None,
            caption: caption.clone(),
            more: others as u32,
            remote_url: Some(url),
        },
        caption,
    ))
}

/// Where a picture written into a message is asked for first: the server's
/// own `/api/v4/image?url=…`, which goes through the server's image proxy when
/// the administrator runs one — so a server that wants its users kept off
/// Giphy keeps them off. Without a proxy, Mattermost 9.3 and later refuse it
/// with a 400 (MM-54477) and older ones redirect to the picture (reqwest does
/// not carry the token across); the 400 is what `mattermost_direct_image` is
/// for. An address that already is that route on this server is used as it
/// is. `InboxPhoto.mattermostImageRoute` on the Mac.
pub fn mattermost_image_route(raw: &str, base: &str) -> Option<String> {
    if !is_web_address(raw) {
        return None;
    }
    let target = reqwest::Url::parse(raw).ok()?;
    target.host_str()?;
    let server = reqwest::Url::parse(base).ok()?;
    if same_origin(&target, &server) && target.path().ends_with("/api/v4/image") {
        return Some(raw.to_string());
    }
    // Encoded by hand, every byte but RFC 3986's unreserved ones, so the
    // picture's own query — Giphy's `?cid=…&rid=…` — stays one value.
    let encoded: String = raw
        .bytes()
        .map(|b| {
            if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'.' | b'_' | b'~') {
                (b as char).to_string()
            } else {
                format!("%{b:02X}")
            }
        })
        .collect();
    Some(format!("{}/api/v4/image?url={encoded}", base.trim_end_matches('/')))
}

/// Where a written picture comes from when the server refuses the route:
/// where it lives, the way Mattermost's own apps load it from a server
/// without an image proxy. Another host only over HTTPS — and the caller sends
/// it nothing of the session; the server itself as any request there (the
/// bool says which). The route has nowhere else to go, so it has none.
/// `InboxPhoto.directImageURL` on the Mac.
pub fn mattermost_direct_image(raw: &str, base: &str) -> Option<(String, bool)> {
    if !is_web_address(raw) {
        return None;
    }
    let target = reqwest::Url::parse(raw).ok()?;
    if target.host_str().map_or(true, str::is_empty) {
        return None;
    }
    let server = reqwest::Url::parse(base).ok()?;
    if same_origin(&target, &server) {
        return (!target.path().ends_with("/api/v4/image")).then(|| (raw.to_string(), true));
    }
    (target.scheme() == "https").then(|| (raw.to_string(), false))
}

/// Scheme, host and port all the same. `InboxPhoto.sameOrigin` on the Mac.
fn same_origin(a: &reqwest::Url, b: &reqwest::Url) -> bool {
    a.scheme() == b.scheme() && a.host_str() == b.host_str() && a.port_or_known_default() == b.port_or_known_default()
}

// ── Mattermost: what kind of message this is ─────────────────────────────────

/// The kinds the island knows about, as the strings the event carries.
pub const KIND_DIRECT: &str = "directMessage";
pub const KIND_MENTION: &str = "mention";
pub const KIND_CHANNEL: &str = "channel";
/// A notice rather than something someone said — a Reclame AQUI case.
pub const KIND_GENERIC: &str = "generic";

/// Classifies a Mattermost `posted` event, or returns None to stay silent.
///
/// Mirrors the Swift exactly, including the order: own posts and system
/// messages are dropped before anything else is considered, because a join
/// notice that happens to mention you is still a join notice.
#[allow(clippy::too_many_arguments)]
pub fn classify_post(
    sender_id: &str,
    own_id: &str,
    post_type: Option<&str>,
    channel_type: Option<&str>,
    channel_name: Option<&str>,
    channel_display_name: Option<&str>,
    mentions: &[String],
    monitored_channels: &[String],
) -> Option<&'static str> {
    if sender_id == own_id {
        return None;
    }
    if post_type.is_some_and(|t| t.starts_with("system_")) {
        return None;
    }

    // D = direct, G = group. Both are conversations rather than rooms.
    if matches!(channel_type, Some("D") | Some("G")) {
        return Some(KIND_DIRECT);
    }

    if mentions.iter().any(|id| id == own_id) {
        return Some(KIND_MENTION);
    }

    if matches_monitored(channel_name, channel_display_name, monitored_channels) {
        return Some(KIND_CHANNEL);
    }

    // An ordinary message in an ordinary channel stays silent. It used to
    // notify for every channel you were a member of, which in a busy workspace
    // is most of the day.
    None
}

/// Channels are listed by either their internal name or the one shown in the
/// app, because people copy whichever they are looking at.
pub fn matches_monitored(
    channel_name: Option<&str>,
    channel_display_name: Option<&str>,
    monitored: &[String],
) -> bool {
    monitored.iter().any(|wanted| {
        let wanted = wanted.trim();
        if wanted.is_empty() {
            return false;
        }
        channel_name.is_some_and(|n| n.eq_ignore_ascii_case(wanted))
            || channel_display_name.is_some_and(|n| n.eq_ignore_ascii_case(wanted))
    })
}

/// Mattermost sends `data.post` and `data.mentions` as JSON **strings** inside
/// the event, so they need a second decode. Missing or malformed is normal
/// rather than exceptional — not every event carries them.
pub fn decode_nested_json(raw: Option<&str>) -> Option<Value> {
    serde_json::from_str(raw?).ok()
}

// ── Sign-in failures ─────────────────────────────────────────────────────────

/// What a refused `POST /api/v4/users/login` actually means, and whether
/// anything we do on our own could change the answer.
///
/// 401 is not one thing. Mattermost answers it for a wrong password, for an
/// account that still owes a second factor, for one locked by failed attempts,
/// for one whose address was never verified and for one that has been
/// deactivated. All five used to come out as "Wrong username or password",
/// which sends four of those people changing a password that was always right.
///
/// The server names which one it is in the body — `{"id":"…","message":"…"}` —
/// and the id is a Mattermost error code, never anything that was typed, so it
/// is safe to read and safe to log.
pub fn login_failure(status: u16, id: &str) -> (String, bool) {
    let fatal = |text: &str| (text.to_string(), true);
    match status {
        401 | 403 if id.contains("mfa") => {
            fatal("This account asks for a two-factor code, which Coucou cannot send yet")
        }
        401 | 403 if id.contains("login_attempts") => {
            fatal("Too many failed attempts — the server has locked this account for now")
        }
        401 | 403 if id.contains("not_verified") => {
            fatal("This account's email address has not been verified yet")
        }
        401 | 403 if id.contains("inactive") => fatal("This account has been deactivated on the server"),
        400 | 401 | 403 if id.contains("use_auth_service") => {
            fatal("This account signs in through SSO, so a password will not work here")
        }
        401 => fatal("Wrong username or password"),
        403 => fatal("This account is not allowed to sign in"),
        404 => fatal("No Mattermost API at that address"),
        // Worth another go: the limit clears on its own.
        429 => ("The server is rate-limiting us".to_string(), false),
        other => (format!("Server returned {other}"), false),
    }
}

/// `MaxFileSize` out of what `GET /api/v4/config/client` answers somebody signed
/// in: bytes, written as a string like everything else in there.
/// `AttachmentLimits.mattermostMaximum` on the Mac.
pub fn max_file_size(config: &Value) -> Option<u64> {
    let said = config.get("MaxFileSize")?;
    said.as_str().and_then(|text| text.parse::<u64>().ok()).or_else(|| said.as_u64()).filter(|n| *n > 0)
}

// ── What a file says it is ───────────────────────────────────────────────────

/// The MIME type to declare for an upload, from the file's name.
///
/// Shared by both clients because both panels decide what a file *is* from the
/// name it arrives under, and a wrong answer is not cosmetic: a voice note sent
/// as `application/octet-stream` reaches the other person as an unplayable
/// blob, and one sent as `video/webm` reaches them as a video.
///
/// The hand-kept third of a trio — `AttachmentKind.mimeType(forExtension:)` in
/// Swift and `mimeTypeFor` in `core/attachments.ts` are the other two, and
/// `scripts/test-reply-attachments.sh` diffs only those two against each other.
/// Nothing catches this one drifting, so the audio and video rows are pinned by
/// tests below instead.
pub fn mime_for(name: &str) -> &'static str {
    let ext: String = std::path::Path::new(name)
        .extension()
        .map(|e| e.to_string_lossy().to_lowercase())
        .unwrap_or_default();
    match ext.as_str() {
        "jpg" | "jpeg" => "image/jpeg",
        "png" => "image/png",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "heic" => "image/heic",
        "heif" => "image/heif",
        "tiff" => "image/tiff",
        "bmp" => "image/bmp",
        "pdf" => "application/pdf",
        "m4a" => "audio/mp4",
        "mp3" => "audio/mpeg",
        "wav" => "audio/wav",
        "aac" => "audio/aac",
        // A bare `.opus` file is Opus in an Ogg container, so it is audio/ogg
        // too; `audio/opus` names the codec and no server looks it up.
        "ogg" | "opus" => "audio/ogg",
        "flac" => "audio/flac",
        "amr" => "audio/amr",
        "mp4" => "video/mp4",
        "m4v" => "video/x-m4v",
        "mov" => "video/quicktime",
        "avi" => "video/x-msvideo",
        "mkv" => "video/x-matroska",
        "txt" => "text/plain",
        "md" => "text/markdown",
        "csv" => "text/csv",
        "json" => "application/json",
        "xml" => "application/xml",
        "yaml" | "yml" => "application/yaml",
        "rtf" => "application/rtf",
        "zip" => "application/zip",
        _ => "application/octet-stream",
    }
}

// ── WhatsApp ─────────────────────────────────────────────────────────────────
//
// The twin of WhatsAppRules.swift. The page is WhatsApp Web, driven by the
// bridge in shared/whatsapp-bridge.js; what comes back from it is read here.

pub const WHATSAPP_URL: &str = "https://web.whatsapp.com/";

/// Hosts the hidden page may load in its main frame.
pub const WHATSAPP_HOSTS: [&str; 3] = ["web.whatsapp.com", "whatsapp.com", "whatsapp.net"];

/// One thing the bridge reported.
#[derive(Debug, Clone, PartialEq)]
pub enum WhatsAppEvent {
    Message {
        key: String,
        chat: String,
        body: String,
        timestamp_ms: i64,
        /// The voice message this announces, if it is one.
        voice: Option<WhatsAppVoice>,
        /// When WhatsApp says it was sent, when the page could tell.
        sent_at_ms: Option<i64>,
        /// One of several told late: on the card, without announcing it.
        quiet: bool,
    },
    /// A voice message's sound, in base64, or why there is none.
    Media { request_id: String, base64: String },
    MediaFailed { request_id: String, reason: String },
    /// WhatsApp is about to deliver what came while the page was not there,
    /// and will announce none of it. Answered with the moment to look from.
    Resuming,
    /// All of that has been announced.
    CaughtUp,
    /// "qr", "connected" or "loading".
    State(&'static str),
    Sent { request_id: Option<String> },
    SendFailed { request_id: Option<String>, reason: String },
    /// A chat read or answered somewhere other than Notchy — on the phone, in
    /// WhatsApp's own app. `chat` is the name as the notifications for it
    /// gave it, which is what their `conversation_id` holds.
    Settled { chat: String },
    /// The QR code on the page, as the `data:` URL of a PNG. Sent only while
    /// the app asks for it (`showCode`), and again each time WhatsApp changes
    /// it.
    Code { image: String },
}

/// WhatsApp's code comes to some 9 KB; a dense screen's, a few times that.
const WHATSAPP_MAX_CODE: usize = 400_000;

/// Whether this is a PNG in a `data:` URL, and no bigger than a QR code could
/// be. A page is where it came from, and one of ours draws it: it is not taken
/// on trust.
fn is_code_image(url: &str) -> bool {
    // The PNG signature's first bytes, as base64 always spells them.
    let Some(data) = url.strip_prefix("data:image/png;base64,") else { return false };
    url.len() <= WHATSAPP_MAX_CODE
        && data.starts_with("iVBORw0KGg")
        && data.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'/' | b'='))
}

/// A voice message, as the card's player needs it. `WhatsAppRules.Voice`.
#[derive(Debug, Clone, PartialEq)]
pub struct WhatsAppVoice {
    /// WhatsApp's id for the message, which is what its sound is asked for by.
    pub id: String,
    pub mime: String,
    pub seconds: Option<f64>,
    /// Who is speaking, in a group.
    pub from: Option<String>,
}

fn whatsapp_voice(value: Option<&Value>) -> Option<WhatsAppVoice> {
    let object = value?.as_object()?;
    Some(WhatsAppVoice {
        id: non_empty(object.get("id"))?,
        mime: object.get("mime").and_then(Value::as_str).unwrap_or("").to_string(),
        seconds: object.get("seconds").and_then(Value::as_f64).filter(|seconds| *seconds > 0.0),
        from: object.get("from").and_then(Value::as_str).and_then(whatsapp_display_name),
    })
}

fn non_empty(value: Option<&Value>) -> Option<String> {
    let text = value.and_then(Value::as_str)?.trim();
    if text.is_empty() {
        None
    } else {
        Some(text.to_string())
    }
}

/// Reads one event. Anything that is not one of ours, or lacks what it needs,
/// is None rather than a guess.
pub fn whatsapp_event(value: &Value) -> Option<WhatsAppEvent> {
    let object = value.as_object()?;
    match object.get("type")?.as_str()? {
        "message" => {
            let key = non_empty(object.get("key"))?;
            let chat = non_empty(object.get("chat"))?;
            let body = object.get("body").and_then(Value::as_str).unwrap_or("").to_string();
            let timestamp_ms = object.get("ts").and_then(Value::as_f64).map(|t| t as i64).unwrap_or(0);
            Some(WhatsAppEvent::Message {
                key,
                chat,
                body,
                timestamp_ms,
                voice: whatsapp_voice(object.get("voice")),
                sent_at_ms: object.get("at").and_then(Value::as_f64).map(|t| t as i64).filter(|t| *t > 0),
                quiet: object.get("quiet").and_then(Value::as_bool).unwrap_or(false),
            })
        }
        "media" => Some(WhatsAppEvent::Media {
            request_id: non_empty(object.get("requestId"))?,
            base64: object.get("base64")?.as_str()?.to_string(),
        }),
        "mediaFailed" => Some(WhatsAppEvent::MediaFailed {
            request_id: non_empty(object.get("requestId"))?,
            reason: non_empty(object.get("reason")).unwrap_or_else(|| "unknown".to_string()),
        }),
        "resuming" => Some(WhatsAppEvent::Resuming),
        "caughtUp" => Some(WhatsAppEvent::CaughtUp),
        "state" => match object.get("state")?.as_str()? {
            "qr" => Some(WhatsAppEvent::State("qr")),
            "connected" => Some(WhatsAppEvent::State("connected")),
            "loading" => Some(WhatsAppEvent::State("loading")),
            _ => None,
        },
        "sent" => Some(WhatsAppEvent::Sent { request_id: non_empty(object.get("requestId")) }),
        "sendFailed" => Some(WhatsAppEvent::SendFailed {
            request_id: non_empty(object.get("requestId")),
            reason: non_empty(object.get("reason")).unwrap_or_else(|| "unknown".to_string()),
        }),
        "settled" => Some(WhatsAppEvent::Settled { chat: non_empty(object.get("chat"))? }),
        "code" => object
            .get("image")
            .and_then(Value::as_str)
            .filter(|image| is_code_image(image))
            .map(|image| WhatsAppEvent::Code { image: image.to_string() }),
        _ => None,
    }
}

/// What a drain of the outbox returned: the JSON of an array of events. An
/// engine that hands back the array as a JSON string is read through as well.
pub fn whatsapp_events(raw: &str) -> Vec<WhatsAppEvent> {
    let Ok(mut value) = serde_json::from_str::<Value>(raw) else { return Vec::new() };
    if let Value::String(inner) = &value {
        match serde_json::from_str::<Value>(inner) {
            Ok(parsed) => value = parsed,
            Err(_) => return Vec::new(),
        }
    }
    value
        .as_array()
        .map(|items| items.iter().filter_map(whatsapp_event).collect())
        .unwrap_or_default()
}

/// The name on the card, without the `~` WhatsApp puts on someone who is not
/// in your contacts.
pub fn whatsapp_display_name(raw: &str) -> Option<String> {
    let name = raw.trim().trim_start_matches('~').trim();
    if name.is_empty() {
        None
    } else {
        Some(name.to_string())
    }
}

/// WhatsApp's own "several messages" notification speaks for no conversation.
pub fn whatsapp_is_summary(chat: &str) -> bool {
    chat.trim().eq_ignore_ascii_case("WhatsApp")
}

pub fn whatsapp_message_id(key: &str) -> String {
    format!("whatsapp:{key}")
}

/// The notification a message came from, which is what opens that exact chat.
/// `WhatsAppRules.key(fromMessageID:)` on the Mac.
pub fn whatsapp_key(message_id: &str) -> Option<String> {
    message_id.strip_prefix("whatsapp:").filter(|key| !key.is_empty()).map(str::to_string)
}

// ── One post, rather than the service ────────────────────────────────────────

/// A post's address as Mattermost's desktop app takes it: the same one, in the
/// scheme the app registers. It finds which of its servers that is by the host
/// and path. None for anything that is not a web address.
/// `PillOpen.mattermostAppLink(for:)` on the Mac.
pub fn mattermost_app_link(link: &str) -> Option<String> {
    let (scheme, rest) = link.split_once("://")?;
    let web = scheme.eq_ignore_ascii_case("http") || scheme.eq_ignore_ascii_case("https");
    if !web || rest.is_empty() || rest.starts_with('/') {
        return None;
    }
    Some(format!("mattermost://{rest}"))
}

/// What to hand the application picked for the Mattermost pill, by its file
/// name, so that it opens one post. Only the desktop app answers to
/// `mattermost://`; a browser gets the ordinary address. None for a program
/// that opens neither: it would swallow the click, so the default browser
/// takes it.
pub fn mattermost_address_for(app_name: &str, link: &str) -> Option<String> {
    const BROWSERS: [&str; 7] =
        ["chrome", "chromium", "msedge", "firefox", "brave", "opera", "vivaldi"];
    let name = app_name.to_lowercase();
    if name.contains("mattermost") {
        return mattermost_app_link(link);
    }
    BROWSERS.iter().any(|browser| name.contains(browser)).then(|| link.to_string())
}

/// True for an allowed host or a subdomain of one, over https; about:, blob:
/// and data: are the page's own.
pub fn whatsapp_keeps_in_webview(url: &str) -> bool {
    let lower = url.trim().to_lowercase();
    if lower.starts_with("about:") || lower.starts_with("blob:") || lower.starts_with("data:") {
        return true;
    }
    let Some(rest) = lower.strip_prefix("https://") else { return false };
    let authority = rest.split(['/', '?', '#']).next().unwrap_or("");
    let host = authority.rsplit('@').next().unwrap_or("").split(':').next().unwrap_or("");
    if host.is_empty() {
        return false;
    }
    WHATSAPP_HOSTS
        .iter()
        .any(|allowed| host == *allowed || host.ends_with(&format!(".{allowed}")))
}

/// Standard base64, for handing a file to the page. A dozen lines rather than a
/// crate for one call.
pub fn base64_encode(bytes: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity((bytes.len() + 2) / 3 * 4);
    for chunk in bytes.chunks(3) {
        let b = [chunk[0], *chunk.get(1).unwrap_or(&0), *chunk.get(2).unwrap_or(&0)];
        let n = (u32::from(b[0]) << 16) | (u32::from(b[1]) << 8) | u32::from(b[2]);
        out.push(TABLE[(n >> 18) as usize & 63] as char);
        out.push(TABLE[(n >> 12) as usize & 63] as char);
        out.push(if chunk.len() > 1 { TABLE[(n >> 6) as usize & 63] as char } else { '=' });
        out.push(if chunk.len() > 2 { TABLE[n as usize & 63] as char } else { '=' });
    }
    out
}


#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    /// The rows and answers `AtoRulesTests.swift` holds the Mac to.
    const ANNOUNCED: &str = include_str!("../../../tests/fixtures/ato-announced-row.json");

    #[test]
    fn ato_takes_only_the_announced_message() {
        let shared: Value = serde_json::from_str(ANNOUNCED).unwrap();
        let cases = shared["cases"].as_array().unwrap();
        assert!(cases.len() >= 15);
        for case in cases {
            let row = ato_announced_row(
                &json!({ "value": case["rows"] }),
                case["preview"].as_str(),
                shared["announcedAt"].as_str(),
                case["settled"].as_bool().unwrap(),
            );
            assert_eq!(
                row.as_ref().and_then(|page| page.pointer("/value/0/MessageId")).and_then(Value::as_str),
                case["expect"].as_str(),
                "{}",
                case["what"]
            );
            // What comes back is a page the other readers take as it is.
            assert!(row.as_ref().map_or(true, |page| page["value"].as_array().unwrap().len() == 1));
        }
        assert_eq!(ato_announced_row(&json!({}), Some("[anexo]"), None, true), None, "not a page at all");
    }

    #[test]
    fn ato_previews_say_which_file_it_is() {
        let shared: Value = serde_json::from_str(ANNOUNCED).unwrap();
        for case in shared["previews"].as_array().unwrap() {
            let preview = case["preview"].as_str();
            assert_eq!(ato_previewed_file_name(preview), case["file"].as_str(), "{preview:?}");
            assert_eq!(ato_previews_voice(preview), case["voice"].as_bool().unwrap(), "{preview:?}");
        }
    }

    #[test]
    fn ato_finds_a_voice_note_by_its_attachment() {
        let note = |id: &str| json!({ "Attachments": [{ "MessageAttachmentId": id, "FileName": "a.ogg", "StorageFileId": "s" }] });
        let page = json!({ "value": [{ "Attachments": [] }, note("A2"), note("A1")] });
        assert_eq!(ato_voice_note_by_id(&page, "a1").map(|n| n.attachment_id), Some("A1".to_string()));
        assert_eq!(ato_voice_note_by_id(&page, "a9"), None);
    }

    #[test]
    fn reads_dotnet_timestamps() {
        assert_eq!(iso8601_millis("2026-11-15T19:33:53Z"), Some(1_794_771_233_000));
        assert_eq!(iso8601_millis("2026-11-15T19:33:54.8855382Z"), Some(1_794_771_234_885));
        assert_eq!(iso8601_millis("not a date"), None);
    }

    #[test]
    fn mattermost_photo_is_the_first_image_among_the_files() {
        let files = json!([
            { "id": "f1", "name": "spec.pdf", "extension": "pdf", "mime_type": "application/pdf" },
            { "id": "f2", "name": "IMG_2034.jpg", "extension": "jpg", "mime_type": "image/jpeg",
              "size": 2400000, "width": 4032, "height": 3024, "has_preview_image": true,
              "mini_preview": "AAEC" },
            { "id": "f3", "name": "other.png", "extension": "png", "width": 10, "height": 10 }
        ]);
        let photo = mattermost_photo(files.as_array().unwrap(), "olha isso").expect("a photo");
        assert_eq!(photo.file_id, "f2");
        assert_eq!((photo.pixel_width, photo.pixel_height), (4032, 3024));
        assert!(photo.has_preview);
        assert_eq!(photo.more, 1);
        assert_eq!(photo.caption.as_deref(), Some("olha isso"));
        assert_eq!(photo.mini_preview.as_deref(), Some("AAEC"));
        assert!(mattermost_photo(files.as_array().unwrap(), "").unwrap().caption.is_none());
        let documents = json!([{ "id": "f1", "name": "a.pdf" }]);
        assert!(mattermost_photo(documents.as_array().unwrap(), "").is_none());
        let odd = json!([{ "id": "f9", "name": "x.png", "mini_preview": "\"><script>" }]);
        assert!(mattermost_photo(odd.as_array().unwrap(), "").unwrap().mini_preview.is_none());
    }

    #[test]
    fn every_file_on_a_post_is_kept_for_copy() {
        let files = json!([
            { "id": "f1", "name": "spec.pdf", "mime_type": "application/pdf", "size": 10 },
            { "id": "f2", "name": "IMG_2034.jpg", "mime_type": "image/jpeg" },
            { "id": "../x", "name": "a.pdf" },
            { "id": "" }
        ]);
        let kept = mattermost_files(files.as_array().unwrap());
        let ids: Vec<&str> = kept.iter().map(|file| file.file_id.as_str()).collect();
        assert_eq!(ids, ["f1", "f2"]);
        assert_eq!((kept[0].name.as_str(), kept[0].mime_type.as_str(), kept[0].byte_count),
                   ("spec.pdf", "application/pdf", 10));
        assert_eq!(kept[1].byte_count, 0);
    }

    #[test]
    fn ato_read_states_are_the_consoles_agent_states() {
        let me = vec![ME.to_string()];
        let url = ato_read_states_url(&me, &["c1".to_string(), "c2".to_string()]).expect("a query");
        assert_eq!(
            url,
            format!(
                "https://supportservice-api.prd.o.actuar.cloud/OData/ConversationAgentStates?$filter=\
                 %28AgentId%20eq%20{ME}%29%20and%20%28ConversationId%20eq%20c1%20or%20ConversationId%20eq%20c2%29\
                 %20and%20LastReadOnUtc%20ne%20null&$select=ConversationId,LastReadOnUtc&$top=100"
            )
        );
        assert!(ato_read_states_url(&me, &[]).is_none(), "nothing waiting, nothing asked");
        assert!(ato_read_states_url(&[], &["c1".to_string()]).is_none(), "nor without knowing who you are");

        let page = json!({ "value": [
            { "ConversationId": "C1", "LastReadOnUtc": "2026-11-15T19:40:00Z" },
            { "ConversationId": "c2", "LastReadOnUtc": null },
            { "ConversationId": "c1", "LastReadOnUtc": "2026-11-15T19:35:00.1234567Z" },
            { "LastReadOnUtc": "2026-11-15T19:35:00Z" }
        ]});
        assert_eq!(
            ato_read_states(&page),
            vec![
                ("c1".to_string(), "2026-11-15T19:40:00Z".to_string()),
                ("c1".to_string(), "2026-11-15T19:35:00.1234567Z".to_string()),
            ],
            "a never-opened conversation is left out, ids come lowercased"
        );
        assert!(ato_read_states(&json!("nope")).is_empty(), "a page that is not one reads as nothing");
    }

    #[test]
    fn every_file_on_an_ato_message_is_kept_for_copy() {
        let page = json!({ "value": [{ "MessageId": "m2", "Attachments": [
            { "FileName": "boleto.pdf", "ContentType": "application/pdf", "SizeBytes": 80213,
              "StorageFileId": "s5" },
            { "FileName": "lost.pdf", "StorageFileId": "" },
            { "FileName": "audio.ogg", "ContentType": "audio/ogg", "StorageFileId": "s1" }
        ]}]});
        let files = ato_files(&page);
        let ids: Vec<&str> = files.iter().map(|file| file.file_id.as_str()).collect();
        assert_eq!(ids, ["s5", "s1"]);
        assert_eq!((files[0].name.as_str(), files[0].byte_count), ("boleto.pdf", 80213));
        assert_eq!(ato_voice_note(&page).map(|audio| audio.storage_file_id), Some("s1".to_string()));
        assert!(ato_files(&json!({ "value": [] })).is_empty());
    }

    #[test]
    fn a_photo_on_an_ato_message_is_a_photo() {
        // The same answers `AtoRules.photo(in:caption:)` gives: the fixture is
        // read by tests/AtoRulesTests.swift too.
        let fixture: Value = serde_json::from_str(ANNOUNCED).expect("the fixture reads");
        let cases = fixture["photos"].as_array().expect("photos");
        assert!(!cases.is_empty());
        for case in cases {
            let what = case["what"].as_str().expect("what");
            let page = json!({ "value": [{ "MessageId": "m", "Attachments": case["attachments"] }] });
            let words = ato_words(case["preview"].as_str());
            let photo = ato_photo(&page, words.as_deref());
            let expect = &case["expect"];
            let Some(photo) = photo else {
                assert!(expect.is_null(), "{what}");
                continue;
            };
            assert_eq!(photo.file_id, expect["file"].as_str().unwrap_or("none"), "{what}");
            assert_eq!(photo.name, expect["name"].as_str().unwrap_or(""), "{what}");
            assert_eq!(photo.mime_type, expect["mime"].as_str().unwrap_or(""), "{what}");
            assert_eq!(photo.byte_count, expect["bytes"].as_u64().unwrap_or(0), "{what}");
            assert_eq!(photo.caption.as_deref(), expect["caption"].as_str(), "{what}");
            assert_eq!(photo.more as u64, expect["more"].as_u64().unwrap_or(0), "{what}");
            assert_eq!(photo.is_gif(), expect["gif"].as_bool().unwrap_or(false), "{what}");
            assert_eq!((photo.pixel_width, photo.pixel_height, photo.has_preview), (0, 0, false), "{what}");
        }
        assert!(ato_photo(&json!({ "value": [] }), None).is_none());
    }

    #[test]
    fn a_copied_file_comes_back_from_the_island_without_its_size() {
        let file: MessageFile =
            serde_json::from_value(json!({ "fileId": "f1", "name": "a.pdf" })).unwrap();
        assert_eq!((file.mime_type.as_str(), file.byte_count), ("", 0));
    }

    #[test]
    fn a_picture_written_into_the_message_is_the_photo() {
        let giphy = "https://media0.giphy.com/media/lxxOGaDRk4f7R5TkBd/200.gif?cid=2475d0be&ep=v1_gifs_search&rid=200.gif&ct=g";
        let picker = format!("![Speed Wow GIF by STRAPPED!]({giphy})");
        let found = markdown_images(&picker);
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].url, giphy);
        assert_eq!(found[0].alt, "Speed Wow GIF by STRAPPED!");
        assert_eq!(markdown_images(r#"![a](https://x.io/a.png "hi")"#)[0].url, "https://x.io/a.png");
        assert!(markdown_images("[a](https://x.io/a.png)").is_empty());
        assert!(markdown_images("![a](file:///etc/passwd) ![b](javascript:x)").is_empty());
        assert!(markdown_images("![a](https://x.io/a.png").is_empty());

        let post = "8xk3mbhq7jfo5ce6t1c4rb9kpa";
        let images = json!({ giphy: { "width": 356, "height": 200, "format": "gif" } });
        let (photo, text) = mattermost_image(&picker, post, Some(&images), None).expect("a picture");
        assert_eq!(photo.remote_url.as_deref(), Some(giphy));
        assert_eq!(photo.file_id, format!("img{post}"));
        assert_eq!((photo.pixel_width, photo.pixel_height), (356, 200));
        assert!(photo.is_gif());
        assert_eq!(photo.name, "Speed Wow GIF by STRAPPED!.gif");
        assert!(text.is_none() && photo.caption.is_none());

        let (worded, _) = mattermost_image(&format!("olha isso {picker}"), post, Some(&images), None).unwrap();
        assert_eq!(worded.caption.as_deref(), Some("olha isso"));
        let (unmeasured, _) = mattermost_image("![](https://x.io/p?id=3)", post, None, None).unwrap();
        assert_eq!((unmeasured.name.as_str(), unmeasured.mime_type.as_str()), ("image", ""));
        assert!(mattermost_image("![](https://x.io/logo.svg)", post, None, None).is_none());
        let svg = json!({ "https://x.io/logo": { "format": "svg" } });
        assert!(mattermost_image("![](https://x.io/logo)", post, Some(&svg), None).is_none());
        assert!(mattermost_image(&picker, "../x", Some(&images), None).is_none());
        let (more, text) =
            mattermost_image("![a](https://x.io/1.gif)\n![b](https://x.io/2.gif)", post, None, None).unwrap();
        assert_eq!((more.remote_url.as_deref(), more.more, text), (Some("https://x.io/1.gif"), 1, None));

        let bare = "https://media.tenor.com/abc/tenor.gif";
        let embeds = json!([{ "type": "opengraph", "url": "https://x.io" }, { "type": "image", "url": bare }]);
        let (linked, text) = mattermost_image(&format!("kkk {bare}"), post, None, Some(&embeds)).unwrap();
        assert_eq!((linked.remote_url.as_deref(), text.as_deref()), (Some(bare), Some("kkk")));
        assert!(mattermost_image("oi", post, None, None).is_none());
    }

    #[test]
    fn a_written_picture_is_fetched_through_the_server() {
        let server = "https://chat.example.com";
        assert_eq!(
            mattermost_image_route("https://x.io/a.gif?b=1&c=2", server).as_deref(),
            Some("https://chat.example.com/api/v4/image?url=https%3A%2F%2Fx.io%2Fa.gif%3Fb%3D1%26c%3D2")
        );
        assert_eq!(
            mattermost_image_route("https://x.io/a.gif", "https://example.com/mm").as_deref(),
            Some("https://example.com/mm/api/v4/image?url=https%3A%2F%2Fx.io%2Fa.gif")
        );
        let proxied = "https://chat.example.com/api/v4/image?url=https%3A%2F%2Fx.io%2Fa.gif";
        assert_eq!(mattermost_image_route(proxied, server).as_deref(), Some(proxied));
        assert!(mattermost_image_route("https://chat.example.com/api/v4/users/me", server)
            .unwrap()
            .starts_with("https://chat.example.com/api/v4/image?url="));
        assert!(mattermost_image_route("https://chat.example.com.evil.io/api/v4/image?url=x", server)
            .unwrap()
            .starts_with("https://chat.example.com/api/v4/image?url="));
        assert!(mattermost_image_route("file:///etc/passwd", server).is_none());
    }

    #[test]
    fn a_written_picture_comes_from_where_it_lives_when_the_server_has_no_proxy() {
        let server = "https://chat.example.com";
        let giphy = "https://media0.giphy.com/media/lxxOGaDRk4f7R5TkBd/200.gif?cid=ecf05e47&ct=g";
        assert_eq!(mattermost_direct_image(giphy, server), Some((giphy.to_string(), false)));
        assert_eq!(mattermost_direct_image("http://x.io/a.gif", server), None);
        assert_eq!(
            mattermost_direct_image("http://intra.lan/static/a.gif", "http://intra.lan"),
            Some(("http://intra.lan/static/a.gif".to_string(), true))
        );
        let proxied = "https://chat.example.com/api/v4/image?url=https%3A%2F%2Fx.io%2Fa.gif";
        assert_eq!(mattermost_direct_image(proxied, server), None);
        assert_eq!(
            mattermost_direct_image("https://chat.example.com.evil.io/a.gif", server),
            Some(("https://chat.example.com.evil.io/a.gif".to_string(), false))
        );
        assert_eq!(mattermost_direct_image("javascript:alert(1)", server), None);
        assert_eq!(mattermost_direct_image("https:///a.gif", server), None);
    }

    #[test]
    fn photos_are_raster_images_by_extension_then_mime() {
        assert!(is_photo("IMG_1.HEIC", None, None));
        assert!(!is_photo("logo.svg", Some("svg"), Some("image/svg+xml")));
        assert!(is_photo("pasted", Some(""), Some("image/png")));
        assert!(!is_photo("notes.txt", Some("txt"), Some("image/png")));
        assert!(is_mattermost_id("8xk3mbhq7jfo5ce6t1c4rb9kpa"));
        assert!(!is_mattermost_id("../../users/me"));
    }

    #[test]
    fn ato_knows_a_file_preview_from_words() {
        assert!(ato_is_attachment_preview(Some("[anexo]")));
        assert!(ato_is_attachment_preview(None));
        assert!(ato_is_attachment_preview(Some("  ")));
        assert!(!ato_is_attachment_preview(Some("Oi, tudo bem?")));
        assert!(!ato_is_attachment_preview(Some("[urgente] o sistema caiu e ninguém consegue entrar")));
        // Since the end of November 2026 the file's name follows the word.
        assert!(ato_is_attachment_preview(Some(
            "[anexo] 5511999990000 - Cliente Exemplo - BV0000 - 2026-11-30 16-14.mp3"
        )));
        assert!(ato_is_attachment_preview(Some("[anexo] comprovante")));
        assert!(ato_is_attachment_preview(Some("[imagem] IMG_2026.jpeg")));
        assert!(!ato_is_attachment_preview(Some("[urgente] o sistema caiu de novo.")));
        assert!(!ato_is_attachment_preview(Some("[dúvida] isso mudou na 2.0")));
        assert!(!ato_is_attachment_preview(Some("[sem fechar o colchete")));
    }

    #[test]
    fn ato_asks_for_the_newest_customer_message_with_its_files() {
        assert_eq!(
            ato_latest_customer_message_url("052278c9"),
            "https://supportservice-api.prd.o.actuar.cloud/OData/Messages?$filter=ConversationId%20eq%20052278c9%20and%20SenderType%20eq%20%27Customer%27&$orderby=AddedOnUtc%20desc&$top=5&$expand=Attachments"
        );
    }

    #[test]
    fn ato_tells_audio_by_type_then_by_name() {
        assert!(ato_is_audio(Some("audio/ogg; codecs=opus"), Some("x")));
        assert!(!ato_is_audio(Some("image/jpeg"), Some("a.ogg")));
        assert!(ato_is_audio(Some("application/octet-stream"), Some("PTT-2026.opus")));
        assert!(ato_is_audio(None, Some("voz.mp3")));
        assert!(!ato_is_audio(None, Some("nota.pdf")));
    }

    #[test]
    fn ato_and_mattermost_share_one_rule_for_audio() {
        for name in ["nota.mp3", "x.ogg", "a.pdf"] {
            assert_eq!(ato_is_audio(None, Some(name)), is_audio(None, Some(name)), "{name}");
        }
    }

    /// `InboxPhotoTests.swift`'s "A Mattermost voice message gets the player".
    #[test]
    fn mattermost_voice_message_gets_the_player() {
        let id = "abcdefghijklmnopqrstuvwxyz";
        let audio_of = |files: Value| -> String {
            mattermost_audio(files.as_array().unwrap())
                .map(|a| format!("{} {}", a.storage_file_id, a.file_name))
                .unwrap_or_else(|| "none".to_string())
        };
        assert_eq!(
            audio_of(serde_json::json!([{"id": id, "name": "Voice Message.mp3", "extension": "mp3",
                                         "mime_type": "audio/mpeg", "size": 40000}])),
            format!("{id} Voice Message.mp3"),
            "an .mp3 recorded in the app is audio"
        );
        assert_eq!(
            audio_of(serde_json::json!([{"id": id, "name": "nota.m4a",
                                         "mime_type": "application/octet-stream"}])),
            format!("{id} nota.m4a"),
            "an .m4a sent as octet-stream is audio by its name"
        );
        assert_eq!(
            audio_of(serde_json::json!([{"id": id, "name": "contrato.pdf", "extension": "pdf",
                                         "mime_type": "application/pdf"}])),
            "none",
            "a PDF is not audio"
        );
        assert_eq!(
            audio_of(serde_json::json!([{"id": id, "name": "foto.jpg", "extension": "jpg",
                                         "mime_type": "image/jpeg"}])),
            "none",
            "a photo is never audio"
        );
        assert_eq!(
            audio_of(serde_json::json!([
                {"id": "aaaaaaaaaaaaaaaaaaaaaaaaaa", "name": "a.pdf", "mime_type": "application/pdf"},
                {"id": id, "name": "b.ogg", "mime_type": "audio/ogg"}
            ])),
            format!("{id} b.ogg"),
            "the audio after a PDF is found"
        );
        assert_eq!(
            audio_of(serde_json::json!([{"id": "../etc", "name": "x.mp3", "mime_type": "audio/mpeg"}])),
            "none",
            "an id that cannot go in a path is not fetched"
        );
        let audio = mattermost_audio(
            serde_json::json!([{"id": id, "name": "v.mp3", "mime_type": "audio/mpeg"}]).as_array().unwrap(),
        )
        .unwrap();
        assert_eq!(audio.transcript_status, "none", "Mattermost does not transcribe");
    }

    /// `InboxPhotoTests.swift`'s "Every voice message on a post gets a card",
    /// the same posts and the same answers.
    #[test]
    fn every_voice_message_on_a_post_gets_a_card() {
        let file = |id: &str, name: &str| serde_json::json!({"id": id, "name": name});
        let (a, b) = (file("a1", "um.ogg"), file("a2", "dois.m4a"));
        let (pdf, photo) = (file("d1", "contrato.pdf"), file("f1", "foto.jpg"));
        let parts = |files: &[&Value], has_text: bool| -> String {
            let files: Vec<Value> = files.iter().map(|file| (*file).clone()).collect();
            mattermost_parts(&files, has_text)
                .iter()
                .enumerate()
                .map(|(part, files)| {
                    let names: Vec<String> =
                        mattermost_files(files).into_iter().map(|file| file.file_id).collect();
                    format!("{}[{}]", mattermost_part_id("p", part, files), names.join("+"))
                })
                .collect::<Vec<_>>()
                .join(" ")
        };
        assert_eq!(parts(&[], true), "p[]", "words alone are one message");
        assert_eq!(parts(&[&a], false), "p[a1]", "one voice message is one message");
        assert_eq!(parts(&[&a, &b], false), "p[a1] p/a2[a2]", "two are two, in the order they were sent");
        assert_eq!(parts(&[&a], true), "p[] p/a1[a1]", "the words written with one come first");
        assert_eq!(parts(&[&a, &photo], false), "p[f1] p/a1[a1]", "a photo does not take the audio away");
        assert_eq!(parts(&[&a, &pdf, &b, &photo], true), "p[d1+f1] p/a1[a1] p/a2[a2]", "a bit of everything");
        assert_eq!(parts(&[&pdf, &photo], true), "p[d1+f1]", "files with no audio stay together");
    }

    #[test]
    fn ato_finds_the_voice_note_and_its_transcript() {
        let page: Value = serde_json::from_str(r#"{"value":[{"MessageId":"m1","Attachments":[
            {"MessageAttachmentId":"a0","FileName":"foto.jpg","ContentType":"image/jpeg","StorageFileId":"s0"},
            {"MessageAttachmentId":"a1","FileName":"audio.ogg","ContentType":"audio/ogg","SizeBytes":5120,
             "StorageFileId":"s1","DurationSeconds":12.4,"TranscriptionStatusType":"Completed",
             "TranscriptText":"  Oi, meu acesso não abre  "}]}]}"#).unwrap();
        let note = ato_voice_note(&page).expect("a voice note");
        assert_eq!(note.storage_file_id, "s1");
        assert_eq!(note.transcript_status, "ready");
        assert_eq!(note.transcript.as_deref(), Some("Oi, meu acesso não abre"));
        assert_eq!(note.duration_seconds, Some(12.4));
        let none: Value = serde_json::from_str(r#"{"value":[{"Attachments":[]}]}"#).unwrap();
        assert!(ato_voice_note(&none).is_none());
    }

    #[test]
    fn ato_reads_the_transcription_status_either_way_it_comes() {
        assert_eq!(ato_transcript(Some(&json!(2)), Some("oi")), ("ready", Some("oi".into())));
        assert_eq!(ato_transcript(Some(&json!("Pending")), None), ("pending", None));
        assert_eq!(ato_transcript(Some(&json!("Completed")), Some("  ")), ("none", None));
        assert_eq!(ato_transcript(Some(&json!("Later")), None), ("none", None));
        assert_eq!(ato_transcript(None, None), ("none", None));
    }

    #[test]
    fn ato_lands_a_transcript_on_its_own_attachment() {
        let pending = AtoAudio {
            attachment_id: "A1".into(), storage_file_id: "s1".into(), file_name: "audio.ogg".into(),
            content_type: "audio/ogg".into(), duration_seconds: None,
            transcript_status: "pending", transcript: None,
        };
        let event = json!({"messageAttachmentId":"a1","transcriptionStatusType":2,
                           "transcriptText":"Pode me ligar?","durationSeconds":7});
        let applied = ato_apply_transcribed(&event, &pending).expect("same attachment");
        assert_eq!(applied.transcript.as_deref(), Some("Pode me ligar?"));
        assert_eq!(applied.duration_seconds, Some(7.0));
        let other = AtoAudio { attachment_id: "a2".into(), ..pending };
        assert!(ato_apply_transcribed(&event, &other).is_none());
    }

    #[test]
    fn ato_fetches_a_file_through_the_storage_service() {
        assert_eq!(
            ato_storage_object_url("s1", "t-9"),
            "https://storageservice-api.prd.o.actuar.cloud/StorageObject/GetObject?id=s1&tenantId=t-9"
        );
        assert_eq!(
            ato_object_url(&json!({"Url":"https://cdn.example/x.ogg?sig=1"})).as_deref(),
            Some("https://cdn.example/x.ogg?sig=1")
        );
        assert!(ato_object_url(&json!({"Url":null})).is_none());
        assert!(ato_object_url(&json!({"Url":"file:///etc/passwd"})).is_none());
        assert_eq!(ato_tenant_id(&json!({"PersonId":"p","TenantId":"t-9"})).as_deref(), Some("t-9"));
        assert!(ato_tenant_id(&json!({"TenantId":""})).is_none());
    }

    #[test]
    fn an_ato_upload_answers_the_id_a_message_names() {
        assert_eq!(
            ato_storage_object_id(r#"{"StorageObjectId":"0f3c-9a","Url":null}"#).as_deref(),
            Some("0f3c-9a")
        );
        assert_eq!(ato_storage_object_id(r#"{"StorageObjectId":""}"#), None);
        assert_eq!(ato_storage_object_id("<html>"), None);
    }

    // ── WhatsApp ────────────────────────────────────────────────────────────

    #[test]
    fn whatsapp_events_read_back_the_way_the_bridge_sent_them() {
        let raw = r#"[
            {"type":"message","key":"nabc-1","chat":"~Maria","body":"Oi","tag":null,"ts":1763200000000},
            {"type":"state","state":"qr"},
            {"type":"sent","requestId":"r1"},
            {"type":"sendFailed","requestId":"r2","reason":"could not open Maria"},
            {"type":"settled","chat":"~Maria"},
            {"type":"settled","chat":" "},
            {"type":"settled"},
            {"type":"state","state":"banned"},
            {"type":"message","chat":"no key"},
            {"hello":"world"}
        ]"#;
        let events = whatsapp_events(raw);
        assert_eq!(events.len(), 5);
        assert_eq!(
            events[0],
            WhatsAppEvent::Message {
                key: "nabc-1".into(),
                chat: "~Maria".into(),
                body: "Oi".into(),
                voice: None,
                sent_at_ms: None,
                quiet: false,
                timestamp_ms: 1_763_200_000_000
            }
        );
        assert_eq!(events[1], WhatsAppEvent::State("qr"));
        assert_eq!(events[2], WhatsAppEvent::Sent { request_id: Some("r1".into()) });
        assert_eq!(
            events[3],
            WhatsAppEvent::SendFailed { request_id: Some("r2".into()), reason: "could not open Maria".into() }
        );
        // Read or answered on the phone, by the name its messages carry; a
        // blank or missing chat settles nothing.
        assert_eq!(events[4], WhatsAppEvent::Settled { chat: "~Maria".into() });
    }

    #[test]
    fn the_qr_code_is_taken_only_as_a_png() {
        let code = |image: &str| whatsapp_event(&serde_json::json!({ "type": "code", "image": image }));
        let png = "data:image/png;base64,iVBORw0KGgo=";
        assert_eq!(code(png), Some(WhatsAppEvent::Code { image: png.into() }));
        assert_eq!(code("data:image/svg+xml;base64,PHN2Zz4="), None);
        assert_eq!(code("data:image/png;base64,PHN2Zz4="), None);
        assert_eq!(code("https://example.com/a.png"), None);
        // Nothing that could end the attribute or the script it is put in.
        assert_eq!(code("data:image/png;base64,iVBORw0KGgo=\"onload=\"x"), None);
        assert_eq!(code(&format!("{png}{}", "A".repeat(WHATSAPP_MAX_CODE))), None);
        assert_eq!(whatsapp_event(&serde_json::json!({ "type": "code" })), None);
    }

    #[test]
    fn a_drain_handed_back_as_a_string_is_read_through() {
        let raw = serde_json::to_string(&r#"[{"type":"state","state":"connected"}]"#).unwrap();
        assert_eq!(whatsapp_events(&raw), vec![WhatsAppEvent::State("connected")]);
        assert!(whatsapp_events("null").is_empty());
        assert!(whatsapp_events("not json").is_empty());
    }

    #[test]
    fn whatsapp_names_and_summaries() {
        assert_eq!(whatsapp_display_name("~cato").as_deref(), Some("cato"));
        assert_eq!(whatsapp_display_name(" +55 11 98888-7777 ").as_deref(), Some("+55 11 98888-7777"));
        assert_eq!(whatsapp_display_name(" ~ "), None);
        assert!(whatsapp_is_summary("WhatsApp"));
        assert!(!whatsapp_is_summary("WhatsApp Suporte"));
        assert_eq!(whatsapp_message_id("nabc-1"), "whatsapp:nabc-1");
        assert_eq!(whatsapp_key("whatsapp:nabc-1").as_deref(), Some("nabc-1"));
        assert_eq!(whatsapp_key("whatsapp:"), None);
        assert_eq!(whatsapp_key("mattermost:nabc-1"), None);
    }

    #[test]
    fn a_post_opens_in_the_mattermost_app_by_its_own_scheme() {
        assert_eq!(
            mattermost_app_link("https://team.actuar.group/devs/pl/abc123").as_deref(),
            Some("mattermost://team.actuar.group/devs/pl/abc123")
        );
        assert_eq!(
            mattermost_app_link("http://localhost:8065/chat/devs/pl/abc123").as_deref(),
            Some("mattermost://localhost:8065/chat/devs/pl/abc123")
        );
        assert_eq!(mattermost_app_link("file:///etc/hosts"), None);
        assert_eq!(mattermost_app_link("https:///devs/pl/abc123"), None);
        assert_eq!(mattermost_app_link("devs/pl/abc123"), None);
    }

    #[test]
    fn the_picked_application_gets_an_address_it_can_open() {
        let link = "https://team.actuar.group/devs/pl/abc123";
        let app = Some("mattermost://team.actuar.group/devs/pl/abc123");
        assert_eq!(mattermost_address_for("Mattermost", link).as_deref(), app);
        assert_eq!(mattermost_address_for("com.mattermost.Desktop", link).as_deref(), app);
        assert_eq!(mattermost_address_for("msedge", link).as_deref(), Some(link));
        assert_eq!(mattermost_address_for("google-chrome", link).as_deref(), Some(link));
        assert_eq!(mattermost_address_for("notepad", link), None);
        assert_eq!(mattermost_address_for("", link), None);
    }

    #[test]
    fn the_hidden_page_stays_on_whatsapp() {
        assert!(whatsapp_keeps_in_webview("https://web.whatsapp.com/"));
        assert!(whatsapp_keeps_in_webview("https://mmg.whatsapp.net/v/t62/abc"));
        assert!(whatsapp_keeps_in_webview("https://www.whatsapp.com/download"));
        assert!(whatsapp_keeps_in_webview("about:blank"));
        assert!(whatsapp_keeps_in_webview("blob:https://web.whatsapp.com/1234"));
        assert!(!whatsapp_keeps_in_webview("http://web.whatsapp.com/"));
        assert!(!whatsapp_keeps_in_webview("https://web.whatsapp.com.evil.net/"));
        assert!(!whatsapp_keeps_in_webview("https://notwhatsapp.com/"));
        assert!(!whatsapp_keeps_in_webview("https://evil.net/@web.whatsapp.com"));
        assert!(!whatsapp_keeps_in_webview("https://example.com/"));
    }

    #[test]
    fn a_whatsapp_voice_message_reads_back_with_what_its_player_needs() {
        let raw = r#"[
            {"type":"resuming"},
            {"type":"message","key":"k1","chat":"Equipe","body":"João: 🎤 (0:07)","ts":1763200000500,
             "at":1763199999000,"quiet":true,
             "voice":{"id":"false_55@c.us_A","mime":"audio/ogg; codecs=opus","seconds":7,"from":"~João"}},
            {"type":"message","key":"k2","chat":"Maria","body":"x","ts":1000,"at":null,"quiet":false,
             "voice":{"id":" ","mime":"audio/ogg"}},
            {"type":"message","key":"k3","chat":"Maria","body":"","ts":1000,"voice":{"id":"v","seconds":null,"from":null}},
            {"type":"media","requestId":"m1","mime":"audio/ogg","base64":"T2dnUw=="},
            {"type":"mediaFailed","requestId":"m2","reason":"took too long"},
            {"type":"media","base64":"T2dnUw=="},
            {"type":"caughtUp"}
        ]"#;
        let events = whatsapp_events(raw);
        assert_eq!(events.len(), 7);
        assert_eq!(events[0], WhatsAppEvent::Resuming);
        assert_eq!(
            events[1],
            WhatsAppEvent::Message {
                key: "k1".into(),
                chat: "Equipe".into(),
                body: "João: 🎤 (0:07)".into(),
                timestamp_ms: 1_763_200_000_500,
                voice: Some(WhatsAppVoice {
                    id: "false_55@c.us_A".into(),
                    mime: "audio/ogg; codecs=opus".into(),
                    seconds: Some(7.0),
                    from: Some("João".into()),
                }),
                sent_at_ms: Some(1_763_199_999_000),
                quiet: true,
            }
        );
        // One nothing can be asked for is words.
        assert!(matches!(&events[2], WhatsAppEvent::Message { voice: None, sent_at_ms: None, quiet: false, .. }));
        assert!(matches!(&events[3], WhatsAppEvent::Message { voice: Some(v), .. }
            if v.id == "v" && v.seconds.is_none() && v.from.is_none()));
        assert!(matches!(&events[4], WhatsAppEvent::Media { base64, .. }
            if base64_decode(base64).as_deref() == Some(b"OggS")));
        assert_eq!(events[5], WhatsAppEvent::MediaFailed { request_id: "m2".into(), reason: "took too long".into() });
        assert_eq!(events[6], WhatsAppEvent::CaughtUp);
    }

    #[test]
    fn base64_matches_the_standard() {
        let all: Vec<u8> = (0..=255).collect();
        assert_eq!(base64_decode(&base64_encode(&all)), Some(all));
        assert_eq!(base64_decode("//4A"), Some(vec![0xff, 0xfe, 0x00]));
        assert_eq!(base64_decode("no base64!"), None);
        assert_eq!(base64_encode(b""), "");
        assert_eq!(base64_encode(b"f"), "Zg==");
        assert_eq!(base64_encode(b"fo"), "Zm8=");
        assert_eq!(base64_encode(b"foo"), "Zm9v");
        assert_eq!(base64_encode(b"foobar"), "Zm9vYmFy");
        assert_eq!(base64_encode(&[0xff, 0xfe, 0x00]), "//4A");
    }

    // Frames captured off the real SupportHub on 2026-11-15, conversation #323.
    // The same cases as tests/AtoRulesTests.swift.
    const WORKSPACE: &str = "019fcd42-9db6-7e62-88b1-ffa24983e487";
    const ME: &str = "01a17db4-ee0d-7819-b69a-0569e6ab2c67";
    const MY_QUEUE: &str = "01a1d1ba-c280-73ae-b633-e87c4460c83d";
    const OTHER_QUEUE: &str = "01a1d1bb-0619-7fee-928a-8d114ad49c8e";
    const COLLEAGUE: &str = "01a17db4-f2ee-7929-88e7-d5fc396a50bd";

    fn me() -> Vec<AtoMembership> {
        ato_memberships(&serde_json::json!([{
            "AgentId": ME, "WorkspaceId": WORKSPACE, "WorkspaceName": "Atendimento WhatsApp",
            "DisplayName": "Caua Toledo", "QueueIds": [MY_QUEUE]
        }]))
    }

    fn update(status: i64, assigned: Option<&str>, queue: Option<&str>, sender: i64) -> AtoUpdate {
        AtoUpdate::from_value(&serde_json::json!({
            "conversationId": "052278c9-80c1-4b5c-8b16-35ad0966cb14",
            "workspaceId": WORKSPACE,
            "contactId": "6b31de8c-a7f2-4789-a3f2-3956090a830e",
            "statusType": status,
            "assignedToAgentId": assigned,
            "queueId": queue,
            "lastMessageOnUtc": "2026-11-15T19:33:53Z",
            "lastMessagePreview": "Oi",
            "lastMessageSenderType": sender,
            "unansweredCount": 82
        }))
        .unwrap()
    }

    fn all_views() -> AtoViews {
        use AtoInboxView::*;
        [Mine, Pending, Mentions, ReclameAqui, Following].into_iter().collect()
    }

    fn ato_should_notify_t(update: &AtoUpdate, m: &[AtoMembership]) -> bool {
        let none = std::collections::HashSet::new();
        ato_should_notify(update, m, &none, &none, &all_views())
    }

    #[test]
    fn ato_a_conversation_you_answered_is_yours() {
        let m = me();
        let answering: std::collections::HashSet<String> =
            ["052278c9-80c1-4b5c-8b16-35ad0966cb14".to_string()].into_iter().collect();
        // #323 on 2026-11-16: unassigned, in Sistema, answered by you.
        let nobody = std::collections::HashSet::new();
        assert!(ato_should_notify(&update(1, None, Some(OTHER_QUEUE), 1), &m, &answering, &nobody, &all_views()));
        assert!(!ato_should_notify_t(&update(1, None, Some(OTHER_QUEUE), 1), &m));
        assert!(!ato_should_notify(
            &update(1, Some(COLLEAGUE), Some(OTHER_QUEUE), 1), &m, &answering, &nobody, &all_views()
        ));

        let mut mine = update(1, None, Some(OTHER_QUEUE), ATO_SENDER_AGENT);
        mine.last_message_sender_id = Some(ME.to_string());
        assert_eq!(ato_engagement(&mine, &m), AtoEngagement::Engage);
        let mut theirs = mine.clone();
        theirs.last_message_sender_id = Some(COLLEAGUE.to_string());
        assert_eq!(ato_engagement(&theirs, &m), AtoEngagement::Keep);
        assert_eq!(ato_engagement(&update(1, Some(COLLEAGUE), None, 1), &m), AtoEngagement::Release);
        assert_eq!(ato_engagement(&update(4, None, None, 1), &m), AtoEngagement::Release);
        assert_eq!(ato_engagement(&update(1, None, Some(OTHER_QUEUE), 1), &m), AtoEngagement::Keep);

        assert!(ato_settles(&mine), "your reply from the console settles what was waiting");
        assert!(ato_settles(&theirs), "so does a colleague's");
        assert!(ato_settles(&update(4, None, None, 1)), "and closing the conversation");
        assert!(ato_settles(&update(5, None, None, 1)), "or archiving it");
        assert!(!ato_settles(&update(1, None, None, 3)), "not the bot answering");
        assert!(!ato_settles(&update(1, None, None, 4)), "nor the AI");
        assert!(!ato_settles(&update(1, None, None, 1)), "nor the customer writing again");
        assert!(!ato_settles(&update(1, Some(COLLEAGUE), None, 1)), "nor a colleague merely being assigned");

        let none = std::collections::HashSet::new();
        let ask = |u: &AtoUpdate, e: &std::collections::HashSet<String>, c: &std::collections::HashSet<String>| {
            ato_needs_answerer_lookup(u, &m, e, c, true)
        };
        assert!(ask(&update(1, None, Some(OTHER_QUEUE), 1), &none, &none));
        assert!(!ask(&update(1, None, Some(OTHER_QUEUE), 1), &none, &answering));
        assert!(!ask(&update(1, None, Some(OTHER_QUEUE), 1), &answering, &none));
        assert!(!ask(&update(1, None, Some(MY_QUEUE), 1), &none, &none));
        assert!(!ask(&update(1, Some(COLLEAGUE), None, 1), &none, &none));
        assert!(!ask(&update(1, None, Some(OTHER_QUEUE), 3), &none, &none));
        assert!(!ask(&update(4, None, Some(OTHER_QUEUE), 1), &none, &none));
        // No lookup while Minha caixa is off: it could only make it yours.
        assert!(!ato_needs_answerer_lookup(&update(1, None, Some(OTHER_QUEUE), 1), &m, &none, &none, false));
    }

    const C323: &str = "052278c9-80c1-4b5c-8b16-35ad0966cb14";

    fn set(ids: &[&str]) -> std::collections::HashSet<String> {
        ids.iter().map(|id| id.to_string()).collect()
    }

    fn views(list: &[AtoInboxView]) -> AtoViews {
        list.iter().copied().collect()
    }

    #[test]
    fn ato_notifies_only_on_the_lists_you_chose() {
        use AtoInboxView::*;
        let m = me();
        let none = set(&[]);
        let c = set(&[C323]);
        let defaults = views(&AtoInboxView::DEFAULTS);
        assert_eq!(defaults, views(&[Mine, Mentions]));

        assert_eq!(ato_views(&update(1, Some(ME), Some(MY_QUEUE), 1), &m, &none, &none), views(&[Mine]));
        assert_eq!(ato_views(&update(1, None, Some(MY_QUEUE), 1), &m, &none, &none), views(&[Pending]));
        assert_eq!(ato_views(&update(1, None, Some(OTHER_QUEUE), 1), &m, &c, &none), views(&[Mine]));
        assert_eq!(ato_views(&update(1, Some(COLLEAGUE), Some(MY_QUEUE), 1), &m, &none, &c), views(&[Following]));
        assert_eq!(ato_views(&update(1, Some(ME), None, 1), &m, &none, &c), views(&[Mine, Following]));
        assert!(ato_views(&update(1, Some(COLLEAGUE), Some(MY_QUEUE), 1), &m, &none, &none).is_empty());

        let notify = |u: &AtoUpdate, enabled: &[AtoInboxView], engaged: &std::collections::HashSet<String>,
                      following: &std::collections::HashSet<String>| {
            ato_should_notify(u, &m, engaged, following, &views(enabled))
        };
        assert!(notify(&update(1, Some(ME), None, 1), &[Mine], &none, &none));
        assert!(!notify(&update(1, Some(ME), None, 1), &[Pending, Following], &none, &none));
        // The report that started this: a team's queue ringing for everyone in it.
        assert!(!notify(&update(1, None, Some(MY_QUEUE), 1), &AtoInboxView::DEFAULTS, &none, &none));
        assert!(notify(&update(1, None, Some(MY_QUEUE), 1), &[Pending], &none, &none));
        assert!(!notify(&update(1, None, Some(OTHER_QUEUE), 1), &[Pending], &c, &none));
        assert!(notify(&update(1, Some(COLLEAGUE), None, 1), &[Following], &none, &c));
        assert!(!notify(&update(1, Some(COLLEAGUE), None, 1), &AtoInboxView::DEFAULTS, &none, &c));
        assert!(!notify(&update(1, Some(COLLEAGUE), None, 3), &[Following], &none, &c));
        assert!(!notify(&update(1, Some(ME), None, 1), &[], &none, &none));
    }

    #[test]
    fn ato_mentions_are_yours_only_when_they_name_you() {
        let m = me();
        let mention = |v: serde_json::Value| AtoMention::from_value(&v);
        assert!(ato_mention_is_for_me(
            &mention(serde_json::json!({"conversationId": C323, "workspaceId": WORKSPACE,
                                         "mentionedAgentId": ME.to_uppercase(), "messageId": "m9"})),
            &m
        ));
        assert!(!ato_mention_is_for_me(
            &mention(serde_json::json!({"conversationId": C323, "mentionedAgentId": COLLEAGUE})), &m
        ));
        assert!(!ato_mention_is_for_me(
            &mention(serde_json::json!({"conversationId": C323,
                                         "workspaceId": "11111111-1111-1111-1111-111111111111",
                                         "mentionedAgentId": ME})),
            &m
        ));
        assert!(!ato_mention_is_for_me(&mention(serde_json::json!({"conversationId": C323})), &m));

        let row = ato_first_mention(&serde_json::json!({"value": [{
            "MessageMentionId": "MM-1", "MessageId": "m9", "StatusType": "Unseen",
            "Message": {"Body": "@Caua pode ver esse?", "SenderId": COLLEAGUE},
            "Conversation": {"ContactId": "6b31de8c-a7f2-4789-a3f2-3956090a830e"}
        }]}))
        .unwrap();
        assert_eq!(row.body.as_deref(), Some("@Caua pode ver esse?"));
        assert_eq!(row.sender_id.as_deref(), Some(COLLEAGUE));
        assert_eq!(row.contact_id.as_deref(), Some("6b31de8c-a7f2-4789-a3f2-3956090a830e"));
        assert_eq!(
            ato_mention_message_id(&mention(serde_json::json!({"conversationId": C323, "messageId": "m9"})), Some(&row)),
            "ato-mention:mm-1"
        );
        assert!(ato_mention_url(ME, C323).contains(&percent_encode(&format!(
            "MentionedAgentId eq {ME} and ConversationId eq {C323}"
        ))));
    }

    #[test]
    fn ato_reclame_aqui_notices_come_off_your_own_bell() {
        let m = me();
        let bell = |kind: i64, agent: &str, details: Option<&str>| {
            AtoBellEntry::from_value(&serde_json::json!({
                "notificationId": "n1", "workspaceId": WORKSPACE, "agentId": agent,
                "type": kind, "conversationId": C323, "detailsJson": details
            }))
        };
        let notice = |e: &AtoBellEntry| {
            ato_complaint_notice(e, &m).map(|n| (n.kind as i64, n.external_id))
        };
        let details = Some(r#"{"externalId":151234}"#);
        assert_eq!(notice(&bell(17, ME, details)), Some((17, Some("151234".to_string()))));
        assert_eq!(notice(&bell(23, ME, details)), Some((23, Some("151234".to_string()))));
        assert_eq!(notice(&bell(20, ME, details)).map(|n| n.0), Some(20));
        assert_eq!(notice(&bell(21, ME, details)).map(|n| n.0), Some(21));
        assert_eq!(notice(&bell(19, ME, None)), Some((19, None)));
        assert_eq!(notice(&bell(17, COLLEAGUE, details)), None);
        assert_eq!(notice(&bell(2, ME, details)), None);
        assert_eq!(notice(&bell(1, ME, details)), None);
        assert_eq!(ato_external_id(Some(r#"{"externalId":" 99 "}"#)).as_deref(), Some("99"));
        assert_eq!(ato_complaint_message_id(&bell(17, ME, details)), ato_complaint_message_id(&bell(17, ME, details)));
        assert_eq!(AtoComplaintKind::New.sentence(), "New complaint on Reclame AQUI");
    }

    #[test]
    fn ato_follow_changes_replace_what_was_known() {
        let m = me();
        let change = |followers: serde_json::Value| {
            ato_follows(&serde_json::json!({"conversationId": C323.to_uppercase(), "followers": followers}), &m)
        };
        assert_eq!(
            change(serde_json::json!([{"agentId": COLLEAGUE}, {"agentId": ME}])),
            Some((C323.to_string(), true))
        );
        assert_eq!(change(serde_json::json!([{"agentId": COLLEAGUE}])), Some((C323.to_string(), false)));
        assert_eq!(change(serde_json::json!([])), Some((C323.to_string(), false)));
        assert!(ato_following_url(WORKSPACE, ME).contains(&percent_encode(&format!(
            "WorkspaceId eq {WORKSPACE} and StatusType ne 'Closed' and StatusType ne 'Archived' \
             and AgentStates/any(s: s/AgentId eq {ME} and s/FollowingSinceUtc ne null)"
        ))));
    }

    #[test]
    fn ato_notifies_only_on_what_is_yours() {
        let m = me();
        assert_eq!(m.len(), 1);
        assert!(ato_should_notify_t(&update(1, Some(ME), Some(OTHER_QUEUE), 1), &m));
        assert!(ato_should_notify_t(&update(1, None, Some(MY_QUEUE), 1), &m));
        // The captured #323: waiting in Sistema, which is not yours.
        assert!(!ato_should_notify_t(&update(1, None, Some(OTHER_QUEUE), 1), &m));
        assert!(!ato_should_notify_t(&update(1, Some(COLLEAGUE), Some(MY_QUEUE), 1), &m));
        assert!(!ato_should_notify_t(&update(1, None, None, 1), &m));
        assert!(ato_should_notify_t(&update(1, Some(&ME.to_uppercase()), None, 1), &m));
        assert!(!ato_should_notify_t(&update(1, Some(ME), None, 1), &[]));
    }

    #[test]
    fn ato_ignores_everyone_but_the_customer_and_finished_conversations() {
        let m = me();
        for sender in [2, 3, 4] {
            assert!(!ato_should_notify_t(&update(1, Some(ME), None, sender), &m));
        }
        assert!(!ato_should_notify_t(&update(4, Some(ME), None, 1), &m));
        assert!(!ato_should_notify_t(&update(5, Some(ME), None, 1), &m));
        assert!(ato_should_notify_t(&update(3, Some(ME), None, 1), &m));
    }

    #[test]
    fn ato_repeats_share_an_id_and_names_lose_the_tilde() {
        let a = update(1, Some(ME), None, 1);
        let b = update(1, None, Some(MY_QUEUE), 1);
        assert_eq!(ato_message_id(&a), ato_message_id(&b));
        assert_eq!(ato_display_name(Some("~cato")).as_deref(), Some("cato"));
        assert_eq!(ato_display_name(Some(" ~ ")), None);
        assert_eq!(ato_display_name(None), None);
    }

    #[test]
    fn ato_password_digest_matches_the_panel() {
        // md5("ana@example.com" + "segredo"), with the email lowercased first.
        assert_eq!(
            ato_password_digest(" Ana@Example.com ", "segredo"),
            ato_password_digest("ana@example.com", "segredo")
        );
        assert_eq!(ato_password_digest("", ""), "d41d8cd98f00b204e9800998ecf8427e");
    }

    #[test]
    fn ato_reads_a_token_expiry_and_builds_its_addresses() {
        let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJleHAiOjE3OTQ3NzgwMDB9.sig";
        assert_eq!(jwt_expiry_secs(jwt), Some(1_794_778_000));
        assert_eq!(jwt_expiry_secs("opaque"), None);
        assert_eq!(
            ato_hub_url("abc"),
            "wss://supportservice-api.prd.o.actuar.cloud/SupportHub?access_token=abc"
        );
        assert_eq!(
            ato_conversation_link(Some("052278c9")),
            "https://novo.actuar.com/support/workspace?conversation=052278c9"
        );
        assert_eq!(signalr_records("{}\u{1e}{\"type\":6}\u{1e}"), vec!["{}", "{\"type\":6}"]);
    }

    #[test]
    fn normalizes_what_people_paste() {
        assert_eq!(normalized_base("chat.example.com").as_deref(), Some("https://chat.example.com"));
        assert_eq!(normalized_base("https://chat.example.com/").as_deref(), Some("https://chat.example.com"));
        assert_eq!(normalized_base("http://localhost:8065").as_deref(), Some("http://localhost:8065"));
        assert_eq!(normalized_base("   "), None);
        assert_eq!(normalized_base(""), None);
        assert_eq!(normalized_base("https://"), None);
    }

    #[test]
    fn maps_scheme_to_websocket() {
        assert_eq!(websocket_scheme("https://a.b"), "wss://a.b");
        assert_eq!(websocket_scheme("http://a.b"), "ws://a.b");
    }

    #[test]
    fn backoff_rises_and_is_capped() {
        assert_eq!(backoff_delay(0, 0), Duration::from_millis(1_000));
        assert_eq!(backoff_delay(1, 0), Duration::from_millis(2_000));
        assert_eq!(backoff_delay(5, 0), Duration::from_millis(30_000));
        // Never beyond the ceiling plus its own quarter of jitter.
        assert!(backoff_delay(99, u64::MAX) <= Duration::from_millis(30_000 + 7_500));
    }

    #[test]
    fn classifies_mattermost_posts() {
        let none: Vec<String> = vec![];
        let monitored = vec!["deploys".to_string()];

        // Own post.
        assert_eq!(classify_post("me", "me", None, Some("O"), None, None, &[], &none), None);
        // Joins and leaves.
        assert_eq!(
            classify_post("other", "me", Some("system_join_channel"), Some("O"), None, None, &[], &none),
            None
        );
        // Direct and group.
        assert_eq!(classify_post("o", "me", None, Some("D"), None, None, &[], &none), Some(KIND_DIRECT));
        assert_eq!(classify_post("o", "me", None, Some("G"), None, None, &[], &none), Some(KIND_DIRECT));
        // Mentioned in an ordinary channel.
        assert_eq!(
            classify_post("o", "me", None, Some("O"), Some("random"), None, &["me".into()], &none),
            Some(KIND_MENTION)
        );
        // A monitored channel, by internal name and by display name.
        assert_eq!(
            classify_post("o", "me", None, Some("O"), Some("deploys"), None, &[], &monitored),
            Some(KIND_CHANNEL)
        );
        assert_eq!(
            classify_post("o", "me", None, Some("O"), Some("x"), Some("Deploys"), &[], &monitored),
            Some(KIND_CHANNEL)
        );
        // An ordinary message in an ordinary channel: silence.
        assert_eq!(classify_post("o", "me", None, Some("O"), Some("random"), None, &[], &monitored), None);
        // A system message that happens to mention you is still a system message.
        assert_eq!(
            classify_post("o", "me", Some("system_add_to_channel"), Some("O"), None, None, &["me".into()], &none),
            None
        );
    }

    #[test]
    fn decodes_the_nested_json_strings() {
        assert_eq!(decode_nested_json(Some(r#"{"id":"1"}"#)).unwrap()["id"], "1");
        assert!(decode_nested_json(None).is_none());
        assert!(decode_nested_json(Some("not json")).is_none());
    }

    #[test]
    fn a_401_is_not_only_a_wrong_password() {
        let text = |status, id| login_failure(status, id).0;
        assert_eq!(
            text(401, "api.user.login.invalid_credentials_email_username"),
            "Wrong username or password"
        );
        // The four below used to read as a wrong password, which is the one
        // thing none of them is.
        assert!(text(401, "api.user.check_user_mfa.bad_code.app_error").contains("two-factor"));
        assert!(text(401, "mfa.validate_token.authenticate.app_error").contains("two-factor"));
        assert!(text(401, "api.user.check_user_login_attempts.max.app_error").contains("locked"));
        assert!(text(401, "api.user.login.not_verified.app_error").contains("verified"));
        assert!(text(401, "api.user.login.inactive.app_error").contains("deactivated"));
        assert!(text(400, "api.user.login.use_auth_service.app_error").contains("SSO"));
    }

    #[test]
    fn only_a_server_that_might_answer_differently_is_worth_retrying() {
        let fatal = |status, id| login_failure(status, id).1;
        assert!(fatal(401, ""));
        assert!(fatal(403, ""));
        assert!(fatal(404, ""));
        // A rate limit clears itself; an unknown code has not said it will not.
        assert!(!fatal(429, ""));
        assert!(!fatal(503, ""));
        assert_eq!(login_failure(503, "").0, "Server returned 503");
    }

    #[test]
    fn an_unnamed_failure_still_says_something_useful() {
        // A server behind a proxy that answers before Mattermost does sends no
        // id at all, so every branch has to hold with an empty one.
        assert_eq!(login_failure(401, "").0, "Wrong username or password");
        assert_eq!(login_failure(404, "").0, "No Mattermost API at that address");
    }

    /// The audio rows, because this table is the one copy no parity script
    /// compares. A voice note is the whole reason they exist.
    #[test]
    fn audio_declares_itself_as_audio() {
        assert_eq!(mime_for("Voice message.m4a"), "audio/mp4");
        assert_eq!(mime_for("note.WAV"), "audio/wav");
        assert_eq!(mime_for("clip.opus"), "audio/ogg");
        assert_eq!(mime_for("shot.png"), "image/png");
        // Deliberately not audio: every MIME table calls it video, so a clip
        // named this way is delivered as one. The recorder writes WAV instead.
        assert_eq!(mime_for("clip.webm"), "application/octet-stream");
        assert_eq!(mime_for("no-extension"), "application/octet-stream");
    }

    /// A clip declared as bytes arrives as a file to download, not as something
    /// to press play on.
    #[test]
    fn video_declares_itself_as_video() {
        assert_eq!(mime_for("Demo.MP4"), "video/mp4");
        assert_eq!(mime_for("clip.m4v"), "video/x-m4v");
        assert_eq!(mime_for("clip.mov"), "video/quicktime");
        assert_eq!(mime_for("clip.avi"), "video/x-msvideo");
        assert_eq!(mime_for("clip.mkv"), "video/x-matroska");
    }

    #[test]
    fn the_server_says_how_large_a_file_may_be() {
        assert_eq!(max_file_size(&json!({ "MaxFileSize": "104857600" })), Some(104_857_600));
        assert_eq!(max_file_size(&json!({ "MaxFileSize": 52_428_800u64 })), Some(52_428_800));
        assert_eq!(max_file_size(&json!({ "MaxFileSize": "0" })), None);
        assert_eq!(max_file_size(&json!({ "MaxFileSize": "plenty" })), None);
        assert_eq!(max_file_size(&json!({ "Version": "10.5.1" })), None);
        assert_eq!(max_file_size(&Value::Null), None);
    }
}
