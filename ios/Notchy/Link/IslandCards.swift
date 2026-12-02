import Foundation

// MARK: - The island's other cards, as the computer sends them
//
// The service pills and their Mochis, the player, the messages from Ato, Mattermost and WhatsApp, today's
// Agenda and what Home shows (docs/PHONE_LINK.md, "The island's other cards"; the Mac side is
// PhoneLinkServices.swift). Parsed as strictly as the rest: a field that breaks the limits drops the item,
// never the connection.

/// One of the island's service pills — Mattermost, Ato, WhatsApp, Notifications, Now Playing — and what its
/// Mochi looks like on the computer right now. The computer sends the facts; what is drawn from them is the
/// island's own rule (PillPresence.swift, AtoBotView.swift), so the Mochi here is the one over there.
struct PillInfo: Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var color: String
    var state: BotState = .idle
    var presence: PillPresence = .awake
    /// Whether its service answers; nil for a pill with no service behind it (the player, Notifications).
    var link: PillLink?
    var character = MochiCharacter()

    init(id: String, name: String, color: String, state: BotState = .idle, presence: PillPresence = .awake,
         link: PillLink? = nil, character: MochiCharacter = MochiCharacter()) {
        self.id = id
        self.name = name
        self.color = color
        self.state = state
        self.presence = presence
        self.link = link
        self.character = character
    }

    init?(_ o: [String: Any]) {
        let S = PhoneLinkServices.self
        guard let id = o["id"] as? String, !id.isEmpty, PhoneLinkProtocol.length(id) <= S.maxPillChars,
              let name = o["name"] as? String, !name.isEmpty,
              let color = o["color"] as? String, PhoneLinkProtocol.isColor(color) else { return nil }
        self.init(id: id, name: PhoneLinkProtocol.clip(name, S.maxPillChars), color: color,
                  state: BotState(rawValue: o["state"] as? String ?? "") ?? .idle,
                  presence: PillPresence(rawValue: o["presence"] as? String ?? "") ?? .awake,
                  link: (o["link"] as? String).flatMap(PillLink.init(rawValue:)),
                  character: ServerMessage.character(o["character"] as? [String: String]))
    }

    /// A service whose pill the computer did not name: its own colour on a plain Mochi.
    init(_ source: MessageSource) {
        self.init(id: source.pillID, name: source.displayName, color: source.accentHex)
    }

    /// The `pills` line, in the island's order.
    static func list(_ o: [String: Any]) -> [PillInfo] {
        var seen = Set<String>()
        return Array((o["pills"] as? [Any] ?? []).compactMap { ($0 as? [String: Any]).flatMap(PillInfo.init(_:)) }
            .filter { seen.insert($0.id).inserted }
            .prefix(PhoneLinkServices.maxPills))
    }

    // MARK: Whose it is

    /// The service whose messages it stands for; nil for the player, and for Notifications, which stands for all.
    var source: MessageSource? { MessageSource.allCases.first { $0.pillID == id } }
    var isPlayer: Bool { id == PillPresenceRules.music }
    var isNotifications: Bool { id == PillPresenceRules.notifications }

    /// Its name as this phone says it: "Now Playing" and "Notifications" are catalogue keys, the rest are names.
    var label: String { source?.displayName ?? String(localized: String.LocalizationValue(name)) }

    // MARK: What its Mochi draws (MiniBotCanvasView, BotCanvasView). What Ato does is in PhoneBotView.swift.

    /// Asleep when the pill is not in use and has nothing to say (`BotState.shown`, PillPresenceWatcher.swift).
    var shownState: BotState {
        PillPresenceRules.sleeps(ownIsIdle: state == .idle, presence) ? .sleeping : state
    }

    /// Its colour, faded towards grey while its service cannot be reached.
    var bodyColor: String { PillPresenceRules.bodyHex(color, presence) }
}

struct NowPlayingInfo: Equatable, Sendable {
    var app: String
    var appName: String
    var title: String
    var artist: String
    var album: String
    var playing: Bool
    /// Seconds into the track at `at`, moving at `rate` while playing.
    var position: Double
    var duration: Double
    var rate: Double
    var at: Date
    var artworkId: String?
    var skipBack: Int
    var skipForward: Int

    /// nil for the bare line: nothing is loaded.
    init?(_ o: [String: Any]) {
        guard let title = o["title"] as? String, !title.isEmpty else { return nil }
        let S = PhoneLinkServices.self
        let num = { (k: String) -> Double in
            let v = (o[k] as? NSNumber)?.doubleValue ?? 0
            return v.isFinite ? max(0, v) : 0
        }
        self.title = PhoneLinkProtocol.clip(title, S.maxMediaTextChars)
        app = PhoneLinkProtocol.clip(o["app"] as? String ?? "", S.maxMediaTextChars)
        appName = PhoneLinkProtocol.clip(o["appName"] as? String ?? "", S.maxMediaTextChars)
        artist = PhoneLinkProtocol.clip(o["artist"] as? String ?? "", S.maxMediaTextChars)
        album = PhoneLinkProtocol.clip(o["album"] as? String ?? "", S.maxMediaTextChars)
        playing = o["playing"] as? Bool ?? false
        position = num("position")
        duration = num("duration")
        rate = min(4, num("rate"))
        let ms = num("at")
        at = ms > 0 ? Date(timeIntervalSince1970: ms / 1000) : Date()
        artworkId = o["artworkId"] as? String
        skipBack = min(600, max(1, (o["skipBack"] as? NSNumber)?.intValue ?? 15))
        skipForward = min(600, max(1, (o["skipForward"] as? NSNumber)?.intValue ?? 15))
    }

    /// Where the track is now, reckoned from the last line, as the Mac's `PlaybackState.estimatedTime`.
    func elapsed(at now: Date = Date()) -> Double {
        guard playing else { return min(position, duration > 0 ? duration : position) }
        let advanced = position + max(0, now.timeIntervalSince(at)) * rate
        return duration > 0 ? min(advanced, duration) : advanced
    }
}

struct InboxItem: Hashable, Identifiable, Sendable {
    var id: String
    var source: MessageSource
    /// `directMessage`, `mention`, `channel` or `generic`.
    var kind: String
    var sender: String
    var channel: String?
    var text: String
    var at: Date
    var read: Bool
    var audio: Bool
    var photo: Bool
    var files: Int
    var canReply: Bool
    /// The computer cut the text: there is more of it there.
    var truncated: Bool

    /// Which message this is, whatever service it came from: two services may use the same id.
    var key: String { source.rawValue + "\u{1F}" + id }

    /// "in channel", or "Ato · direct": the island's origin line (HomeMessageView), in this phone's language.
    var origin: String {
        if let channel, !channel.isEmpty { return String(localized: "in \(channel)") }
        return String(localized: "\(source.displayName) · direct")
    }
}

struct InboxInfo: Equatable, Sendable {
    var messages: [InboxItem] = []
    /// How many wait, per service: every one the island holds, which can be more than came in `messages`.
    var unread: [MessageSource: Int] = [:]

    init() {}

    init(_ o: [String: Any]) {
        let S = PhoneLinkServices.self
        var seen = Set<String>()
        messages = (o["messages"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }.compactMap { m -> InboxItem? in
            guard let id = m["id"] as? String, S.isMessageId(id),
                  let source = (m["source"] as? String).flatMap(MessageSource.init(rawValue:)),
                  seen.insert(source.rawValue + "\u{1F}" + id).inserted else { return nil }
            let ms = (m["at"] as? NSNumber)?.doubleValue ?? 0
            return InboxItem(id: id, source: source, kind: m["kind"] as? String ?? "generic",
                             sender: PhoneLinkProtocol.clip(m["sender"] as? String ?? "", S.maxSenderChars),
                             channel: (m["channel"] as? String).map { PhoneLinkProtocol.clip($0, S.maxSenderChars) },
                             text: PhoneLinkProtocol.clip(m["text"] as? String ?? "", S.maxMessageChars),
                             at: Date(timeIntervalSince1970: max(0, ms) / 1000), read: m["read"] as? Bool ?? false,
                             audio: m["audio"] as? Bool ?? false, photo: m["photo"] as? Bool ?? false,
                             files: max(0, (m["files"] as? NSNumber)?.intValue ?? 0), canReply: m["canReply"] as? Bool ?? false,
                             truncated: m["truncated"] as? Bool ?? false)
        }
        .prefix(S.maxMessages).map { $0 }
        for (k, v) in (o["unread"] as? [String: Any] ?? [:]) {
            if let source = MessageSource(rawValue: k), let n = (v as? NSNumber)?.intValue, n > 0 { unread[source] = n }
        }
    }

    /// The messages of a service, newest first; of every service for nil, which is the Notifications pill's list.
    func messages(from source: MessageSource?) -> [InboxItem] {
        messages.filter { source == nil || $0.source == source }.sorted { $0.at > $1.at }
    }

    /// The newest message, read or not: what Home shows for a service.
    func last(from source: MessageSource?) -> InboxItem? { messages(from: source).first }

    func waiting(from source: MessageSource?) -> Int {
        source.map { unread[$0] ?? 0 } ?? unread.values.reduce(0, +)
    }
}

struct MeetingInfo: Equatable, Identifiable, Sendable {
    var id: String
    var department: AgendaDepartment
    var stage: String
    var start: Date
    var end: Date
    var title: String
    var publicId: String?
    var attempt: Int
    var attemptState: String
    var meetingState: String

    /// The island's own model, so its rules (phase, labels) apply unchanged.
    var meeting: AgendaMeeting {
        AgendaMeeting(attemptID: id, meetingID: id, caseID: id, department: department, stageKey: stage, start: start, end: end,
                      title: title, publicID: publicId, attemptSequence: attempt, attemptState: attemptState, meetingState: meetingState)
    }
}

struct AgendaInfo: Equatable, Sendable {
    /// `off`, `signedOut`, `loading`, `ready`, `noPanelAccess` or `failed`.
    var status: String = "off"
    var meetings: [MeetingInfo] = []
    var updatedAt: Date?

    init() {}

    init(_ o: [String: Any]) {
        let S = PhoneLinkServices.self
        status = (o["status"] as? String).flatMap { S.agendaStatuses.contains($0) ? $0 : nil } ?? "failed"
        let ms = { (v: Any?) -> Date? in
            guard let n = (v as? NSNumber)?.doubleValue, n > 0 else { return nil }
            return Date(timeIntervalSince1970: n / 1000)
        }
        meetings = (o["meetings"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }.compactMap { m -> MeetingInfo? in
            guard let id = m["id"] as? String, !id.isEmpty, let start = ms(m["start"]), let end = ms(m["end"]), end >= start else { return nil }
            return MeetingInfo(id: id, department: AgendaDepartment(rawValue: m["department"] as? String ?? "") ?? .backoffice,
                               stage: m["stage"] as? String ?? "", start: start, end: end,
                               title: PhoneLinkProtocol.clip(m["title"] as? String ?? "", S.maxMeetingTextChars),
                               publicId: (m["publicId"] as? String).map { PhoneLinkProtocol.clip($0, 32) },
                               attempt: max(1, (m["attempt"] as? NSNumber)?.intValue ?? 1),
                               attemptState: m["attemptState"] as? String ?? "", meetingState: m["meetingState"] as? String ?? "")
        }
        .prefix(S.maxMeetings).map { $0 }
        updatedAt = ms(o["updatedAt"])
    }
}

/// What the island's Home shows right now, decided by the computer.
struct HomeInfo: Equatable, Sendable {
    /// The pill in focus: an agent's session or a service.
    var focus: String?
    var showsPlayer: Bool
    /// The service whose last message Home holds whenever it does not hold the player.
    var source: MessageSource?

    init(focus: String? = nil, showsPlayer: Bool = false, source: MessageSource? = nil) {
        self.focus = focus
        self.showsPlayer = showsPlayer
        self.source = source
    }

    init(_ o: [String: Any]) {
        focus = o["focus"] as? String
        showsPlayer = o["showsPlayer"] as? Bool ?? false
        source = (o["source"] as? String).flatMap(MessageSource.init(rawValue:))
    }
}

extension MessageSource: Identifiable {
    public var id: String { rawValue }
}
