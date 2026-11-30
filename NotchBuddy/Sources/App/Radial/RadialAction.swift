import Foundation

/// What the Notchy slot on the app ring offers.
///
/// Only things Notchy can already do. A slot that offered screenshots or a
/// volume slider would be promising capabilities the app does not have.
///
/// The table alone — ids, English titles, SF Symbols, defaults — so the tests
/// and the Windows twin (`windows/src/core/appRing/actions.ts`) can compare it
/// without AppKit. What each action does lives in `RadialAction+Perform.swift`.
/// The titles stay English: they are the catalogue key, translated where drawn.
enum RadialAction: String, CaseIterable, Identifiable, Codable, Sendable {
    case openIsland, clipboard, timer, playPause, nextTrack, previousTrack
    case muteSounds, settings, agents

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openIsland:    return "Open Notchy"
        case .clipboard:     return "Clipboard"
        case .timer:         return "Focus timer"
        case .playPause:     return "Play / Pause"
        case .nextTrack:     return "Next"
        case .previousTrack: return "Previous"
        case .muteSounds:    return "Sounds"
        case .settings:      return "Settings"
        case .agents:        return "AI Agents"
        }
    }

    var icon: String {
        switch self {
        case .openIsland:    return "capsule.fill"
        case .clipboard:     return "doc.on.clipboard"
        case .timer:         return "timer"
        case .playPause:     return "playpause.fill"
        case .nextTrack:     return "forward.fill"
        case .previousTrack: return "backward.fill"
        case .muteSounds:    return "speaker.wave.2"
        case .settings:      return "gearshape"
        case .agents:        return "sparkles"
        }
    }

    /// What the Notchy slot holds on a first run, and after a migration that
    /// found nothing usable: the six the old wheel shipped with.
    static let defaults: [RadialAction] =
        [.openIsland, .clipboard, .playPause, .nextTrack, .timer, .settings]

    /// The stored list, cleaned: unknown names dropped (an action removed in a
    /// later version must not leave a slot that cannot open), duplicates
    /// dropped, at most `AppRingCatalog.notchyActionsMax`, and the defaults
    /// when nothing usable is left.
    static func sanitized(_ stored: [String]?) -> [RadialAction] {
        var seen = Set<RadialAction>()
        var out: [RadialAction] = []
        for raw in stored ?? [] {
            guard let a = RadialAction(rawValue: raw), !seen.contains(a) else { continue }
            seen.insert(a)
            out.append(a)
            if out.count == AppRingCatalog.notchyActionsMax { break }
        }
        return out.isEmpty ? defaults : out
    }

    /// The table as tab-separated lines, for the parity test.
    static func dumpLines() -> [String] {
        var out = allCases.map { ["action", $0.rawValue, $0.title, $0.icon].joined(separator: "\t") }
        out.append(["defaults", defaults.map(\.rawValue).joined(separator: ",")].joined(separator: "\t"))
        let stored: [[String]?] = [nil, [], ["clipboard", "gone", "clipboard", "timer"], ["nope"],
                                   allCases.map(\.rawValue) + ["openIsland"]]
        for list in stored {
            out.append(["sanitized", list.map { $0.isEmpty ? "-" : $0.joined(separator: ",") } ?? "nil",
                        sanitized(list).map(\.rawValue).joined(separator: ",")].joined(separator: "\t"))
        }
        return out
    }
}
