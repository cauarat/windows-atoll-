import Foundation

/// Somebody a new message can be written to.
///
/// Until this, Notchy could only answer: every send needed the conversation id
/// of a message that had arrived. A recipient is the other way in — a person
/// picked from the recent ones or found by name — and carries whatever its
/// service needs to reach them.
struct ComposeRecipient: Equatable, Identifiable, Sendable {
    let source: MessageSource
    /// The service's own id for the person: Mattermost's user id, the chat's
    /// name on WhatsApp.
    let id: String
    let name: String
    /// A second line: "@handle", or where the conversation is.
    var detail = ""
    /// The conversation, when one already exists. Mattermost makes the direct
    /// channel on the first send if there is none.
    var conversationID: String?
    /// WhatsApp only: the notification the chat last arrived by, which is the
    /// surest way back into it.
    var replyKey: String?
    /// What their picture is fetched by, when the service has one.
    var avatarKey: String?
    /// False for somebody who can be found but not written to from here —
    /// an Ato contact with no conversation of yours. `externalURL` is then
    /// where it can be done.
    var canWrite = true
    /// The conversation in the service's own app: what the direct card's Open
    /// button opens, and where picking somebody who cannot be written to from
    /// here sends you instead. Nil when the service has not said where yet.
    var externalURL: URL?
}

/// The rules of writing to somebody new, kept apart from the clients and the
/// view so they are tested without a server (`scripts/test-message-compose.sh`)
/// and the Windows and Linux port has something exact to answer to.
enum ComposeRules {

    /// How many recent people a mascot's fan shows.
    static let peopleOnFan = 5
    /// How many a search asks the service for.
    static let searchLimit = 20
    /// A search starts once there is this much to search for…
    static let searchMinChars = 2
    /// …and this long after the last keystroke.
    static let searchDebounce: TimeInterval = 0.25
    /// How long a list of recent people is good for before it is asked again.
    static let recentsMaxAge: TimeInterval = 300

    /// Two letters for a face that has no picture: the first of the first
    /// word and the first of the last, or the first two of a single word.
    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard let first = words.first else { return "?" }
        if words.count == 1 { return String(first.prefix(2)).uppercased() }
        return (String(first.prefix(1)) + String(words[words.count - 1].prefix(1))).uppercased()
    }

    // MARK: Which card

    /// Whether writing to somebody picked happens on the direct card — the
    /// incoming message's own shape, with the words being written in its
    /// middle — rather than on the list's "To" row.
    ///
    /// Mattermost and Ato, by the owner's choice (2026-11-30); WhatsApp keeps
    /// the list's card. Spelled out per service so a fourth one is a decision
    /// and not a default.
    static func writesOnCard(_ source: MessageSource) -> Bool {
        switch source {
        case .mattermost, .ato: return true
        case .whatsapp:         return false
        }
    }

    /// Whether what is being written holds the island open.
    ///
    /// A card opened to write to somebody is held by its words. With none on
    /// it the pointer that came and went folds it, like any other card; with
    /// some it stays, wherever the pointer is. Having the cursor is no reason:
    /// that card has it from the moment it opens, so held by it the card never
    /// folded at all — and the moment another field took the cursor, nothing
    /// held it. A reply card is held by its cursor, as it always was: nobody
    /// puts one there for the user, so it means somebody clicked into it.
    static func holdsCard(composing: Bool, hasDraft: Bool, replyFocused: Bool) -> Bool {
        composing ? hasDraft : replyFocused
    }

    // MARK: Mattermost

    /// What Mattermost shows for a person, in the order its own "full name"
    /// display falls back: the name, then the nickname, then the handle.
    static func mattermostDisplayName(first: String, last: String, nickname: String, username: String) -> String {
        let full = [first, last].map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        if !full.isEmpty { return full }
        let nick = nickname.trimmingCharacters(in: .whitespaces)
        return nick.isEmpty ? username : nick
    }

    /// The other person in a direct channel, whose name is the two user ids
    /// joined by two underscores. Nil for a channel that is not one, or for
    /// the channel a user has with themselves.
    static func mattermostPartner(channelName: String, me: String) -> String? {
        let ids = channelName.components(separatedBy: "__")
        guard ids.count == 2, !me.isEmpty, ids.contains(me) else { return nil }
        let other = ids[0] == me ? ids[1] : ids[0]
        return other.isEmpty || other == me ? nil : other
    }

    /// A direct conversation in Mattermost's own app,
    /// `{server}/{team}/messages/@{username}` — what its web app opens when a
    /// person is clicked. Nil without a team to put in the path (they are
    /// loaded on connecting) or without a handle.
    static func mattermostDirectURL(base: String, team: String, username: String) -> String? {
        var server = base.trimmingCharacters(in: .whitespaces)
        while server.hasSuffix("/") { server.removeLast() }
        let slug = team.trimmingCharacters(in: .whitespaces)
        var handle = username.trimmingCharacters(in: .whitespaces)
        while handle.hasPrefix("@") { handle.removeFirst() }
        guard !server.isEmpty, !slug.isEmpty, !handle.isEmpty else { return nil }
        return "\(server)/\(slug)/messages/@\(handle)"
    }

    struct MattermostChannel: Equatable, Sendable {
        let id: String
        let name: String
        /// "D" is a direct channel; everything else is somewhere more public.
        let type: String
        let lastPostAt: Int64
    }

    /// The people most recently spoken with, newest first: direct channels
    /// that have had a post, by the time of the last one. Returns each
    /// partner's user id with the channel that already exists for them.
    static func mattermostRecents(channels: [MattermostChannel], me: String,
                                  limit: Int = peopleOnFan) -> [(userID: String, channelID: String)] {
        var seen = Set<String>()
        var out: [(userID: String, channelID: String)] = []
        var direct = channels.filter { $0.type == "D" && $0.lastPostAt > 0 }
        direct.sort { a, b in a.lastPostAt != b.lastPostAt ? a.lastPostAt > b.lastPostAt : a.id < b.id }
        for channel in direct {
            guard let partner = mattermostPartner(channelName: channel.name, me: me),
                  seen.insert(partner).inserted else { continue }
            out.append((partner, channel.id))
            if out.count == limit { break }
        }
        return out
    }

    // MARK: Searching what is already known

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// How well a person answers to what was typed: 0 for a name that starts
    /// with it, 1 for a word in the name that does, 2 for the handle, 3 for
    /// anywhere else, nil for no match. Case and accents do not count.
    static func rank(name: String, detail: String, query: String) -> Int? {
        let q = fold(query.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return nil }
        let n = fold(name)
        if n.hasPrefix(q) { return 0 }
        if n.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "." }).contains(where: { $0.hasPrefix(q) }) { return 1 }
        let d = fold(detail)
        if d.hasPrefix(q) || d.hasPrefix("@" + q) { return 2 }
        if n.contains(q) || d.contains(q) { return 3 }
        return nil
    }

    /// `people`, narrowed to who answers to `query`, best first, the given
    /// order kept among equals.
    static func filtered(_ people: [ComposeRecipient], query: String) -> [ComposeRecipient] {
        // Spelled out step by step: as one chain it is more than the type
        // checker will work through in the time it gives itself.
        var matches: [(rank: Int, at: Int, person: ComposeRecipient)] = []
        for (at, person) in people.enumerated() {
            if let r = rank(name: person.name, detail: person.detail, query: query) {
                matches.append((rank: r, at: at, person: person))
            }
        }
        matches.sort { a, b in a.rank != b.rank ? a.rank < b.rank : a.at < b.at }
        return matches.map { $0.person }
    }

    // MARK: WhatsApp

    struct Arrival: Equatable, Sendable {
        let chat: String
        let messageID: String
        let timestamp: Date
    }

    /// The chats that wrote during this run, newest first, each once, with the
    /// message it last arrived by. WhatsApp Web lists nobody: the only chats
    /// Notchy can open with certainty are the ones a notification came from.
    static func whatsappRecents(_ arrivals: [Arrival], limit: Int = peopleOnFan) -> [Arrival] {
        var seen = Set<String>()
        var out: [Arrival] = []
        for a in arrivals.sorted(by: { $0.timestamp > $1.timestamp }) where !a.chat.isEmpty {
            guard seen.insert(a.chat).inserted else { continue }
            out.append(a)
            if out.count == limit { break }
        }
        return out
    }
}
