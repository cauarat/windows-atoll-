//
//  MattermostClient.swift
//  DynamicIsland
//
//  Talks to a Mattermost server directly over its v4 WebSocket API.
//

import Foundation
import Combine
import Network
import AppKit

// MARK: - Settings

/// The non-secret half of the Mattermost configuration. The password and the
/// session token live in the Keychain; these do not.
enum MattermostSettings {
    /// Actuar's own server, which is where a Notchy signs in until somebody
    /// types another address. Mirrored in windows/src-tauri/src/messages.rs.
    static let defaultServerURL = "https://team.actuar.group"

    /// The address typed, or the default while none is — a field emptied and
    /// saved included.
    static var serverURL: String {
        get {
            let stored = UserDefaults.standard.string(forKey: "mattermostServerURL") ?? ""
            return stored.isEmpty ? defaultServerURL : stored
        }
        set { UserDefaults.standard.set(newValue, forKey: "mattermostServerURL") }
    }

    /// The same address, the way a person would say it.
    static var serverHost: String { URL(string: serverURL)?.host() ?? serverURL }

    static var username: String {
        get { UserDefaults.standard.string(forKey: "mattermostUsername") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "mattermostUsername") }
    }

    /// What a second click on the pill opens: `PillOpen.websiteSetting`, or an
    /// application's bundle identifier. Empty means the default below.
    ///
    /// Mattermost ships a desktop app and most people use it, so that is the
    /// default when it is installed — unlike Ato, which is a web panel.
    static var openTarget: String {
        get {
            let stored = UserDefaults.standard.string(forKey: "mattermostOpenTarget") ?? ""
            guard stored.isEmpty else { return stored }
            return installedBundleID(defaultAppBundleID) != nil
                ? defaultAppBundleID : PillOpen.websiteSetting
        }
        set { UserDefaults.standard.set(newValue, forKey: "mattermostOpenTarget") }
    }

    static let defaultAppBundleID = "Mattermost.Desktop"

    static var connected: Bool {
        get { UserDefaults.standard.bool(forKey: "mattermostConnected") }
        set { UserDefaults.standard.set(newValue, forKey: "mattermostConnected") }
    }

    /// Channels that alert even without a mention, by internal or display name.
    /// Empty -- the default -- means direct messages and mentions only, which
    /// is what makes this usable in a busy workspace.
    static var monitoredChannels: [String] {
        get { UserDefaults.standard.stringArray(forKey: "mattermostMonitoredChannels") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "mattermostMonitoredChannels") }
    }
}

/// Connects to a Mattermost server and turns `posted` events into
/// ``InboxMessage``s for ``MessageInbox``.
///
/// Atoll is the client here -- there is no helper daemon. The shape of this
/// follows mm-notify, which has been running against this server for months:
/// username and password rather than a personal access token, the same alert
/// scope, and the same socket hardening it arrived at the hard way.
@MainActor
final class MattermostClient: ObservableObject {
    static let shared = MattermostClient()

    enum ConnectionState: Equatable {
        case disconnected
        case connecting
        case connected(username: String)
        case failed(String)

        var isConnected: Bool {
            if case .connected = self { return true }
            return false
        }
    }

    /// Lets mm-verificar-style self-testing work here too: a message you send
    /// yourself carrying this marker is allowed through, so the whole chain --
    /// server, socket, filter, notch, sound -- can be checked without needing
    /// another person to be around.
    nonisolated static let selfTestMarker = "[mm-notify-autoteste]"

    @Published private(set) var state: ConnectionState = .disconnected {
        didSet {
            guard state != oldValue else { return }
            MattermostSettings.connected = state.isConnected
        }
    }

    // MARK: - Timings, matching mm-notify's
    private static let pingInterval: TimeInterval = 30
    private static let openDeadline: TimeInterval = 20
    private static let backoffFloor: TimeInterval = 1
    private static let backoffCeiling: TimeInterval = 30

    // MARK: - Private state

    private var socket: URLSessionWebSocketTask?
    private var sessionTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var openDeadlineTask: Task<Void, Never>?
    private var catchUpTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    private var currentUserID: String?
    private var baseURL: URL?
    private var attempt = 0
    private var isStopping = false
    private var observersInstalled = false

    /// Every attempt gets a number, so events and timers belonging to a socket
    /// we have already walked away from cannot schedule a second reconnect.
    private var generation = 0

    private var teamNames: [String: String] = [:]
    private var fallbackTeamName: String?

    /// The largest file this server takes, once it has said so. Nil until then,
    /// and on a server that does not say: `AttachmentLimits` has the number to
    /// go by meanwhile.
    private(set) var maxFileSize: Int?

    /// How far the socket had got, so what came while it was closed can be
    /// asked for on the next connection.
    private let missed = MissedMessagesLedger(service: "mattermost")

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()

    /// For a picture loaded from where it lives: no cookies kept or sent, no
    /// credentials — nothing the server's session left behind.
    private let publicSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 60
        return URLSession(configuration: config)
    }()

    private init() {}

    // MARK: - Lifecycle

    var hasCredentials: Bool { MattermostTokenStore.shared.hasCredentials }

    /// Connects only if a server and credentials have been entered. Called on
    /// launch and whenever the MerMotion toggles change, so it stays quiet when
    /// the feature is unconfigured.
    func connectIfConfigured() {
        guard Self.normalizedBaseURL(MattermostSettings.serverURL) != nil,
              MattermostTokenStore.shared.hasCredentials
        else { return }

        guard !state.isConnected, state != .connecting else { return }
        connect()
    }

    func connect() {
        isStopping = false
        attempt = 0
        installSystemObserversIfNeeded()
        startAttempt()
    }

    func signOut() {
        disconnect()
        MattermostTokenStore.shared.clear()
        MattermostSettings.username = ""
        currentUserID = nil
        maxFileSize = nil
        missed.forget()
    }

    func disconnect() {
        isStopping = true
        generation += 1          // orphan anything still in flight
        teardownSocket()
        state = .disconnected
    }

    private func startAttempt() {
        teardownSocket()

        guard let base = Self.normalizedBaseURL(MattermostSettings.serverURL) else {
            state = .failed(L("Enter a valid server URL, including https://"))
            return
        }
        guard MattermostTokenStore.shared.hasCredentials else {
            state = .failed(L("Enter your username and password"))
            return
        }

        if baseURL != base { maxFileSize = nil }   // another server's word
        baseURL = base
        state = .connecting

        generation += 1
        let gen = generation
        sessionTask = Task { [weak self] in
            await self?.runSession(base: base, generation: gen)
        }
    }

    private func teardownSocket() {
        reconnectTask?.cancel(); reconnectTask = nil
        pingTask?.cancel(); pingTask = nil
        openDeadlineTask?.cancel(); openDeadlineTask = nil
        catchUpTask?.cancel(); catchUpTask = nil
        sessionTask?.cancel(); sessionTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    /// Sleep tears the socket down before the NIC goes, so wake starts clean
    /// instead of waiting out a TCP timeout.
    private func installSystemObserversIfNeeded() {
        guard !observersInstalled else { return }
        observersInstalled = true

        NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.willSleepNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.isStopping else { return }
                self.generation += 1
                self.teardownSocket()
                // Said out loud: waking connects only what is not connected,
                // and a socket torn down for the night is not. Left at
                // `connected`, the client looked fine all morning and heard
                // nothing.
                self.state = .disconnected
            }
            .store(in: &cancellables)

        NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.isStopping else { return }
                self.attempt = 0   // waking is not a failure
                self.connectIfConfigured()
            }
            .store(in: &cancellables)
    }

    // MARK: - Session

    private func runSession(base: URL, generation gen: Int) async {
        let token: String
        let me: WireUser
        do {
            (token, me) = try await obtainSession(base: base)
        } catch let error as ClientError {
            guard gen == generation else { return }
            handleFatal(error.text)
            return
        } catch {
            guard gen == generation else { return }
            scheduleReconnect(reason: L("Server unreachable"))
            return
        }

        guard gen == generation, !Task.isCancelled else { return }
        currentUserID = me.id
        MattermostSettings.username = me.username

        // By itself, so a server slow to say it holds nothing up.
        Task { await loadMaxFileSize(base: base, token: token, generation: gen) }
        await loadTeams(base: base, token: token)   // best effort; only affects links

        guard gen == generation, !Task.isCancelled else { return }
        guard let wsURL = Self.websocketURL(from: base) else {
            handleFatal(L("Could not build a WebSocket URL for this server"))
            return
        }

        let task = session.webSocketTask(with: wsURL)
        socket = task
        task.resume()

        do {
            // The token goes in the challenge, not in an upgrade header: sending
            // both makes an auth failure ambiguous.
            let challenge: [String: Any] = [
                "seq": 1,
                "action": "authentication_challenge",
                "data": ["token": token]
            ]
            let data = try JSONSerialization.data(withJSONObject: challenge)
            try await task.send(.string(String(decoding: data, as: UTF8.self)))
        } catch {
            guard gen == generation else { return }
            scheduleReconnect(reason: L("Could not authenticate"))
            return
        }

        // Still `.connecting`: the state only becomes `.connected` on the
        // server's `hello`. Claiming success at this point would show a green
        // dot to someone whose password the server is about to reject.
        startOpenDeadline(generation: gen)

        await receiveLoop(task, generation: gen)
    }

    /// Reuse the stored session while it lasts; a Mattermost session is good for
    /// about a month, so logging in on every launch would be rude to the server.
    private func obtainSession(base: URL) async throws -> (String, WireUser) {
        let store = MattermostTokenStore.shared

        let stored = store.sessionToken
        if !stored.isEmpty, let user = try await fetchMe(base: base, token: stored) {
            return (stored, user)
        }

        return try await logIn(base: base)
    }

    private func logIn(base: URL) async throws -> (String, WireUser) {
        let store = MattermostTokenStore.shared
        guard store.hasCredentials else {
            throw ClientError(L("Enter your username and password"))
        }

        var request = URLRequest(url: base.appendingPathComponent("api/v4/users/login"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "login_id": store.loginID,
            "password": store.password
        ])

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ClientError(L("Unexpected response from server"))
        }

        switch http.statusCode {
        case 200:
            break
        case 401:
            throw ClientError(L("Wrong username or password"))
        case 403:
            throw ClientError(L("This account cannot sign in — it may be locked or need MFA"))
        case 404:
            throw ClientError(L("No Mattermost API at that URL"))
        default:
            throw ClientError(L("Server returned \(http.statusCode)"))
        }

        // The session token comes back in a header, not in the body. The body is
        // the User.
        guard let token = http.value(forHTTPHeaderField: "Token"), !token.isEmpty else {
            throw ClientError(L("Signed in, but the server sent no session token"))
        }
        guard let user = try? JSONDecoder().decode(WireUser.self, from: data) else {
            throw ClientError(L("That URL did not answer like a Mattermost server"))
        }

        MattermostTokenStore.shared.setSessionToken(token)
        return (token, user)
    }

    /// Returns nil when the token is no longer good, so the caller logs in again.
    private func fetchMe(base: URL, token: String) async throws -> WireUser? {
        var request = URLRequest(url: base.appendingPathComponent("api/v4/users/me"))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ClientError(L("Unexpected response from server"))
        }

        switch http.statusCode {
        case 200:
            return try? JSONDecoder().decode(WireUser.self, from: data)
        case 401, 403:
            return nil          // expired or revoked; fall through to a fresh login
        case 404:
            throw ClientError(L("No Mattermost API at that URL"))
        default:
            throw ClientError(L("Server returned \(http.statusCode)"))
        }
    }

    private func receiveLoop(_ task: URLSessionWebSocketTask, generation gen: Int) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                guard gen == generation else { return }
                switch message {
                case .string(let text): handle(Data(text.utf8), generation: gen)
                case .data(let data): handle(data, generation: gen)
                @unknown default: break
                }
            } catch {
                guard !Task.isCancelled, !isStopping, gen == generation else { return }
                scheduleReconnect(reason: L("Connection lost"))
                return
            }
        }
    }

    /// A socket can sit in CONNECTING forever after the Mac sleeps -- no open,
    /// no close, no error, just silence. Without this the client looks alive and
    /// receives nothing.
    private func startOpenDeadline(generation gen: Int) {
        openDeadlineTask?.cancel()
        openDeadlineTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.openDeadline))
            guard !Task.isCancelled, let self, !self.isStopping, gen == self.generation else { return }
            guard !self.state.isConnected else { return }
            self.scheduleReconnect(reason: L("Server did not answer"))
        }
    }

    /// Our own liveness check: a Wi-Fi drop can leave `receive()` hanging rather
    /// than throwing.
    private func startPinging(_ task: URLSessionWebSocketTask, generation gen: Int) {
        pingTask?.cancel()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.pingInterval))
                guard !Task.isCancelled else { return }
                task.sendPing { [weak self] error in
                    guard error != nil else { return }
                    Task { @MainActor [weak self] in
                        guard let self, !self.isStopping, gen == self.generation else { return }
                        self.scheduleReconnect(reason: L("Connection lost"))
                    }
                }
            }
        }
    }

    // MARK: - Reconnect

    /// Wrong credentials will not fix themselves. Stop, rather than hammer the
    /// server until it rate-limits us.
    private func handleFatal(_ reason: String) {
        generation += 1
        teardownSocket()
        state = .failed(reason)
    }

    private func scheduleReconnect(reason: String) {
        guard !isStopping else { return }

        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        pingTask?.cancel(); pingTask = nil
        openDeadlineTask?.cancel(); openDeadlineTask = nil

        state = .failed(reason)

        let backoff = min(Self.backoffFloor * pow(2.0, Double(attempt)), Self.backoffCeiling)
        let delay = backoff * Double.random(in: 1.0...1.3)
        attempt += 1

        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, !self.isStopping else { return }
            self.startAttempt()
        }
    }

    // MARK: - Event handling

    private func handle(_ data: Data, generation gen: Int) {
        let decoder = JSONDecoder()

        if let reply = try? decoder.decode(WireReply.self, from: data),
           reply.event == nil,
           reply.status != nil || reply.error != nil {
            if reply.status == "FAIL" || reply.error != nil {
                // The stored session was refused. Drop it so the next attempt
                // logs in from the password instead of replaying a dead token.
                MattermostTokenStore.shared.setSessionToken("")
                handleFatal(reply.error?.message ?? L("Authentication failed"))
            }
            return
        }

        guard let event = try? decoder.decode(WireEvent.self, from: data) else { return }

        // Authentication is only confirmed by `hello`.
        if event.event == "hello" {
            openDeadlineTask?.cancel(); openDeadlineTask = nil
            attempt = 0
            state = .connected(username: MattermostSettings.username)
            if let socket { startPinging(socket, generation: gen) }
            catchUp(generation: gen)
            return
        }

        // A channel you opened on another device: what was waiting here from
        // it is done with, the way its badge goes everywhere else. Older
        // servers say one channel at a time; newer ones batch them.
        if event.event == "channel_viewed" || event.event == "multiple_channels_viewed" {
            var channels: [String] = []
            if let one = event.data?.channel_id, !one.isEmpty { channels.append(one) }
            channels += (event.data?.channel_times ?? [:]).keys
            let cleared = channels.reduce(0) {
                $0 + MessageInbox.shared.markRead(conversation: $1, from: .mattermost)
            }
            if cleared > 0 { logMessages("mattermost: channel read elsewhere, \(cleared) cleared") }
            return
        }

        guard event.event == "posted",
              let payload = event.data,
              let postJSON = payload.post,
              let post = try? decoder.decode(WirePost.self, from: Data(postJSON.utf8))
        else { return }

        missed.saw(MattermostMissed.date(Int64(post.create_at)))

        // Your own reply, sent from the app or another device, answers what
        // was waiting here from that channel. `classify` then drops the post,
        // as it always has.
        if post.user_id == currentUserID, !post.message.contains(Self.selfTestMarker),
           let channel = post.channel_id, !channel.isEmpty {
            let cleared = MessageInbox.shared.markRead(conversation: channel, from: .mattermost)
            if cleared > 0 { logMessages("mattermost: answered elsewhere, \(cleared) cleared") }
        }

        deliver(post, data: payload)
    }

    /// Puts a post on the island, if it is one for it. Heard live or found
    /// afterwards, it goes through here.
    ///
    /// `announcing` is false for all but the newest of several missed ones.
    @discardableResult
    private func deliver(_ post: WirePost, data payload: WireEvent.EventData,
                         announcing: Bool = true) -> [InboxMessage] {
        guard let classified = classify(post: post, data: payload) else { return [] }

        let listed = post.metadata?.files ?? []
        let hasText = !post.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        // Several voice messages on one post, or one beside words or a photo:
        // each audio gets a card, and so a player and a transcript, of its
        // own. One post is still one thing that happened, so only the last of
        // them — the one the card opens on — is announced.
        let parts = InboxAudio.mattermostParts(files: listed, hasText: hasText)
        let messages = parts.enumerated().compactMap { index, files in
            // The words are the first one's; the audios after it are audios.
            inboxMessage(for: post, data: payload, kind: classified, part: index, files: files,
                         text: index == 0 ? post.message : "")
        }
        for message in messages {
            MessageInbox.shared.ingest(message, announcing: announcing && message.id == messages.last?.id)
        }

        // A server that left the files out of the post: ask about them, and
        // put them — and the photo, when one is — on the card once known.
        if listed.isEmpty, !messages.isEmpty, let ids = post.file_ids, !ids.isEmpty {
            lookUpFiles(postID: post.id, fileIDs: ids, caption: messages.first?.text ?? "")
        }
        return messages
    }

    // MARK: - What came while nobody was listening

    /// Asks for what was written while Notchy was closed, the Mac asleep or
    /// the network down: the socket never repeats it. Best effort, and owed
    /// until it works — see `MissedMessages`.
    private func catchUp(generation gen: Int) {
        catchUpTask?.cancel()
        guard let since = missed.connected(account: currentUserID ?? "") else { return }
        catchUpTask = Task { [weak self] in
            for delay in MissedMessages.attempts {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self, gen == self.generation, !self.isStopping else { return }
                guard await self.bringInMissed(since: since, generation: gen) else { continue }
                self.missed.settled()
                return
            }
            logMessages("mattermost: could not ask for what was missed")
        }
    }

    /// False when the server could not be asked, with nothing put on the
    /// island: the next attempt starts over.
    private func bringInMissed(since: Date, generation gen: Int) async -> Bool {
        var found: [(post: WirePost, data: WireEvent.EventData)] = []
        var newest: Int64 = 0
        do {
            guard let me = MattermostMissed.Me(user: try await authorizedJSON("GET", "api/v4/users/me"))
            else { return false }
            let channels = try JSONDecoder().decode([MattermostMissed.Channel].self, from: try await myChannels())
            newest = channels.compactMap { $0.last_post_at }.max() ?? 0

            if teamNames.isEmpty, let base = baseURL {
                await loadTeams(base: base, token: MattermostTokenStore.shared.sessionToken)
            }
            var members: [MattermostMissed.Member] = []
            for team in teamNames.keys.sorted() {
                members += try JSONDecoder().decode(
                    [MattermostMissed.Member].self,
                    from: try await authorizedJSON("GET", "api/v4/users/me/teams/\(team)/channels/members",
                                               limit: Self.channelListLimit))
            }

            let readings = MattermostMissed.readings(channels: channels, members: members, since: since) {
                Self.matchesMonitoredChannel(name: $0.name, displayName: $0.display_name)
            }
            for reading in readings {
                let page = try await authorizedJSON(
                    "GET", "api/v4/channels/\(reading.channel.id)/posts",
                    query: [URLQueryItem(name: "since", value: String(reading.after))],
                    limit: Self.channelListLimit)
                let posts = try JSONDecoder().decode(WirePostList.self, from: page).posts
                let waiting = MattermostMissed.waiting(posts.values.map {
                    .init(id: $0.id, author: $0.user_id, createdAt: Int64($0.create_at),
                          deletedAt: $0.delete_at ?? 0, isSelfTest: $0.message.contains(Self.selfTestMarker))
                }, after: reading.after, me: me.id)
                found += waiting.compactMap { posts[$0] }.map { post in
                    (post, .missed(in: reading.channel, mentioning:
                        MattermostMissed.mentions(post.message, me: me) ? me.id : nil))
                }
            }
        } catch {
            return false
        }

        let news = Array(found
            .filter { classify(post: $0.post, data: $0.data) != nil }
            .sorted { ($0.post.create_at, $0.post.id) < ($1.post.create_at, $1.post.id) }
            .suffix(MissedMessages.limit))
        let names = news.isEmpty ? [:] : await usernames(of: Set(news.map(\.post.user_id)))
        guard gen == generation, !isStopping, !Task.isCancelled else { return false }
        missed.saw(MattermostMissed.date(newest))

        // Everything waits on the island; the sound and the card are for the
        // newest, once. One the socket told meanwhile is dropped by its id.
        var voices = 0
        for (index, item) in news.enumerated() {
            let messages = deliver(item.post, data: item.data.from(names[item.post.user_id]),
                                   announcing: index == news.count - 1)
            voices += messages.filter { $0.audio != nil }.count
        }
        if !news.isEmpty {
            logMessages("mattermost: \(news.count) missed message(s) brought in, \(voices) voice")
        }
        return true
    }

    /// Who wrote, by id. A name that cannot be had costs the name, not the
    /// message.
    private func usernames(of ids: Set<String>) async -> [String: String] {
        guard let body = try? await authorizedJSON("POST", "api/v4/users/ids", body: ids.sorted()),
              let people = try? JSONDecoder().decode([WirePerson].self, from: body) else { return [:] }
        return Dictionary(people.map { ($0.id, $0.username) }, uniquingKeysWith: { first, _ in first })
    }

    /// What one part of a post is on the card; nil when it has nothing to say.
    private func inboxMessage(for post: WirePost, data payload: WireEvent.EventData,
                              kind: InboxMessage.Kind, part: Int, files: [MattermostFileInfo],
                              text: String) -> InboxMessage? {
        // The server sends what each file is with the post itself, sizes
        // included — so a photo is known, and the card the right height,
        // before a byte of it has been fetched.
        var caption = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var photo = InboxPhoto.mattermost(files: files, caption: caption)
        // No photo among the files: a picture written into the message — a
        // GIF from the picker is `![title](https://media0.giphy.com/…)` — is
        // drawn instead of its Markdown, with the words beside it as caption.
        if photo == nil, let written = InboxPhoto.mattermostImage(
            message: text, postID: post.id,
            images: post.metadata?.images ?? [:], embeds: post.metadata?.embeds ?? []) {
            photo = written.photo
            caption = written.text ?? ""
        }
        // A voice message, or any audio file, gets the player.
        let audio = photo == nil ? InboxAudio.mattermost(files: files) : nil
        guard let body = photo.map(Self.cardBody(for:))
                ?? audio.map(Self.cardBody(for:))
                ?? Self.body(for: post) else { return nil }

        let sender = post.props?.override_username?.nilIfBlank
            ?? payload.sender_name?.trimmingCharacters(in: CharacterSet(charactersIn: "@ ")).nilIfBlank
            ?? L("Mattermost")

        let isDirect = kind == .directMessage

        return InboxMessage(
            id: InboxAudio.mattermostPartID(post: post.id, part: part, files: files),
            source: .mattermost,
            kind: kind,
            sender: sender,
            channel: isDirect ? nil : payload.channel_display_name?.nilIfBlank,
            conversationID: post.channel_id,
            body: body,
            // Mattermost stamps in milliseconds. One more for each part, so a
            // list by time keeps them in the order they were attached.
            timestamp: Date(timeIntervalSince1970: TimeInterval(post.create_at + part) / 1000),
            link: permalink(teamID: payload.team_id, postID: post.id),
            audio: audio,
            photo: photo,
            text: caption.isEmpty ? nil : caption,
            files: InboxFile.mattermost(files: files)
        )
    }

    // MARK: - Photos

    /// What the list, the pill and the banner say for a photo: that it is one,
    /// and what was written with it.
    nonisolated static func cardBody(for photo: InboxPhoto) -> String {
        photo.caption.map { "📷 " + $0 } ?? "📷 " + (photo.isGIF ? L("GIF") : L("Photo"))
    }

    /// What the list, the pill and the banner say for a voice message.
    nonisolated static func cardBody(for audio: InboxAudio) -> String { VoiceTranscripts.cardBody(for: audio) }

    /// The audio itself, for the card's player. Kept for the few most recent,
    /// so a second press does not download it again.
    func voiceNoteData(_ audio: InboxAudio) async throws -> Data {
        if let cached = voiceNoteCache.first(where: { $0.id == audio.storageFileID }) {
            return cached.data
        }
        guard InboxPhoto.isMattermostID(audio.storageFileID) else {
            throw ClientError(L("Couldn't load the audio"))
        }
        let data = try await authorizedGET("api/v4/files/\(audio.storageFileID)", timeout: 120,
                                           limit: Self.maxFileBytes)
        voiceNoteCache.insert((audio.storageFileID, data), at: 0)
        if voiceNoteCache.count > 6 { voiceNoteCache.removeLast() }
        return data
    }

    private var voiceNoteCache: [(id: String, data: Data)] = []

    #if DEBUG
    /// `scripts/ring-preview.sh message=voice:/path/to/audio`: the player's
    /// audio, without a server.
    func seedVoiceNoteForPreview(id: String, data: Data) {
        voiceNoteCache.removeAll { $0.id == id }
        voiceNoteCache.insert((id, data), at: 0)
    }
    #endif

    /// Asks what a post's files are, and asks again about the ones that did
    /// not answer: a voice message whose one request failed would otherwise
    /// stay "📎 Sent a file" for good, with no player.
    private func lookUpFiles(postID: String, fileIDs: [String], caption: String) {
        let wanted = fileIDs.prefix(10).filter(InboxPhoto.isMattermostID)
        Task { [weak self] in
            var known: [String: MattermostFileInfo] = [:]
            for delay in [0.0, 2, 8, 30] {
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard let self, MessageInbox.shared.messages.contains(where: { $0.id == postID }) else { return }
                let before = known.count
                for id in wanted where known[id] == nil {
                    guard let data = try? await self.authorizedGET("api/v4/files/\(id)/info"),
                          let info = try? JSONDecoder().decode(MattermostFileInfo.self, from: data)
                    else { continue }
                    known[id] = info
                }
                if known.count > before { self.put(wanted.compactMap { known[$0] }, on: postID, caption: caption) }
                if known.count == wanted.count { return }
            }
            logMessages("mattermost: gave up asking about \(wanted.count - known.count) file(s)")
        }
    }

    private func put(_ infos: [MattermostFileInfo], on postID: String, caption: String) {
        let files = InboxFile.mattermost(files: infos)
        guard !files.isEmpty else { return }
        let photo = InboxPhoto.mattermost(files: infos, caption: caption)
        let audio = photo == nil ? InboxAudio.mattermost(files: infos) : nil
        MessageInbox.shared.update(postID) { message in
            message.files = files
            if let photo {
                message.photo = photo
                message.body = Self.cardBody(for: photo)
            } else if let audio {
                let merged = message.audio?.refreshed(from: audio) ?? audio
                message.audio = merged
                message.body = Self.cardBody(for: merged)
            }
        }
    }

    /// The photo itself: the server's preview for the card, the original for
    /// opening. A photo the server made no preview of is fetched whole either
    /// way, which `InboxPhoto.canShowInline` keeps within reason for the card.
    func photoData(_ photo: InboxPhoto, original: Bool) async throws -> Data {
        if let remote = photo.remoteURL { return try await remoteImageData(remote) }
        guard InboxPhoto.isMattermostID(photo.fileID) else {
            throw ClientError(L("Couldn't load the photo"))
        }
        let whole = original || photo.cardShowsOriginal
        let path = "api/v4/files/\(photo.fileID)" + (whole ? "" : "/preview")
        return try await authorizedGET(path, timeout: whole ? 120 : 60,
                                       limit: whole ? Self.maxFileBytes : InboxPhoto.maxInlineBytes)
    }

    /// A picture written into a message. Asked of the server's image route
    /// first — see `InboxPhoto.mattermostImageRoute` — which is its proxy when
    /// the administrator runs one. A server without one answers that route
    /// with a 400 (Mattermost 9.3 on), and the picture then comes from where
    /// it lives, as Mattermost itself loads it there: see
    /// `InboxPhoto.directImageURL`. There is no preview of one: the card,
    /// opening it and copying it all take the same bytes.
    private func remoteImageData(_ raw: String) async throws -> Data {
        guard let base = baseURL ?? Self.normalizedBaseURL(MattermostSettings.serverURL) else {
            throw ClientError(L("No server configured"))
        }
        guard let url = InboxPhoto.mattermostImageRoute(for: raw, base: base) else {
            throw ClientError(L("Couldn't load the photo"))
        }
        let limit = InboxPhoto.maxInlineBytes
        do {
            return try await authorizedGET(url: url, base: base, timeout: 60, limit: limit)
        } catch let error as ClientError where error.status == 400 {
            guard let direct = InboxPhoto.directImageURL(for: raw, base: base) else { throw error }
            if InboxPhoto.sameOrigin(direct, base) {
                return try await authorizedGET(url: direct, base: base, timeout: 60, limit: limit)
            }
            return try await publicGET(direct, timeout: 60, limit: limit)
        }
    }

    /// A GET that carries nothing of the session — no token, and a session of
    /// its own, so not even the server's cookies are within reach — follows
    /// only HTTPS redirects, and stops reading at `limit`: the address came
    /// from a message, not from the person.
    private func publicGET(_ url: URL, timeout: TimeInterval, limit: Int) async throws -> Data {
        let failed = ClientError(L("Couldn't load the photo"))
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        let (bytes, response) = try await publicSession.bytes(for: request, delegate: HTTPSOnly())
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.expectedContentLength <= Int64(limit) else { throw failed }
        var data = Data()
        if http.expectedContentLength > 0 { data.reserveCapacity(Int(http.expectedContentLength)) }
        for try await byte in bytes {
            data.append(byte)
            if data.count > limit { throw failed }
        }
        guard !data.isEmpty else { throw failed }
        return data
    }

    /// Any file on a post, whole — what Copy hands on. The same route as a
    /// photo's original.
    func fileData(_ file: InboxFile) async throws -> Data {
        guard InboxPhoto.isMattermostID(file.fileID) else {
            throw ClientError(L("Couldn't copy the file"))
        }
        return try await authorizedGET("api/v4/files/\(file.fileID)", timeout: 120,
                                       limit: Self.maxFileBytes)
    }

    /// The most fetched for one file. Well above what a server accepts by
    /// default (100 MB), well below what would hurt to hold for a moment.
    private static let maxFileBytes = 200 * 1024 * 1024

    /// A GET with the stored session, logging in again once on a 401 — the
    /// way `sendMessage` does, for the same reason: a month-old session is
    /// not something the person looking at a photo can do anything about.
    private func authorizedGET(_ path: String, timeout: TimeInterval = 20,
                               limit: Int = 1024 * 1024) async throws -> Data {
        guard let base = baseURL ?? Self.normalizedBaseURL(MattermostSettings.serverURL) else {
            throw ClientError(L("No server configured"))
        }
        return try await authorizedGET(url: base.appendingPathComponent(path), base: base,
                                       timeout: timeout, limit: limit)
    }

    /// The same, for an address already made — one with a query, which
    /// `appendingPathComponent` would escape.
    private func authorizedGET(url: URL, base: URL, timeout: TimeInterval,
                               limit: Int) async throws -> Data {
        func attempt(token: String) async throws -> Data {
            guard !token.isEmpty else { throw ClientError(L("Not signed in"), isUnauthorized: true) }
            var request = URLRequest(url: url)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.timeoutInterval = timeout
            let (data, response) = try await session.data(for: request, delegate: TokenStaysOnServer())
            guard let http = response as? HTTPURLResponse else {
                throw ClientError(L("Unexpected response from server"))
            }
            switch http.statusCode {
            case 200:
                guard !data.isEmpty, data.count <= limit else {
                    throw ClientError(L("Couldn't load the photo"))
                }
                return data
            case 401:
                throw ClientError(L("Session expired"), isUnauthorized: true)
            default:
                throw ClientError(L("Server returned \(http.statusCode)"), status: http.statusCode)
            }
        }
        do {
            return try await attempt(token: MattermostTokenStore.shared.sessionToken)
        } catch let error as ClientError where error.isUnauthorized {
            let (token, _) = try await logIn(base: base)
            return try await attempt(token: token)
        }
    }

    /// Which messages are worth the notch, in mm-notify's order.
    ///
    /// The last rule is the one that matters most in daily use: a message in a
    /// channel you did not ask about is not an alert. Without it a busy
    /// workspace would open the notch all day.
    func classify(post: WirePost, data: WireEvent.EventData) -> InboxMessage.Kind? {
        // Never alert on your own messages -- including ones sent from another
        // device, which arrive over this same socket. The self-test marker is
        // the single exception.
        if post.user_id == currentUserID {
            return post.message.contains(Self.selfTestMarker) ? .directMessage : nil
        }

        // Joins, leaves, topic changes.
        if post.type?.hasPrefix("system_") == true { return nil }

        if data.channel_type == "D" || data.channel_type == "G" { return .directMessage }

        if let mentions = data.mentions,
           let me = currentUserID,
           let ids = try? JSONDecoder().decode([String].self, from: Data(mentions.utf8)),
           ids.contains(me) {
            return .mention
        }

        if Self.matchesMonitoredChannel(name: data.channel_name, displayName: data.channel_display_name) {
            return .channel
        }

        return nil
    }

    /// Accepts the internal name or the display name, because the two are easy
    /// to mix up when typing a channel into settings.
    nonisolated static func matchesMonitoredChannel(name: String?, displayName: String?) -> Bool {
        let monitored = MattermostSettings.monitoredChannels
        guard !monitored.isEmpty else { return false }

        let targets = Set(monitored.map {
            $0.lowercased()
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        })

        if let name = name?.lowercased(), targets.contains(name) { return true }
        if let displayName = displayName?.lowercased(), targets.contains(displayName) { return true }
        return false
    }

    /// An attachment-only post carries no text; a blank peek is worse than
    /// saying what happened. A post with neither text nor files is dropped.
    nonisolated static func body(for post: WirePost) -> String? {
        let message = post.message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.isEmpty { return message }

        guard (post.file_ids?.count ?? 0) > 0 else { return nil }
        return L("📎 Sent a file")
    }

    /// `{server}/{team}/pl/{post}`. A DM carries no team id, but the permalink
    /// route resolves the post regardless of which team slug is in the path.
    private func permalink(teamID: String?, postID: String) -> URL? {
        guard let base = baseURL else { return nil }
        let slug = teamID?.nilIfBlank.flatMap { teamNames[$0] } ?? fallbackTeamName
        guard let slug else { return nil }
        return base.appendingPathComponent(slug)
            .appendingPathComponent("pl")
            .appendingPathComponent(postID)
    }

    /// Posts a reply into a channel. Used by the notification card, so the user
    /// can answer without leaving what they were doing.
    ///
    /// A stored session lasts about a month, so it may well be stale by the time
    /// someone replies -- a 401 logs in again and retries once rather than
    /// handing back a failure the user can do nothing about.
    func sendMessage(channelID: String, message: String, attachments: [URL] = []) async throws {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        // Files alone are a reply. Only a genuinely empty one is a no-op --
        // before attachments existed this guard read `text.isEmpty` alone,
        // which would now report success for a screenshot and send nothing.
        guard !text.isEmpty || !attachments.isEmpty else { return }
        guard let base = baseURL ?? Self.normalizedBaseURL(MattermostSettings.serverURL) else {
            throw ClientError(L("No server configured"))
        }

        // Uploading first and posting second is Mattermost's order: the post
        // carries ids, so a failed upload must stop the whole reply rather
        // than quietly sending the text without what it was about.
        func attempt(token: String) async throws {
            let ids = try await uploadAll(base: base, token: token,
                                          channelID: channelID, urls: attachments)
            try await post(base: base, token: token, channelID: channelID,
                           message: text, fileIDs: ids)
        }

        do {
            try await attempt(token: MattermostTokenStore.shared.sessionToken)
        } catch let error as ClientError where error.isUnauthorized {
            let (token, _) = try await logIn(base: base)
            try await attempt(token: token)
        }
    }

    /// Uploads each file and returns the ids the post will carry.
    ///
    /// Sequential on purpose: a reply is a handful of files, and several large
    /// uploads at once on a slow link is how you collect a rate limit the send
    /// path has no backoff for.
    private func uploadAll(base: URL, token: String,
                           channelID: String, urls: [URL]) async throws -> [String] {
        var ids: [String] = []
        for url in urls {
            ids.append(try await upload(base: base, token: token, channelID: channelID, url: url))
        }
        return ids
    }

    /// `POST /api/v4/files` — one file, one id back.
    private func upload(base: URL, token: String, channelID: String, url: URL) async throws -> String {
        guard !token.isEmpty else { throw ClientError(L("Not signed in"), isUnauthorized: true) }

        // Read access may be scoped to the drag that delivered it.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let contents: Data
        do {
            // Mapped, not read: the body below is a copy of the whole of it,
            // and a video does not need to be in memory twice.
            contents = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw ClientError(L("Could not read \(url.lastPathComponent)"))
        }

        var form = MultipartBody()
        form.addField(name: "channel_id", value: channelID)
        form.addFile(name: "files",
                     filename: url.lastPathComponent,
                     mimeType: AttachmentKind.mimeType(forExtension: url.pathExtension),
                     contents: contents)

        var request = URLRequest(url: base.appendingPathComponent("api/v4/files"))
        request.httpMethod = "POST"
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        // A file is not a 20-second request. The session's own timeout is an
        // idle one, but the default would still cut a slow upload short.
        request.timeoutInterval = 120

        let (data, response) = try await session.upload(for: request, from: form.finished())
        guard let http = response as? HTTPURLResponse else {
            throw ClientError(L("Unexpected response from server"))
        }
        switch http.statusCode {
        case 200, 201:
            guard let id = Self.firstFileID(in: data) else {
                throw ClientError(L("Server accepted \(url.lastPathComponent) but returned no file id"))
            }
            return id
        case 401, 403:
            throw ClientError(L("Session expired"), isUnauthorized: true)
        case 413:
            throw ClientError(L("\(url.lastPathComponent) is larger than the server allows"))
        default:
            throw ClientError(L("Server returned \(http.statusCode) for \(url.lastPathComponent)"))
        }
    }

    /// The id out of `{"file_infos":[{"id":…}]}`.
    nonisolated static func firstFileID(in data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let infos = root["file_infos"] as? [[String: Any]],
              let id = infos.first?["id"] as? String,
              !id.isEmpty
        else { return nil }
        return id
    }

    private func post(base: URL, token: String, channelID: String,
                      message: String, fileIDs: [String] = []) async throws {
        guard !token.isEmpty else { throw ClientError(L("Not signed in"), isUnauthorized: true) }

        var request = URLRequest(url: base.appendingPathComponent("api/v4/posts"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        var payload: [String: Any] = [
            "channel_id": channelID,
            "message": message
        ]
        // Omitted rather than sent empty: some server versions reject [].
        if !fileIDs.isEmpty { payload["file_ids"] = fileIDs }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ClientError(L("Unexpected response from server"))
        }
        switch http.statusCode {
        case 200, 201:
            return
        case 401, 403:
            throw ClientError(L("Session expired"), isUnauthorized: true)
        default:
            throw ClientError(L("Server returned \(http.statusCode)"))
        }
    }

    private func loadTeams(base: URL, token: String) async {
        var request = URLRequest(url: base.appendingPathComponent("api/v4/users/me/teams"))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let teams = try? JSONDecoder().decode([WireTeam].self, from: data)
        else { return }

        teamNames = Dictionary(teams.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        fallbackTeamName = teams.first?.name
    }

    /// How large a file this server takes. It is in the settings the server
    /// hands every client that signed in, never in the ones it hands a visitor.
    private func loadMaxFileSize(base: URL, token: String, generation gen: Int) async {
        var components = URLComponents(url: base.appendingPathComponent("api/v4/config/client"),
                                       resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "format", value: "old")]
        guard let url = components?.url else { return }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        guard let (data, response) = try? await session.data(for: request, delegate: TokenStaysOnServer()),
              (response as? HTTPURLResponse)?.statusCode == 200, gen == generation
        else { return }
        maxFileSize = AttachmentLimits.mattermostMaximum(inClientConfig: data)
    }

    // MARK: - URLs

    /// Reduces whatever was pasted to the server root.
    ///
    /// People copy the address bar, which on Mattermost is a web-app route like
    /// `/{team}/channels/{name}`. Keeping that path would aim every API call at
    /// a URL that 404s, with nothing on screen explaining why. A sub-path
    /// install is still honoured -- only the web-app route is cut.
    nonisolated static func normalizedBaseURL(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        let lowered = text.lowercased()
        guard lowered.hasPrefix("http://") || lowered.hasPrefix("https://") else { return nil }
        while text.hasSuffix("/") { text.removeLast() }

        guard var components = URLComponents(string: text),
              components.host?.isEmpty == false,
              components.user == nil, components.password == nil
        else { return nil }

        components.query = nil
        components.fragment = nil

        var parts = components.path.split(separator: "/").map(String.init)
        // The web app's routes are /{team}/channels/…, /{team}/messages/… and
        // /{team}/pl/…, so the team slug goes with the marker.
        if let marker = parts.firstIndex(where: { $0 == "channels" || $0 == "messages" || $0 == "pl" }) {
            parts = Array(parts.prefix(max(0, marker - 1)))
        }
        components.path = parts.isEmpty ? "" : "/" + parts.joined(separator: "/")

        guard let url = components.url else { return nil }
        return url
    }

    private static func websocketURL(from base: URL) -> URL? {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = (base.scheme?.lowercased() == "http") ? "ws" : "wss"
        components.path = base.path + "/api/v4/websocket"
        return components.url
    }

    // MARK: - People (writing to somebody new)

    /// A JSON call with the stored session, logging in again once on a 401,
    /// the way `sendMessage` and `authorizedGET` do.
    private func authorizedJSON(_ method: String, _ path: String, query: [URLQueryItem] = [],
                                body: Any? = nil, limit: Int = 4 * 1024 * 1024) async throws -> Data {
        guard let base = baseURL ?? Self.normalizedBaseURL(MattermostSettings.serverURL) else {
            throw ClientError(L("No server configured"))
        }
        var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else { throw ClientError(L("Unexpected response from server")) }
        let payload = try body.map { try JSONSerialization.data(withJSONObject: $0) }

        func attempt(token: String) async throws -> Data {
            guard !token.isEmpty else { throw ClientError(L("Not signed in"), isUnauthorized: true) }
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.timeoutInterval = 20
            if let payload {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = payload
            }
            let (data, response) = try await session.data(for: request, delegate: TokenStaysOnServer())
            guard let http = response as? HTTPURLResponse else {
                throw ClientError(L("Unexpected response from server"))
            }
            switch http.statusCode {
            case 200, 201:
                guard data.count <= limit else { throw ClientError(L("Unexpected response from server")) }
                return data
            case 401:
                throw ClientError(L("Session expired"), isUnauthorized: true)
            default:
                throw ClientError(L("Server returned \(http.statusCode)"), status: http.statusCode)
            }
        }
        do {
            return try await attempt(token: MattermostTokenStore.shared.sessionToken)
        } catch let error as ClientError where error.isUnauthorized {
            let (token, _) = try await logIn(base: base)
            return try await attempt(token: token)
        }
    }

    /// The signed-in user's id: known once connected, asked for otherwise.
    private func myUserID() async throws -> String {
        if let id = currentUserID, !id.isEmpty { return id }
        let data = try await authorizedJSON("GET", "api/v4/users/me")
        guard let me = try? JSONDecoder().decode(WireUser.self, from: data) else {
            throw ClientError(L("Unexpected response from server"))
        }
        currentUserID = me.id
        return me.id
    }

    private func recipient(_ person: WirePerson, channelID: String? = nil) -> ComposeRecipient {
        ComposeRecipient(source: .mattermost, id: person.id,
                         name: ComposeRules.mattermostDisplayName(first: person.first_name ?? "",
                                                                  last: person.last_name ?? "",
                                                                  nickname: person.nickname ?? "",
                                                                  username: person.username),
                         detail: "@" + person.username,
                         conversationID: channelID,
                         avatarKey: person.id,
                         externalURL: directURL(username: person.username))
    }

    /// The direct conversation with somebody in Mattermost's own app — the
    /// direct card's Open. Nil until the teams are known.
    private func directURL(username: String) -> URL? {
        guard let base = baseURL, let team = fallbackTeamName,
              let link = ComposeRules.mattermostDirectURL(base: base.absoluteString, team: team,
                                                         username: username) else { return nil }
        return URL(string: link)
    }

    /// A large server answers with a long list, hence the room.
    private static let channelListLimit = 16 * 1024 * 1024

    /// Every channel the user is in, direct ones included.
    private func myChannels() async throws -> Data {
        do {
            return try await authorizedJSON("GET", "api/v4/users/me/channels",
                                            query: [URLQueryItem(name: "include_deleted", value: "false")],
                                            limit: Self.channelListLimit)
        } catch let error as ClientError where error.status == 404 {
            // Before 6.1 the list is per team, and any team answers with the
            // direct channels too.
            guard let team = teamNames.keys.sorted().first else { throw error }
            return try await authorizedJSON("GET", "api/v4/users/me/teams/\(team)/channels",
                                            limit: Self.channelListLimit)
        }
    }

    /// The people most recently written with, newest first: the direct
    /// channels that have had a post, each with the person on its other end
    /// (`ComposeRules.mattermostRecents`).
    func recentPeople(limit: Int = ComposeRules.peopleOnFan) async throws -> [ComposeRecipient] {
        let me = try await myUserID()
        let data = try await myChannels()
        let channels = (try? JSONDecoder().decode([WireChannel].self, from: data)) ?? []
        let recent = ComposeRules.mattermostRecents(
            channels: channels.map { .init(id: $0.id, name: $0.name, type: $0.type, lastPostAt: $0.last_post_at ?? 0) },
            me: me, limit: limit)
        guard !recent.isEmpty else { return [] }

        let body = try await authorizedJSON("POST", "api/v4/users/ids", body: recent.map(\.userID))
        let people = (try? JSONDecoder().decode([WirePerson].self, from: body)) ?? []
        let byID = Dictionary(people.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return recent.compactMap { r in
            guard let person = byID[r.userID], (person.delete_at ?? 0) == 0 else { return nil }
            return recipient(person, channelID: r.channelID)
        }
    }

    /// People whose name or handle answers to `term`, as the server ranks
    /// them. Not the signed-in user, not a deactivated account, not a bot.
    func searchPeople(_ term: String) async throws -> [ComposeRecipient] {
        let me = try await myUserID()
        let data = try await authorizedJSON("POST", "api/v4/users/search", body: [
            "term": term,
            "allow_inactive": false,
            "limit": ComposeRules.searchLimit,
        ] as [String: Any])
        let people = (try? JSONDecoder().decode([WirePerson].self, from: data)) ?? []
        return people
            .filter { $0.id != me && ($0.delete_at ?? 0) == 0 && $0.is_bot != true }
            .map { recipient($0) }
    }

    /// The direct channel with somebody, made by the server if there was none
    /// (the same call answers with the one that exists).
    func directChannel(with userID: String) async throws -> String {
        let me = try await myUserID()
        let data = try await authorizedJSON("POST", "api/v4/channels/direct", body: [me, userID])
        guard let channel = try? JSONDecoder().decode(WireChannel.self, from: data), !channel.id.isEmpty else {
            throw ClientError(L("Unexpected response from server"))
        }
        return channel.id
    }

    /// Writes to a person rather than into a conversation: the channel is the
    /// one they already share, or is made now.
    func sendMessage(to recipient: ComposeRecipient, message: String, attachments: [URL] = []) async throws {
        let channel: String
        if let known = recipient.conversationID, !known.isEmpty {
            channel = known
        } else {
            channel = try await directChannel(with: recipient.id)
        }
        try await sendMessage(channelID: channel, message: message, attachments: attachments)
    }

    /// Somebody's profile picture, as the server has it.
    func avatar(of userID: String) async throws -> Data {
        try await authorizedGET("api/v4/users/\(userID)/image", limit: 4 * 1024 * 1024)
    }

    // MARK: - Errors

    struct ClientError: Error, LocalizedError {
        let text: String
        let isUnauthorized: Bool
        /// The server's answer, where it was one other than 200 or 401.
        let status: Int?

        init(_ text: String, isUnauthorized: Bool = false, status: Int? = nil) {
            self.text = text
            self.isUnauthorized = isUnauthorized
            self.status = status
        }

        var errorDescription: String? { text }
    }
}

// MARK: - Wire format

/// A reply to an action, e.g. the authentication challenge. It carries no
/// `event`, which is how it is told apart from a real event.
private struct WireReply: Decodable {
    let event: String?
    let status: String?
    let seq_reply: Int?
    let error: WireError?

    struct WireError: Decodable {
        let message: String?
    }
}

/// A WebSocket event envelope.
struct WireEvent: Decodable {
    let event: String?
    let data: EventData?

    struct EventData: Decodable {
        /// A JSON *string* holding the post -- it has to be decoded a second time.
        let post: String?
        /// Also a JSON string, an array of user ids. Absent when nobody is mentioned.
        let mentions: String?
        let channel_name: String?
        let channel_display_name: String?
        let channel_type: String?
        let sender_name: String?
        /// Empty for DMs and group DMs.
        let team_id: String?
        /// `channel_viewed`: the channel read on another device.
        let channel_id: String?
        /// `multiple_channels_viewed`: the same, several at once, with when.
        let channel_times: [String: Int]?
    }
}

extension WireEvent.EventData {
    /// What the socket would have said beside a post in this channel.
    static func missed(in channel: MattermostMissed.Channel, mentioning id: String?) -> Self {
        Self(post: nil, mentions: id.map { "[\"\($0)\"]" }, channel_name: channel.name,
             channel_display_name: channel.display_name, channel_type: channel.type,
             sender_name: nil, team_id: channel.team_id, channel_id: nil, channel_times: nil)
    }

    func from(_ sender: String?) -> Self {
        Self(post: post, mentions: mentions, channel_name: channel_name,
             channel_display_name: channel_display_name, channel_type: channel_type,
             sender_name: sender ?? sender_name, team_id: team_id, channel_id: channel_id,
             channel_times: channel_times)
    }
}

/// A channel's posts, as `/channels/{id}/posts` lists them. One that does not
/// decode costs itself, not the page.
struct WirePostList: Decodable {
    let posts: [String: WirePost]

    private struct Lenient: Decodable {
        let post: WirePost?
        init(from decoder: Decoder) throws { post = try? WirePost(from: decoder) }
    }
    private enum CodingKeys: String, CodingKey { case posts }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        posts = try (container.decodeIfPresent([String: Lenient].self, forKey: .posts) ?? [:])
            .compactMapValues(\.post)
    }
}

struct WirePost: Decodable {
    let id: String
    let message: String
    let user_id: String
    let channel_id: String?
    /// Milliseconds since the epoch, not seconds.
    let create_at: Int
    /// Zero, or nothing, for a post that is still there.
    let delete_at: Int64?
    /// "" for a user post, "system_*" for joins and leaves.
    let type: String?
    let file_ids: [String]?
    let props: WireProps?
    /// What the server worked out about the post — for us, what its files are.
    let metadata: WireMetadata?

    struct WireProps: Decodable {
        let override_username: String?
    }

    /// Never fails: anything odd in here costs the photo, not the message —
    /// a post that no longer decodes is a notification that never arrives.
    struct WireMetadata: Decodable {
        let files: [MattermostFileInfo]?
        /// The pictures the message links to, by address, as the server
        /// measured them — a GIF's size before a byte of it is here.
        let images: [String: MattermostImageInfo]?
        /// What the server made of the links in it; a bare picture link is an
        /// `image` one.
        let embeds: [MattermostEmbed]?

        private enum CodingKeys: String, CodingKey { case files, images, embeds }

        init(from decoder: Decoder) throws {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            files = try? container?.decodeIfPresent([MattermostFileInfo].self, forKey: .files)
            images = try? container?.decodeIfPresent([String: MattermostImageInfo].self, forKey: .images)
            embeds = try? container?.decodeIfPresent([MattermostEmbed].self, forKey: .embeds)
        }
    }
}

/// Keeps the session token on the server. `/api/v4/image` may answer with a
/// redirect to the picture's own host — a server older than 9.3 without an
/// image proxy does — and the redirect is followed, but the token is not sent
/// along; nothing but http(s) is followed at all.
private final class TokenStaysOnServer: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard let next = request.url, let scheme = next.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        guard !InboxPhoto.sameOrigin(next, task.originalRequest?.url) else { return request }
        var stripped = request
        stripped.setValue(nil, forHTTPHeaderField: "Authorization")
        return stripped
    }
}

/// Follows a redirect only to another HTTPS address: a picture's host may
/// move it, but not down to plain HTTP or to anything else.
private final class HTTPSOnly: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        request.url?.scheme?.lowercased() == "https" ? request : nil
    }
}

private struct WireUser: Decodable {
    let id: String
    let username: String
}

/// A person, as `/users/ids` and `/users/search` describe one.
private struct WirePerson: Decodable {
    let id: String
    let username: String
    let first_name: String?
    let last_name: String?
    let nickname: String?
    /// Zero for an account that is still there.
    let delete_at: Int64?
    let is_bot: Bool?
}

/// A channel, as far as finding the direct ones needs.
private struct WireChannel: Decodable {
    let id: String
    let name: String
    let type: String
    let last_post_at: Int64?
}

private struct WireTeam: Decodable {
    let id: String
    /// The URL slug, not the display name.
    let name: String
}

private extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
