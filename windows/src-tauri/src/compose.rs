//! Writing to somebody new, rather than answering: the rules — `ComposeRules`
//! in MessageCompose.swift and the people half of AtoRules.swift — kept apart
//! from the clients so they run without a server.
//!
//! Until this, the app could only answer: every send needed the conversation
//! id of a message that had arrived. A recipient is the other way in — a
//! person picked from the recent ones or found by name — and carries whatever
//! its service needs to reach them.

use std::collections::{HashMap, HashSet};

use serde::{Deserialize, Serialize};

/// How many recent people a mascot's fan shows.
pub const PEOPLE_ON_FAN: usize = 5;
/// How many a search asks the service for.
pub const SEARCH_LIMIT: usize = 20;

fn yes() -> bool {
    true
}

/// Somebody a new message can be written to — `ComposeRecipient`, as the
/// page keeps it (windows/src/core/compose.ts).
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct Recipient {
    /// "mattermost", "ato" or "whatsapp".
    pub source: String,
    /// The service's own id for the person.
    pub id: String,
    pub name: String,
    /// A second line: "@handle", a phone number.
    #[serde(default)]
    pub detail: String,
    /// The conversation, when one already exists. Mattermost makes the direct
    /// channel on the first send if there is none.
    #[serde(default)]
    pub conversation_id: Option<String>,
    /// What their picture is fetched by, when the service has one.
    #[serde(default)]
    pub avatar_key: Option<String>,
    /// False for somebody who can be found but not written to from here — an
    /// Ato contact with no conversation of yours. `external_url` is then
    /// where it can be done.
    #[serde(default = "yes")]
    pub can_write: bool,
    /// The conversation in the service's own app: what the direct card's
    /// Open opens, and where picking somebody who cannot be written to from
    /// here goes instead. None when the service has not said where yet.
    #[serde(default)]
    pub external_url: Option<String>,
}

impl Recipient {
    pub fn new(source: &str, id: &str, name: String) -> Recipient {
        Recipient {
            source: source.to_string(),
            id: id.to_string(),
            name,
            detail: String::new(),
            conversation_id: None,
            avatar_key: None,
            can_write: true,
            external_url: None,
        }
    }
}

// MARK: Mattermost

/// A direct conversation in Mattermost's own app,
/// `{server}/{team}/messages/@{username}` — what its web app opens when a
/// person is clicked. None without a team to put in the path (they are loaded
/// on connecting) or without a handle. `ComposeRules.mattermostDirectURL`.
pub fn mattermost_direct_url(base: &str, team: &str, username: &str) -> Option<String> {
    let server: &str = base.trim().trim_end_matches('/');
    let slug: &str = team.trim();
    let handle: &str = username.trim().trim_start_matches('@');
    if server.is_empty() || slug.is_empty() || handle.is_empty() {
        return None;
    }
    Some(format!("{server}/{slug}/messages/@{handle}"))
}

/// What Mattermost shows for a person, in the order its own "full name"
/// display falls back: the name, then the nickname, then the handle.
pub fn mattermost_display_name(first: &str, last: &str, nickname: &str, username: &str) -> String {
    let full: Vec<&str> = [first.trim(), last.trim()].into_iter().filter(|part| !part.is_empty()).collect();
    if !full.is_empty() {
        return full.join(" ");
    }
    let nick = nickname.trim();
    if nick.is_empty() {
        username.to_string()
    } else {
        nick.to_string()
    }
}

/// The other person in a direct channel, whose name is the two user ids
/// joined by two underscores. None for a channel that is not one, or for the
/// channel a user has with themselves.
pub fn mattermost_partner(channel_name: &str, me: &str) -> Option<String> {
    let ids: Vec<&str> = channel_name.split("__").collect();
    if ids.len() != 2 || me.is_empty() || !ids.contains(&me) {
        return None;
    }
    let other = if ids[0] == me { ids[1] } else { ids[0] };
    (!other.is_empty() && other != me).then(|| other.to_string())
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MattermostChannel {
    pub id: String,
    pub name: String,
    /// "D" is a direct channel; everything else is somewhere more public.
    pub kind: String,
    pub last_post_at: i64,
}

/// The people most recently spoken with, newest first: direct channels that
/// have had a post, by the time of the last one. Each partner's user id with
/// the channel that already exists for them.
pub fn mattermost_recents(channels: &[MattermostChannel], me: &str, limit: usize) -> Vec<(String, String)> {
    let mut direct: Vec<&MattermostChannel> = channels.iter().filter(|c| c.kind == "D" && c.last_post_at > 0).collect();
    direct.sort_by(|a, b| b.last_post_at.cmp(&a.last_post_at).then_with(|| a.id.cmp(&b.id)));
    let mut seen: HashSet<String> = HashSet::new();
    let mut out = Vec::new();
    for channel in direct {
        let Some(partner) = mattermost_partner(&channel.name, me) else { continue };
        if !seen.insert(partner.clone()) {
            continue;
        }
        out.push((partner, channel.id.clone()));
        if out.len() == limit {
            break;
        }
    }
    out
}

// MARK: Ato

/// A string as OData writes one: in single quotes, a quote inside doubled.
pub fn odata_string(s: &str) -> String {
    format!("'{}'", s.replace('\'', "''"))
}

/// The console's "Minha caixa", newest first: the open conversations assigned
/// to you that are not snoozed, each with its contact's name. These are the
/// ones a message can be written into — the server refuses a conversation
/// that is closed or somebody else's.
pub fn ato_mine_query(workspace_id: &str, agent_id: &str, top: usize) -> Vec<(&'static str, String)> {
    vec![
        (
            "$filter",
            format!(
                "WorkspaceId eq {workspace_id} and StatusType ne 'Closed' and StatusType ne 'Archived' \
                 and AssignedToAgentId eq {agent_id} \
                 and SnoozedUntilUtc eq null and SnoozedUntilCustomerReplies eq false"
            ),
        ),
        ("$orderby", "LastMessageOnUtc desc,ConversationId desc".to_string()),
        ("$select", "ConversationId,ContactId,AssignedToAgentId,LastMessageOnUtc".to_string()),
        ("$expand", "Contact($select=DisplayName,PhoneE164)".to_string()),
        ("$top", top.to_string()),
    ]
}

/// The console's contact search: a name that contains what was typed,
/// whatever its case.
pub fn ato_contact_search_query(term: &str, top: usize) -> Vec<(&'static str, String)> {
    vec![
        ("$filter", format!("contains(tolower(DisplayName),{})", odata_string(&term.to_lowercase()))),
        ("$orderby", "DisplayName".to_string()),
        ("$select", "ContactId,DisplayName,PhoneE164".to_string()),
        ("$top", top.to_string()),
    ]
}

/// The open conversations of some contacts in one workspace, newest first —
/// the console's own query for one contact, asked for several.
pub fn ato_open_conversations_query(workspace_id: &str, contact_ids: &[String]) -> Vec<(&'static str, String)> {
    let who: Vec<String> = contact_ids.iter().map(|id| format!("ContactId eq {id}")).collect();
    vec![
        (
            "$filter",
            format!(
                "WorkspaceId eq {workspace_id} and ({}) and StatusType ne 'Closed' and StatusType ne 'Archived'",
                who.join(" or ")
            ),
        ),
        ("$orderby", "LastMessageOnUtc desc".to_string()),
        ("$select", "ConversationId,ContactId,AssignedToAgentId".to_string()),
    ]
}

/// An open conversation, as far as choosing one to write into needs.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct OpenConversation {
    pub id: String,
    pub contact_id: String,
    pub assigned_to: Option<String>,
}

/// Where a contact can be reached.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Reach {
    /// A conversation of yours: a message can be written into it.
    Write(String),
    /// An open conversation that is not yours — unassigned, or a colleague's.
    /// The server would refuse the message; the console can take it over.
    Open(String),
    /// No open conversation: one has to be started, in the console.
    Start,
}

/// For each contact, the best way to them: a conversation assigned to you if
/// there is one, otherwise the newest open one, otherwise none.
/// `conversations` come newest first, as `ato_open_conversations_query` asks.
/// Keyed by the contact's id, lower-cased.
pub fn ato_reach(
    contact_ids: &[String],
    conversations: &[OpenConversation],
    my_agent_ids: &[String],
) -> HashMap<String, Reach> {
    let mine: HashSet<String> = my_agent_ids.iter().map(|id| id.to_lowercase()).collect();
    let mut out: HashMap<String, Reach> = contact_ids.iter().map(|id| (id.to_lowercase(), Reach::Start)).collect();
    for conversation in conversations {
        let key = conversation.contact_id.to_lowercase();
        let Some(now) = out.get(&key) else { continue };
        let is_mine = conversation.assigned_to.as_deref().is_some_and(|a| mine.contains(&a.to_lowercase()));
        let next = match now {
            Reach::Write(_) => continue,
            Reach::Open(_) if is_mine => Reach::Write(conversation.id.clone()),
            Reach::Open(_) => continue,
            Reach::Start if is_mine => Reach::Write(conversation.id.clone()),
            Reach::Start => Reach::Open(conversation.id.clone()),
        };
        out.insert(key, next);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    // The Mac's own assertions (tests/MessageComposeTests.swift), said again.

    #[test]
    fn what_a_mattermost_person_is_called() {
        assert_eq!(mattermost_display_name("Ana", "Souza", "aninha", "ana.s"), "Ana Souza");
        assert_eq!(mattermost_display_name(" Ana ", "", "", "ana.s"), "Ana");
        assert_eq!(mattermost_display_name("", "", "Aninha", "ana.s"), "Aninha");
        assert_eq!(mattermost_display_name("", " ", "", "ana.s"), "ana.s");
    }

    #[test]
    fn a_direct_conversation_in_mattermost_itself() {
        let url = |base, team, user| mattermost_direct_url(base, team, user);
        assert_eq!(url("https://chat.example.com", "acme", "ana.s").as_deref(),
                   Some("https://chat.example.com/acme/messages/@ana.s"));
        assert_eq!(url("https://chat.example.com//", "acme", "ana.s").as_deref(),
                   Some("https://chat.example.com/acme/messages/@ana.s"));
        assert_eq!(url("https://example.com/mm/", "acme", "ana.s").as_deref(),
                   Some("https://example.com/mm/acme/messages/@ana.s"));
        assert_eq!(url("https://chat.example.com", "acme", "@ana.s").as_deref(),
                   Some("https://chat.example.com/acme/messages/@ana.s"));
        assert_eq!(url("https://chat.example.com", " ", "ana.s"), None);
        assert_eq!(url("https://chat.example.com", "acme", "@"), None);
        assert_eq!(url("", "acme", "ana.s"), None);
    }

    #[test]
    fn the_other_person_in_a_direct_channel() {
        assert_eq!(mattermost_partner("me1__you2", "me1").as_deref(), Some("you2"));
        assert_eq!(mattermost_partner("you2__me1", "me1").as_deref(), Some("you2"));
        assert_eq!(mattermost_partner("a__b", "me1"), None);
        assert_eq!(mattermost_partner("me1__me1", "me1"), None);
        assert_eq!(mattermost_partner("town-square", "me1"), None);
        assert_eq!(mattermost_partner("__you2", ""), None);
    }

    fn channel(id: &str, name: &str, kind: &str, last_post_at: i64) -> MattermostChannel {
        MattermostChannel { id: id.into(), name: name.into(), kind: kind.into(), last_post_at }
    }

    #[test]
    fn the_recent_people() {
        let channels = [
            channel("c1", "me__ana", "D", 300),
            channel("c2", "town-square", "O", 999),
            channel("c3", "bia__me", "D", 500),
            channel("c4", "me__caio", "D", 0),
            channel("c5", "abc123", "G", 800),
            channel("c6", "me__dani", "D", 100),
            channel("c7", "me__me", "D", 700),
        ];
        let recents = mattermost_recents(&channels, "me", PEOPLE_ON_FAN);
        let users: Vec<&str> = recents.iter().map(|r| r.0.as_str()).collect();
        let where_: Vec<&str> = recents.iter().map(|r| r.1.as_str()).collect();
        assert_eq!(users, ["bia", "ana", "dani"], "direct channels only, newest post first");
        assert_eq!(where_, ["c3", "c1", "c6"], "each with the channel that already exists");
        assert_eq!(mattermost_recents(&channels, "me", 2).len(), 2, "the limit is the fan's");
        let tied = [channel("b", "me__x", "D", 5), channel("a", "me__y", "D", 5)];
        let order: Vec<String> = mattermost_recents(&tied, "me", 5).into_iter().map(|r| r.1).collect();
        assert_eq!(order, ["a", "b"], "a tie is settled the same way every time");
        assert!(mattermost_recents(&channels, "", 5).is_empty(), "nothing before signing in");
    }

    #[test]
    fn a_recipient_from_an_older_page_can_still_be_written_to() {
        let r: Recipient = serde_json::from_str(r#"{"source":"mattermost","id":"u1","name":"Ana"}"#).unwrap();
        assert!(r.can_write && r.conversation_id.is_none() && r.detail.is_empty());
        let json = serde_json::to_value(Recipient::new("ato", "c1", "Bia".into())).unwrap();
        assert_eq!(json["canWrite"], true);
        assert!(json.get("conversationId").is_some() && json.get("externalUrl").is_some());
    }

    // AtoRules: the queries are the console's own, word for word.

    #[test]
    fn the_ato_queries() {
        assert_eq!(odata_string("d'Ávila"), "'d''Ávila'");
        let mine = ato_mine_query("W1", "A1", 10);
        assert_eq!(
            mine[0].1,
            "WorkspaceId eq W1 and StatusType ne 'Closed' and StatusType ne 'Archived' and AssignedToAgentId eq A1 \
             and SnoozedUntilUtc eq null and SnoozedUntilCustomerReplies eq false"
        );
        assert_eq!(mine[1], ("$orderby", "LastMessageOnUtc desc,ConversationId desc".to_string()));
        assert_eq!(mine[4], ("$top", "10".to_string()));
        let search = ato_contact_search_query("Ana D'Or", 20);
        assert_eq!(search[0].1, "contains(tolower(DisplayName),'ana d''or')");
        let open = ato_open_conversations_query("W1", &["c1".to_string(), "c2".to_string()]);
        assert_eq!(
            open[0].1,
            "WorkspaceId eq W1 and (ContactId eq c1 or ContactId eq c2) and StatusType ne 'Closed' and StatusType ne 'Archived'"
        );
    }

    #[test]
    fn where_an_ato_contact_can_be_reached() {
        let open = |id: &str, contact: &str, agent: Option<&str>| OpenConversation {
            id: id.into(),
            contact_id: contact.into(),
            assigned_to: agent.map(str::to_string),
        };
        let contacts = ["C1".to_string(), "c2".to_string(), "c3".to_string(), "c4".to_string()];
        let conversations = [
            // Newest first.
            open("k1", "c1", Some("somebody")),
            open("k2", "C1", Some("ME")),
            open("k3", "c2", None),
            open("k4", "c2", Some("somebody")),
            open("k5", "c3", Some("me")),
            open("k6", "c3", Some("me")),
            open("k7", "c9", Some("me")),
        ];
        let reach = ato_reach(&contacts, &conversations, &["Me".to_string()]);
        assert_eq!(reach["c1"], Reach::Write("k2".into()), "yours wins over a newer one that is not");
        assert_eq!(reach["c2"], Reach::Open("k3".into()), "otherwise the newest open one");
        assert_eq!(reach["c3"], Reach::Write("k5".into()), "the newest of yours");
        assert_eq!(reach["c4"], Reach::Start, "none: one has to be started");
        assert!(!reach.contains_key("c9"), "nobody that was not asked about");
    }
}
