import AppKit
import Combine
import Foundation

// MARK: - Phone link: the bridge to the island (GitHub build)
//
// Lets Notchy for iPhone and Notchy for Android pair with this Mac (docs/PHONE_LINK.md,
// protocol v1). Off by default and opt-in in Settings → General → Phone. While it is off nothing
// listens, nothing is announced on the network and no timer runs. While it is on, the work is
// event driven: AppState changes (debounced) are published to the hub, and phones' lines are
// handled as they arrive. No polling anywhere.
//
// The island keeps owning the sessions, the pending request and the question. A phone's decision
// goes through `PhoneLinkHub.decide`, which applies it only if its fingerprint is the request still
// pending, and then `PhoneLinkAppHost` answers the waiting nb-hook through
// `HookServer.sendApprovalDecision`, the very path a click on the island's own card takes, so that
// card keeps working all along.
//
// Compiled out of the App Store build: the sandbox has no server entitlement.

#if !APPSTORE

// MARK: Switches

/// The switches in Settings → General → Phone, read again for every connection.
final class PhoneLinkDefaultsFeatures: PhoneLinkFeatures, @unchecked Sendable {
    static let detailsKey = "phoneLinkDetails"
    static let answersKey = "phoneLinkAnswers"
    static let diffsKey = "phoneLinkDiffs"
    static let chatKey = "phoneLinkChat"
    static let nowPlayingKey = "phoneLinkNowPlaying"
    static let inboxKey = "phoneLinkInbox"
    static let repliesKey = "phoneLinkReplies"
    static let agendaKey = "phoneLinkAgenda"

    func details() -> Bool { UserDefaults.standard.bool(forKey: Self.detailsKey) }
    func answers() -> Bool { UserDefaults.standard.bool(forKey: Self.answersKey) }
    func usage() -> Bool { false }
    func diffs() -> Bool { UserDefaults.standard.bool(forKey: Self.diffsKey) }
    func chat() -> Bool { UserDefaults.standard.bool(forKey: Self.chatKey) }
    func nowPlaying() -> Bool { UserDefaults.standard.bool(forKey: Self.nowPlayingKey) }
    func inbox() -> Bool { UserDefaults.standard.bool(forKey: Self.inboxKey) }
    func replies() -> Bool { UserDefaults.standard.bool(forKey: Self.repliesKey) }
    func agenda() -> Bool { UserDefaults.standard.bool(forKey: Self.agendaKey) }
}

// MARK: Keychain item

/// Which Keychain item holds the link's secrets: its name, kept with the app's other settings.
final class PhoneLinkDefaultsPointer: PhoneLinkItemPointer {
    static let key = "phoneLinkItem"

    var account: String? {
        get { UserDefaults.standard.string(forKey: Self.key) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.key)
            // Out of this process before the item it replaces is removed, so that a crash in between leaves
            // the name of an item that exists.
            UserDefaults.standard.synchronize()
        }
    }
}

// MARK: Host

/// Applies a phone's decision as a click on the island's own card would.
final class PhoneLinkAppHost: PhoneLinkHost, @unchecked Sendable {
    func decide(requestId: String, allow: Bool) {
        Task { @MainActor in
            // Checked again on the main actor, right before answering the hook: the request must
            // still be the one on the card.
            guard let pending = AppState.shared.pendingApproval, pending.requestId == requestId else {
                PhoneLinkService.log("decision arrived after the request was resolved, ignored")
                return
            }
            PhoneLinkService.log("\(allow ? "allowed" : "denied") from the phone: \(pending.tool)")
            HookServer.shared.sendApprovalDecision(allow ? "allow" : "deny")
        }
    }

    func answer(requestId: String, picks: [[String]]) {
        Task { @MainActor in
            guard let question = AppState.shared.pendingQuestion, question.requestId == requestId else {
                PhoneLinkService.log("answer for a question no longer waiting, ignored")
                return
            }
            // Never what was picked.
            PhoneLinkService.log("answered a question from the phone")
            HookServer.shared.sendQuestionAnswers(AskQuestion.buildAnswers(questions: question.questions, selections: picks))
        }
    }

    func diff(pillId: String, fileId: Int, reply: @escaping @Sendable (PhoneDiffIn?) -> Void) {
        Task { @MainActor in
            let diff = AppState.shared.sessionDiffs[pillId]?.first { $0.id == fileId }
            reply(diff.map(PhoneLinkService.diff(from:)))
        }
    }

    /// The player's buttons, as the island's own card presses them.
    func media(action: String, time: Double?) {
        Task { @MainActor in
            let music = MusicController.shared
            switch action {
            case "toggle": music.playPause()
            case "next": music.nextTrack()
            case "previous": music.previousTrack()
            case "seek": if let time { music.seek(to: time) }
            case "skip": if let time { music.skip(by: time) }
            default: break
            }
        }
    }

    /// As the xmark on the message's row does.
    func markRead(id: String) {
        Task { @MainActor in MessageInbox.shared.markRead(id) }
    }

    /// As the island's reply box sends one: through `MessageInbox.reply`, which marks the message read.
    func reply(messageId: String, text: String, reply: @escaping @Sendable (String?) -> Void) {
        Task { @MainActor in
            // The last thing a source said outlives the history, and the phone shows it as Home does.
            let inbox = MessageInbox.shared
            guard let message = inbox.messages.first(where: { $0.id == messageId })
                    ?? inbox.lastBySource.values.first(where: { $0.id == messageId }) else {
                reply("gone")
                return
            }
            guard let conversation = message.conversationID, !conversation.isEmpty, message.source.supportsReply else {
                reply("no_conversation")
                return
            }
            do {
                try await MessageInbox.shared.reply(to: message, text: text)
                // Never what was written.
                PhoneLinkService.log("replied to a \(message.source.rawValue) message from the phone")
                reply(nil)
            } catch {
                PhoneLinkService.log("a reply from the phone to \(message.source.rawValue) failed")
                reply("failed")
            }
        }
    }
}

// MARK: Service

@MainActor
final class PhoneLinkService: ObservableObject {
    static let shared = PhoneLinkService()
    static let enabledKey = "phoneLinkEnabled"
    static let scanAgainKey = "phoneLinkScanAgain"

    @Published private(set) var running = false
    @Published private(set) var port: UInt16 = 0
    @Published private(set) var error: String?
    /// Phones connected right now.
    @Published private(set) var phones = 0
    /// The pairing had to be made anew, so phones paired before have to scan the code again. Remembered
    /// until one has: Settings may be opened days after the start that made it.
    @Published private(set) var scanAgain = UserDefaults.standard.bool(forKey: PhoneLinkService.scanAgainKey)

    private var hub: PhoneLinkHub?
    private var server: PhoneLinkServer?
    private var identity: PhoneLinkIdentity?
    private var cancellable: AnyCancellable?
    private let store = PhoneLinkKeychainStore(service: Keychain.service, pointer: PhoneLinkDefaultsPointer(),
                                               log: PhoneLinkService.log)

    nonisolated static func log(_ message: String) {
        appendAppLog("PhoneLink.log", message)
    }

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// At launch: starts only if the user turned it on.
    func startIfEnabled() {
        if Self.isEnabled { start() }
    }

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on { start() } else { stop() }
    }

    // MARK: Start and stop

    private func start() {
        guard server == nil else { return }
        let secrets: PhoneLinkSecrets
        switch PhoneLinkSecrets.open(store: store, log: Self.log) {
        case .success(let opened): secrets = opened
        case .failure(let reason):
            fail(Self.sentence(reason), log: "\(reason)")
            return
        }
        if secrets.replaced { setScanAgain(true) }
        let hub = PhoneLinkHub(host: PhoneLinkAppHost()) { [weak self] count in
            Task { @MainActor in self?.phonesChanged(count) }
        }
        let server = PhoneLinkServer(hub: hub, features: PhoneLinkDefaultsFeatures(), chat: PhoneLinkChatService.shared,
                                     name: PhoneLinkProtocol.computerName(), token: secrets.token)
        server.onState = { [weak self] state in
            Task { @MainActor in self?.serverState(state) }
        }
        self.hub = hub
        self.server = server
        identity = secrets.identity
        error = nil
        server.start(identity: secrets.secIdentity, txt: PhoneLinkProtocol.txtRecord(fingerprint: secrets.identity.fingerprint) ?? [:])
        observe()
        Self.log("starting")
    }

    private func stop() {
        cancellable = nil
        cardsCancellable = nil
        lastArtwork = nil
        lastArtworkJPEG = nil
        sentInbox = nil
        server?.stop()
        server = nil
        hub = nil
        identity = nil
        store.forget()
        PhoneLinkChatService.shared.reset()
        running = false
        port = 0
        phones = 0
        error = nil
        Self.log("stopped")
    }

    /// `message` is what Settings says, already translated; `log` what the log keeps, when that is something else.
    private func fail(_ message: String, log: String? = nil) {
        error = message
        running = false
        Self.log("could not start: \(log ?? message)")
    }

    private static func sentence(_ reason: PhoneLinkSecrets.Failure) -> String {
        switch reason {
        case .locked: L("your login keychain is locked. Unlock it, then turn this off and on again.")
        case .refused(let status): L("the Keychain did not keep the pairing code (error \(String(status))).")
        case .noIdentity: L("macOS did not accept the link's certificate.")
        }
    }

    private func phonesChanged(_ count: Int) {
        phones = count
        // A phone that got in has scanned the new code.
        if count > 0 { setScanAgain(false) }
    }

    private func setScanAgain(_ on: Bool) {
        guard scanAgain != on else { return }
        scanAgain = on
        UserDefaults.standard.set(on, forKey: Self.scanAgainKey)
    }

    private func serverState(_ state: PhoneLinkServer.State) {
        guard server != nil else { return }
        switch state {
        case .ready(let p):
            port = p
            running = true
            error = nil
            Self.log("listening on port \(p)")
            publish()
        case .failed(let message):
            // Nothing is left half running: the listener is gone, so is everything else.
            stop()
            fail(message)
        }
    }

    // MARK: Pairing

    /// The pairing link for this Mac, or nil while the link is not running.
    func pairingLink() -> String? {
        guard running, let identity, let server, let host = PhoneLinkNetwork.lanAddress() else { return nil }
        return PhoneLinkProtocol.pairingLink(host: host, port: port, fingerprint: identity.fingerprint,
                                             token: server.currentToken, name: PhoneLinkProtocol.computerName())
    }

    /// A new pairing code: the phone that held the old one is locked out and disconnected.
    func pairAgain() {
        guard let server, let hub, let token = PhoneLinkIdentity.newToken(store: store) else { return }
        server.replaceToken(token)
        hub.kickAll(code: "auth", message: "unpaired")
        PhoneLinkChatService.shared.reset()
        Self.log("paired again")
    }

    /// A switch changed: phones reconnect once, to be told what is offered now.
    func switchesChanged() {
        publishCards()
        hub?.kickAll(code: "closed", message: "settings changed")
        if !PhoneLinkDefaultsFeatures().chat() { PhoneLinkChatService.shared.reset() }
    }

    // MARK: From the island to the phones

    /// Event driven: the island's state changes, debounced, are published. Nothing else wakes this up.
    private func observe() {
        let s = AppState.shared
        let sources: [AnyPublisher<Void, Never>] = [
            s.$tasks.map { _ in () }.eraseToAnyPublisher(),
            s.$pendingApproval.map { _ in () }.eraseToAnyPublisher(),
            s.$pendingQuestion.map { _ in () }.eraseToAnyPublisher(),
            s.$pillCharacters.map { _ in () }.eraseToAnyPublisher(),
            s.$defaultCharacter.map { _ in () }.eraseToAnyPublisher(),
        ]
        // @Published sends before the property changes: the debounce lets the value settle, and it is read back.
        cancellable = Publishers.MergeMany(sources)
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] in
                MainActor.assumeIsolated { self?.publish() }
            }
        observeCards()
    }

    private var cardsCancellable: AnyCancellable?
    /// The cover last turned into JPEG, so a track's cover is made smaller once, not on every change.
    private var lastArtwork: NSImage?
    private var lastArtworkJPEG: Data?
    /// The messages the last `inbox` line was made of: an agent's step or a song changes nothing about them, and
    /// fifty messages are not cleaned and written out again for it.
    private var sentInbox: (messages: [InboxMessage], last: [MessageSource: InboxMessage])?

    /// The same, for the island's other cards. Still event driven: a song playing on sends nothing until
    /// something about it changes (the phone moves the scrubber itself).
    private func observeCards() {
        let s = AppState.shared
        let music = MusicController.shared
        let inbox = MessageInbox.shared
        let agenda = AgendaClient.shared
        func void<P: Publisher>(_ p: P) -> AnyPublisher<Void, Never> where P.Failure == Never {
            p.map { _ in () }.eraseToAnyPublisher()
        }
        let sources: [AnyPublisher<Void, Never>] = [
            void(NowPlayingController.shared.$playbackState),
            void(music.$trackTitle), void(music.$artist), void(music.$artwork),
            void(music.$sourceBundleIdentifier), void(music.$showingChristmas),
            void(s.$musicPlaying), void(s.$musicHasTrack), void(s.$homeContent), void(s.$focusId),
            void(s.$activeIntegrations), void(s.$skipBackSeconds), void(s.$skipForwardSeconds),
            void(s.$pillPresence), void(MattermostClient.shared.$state), void(AtoClient.shared.$state),
            void(WhatsAppWebController.shared.$state),
            void(inbox.$messages), void(inbox.$lastBySource), void(inbox.$lastSource),
            void(agenda.$meetings), void(agenda.$status), void(agenda.$lastUpdated),
        ]
        cardsCancellable = Publishers.MergeMany(sources)
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] in
                MainActor.assumeIsolated { self?.publishCards() }
            }
    }

    private func publish() {
        guard let hub else { return }
        let state = AppState.shared
        let now = PhoneLinkProtocol.nowMs()
        hub.publish(sessions: Self.sessions(from: state.tasks, state: state), approval: state.pendingApproval.flatMap(Self.approval(from:)), now: now)
        hub.publishQuestion(state.pendingQuestion.flatMap(Self.question(from:)), now: now)
        publishCards()
    }

    /// The pills, the player, the messages, the Agenda and Home, as the island has them now. The hub sends only what
    /// changed, and only to the phones that were offered it; what a switch keeps from the phone never gets that far.
    private func publishCards() {
        guard let hub else { return }
        let on = PhoneLinkDefaultsFeatures()
        let state = AppState.shared
        let music = MusicController.shared
        let now = PhoneLinkProtocol.nowMs()

        hub.publishPills(Self.pills(state: state, hasTrack: music.trackTitle != nil))

        if on.nowPlaying(), let title = music.trackTitle, !title.isEmpty {
            let jpeg = artworkJPEG(music.artwork)
            hub.publishArtwork(jpeg)
            let playing = music.isPlaying
            let rate = music.showingChristmas ? 1 : NowPlayingController.shared.playbackState.playbackRate
            hub.publishNowPlaying(PhoneNowPlayingIn(
                app: music.sourceBundleIdentifier, appName: music.sourceName, title: title,
                artist: music.artist ?? "", album: music.album ?? "", playing: playing,
                position: music.elapsed, duration: music.duration, rate: playing ? (rate > 0 ? rate : 1) : 0, at: now,
                artworkId: jpeg.map(PhoneLinkServices.artworkId),
                skipBack: state.skipBackSeconds, skipForward: state.skipForwardSeconds))
        } else {
            hub.publishNowPlaying(nil)
        }

        let inbox = MessageInbox.shared
        let held = on.inbox() ? inbox.messages : [], last = on.inbox() ? inbox.lastBySource : [:]
        let same = sentInbox.map { $0.messages == held && $0.last == last } ?? false
        if !same {
            sentInbox = (held, last)
            hub.publishInbox(PhoneInboxIn(messages: Self.messages(held, last: last)))
        }

        hub.publishAgenda(on.agenda() ? Self.agenda() : nil)

        // What Home shows: the island's own decision, so the phone draws the same card without a rule of its own.
        let focus = state.focusTask?.id
        var source = inbox.homeMessage?.source
        if state.homeContent == .claudeCode, let focus,
           let focused = MessageSource.allCases.first(where: { $0.pillID == focus }), inbox.lastBySource[focused] != nil {
            source = focused
        }
        hub.publishHome(PhoneHomeIn(focus: focus, showsPlayer: state.homeShowsPlayer, source: source?.rawValue))
    }

    /// The cover as a small JPEG: 300 px on its long side, smaller if that is still too large to send.
    private func artworkJPEG(_ image: NSImage?) -> Data? {
        guard let image else {
            lastArtwork = nil
            lastArtworkJPEG = nil
            return nil
        }
        if image === lastArtwork { return lastArtworkJPEG }
        lastArtwork = image
        var jpeg = Self.jpeg(image, side: 300, quality: 0.7)
        if let j = jpeg, j.count > PhoneLinkServices.maxArtworkBytes { jpeg = Self.jpeg(image, side: 180, quality: 0.6) }
        lastArtworkJPEG = jpeg
        return jpeg
    }

    private static func jpeg(_ image: NSImage, side: CGFloat, quality: Double) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil), cg.width > 0, cg.height > 0 else { return nil }
        let scale = min(1, side / CGFloat(max(cg.width, cg.height)))
        let w = max(1, Int((CGFloat(cg.width) * scale).rounded())), h = max(1, Int((CGFloat(cg.height) * scale).rounded()))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let scaled = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: scaled).representation(using: .jpeg, properties: [.compressionFactor: quality])
    }

    /// A message as the phone gets it: what the island's row and card show, never a link or a file's contents.
    static func message(from m: InboxMessage) -> PhoneMessageIn {
        PhoneMessageIn(id: m.id, source: m.source.rawValue, kind: m.kind.rawValue, sender: m.sender, channel: m.channel,
                       text: m.body, at: PhoneLinkServices.ms(m.timestamp), read: m.isRead,
                       audio: m.audio != nil, photo: m.photo != nil, files: m.files.count,
                       canReply: !(m.conversationID ?? "").isEmpty && m.source.supportsReply)
    }

    /// What the island holds, and the last thing each source said when that has outlived its history: Home still shows
    /// it. No longer among the messages, it is not waiting for anything, whatever it was when it was put aside.
    static func messages(_ held: [InboxMessage], last: [MessageSource: InboxMessage]) -> [PhoneMessageIn] {
        let outlived = last.values.filter { last in !held.contains { $0.id == last.id } }
        return held.map(message(from:)) + outlived.map {
            var m = message(from: $0)
            m.read = true
            return m
        }
    }

    /// The island's service pills, in its own order, each as its mascot is drawn right now: the character and colour it
    /// wears, whether it is awake, whether its service answers. The player can be used with its pill switched off, so
    /// while a track is loaded its pill comes along for the Mochi on the cover.
    static func pills(state: AppState, hasTrack: Bool) -> [PhonePillIn] {
        PillCatalog.available.filter { $0.category == .service }.compactMap { pill in
            let task = state.tasks.first { $0.id == pill.id }
            guard task != nil || (hasTrack && pill.id == PillPresenceRules.music) else { return nil }
            return PhonePillIn(id: pill.id, name: pill.name, color: pill.color, state: (task?.state ?? .idle).rawValue,
                               presence: state.presence(of: pill.id), link: PillPresenceWatcher.shared.link(of: pill.id),
                               character: character(state.character(for: pill.id)))
        }
    }

    /// Today's meetings, or nil while the Agenda is off.
    static func agenda() -> PhoneAgendaIn? {
        guard AgendaSettings.enabled else { return nil }
        let client = AgendaClient.shared
        let status: String
        switch client.status {
        case .off: status = "off"
        case .signedOut: status = "signedOut"
        case .loading: status = "loading"
        case .ready: status = "ready"
        case .noPanelAccess: status = "noPanelAccess"
        case .failed: status = "failed"
        }
        let meetings = client.meetings.map { m in
            PhoneMeetingIn(id: m.attemptID, department: m.department.rawValue, stage: m.stageKey,
                           start: PhoneLinkServices.ms(m.start), end: PhoneLinkServices.ms(m.end), title: m.title,
                           publicId: m.publicID, attempt: m.attemptSequence, attemptState: m.attemptState, meetingState: m.meetingState)
        }
        return PhoneAgendaIn(status: status, meetings: meetings, updatedAt: client.lastUpdated.map(PhoneLinkServices.ms))
    }

    // MARK: Mapping (AppState → the phone's picture)

    /// One session per agent pill, as the island shows them: services (Mattermost, Ato, Now Playing…) are not sessions.
    static func sessions(from tasks: [AgentTask], state: AppState) -> [PhoneSessionIn] {
        tasks.filter { $0.source != .n8n }
            .map { task in
                let current = task.steps.indices.contains(task.stepIndex) ? task.steps[task.stepIndex] : (task.steps.last ?? "")
                let files = (state.sessionDiffs[task.id] ?? []).map {
                    PhoneFileIn(id: $0.id, name: $0.name, added: $0.added, removed: $0.removed, tooLarge: $0.tooLarge, isNew: $0.isNewFile)
                }
                return PhoneSessionIn(
                    pillId: task.id, agent: task.name, state: task.state.rawValue, statusText: current,
                    stepIndex: task.stepIndex, stepCount: task.steps.count,
                    steps: task.steps, finalLine: task.finalLine, project: task.sessionCwd, color: task.color,
                    files: files, character: character(state.character(for: task.id)))
            }
    }

    /// A character as the wire carries it: the raw values the Mac stores, and nothing for classic.
    static func character(_ c: MochiCharacter) -> [String: String] {
        var v: [String: String] = [:]
        if let a = c.accessory { v["accessory"] = a.rawValue }
        if let e = c.eye { v["eye"] = e.rawValue }
        if let s = c.shape { v["shape"] = s.rawValue }
        if let f = c.festive?.orNil { v["festive"] = f.storageString }
        return v
    }

    /// The request on the card. Its request id goes into the fingerprint, so asking for the same command
    /// twice gives two different fingerprints, and a late decision for the first can never answer the second.
    static func approval(from info: ApprovalInfo) -> PhoneApprovalIn? {
        PhoneApprovalIn(requestId: info.requestId, sessionId: info.sessionId, pillId: info.pillId,
                        tool: info.tool, command: info.command)
    }

    /// The question on the card, if it fits what a phone can show whole; otherwise it stays on the Mac.
    static func question(from q: AskQuestion) -> PhoneQuestionIn? {
        let items = q.questions.map { item in
            PhoneQuestionItemIn(question: item.question,
                                options: item.options.map { PhoneOptionIn(label: $0.label, description: $0.description) },
                                multiSelect: item.multiSelect)
        }
        guard PhoneLinkHub.fitsTheLimits(items) else { return nil }
        return PhoneQuestionIn(requestId: q.requestId, sessionId: q.sessionId, pillId: q.pillId.isEmpty ? "integration_claude" : q.pillId,
                               questions: items)
    }

    /// The island's diff as the phone's lines: a hunk header, then its lines.
    nonisolated static func diff(from d: FileDiff) -> PhoneDiffIn {
        var lines: [PhoneDiffLineIn] = []
        for hunk in d.hunks {
            lines.append(PhoneDiffLineIn(kind: "@", text: "@@ -\(hunk.origStart) +\(hunk.newStart)"))
            for line in hunk.lines {
                let kind: String
                switch line.kind {
                case .added: kind = "+"
                case .removed: kind = "-"
                case .context: kind = " "
                }
                lines.append(PhoneDiffLineIn(kind: kind, text: line.text))
            }
        }
        return PhoneDiffIn(name: d.name, added: d.added, removed: d.removed, tooLarge: d.tooLarge, lines: lines)
    }
}

// MARK: Network

enum PhoneLinkNetwork {
    /// This Mac's address on the local network: the one the system would use to reach the outside.
    /// Connecting a UDP socket sends nothing; it only makes the system pick the interface.
    static func lanAddress() -> String? {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var remote = sockaddr_in()
        remote.sin_family = sa_family_t(AF_INET)
        remote.sin_port = UInt16(9).bigEndian
        guard inet_pton(AF_INET, "192.0.2.1", &remote.sin_addr) == 1 else { return nil }
        let connected = withUnsafePointer(to: &remote) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { return nil }
        var local = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard named == 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        var address = local.sin_addr
        guard inet_ntop(AF_INET, &address, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
        let text = String(cString: buffer)
        return text == "0.0.0.0" ? nil : text
    }
}

#endif
