import Foundation

// MARK: - Phone link: what the island shows besides the agents (Notchy additions)
//
// The player, the messages from Ato, Mattermost and WhatsApp, today's Agenda, and what Home is
// showing, so a phone draws what the island draws. Each has its own cap and its own switch in
// Settings → General → Phone, all off by default (docs/PHONE_LINK.md, "The island's other cards"):
//
//   * `nowPlaying` — the `nowPlaying` and `artwork` lines; the phone may send `media`.
//   * `inbox`      — the `inbox` line; the phone may send `markRead`.
//   * `replies`    — the phone may send `reply` (only with `inbox`), answered `replyDone` / `replyError`.
//   * `agenda`     — the `agenda` line.
//   * `nowPlaying` and `inbox` each bring their pills in the `pills` line: whose Mochi is on the island,
//     what it wears and whether it is awake, so the phone draws that very Mochi.
//   * any of `nowPlaying`, `inbox` and `agenda` brings the `home` line: what Home shows, decided by the Mac.
//
// Pure, like PhoneLinkProtocol.swift: these are the shapes and the lines, checked by
// scripts/test-phone-link.sh. The island fills the `…In` values; the hub keeps the last line of each.

enum PhoneLinkServices {
    static let capNowPlaying = "nowPlaying"
    static let capInbox = "inbox"
    static let capReplies = "replies"
    static let capAgenda = "agenda"

    /// Title, artist, album and app name are cut at this.
    static let maxMediaTextChars = 200
    /// The artwork as JPEG, before base64: a line of it stays well under the 64 KiB limit.
    static let maxArtworkBytes = 36 * 1024
    /// The player's position is sent again only when it moved this far from where the phone reckons it is.
    static let positionDrift = 1.5
    /// A phone may send this many `media` commands in `mediaWindow` seconds.
    static let maxMediaCommands = 30
    static let mediaWindow: TimeInterval = 10
    static let mediaActions: Set<String> = ["toggle", "next", "previous", "seek", "skip"]

    /// The newest messages of each source, and all of them together.
    static let maxMessagesPerSource = 15
    static let maxMessages = 40
    /// A text longer than this is cut, and the message says so (`truncated`).
    static let maxMessageChars = 4000
    static let maxSenderChars = 80
    static let maxMessageIdChars = 200
    /// An `inbox` line stays under this; texts are cut shorter, then the oldest messages go.
    static let inboxLineBudget = 56 * 1024
    /// `markRead` from one phone.
    static let maxMarkReads = 60
    static let markReadWindow: TimeInterval = 10

    /// A reply from the phone: at most this long, and this many in `replyWindow` seconds.
    static let maxReplyChars = 2000
    static let maxReplies = 12
    static let replyWindow: TimeInterval = 60
    /// How many replies the hub remembers, so that one asked for twice goes out once.
    static let keptReplies = 64
    /// Why a reply was not sent, as `replyError.reason`.
    static let replyReasons: Set<String> = ["off", "rate", "empty", "too_long", "gone", "no_conversation", "failed"]

    static let maxMeetings = 40
    static let maxMeetingTextChars = 120
    static let agendaStatuses: Set<String> = ["off", "signedOut", "loading", "ready", "noPanelAccess", "failed"]

    /// A message id from the Mac's inbox (a Mattermost post, an Ato message, a WhatsApp key): any text
    /// without control characters, 1 to `maxMessageIdChars` scalars.
    static func isMessageId(_ s: String) -> Bool {
        let n = PhoneLinkProtocol.length(s)
        return n >= 1 && n <= maxMessageIdChars
            && !s.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// What no text needs on its way to a phone: the control characters, and the ones that turn the direction of the
    /// text around them. Not `CharacterSet.controlCharacters`, which holds the joiner that makes one emoji of three.
    private static func isNoise(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x00...0x1F, 0x7F...0x9F, 0x202A...0x202E, 0x2066...0x2069: return true
        default: return false
        }
    }

    /// One line of text: control characters and line breaks become spaces, then cut.
    static func oneLine(_ s: String, _ max: Int) -> String {
        let flat = String(String.UnicodeScalarView(s.unicodeScalars.map { isNoise($0) ? " " : $0 }))
        return PhoneLinkProtocol.clip(flat.trimmingCharacters(in: .whitespaces), max)
    }

    /// A message body: line breaks kept, other control characters dropped, then cut, and whether it was. It stops
    /// reading where it cuts: a Mattermost post can be sixteen thousand characters, and this is done for fifty.
    static func body(_ s: String, _ max: Int) -> (text: String, truncated: Bool) {
        var kept = String.UnicodeScalarView()
        var count = 0
        var truncated = false
        for u in s.unicodeScalars where u == "\n" || !isNoise(u) {
            if count == 0, u.properties.isWhitespace { continue }
            if count == max { truncated = true; break }
            kept.append(u)
            count += 1
        }
        return (String(kept).trimmingCharacters(in: .whitespacesAndNewlines), truncated)
    }

    static func ms(_ date: Date) -> UInt64 {
        UInt64(max(0, date.timeIntervalSince1970 * 1000))
    }
}

// MARK: - Pills (with `nowPlaying` or `inbox`)

/// One of the island's service pills, and what its Mochi looks like right now. What the Mochi draws from this is
/// the island's own rule (`PillPresenceRules`, `AtoState`), compiled into the phone; only the facts travel.
struct PhonePillIn: Equatable, Sendable {
    /// The pill's id, a contract value (`integration_mattermost`, `integration_ato`…).
    var id: String
    /// Its name and colour as PillCatalog has them: the island's own label changes to a sender or a song, and that
    /// belongs to the `inbox` and `nowPlaying` lines.
    var name: String
    var color: String
    /// A BotState: `question` while something waits.
    var state: String = "idle"
    var presence: PillPresence = .awake
    /// The service's connection; nil for a pill with no service behind it (the player, Notifications).
    var link: PillLink? = nil
    /// What it wears, as a session's `character`.
    var character: [String: String] = [:]
}

extension PhoneLinkServices {
    static let maxPills = 12
    static let maxPillChars = 64

    /// The pills a phone can draw: one of each id, names on one line, a colour that is one, a state it knows.
    static func cleanPills(_ pills: [PhonePillIn]) -> [PhonePillIn] {
        var seen = Set<String>()
        return Array(pills.compactMap { p -> PhonePillIn? in
            var clean = p
            clean.id = oneLine(p.id, maxPillChars)
            clean.name = oneLine(p.name, maxPillChars)
            guard !clean.id.isEmpty, !clean.name.isEmpty, seen.insert(clean.id).inserted else { return nil }
            clean.color = PhoneLinkProtocol.isColor(p.color) ? p.color : PillPresenceRules.offlineGrey
            clean.state = PhoneLinkProtocol.states.contains(p.state) ? p.state : "idle"
            clean.character = PhoneLinkProtocol.cleanCharacter(p.character)
            return clean
        }.prefix(maxPills))
    }

    /// Whether a phone hears of a service's pill: the player's comes with `nowPlaying` and every other with `inbox`, so
    /// a switch that is off does not even say which services there are.
    static func shows(_ pillId: String, nowPlaying: Bool, inbox: Bool) -> Bool {
        pillId == PillPresenceRules.music ? nowPlaying : inbox
    }

    /// The `pills` line, in the island's order, for a phone that was offered the player, the messages or both.
    static func pillsLine(_ pills: [PhonePillIn], nowPlaying: Bool, inbox: Bool) -> String {
        let shown: [[String: Any]] = pills
            .filter { Self.shows($0.id, nowPlaying: nowPlaying, inbox: inbox) }
            .map { p in
                var v: [String: Any] = ["id": p.id, "name": p.name, "color": p.color, "state": p.state,
                                        "presence": p.presence.rawValue]
                if let l = p.link { v["link"] = l.rawValue }
                if !p.character.isEmpty { v["character"] = p.character }
                return v
            }
        return PhoneLinkProtocol.json(["type": "pills", "pills": shown])
    }
}

// MARK: - Now playing (cap `nowPlaying`)

struct PhoneNowPlayingIn: Equatable, Sendable {
    /// The playing application's bundle identifier, and its name in words.
    var app: String
    var appName: String
    var title: String
    var artist: String = ""
    var album: String = ""
    var playing: Bool
    /// Seconds into the track at `at` (milliseconds since 1970), moving at `rate` while playing.
    var position: Double
    var duration: Double
    var rate: Double = 1
    var at: UInt64
    /// The id of the `artwork` line that goes with it, nil when there is no cover.
    var artworkId: String? = nil
    /// The island's skip buttons, in seconds.
    var skipBack: Int = 15
    var skipForward: Int = 15
}

extension PhoneLinkServices {
    /// Where the phone reckons the track is at `at`, from the last line it got.
    static func reckoned(_ old: PhoneNowPlayingIn, at: UInt64) -> Double {
        guard old.playing else { return old.position }
        let elapsed = Double(at >= old.at ? at - old.at : 0) / 1000
        return old.position + elapsed * max(0, old.rate)
    }

    /// Whether a phone holding `old` already shows `new`: everything is the same and the position is where
    /// the phone reckons it, give or take `positionDrift`.
    static func sameNowPlaying(_ old: PhoneNowPlayingIn, _ new: PhoneNowPlayingIn) -> Bool {
        var a = old, b = new
        a.position = 0; b.position = 0; a.at = 0; b.at = 0
        guard a == b else { return false }
        return abs(reckoned(old, at: new.at) - new.position) <= positionDrift
    }

    /// The `nowPlaying` line; a bare one when nothing is loaded (the phone then drops its player).
    static func nowPlayingLine(_ n: PhoneNowPlayingIn?) -> String {
        guard let n, !n.title.trimmingCharacters(in: .whitespaces).isEmpty else {
            return PhoneLinkProtocol.json(["type": "nowPlaying"])
        }
        let finite = { (x: Double) -> Double in x.isFinite ? max(0, x) : 0 }
        var v: [String: Any] = [
            "type": "nowPlaying",
            "app": oneLine(n.app, maxMediaTextChars),
            "appName": oneLine(n.appName, maxMediaTextChars),
            "title": oneLine(n.title, maxMediaTextChars),
            "artist": oneLine(n.artist, maxMediaTextChars),
            "album": oneLine(n.album, maxMediaTextChars),
            "playing": n.playing,
            "position": (finite(n.position) * 10).rounded() / 10,
            "duration": (finite(n.duration) * 10).rounded() / 10,
            "rate": n.rate.isFinite ? min(4, max(0, n.rate)) : 1,
            "at": n.at,
            "skipBack": min(600, max(1, n.skipBack)),
            "skipForward": min(600, max(1, n.skipForward)),
        ]
        if let id = n.artworkId { v["artworkId"] = id }
        return PhoneLinkProtocol.json(v)
    }

    /// The id of a cover: the first 16 hex characters of its SHA-256.
    static func artworkId(_ jpeg: Data) -> String {
        String(PhoneLinkProtocol.sha256Hex(jpeg).prefix(16))
    }

    /// The `artwork` line, or nil when the JPEG is too large to send.
    static func artworkLine(_ jpeg: Data) -> String? {
        guard !jpeg.isEmpty, jpeg.count <= maxArtworkBytes else { return nil }
        return PhoneLinkProtocol.json(["type": "artwork", "id": artworkId(jpeg), "jpeg": jpeg.base64EncodedString()])
    }
}

// MARK: - Messages (caps `inbox` and `replies`)

struct PhoneMessageIn: Equatable, Sendable {
    var id: String
    /// `ato`, `mattermost` or `whatsapp` (MessageSource's raw values).
    var source: String
    /// `directMessage`, `mention`, `channel` or `generic`.
    var kind: String
    var sender: String
    var channel: String? = nil
    var text: String
    var at: UInt64
    var read: Bool
    var audio: Bool = false
    var photo: Bool = false
    var files: Int = 0
    /// Whether the Mac can answer it (it has a conversation to answer into).
    var canReply: Bool
    /// The text was longer than the phone is sent. Set on the way out.
    var truncated: Bool = false
}

struct PhoneInboxIn: Equatable, Sendable {
    /// Newest first, as the island keeps them. Which services have a pill is the `pills` line's to say.
    var messages: [PhoneMessageIn]
}

extension PhoneLinkServices {
    static let sources: Set<String> = ["ato", "mattermost", "whatsapp"]
    static let kinds: Set<String> = ["directMessage", "mention", "channel", "generic"]

    /// How many wait, per source: of everything the island holds, not only of what fits in the line.
    static func unread(_ messages: [PhoneMessageIn]) -> [String: Int] {
        var seen = Set<String>()
        return messages.reduce(into: [:]) { counts, m in
            guard !m.read, sources.contains(m.source), isMessageId(m.id),
                  seen.insert(m.source + "\u{1F}" + m.id).inserted else { return }
            counts[m.source, default: 0] += 1
        }
    }

    /// The messages the phone is sent: valid ones, the newest `maxMessagesPerSource` of each source, at most
    /// `maxMessages`, newest first. The newest of each source is always among them, because Home may show it.
    static func cleanMessages(_ messages: [PhoneMessageIn]) -> [PhoneMessageIn] {
        var perSource: [String: Int] = [:]
        var seen = Set<String>()
        var kept: [PhoneMessageIn] = []
        for m in messages.sorted(by: { $0.at > $1.at }) {
            guard sources.contains(m.source), isMessageId(m.id), seen.insert(m.source + "\u{1F}" + m.id).inserted else { continue }
            let count = perSource[m.source, default: 0]
            guard count < maxMessagesPerSource else { continue }
            perSource[m.source] = count + 1
            var clean = m
            clean.kind = kinds.contains(m.kind) ? m.kind : "generic"
            clean.sender = oneLine(m.sender, maxSenderChars)
            clean.channel = m.channel.map { oneLine($0, maxSenderChars) }.flatMap { $0.isEmpty ? nil : $0 }
            (clean.text, clean.truncated) = body(m.text, maxMessageChars)
            clean.files = min(99, max(0, m.files))
            kept.append(clean)
        }
        // Over the total, the oldest go, but never the newest of a source.
        while kept.count > maxMessages {
            let newest = Set(sources.compactMap { s in kept.first(where: { $0.source == s })?.id })
            guard let drop = kept.lastIndex(where: { !newest.contains($0.id) }) else { break }
            kept.remove(at: drop)
        }
        return kept
    }

    private static func messageJSON(_ m: PhoneMessageIn, textChars: Int) -> [String: Any] {
        var v: [String: Any] = ["id": m.id, "source": m.source, "kind": m.kind, "sender": m.sender,
                                "text": PhoneLinkProtocol.clip(m.text, textChars), "at": m.at, "read": m.read,
                                "canReply": m.canReply]
        if let c = m.channel { v["channel"] = c }
        if m.audio { v["audio"] = true }
        if m.photo { v["photo"] = true }
        if m.files > 0 { v["files"] = m.files }
        if m.truncated || PhoneLinkProtocol.length(m.text) > textChars { v["truncated"] = true }
        return v
    }

    /// The `inbox` line: how many wait per source, and the messages. Texts are cut shorter, then the oldest
    /// messages dropped, until the line fits `inboxLineBudget`.
    static func inboxLine(_ inbox: PhoneInboxIn) -> String {
        let messages = cleanMessages(inbox.messages)
        let unread = Self.unread(inbox.messages)
        var textChars = maxMessageChars
        var keep = messages.count
        while true {
            let list = messages.prefix(keep).map { messageJSON($0, textChars: textChars) }
            let line = PhoneLinkProtocol.json(["type": "inbox", "unread": unread, "messages": Array(list)])
            if line.utf8.count <= inboxLineBudget || keep == 0 { return line }
            if textChars > 200 { textChars /= 2 } else { keep /= 2 }
        }
    }

    static func replyDoneLine(replyId: String) -> String {
        PhoneLinkProtocol.json(["type": "replyDone", "replyId": replyId])
    }

    static func replyErrorLine(replyId: String, reason: String) -> String {
        PhoneLinkProtocol.json(["type": "replyError", "replyId": replyId, "reason": replyReasons.contains(reason) ? reason : "failed"])
    }
}

// MARK: - Agenda (cap `agenda`)

struct PhoneMeetingIn: Equatable, Sendable {
    var id: String
    /// `onboarding` or `backoffice`.
    var department: String
    var stage: String
    var start: UInt64
    var end: UInt64
    /// The customer, as the panel titles the card.
    var title: String
    var publicId: String? = nil
    var attempt: Int = 1
    var attemptState: String = ""
    var meetingState: String = ""
}

struct PhoneAgendaIn: Equatable, Sendable {
    /// `off`, `signedOut`, `loading`, `ready`, `noPanelAccess` or `failed`.
    var status: String
    var meetings: [PhoneMeetingIn]
    var updatedAt: UInt64? = nil
}

extension PhoneLinkServices {
    private static func shortId(_ s: String) -> String { oneLine(s, 64) }

    static func agendaLine(_ agenda: PhoneAgendaIn?) -> String {
        guard let agenda else { return PhoneLinkProtocol.json(["type": "agenda", "status": "off", "meetings": [Any]()]) }
        let meetings: [[String: Any]] = agenda.meetings
            .filter { !$0.id.isEmpty && $0.end >= $0.start }
            .sorted { $0.start < $1.start }
            .prefix(maxMeetings)
            .map { m in
                var v: [String: Any] = ["id": shortId(m.id),
                                        "department": m.department == "onboarding" ? "onboarding" : "backoffice",
                                        "stage": shortId(m.stage), "start": m.start, "end": m.end,
                                        "title": oneLine(m.title, maxMeetingTextChars), "attempt": min(99, max(1, m.attempt)),
                                        "attemptState": shortId(m.attemptState), "meetingState": shortId(m.meetingState)]
                if let p = m.publicId.map({ oneLine($0, 32) }), !p.isEmpty { v["publicId"] = p }
                return v
            }
        var v: [String: Any] = ["type": "agenda", "status": agendaStatuses.contains(agenda.status) ? agenda.status : "failed",
                                "meetings": meetings]
        if let u = agenda.updatedAt { v["updatedAt"] = u }
        return PhoneLinkProtocol.json(v)
    }
}

// MARK: - Home (with any of the caps above)

struct PhoneHomeIn: Equatable, Sendable {
    /// The pill in focus on the island: an agent's session or a service.
    var focus: String?
    /// Whether Home holds the player right now.
    var showsPlayer: Bool
    /// The source whose last message Home shows whenever it does not hold the player, nil when that is no message. The
    /// same with a song on or without one: a phone that is not told of the player must not read it off this.
    var source: String?
}

extension PhoneLinkServices {
    static func homeLine(_ h: PhoneHomeIn) -> String {
        var v: [String: Any] = ["type": "home", "showsPlayer": h.showsPlayer]
        if let f = h.focus, !f.isEmpty { v["focus"] = oneLine(f, 128) }
        if let s = h.source, sources.contains(s) { v["source"] = s }
        return PhoneLinkProtocol.json(v)
    }
}
