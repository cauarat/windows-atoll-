import CoreGraphics
import Foundation

/// Which displays Mochi is on, which one is live, and where she sits on each.
///
/// The rules are free functions over plain values — `DisplayInfo`, not
/// `NSScreen` — so they can be tested with no display attached, the same way
/// `IslandScreenGeometry` is. What reads an `NSScreen` lives in
/// `IslandDisplays+Screens.swift`. Everything below the keys is ported value
/// for value to windows/src/core/displays.ts and displays.rs, and checked
/// against the table `--dump` writes.
enum IslandDisplays {

    /// A display reduced to what the rules actually need.
    struct DisplayInfo: Equatable {
        /// The ColorSync UUID. Stable across reconnects and reboots; nil when
        /// macOS will not give one.
        let id: String?
        let frame: CGRect
        /// What the display calls itself.
        var name: String = ""

        init(id: String?, frame: CGRect, name: String = "") {
            self.id = id
            self.frame = frame
            self.name = name
        }
    }

    // MARK: – Telling displays apart

    /// One key per display, stable across reconnects, that tells twins apart.
    ///
    /// The ColorSync UUID is built from vendor, model and serial, so two
    /// identical monitors with no serial number — this Mac has two Samsung
    /// LF24T35 — come back with the same one. Each display gets its UUID and its
    /// place among the displays that share it, counted left to right: `uuid#1`,
    /// `uuid#2`. A display with no UUID falls back to its name.
    ///
    /// Moving the twins around swaps what they remember, which is fine: nobody
    /// can tell them apart either.
    static func keys(for displays: [DisplayInfo]) -> [String] {
        let bases = displays.map { $0.id ?? ($0.name.isEmpty ? "display" : $0.name) }
        return displays.indices.map { i in
            let twins = displays.indices
                .filter { bases[$0] == bases[i] }
                .sorted { a, b in
                    (displays[a].frame.minX, displays[a].frame.minY)
                        < (displays[b].frame.minX, displays[b].frame.minY)
                }
            return "\(bases[i])#\((twins.firstIndex(of: i) ?? 0) + 1)"
        }
    }

    /// Whether a stored entry means this display.
    ///
    /// Exactly, or — for a bare UUID written before displays had keys — every
    /// display with that UUID, which is what ticking "LF24T35" meant then.
    static func matches(entry: String, key: String) -> Bool {
        entry == key || (!entry.contains("#") && key.hasPrefix(entry + "#"))
    }

    /// What Settings calls each display: its name, numbered left to right when
    /// two displays share it.
    static func labels(for displays: [DisplayInfo]) -> [String] {
        let names = displays.map { $0.name.isEmpty ? "Display" : $0.name }
        return displays.indices.map { i in
            let twins = displays.indices
                .filter { names[$0] == names[i] }
                .sorted { a, b in
                    (displays[a].frame.minX, displays[a].frame.minY)
                        < (displays[b].frame.minX, displays[b].frame.minY)
                }
            guard twins.count > 1 else { return names[i] }
            return "\(names[i]) (\((twins.firstIndex(of: i) ?? 0) + 1))"
        }
    }

    // MARK: – Which displays

    /// Where the island may be.
    enum Mode: String, CaseIterable, Sendable {
        /// One island, on the display the pointer is on.
        case cursor
        /// An island on every display; the one under the pointer is live.
        case all
        /// The main display only.
        case main
        /// The displays ticked on the map, an island on each.
        case custom
    }

    /// The mode a preference describes. Before there were modes there was only
    /// the selection: empty meant "follow the pointer everywhere", anything else
    /// meant "these displays".
    static func migratedMode(stored: String?, selection: Set<String>) -> Mode {
        if let s = stored, let m = Mode(rawValue: s) { return m }
        return selection.isEmpty ? .cursor : .custom
    }

    /// The displays the island may be on, as indices; the first display is the
    /// main one.
    ///
    /// A custom choice with none of its displays attached falls back to the main
    /// display. Unplugging the one display somebody picked must not leave Mochi
    /// with nowhere to be, and must not turn into an island on every display
    /// either; the choice is kept for when the display comes back.
    static func allowed(keys: [String], mode: Mode, selection: Set<String>) -> [Int] {
        guard !keys.isEmpty else { return [] }
        switch mode {
        case .cursor, .all:
            return Array(keys.indices)
        case .main:
            return [0]
        case .custom:
            let picked = keys.indices.filter { i in
                selection.contains { matches(entry: $0, key: keys[i]) }
            }
            return picked.isEmpty ? [0] : picked
        }
    }

    /// Whether a point is on a display, the way the pointer is: a pointer
    /// pressed against the top of the screen reads `maxY`, which `CGRect.contains`
    /// would leave out — and the top of the screen is exactly where the notch is.
    static func pointer(_ p: CGPoint, isOn r: CGRect) -> Bool {
        p.x >= r.minX && p.x < r.maxX && p.y > r.minY && p.y <= r.maxY
    }

    /// Where the live island goes, and which displays get a resting one.
    struct Plan: Equatable, Sendable {
        var live: Int?
        var resting: [Int]
    }

    /// The whole of "which island is where", as one function.
    ///
    /// The live island goes to the allowed display under the pointer, except
    /// while it is locked — a card open, or being carried — when moving it would
    /// take it out from under the hand. `main` never follows the pointer.
    /// `all` and `custom` rest an island on every other allowed display.
    static func plan(
        displays: [DisplayInfo], keys: [String], mode: Mode, selection: Set<String>,
        cursor: CGPoint?, liveOn: Int?, liveLocked: Bool,
    ) -> Plan {
        let ok = allowed(keys: keys, mode: mode, selection: selection)
        guard let first = ok.first else { return Plan(live: nil, resting: []) }
        let under = cursor.flatMap { c in ok.first { pointer(c, isOn: displays[$0].frame) } }
        let live: Int
        if liveLocked, let on = liveOn, ok.contains(on) {
            live = on
        } else if let u = under {
            live = u
        } else if let on = liveOn, ok.contains(on) {
            live = on
        } else {
            live = first
        }
        let resting = mode == .all || mode == .custom ? ok.filter { $0 != live } : []
        return Plan(live: live, resting: resting)
    }

    // MARK: – Choosing from the island itself

    /// The attached displays that show a Notchy under the preference, as keys:
    /// what the island's right-click menu ticks. Following the pointer, every
    /// display can have it, so every one is ticked.
    static func shown(keys: [String], mode: Mode, selection: Set<String>) -> Set<String> {
        Set(allowed(keys: keys, mode: mode, selection: selection).map { keys[$0] })
    }

    /// The choice after ticking or unticking `key` in that menu.
    ///
    /// It starts from what is ticked now, so unticking one display out of
    /// "every display" leaves the others. The last display cannot be unticked:
    /// Mochi always has somewhere to be. Every attached display ticked is
    /// "every display". Chosen displays that are not attached are kept.
    static func toggling(
        _ key: String, mode: Mode, selection: Set<String>, keys: [String],
    ) -> (mode: Mode, selection: Set<String>) {
        var ticked = shown(keys: keys, mode: mode, selection: selection)
        if ticked.contains(key) {
            guard ticked.count > 1 else { return (mode, selection) }
            ticked.remove(key)
        } else {
            ticked.insert(key)
        }
        // Remembered displays survive; the attached ones are now exactly `ticked`.
        let next = ticked.union(away(keys: keys, mode: mode, selection: selection))
        return (keys.allSatisfy(ticked.contains) ? .all : .custom, next)
    }

    /// The displays with a Notchy on them while one is carried off `origin`:
    /// where a duplicate cannot be put down, as there is never more than one on
    /// a display. Following the pointer there is only ever the one in the hand,
    /// however many displays it may go to.
    static func occupied(
        keys: [String], mode: Mode, selection: Set<String>, origin: String?,
    ) -> Set<String> {
        let home = Set(keys.filter { $0 == origin })
        return mode == .cursor ? home : shown(keys: keys, mode: mode, selection: selection).union(home)
    }

    /// The choice after a duplicate was put down on `target`: the displays that
    /// had one, and that one. A display that already has one takes no other, so
    /// nothing changes. Every attached display is "every display"; chosen
    /// displays that are not attached are kept.
    static func duplicating(
        onto target: String, origin: String?, mode: Mode, selection: Set<String>, keys: [String],
    ) -> (mode: Mode, selection: Set<String>) {
        let had = occupied(keys: keys, mode: mode, selection: selection, origin: origin)
        guard keys.contains(target), !had.contains(target) else { return (mode, selection) }
        let now = had.union([target])
        let next = now.union(away(keys: keys, mode: mode, selection: selection))
        return (keys.allSatisfy(now.contains) ? .all : .custom, next)
    }

    /// The choice that has a Notchy on `shown` and on no other attached display:
    /// what the walkthrough leaves behind when the user made two in it. "Every
    /// display" already says so; chosen displays that are not attached are kept.
    static func with(
        _ shown: Set<String>, mode: Mode, selection: Set<String>, keys: [String],
    ) -> (mode: Mode, selection: Set<String>) {
        guard mode != .all else { return (mode, selection) }
        return (keys.allSatisfy(shown.contains) ? .all : .custom,
                shown.union(away(keys: keys, mode: mode, selection: selection)))
    }

    /// Chosen displays that are not attached right now.
    private static func away(keys: [String], mode: Mode, selection: Set<String>) -> Set<String> {
        guard mode == .custom else { return [] }
        return selection.filter { entry in !keys.contains { matches(entry: entry, key: $0) } }
    }

    // MARK: – Where on each

    /// A display's own position, or the default one it has never been given.
    static func position(for key: String, positions: [String: String], fallback: String) -> String {
        positions[key] ?? fallback
    }

    /// What the choice of displays becomes once the island has been dropped on
    /// `target`, having been picked up on `origin`.
    ///
    /// The drop wins: a hand that carried the island somewhere wanted it there.
    /// Following the pointer, or on every display, it is already allowed. On the
    /// main display alone, or one chosen display, the choice moves with it.
    /// Among several chosen displays, the one it came from is swapped for the one
    /// it went to. Chosen displays that are not attached are kept.
    static func afterDrop(
        mode: Mode, selection: Set<String>, keys: [String], origin: String?, target: String,
    ) -> (mode: Mode, selection: Set<String>) {
        switch mode {
        case .cursor, .all:
            return (mode, selection)
        case .main:
            if keys.first == target { return (mode, selection) }
            return (.custom, [target])
        case .custom:
            // Bare UUIDs become keys first, so the set is edited display by display.
            var set = Set<String>()
            for entry in selection {
                let hits = keys.filter { matches(entry: entry, key: $0) }
                if hits.isEmpty { set.insert(entry) } else { set.formUnion(hits) }
            }
            let attached = set.filter { keys.contains($0) }
            if attached.contains(target) { return (.custom, set) }
            if attached.count <= 1 {
                set.subtract(attached)
            } else if let o = origin, attached.contains(o) {
                set.remove(o)
            }
            set.insert(target)
            return (.custom, set)
        }
    }
}
