import AppKit
import ApplicationServices

extension Notification.Name {
    /// The ring is on and Accessibility is gone: the island shows its card.
    static let appRingAccessibilityLost = Notification.Name("notchy.appRingAccessibilityLost")
}

/// Whether the ring has the Accessibility it needs, and the way back when not.
///
/// Checked only when something can act on the answer: when the tap reports,
/// when Notchy becomes active, when the system says the Accessibility list
/// changed, and once a second while the Settings row or the notch card is on
/// screen. Never on a timer of its own while nothing shows it.
@MainActor
final class AccessibilityTrust: ObservableObject {

    @Published private(set) var trust: AppRingAccessPolicy.Trust = .granted
    /// The Radial menu pane is on screen: it already says what the card would.
    var settingsVisible = false
    /// The ring is on and something needs the tap.
    var ringWanted = false {
        didSet { if ringWanted != oldValue { refresh() } }
    }

    private var tapFailed = false
    private var observers: [NSObjectProtocol] = []

    init() {
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.recheck() }
        })
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            // The list changed; the answer takes a moment to follow.
            MainActor.assumeIsolated {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.recheck() }
            }
        })
        refresh()
    }

    var isTrusted: Bool { AXIsProcessTrusted() }

    func tapStarted() {
        tapFailed = false
        refresh()
    }

    func tapFailed(currentVersion: String) {
        tapFailed = true
        refresh()
        offerCardIfNeeded(currentVersion: currentVersion)
    }

    /// Asks again; if trust has just come back, builds the tap again.
    func recheck() {
        let before = trust
        refresh()
        if before != .granted, isTrusted, ringWanted {
            for delay in AppRingAccessPolicy.retryDelays {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    guard !AppRingInputTap.shared.isRunning else { return }
                    AppRingInputTap.shared.restart()
                }
            }
        }
    }

    private func refresh() {
        let next = ringWanted ? AppRingAccessPolicy.trust(isTrusted: isTrusted, tapFailed: tapFailed) : .granted
        if next != trust { trust = next }
    }

    private func offerCardIfNeeded(currentVersion: String) {
        let prefs = AppRingPreferences.shared
        guard AppRingAccessPolicy.shouldOfferCard(ringEnabled: ringWanted, trust: trust,
                                                  settingsPaneVisible: settingsVisible,
                                                  offeredForVersion: prefs.accessCardVersion,
                                                  currentVersion: currentVersion) else { return }
        prefs.accessCardVersion = currentVersion
        NotificationCenter.default.post(name: .appRingAccessibilityLost, object: nil)
    }

    /// The system prompt (shown once per app identity) and the pane, so the
    /// switch is one click away whichever way the prompt goes.
    static func requestAndOpenSettings() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        openSettings()
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
