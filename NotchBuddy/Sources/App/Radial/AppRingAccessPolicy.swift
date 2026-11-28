import Foundation

/// When to tell the user the ring has lost Accessibility, and how hard to try
/// getting it back.
///
/// macOS ties the grant to the app's code signature. Before Notchy had a
/// stable one, every update voided it while System Settings still showed the
/// switch on, and the ring sat dead for weeks with nothing to say why. Pure,
/// so the rules are tested rather than remembered.
enum AppRingAccessPolicy {

    enum Trust: Equatable, Sendable {
        case granted
        /// Not trusted: never asked, refused, or forgotten after an update.
        case missing
        /// Trusted, yet the tap still could not be created — the system's
        /// answer lags behind a revoke, or the stored grant names an older
        /// build. Switching Notchy off and on again in System Settings fixes it.
        case stale
    }

    static func trust(isTrusted: Bool, tapFailed: Bool) -> Trust {
        if !isTrusted { return .missing }
        return tapFailed ? .stale : .granted
    }

    /// The notch card: only when the ring is wanted, the permission is not
    /// there, Settings is not already showing the row that says the same, and
    /// not more than once per version of the app.
    static func shouldOfferCard(ringEnabled: Bool, trust: Trust, settingsPaneVisible: Bool,
                                offeredForVersion: String?, currentVersion: String) -> Bool {
        ringEnabled && trust != .granted && !settingsPaneVisible
            && offeredForVersion != currentVersion
    }

    /// After trust comes back, the tap is retried at these delays: the system
    /// can take a moment to let a freshly trusted process create one.
    static let retryDelays: [TimeInterval] = [0, 1, 3]
}
