import AppKit
import Combine

/// Wires the app ring together: settings → input, input → the ring.
///
/// Off — the ring's switch, or Notchy's master switch — means nothing of the
/// ring runs: no tap, no thread, no hot key, no panel.
@MainActor
final class AppRingCoordinator: ObservableObject {
    static let shared = AppRingCoordinator()

    let trust = AccessibilityTrust()
    /// The shortcut was refused by the system: another app holds it.
    @Published private(set) var shortcutTaken = false

    private var started = false
    private var masterObserver: AnyCancellable?
    private var passThroughPIDs: Set<pid_t> = []

    private init() {}

    /// From launch, once the island exists.
    func start() {
        guard !started else { return }
        started = true
        AppRingData.shared.start()
        masterObserver = AppState.shared.$isEnabled
            .dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.apply() }
            }
        apply()
        #if DEBUG
        AppRingPreview.startIfAsked()
        #endif
    }

    func preferencesChanged() { apply() }

    /// An app launched or quit: the pass-through list names apps, the tap
    /// checks processes.
    func runningAppsChanged() {
        let prefs = AppRingPreferences.shared
        guard started, !prefs.passThrough.isEmpty else { return }
        let pids = AppRingData.shared.pids(for: prefs.passThrough)
        if pids != passThroughPIDs { apply() }
    }

    var isOn: Bool { started && AppRingPreferences.shared.enabled && AppState.shared.isEnabled }

    func apply() {
        guard started else { return }
        let prefs = AppRingPreferences.shared
        let on = isOn
        AppRingController.shared.doublePressEnabled = prefs.doublePress
        if !on { AppRingController.shared.close(animated: false, reason: "turned off") }

        // The shortcut: Carbon when it can take it (⌘ or ⌃ in it), the tap
        // when it cannot (⌥ or ⌥⇧ alone, which macOS 15 never fires).
        let wantsShortcut = on && prefs.shortcutEnabled && prefs.shortcutFlags != 0
        let carbon = wantsShortcut && CloseHotKey.isAllowed(flags: prefs.shortcutFlags)
        let registered = AppRingHotKey.shared.update(enabled: carbon, flags: prefs.shortcutFlags,
                                                     code: prefs.shortcutCode)
        shortcutTaken = carbon && !registered

        var config = AppRingInputConfig()
        if on {
            config.middle = prefs.middleButton
            config.sideButton = prefs.sideButton.buttonNumber
            if wantsShortcut && !carbon {
                config.keyCode = prefs.shortcutCode
                config.keyFlags = AppRingInputConfig.cgFlags(fromNSFlags: prefs.shortcutFlags)
            }
            passThroughPIDs = AppRingData.shared.pids(for: prefs.passThrough)
            config.passThroughPIDs = passThroughPIDs
        }
        AppRingInputTap.shared.apply(config)
        trust.ringWanted = on && !config.isEmpty
        if on { AppRingController.shared.prewarm() }
    }

    /// Everything the tap and the hot key reported since the last turn.
    func drainInput() {
        for event in AppRingInbox.take() {
            switch event {
            case .started:
                trust.tapStarted()
            case .failed:
                trust.tapFailed(currentVersion: Self.version)
            case .reset:
                AppRingController.shared.inputWasReset()
            case .press(let source, let at, let t):
                guard isOn else { continue }
                AppRingController.shared.input(.press(source, at: at, t: t))
            case .release(let source, let at, let t):
                AppRingController.shared.input(.release(source, at: at, t: t))
            }
        }
    }

    /// The menu bar's "Show Ring" and the Settings button: opens in click mode
    /// at the pointer.
    func showFromMenu() {
        guard isOn else { return }
        let at = CGEvent(source: nil)?.location ?? .zero
        AppRingController.shared.input(.press(.button, at: at, t: ProcessInfo.processInfo.systemUptime))
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }
}
