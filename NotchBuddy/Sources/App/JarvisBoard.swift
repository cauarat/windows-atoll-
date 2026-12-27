import Foundation

// Jarvis's own notices panel, inside the island: what is on it, in which
// colour, in which order, and what went wrong.
//
// Pure, like `JarvisRules`: `tests/JarvisBoardTests.swift` holds it. The words
// are in `JarvisInboxView`, because they are translated there.

/// The four tabs of his panel, in the order it has them.
enum JarvisColor: String, CaseIterable, Sendable {
    case standby, arrived, fault, todo

    /// What went wrong is in this one too, whatever the tab it is under.
    static let red = "#F4505E"

    var hex: String {
        switch self {
        case .standby: return Self.red
        case .arrived: return "#60A5FA"
        case .fault:   return "#FACC15"
        case .todo:    return "#34D399"
        }
    }
}

/// A comment of his that the panel has not taken yet.
struct JarvisComment: Equatable, Sendable {
    var id: String
    var client: String
    var text: String
    var reason: String
    var at: Date?
}

/// A client whose tracking stopped, and why.
struct JarvisTrack: Equatable, Sendable {
    struct Source: Equatable, Sendable { var name: String; var says: String }
    var client: String
    var name: String
    var state: String
    var at: Date?
    /// The carrier the invoice names, when Jarvis does not know it.
    var carrier = ""
    var field = ""
    var sources: [Source] = []

    /// This verdict and no later one: another reason to stop is another notice.
    var key: String {
        ([client, state, field] + (sources.isEmpty ? [carrier] : sources.map { "\($0.name)=\($0.says)" })).joined(separator: "|")
    }
}

/// One line of the panel.
struct JarvisItem: Equatable, Identifiable, Sendable {
    enum Source: Equatable, Sendable {
        case standby(JarvisCase), arrival(JarvisArrival), fault(JarvisFault)
        case mask(JarvisMask), comment(JarvisComment), track(JarvisTrack)
        /// What Notchy was told and the panel has no tab for.
        case notice(JarvisNotice)
    }
    enum Group: Equatable, Sendable {
        case late, soon, stage(String), day(Date), masks, comments, tracking, others
    }
    enum Trouble: Equatable, Sendable { case audit, error }

    var id: String
    var color: JarvisColor
    var group: Group
    var source: Source
    var name: String
    /// The client's code, as Jarvis's tools take it.
    var code = ""
    var caseID = ""
    var at: Date?
    var trouble: Trouble?

    var hex: String { trouble == nil ? color.hex : JarvisColor.red }

    /// A mask leaves when it is approved or thrown away, and by nothing else.
    var canBeRead: Bool { if case .mask = source { return false } else { return true } }

    /// Taken off one by one. What Standby and the new clients show is where the
    /// client is, so those only leave all together.
    var clears: Bool { canBeRead && (color == .fault || color == .todo) }

    /// The card the store knows how to run, with this client in it.
    var notice: JarvisNotice {
        let kind: JarvisKind
        switch source {
        case .notice(let n): return n
        case .standby:       kind = .standby
        case .arrival:       kind = .arrival
        case .fault, .comment: kind = .task
        case .mask:          kind = .mask
        case .track:         kind = .tracking
        }
        return JarvisNotice(id: id, kind: kind, caseID: caseID, code: code, name: name, hex: hex, good: trouble == nil)
    }
}

enum JarvisBoard {
    /// How far ahead a return is worth showing: the panel's own three days.
    static let soon: TimeInterval = 3 * 86_400

    /// The kinds of notice with no tab of their own. The others are already
    /// there as what they are about: the client, the error, the mask.
    static let others: Set<JarvisKind> = [.audit, .stage, .minutes, .recording, .tracking]

    static func items(_ r: JarvisReading, inbox: [JarvisNotice] = [], read: Set<String> = [], settings: JarvisSettings, me: String,
                      now: Date, calendar: Calendar) -> [JarvisItem] {
        var byCode: [String: JarvisCase] = [:], byID: [String: JarvisCase] = [:]
        for c in r.cases {
            byID[c.id] = c
            for code in c.codes where byCode[code] == nil { byCode[code] = c }
        }
        func covered(_ c: JarvisCase?) -> Bool { JarvisRules.covers(c, settings, me: me) }

        // The errors first: they are what turns the rest red.
        let faults = (r.faults ?? []).filter { f in
            !f.seen && !read.contains(f.itemID) && (f.client.isEmpty || covered(byCode[f.client]))
        }.sorted { $0.last > $1.last }
        var lastFault: [String: Double] = [:]
        for f in faults {
            for client in Set(f.clients + [f.client]) where !client.isEmpty {
                let who = byCode[client]?.id ?? client
                lastFault[who] = max(lastFault[who] ?? 0, f.last)
            }
        }
        /// An error of the client's since then, that he has not put away.
        func failed(_ who: String, since at: Date?) -> Bool {
            lastFault[who].map { $0 >= (at?.timeIntervalSince1970 ?? 0) } ?? false
        }

        let today = JarvisTime.day(now, calendar)
        var standby: [JarvisItem] = []
        for c in r.cases where c.stage == JarvisStage.standby && covered(c) {
            guard let back = c.returnsAt, back.timeIntervalSince(now) <= soon else { continue }
            let left = back.timeIntervalSince(now), late = left <= 0
            let period = c.standbyID.isEmpty ? "\(c.id):\(c.standbySince?.timeIntervalSince1970 ?? 0)" : c.standbyID
            let mark = late ? today : left <= 86_400 ? "24h" : "3d"
            standby.append(JarvisItem(id: "standby|\(period)|\(mark)", color: .standby, group: late ? .late : .soon, source: .standby(c),
                                      name: c.name, code: c.code, caseID: c.id, at: back))
        }
        standby.sort { ($0.at ?? now) < ($1.at ?? now) }

        let order = Dictionary(uniqueKeysWithValues: JarvisStage.all.enumerated().map { ($1.name, $0) })
        var arrived: [JarvisItem] = []
        for a in r.arrivals ?? [] {
            let c = byID[a.caseID]
            guard !settings.stagesOff.contains(a.stage), covered(c) else { continue }
            var item = JarvisItem(id: a.noticeID, color: .arrived, group: .stage(a.stage), source: .arrival(a),
                                  name: c?.name ?? a.name, code: c?.code ?? "", caseID: a.caseID, at: a.at)
            if c?.audit?.approved == false { item.trouble = .audit }
            else if let c, failed(c.id, since: a.at) { item.trouble = .error }
            arrived.append(item)
        }
        arrived = arrived.enumerated().sorted { x, y in
            let a = order[x.element.stage] ?? order.count, b = order[y.element.stage] ?? order.count
            if a != b { return a < b }
            if x.element.stage != y.element.stage { return x.element.stage < y.element.stage }
            let s = x.element.at ?? .distantPast, t = y.element.at ?? .distantPast
            return s == t ? x.offset < y.offset : s > t
        }.map(\.element)

        let errors = faults.map { f in
            let at = Date(timeIntervalSince1970: f.last), c = byCode[f.client]
            return JarvisItem(id: f.itemID, color: .fault, group: .day(calendar.startOfDay(for: at)), source: .fault(f),
                              name: c?.name ?? (f.client.isEmpty ? "Jarvis" : f.client), code: f.client, caseID: c?.id ?? "", at: at)
        }

        func newest(_ items: [JarvisItem]) -> [JarvisItem] { items.sorted { ($0.at ?? .distantPast) > ($1.at ?? .distantPast) } }
        func todo(_ id: String, _ group: JarvisItem.Group, _ source: JarvisItem.Source, _ client: String, or name: String,
                  at: Date?, _ trouble: JarvisItem.Trouble?) -> JarvisItem? {
            let c = byCode[client]
            guard covered(c) else { return nil }
            return JarvisItem(id: id, color: .todo, group: group, source: source, name: c?.name ?? (name.isEmpty ? client : name),
                              code: client, caseID: c?.id ?? "", at: at, trouble: trouble)
        }
        let masks = newest((r.masks ?? []).compactMap { m in
            todo(m.noticeID, .masks, .mask(m), m.client, or: "", at: m.at,
                 failed(byCode[m.client]?.id ?? m.client, since: m.at) ? .error : nil)
        })
        let comments = newest((r.comments ?? []).compactMap { todo("comment|\($0.id)", .comments, .comment($0), $0.client, or: "", at: $0.at, .error) })
        let tracks = newest((r.tracks ?? []).compactMap { todo("track|\($0.key)", .tracking, .track($0), $0.client, or: $0.name, at: $0.at, .error) })
        let stuck = Set((r.tracks ?? []).map { byCode[$0.client]?.id ?? $0.client })
        let rest = newest(inbox.compactMap { n in
            guard others.contains(n.kind), n.good || n.kind != .tracking || !(stuck.contains(n.caseID) || stuck.contains(n.code)) else { return nil }
            return JarvisItem(id: n.id, color: .todo, group: .others, source: .notice(n), name: n.name.isEmpty ? "Jarvis" : n.name,
                              code: n.code, caseID: n.caseID, at: n.at, trouble: n.good ? nil : n.kind == .audit ? .audit : .error)
        })

        return (standby + arrived + errors + masks + comments + tracks + rest).filter { !read.contains($0.id) }
    }

    /// What was marked as read and is still in Jarvis. A question he did not
    /// answer this time forgets nothing.
    static func pruned(_ read: Set<String>, by r: JarvisReading, now: Date, calendar: Calendar) -> Set<String> {
        guard !read.isEmpty else { return read }
        let live = Set(items(r, settings: JarvisSettings(stagesOff: []), me: "", now: now, calendar: calendar).map(\.id))
        let silent = [("arrival|", r.arrivals == nil), ("fault|", r.faults == nil), ("mask|", r.masks == nil),
                      ("comment|", r.comments == nil), ("track|", r.tracks == nil)].filter(\.1).map(\.0)
        return read.filter { id in live.contains(id) || silent.contains { id.hasPrefix($0) } }
    }
}

private extension JarvisItem {
    var stage: String { if case .stage(let s) = group { return s } else { return "" } }
}

extension JarvisNotice {
    /// What this is called on the panel: an error told as a card of its own is
    /// a line there too.
    var itemID: String {
        for told in ["task|", "session|"] where id.hasPrefix(told) { return "fault|" + id.dropFirst(told.count) }
        return id
    }
}

extension JarvisFault {
    /// The same error happening again is another notice.
    var itemID: String { "fault|\(id)|\(last)" }
}

extension JarvisReading {
    /// This reading, with the last one's answers where Jarvis gave none: a
    /// question that failed must not empty its tab.
    func filled(from old: JarvisReading) -> JarvisReading {
        var r = self
        r.arrivals = arrivals ?? old.arrivals
        r.faults = faults ?? old.faults
        r.masks = masks ?? old.masks
        r.comments = comments ?? old.comments
        r.tracks = tracks ?? old.tracks
        return r
    }
}
