import Foundation

/// What a mascot on the app ring offers when it fans out.
///
/// The table alone — ids, English titles, SF Symbols — like `RadialAction`,
/// so the tests and the Windows twin can compare it without AppKit. What each
/// action does lives in `AppRingMascots+Perform.swift`. The titles stay
/// English: they are the catalogue key, translated where drawn.
enum AppRingMascotAction: String, CaseIterable, Sendable {
    // Now Playing
    case volumeDown, previousTrack, seekBack, playPause, seekForward, nextTrack, volumeUp
    // The message services and the queue over them
    case openInbox, reconnect, showQR, markAllRead
    /// Write to somebody new, picked from a list.
    case newMessage
    /// Write to one of the people most recently written with. There is one
    /// of these per person, and what it is called is that person's name.
    case person

    var title: String {
        switch self {
        case .volumeDown:    return "Volume down"
        case .previousTrack: return "Previous"
        case .seekBack:      return "Skip back"
        case .playPause:     return "Play / Pause"
        case .seekForward:   return "Skip forward"
        case .nextTrack:     return "Next"
        case .volumeUp:      return "Volume up"
        case .openInbox:     return "Open inbox"
        case .reconnect:     return "Reconnect"
        case .showQR:        return "Show QR code"
        case .markAllRead:   return "Mark all as read"
        case .newMessage:    return "New message…"
        // Never drawn: a person's button is called by their name.
        case .person:        return ""
        }
    }

    /// The symbol at rest. Play / Pause and the two skips are drawn from what
    /// is true when the fan opens (`AppRingMascots.seekSymbol`, the player).
    var icon: String {
        switch self {
        case .volumeDown:    return "speaker.minus.fill"
        case .previousTrack: return "backward.fill"
        case .seekBack:      return "gobackward"
        case .playPause:     return "playpause.fill"
        case .seekForward:   return "goforward"
        case .nextTrack:     return "forward.fill"
        case .volumeUp:      return "speaker.plus.fill"
        case .openInbox:     return "tray.full.fill"
        case .reconnect:     return "arrow.clockwise"
        case .showQR:        return "qrcode"
        case .markAllRead:   return "checkmark.circle"
        case .newMessage:    return "square.and.pencil"
        // Under a person's picture or initials, which is what is drawn.
        case .person:        return "person.fill"
        }
    }

    /// Whether the ring stays up after it runs. The player's buttons are
    /// pressed in runs — three steps of volume, two skips back — and a ring
    /// that closed after each would have to be opened again for the next.
    var keepsOpen: Bool {
        switch self {
        case .volumeDown, .previousTrack, .seekBack, .playPause, .seekForward, .nextTrack, .volumeUp:
            return true
        case .openInbox, .reconnect, .showQR, .markAllRead, .newMessage, .person:
            return false
        }
    }
}

/// Which mascots stand on the ring, and what each fans out into.
///
/// Pure, like the rest of the ring's rules. A fan's items never move: one
/// that cannot be used right now greys out in place, because the ring is only
/// quick while the same flick keeps meaning the same thing.
enum AppRingMascots {

    // Pill ids are contract values, spelled out because this file compiles
    // without `PillCatalog`.
    static let music = "integration_music"
    static let whatsapp = "integration_whatsapp"
    static let notifications = "integration_notifications"
    static let claudeCode = "integration_claude"
    static let messageServices = ["integration_mattermost", "integration_ato", "integration_whatsapp"]

    private static let idPrefix = "mascot:"

    /// A mascot's id on the ring: its own namespace, so it can be removed
    /// from the ring like an app without colliding with one.
    static func itemID(_ pillID: String) -> String { idPrefix + pillID }

    static func pillID(ofItem id: String) -> String? {
        id.hasPrefix(idPrefix) ? String(id.dropFirst(idPrefix.count)) : nil
    }

    /// The pills that get a slot: the ones that are switched on, in the
    /// catalogue's order — the order the side tab draws them in. Never Claude
    /// Code, which is a session and not a pill.
    static func slots(catalog: [String], active: Set<String>) -> [String] {
        catalog.filter { $0 != claudeCode && active.contains($0) }
    }

    /// What a fan needs to know about its pill, right now.
    struct Context: Equatable, Sendable {
        var presence = PillPresence.awake
        /// Something is loaded, playing or paused.
        var hasTrack = false
        /// The current output has a volume of its own to set.
        var hasVolume = false
        /// WhatsApp is waiting for its QR code to be scanned.
        var needsQR = false
        /// Messages waiting in the inbox.
        var unread = 0
        /// The service can be written to from here: it knows its people.
        var composes = false
        /// How many recent people are known, as of when the fan opened.
        var people = 0
    }

    struct Entry: Equatable, Sendable {
        let action: AppRingMascotAction
        /// Which of the recent people, for `.person`.
        var index = 0
        var available = true
    }

    /// The most people a fan shows: with "New message…", the inbox and the
    /// reconnect it still fits the arc.
    static let peopleOnFan = 5

    /// A pill's fan, in arc order — the first entry sits counter-clockwise.
    /// Empty for a pill that has none.
    ///
    /// Now Playing is laid out the way the card's transport is, with the
    /// volume at the two ends: on the ring's left, where the mascots stand,
    /// that puts "down" at the bottom and "up" at the top.
    static func fan(_ pillID: String, _ c: Context) -> [Entry] {
        if pillID == music {
            return [
                Entry(action: .volumeDown, available: c.hasVolume),
                Entry(action: .previousTrack, available: c.hasTrack),
                Entry(action: .seekBack, available: c.hasTrack),
                // Always there: with nothing loaded it asks the last player to start.
                Entry(action: .playPause),
                Entry(action: .seekForward, available: c.hasTrack),
                Entry(action: .nextTrack, available: c.hasTrack),
                Entry(action: .volumeUp, available: c.hasVolume),
            ]
        }
        if messageServices.contains(pillID) {
            var out: [Entry] = []
            if c.composes {
                // Writing needs the service: offline, the people are still
                // there to see and cannot be written to.
                let reachable = c.presence != .offline
                out.append(Entry(action: .newMessage, available: reachable))
                for k in 0..<min(max(c.people, 0), peopleOnFan) {
                    out.append(Entry(action: .person, index: k, available: reachable))
                }
            }
            out.append(Entry(action: .openInbox))
            // One slot for "get it connected": the QR code while WhatsApp asks
            // for one, a plain reconnect otherwise.
            out.append(pillID == whatsapp && c.needsQR
                       ? Entry(action: .showQR)
                       : Entry(action: .reconnect, available: c.presence == .offline))
            return out
        }
        if pillID == notifications {
            return [
                Entry(action: .openInbox),
                Entry(action: .markAllRead, available: c.unread > 0),
            ]
        }
        return []
    }

    // MARK: Volume

    /// One press of the Mac's own volume keys: a sixteenth.
    static let volumeSteps = 16

    /// `level` moved by `steps` presses, on the keys' own grid, so a level
    /// left between two notches by a slider lands on a notch and stays on
    /// them — sixteen presses up from silence is exactly full.
    static func volume(_ level: Double, steps: Int) -> Double {
        let notch = (min(max(level, 0), 1) * Double(volumeSteps)).rounded()
        return min(max(notch + Double(steps), 0), Double(volumeSteps)) / Double(volumeSteps)
    }

    // MARK: Skips

    /// The distances SF Symbols has a numbered dial for.
    static let dialSeconds: Set<Int> = [5, 10, 15, 30, 45, 60, 75, 90]

    /// The dial for a skip of `seconds`: numbered when there is one, plain
    /// otherwise — `NowPlayingCardView`'s rule.
    static func seekSymbol(seconds: Int, forward: Bool) -> String {
        let base = forward ? "goforward" : "gobackward"
        return dialSeconds.contains(seconds) ? "\(base).\(seconds)" : base
    }
}

extension AppRingMascots {

    /// The table as tab-separated lines, for the parity test and for reading
    /// at a glance.
    static func dumpLines() -> [String] {
        var out = AppRingMascotAction.allCases.map {
            ["action", $0.rawValue, $0.title, $0.icon, $0.keepsOpen ? "1" : "0"].joined(separator: "\t")
        }
        func line(_ pill: String, _ label: String, _ c: Context) {
            let said = fan(pill, c).map {
                "\($0.action.rawValue)\($0.action == .person ? String($0.index) : "")\($0.available ? "" : "!")"
            }
            out.append(["fan", pill, label, said.isEmpty ? "-" : said.joined(separator: ",")].joined(separator: "\t"))
        }
        line(music, "nothing", Context(presence: .asleep))
        line(music, "volume", Context(presence: .asleep, hasVolume: true))
        line(music, "playing", Context(hasTrack: true, hasVolume: true))
        for service in messageServices {
            line(service, "awake", Context())
            line(service, "offline", Context(presence: .offline))
            line(service, "qr", Context(presence: .offline, needsQR: true))
            line(service, "people", Context(composes: true, people: 3))
            line(service, "people-offline", Context(presence: .offline, composes: true, people: 2))
            line(service, "people-many", Context(composes: true, people: 9))
            line(service, "people-none", Context(composes: true))
        }
        line(notifications, "empty", Context())
        line(notifications, "unread", Context(unread: 3))
        line(claudeCode, "awake", Context())
        line("timer", "awake", Context())

        let catalog = [claudeCode, music] + messageServices + [notifications]
        for active in [[], [music], [notifications, music], messageServices, catalog] {
            let on = slots(catalog: catalog, active: Set(active))
            out.append(["slots", active.isEmpty ? "-" : active.joined(separator: ","),
                        on.isEmpty ? "-" : on.joined(separator: ",")].joined(separator: "\t"))
        }
        for level in [0, 0.03, 0.2, 0.5, 0.97, 1] {
            for steps in [-1, 1] {
                out.append(["volume", String(format: "%.2f", level), String(steps),
                            String(format: "%.4f", volume(level, steps: steps))].joined(separator: "\t"))
            }
        }
        for seconds in [5, 7, 10, 30, 90, 120] {
            out.append(["seek", String(seconds), seekSymbol(seconds: seconds, forward: false),
                        seekSymbol(seconds: seconds, forward: true)].joined(separator: "\t"))
        }
        out.append(["id", itemID(music), pillID(ofItem: itemID(music)) ?? "-", pillID(ofItem: "com.apple.finder") ?? "-"]
            .joined(separator: "\t"))
        return out
    }
}
