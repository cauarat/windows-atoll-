import Combine
import Foundation

/// Keeps `AppState.pillPresence` in step with what each pill is doing: whether
/// anything is playing, whether each message service can be reached.
///
/// Event-driven only. It hears the three clients and the player change state
/// and applies `PillPresenceRules`; the one thing it ever schedules is the
/// few seconds a mascot is given before it falls asleep. Nothing here runs
/// while nothing changes.
@MainActor
final class PillPresenceWatcher {
    static let shared = PillPresenceWatcher()

    private var cancellables = Set<AnyCancellable>()
    private var inputs = PillPresenceRules.Inputs()
    /// The rule's last answer per pill — what is true, as opposed to what is
    /// shown, which lags it by the grace.
    private var raw: [String: PillPresence] = [:]
    /// A mascot on its way to sleep.
    private var falling: [String: DispatchWorkItem] = [:]
    private var started = false

    private static let watched = [PillPresenceRules.music, PillPresenceRules.notifications]
        + PillPresenceRules.messageServices

    private init() {}

    /// A message service's connection, as its mascot hears it: what the phone
    /// link tells a phone that draws the same mascot. Nil for a pill with no
    /// service behind it.
    func link(of pillID: String) -> PillLink? { inputs.links[pillID] }

    func start() {
        guard !started else { return }
        started = true

        let state = AppState.shared
        inputs.active = state.activeIntegrations
        inputs.links[MessageSource.mattermost.pillID] = Self.link(MattermostClient.shared.state)
        inputs.links[MessageSource.ato.pillID] = Self.link(AtoClient.shared.state)
        inputs.links[MessageSource.whatsapp.pillID] = Self.link(WhatsAppWebController.shared.state)

        // `$x` publishes before the property changes, so each sink works from
        // the value it is handed rather than reading the object back.
        state.$activeIntegrations.removeDuplicates().sink { [weak self] active in
            self?.inputs.active = active
            self?.recompute()
        }.store(in: &cancellables)
        MattermostClient.shared.$state.removeDuplicates().sink { [weak self] s in
            self?.inputs.links[MessageSource.mattermost.pillID] = Self.link(s)
            self?.recompute()
        }.store(in: &cancellables)
        AtoClient.shared.$state.removeDuplicates().sink { [weak self] s in
            self?.inputs.links[MessageSource.ato.pillID] = Self.link(s)
            self?.recompute()
        }.store(in: &cancellables)
        WhatsAppWebController.shared.$state.removeDuplicates().sink { [weak self] s in
            self?.inputs.links[MessageSource.whatsapp.pillID] = Self.link(s)
            self?.recompute()
        }.store(in: &cancellables)
        #if !APPSTORE
        inputs.musicPlaying = state.musicPlaying
        state.$musicPlaying.removeDuplicates().sink { [weak self] playing in
            self?.inputs.musicPlaying = playing
            self?.recompute()
        }.store(in: &cancellables)
        #endif

        recompute()

        #if DEBUG
        // `NOTCHY_SEED_PRESENCE=integration_music=asleep,integration_mattermost=offline`
        // pins who sleeps, for looking at the pose without unplugging anything.
        if let seed = ProcessInfo.processInfo.environment["NOTCHY_SEED_PRESENCE"] { pin(seed) }
        #endif
    }

    #if DEBUG
    /// Who sleeps, pinned by hand; what the services really do is still
    /// heard, and shown again once the pin is let go.
    private var pinned = false

    /// `integration_music=asleep,integration_ato=offline` (or `+` between
    /// them) pins those pills; `live`, or nothing, lets go.
    func pin(_ spec: String) {
        var asked: [String: PillPresence] = [:]
        for pair in spec.split(whereSeparator: { $0 == "," || $0 == "+" }) {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2, let p = PillPresence(rawValue: parts[1]) { asked[parts[0]] = p }
        }
        for (_, work) in falling { work.cancel() }
        falling.removeAll()
        pinned = !asked.isEmpty
        if pinned {
            AppState.shared.pillPresence = asked
        } else {
            AppState.shared.pillPresence = raw
        }
    }
    #endif

    private func recompute() {
        for id in Self.watched {
            let next = PillPresenceRules.presence(of: id, inputs, previous: raw[id] ?? .awake)
            raw[id] = next
            #if DEBUG
            if pinned { continue }
            #endif
            show(id, next)
        }
    }

    /// Puts `next` on screen, at once or after the grace.
    private func show(_ id: String, _ next: PillPresence) {
        let state = AppState.shared
        let shown = state.presence(of: id)
        if next == shown {
            falling.removeValue(forKey: id)?.cancel()
            return
        }
        guard PillPresenceRules.delay(shown: shown, raw: next) > 0 else {
            falling.removeValue(forKey: id)?.cancel()
            state.pillPresence[id] = next
            return
        }
        // Already on its way down: the wait is not started over, or a service
        // that keeps retrying would keep its mascot up for ever. What it turns
        // into is read when the wait ends.
        guard falling[id] == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.falling[id] = nil
            let now = self.raw[id] ?? .awake
            if now != AppState.shared.presence(of: id) { AppState.shared.pillPresence[id] = now }
        }
        falling[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + PillPresenceRules.sleepGrace, execute: work)
    }

    private static func link(_ s: MattermostClient.ConnectionState) -> PillLink {
        switch s {
        case .connected:             return .connected
        case .connecting:            return .connecting
        case .disconnected, .failed: return .down
        }
    }

    static func link(_ s: AtoClient.ConnectionState) -> PillLink {
        switch s {
        case .connected:             return .connected
        case .connecting:            return .connecting
        case .disconnected, .failed: return .down
        }
    }

    private static func link(_ s: WhatsAppWebController.ConnectionState) -> PillLink {
        switch s {
        case .connected:                       return .connected
        case .connecting:                      return .connecting
        // Waiting for a QR code is as far from messages as a dropped socket.
        case .disconnected, .needsQR, .failed: return .down
        }
    }
}

extension BotState {
    /// What a mascot shows for its pill's state: asleep only when the pill had
    /// nothing to say. Here rather than beside the enum, which test runners
    /// compile without `PillPresence.swift`.
    func shown(_ presence: PillPresence) -> BotState {
        PillPresenceRules.sleeps(ownIsIdle: self == .idle, presence) ? .sleeping : self
    }
}
