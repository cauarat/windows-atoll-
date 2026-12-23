import AppKit
import Combine

/// One service's people: who was written with lately, who answers to a name,
/// and how a message reaches somebody.
@MainActor
protocol ComposeDirectory {
    /// Whether the service can look people up by name, or only knows the
    /// recent ones.
    var searchesServer: Bool { get }
    func recents() async throws -> [ComposeRecipient]
    func search(_ query: String) async throws -> [ComposeRecipient]
    func send(to recipient: ComposeRecipient, text: String, attachments: [URL]) async throws
    /// Somebody's picture, or nil for a service that has none.
    func avatar(for recipient: ComposeRecipient) async -> NSImage?
}

/// Mattermost's people, through its own API.
@MainActor
struct MattermostDirectory: ComposeDirectory {
    let searchesServer = true

    func recents() async throws -> [ComposeRecipient] {
        try await MattermostClient.shared.recentPeople()
    }

    func search(_ query: String) async throws -> [ComposeRecipient] {
        try await MattermostClient.shared.searchPeople(query)
    }

    func send(to recipient: ComposeRecipient, text: String, attachments: [URL]) async throws {
        try await MattermostClient.shared.sendMessage(to: recipient, message: text, attachments: attachments)
    }

    func avatar(for recipient: ComposeRecipient) async -> NSImage? {
        guard let key = recipient.avatarKey,
              let data = try? await MattermostClient.shared.avatar(of: key) else { return nil }
        return NSImage(data: data)
    }
}

/// Ato's people: your own open conversations, and its contacts by name.
///
/// A message can only be written into a conversation that is yours. A contact
/// found by name who has none comes back unwritable, with the console's own
/// page for it: starting a WhatsApp conversation takes one of the company's
/// approved templates, which is that page's job.
@MainActor
struct AtoDirectory: ComposeDirectory {
    let searchesServer = true

    func recents() async throws -> [ComposeRecipient] {
        try await AtoClient.shared.recentPeople()
    }

    func search(_ query: String) async throws -> [ComposeRecipient] {
        try await AtoClient.shared.searchPeople(query)
    }

    func send(to recipient: ComposeRecipient, text: String, attachments: [URL]) async throws {
        guard let conversation = recipient.conversationID, recipient.canWrite else {
            throw AtoClient.AtoError(L("Open it in Ato to start the conversation."))
        }
        try await AtoClient.shared.sendMessage(conversationID: conversation, message: text, attachments: attachments)
    }

    func avatar(for recipient: ComposeRecipient) async -> NSImage? { nil }
}

/// WhatsApp's people: the chats that wrote during this run, and nobody else.
///
/// WhatsApp Web hands out no list of chats or contacts, and the page can only
/// be sure of opening a conversation a notification came from. So there is no
/// search of a server here — typing narrows the same few chats.
@MainActor
struct WhatsAppDirectory: ComposeDirectory {
    let searchesServer = false

    func recents() async throws -> [ComposeRecipient] {
        let arrivals = MessageInbox.shared.messages
            .filter { $0.source == .whatsapp }
            .compactMap { m in
                m.conversationID.map { ComposeRules.Arrival(chat: $0, messageID: m.id, timestamp: m.timestamp) }
            }
        return ComposeRules.whatsappRecents(arrivals).map { a in
            ComposeRecipient(source: .whatsapp, id: a.chat, name: WhatsAppRules.displayName(a.chat) ?? a.chat,
                             conversationID: a.chat, replyKey: WhatsAppRules.key(fromMessageID: a.messageID))
        }
    }

    func search(_ query: String) async throws -> [ComposeRecipient] {
        ComposeRules.filtered(try await recents(), query: query)
    }

    func send(to recipient: ComposeRecipient, text: String, attachments: [URL]) async throws {
        try await WhatsAppWebController.shared.sendMessage(chat: recipient.conversationID ?? recipient.id,
                                                           key: recipient.replyKey, text: text,
                                                           attachments: attachments)
    }

    func avatar(for recipient: ComposeRecipient) async -> NSImage? { nil }
}

/// Writing a new message to somebody: who, then what.
///
/// One of these for the app. The mascots' fans read its recent people; the
/// island's compose card (`MessageComposeView`) is its face. Nothing here
/// talks to a server until it is asked — opening the ring on a mascot, or the
/// card itself.
@MainActor
final class MessageComposer: ObservableObject {
    static let shared = MessageComposer()

    /// Whose message this is.
    @Published private(set) var source: MessageSource = .mattermost
    /// Who it is for, once somebody is picked. Nil while the card is still
    /// the list of people.
    @Published private(set) var recipient: ComposeRecipient?
    /// What the list shows: the recent people, or who answers to `query`.
    @Published private(set) var people: [ComposeRecipient] = []
    @Published var query = "" {
        didSet { if query != oldValue { queryChanged() } }
    }
    @Published private(set) var isLoading = false
    /// Why the list is empty, when the reason is not "nobody".
    @Published private(set) var listProblem: String?
    @Published private(set) var isSending = false
    /// Why the message did not go. What was typed stays.
    @Published private(set) var sendProblem: String?
    /// Counts up each time the card is opened on somebody or something new,
    /// so the view knows to take the keyboard again.
    @Published private(set) var opened = 0
    /// Pictures fetched so far, by `ComposeRecipient.avatarKey`.
    @Published private(set) var avatars: [String: NSImage] = [:]

    /// Whether picking somebody was a step of this card, so "back" from
    /// writing has somewhere to go.
    private(set) var cameFromList = false

    /// Words to put in the direct card's editor when it next opens, handed
    /// over once (`takeDraft`). Only `scripts/ring-preview.sh draft=…` sets
    /// one today: a script cannot type, and a grown card has to be looked at.
    private var pendingDraft: String?

    private var recentsBySource: [MessageSource: (people: [ComposeRecipient], at: Date)] = [:]
    private var refreshing = Set<MessageSource>()
    private var searchTask: Task<Void, Never>?
    private var avatarsAsked = Set<String>()

    private init() {}

    // MARK: Which services

    /// The service's people, or nil for one that cannot be written to this way yet.
    static func directory(for source: MessageSource) -> ComposeDirectory? {
        switch source {
        case .mattermost: return MattermostDirectory()
        case .whatsapp:   return WhatsAppDirectory()
        case .ato:        return AtoDirectory()
        }
    }

    static func supports(_ source: MessageSource) -> Bool { directory(for: source) != nil }

    // MARK: Recent people

    /// What is known of a service's recent people right now, without asking.
    func cachedRecents(for source: MessageSource) -> [ComposeRecipient] {
        recentsBySource[source]?.people ?? []
    }

    /// Asks again when what is known is old, or was never asked. Called when
    /// the pointer first rests on a service's mascot, so the people are there
    /// by the time its fan is opened.
    func refreshRecentsIfStale(_ source: MessageSource) {
        if let known = recentsBySource[source],
           Date().timeIntervalSince(known.at) < ComposeRules.recentsMaxAge { return }
        Task { await refreshRecents(source) }
    }

    func refreshRecents(_ source: MessageSource) async {
        guard let directory = Self.directory(for: source), !refreshing.contains(source) else { return }
        refreshing.insert(source)
        defer { refreshing.remove(source) }
        if self.source == source, recipient == nil, query.isEmpty { isLoading = true }
        do {
            let found = try await directory.recents()
            recentsBySource[source] = (found, Date())
            if self.source == source, query.isEmpty {
                people = found
                listProblem = nil
            }
            for person in found { fetchAvatar(person) }
        } catch {
            // What was known stays known: an old list beats an empty one.
            if self.source == source, query.isEmpty, people.isEmpty {
                listProblem = error.localizedDescription
            }
        }
        if self.source == source, query.isEmpty { isLoading = false }
    }

    private func fetchAvatar(_ person: ComposeRecipient) {
        guard let key = person.avatarKey, avatars[key] == nil, !avatarsAsked.contains(key),
              let directory = Self.directory(for: person.source) else { return }
        avatarsAsked.insert(key)
        Task {
            if let image = await directory.avatar(for: person) { avatars[key] = image }
        }
    }

    func avatar(for person: ComposeRecipient) -> NSImage? {
        person.avatarKey.flatMap { avatars[$0] }
    }

    // MARK: The card

    /// Opens the card's state on a service: on `recipient` to write to them,
    /// or on the list of people when nobody was picked yet.
    func begin(_ source: MessageSource, recipient: ComposeRecipient? = nil, draft: String? = nil) {
        pendingDraft = draft
        searchTask?.cancel()
        self.source = source
        self.recipient = recipient
        cameFromList = recipient == nil
        isSending = false
        sendProblem = nil
        listProblem = nil
        query = ""
        people = cachedRecents(for: source)
        isLoading = false
        opened += 1
        if recipient == nil { refreshRecentsIfStale(source) }
        if let recipient { fetchAvatar(recipient) }
    }

    /// The draft `begin` was handed, once.
    func takeDraft() -> String? {
        defer { pendingDraft = nil }
        return pendingDraft
    }

    func pick(_ person: ComposeRecipient) {
        // Somebody who cannot be written to from here is opened where they can.
        guard person.canWrite else {
            if let url = person.externalURL { NSWorkspace.shared.open(url) }
            return
        }
        recipient = person
        sendProblem = nil
        opened += 1
        fetchAvatar(person)
    }

    /// One step back: from writing to the list, when the list was a step.
    /// Returns false when there is nowhere to go but out of the card.
    func back() -> Bool {
        guard recipient != nil, cameFromList, !isSending else { return false }
        recipient = nil
        sendProblem = nil
        opened += 1
        return true
    }

    /// The card went away. Nothing keeps running for a card nobody sees.
    func cancel() {
        searchTask?.cancel()
        searchTask = nil
        isLoading = false
        isSending = false
    }

    private func queryChanged() {
        searchTask?.cancel()
        let asked = query.trimmingCharacters(in: .whitespaces)
        guard recipient == nil, let directory = Self.directory(for: source) else { return }
        listProblem = nil
        if asked.isEmpty {
            people = cachedRecents(for: source)
            isLoading = false
            return
        }
        // What is already here answers at once; the server, where there is
        // one to ask, is asked after a pause and replaces it.
        people = ComposeRules.filtered(cachedRecents(for: source), query: asked)
        guard directory.searchesServer, asked.count >= ComposeRules.searchMinChars else {
            isLoading = false
            return
        }
        isLoading = true
        let source = self.source
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(ComposeRules.searchDebounce * 1_000_000_000))
            guard !Task.isCancelled else { return }
            do {
                let found = try await directory.search(asked)
                guard !Task.isCancelled, let self, self.source == source, self.recipient == nil else { return }
                self.people = found
                self.listProblem = nil
                self.isLoading = false
                for person in found.prefix(8) { self.fetchAvatar(person) }
            } catch {
                guard !Task.isCancelled, let self, self.source == source else { return }
                self.listProblem = error.localizedDescription
                self.isLoading = false
            }
        }
    }

    /// Sends what was written to whoever was picked. True when it went.
    func send(text: String, attachments: [URL]) async -> Bool {
        guard let recipient, let directory = Self.directory(for: source), !isSending else { return false }
        isSending = true
        sendProblem = nil
        do {
            #if DEBUG
            if try await SendGlowRehearsal.answers(recipient.id) { isSending = false; return true }
            #endif
            try await directory.send(to: recipient, text: text, attachments: attachments)
            isSending = false
            remember(recipient)
            return true
        } catch {
            isSending = false
            sendProblem = error.localizedDescription
            return false
        }
    }

    /// Whoever was just written to is the most recent person there is.
    private func remember(_ person: ComposeRecipient) {
        var known = cachedRecents(for: person.source).filter { $0.id != person.id }
        known.insert(person, at: 0)
        recentsBySource[person.source] = (Array(known.prefix(ComposeRules.peopleOnFan)),
                                          recentsBySource[person.source]?.at ?? Date())
        // The channel made for a first message is not known here: ask again
        // next time rather than keep a person with no conversation behind them.
        if person.conversationID == nil { recentsBySource[person.source]?.at = .distantPast }
    }
}
