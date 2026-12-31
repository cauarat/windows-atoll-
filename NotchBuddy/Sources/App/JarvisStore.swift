#if !APPSTORE

import AppKit
import Combine
import Foundation

/// The day in four numbers and four short lists.
struct JarvisDay: Equatable {
    struct Row: Equatable { var text: String; var side = ""; var caseID = "" }
    struct Column: Equatable { var title: String; var rows: [Row] }
    var evening: Bool
    /// Opened from his button, at whatever time it is, and not at 8:30 or 17:30.
    var asked = false
    var clock: String
    var numbers: [(value: Int, label: String)]
    var columns: [Column]

    static func == (a: JarvisDay, b: JarvisDay) -> Bool {
        a.evening == b.evening && a.clock == b.clock && a.columns == b.columns
            && a.numbers.map(\.value) == b.numbers.map(\.value)
    }
}

/// Jarvis's notices: asking him what is new, one card at a time, and doing what
/// its buttons say.
///
/// What counts as new is in `JarvisRules`, pure and tested. This is the half
/// with the clock, the network and the island. Three things hold everywhere:
/// nothing that writes in Jarvis happens without a click on this card and a
/// second one to confirm; the one message that leaves from here is the first one
/// to a client whose audit passed, on the click of the button that says so; and
/// with the switch off not one request leaves.
@MainActor
final class JarvisStore: ObservableObject {
    static let shared = JarvisStore()

    enum Link { case off, trying, up, down }
    enum MaskAction: Equatable { case approve, redo, discard }
    enum Phase: Equatable {
        /// The notice as it arrived.
        case offer
        /// Jarvis is on it. The name of the work, already translated, and the
        /// step he says he is at.
        case working(String, step: String = "")
        /// The mask's own text, or a message ready to copy.
        case reading(String), draft(String)
        case confirm(MaskAction)
        /// Writing his comment in the panel, asked once more.
        case confirmComment
        /// The first message: the step it is at, and whether it can be stopped.
        case sending(String, stops: Bool)
        /// One may have reached the client already: whether to send another.
        case again(String)
        /// Stopped before it left.
        case stopped(String)
        /// The profile opened, and the card waits for him to come back.
        case opened
        /// Where the mask he approved ended.
        case panel(JarvisPanel)
        /// What Jarvis answered.
        case said(String, good: Bool)
    }

    @Published private(set) var enabled: Bool
    @Published private(set) var settings: JarvisSettings
    @Published private(set) var link = Link.off
    @Published private(set) var current: JarvisNotice?
    @Published private(set) var day: JarvisDay?
    @Published private(set) var phase = Phase.offer
    @Published private(set) var pinned = false
    @Published private(set) var copied = false
    /// Jarvis's own switch for looking by itself. Nil until he has said.
    @Published private(set) var searchesAlone: Bool?
    /// The last reading: what the Ato chip and the summaries are made of.
    @Published private(set) var reading = JarvisReading()

    /// His panel, in its four colours: what his button opens.
    @Published private(set) var board: [JarvisItem] = []
    /// The colour whose list is open, or all four together.
    @Published private(set) var color: JarvisColor?
    /// The line of it whose card is on screen.
    @Published private(set) var item: JarvisItem?
    /// Where its list is scrolled to on the way back.
    private(set) var lastOpened: String?
    /// The card on screen was opened out of the panel, and goes back to it.
    @Published private(set) var fromInbox = false

    /// The notices with no tab in his panel: they wait at the end of To Do.
    private var inbox: [JarvisNotice] = [] { didSet { save(inbox, Self.inboxKey); rebuild() } }
    /// What he marked as read here. Jarvis is not told: his own list is his.
    private var read: Set<String> = [] { didSet { save(read, Self.readKey); rebuild() } }

    private var queue: [JarvisNotice] = []
    /// The morning's or the evening's summary, until the island is free for it.
    private var nextDay: JarvisDay?
    /// How a mask of his ended with its card already closed, when it did not
    /// simply go in. It comes back by itself: nobody else tells him.
    private var ends: [(notice: JarvisNotice, phase: Phase, mask: (client: String, id: String, text: String)?)] = []
    /// The list is what he has open: what is in it needs no card of its own.
    private var browsing = false
    private var seen: JarvisSeen
    private var me = ""
    private var mask: (client: String, id: String, text: String)?
    private var poll: DispatchWorkItem?
    private var advance: DispatchWorkItem?
    private var polling = false
    /// Jarvis's mark at the last reading. Nil in one that has none to give.
    private var mark: String?
    private var listener: Task<Void, Never>?
    private var readAt = Date.distantPast
    private var meetingsAsked = Date.distantPast
    private var askingMeetings = false
    private var shownAt = Date.distantPast
    private var work = 0
    /// Where his window is being taken to right now.
    private var opening: String?
    private var cancellables = Set<AnyCancellable>()
    private var started = false
    /// Made-up notices for a look at the cards: nothing of it is saved.
    private var previewing = false

    static let enabledKey = "jarvisEnabled"
    static let settingsKey = "jarvisSettings"
    static let seenKey = "jarvisSeen"
    static let inboxKey = "jarvisInbox"
    static let readKey = "jarvisRead"
    static let addressKey = "jarvisAddress"
    /// His button was put on the island's border once. Taken off, it stays off.
    static let buttonKey = "jarvisButtonPlaced"
    /// How often everything is read with nothing heard: what changes outside
    /// Jarvis's own files, and one from before he told of the rest.
    private static let pollEvery: TimeInterval = 90
    /// He writes in bursts, and one reading takes in the whole of one.
    private static let readsApart: TimeInterval = 5
    /// He is not there: a question nobody answers costs nothing.
    private static let triesApart: TimeInterval = 30
    private static let meetingsEvery: TimeInterval = 15 * 60
    /// How long a card nobody answered stays one hover away.
    private static let reachable: TimeInterval = 10 * 60

    let base: URL
    private var client: JarvisClient { JarvisClient(base: base) }
    private let defaults = UserDefaults.standard

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    private init() {
        let d = UserDefaults.standard
        enabled = JarvisPermit.switchedOn(d.object(forKey: Self.enabledKey) as? Bool)
        settings = Self.load(Self.settingsKey) ?? JarvisSettings()
        seen = Self.load(Self.seenKey) ?? JarvisSeen()
        let env = ProcessInfo.processInfo.environment
        // A made-up card must not reach the real Jarvis with a made-up client.
        let address = env["NOTCHY_JARVIS_ADDRESS"]
            ?? (env["NOTCHY_SEED_JARVIS"] != nil ? "http://127.0.0.1:9" : d.string(forKey: Self.addressKey)) ?? ""
        let url = URL(string: address)
        base = url?.host != nil ? url! : URL(string: "http://127.0.0.1:8420")!
        if enabled {
            inbox = (Self.load(Self.inboxKey) ?? []).filter { JarvisBoard.others.contains($0.kind) }
            read = Self.load(Self.readKey) ?? []
            rebuild()
        }
    }

    private static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        guard !previewing, let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }

    // MARK: - What the island asks

    /// A card is waiting, so opening the island by hand finds it.
    var awaits: Bool {
        guard current != nil || day != nil else { return false }
        return pinned || isBusy || Date().timeIntervalSince(shownAt) < Self.reachable
    }

    var isBusy: Bool {
        switch phase {
        case .working, .sending: return true
        default: return false
        }
    }

    /// Whether the card on screen refuses to fold on a timer.
    var holdsIsland: Bool { (current != nil || day != nil) && (pinned || isBusy) }

    /// Pinned, and nothing on it is under way or waits for a word of his: one
    /// that may be covered for a moment, since `islandFolded` puts it back.
    var rests: Bool {
        guard holdsIsland, !isBusy else { return false }
        switch phase {
        case .offer, .opened, .panel, .said, .stopped: return true
        default: return false
        }
    }

    var holdSeconds: TimeInterval { settings.hold.seconds ?? 15 }

    func items(_ c: JarvisColor) -> [JarvisItem] { board.filter { $0.color == c } }

    private func rebuild() {
        let next = JarvisBoard.items(reading, inbox: inbox, read: read, settings: settings, me: me, now: Date(), calendar: calendar)
        if next != board { board = next }
    }

    // MARK: - Lifecycle

    func start() {
        guard JarvisPermit.here, !started else { return }
        started = true
        watchIsland()
        AppState.shared.$mode.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] mode in if mode != .expanded { self?.islandFolded() } }
            .store(in: &cancellables)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.arm(after: 5) }
            .store(in: &cancellables)
        if enabled { placeButton() }
        arm(after: 3)
    }

    /// Switched on, he gets a button round the island, on the side with fewer.
    private func placeButton() {
        guard !previewing, !defaults.bool(forKey: Self.buttonKey) else { return }
        defaults.set(true, forKey: Self.buttonKey)
        let state = AppState.shared, ring = state.edgeButtons, id = IslandEdgeAction.jarvis.rawValue
        guard !ring.contains(where: { $0.action == id }) else { return }
        let left = IslandEdgeLayout.buttons(ring, on: .left).count, right = IslandEdgeLayout.buttons(ring, on: .right).count
        state.islandEdgeButtons = ring + [IslandEdgeButton(id, left <= right ? .left : .right)]
    }

    /// His button: everything still waiting. Only a card he is in the middle of,
    /// or a summary he has not put away, comes before the list.
    func openByHand() {
        if awaits, phase != .offer || day?.asked == false { return }
        show(nil)
        rebuild()
        browse()
    }

    func show(_ c: JarvisColor?) { lastOpened = nil; color = c }

    /// One step back inside his panel. False on its first page: nothing here is
    /// left to go back to.
    func stepBack() -> Bool {
        guard !isBusy else { return false }
        if fromInbox {
            switch phase {
            case .reading, .confirm, .confirmComment: phase = .offer
            default: browse()
            }
        } else if current == nil, day == nil, color != nil { color = nil } else { return false }
        return true
    }

    /// Back to the list, from a notice or the summary opened out of it. Not in
    /// the middle of something Jarvis is doing: its answer would have no card.
    func backToList() { if !isBusy { browse() } }

    /// Off the list by its arrow, to the island's own first screen.
    func leaveList() { browsing = false }

    private func browse() {
        clear()
        // They are all in the list he is now looking at.
        queue = []
        browsing = true
    }

    /// A notice picked out of the list: its card, with no sound and no timer.
    func open(_ n: JarvisNotice) {
        clear()
        answered.insert(n.id)
        fromInbox = true
        shownAt = Date()
        current = n
    }

    /// A line of the panel: its own card, with what can be done about it.
    func open(_ i: JarvisItem) {
        open(i.notice)
        lastOpened = i.id
        if case .notice = i.source { return }
        item = i
    }

    /// The day as it is now, made of what was already read.
    func openSummary() {
        clear()
        let now = Date()
        fromInbox = true
        day = summary(evening: JarvisTime.minute(now, calendar) >= settings.eveningAt, now: now, asked: true)
    }

    /// Off the list. Nothing changes in Jarvis.
    func dismiss(_ i: JarvisItem) { markRead([i]) }
    func markAllRead(_ c: JarvisColor) { markRead(items(c)) }

    private func markRead(_ items: [JarvisItem]) {
        let gone = Set(items.filter(\.canBeRead).map(\.id)), listed = Set(inbox.map(\.id))
        // His own list says when the others end; the rest only this mark hides.
        read.formUnion(gone.subtracting(listed))
        answered.formUnion(gone)
        forget { gone.contains($0.id) }
    }

    private func dismiss(_ n: JarvisNotice) { forget { $0.id == n.id } }

    private func forget(_ gone: (JarvisNotice) -> Bool) {
        for n in inbox where gone(n) { answered.insert(n.id) }
        queue.removeAll(where: gone)
        inbox.removeAll(where: gone)
    }

    /// The island measures itself from `AppState`, and a card that changed its
    /// text changed the island's height.
    private func watchIsland() {
        objectWillChange
            .sink { if AppState.shared.view == .jarvis { AppState.shared.objectWillChange.send() } }
            .store(in: &cancellables)
    }

    func setEnabled(_ on: Bool) {
        guard JarvisPermit.here || previewing, on != enabled else { return }
        enabled = on
        if !previewing { defaults.set(on, forKey: Self.enabledKey) }
        if on {
            // What happened while it was off is not news.
            seen = JarvisSeen()
            save(seen, Self.seenKey)
            placeButton()
            arm(after: 0.1)
        } else {
            poll?.cancel(); poll = nil
            listener?.cancel(); listener = nil; mark = nil
            queue = []; nextDay = nil; ends = []; link = .off; reading = JarvisReading(); searchesAlone = nil
            inbox = []; read = []; color = nil
            clear()
        }
    }

    func update(_ change: (inout JarvisSettings) -> Void) {
        var next = settings
        change(&next)
        guard next != settings else { return }
        settings = next
        save(next, Self.settingsKey)
        rebuild()
    }

    func setTerm(_ kind: JarvisKind, _ term: JarvisSettings.Term) {
        let end = JarvisSettings.end(of: term, from: Date(), calendar: calendar)
        update { $0.rules[kind.rawValue] = .init(on: true, term: term, until: end) }
    }

    func pause(until date: Date?) { update { $0.pausedUntil = date } }

    // MARK: - Asking

    private func arm(after seconds: TimeInterval) {
        poll?.cancel(); poll = nil
        guard enabled, started, !previewing else { return }
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.ask() } }
        poll = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func ask() {
        guard enabled, !polling else { return }
        polling = true
        listener?.cancel(); listener = nil
        // Once he is known to be away he stays so until he answers, instead of
        // waking on the screen for a second at every try.
        if link == .off { link = .trying }
        let client = client, calendar = calendar
        Task { [weak self] in
            // Before the answers: what changes while they come is heard after.
            let mark = await client.pulse()
            async let map = try? client.get("/api/graph")
            async let new = try? client.get("/api/novos")
            async let faults = try? client.get("/api/erros")
            async let masks = try? client.get("/api/mascaras")
            async let contacted = try? client.get("/api/acompanhamentos")
            async let tracks = try? client.get("/api/rastreio")
            // He lists these through a tool, and only lists: nothing is written.
            async let comments = try? client.post("/api/tool", Self.json(["name": "comentarios_pendentes", "acao": "listar"]), timeout: 10)
            let answers = await (map, new, faults, masks, contacted, tracks, comments)
            // Over a megabyte of map: read away from the island's own thread.
            let reading = await Task.detached(priority: .utility) { () -> JarvisReading? in
                guard let data = answers.0, let g = JarvisParse.graph(data, calendar: calendar) else { return nil }
                return JarvisReading(cases: g.cases, meetings: g.meetings,
                                     arrivals: answers.1.flatMap { JarvisParse.arrivals($0, cases: g.cases, calendar: calendar) },
                                     faults: answers.2.flatMap(JarvisParse.faults),
                                     masks: answers.3.flatMap { JarvisParse.masks($0, calendar: calendar) },
                                     comments: answers.6.flatMap { JarvisParse.comments($0, calendar: calendar) },
                                     tracks: answers.5.flatMap { JarvisParse.tracks($0, calendar: calendar) },
                                     contacted: answers.4.flatMap(JarvisParse.contacted))
            }.value
            await self?.heard(reading, mark: mark)
        }
    }

    /// Asks Jarvis to answer when something changes, so a notice comes when it
    /// happens and not at the next round. Outside the hours nobody listens.
    private func listen() {
        listener?.cancel(); listener = nil
        guard enabled, started, !previewing, link == .up, let mark, settings.isOpenHour(Date(), calendar: calendar) else { return }
        let client = client
        listener = Task { [weak self] in
            while !Task.isCancelled {
                let asked = Date(), now = await client.pulse(since: mark)
                guard !Task.isCancelled else { return }
                guard now != nil else {
                    // Gone in the middle of the question: he is restarting.
                    self?.arm(after: 10)
                    return
                }
                guard now == mark else {
                    self?.changed()
                    return
                }
                // He holds the question while there is nothing. One who does not
                // is not asked in a circle.
                if Date().timeIntervalSince(asked) < 2 { try? await Task.sleep(nanoseconds: 5_000_000_000) }
            }
        }
    }

    private func changed() { arm(after: max(0.3, Self.readsApart - Date().timeIntervalSince(readAt))) }

    private func heard(_ next: JarvisReading?, mark: String?) async {
        defer {
            polling = false
            readAt = Date()
            let quiet = !settings.isOpenHour(readAt, calendar: calendar)
            arm(after: quiet ? 5 * 60 : link == .down ? Self.triesApart : Self.pollEvery)
            self.mark = mark
            listen()
        }
        guard enabled else { return }
        guard let next else { link = .down; return }
        if me.isEmpty || searchesAlone == nil { await askSettings() }
        guard enabled else { return }
        link = .up
        reading = next.filled(from: reading)
        let now = Date()
        var after = seen
        let news = JarvisRules.news(next, seen: &after, settings: settings, me: me, now: now, calendar: calendar)
        seen = after
        let today = JarvisTime.day(now, calendar)
        seen.meetings = seen.meetings.filter { $0.key.hasPrefix(today) }
        save(seen, Self.seenKey)
        func isNew(_ n: JarvisNotice) -> Bool {
            if n.kind == .audit, let here = auditedHere[n.caseID], now.timeIntervalSince(here) < 600 { return false }
            // He read that answer on the card he asked it from.
            if n.kind == .task, let here = ranHere[Self.job(n.about, n.code)], now.timeIntervalSince(here) < 60 { return false }
            // The mask redone from here comes on the card it was asked from.
            if n.kind == .mask, let here = ranHere[Self.job(Self.redoing, n.code)], now.timeIntervalSince(here) < 60 { return false }
            return true
        }
        let cards = news.cards.filter(isNew)
        keep(cards + news.quiet.filter(isNew), now: now, known: inbox.map { JarvisRules.repaired($0, next) })
        read = JarvisBoard.pruned(read, by: next, now: now, calendar: calendar)
        queue = queue.map { JarvisRules.repaired($0, next) }
        queue += cards.filter { n in !read.contains(n.itemID) && current?.id != n.id && !queue.contains { $0.id == n.id } }
        refreshCurrent()
        showNext()
        // The calendar takes a second or more for each meeting, and no card
        // waits for that.
        Task { [weak self] in await self?.meetingsAndDay() }
    }

    /// The card on screen, with what the map knows of its client now.
    @discardableResult private func refreshCurrent() -> JarvisNotice? {
        guard let n = current else { return nil }
        let now = JarvisRules.repaired(n, reading)
        if now != n { current = now }
        return now
    }

    /// Today's minutes, and then the summary, which counts them.
    private func meetingsAndDay() async {
        guard enabled, !askingMeetings else { return }
        askingMeetings = true
        await askMeetings(Date())
        askingMeetings = false
        guard enabled else { return }
        let now = Date(), today = JarvisTime.day(now, calendar)
        let due = JarvisRules.summaryDue(settings, seen: seen, now: now, calendar: calendar)
        if due.morning || due.evening {
            if due.evening { seen.eveningDay = today } else { seen.morningDay = today }
            nextDay = summary(evening: due.evening, now: now)
        }
        save(seen, Self.seenKey)
        if nextDay != nil { showNext() }
    }

    /// What his panel has a tab for is already there; the rest waits in the list.
    private func keep(_ new: [JarvisNotice], now: Date, known: [JarvisNotice]? = nil) {
        let list = JarvisInbox.adding(new.filter { JarvisBoard.others.contains($0.kind) }, to: known ?? inbox, now: now)
        if list != inbox { inbox = list }
    }

    /// Whose machine it is, and Jarvis's own switch.
    func askSettings() async {
        if let data = try? await client.get("/api/assinatura"),
           let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            me = o["nome"] as? String ?? ""
        }
        if let data = try? await client.get("/api/automacoes") { readSwitch(data) }
    }

    private func readSwitch(_ data: Data) {
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let mine = (o?["itens"] as? [[String: Any]])?.first(where: { $0["chave"] as? String == "esteira" }) {
            searchesAlone = mine["ligado"] as? Bool
        }
    }

    /// The one switch here that changes Jarvis himself: it is his, and it is
    /// only ever moved by the click in Settings.
    func setSearchesAlone(_ on: Bool) {
        let before = searchesAlone
        searchesAlone = on
        let client = client, body = Self.json(["chave": "esteira", "ligado": on])
        Task { [weak self] in
            let ok = (try? await client.post("/api/automacoes", body)) != nil
            guard let self else { return }
            if !ok { self.searchesAlone = before }
            if let data = try? await client.get("/api/automacoes") { self.readSwitch(data) }
        }
    }

    /// The minutes and the recording of today's meetings, which only the
    /// calendar knows about: asked for at most every quarter of an hour.
    private func askMeetings(_ now: Date) async {
        guard settings.tells(.minutes, at: now) || settings.tells(.recording, at: now),
              now.timeIntervalSince(meetingsAsked) >= Self.meetingsEvery else { return }
        let meetings = JarvisRules.meetingsToCheck(reading, seen: seen, now: now, calendar: calendar)
        guard !meetings.isEmpty else { return }
        meetingsAsked = now
        for m in meetings.prefix(4) {
            guard let reply = await tool("reunioes_descricao", ["cliente": m.code], timeout: 60), !reply.failed else { continue }
            guard enabled else { return }
            let all = reply.card["reunioes"] as? [[String: Any]] ?? []
            guard let mine = all.first(where: { r in
                guard let at = JarvisTime.date(r["quando"] as? String, calendar) else { return false }
                return JarvisTime.day(at, calendar) == m.day && (m.time.isEmpty || JarvisTime.clock(JarvisTime.minute(at, calendar)) == m.time)
            }) else { continue }
            guard let id = (mine["ata"] as? [String: Any])?["file_id"] as? String, !id.isEmpty else { continue }
            let recording = ((mine["gravacoes"] as? [[String: Any]])?.first?["link"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let mark = recording == nil ? "a" : "ag"
            guard seen.meetings.updateValue(mark, forKey: m.key) != mark else { continue }
            save(seen, Self.seenKey)
            let kind: JarvisKind = recording == nil ? .minutes : .recording
            let c = reading.cases.first { $0.id == m.caseID } ?? reading.named(m.code)
            guard settings.tells(kind, at: now), JarvisRules.covers(c, settings, me: me) else { continue }
            var n = JarvisNotice(id: "\(kind.rawValue)|\(m.key)", kind: kind, caseID: c?.id ?? "", code: m.code,
                                 name: c?.name ?? m.name, hex: "#49B47F")
            n.about = L("Today's meeting, \(JarvisTime.short(m.time))")
            n.minutesURL = "https://docs.google.com/document/d/\(id)"
            n.recordingURL = recording
            n = JarvisRules.repaired(n, reading)
            keep([n], now: now)
            if settings.isOpenHour(now, calendar: calendar), !settings.isPaused(at: now) {
                queue.append(n)
                showNext()
            } else {
                seen.held[kind.rawValue, default: 0] += 1
            }
        }
    }

    // MARK: - One card at a time

    private var islandIsTaken: Bool {
        let s = AppState.shared
        return s.pendingApproval != nil || s.pendingQuestion != nil || s.isWriting || s.viewHoldsIslandOpen || !s.isEnabled
    }

    private var isOnScreen: Bool { AppState.shared.mode == .expanded && AppState.shared.view == .jarvis }

    private func showNext() {
        guard nextDay != nil || !queue.isEmpty || !ends.isEmpty || pinned else { return }
        // Not on top of a card being read, his or anyone's.
        guard AppState.shared.mode != .expanded, !islandIsTaken else { return later(5) }
        if let next = nextDay {
            guard !isBusy else { return later(5) }
            nextDay = nil
            show(day: next)
        } else if !pinned, !isBusy {
            if !ends.isEmpty {
                let end = ends.removeFirst()
                clear()
                current = end.notice
                phase = end.phase
                mask = end.mask
                pinned = true
                return present()
            }
            guard !queue.isEmpty else { return }
            begin(queue.removeFirst())
        } else { present() }
    }

    private func later(_ seconds: TimeInterval) {
        advance?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.showNext() } }
        advance = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func begin(_ n: JarvisNotice) {
        clear()
        current = n
        pinned = settings.hold == .untilClosed
        present()
    }

    private func show(day next: JarvisDay) {
        // A card he pinned is not taken from him; the summary waits behind it.
        if pinned, let current { queue.insert(current, at: 0) }
        clear()
        day = next
        pinned = true
        present()
    }

    private func present() {
        shownAt = Date()
        if settings.playsSound { SoundEngine.shared.play("blip") }
        NotificationCenter.default.post(name: .jarvisNoticeDue, object: nil)
    }

    private func islandFolded() {
        // What reached the list while he was looking at it was seen there.
        if browsing { queue = []; browsing = false }
        // And one he opened from there goes back to it, without a reminder.
        if fromInbox, !pinned, !isBusy, phase == .offer { clear() }
        if let n = current, !pinned, !isBusy, !n.reminded, phase == .offer, let wait = settings.remind.seconds,
           Date().timeIntervalSince(shownAt) > 1 {
            var again = n
            again.reminded = true
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.enabled, !self.answered.contains(again.id) else { return }
                    self.queue.append(again)
                    self.showNext()
                }
            }
        }
        if pinned || nextDay != nil || !queue.isEmpty || !ends.isEmpty { later(1.5) }
    }

    /// Notices he acted on or closed: those are not asked about again.
    private var answered: Set<String> = []

    /// He acted on the notice: it is off the list, and not asked about again.
    private func resolve() {
        guard let current else { return }
        dismiss(current)
        answered.insert(current.id)
    }

    /// The X and the close shortcut. The notice itself stays in the list: put
    /// away is not dealt with.
    func close() {
        if let current { answered.insert(current.id) }
        clear()
    }

    private func clear() {
        work += 1
        current = nil; day = nil; item = nil; mask = nil
        phase = .offer; pinned = false; copied = false
        fromInbox = false; browsing = false
    }

    /// Every button that ends the card.
    private func finish() {
        resolve()
        clear()
        NotificationCenter.default.post(name: .islandCollapse, object: nil)
    }

    // MARK: - The buttons

    /// The Jarvis page, already at what the card is about: the client's sheet,
    /// or the list it speaks of.
    ///
    /// He puts his own window in front, folded away or closed: it lives in a
    /// browser of his, which is not always the Mac's default one. From another
    /// machine he cannot, and `JarvisWindow` does it here. One from before that
    /// question, or one who is away, opens as an address.
    func openJarvis(at list: String = "") {
        let page = refreshCurrent().map(JarvisRules.page) ?? list
        // A second click while he is on his way brings nothing twice.
        guard opening != page else { return }
        opening = page
        let client = client, body = Self.json(JarvisRules.asked(page)), base = base
        let ticket = begin(work: L("Opening Jarvis"), unless: current == nil)
        Task { [weak self] in
            let shown: Bool
            if JarvisWindow.isHere(base) {
                let data = try? await client.post("/api/mostrar", body)
                let o = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
                shown = o["ok"] as? Bool == true
            } else {
                shown = await JarvisWindow(base: base).show(at: page)
            }
            guard let self else { return }
            if self.opening == page { self.opening = nil }
            if !shown { self.openAddress(at: page) }
            guard self.work == ticket, self.day == nil else { return }
            self.finish()
        }
    }

    private func openAddress(at page: String) {
        NSWorkspace.shared.open(JarvisWindow.address(base, at: page))
    }

    private func open(_ address: String?) -> Bool {
        guard let address, let url = URL(string: address, relativeTo: base)?.absoluteURL,
              ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { return false }
        return NSWorkspace.shared.open(url)
    }

    /// Something opened in the browser: the card stays for the next step, or
    /// goes, as Settings says.
    private func afterOpening(_ next: Phase? = nil) {
        resolve()
        guard settings.staysOpenAfterProfile || day != nil else { return finish() }
        if let next { phase = next }
        pinned = true
        bringBack()
    }

    /// Back to the island without a sound, for a card already begun.
    private func bringBack() {
        shownAt = Date()
        NotificationCenter.default.post(name: .jarvisNoticeDue, object: nil)
    }

    func openProfile() {
        guard let n = refreshCurrent() else { return }
        openProfile(n.profile, system: n.system, then: .opened)
    }

    /// A client in the day's summary.
    func openProfile(of caseID: String) {
        guard let c = reading.cases.first(where: { $0.id == caseID }) else { return }
        openProfile(c.profile, system: c.system, then: nil)
    }

    private func openProfile(_ profile: String?, system: String, then next: Phase?) {
        guard let profile else { return openJarvis() }
        let client = client, body = Self.json(["sistema": system, "url": profile]), before = phase
        let ticket = begin(work: L("Opening the profile"), unless: next == nil)
        Task { [weak self] in
            // Jarvis turns the session to the right unit first; a system he
            // does not do that for opens straight.
            let data = try? await client.post("/api/abrir_ficha", body)
            guard let self, self.work == ticket else { return }
            let o = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
            let state = o["estado"] as? String ?? ""
            if data != nil, state != "ok", state != "nao_se_aplica" {
                if next == nil { return }
                self.say(o["mensagem"] as? String ?? L("Jarvis could not open this profile."), good: false)
                return
            }
            let address = (o["url"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? profile
            if self.open(address) { self.phase = before; self.afterOpening(next) } else { self.say(L("Jarvis could not open this profile."), good: false) }
        }
    }

    func openMinutes() { if open(current?.minutesURL) { afterOpening() } }
    func openRecording() { if open(current?.recordingURL) { afterOpening() } }

    func silenceStage() {
        guard let stage = current?.about, !stage.isEmpty else { return }
        update { $0.stagesOff.insert(stage) }
        finish()
    }

    /// The Standby again tomorrow: today's is already counted as told.
    func tomorrow() { finish() }

    func audit() {
        guard let n = refreshCurrent() else { return }
        let ticket = begin(work: L("Auditing")), records = JarvisRules.toAudit(n, reading)
        // The map will bring these same verdicts as they come, and none of them
        // is news.
        if !n.caseID.isEmpty { auditedHere[n.caseID] = .distantFuture }
        Task { [weak self] in
            var verdicts: [JarvisVerdict] = [], trouble: JarvisReply?
            // One at a time: Jarvis reads each system through its one session.
            // To the end even with the card closed: the verdict goes to the list.
            for record in records {
                var args = ["cliente": record.code]
                if !record.system.isEmpty { args["sistema"] = record.system }
                guard let self else { return }
                guard let reply = await self.tool("auditoria_comercial", args) else {
                    self.auditedHere[n.caseID] = nil
                    if self.work == ticket { self.noAnswer() }
                    return
                }
                let verdict = reply.text("veredito")
                guard !reply.failed, verdict == "aprovado" || verdict == "reprovado" else { trouble = trouble ?? reply; continue }
                verdicts.append(.init(record: record, approved: verdict == "aprovado",
                                      reasons: (reply.card["motivos"] as? [Any] ?? []).compactMap { $0 as? String }))
            }
            guard let self else { return }
            let isOpen = self.work == ticket
            // One that was not read is not one that passed.
            if let trouble, !verdicts.contains(where: { !$0.approved }) {
                self.auditedHere[n.caseID] = nil
                guard isOpen else { return }
                return self.say(trouble.says.isEmpty ? L("Jarvis did not finish the audit.") : trouble.says, good: false)
            }
            let audit = JarvisRules.merged(verdicts, when: "\(Date().timeIntervalSince1970)")
            var next = n
            next.id = "audit|\(n.caseID.isEmpty ? JarvisRules.who(n) : n.caseID)|\(audit.when)"
            next.kind = .audit; next.about = audit.brand; next.reasons = audit.reasons; next.good = audit.approved
            next.hex = audit.approved ? "#49B47F" : "#F4505E"
            if let failed = verdicts.first(where: { !$0.approved })?.record {
                next.code = failed.code; next.system = failed.system; next.profile = failed.profile ?? n.profile
            }
            if !n.caseID.isEmpty { self.auditedHere[n.caseID] = Date() }
            self.dismiss(n)
            self.answered.insert(n.id)
            if self.enabled { self.keep([next], now: Date()) }
            guard isOpen else { return }
            self.current = next
            self.settle(.offer)
        }
    }

    private var auditedHere: [String: Date] = [:]
    /// What was asked from here and when, by the work and the client.
    private var ranHere: [String: Date] = [:]
    private static func job(_ name: String, _ client: String) -> String { "\(name)|\(client)" }

    func prepareTracking() {
        readTracking { [weak self] reply in
            let message = reply.card["mensagem"] as? [String: Any]
            guard let text = message?["corpo"] as? String, !text.isEmpty else {
                self?.say(reply.speech.isEmpty ? L("The message is not ready yet.") : reply.speech, good: false)
                return
            }
            self?.pinned = true
            self?.settle(.draft(text))
        }
    }

    func openInvoice() {
        let before = phase
        readTracking { [weak self] reply in
            guard let self else { return }
            let note = (reply.card["nota"] as? [String: Any])?["url"] as? String
            guard self.open(note) else { return self.say(L("Jarvis did not find the invoice."), good: false) }
            self.phase = before
            self.afterOpening()
        }
    }

    private func readTracking(_ then: @escaping @MainActor (JarvisReply) -> Void) {
        guard let n = refreshCurrent() else { return }
        let ticket = begin(work: L("Reading the profile"))
        Task { [weak self] in
            let reply = await self?.tool("rastreio_cliente", ["cliente": JarvisRules.who(n)])
            guard let self, self.work == ticket else { return }
            guard let reply else { return self.noAnswer() }
            if reply.failed { return self.say(reply.says, good: false) }
            then(reply)
        }
    }

    func copyDraft() {
        guard case .draft(let text) = phase else { return }
        copy(text)
        resolve()
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
    }

    func back() { settle(.offer) }

    // The first message. Jarvis builds it in Ato and sends it, as from the
    // client's own sheet. The click is the yes, so it asks nothing more, except
    // when one may have reached the client already.

    /// The message on this card, and whether he asked to stop it.
    private var message: (id: Int, stopping: Bool)?
    /// The clients whose last message left nobody knows whether.
    private var unsure: Set<String> = []
    /// How often he is asked where it is, and how long he may say nothing.
    private static let stepsApart = Duration.milliseconds(400)
    private static let silence: TimeInterval = 20

    func sendFirstMessage(again: Bool = false) {
        guard let n = refreshCurrent() else { return }
        guard !n.code.isEmpty else { return say(L("Jarvis does not have this client's code yet. Try again in a moment."), good: false) }
        work += 1
        message = nil
        phase = .sending("", stops: false)
        let ticket = work
        Task { await send(to: n, again: again, ticket: ticket) }
    }

    private func send(to n: JarvisNotice, again: Bool, ticket: Int) async {
        let client = client
        async let line = try? client.get("/api/whatsapp_job", timeout: 10)
        async let book = try? client.get("/api/feitos", timeout: 10)
        let (now, done) = await (line, book)
        // Closed before anything was asked: nothing is.
        guard work == ticket else { return }
        guard let now, let done else { return noAnswer() }
        let start = Date()
        if let id = JarvisParse.sending(now, to: n.code) { return await follow(id, n, since: start, ticket: ticket) }
        if !again, let question = doubt(n, done) {
            pinned = true
            return settle(.again(question))
        }
        let reply = await tool("preparar_e_enviar_whatsapp", ["cliente": n.code, "marca": JarvisRules.channel(n.system)], timeout: 30)
        guard let reply else {
            // He was there a moment ago: he may have it and not have said so.
            unsure.insert(n.code)
            if work == ticket { say(Self.unheard, good: false) }
            return
        }
        // With a number it is in his line, whatever is said there of the one in front.
        guard let id = reply.id else {
            if work == ticket { say(reply.says.isEmpty ? L("Jarvis could not do this.") : reply.says, good: false) }
            return
        }
        await follow(id, n, since: start, ticket: ticket)
    }

    private static var unheard: String { L("Jarvis stopped answering. Check the conversation in Ato before sending again.") }

    /// Why one more message to this client would be asked about first.
    private func doubt(_ n: JarvisNotice, _ done: Data) -> String? {
        if let at = JarvisParse.lastSent(done, to: JarvisRules.codes(of: n, reading), calendar: calendar) {
            let when = at.formatted(.dateTime.day(.twoDigits).month(.twoDigits).hour().minute().locale(AppLanguage.current.locale))
            return L("A message already went to this client, \(when). Send another?")
        }
        return unsure.contains(n.code) ? L("The last one may have gone out. Check the conversation in Ato. Send another?") : nil
    }

    /// To the end even with the card closed: what is sent leaves the list.
    private func follow(_ id: Int, _ n: JarvisNotice, since start: Date, ticket: Int) async {
        let client = client, fault = Self.job("enviar_whatsapp", n.code)
        ranHere[fault] = .distantFuture
        if work == ticket { message = (id, false) }
        var last = JarvisMessage(state: .lost), heardAt = Date(), isAway = false
        while true {
            let data = try? await client.get("/api/whatsapp_job", timeout: 5)
            if let now = data.flatMap({ JarvisParse.message($0, id: id) }) {
                last = now
                heardAt = Date()
                guard now.state == .waiting || now.state == .going else { break }
                if work == ticket { show(now) }
            } else if Date().timeIntervalSince(heardAt) > Self.silence {
                last = JarvisMessage(state: .lost)
                isAway = true
                break
            }
            try? await Task.sleep(for: Self.stepsApart)
        }
        // He notes a message the moment it leaves, whatever comes after.
        if last.state == .unsure || last.state == .lost,
           let done = try? await client.get("/api/feitos", timeout: 5),
           let at = JarvisParse.lastSent(done, to: [n.code], calendar: calendar), at.timeIntervalSince(start) > -1 {
            last = JarvisMessage(state: .sent)
        }
        let isOpen = work == ticket
        // Taken off his line, he has nothing more to say about it.
        if last.state == .lost, !isAway, isOpen, message?.stopping == true { last = JarvisMessage(state: .stopped) }
        // With the card closed, what went wrong comes as a notice of its own.
        ranHere[fault] = isOpen ? Date() : nil
        if last.state == .unsure || last.state == .lost { unsure.insert(n.code) } else if last.state == .sent { unsure.remove(n.code) }
        if last.state == .sent {
            dismiss(n)
            answered.insert(n.id)
        }
        guard isOpen else { return }
        message = nil
        func words(or ours: String) -> String { last.words.isEmpty ? ours : last.words }
        switch last.state {
        case .sent: say(words(or: L("Sent.")), good: true)
        case .stopped: settle(.stopped(words(or: L("Stopped. Nothing was sent."))))
        case .held: say(L("The message in front of this one failed, and Jarvis stopped there. This one was not sent."), good: false)
        case .unsure: say(words(or: Self.unheard), good: false)
        case .lost: say(Self.unheard, good: false)
        case .failed, .waiting, .going: say(words(or: L("Jarvis could not do this.")), good: false)
        }
    }

    private func show(_ m: JarvisMessage) {
        let stopping = message?.stopping == true
        let step = stopping ? L("Stopping") : m.state == .waiting ? L("In line, after: \(m.words)") : m.words
        let next = Phase.sending(step, stops: m.stops && !stopping)
        if phase != next { phase = next }
    }

    /// Until the button in Ato is pressed. From there on Jarvis says no, and the
    /// card goes on telling how it went.
    func stopMessage() {
        guard let id = message?.id, case .sending(_, stops: true) = phase else { return }
        message?.stopping = true
        phase = .sending(L("Stopping"), stops: false)
        let client = client
        Task { [weak self] in
            let answer = try? await client.post("/api/whatsapp_job", Self.json(["acao": "cancelar", "id": id]), timeout: 10)
            if answer == nil, self?.message?.id == id { self?.message?.stopping = false }
        }
    }

    // The mask. Its text is always read from Jarvis on the way to any of these,
    // and approving hands back the very text and id that were read: if another
    // draft took its place meanwhile, Jarvis refuses.

    func readMask() {
        guard let n = refreshCurrent() else { return }
        withMask(n) { [weak self] m in self?.pinned = true; self?.settle(.reading(m.text)) }
    }

    func ask(_ action: MaskAction) {
        pinned = true
        phase = .confirm(action)
    }

    func confirmMask() {
        guard let n = current, case .confirm(let action) = phase else { return }
        switch action {
        case .approve:
            withMask(n) { [weak self] m in
                guard let self else { return }
                let ticket = self.begin(work: L("Approving"))
                Task { await self.approve(m, of: n, ticket: ticket) }
            }
        case .redo:
            let ticket = begin(work: L("Redoing the mask"))
            Task { await redo(n, ticket: ticket) }
        case .discard:
            let ticket = begin(work: L("Discarding"))
            Task { _ = await run("descartar_mascara", ["cliente": n.code], ticket: ticket, tellsSuccess: true) }
        }
    }

    private func withMask(_ n: JarvisNotice, _ then: @escaping @MainActor ((client: String, id: String, text: String)) -> Void) {
        if let mask, mask.client == n.code { return then(mask) }
        let ticket = begin(work: L("Reading the mask"))
        Task { [weak self] in
            let reply = await self?.tool("mascara_pendente", ["cliente": n.code])
            guard let self, self.work == ticket else { return }
            guard let reply else { return self.noAnswer() }
            let id = reply.card["mascara_id"].map { "\($0)" } ?? "", text = reply.text("mascara")
            guard !reply.failed, !id.isEmpty, !text.isEmpty else {
                return self.say(reply.says.isEmpty ? L("Jarvis no longer has this mask.") : reply.says, good: false)
            }
            let m = (client: n.code, id: id, text: text)
            self.mask = m
            then(m)
        }
    }

    /// Approving and taking it to the panel are one yes: once it is approved the
    /// rest goes to its end, even with the card closed.
    private func approve(_ m: (client: String, id: String, text: String), of n: JarvisNotice, ticket: Int) async {
        let reply = await tool("aprovar_mascara", ["cliente": n.code, "id": m.id, "texto": m.text, "ao_painel": true])
        // What was read is not what he has any more, however this went.
        if mask?.client == n.code { mask = nil }
        guard let reply else { return end(n, .said(L("Jarvis did not answer. Is it open?"), good: false), ticket: ticket) }
        // This very text approved on his own page meanwhile is the same yes.
        func plain(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        let isApproved = reply.text("erro") == "rascunho_diferente" && !reply.text("aprovado_em").isEmpty
            && plain(reply.text("mascara")) == plain(m.text)
        guard !reply.failed || isApproved else {
            return end(n, .said(reply.says.isEmpty ? L("Jarvis could not do this.") : reply.says, good: false), ticket: ticket)
        }
        settled(n)
        await fill(n, step: .refill, joining: isApproved, ticket: ticket)
    }

    /// What Jarvis runs for each step, and what the card calls it meanwhile.
    private static func panelWork(_ step: JarvisPanel.Step) -> (tool: String, args: [String: Any], label: String) {
        switch step {
        case .refill: return ("preparar_registros", [:], L("Filling in the panel"))
        case .check:  return ("postar_mascara", ["so_conferir": true], L("Checking the panel"))
        case .post:   return ("postar_mascara", [:], L("Posting the mask"))
        case .anyway: return ("postar_mascara", ["mesmo_assim": true], L("Posting the mask"))
        }
    }

    /// The button on the card of how it ended.
    func panel(_ step: JarvisPanel.Step) {
        guard let n = current, case .panel = phase else { return }
        let ticket = begin(work: Self.panelWork(step).label)
        Task { await fill(n, step: step, ticket: ticket) }
    }

    /// His own window with the panel, stopped where the click is not ours.
    func showPanel() {
        guard case .panel(let how) = phase else { return }
        let ticket = begin(work: L("Opening the panel"))
        Task { [weak self] in
            let reply = await self?.tool("mostrar_painel", [:], timeout: 60)
            guard let self, self.work == ticket else { return }
            var next = how
            // Whether it opened or not is only in his sentence.
            next.words = reply.map { $0.says.isEmpty ? how.words : $0.says } ?? L("Jarvis did not answer. Is it open?")
            self.settle(.panel(next))
        }
    }

    /// Starts the work and stays with it to the end. His first answer is only
    /// that he began.
    private func fill(_ n: JarvisNotice, step: JarvisPanel.Step, joining: Bool = false, ticket: Int) async {
        let (name, args, label) = Self.panelWork(step)
        // His own list of failures has it under this name, whichever was asked.
        let fault = Self.job("preparar_registros", n.code)
        ranHere[fault] = .distantFuture
        if work == ticket { phase = .working(label) }
        let how = await panelEnd(n, name, args, label, joining: joining, ticket: ticket)
        ranHere[fault] = Date()
        // The panel changed, and what is read of it with it.
        arm(after: 2)
        end(n, .panel(how), quietly: how.state == .posted, ticket: ticket)
    }

    /// How it ended, on the card it was asked from. With that one closed it comes
    /// back by itself, unless all went well.
    private func end(_ n: JarvisNotice, _ next: Phase, mask text: (client: String, id: String, text: String)? = nil, quietly: Bool = false, ticket: Int) {
        if work == ticket {
            pinned = true
            mask = text
            settle(next)
        } else if !quietly, enabled {
            ends.append((n, next, text))
            showNext()
        }
    }

    private func panelEnd(_ n: JarvisNotice, _ name: String, _ args: [String: Any], _ label: String, joining: Bool, ticket: Int) async -> JarvisPanel {
        let client = client, away = JarvisPanel(state: .lost, words: L("Jarvis stopped answering, and I do not know if the mask went in. Trying again does not post it twice."))
        // Approved on his page, it may be on its way from there already.
        var id = ""
        if joining, let now = try? await client.get("/api/pos_gem", timeout: 5) { id = JarvisParse.filling(now, for: n.code) ?? "" }
        // One at a time: behind another client's it waits for its turn.
        let limit = Date().addingTimeInterval(Self.panelLine)
        while id.isEmpty {
            guard let reply = await tool(name, args.merging(["cliente": n.code]) { $1 }, timeout: 30) else { return away }
            ranHere[Self.job("preparar_registros", n.code)] = .distantFuture
            if !reply.failed {
                id = reply.text("id")
                if id.isEmpty { return JarvisPanel(state: .failed, words: reply.says) }
                break
            }
            guard reply.text("erro") == "ocupado", Date() < limit else {
                return JarvisPanel(state: .failed, words: reply.says.isEmpty ? L("Jarvis could not do this.") : reply.says)
            }
            if work == ticket { phase = .working(label, step: L("In line, after: \(reply.text("com"))")) }
            repeat {
                try? await Task.sleep(for: Self.panelStepsApart)
                guard let now = try? await client.get("/api/pos_gem", timeout: 5), JarvisParse.isRunning(now) else { break }
            } while Date() < limit
        }
        var heardAt = Date()
        while true {
            let data = try? await client.get("/api/pos_gem", timeout: 5)
            if let now = data.flatMap({ JarvisParse.panel($0, id: id) }) {
                heardAt = Date()
                if now.state == .lost { return away }
                guard now.state == .going else { return now }
                show(label, step: now.words, ticket)
            } else if Date().timeIntervalSince(heardAt) > Self.silence { return away }
            try? await Task.sleep(for: Self.panelStepsApart)
        }
    }

    private func show(_ label: String, step: String, _ ticket: Int) {
        let next = Phase.working(label, step: step)
        if work == ticket, phase != next { phase = next }
    }

    private static let panelStepsApart = Duration.seconds(1)
    /// How long it waits for its turn. Jarvis lets none of them pass five minutes.
    private static let panelLine: TimeInterval = 6 * 60
    private static let redoing = "criar_gem_api"

    /// The mask written again, out of the same meeting and conversations, and
    /// back on this card to be read.
    private func redo(_ n: JarvisNotice, ticket: Int) async {
        let client = client, label = L("Redoing the mask"), fault = Self.job("criar_gem", n.code), news = Self.job(Self.redoing, n.code)
        let last = try? await client.get("/api/gem_job", timeout: 10)
        // Closed before anything was asked: nothing is.
        guard work == ticket else { return }
        let args = (last.map { JarvisParse.picked($0, for: n.code) } ?? [:]).merging(["cliente": n.code]) { $1 }
        ranHere[fault] = .distantFuture
        let reply = await tool(Self.redoing, args, timeout: 60)
        ranHere[news] = .distantFuture
        var how = JarvisRedo(state: .lost)
        if let reply, reply.failed || reply.text("id").isEmpty {
            how = JarvisRedo(state: .failed, words: reply.says)
        } else if let reply {
            var heardAt = Date()
            while true {
                let data = try? await client.get("/api/gem_job", timeout: 5)
                if let now = data.flatMap({ JarvisParse.redo($0, id: reply.text("id")) }) {
                    heardAt = Date()
                    how = now
                    guard now.state == .going else { break }
                    show(label, step: now.words, ticket)
                } else if Date().timeIntervalSince(heardAt) > Self.silence {
                    how = JarvisRedo(state: .lost)
                    break
                }
                try? await Task.sleep(for: Self.panelStepsApart)
            }
        }
        ranHere[fault] = Date()
        ranHere[news] = Date()
        arm(after: 2)
        switch how.state {
        case .ready(let id, let text):
            end(n, .reading(text), mask: (n.code, id, text), ticket: ticket)
        case .asks, .failed, .going:
            end(n, .said(how.words.isEmpty ? L("Jarvis could not do this.") : how.words, good: false), ticket: ticket)
        case .lost:
            end(n, .said(L("Jarvis stopped answering before the new mask was ready."), good: false), ticket: ticket)
        }
    }

    /// Runs one of the tools that write, and says how it ended.
    private func run(_ name: String, _ args: [String: Any], ticket: Int, tellsSuccess: Bool = false) async -> Bool {
        let reply = await tool(name, args)
        guard work == ticket else { return false }
        guard let reply else { noAnswer(); return false }
        if reply.failed {
            say(reply.says.isEmpty ? L("Jarvis could not do this.") : reply.says, good: false)
            return false
        }
        mask = nil
        settled()
        if tellsSuccess { say(reply.says.isEmpty ? L("Done.") : reply.says, good: true) }
        return true
    }

    /// Dealt with in Jarvis: off the panel now, and he is asked again for the rest.
    private func settled(_ n: JarvisNotice? = nil) {
        guard let n = n ?? current else { return }
        read.insert(n.itemID)
        dismiss(n)
        answered.insert(n.id)
        arm(after: 2)
    }

    /// The follow-up of a client on Standby. Jarvis says himself when he cannot:
    /// it is prepared there, and sent from there.
    func followUp() {
        guard let n = current else { return }
        runSimple("preparar_follow_pendencia", ["cliente": n.code], L("Preparing the follow-up"))
    }

    func askComment() {
        pinned = true
        phase = .confirmComment
    }

    func confirmComment() {
        guard case .confirmComment = phase, case .comment(let c) = item?.source else { return }
        let ticket = begin(work: L("Trying again"))
        Task { [weak self] in
            let reply = await self?.tool("comentarios_pendentes", ["acao": "tentar", "id": c.id])
            guard let self, self.work == ticket else { return }
            guard let reply else { return self.noAnswer() }
            let went = (reply.card["tentativa"] as? [String: Any])?["ok"] as? Bool ?? false
            if went { self.settled() }
            self.say(reply.says.isEmpty ? (went ? L("Done.") : L("Jarvis could not do this.")) : reply.says, good: went)
        }
    }

    func restoreSession() { runSimple("restaurar_sessoes", [:], L("Restoring the session")) }

    func retryTask() {
        guard let n = refreshCurrent() else { return }
        // An audit has a verdict to show, and its own way of being asked.
        if n.about == "auditoria_comercial", !n.code.isEmpty { return audit() }
        runSimple(n.about, n.code.isEmpty ? [:] : ["cliente": n.code], L("Trying again"))
    }

    func openTab(_ tab: String) { runSimple("abrir_abas", ["quais": [tab]], L("Opening the tab")) }

    private func runSimple(_ name: String, _ args: [String: Any], _ label: String) {
        let ticket = begin(work: label)
        Task { _ = await run(name, args, ticket: ticket, tellsSuccess: true) }
    }

    // MARK: How an action goes

    private func begin(work label: String, unless quiet: Bool = false) -> Int {
        work += 1
        if !quiet { phase = .working(label) }
        return work
    }

    /// An action ended: the card has its time again, from now.
    private func settle(_ next: Phase) {
        phase = next
        bringBack()
    }

    private func say(_ text: String, good: Bool) { settle(.said(text, good: good)) }

    private func noAnswer() { say(L("Jarvis did not answer. Is it open?"), good: false) }

    private func tool(_ name: String, _ args: [String: Any], timeout: TimeInterval = 300) async -> JarvisReply? {
        var body = args
        body["name"] = name
        // From the asking on: his failure is on file before his answer is here.
        let job = Self.job(name, args["cliente"] as? String ?? "")
        ranHere[job] = .distantFuture
        let data = try? await client.post("/api/tool", Self.json(body), timeout: timeout)
        ranHere[job] = Date()
        return data.map(JarvisReply.init)
    }

    private static func json(_ o: [String: Any]) -> Data { (try? JSONSerialization.data(withJSONObject: o)) ?? Data("{}".utf8) }

    // MARK: - The Ato chip

    /// The stage of whoever wrote, for the native Ato card. Nil when there is
    /// nothing to say: Jarvis off, or not read yet.
    func stage(for message: InboxMessage) -> (name: String, hex: String)? {
        guard enabled, message.source == .ato, settings.tells(.ato, at: Date()), !reading.cases.isEmpty else { return nil }
        if let memo = stageMemo, memo.id == message.id, memo.cases == reading.cases.count { return memo.stage }
        let found = JarvisRules.stage(of: [message.sender, message.channel ?? ""], in: reading.cases)
        let stage = found ?? (name: L("Stage not found"), hex: JarvisStage.gray)
        stageMemo = (message.id, reading.cases.count, stage)
        return stage
    }

    private var stageMemo: (id: String, cases: Int, stage: (name: String, hex: String))?

    // MARK: - The day

    private func summary(evening: Bool, now: Date, asked: Bool = false) -> JarvisDay {
        let r = reading, today = JarvisTime.day(now, calendar), start = calendar.startOfDay(for: now)
        let from = evening ? start : calendar.date(byAdding: .day, value: -1, to: start) ?? start
        func first(_ s: String) -> String { s.split(separator: " ").first.map(String.init) ?? "" }
        func short(_ rows: [JarvisDay.Row], or empty: String) -> [JarvisDay.Row] {
            if rows.isEmpty { return [.init(text: empty)] }
            return rows.count <= 3 ? rows : Array(rows.prefix(2)) + [.init(text: L("and \(rows.count - 2) more"))]
        }
        func clients(_ n: Int) -> String { n == 1 ? L("1 client") : L("\(n) clients") }

        let new = (r.arrivals ?? []).filter { ($0.at ?? .distantPast) >= from }
        let newRows = new.map { a in
            JarvisDay.Row(text: "\(a.name), \(a.stage)", side: first(r.cases.first { $0.id == a.caseID }?.owners.first ?? ""), caseID: a.caseID)
        }
        let meetings = r.meetings.filter { $0.day == today }.sorted { $0.time < $1.time }
        let held = meetings.filter { ($0.starts ?? .distantFuture) <= now }
        let meetingRows = meetings.map { m in
            var side = r.cases.first { $0.id == m.caseID }?.stage ?? ""
            if evening, (m.starts ?? .distantFuture) <= now {
                switch seen.meetings[m.key] {
                case "ag": side = L("minutes and recording")
                case "a":  side = L("minutes ready")
                default:   side = L("no minutes yet")
                }
            }
            return JarvisDay.Row(text: "\(JarvisTime.short(m.time)), \(m.name)", side: side, caseID: m.caseID)
        }
        let masks = r.masks ?? []
        func since(_ at: Date) -> String {
            let day = calendar.startOfDay(for: at)
            if day == start { return L("since \(JarvisTime.short(JarvisTime.clock(JarvisTime.minute(at, calendar))))") }
            if calendar.dateComponents([.day], from: day, to: start).day == 1 { return L("since yesterday") }
            // In the island's language: a Mac in English would write 11/24 in Portuguese.
            let written = at.formatted(.dateTime.day(.twoDigits).month(.twoDigits).locale(AppLanguage.current.locale))
            return L("since \(written)")
        }
        let maskRows = masks.map { m in
            JarvisDay.Row(text: r.named(m.client)?.name ?? m.client, side: m.at.map(since) ?? "",
                          caseID: r.named(m.client)?.id ?? "")
        }
        let late = JarvisRules.overdue(r, settings, me: me, now: now, calendar: calendar).count
        let failed = r.cases.filter { $0.audit?.approved == false && $0.stage != JarvisStage.done && JarvisRules.covers($0, settings, me: me) }.count
        let waiting = JarvisRules.uncontacted(r, settings, me: me)?.count ?? 0
        var needs: [JarvisDay.Row] = []
        if late > 0 { needs.append(.init(text: L("Standby overdue"), side: clients(late))) }
        if failed > 0 { needs.append(.init(text: L("Audit failed"), side: clients(failed))) }
        if waiting > 0 { needs.append(.init(text: L("No contact marked"), side: clients(waiting))) }
        for kind in [JarvisKind.session, .task] {
            if let n = seen.held[kind.rawValue], n > 0 { needs.append(.init(text: L(key: kind.title), side: "\(n)")) }
        }
        // Looking is not being told: the next summary still counts them.
        if !asked { seen.held = [:] }
        if evening {
            let next = r.meetings.filter { $0.day > today }.min { ($0.day, $0.time) < ($1.day, $1.time) }
            if let next, let tomorrow = calendar.date(byAdding: .day, value: 1, to: start), next.day == JarvisTime.day(tomorrow, calendar) {
                needs.append(.init(text: L("First meeting"), side: JarvisTime.short(next.time)))
            }
        }
        let needsCount = late + failed + waiting
        return JarvisDay(evening: evening, asked: asked, clock: JarvisTime.short(JarvisTime.clock(JarvisTime.minute(now, calendar))),
                         numbers: [
                            (new.count, new.count == 1 ? L("new client") : L("new clients")),
                            evening ? (held.count, held.count == 1 ? L("meeting held") : L("meetings held"))
                                    : (meetings.count, meetings.count == 1 ? L("meeting today") : L("meetings today")),
                            (masks.count, masks.count == 1 ? L("mask to review") : L("masks to review")),
                            (needsCount, needsCount == 1 ? L("needs you") : L("need you")),
                         ],
                         columns: [
                            .init(title: evening ? L("Arrived today") : L("New clients"),
                                  rows: short(newRows, or: evening ? L("No new client today") : L("No new client since yesterday"))),
                            .init(title: L("Today's meetings"), rows: short(meetingRows, or: L("No meeting today"))),
                            .init(title: L("Masks to review"), rows: short(maskRows, or: L("None waiting"))),
                            .init(title: evening ? L("Left for tomorrow") : L("Needs you"), rows: Array(needs.prefix(4)).isEmpty ? [.init(text: L("Nothing waiting"))] : Array(needs.prefix(4))),
                         ])
    }

    // MARK: - A look at the cards

    /// `NOTCHY_SEED_JARVIS=<card>` puts one card up with a made-up client, for
    /// looking at it. Nothing in that state is saved.
    func seedForPreview(_ scene: String) {
        watchIsland()
        previewing = true
        enabled = true
        link = .up
        started = true
        JarvisSamples.fill(scene, self)
    }

    func preview(_ n: JarvisNotice?, day d: JarvisDay? = nil, phase p: Phase = .offer, pinned pin: Bool = false) {
        guard previewing else { return }
        current = n; day = d; phase = p; pinned = pin || d != nil
        present()
    }

    /// The panel itself, one of its colours, or a line of it opened.
    func previewBoard(_ r: JarvisReading, _ list: [JarvisNotice] = [], color c: JarvisColor? = nil, opening id: String? = nil, down: Bool = false) {
        guard previewing else { return }
        reading = r
        inbox = list
        if down { link = .down }
        show(c)
        browse()
        if let id, let i = board.first(where: { $0.id.hasPrefix(id) }) { open(i) }
        present()
    }
}

extension Notification.Name {
    /// A Jarvis card is ready for the island.
    static let jarvisNoticeDue = Notification.Name("notchBuddy.jarvisNoticeDue")
}

#endif
