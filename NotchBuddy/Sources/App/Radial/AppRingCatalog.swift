import CoreGraphics
import Foundation

/// The app ring's numbers, names and defaults.
///
/// One table, so the Mac, the Windows and Linux twin
/// (`windows/src/core/appRing/catalog.ts`, compared against `--dump`) and the
/// Claude Design canvas ("Notchy — Menu radial") cannot drift. English on
/// purpose, like every parity table: these are keys and numbers, translated
/// only where they are drawn.
///
/// The ring is called "app ring" in code because "ring" alone already means
/// the island's edge ring (`IslandEdgeRingView`). The user still sees the
/// pane by its old name, "Radial menu".
enum AppRingCatalog {

    // MARK: Geometry (points)

    static let iconSize: CGFloat = 48
    static let iconGap: CGFloat = 14
    static let slotPitch: CGFloat = 62
    /// The ring takes the smallest tier that fits, so the slots only move when
    /// the count crosses one: a flick learned yesterday still opens the same app.
    static let tiers: [Int] = [8, 12, 16, 20, 24]
    static let maxSlots = 24
    static let minRadius: CGFloat = 112
    static let bandWidth: CGFloat = 68
    /// How far the pointer has to travel from where it was pressed before a
    /// direction counts.
    static let deadZone: CGFloat = 24
    /// Past the ring's outer edge by this much, a flick cancels instead.
    static let cancelBeyond: CGFloat = 120
    /// In click mode, how far past the ring a hover or a click still counts.
    static let stickyReach: CGFloat = 60
    static let screenMargin: CGFloat = 12
    static let runningDotInset: CGFloat = 29.5
    static let markerInset: CGFloat = 9

    // MARK: Magnification

    static let targetScale: CGFloat = 1.35
    static let waveWidth: Double = 1.1
    static let fanAnchorScale: CGFloat = 1.18

    // MARK: Fans

    static let fanGap: CGFloat = 22
    static let fanItemSize: CGFloat = 44
    static let fanItemGap: CGFloat = 12
    static let fanArcMax = 9

    // MARK: Timing (seconds)

    /// A press released this fast without aiming leaves the ring open for a click.
    static let quickPress: TimeInterval = 0.30
    /// At most one haptic tick this often while aiming (Mac: the trackpad's).
    static let hapticInterval: TimeInterval = 0.05
    /// A second press this soon after the first, still in the dead zone, goes
    /// back to the previous app. Close to the Mac's default double-click time.
    static let doublePress: TimeInterval = 0.45
    static let fanDwell: TimeInterval = 0.25

    // MARK: Motion

    static let openResponse: Double = 0.22
    static let openDamping: Double = 0.82
    static let aimResponse: Double = 0.18
    static let aimDamping: Double = 0.86
    static let openScaleFrom: CGFloat = 0.88
    static let closeDuration: Double = 0.12

    // MARK: The Notchy slot

    static let notchyActionsMin = 1
    static let notchyActionsMax = 9

    // MARK: The Clipboard slot

    /// Every phrase of the Clipboard Manager's Memory is on its fan, after
    /// the button that opens the manager, as many at once as stand round the
    /// ring (`fanCapacity`); the wheel and the arrows bring on the others.
    /// The least left between two of them for both to count as standing.
    static let fanClearance: CGFloat = 4
    /// A phrase on that fan is a pill with its nickname or initials, as wide
    /// as the longest one needs within these bounds.
    static let phrasePillHeight: CGFloat = 30
    static let phrasePillMinWidth: CGFloat = 52
    static let phrasePillMaxWidth: CGFloat = 104
    static let phrasePillPadding: CGFloat = 26

    // MARK: Mascots

    /// The room a mascot has, with nothing drawn behind him, and the dark tile
    /// the Clipboard's symbol stands on. 40, not `iconSize`: an app's icon is
    /// drawn inside its 48 pt with a margin all round, and a tile filling the
    /// 48 stood a size larger than every app beside it.
    static let mascotTile: CGFloat = 40
    static let mascotCorner: CGFloat = 9
    /// How wide the mascot's body is.
    static let mascotBody: CGFloat = 30
    /// The "disconnected" mark, on the corner of his body.
    static let mascotBadge: CGFloat = 14
    static var mascotBadgeOffset: CGFloat { mascotBody / 2 - 2 }

    // MARK: Defaults

    enum Defaults {
        static let enabled = false
        static let middleButton = true
        static let sideButton = AppRingSideButton.off
        static let shortcutEnabled = true
        /// ⌥, as `NSEvent.ModifierFlags.option.rawValue`.
        static let shortcutFlags: UInt = 524_288
        /// Space.
        static let shortcutCode: UInt16 = 49
        static let doublePress = true
        static let trackpad = AppRingTrackpad.both
        static let showDock = true
        static let showOtherApps = true
        static let showDockFolders = true
        static let showTrash = true
        static let showNotchy = true
        static let showClipboard = true
        static let showMascots = true
        static let showWindows = true
        static let browserTabs = true
        static let look = AppRingLook.auto
        static let accent = AppRingAccent.system
        static let haptics = false
    }
}

/// How the ring is drawn.
enum AppRingLook: String, CaseIterable, Codable, Sendable {
    case auto, liquidGlass, glass, outline

    var title: String {
        switch self {
        case .auto:        return "Automatic"
        case .liquidGlass: return "Liquid Glass"
        case .glass:       return "Glass"
        case .outline:     return "Outline"
        }
    }

    /// The look actually drawn. Reduce Transparency and Increase Contrast win
    /// over any choice: a glass ring over a busy window is exactly what those
    /// settings ask not to see. Liquid Glass needs macOS 26; before it, the
    /// frosted glass the Dock had then.
    static func resolve(_ requested: AppRingLook, macOSMajor: Int,
                        reduceTransparency: Bool, increaseContrast: Bool) -> AppRingLook {
        if reduceTransparency || increaseContrast { return .outline }
        switch requested {
        case .auto, .liquidGlass: return macOSMajor >= 26 ? .liquidGlass : .glass
        case .glass, .outline:    return requested
        }
    }
}

/// The colour of the target's glow and the marker that points at it.
enum AppRingAccent: String, CaseIterable, Codable, Sendable {
    case system, blue, purple, pink, orange, green, graphite

    /// Nil follows the Mac's own accent colour.
    var hex: String? {
        switch self {
        case .system:   return nil
        case .blue:     return "#0A84FF"
        case .purple:   return "#BF5AF2"
        case .pink:     return "#FF375F"
        case .orange:   return "#FF9F0A"
        case .green:    return "#30D158"
        case .graphite: return "#8E8E93"
        }
    }

    var title: String {
        switch self {
        case .system:   return "System"
        case .blue:     return "Blue"
        case .purple:   return "Purple"
        case .pink:     return "Pink"
        case .orange:   return "Orange"
        case .green:    return "Green"
        case .graphite: return "Graphite"
        }
    }
}

/// The mouse's side buttons, as the second way in.
enum AppRingSideButton: String, CaseIterable, Codable, Sendable {
    case off, back, forward

    /// CGEvent's button number: 2 is the middle button, 3 and 4 the sides.
    var buttonNumber: Int64? {
        switch self {
        case .off:     return nil
        case .back:    return 3
        case .forward: return 4
        }
    }

    var title: String {
        switch self {
        case .off:     return "Not used"
        case .back:    return "Back button"
        case .forward: return "Forward button"
        }
    }
}

/// Three fingers on a Mac trackpad.
enum AppRingTrackpad: String, CaseIterable, Codable, Sendable {
    case off, click, tap, both

    var clicks: Bool { self == .click || self == .both }
    var taps: Bool { self == .tap || self == .both }

    var title: String {
        switch self {
        case .off:   return "Not used"
        case .click: return "Click with three fingers"
        case .tap:   return "Tap with three fingers"
        case .both:  return "Click or tap with three fingers"
        }
    }
}

/// What opened the ring.
enum AppRingTriggerSource: String, Sendable {
    case middle, side, shortcut, trackpadClick, trackpadTap, button
}

extension AppRingCatalog {

    /// The table as `name<TAB>value` lines, numbers with three decimals, for
    /// the parity test and for reading at a glance.
    static func dumpLines() -> [String] {
        func n(_ v: CGFloat) -> String { String(format: "%.3f", Double(v)) }
        func d(_ v: Double) -> String { String(format: "%.3f", v) }
        var out = [
            "iconSize\t\(n(iconSize))",
            "iconGap\t\(n(iconGap))",
            "slotPitch\t\(n(slotPitch))",
            "tiers\t\(tiers.map(String.init).joined(separator: ","))",
            "maxSlots\t\(maxSlots)",
            "minRadius\t\(n(minRadius))",
            "bandWidth\t\(n(bandWidth))",
            "deadZone\t\(n(deadZone))",
            "cancelBeyond\t\(n(cancelBeyond))",
            "stickyReach\t\(n(stickyReach))",
            "screenMargin\t\(n(screenMargin))",
            "runningDotInset\t\(n(runningDotInset))",
            "markerInset\t\(n(markerInset))",
            "targetScale\t\(n(targetScale))",
            "waveWidth\t\(d(waveWidth))",
            "fanAnchorScale\t\(n(fanAnchorScale))",
            "fanGap\t\(n(fanGap))",
            "fanItemSize\t\(n(fanItemSize))",
            "fanItemGap\t\(n(fanItemGap))",
            "fanArcMax\t\(fanArcMax)",
            "fanClearance\t\(n(fanClearance))",
            "phrasePillHeight\t\(n(phrasePillHeight))",
            "phrasePillMinWidth\t\(n(phrasePillMinWidth))",
            "phrasePillMaxWidth\t\(n(phrasePillMaxWidth))",
            "phrasePillPadding\t\(n(phrasePillPadding))",
            "quickPress\t\(d(quickPress))",
            "doublePress\t\(d(doublePress))",
            "fanDwell\t\(d(fanDwell))",
            "openResponse\t\(d(openResponse))",
            "openDamping\t\(d(openDamping))",
            "aimResponse\t\(d(aimResponse))",
            "aimDamping\t\(d(aimDamping))",
            "openScaleFrom\t\(n(openScaleFrom))",
            "closeDuration\t\(d(closeDuration))",
            "notchyActions\t\(notchyActionsMin)-\(notchyActionsMax)",
            "mascotTile\t\(n(mascotTile))",
            "mascotCorner\t\(n(mascotCorner))",
            "mascotBody\t\(n(mascotBody))",
            "mascotBadge\t\(n(mascotBadge))",
        ]
        out += AppRingLook.allCases.map { "look.\($0.rawValue)\t\($0.title)" }
        out += AppRingAccent.allCases.map { "accent.\($0.rawValue)\t\($0.hex ?? "system")" }
        out += AppRingSideButton.allCases.map { "side.\($0.rawValue)\t\($0.buttonNumber.map(String.init) ?? "-")" }
        out += AppRingTrackpad.allCases.map { "trackpad.\($0.rawValue)\t\($0.title)" }
        return out
    }
}
