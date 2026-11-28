import Foundation

// MARK: - The island's other cards, as the computer sends them
//
// The player, the messages from Ato, Mattermost and WhatsApp, today's Agenda and what Home shows
// (docs/PHONE_LINK.md, "The island's other cards"; the Mac side is PhoneLinkServices.swift). Parsed as
// strictly as the rest: a field that breaks the limits drops the item, never the connection.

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

    /// "in channel", or "Ato · direct": the island's origin line, word for word as HomeMessageView writes it.
    var origin: String {
        if let channel, !channel.isEmpty { return "in \(channel)" }
        return "\(source.displayName) · direct"
    }
}

struct InboxInfo: Equatable, Sendable {
    var messages: [InboxItem] = []
    var unread: [MessageSource: Int] = [:]
    /// The services with a pill on the island, in its order.
    var sources: [MessageSource] = []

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
                             files: max(0, (m["files"] as? NSNumber)?.intValue ?? 0), canReply: m["canReply"] as? Bool ?? false)
        }
        .prefix(S.maxMessages).map { $0 }
        for (k, v) in (o["unread"] as? [String: Any] ?? [:]) {
            if let source = MessageSource(rawValue: k), let n = (v as? NSNumber)?.intValue, n > 0 { unread[source] = n }
        }
        sources = (o["sources"] as? [Any] ?? []).compactMap { ($0 as? String).flatMap(MessageSource.init(rawValue:)) }
    }

    /// The newest message of a source, read or not: what Home shows for it.
    func last(from source: MessageSource) -> InboxItem? {
        messages.filter { $0.source == source }.max { $0.at < $1.at }
    }

    func messages(from source: MessageSource) -> [InboxItem] {
        messages.filter { $0.source == source }.sorted { $0.at > $1.at }
    }

    /// The services worth a row: those with a pill, and any other that has said something.
    var shownSources: [MessageSource] {
        let extra = MessageSource.allCases.filter { s in !sources.contains(s) && messages.contains { $0.source == s } }
        return sources + extra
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
    var content: HomeContent
    var focus: String?
    var showsPlayer: Bool
    var source: MessageSource?

    init(content: HomeContent = .defaultChoice, focus: String? = nil, showsPlayer: Bool = false, source: MessageSource? = nil) {
        self.content = content
        self.focus = focus
        self.showsPlayer = showsPlayer
        self.source = source
    }

    init(_ o: [String: Any]) {
        content = (o["content"] as? String).flatMap(HomeContent.init(rawValue:)) ?? .defaultChoice
        focus = o["focus"] as? String
        showsPlayer = o["showsPlayer"] as? Bool ?? false
        source = (o["source"] as? String).flatMap(MessageSource.init(rawValue:))
    }
}

extension MessageSource: Identifiable {
    public var id: String { rawValue }
}
