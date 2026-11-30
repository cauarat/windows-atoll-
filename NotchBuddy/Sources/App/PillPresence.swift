import Foundation

/// Whether a pill's mascot is awake.
///
/// A mascot nobody is using sleeps: Now Playing with nothing playing, a
/// message service that cannot be reached. Before this, an idle mascot and a
/// disconnected one looked the same, and the only way to learn that Mattermost
/// had dropped was to open its list and read the line at the top.
enum PillPresence: String, CaseIterable, Sendable {
    case awake
    /// Nothing for it to do right now.
    case asleep
    /// Its service cannot be reached: asleep, and drawn as disconnected.
    case offline
}

/// A service's connection, as far as its mascot cares.
enum PillLink: String, CaseIterable, Sendable {
    case connected, connecting
    /// Disconnected, failed, or waiting for a QR code: nothing arrives.
    case down
}

/// Who sleeps, and when.
///
/// Pure — Foundation only, compiled alone by `scripts/test-pill-presence.sh` —
/// so the rule is tested without opening the island and the Windows twin
/// (`windows/src/core/pillPresence.ts`) is held to the same answers, row for
/// row, through `tests/fixtures/pill-presence.tsv`.
///
/// It never touches a pill's own state. Hooks, the message inbox,
/// `IslandOwner` and Home all read that; sleeping is only how an *idle* pill
/// is drawn.
enum PillPresenceRules {

    // Pill ids are contract values (`PillCatalog`, `MessageSource`), spelled
    // out again because this file has to compile without either.
    static let music = "integration_music"
    static let notifications = "integration_notifications"
    static let messageServices = ["integration_mattermost", "integration_ato", "integration_whatsapp"]

    /// How long a mascot stays up after its reason to be awake goes away.
    ///
    /// A track change is a moment of nothing playing, and a socket that drops
    /// usually comes back within a second or two. Without the wait, the mascot
    /// would nod off and start awake again at every one of them.
    static let sleepGrace: TimeInterval = 3

    /// How far a disconnected mascot's body goes towards grey.
    static let offlineFade = 0.55
    static let offlineGrey = "#6B7079"

    struct Inputs: Equatable, Sendable {
        var musicPlaying = false
        /// Pill id → its service's connection. A message pill with no entry
        /// has no connection at all.
        var links: [String: PillLink] = [:]
        /// The pills that are switched on.
        var active: Set<String> = []
    }

    /// - Parameter previous: what this rule answered last time for the same
    ///   pill. A service that is reconnecting stays as it was: the clients
    ///   alternate "failed" and "connecting" while they back off, and a mascot
    ///   that woke at every attempt would be telling the user nothing.
    static func presence(of pillID: String, _ inputs: Inputs, previous: PillPresence) -> PillPresence {
        if pillID == music {
            return inputs.musicPlaying ? .awake : .asleep
        }
        if messageServices.contains(pillID) {
            switch inputs.links[pillID] ?? .down {
            case .connected:  return .awake
            case .connecting: return previous == .awake ? .awake : .offline
            case .down:       return .offline
            }
        }
        if pillID == notifications {
            // Everyone's queue: awake while any service that feeds it is.
            let feeding = messageServices.filter { inputs.active.contains($0) }
            if feeding.contains(where: { inputs.links[$0] == .connected }) { return .awake }
            if feeding.contains(where: { inputs.links[$0] == .connecting }) {
                return previous == .awake ? .awake : .asleep
            }
            return .asleep
        }
        // Agent sessions, the timer's, the site's and the water's mascots:
        // their state already says everything.
        return .awake
    }

    /// Whether a mascot is drawn asleep. A pill with something to say — a
    /// message waiting, an error — says it, connected or not.
    static func sleeps(ownIsIdle: Bool, _ presence: PillPresence) -> Bool {
        ownIsIdle && presence != .awake
    }

    /// How long to wait before showing `raw`, given what is on screen now.
    /// Only falling asleep waits; waking, and a sleeper turning out to be
    /// disconnected, show at once.
    static func delay(shown: PillPresence, raw: PillPresence) -> TimeInterval {
        shown == .awake && raw != .awake ? sleepGrace : 0
    }

    /// The body colour a pill's mascot wears: its own, faded towards grey
    /// while it is disconnected. Asleep keeps the colour — closed eyes and
    /// "z"s say that — so the two cannot be mistaken for each other.
    static func bodyHex(_ brand: String, _ presence: PillPresence) -> String {
        guard presence == .offline,
              let from = rgb(brand), let to = rgb(offlineGrey) else { return brand }
        func mix(_ a: Int, _ b: Int) -> Int {
            Int((Double(a) + (Double(b) - Double(a)) * offlineFade).rounded())
        }
        return String(format: "#%02X%02X%02X", mix(from.0, to.0), mix(from.1, to.1), mix(from.2, to.2))
    }

    private static func rgb(_ hex: String) -> (Int, Int, Int)? {
        let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard h.count == 6, let v = Int(h, radix: 16) else { return nil }
        return ((v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF)
    }
}

extension PillPresenceRules {

    /// Every answer worth comparing, one per line, tab-separated, for the
    /// checked-in fixture the TypeScript twin reads.
    ///
    /// A service column is `off` (its pill is switched off), `none` (on, with
    /// no connection at all) or a `PillLink`.
    static func dumpLines() -> [String] {
        var out: [String] = []
        let serviceStates = ["off", "none"] + PillLink.allCases.map(\.rawValue)

        func inputs(music: Bool, _ states: [String]) -> Inputs {
            var i = Inputs(musicPlaying: music)
            for (id, s) in zip(messageServices, states) where s != "off" {
                i.active.insert(id)
                if let link = PillLink(rawValue: s) { i.links[id] = link }
            }
            return i
        }
        func row(_ pill: String, music: Bool, _ states: [String]) {
            let i = inputs(music: music, states)
            for previous in PillPresence.allCases {
                out.append((["presence", pill, music ? "1" : "0"] + states
                    + [previous.rawValue, presence(of: pill, i, previous: previous).rawValue])
                    .joined(separator: "\t"))
            }
        }

        for music in [false, true] { row(self.music, music: music, ["off", "off", "off"]) }
        for (k, service) in messageServices.enumerated() {
            for s in serviceStates {
                var states = ["connected", "connected", "connected"]
                states[k] = s
                row(service, music: false, states)
            }
        }
        for a in serviceStates { for b in serviceStates { for c in serviceStates {
            row(notifications, music: false, [a, b, c])
        } } }
        for other in ["integration_claude", "agent_cursor", "timer", "hydration"] {
            row(other, music: false, ["down", "down", "down"])
        }

        for shown in PillPresence.allCases { for raw in PillPresence.allCases {
            out.append(["delay", shown.rawValue, raw.rawValue,
                        String(format: "%.3f", delay(shown: shown, raw: raw))].joined(separator: "\t"))
        } }
        for idle in [false, true] { for p in PillPresence.allCases {
            out.append(["sleeps", idle ? "1" : "0", p.rawValue,
                        sleeps(ownIsIdle: idle, p) ? "1" : "0"].joined(separator: "\t"))
        } }
        for brand in ["#FA2D48", "#1B6FF3", "#1B2FEB", "#25D366", "#FFFFFF", "#F5F6F8", "8E939C", "nonsense"] {
            for p in PillPresence.allCases {
                out.append(["body", brand, p.rawValue, bodyHex(brand, p)].joined(separator: "\t"))
            }
        }
        return out
    }
}
