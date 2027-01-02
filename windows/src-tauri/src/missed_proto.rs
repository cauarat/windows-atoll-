// What a service still owes this machine: the messages that came while nobody
// was listening — Notchy closed, the computer asleep, the network down.
//
// The twin of MissedMessages.swift and of the missed half of AtoRules.swift.
// Both services speak over a socket, and a socket only says what happens while
// it is open: a voice message sent during lunch used to be nowhere on the
// island, for good. So each client remembers the newest message its service
// has told it about, and every time it connects it asks for what came after.
//
// Nothing here touches the network or the disk. Both languages are held to the
// same cases, in tests/fixtures/missed-messages.json.

use std::collections::{HashMap, HashSet};

use serde_json::Value;

use crate::message_proto::{
    ato_settles, ato_words, iso8601_millis, AtoUpdate, ATO_SENDER_AGENT, ATO_SENDER_CUSTOMER,
    ATO_STATUS_ARCHIVED, ATO_STATUS_CLOSED,
};

/// How far back is still worth telling. Three days covers a weekend.
pub const WINDOW_MS: i64 = 3 * 24 * 3600 * 1000;
/// The most put on the island at once, the newest of them.
pub const LIMIT: usize = 30;
/// When to ask after connecting, in seconds from one attempt to the next. Not
/// at once: a connection that drops again right away costs nothing.
pub const ATTEMPTS: [u64; 4] = [1, 10, 60, 300];
/// A stamp further in the future than this is a broken clock.
const BROKEN_CLOCK_MS: i64 = 600_000;

// ── How far a service had got ────────────────────────────────────────────────

/// `MissedMessages` on the Mac. A moment in time and an account id, nothing
/// anybody said: the one thing about messages that touches the disk.
#[derive(serde::Serialize, serde::Deserialize, Clone, Debug, PartialEq, Eq)]
pub struct Missed {
    pub account: String,
    /// The newest message the service has told us about, by its own clock.
    seen: i64,
    /// Set from connecting until the missed ones are in: what came after this
    /// has not been asked about yet. Kept apart from `seen`, which the live
    /// messages go on moving — a lookup that fails, or is cut short by the app
    /// closing, is still owed next time.
    owed: Option<i64>,
}

impl Missed {
    /// Somebody signing in for the first time is owed nothing: their history
    /// is not news.
    pub fn new(account: &str, now: i64) -> Self {
        Self { account: account.to_string(), seen: now, owed: None }
    }

    /// The connection is up. Answers the moment to ask from.
    pub fn connected(&mut self, now: i64) -> i64 {
        let from = self.owed.unwrap_or(self.seen);
        self.owed = Some(from);
        from.max(now - WINDOW_MS)
    }

    /// A message the service told us about, whoever it was for. True when it
    /// moved anything. A stamp far in the future would hide everything after
    /// it, so it does not count.
    pub fn saw(&mut self, at: i64, now: i64) -> bool {
        if at <= self.seen || at >= now + BROKEN_CLOCK_MS {
            return false;
        }
        self.seen = at;
        true
    }

    /// Everything missed is on the island. True when something was owed.
    pub fn settled(&mut self) -> bool {
        self.owed.take().is_some()
    }
}

// ── Mattermost ───────────────────────────────────────────────────────────────
//
// The live socket says who a message mentions; a channel read afterwards does
// not, so that is worked out from the words. Everything else follows the live
// rules: direct messages, mentions, and the channels chosen in Settings.

/// The most channels read in one go, the latest first.
pub const CHANNEL_LIMIT: usize = 30;

fn text<'a>(value: &'a Value, key: &str) -> &'a str {
    value.get(key).and_then(Value::as_str).unwrap_or_default()
}

fn number(value: &Value, key: &str) -> i64 {
    value.get(key).and_then(Value::as_i64).unwrap_or(0)
}

/// What in a message is you.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Me {
    pub id: String,
    username: String,
    first_name: String,
    /// Your own words, lowercased, from the server's notification settings.
    keywords: Vec<String>,
    answers_to_first_name: bool,
    /// Whether `@channel` and `@all` reach you.
    answers_to_channel: bool,
}

impl Me {
    /// Off `GET /users/me`; None when that is not what it is.
    pub fn from_user(user: &Value) -> Option<Me> {
        let id = text(user, "id");
        let username = text(user, "username");
        if id.is_empty() || username.is_empty() {
            return None;
        }
        let prop = |key: &str| {
            user.get("notify_props").and_then(|props| props.get(key)).and_then(Value::as_str).unwrap_or_default()
        };
        Some(Me {
            id: id.to_string(),
            username: username.to_string(),
            first_name: text(user, "first_name").to_string(),
            keywords: prop("mention_keys")
                .split(',')
                .map(|word| word.trim().to_lowercase())
                .filter(|word| !word.is_empty())
                .collect(),
            answers_to_first_name: prop("first_name") == "true",
            answers_to_channel: prop("channel") != "false",
        })
    }
}

/// A channel to read, and from when: only what was posted after `after`, in
/// the server's milliseconds.
#[derive(Clone, Debug, PartialEq)]
pub struct Reading {
    pub channel: Value,
    pub after: i64,
}

/// Which channels to read, and from when: the ones with something newer than
/// both the last we heard and the last time you looked. A channel that is
/// neither direct nor chosen is read only when the server says it mentioned
/// you.
pub fn mattermost_readings(
    channels: &[Value],
    members: &[Value],
    since: i64,
    monitored: impl Fn(&Value) -> bool,
) -> Vec<Reading> {
    let mut mine: HashMap<&str, &Value> = HashMap::new();
    for member in members {
        mine.entry(text(member, "channel_id")).or_insert(member);
    }
    let mut readings: Vec<Reading> = channels
        .iter()
        .filter_map(|channel| {
            let id = text(channel, "id");
            let member = mine.get(id);
            let after = since.max(member.map(|m| number(m, "last_viewed_at")).unwrap_or(0));
            if id.is_empty() || number(channel, "last_post_at") <= after {
                return None;
            }
            // No row of ours: the server did not say, so the words will.
            let mentioned = member.map(|m| number(m, "mention_count") > 0).unwrap_or(true);
            let direct = matches!(text(channel, "type"), "D" | "G");
            (direct || mentioned || monitored(channel)).then(|| Reading { channel: channel.clone(), after })
        })
        .collect();
    readings.sort_by_key(|reading| std::cmp::Reverse(number(&reading.channel, "last_post_at")));
    readings.truncate(CHANNEL_LIMIT);
    readings
}

/// Whether a message calls you by name, the way the server decides it.
pub fn mattermost_mentions(message: &str, me: &Me) -> bool {
    let words = names(message);
    if words.contains(&format!("@{}", me.username.to_lowercase())) {
        return true;
    }
    if me.answers_to_channel && (words.contains("@channel") || words.contains("@all")) {
        return true;
    }
    if me.answers_to_first_name && stands_alone(message, &me.first_name) {
        return true;
    }
    me.keywords.iter().any(|word| stands_alone(message, word))
}

/// The `@names` in a message, lowercased. A name may hold dots and dashes, and
/// a sentence may end right after one: `@ana.` is Ana.
fn names(message: &str) -> HashSet<String> {
    let mut found = HashSet::new();
    let mut current: Option<String> = None;
    let close = |current: &mut Option<String>, found: &mut HashSet<String>| {
        let Some(name) = current.take() else { return };
        found.insert(name.trim_end_matches(['.', '-', '_']).to_string());
        found.insert(name);
    };
    for character in message.to_lowercase().chars() {
        if character == '@' {
            close(&mut current, &mut found);
            current = Some("@".to_string());
        } else if character.is_alphanumeric() || matches!(character, '.' | '-' | '_') {
            if let Some(name) = current.as_mut() {
                name.push(character);
            }
        } else {
            close(&mut current, &mut found);
        }
    }
    close(&mut current, &mut found);
    found
}

/// A word or a phrase standing on its own, whatever its case. After an `@` it
/// is the start of somebody's name: `@ana.lima` does not call Ana Souza.
fn stands_alone(message: &str, phrase: &str) -> bool {
    let message = message.to_lowercase();
    let phrase = phrase.trim().to_lowercase();
    if phrase.is_empty() {
        return false;
    }
    let is_word = |c: char| c.is_alphanumeric() || c == '_';
    message.match_indices(&phrase).any(|(start, found)| {
        let before = message[..start].chars().next_back();
        let after = message[start + found.len()..].chars().next();
        before != Some('@') && !before.is_some_and(is_word) && !after.is_some_and(is_word)
    })
}

/// One post, as far as choosing it needs.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Post {
    pub id: String,
    pub author: String,
    pub created_at: i64,
    pub deleted_at: i64,
    /// Yours, sent to test the whole chain: treated as somebody else's.
    pub self_test: bool,
}

/// The posts of one channel still waiting for an answer, oldest first: after
/// `after`, not deleted, and not from before your own last word there — that
/// one answered them.
pub fn mattermost_waiting(posts: &[Post], after: i64, me: &str) -> Vec<String> {
    let mine = |post: &Post| post.author == me && !post.self_test;
    let answered = posts.iter().filter(|post| mine(post)).map(|post| post.created_at).max().unwrap_or(0);
    let mut waiting: Vec<&Post> = posts
        .iter()
        .filter(|post| post.created_at > after.max(answered) && post.deleted_at == 0 && !mine(post))
        .collect();
    waiting.sort_by(|a, b| (a.created_at, &a.id).cmp(&(b.created_at, &b.id)));
    waiting.into_iter().map(|post| post.id.clone()).collect()
}

// ── Ato ──────────────────────────────────────────────────────────────────────

/// The most conversations looked into after a reconnection, the latest first:
/// each one is asked about by id.
pub const ATO_CONVERSATION_LIMIT: usize = 25;

/// A moment as OData takes it.
pub fn iso8601(ms: i64) -> String {
    let days = ms.div_euclid(86_400_000);
    let left = ms.rem_euclid(86_400_000);
    // Howard Hinnant's `civil_from_days`, the way back from `iso8601_millis`.
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = yoe + era * 400 + i64::from(month <= 2);
    format!(
        "{year:04}-{month:02}-{day:02}T{:02}:{:02}:{:02}.{:03}Z",
        left / 3_600_000,
        left / 60_000 % 60,
        left / 1_000 % 60,
        left % 1_000
    )
}

/// The open conversations of one workspace that have had a message since
/// `since`, newest first, with the fields an update on the hub carries.
///
/// Without `since` it is the same list whatever its age, for a service that
/// will not filter by time: what is old is then left out here.
pub fn ato_conversations_query(workspace_id: &str, since: Option<i64>) -> Vec<(&'static str, String)> {
    let after = since.map(|ms| format!(" and LastMessageOnUtc gt {}", iso8601(ms))).unwrap_or_default();
    vec![
        (
            "$filter",
            format!(
                "WorkspaceId eq {workspace_id} and StatusType ne 'Closed' and StatusType ne 'Archived'{after}"
            ),
        ),
        ("$orderby", "LastMessageOnUtc desc".to_string()),
        (
            "$select",
            "ConversationId,Number,ContactId,StatusType,AssignedToAgentId,QueueId,\
             LastMessageOnUtc,LastMessagePreview,LastMessageSenderType"
                .to_string(),
        ),
        ("$top", "200".to_string()),
    ]
}

/// A page of conversations as the updates the hub would have sent for them, so
/// the same rules decide which are yours.
pub fn ato_conversations(rows: &[Value], workspace_id: &str) -> Vec<AtoUpdate> {
    // An enum as OData spells it out, or as the number the hub uses.
    let named = |row: &Value, key: &str, names: &[(&str, i64)]| {
        let value = row.get(key)?;
        value.as_i64().or_else(|| {
            let name = value.as_str()?;
            names.iter().find(|(known, _)| known.eq_ignore_ascii_case(name)).map(|(_, number)| *number)
        })
    };
    let said = |row: &Value, key: &str| Some(text(row, key).trim().to_string()).filter(|v| !v.is_empty());
    rows.iter()
        .filter_map(|row| {
            Some(AtoUpdate {
                conversation_id: said(row, "ConversationId")?,
                workspace_id: Some(workspace_id.to_string()),
                contact_id: said(row, "ContactId"),
                status_type: named(
                    row,
                    "StatusType",
                    &[
                        ("Open", 1),
                        ("WaitingCustomer", 2),
                        ("WaitingAgent", 3),
                        ("Closed", ATO_STATUS_CLOSED),
                        ("Archived", ATO_STATUS_ARCHIVED),
                    ],
                ),
                assigned_to_agent_id: said(row, "AssignedToAgentId"),
                queue_id: said(row, "QueueId"),
                last_message_on_utc: said(row, "LastMessageOnUtc"),
                last_message_preview: said(row, "LastMessagePreview"),
                last_message_sender_type: named(
                    row,
                    "LastMessageSenderType",
                    &[("Customer", ATO_SENDER_CUSTOMER), ("Agent", ATO_SENDER_AGENT), ("System", 3), ("Ai", 4)],
                ),
                last_message_sender_id: None,
            })
        })
        .collect()
}

fn ato_told_by_customer(conversation: &AtoUpdate, on: Option<&str>, preview: Option<&str>) -> AtoUpdate {
    AtoUpdate {
        last_message_on_utc: on.map(str::to_string),
        last_message_preview: preview.map(str::to_string),
        last_message_sender_type: Some(ATO_SENDER_CUSTOMER),
        last_message_sender_id: None,
        ..conversation.clone()
    }
}

/// A conversation found after the fact, as the update its customer's message
/// made at the time — or None when nothing in it is waiting.
///
/// Live, that update says the customer spoke last. Asked later, the bot's
/// out-of-hours reply may have come after them, and the customer is still
/// waiting exactly as before. An agent having spoken last settles it.
pub fn ato_as_it_arrived(conversation: &AtoUpdate, since: i64) -> Option<AtoUpdate> {
    let last = conversation.last_message_on_utc.as_deref().and_then(iso8601_millis)?;
    (!ato_settles(conversation) && last > since).then(|| {
        ato_told_by_customer(
            conversation,
            conversation.last_message_on_utc.as_deref(),
            conversation.last_message_preview.as_deref(),
        )
    })
}

/// The last things anybody said in a conversation, with their files: enough to
/// find what the customer said since somebody last answered.
pub fn ato_messages_query(conversation_id: &str) -> Vec<(&'static str, String)> {
    vec![
        ("$filter", format!("ConversationId eq {conversation_id}")),
        ("$orderby", "AddedOnUtc desc".to_string()),
        ("$top", "30".to_string()),
        ("$expand", "Attachments".to_string()),
    ]
}

/// The customer's messages nobody has answered or read, oldest first, each
/// with the update it would have made: after `since`, after the last thing an
/// agent told them, and after the conversation was last opened in the console.
///
/// The newest one, when it is the conversation's last message, keeps the
/// conversation's own stamp and preview. That is what the hub repeats on every
/// later change, so a repeat is known for one.
pub fn ato_missed_messages(
    conversation: &AtoUpdate,
    rows: &[Value],
    since: i64,
    read_at: Option<i64>,
) -> Vec<(Value, AtoUpdate)> {
    let by = |row: &Value, who: &str| text(row, "SenderType").eq_ignore_ascii_case(who);
    let added = |row: &Value| iso8601_millis(text(row, "AddedOnUtc"));
    let answered = rows
        .iter()
        .filter(|row| by(row, "Agent") && !text(row, "VisibilityType").eq_ignore_ascii_case("Internal"))
        .filter_map(added)
        .max();
    let after = since.max(read_at.unwrap_or(i64::MIN)).max(answered.unwrap_or(i64::MIN));
    let mut waiting: Vec<(&Value, i64)> = rows
        .iter()
        .filter(|row| by(row, "Customer"))
        .filter_map(|row| Some((row, added(row)?)))
        .filter(|(_, at)| *at > after)
        .collect();
    waiting.sort_by_key(|(_, at)| *at);

    let last = waiting.len().saturating_sub(1);
    waiting
        .into_iter()
        .enumerate()
        .map(|(index, (row, _))| {
            let stamp = row.get("AddedOnUtc").and_then(Value::as_str);
            let is_last = index == last
                && conversation.last_message_sender_type == Some(ATO_SENDER_CUSTOMER)
                && same_stamp(stamp, conversation.last_message_on_utc.as_deref(), 5_000);
            let words = text(row, "Body").trim();
            let preview = if !words.is_empty() {
                Some(words)
            } else if is_last {
                conversation.last_message_preview.as_deref()
            } else {
                None
            };
            let on = if is_last { conversation.last_message_on_utc.as_deref() } else { stamp };
            (row.clone(), ato_told_by_customer(conversation, on, preview))
        })
        .collect()
}

/// A message the island already holds, as far as knowing it again needs.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Told {
    pub conversation_id: String,
    pub at: i64,
    pub text: Option<String>,
    pub file_ids: Vec<String>,
}

/// Whether a missed message is one the island was told about after all: the
/// hub came back while the question was out. The same file is the same
/// message; without files, the same words at the same time.
pub fn is_told(held: &Told, update: &AtoUpdate, file_ids: &[String]) -> bool {
    if !held.conversation_id.eq_ignore_ascii_case(&update.conversation_id) {
        return false;
    }
    if !held.file_ids.is_empty() && !file_ids.is_empty() {
        return held.file_ids.iter().any(|id| file_ids.contains(id));
    }
    let Some(at) = update.last_message_on_utc.as_deref().and_then(iso8601_millis) else { return false };
    if (at - held.at).abs() > 5_000 {
        return false;
    }
    // A preview may stop short of the whole message.
    let start = |words: &str| -> String {
        words.trim_matches(|c: char| c == '…' || c == '.' || c.is_whitespace()).chars().take(60).collect()
    };
    let mine = ato_words(update.last_message_preview.as_deref()).as_deref().map(start);
    let theirs = held.text.as_deref().map(start);
    match (mine, theirs) {
        (Some(mine), Some(theirs)) => mine.starts_with(&theirs) || theirs.starts_with(&mine),
        (None, None) => true,
        _ => false,
    }
}

/// Two milliseconds, for stamps of one moment written with more digits or
/// fewer.
pub const SAME_MOMENT_MS: i64 = 2;

/// Whether two stamps are the same moment, however many digits each was
/// written with.
pub fn same_stamp(a: Option<&str>, b: Option<&str>, within_ms: i64) -> bool {
    if a == b {
        return true;
    }
    match (a.and_then(iso8601_millis), b.and_then(iso8601_millis)) {
        (Some(a), Some(b)) => (a - b).abs() <= within_ms,
        _ => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The cases the Swift rules are held to as well.
    fn fixture() -> Value {
        serde_json::from_str(include_str!("../../../tests/fixtures/missed-messages.json")).unwrap()
    }

    fn list<'a>(value: &'a Value, key: &str) -> &'a Vec<Value> {
        value[key].as_array().unwrap_or_else(|| panic!("no list called {key}"))
    }

    fn strings(value: &Value) -> Vec<String> {
        value.as_array().unwrap().iter().map(|v| v.as_str().unwrap().to_string()).collect()
    }

    #[test]
    fn the_numbers_are_the_macs() {
        let all = fixture();
        assert_eq!(all["window"].as_i64(), Some(WINDOW_MS));
        assert_eq!(all["limit"].as_u64(), Some(LIMIT as u64));
        let attempts: Vec<u64> = list(&all, "attempts").iter().map(|v| v.as_u64().unwrap()).collect();
        assert_eq!(attempts, ATTEMPTS);
    }

    #[test]
    fn what_is_owed_is_asked_for_until_it_is_in() {
        for case in list(&fixture(), "ledger") {
            let mut missed = Missed::new("me", case["created"].as_i64().unwrap());
            for step in list(case, "steps") {
                if let Some(at) = step["saw"].as_i64() {
                    missed.saw(at, step["now"].as_i64().unwrap());
                } else if let Some(now) = step["connect"].as_i64() {
                    // Closed and opened again in between: what is on the disk
                    // has to be all there is to it.
                    let kept = serde_json::to_vec(&missed).unwrap();
                    missed = serde_json::from_slice(&kept).unwrap();
                    assert_eq!(missed.connected(now), step["from"].as_i64().unwrap(), "{}", case["what"]);
                } else {
                    assert!(missed.settled());
                }
            }
        }
    }

    #[test]
    fn mattermost_channels_worth_reading() {
        let all = fixture();
        let part = &all["mattermost"];
        let monitored = strings(&part["monitored"]);
        let found: Vec<String> = mattermost_readings(
            list(part, "channels"),
            list(part, "members"),
            part["since"].as_i64().unwrap(),
            |channel| monitored.iter().any(|name| name == text(channel, "name")),
        )
        .iter()
        .map(|reading| format!("{}>{}", text(&reading.channel, "id"), reading.after))
        .collect();
        assert_eq!(found, strings(&part["readings"]));
    }

    #[test]
    fn mattermost_calls_you_by_name() {
        let all = fixture();
        let part = &all["mattermost"];
        let me = Me::from_user(&part["me"]).unwrap();
        for case in list(part, "mentions") {
            let message = case["text"].as_str().unwrap();
            assert_eq!(mattermost_mentions(message, &me), case["is"].as_bool().unwrap(), "{message}");
        }
    }

    #[test]
    fn mattermost_posts_still_waiting() {
        let all = fixture();
        for case in list(&all["mattermost"], "waiting") {
            let posts: Vec<Post> = list(case, "posts")
                .iter()
                .map(|post| Post {
                    id: text(post, "id").to_string(),
                    author: text(post, "author").to_string(),
                    created_at: number(post, "at"),
                    deleted_at: number(post, "deleted"),
                    self_test: post["selfTest"].as_bool().unwrap_or(false),
                })
                .collect();
            let after = case["after"].as_i64().unwrap();
            assert_eq!(mattermost_waiting(&posts, after, "me"), strings(&case["expect"]), "{}", case["what"]);
        }
    }

    #[test]
    fn ato_asks_for_the_open_conversations_since() {
        let all = fixture();
        let part = &all["ato"];
        let workspace = part["workspace"].as_str().unwrap();
        let since = iso8601_millis(part["since"].as_str().unwrap()).unwrap();
        let filter = |since: Option<i64>| ato_conversations_query(workspace, since)[0].1.clone();
        let always = format!("WorkspaceId eq {workspace} and StatusType ne 'Closed' and StatusType ne 'Archived'");
        let after = part["queryAfter"].as_str().unwrap();
        assert_eq!(filter(Some(since)), format!("{always} and LastMessageOnUtc gt {after}"));
        assert_eq!(filter(None), always);
    }

    #[test]
    fn a_moment_survives_the_way_there_and_back() {
        for stamp in ["2026-12-28T12:00:00.000Z", "2024-02-29T23:59:59.999Z", "2027-01-01T00:00:00.001Z",
                      "1970-01-01T00:00:00.000Z", "2026-03-01T04:05:06.070Z"] {
            assert_eq!(iso8601(iso8601_millis(stamp).unwrap()), stamp);
        }
    }

    #[test]
    fn ato_conversations_are_the_updates_they_were() {
        let all = fixture();
        let part = &all["ato"];
        let since = iso8601_millis(part["since"].as_str().unwrap()).unwrap();
        let found = ato_conversations(list(&part["conversations"], "value"), part["workspace"].as_str().unwrap());
        assert_eq!(found.len(), 5);
        assert_eq!(found[0].status_type, Some(3));
        assert_eq!(found[1].last_message_sender_type, Some(4));
        let arrived: Vec<AtoUpdate> = found.iter().filter_map(|c| ato_as_it_arrived(c, since)).collect();
        let ids: Vec<String> = arrived.iter().map(|update| update.conversation_id.clone()).collect();
        assert_eq!(ids, strings(&part["arrived"]));
        assert!(arrived.iter().all(|update| update.last_message_sender_type == Some(ATO_SENDER_CUSTOMER)));
    }

    #[test]
    fn ato_messages_nobody_answered() {
        let all = fixture();
        let part = &all["ato"];
        let since = iso8601_millis(part["since"].as_str().unwrap()).unwrap();
        let conversations =
            ato_conversations(list(&part["conversations"], "value"), part["workspace"].as_str().unwrap());
        for case in list(part, "missed") {
            let conversation =
                conversations.iter().find(|c| Some(c.conversation_id.as_str()) == case["conversation"].as_str());
            let read_at = case["readAt"].as_str().and_then(iso8601_millis);
            let found: Vec<String> = ato_missed_messages(conversation.unwrap(), list(case, "rows"), since, read_at)
                .iter()
                .map(|(row, update)| {
                    format!(
                        "{} {} {}",
                        text(row, "MessageId"),
                        update.last_message_on_utc.as_deref().unwrap_or("-"),
                        update.last_message_preview.as_deref().unwrap_or("-")
                    )
                })
                .collect();
            assert_eq!(found, strings(&case["expect"]), "{}", case["what"]);
        }
    }

    #[test]
    fn ato_knows_what_it_has_already_told() {
        let all = fixture();
        for case in list(&all["ato"], "told") {
            let (held, update) = (&case["held"], &case["update"]);
            let held = Told {
                conversation_id: text(held, "conversation").to_string(),
                at: iso8601_millis(text(held, "at")).unwrap(),
                text: held["text"].as_str().map(str::to_string),
                file_ids: strings(&held["files"]),
            };
            let files = strings(&update["files"]);
            let update = AtoUpdate {
                conversation_id: "c-1".to_string(),
                last_message_on_utc: Some(text(update, "at").to_string()),
                last_message_preview: update["preview"].as_str().map(str::to_string),
                ..Default::default()
            };
            assert_eq!(is_told(&held, &update, &files), case["is"].as_bool().unwrap(), "{}", case["what"]);
        }
    }

    #[test]
    fn one_moment_written_two_ways_is_one() {
        let same = |a, b| same_stamp(Some(a), Some(b), SAME_MOMENT_MS);
        assert!(same("2026-12-28T13:00:00.5Z", "2026-12-28T13:00:00.500Z"));
        assert!(same("2026-12-28T13:00:00.5123456Z", "2026-12-28T13:00:00.512Z"));
        assert!(!same("2026-12-28T13:00:00.5Z", "2026-12-28T13:00:01.5Z"));
        assert!(!same_stamp(Some("2026-12-28T13:00:00Z"), None, SAME_MOMENT_MS));
    }
}
