import Foundation

/// What a service still owes this Mac: the messages that came while nobody was
/// listening — Notchy closed, the Mac asleep, the network down.
///
/// Both services speak over a socket, and a socket only says what happens while
/// it is open. A voice message sent during lunch used to be nowhere on the
/// island, for good. So each client remembers the newest message its service
/// has told it about, and every time it connects it asks for what came after.
///
/// A moment in time and an account id, nothing anybody said: this is the one
/// thing about messages that touches the disk.
struct MissedMessages: Codable, Equatable {
    /// How far back is still worth telling. Three days covers a weekend.
    static let window: TimeInterval = 3 * 24 * 3600
    /// The most put on the island at once, the newest of them.
    static let limit = 30
    /// When to ask after connecting, in seconds from one attempt to the next.
    /// Not at once: a connection that drops again right away costs nothing.
    static let attempts: [Double] = [1, 10, 60, 300]

    private(set) var account: String
    /// The newest message the service has told us about, by its own clock.
    private(set) var seen: Date
    /// Set from connecting until the missed ones are in: what came after this
    /// has not been asked about yet. Kept apart from `seen`, which the live
    /// messages go on moving — a lookup that fails, or is cut short by the app
    /// closing, is still owed next time.
    private(set) var owed: Date?

    /// Somebody signing in for the first time is owed nothing: their history
    /// is not news.
    init(account: String, now: Date = Date()) {
        self.account = account
        self.seen = now
    }

    /// The connection is up. Answers the moment to ask from.
    mutating func connected(now: Date = Date()) -> Date {
        let from = owed ?? seen
        owed = from
        return max(from, now.addingTimeInterval(-Self.window))
    }

    /// A message the service told us about, whoever it was for. A stamp far in
    /// the future is a broken clock, and would hide everything after it.
    mutating func saw(_ date: Date?, now: Date = Date()) {
        guard let date, date > seen, date < now.addingTimeInterval(600) else { return }
        seen = date
    }

    /// Everything missed is on the island.
    mutating func settled() { owed = nil }
}

/// One service's `MissedMessages`, kept between launches.
@MainActor
final class MissedMessagesLedger {
    private let key: String
    private let defaults: UserDefaults
    private var record: MissedMessages?

    init(service: String, defaults: UserDefaults = .standard) {
        key = "missedMessages.\(service)"
        self.defaults = defaults
        record = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(MissedMessages.self, from: $0) }
    }

    /// The moment to ask from, or nil the first time this account connects.
    func connected(account: String, now: Date = Date()) -> Date? {
        guard !account.isEmpty else { return nil }
        guard record?.account == account else {
            record = MissedMessages(account: account, now: now)
            save()
            return nil
        }
        let from = record?.connected(now: now)
        save()
        return from
    }

    func saw(_ date: Date?) {
        let before = record
        record?.saw(date)
        if record != before { save() }
    }

    func settled() {
        guard record?.owed != nil else { return }
        record?.settled()
        save()
    }

    func forget() {
        record = nil
        defaults.removeObject(forKey: key)
    }

    private func save() {
        guard let record, let data = try? JSONEncoder().encode(record) else { return }
        defaults.set(data, forKey: key)
    }
}

/// Which of the messages waiting on a Mattermost server are news here.
///
/// The live socket says who a message mentions; a channel read afterwards does
/// not, so that is worked out from the words. Everything else follows the live
/// rules: direct messages, mentions, and the channels chosen in Settings.
enum MattermostMissed {
    /// The most channels read in one go, the latest first.
    static let channelLimit = 30

    struct Channel: Decodable, Equatable {
        let id: String
        let name: String?
        let display_name: String?
        let type: String?
        let team_id: String?
        let last_post_at: Int64?

        /// A direct message, or one between a few people.
        var isDirect: Bool { type == "D" || type == "G" }
    }

    /// Your side of a channel: when you last looked, and how often it has
    /// mentioned you since.
    struct Member: Decodable, Equatable {
        let channel_id: String
        let last_viewed_at: Int64?
        let mention_count: Int64?
    }

    /// What in a message is you.
    struct Me: Equatable {
        let id: String
        let username: String
        let firstName: String
        /// Your own words, lowercased, from the server's notification settings.
        let keywords: [String]
        let answersToFirstName: Bool
        /// Whether `@channel` and `@all` reach you.
        let answersToChannel: Bool

        init(id: String, username: String, firstName: String = "", keywords: [String] = [],
             answersToFirstName: Bool = false, answersToChannel: Bool = true) {
            self.id = id
            self.username = username
            self.firstName = firstName
            self.keywords = keywords
            self.answersToFirstName = answersToFirstName
            self.answersToChannel = answersToChannel
        }

        /// Off `GET /users/me`; nil when that is not what it is.
        init?(user data: Data) {
            struct User: Decodable {
                let id: String
                let username: String
                let first_name: String?
                let notify_props: [String: String]?
            }
            guard let user = try? JSONDecoder().decode(User.self, from: data) else { return nil }
            let props = user.notify_props ?? [:]
            self.init(id: user.id, username: user.username, firstName: user.first_name ?? "",
                      keywords: (props["mention_keys"] ?? "").split(separator: ",")
                          .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                          .filter { !$0.isEmpty },
                      answersToFirstName: props["first_name"] == "true",
                      answersToChannel: props["channel"] != "false")
        }
    }

    struct Reading: Equatable {
        let channel: Channel
        /// Only what was posted after this, in the server's milliseconds.
        let after: Int64
    }

    /// Which channels to read, and from when: the ones with something newer
    /// than both the last we heard and the last time you looked. A channel
    /// that is neither direct nor chosen is read only when the server says it
    /// mentioned you.
    static func readings(channels: [Channel], members: [Member], since: Date,
                         monitored: (Channel) -> Bool) -> [Reading] {
        let mine = Dictionary(members.map { ($0.channel_id, $0) }, uniquingKeysWith: { first, _ in first })
        let since = milliseconds(since)
        return channels.compactMap { channel -> Reading? in
            let last = channel.last_post_at ?? 0
            let member = mine[channel.id]
            let after = max(since, member?.last_viewed_at ?? 0)
            guard last > after else { return nil }
            // No row of ours: the server did not say, so the words will.
            let mentioned = member.map { ($0.mention_count ?? 0) > 0 } ?? true
            guard channel.isDirect || mentioned || monitored(channel) else { return nil }
            return Reading(channel: channel, after: after)
        }
        .sorted { ($0.channel.last_post_at ?? 0) > ($1.channel.last_post_at ?? 0) }
        .prefix(channelLimit).map { $0 }
    }

    /// Whether a message calls you by name, the way the server decides it.
    static func mentions(_ text: String, me: Me) -> Bool {
        let words = names(in: text)
        if words.contains("@" + me.username.lowercased()) { return true }
        if me.answersToChannel, words.contains("@channel") || words.contains("@all") { return true }
        if me.answersToFirstName, !me.firstName.isEmpty,
           contains(text, phrase: me.firstName) { return true }
        return me.keywords.contains { contains(text, phrase: $0) }
    }

    /// The `@names` in a message, lowercased. A name may hold dots and dashes,
    /// and a sentence may end right after one: `@ana.` is Ana.
    private static func names(in text: String) -> Set<String> {
        var found: Set<String> = []
        var current: String?
        func close() {
            guard var name = current else { return }
            current = nil
            found.insert(name)
            while let last = name.last, ".-_".contains(last) { name.removeLast() }
            found.insert(name)
        }
        for character in text.lowercased() {
            if character == "@" {
                close()
                current = "@"
            } else if current != nil,
                      character.isLetter || character.isNumber || ".-_".contains(character) {
                current?.append(character)
            } else {
                close()
            }
        }
        close()
        return found
    }

    /// A word or a phrase standing on its own, whatever its case. After an `@`
    /// it is the start of somebody's name: `@ana.lima` does not call Ana Souza.
    private static func contains(_ text: String, phrase: String) -> Bool {
        let text = text.lowercased(), phrase = phrase.lowercased()
        guard !phrase.isEmpty else { return false }
        func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
        var from = text.startIndex
        while let range = text.range(of: phrase, range: from..<text.endIndex) {
            let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
            let after = range.upperBound == text.endIndex ? nil : text[range.upperBound]
            if before != "@", !(before.map(isWord) ?? false), !(after.map(isWord) ?? false) { return true }
            from = text.index(after: range.lowerBound)
        }
        return false
    }

    /// One post, as far as choosing it needs.
    struct Post: Equatable {
        let id: String
        let author: String
        let createdAt: Int64
        var deletedAt: Int64 = 0
        /// Yours, sent to test the whole chain: treated as somebody else's.
        var isSelfTest: Bool = false
    }

    /// The posts of one channel still waiting for an answer, oldest first:
    /// after `after`, not deleted, and not from before your own last word
    /// there — that one answered them.
    static func waiting(_ posts: [Post], after: Int64, me: String) -> [String] {
        let answered = posts.filter { $0.author == me && !$0.isSelfTest }.map(\.createdAt).max() ?? 0
        return posts
            .filter { $0.createdAt > max(after, answered) && $0.deletedAt == 0 }
            .filter { $0.author != me || $0.isSelfTest }
            .sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
            .map(\.id)
    }

    static func milliseconds(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
    static func date(_ milliseconds: Int64) -> Date { Date(timeIntervalSince1970: Double(milliseconds) / 1000) }
}
