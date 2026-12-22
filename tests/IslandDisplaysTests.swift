import CoreGraphics
import Foundation

/// The display rules, over made-up values: these run on a machine with one
/// screen, or none, and still cover the multi-display cases.
///
/// `--dump` writes the mode cases as a table, checked in as
/// `tests/fixtures/island-displays.tsv`, which the TypeScript and Rust ports
/// read back and must answer the same.
@main
enum IslandDisplaysTests {

    static var failures = 0

    static func check(_ label: String, _ got: Any, _ expected: Any) {
        let g = String(describing: got), e = String(describing: expected)
        if g == e {
            print("  ✓ \(label)")
        } else {
            print("  ✗ \(label)")
            print("    got:      \(g)")
            print("    expected: \(e)")
            failures += 1
        }
    }

    typealias D = IslandDisplays
    typealias Info = D.DisplayInfo

    /// This Mac: a notched laptop, and two identical Samsungs to its right that
    /// macOS gives the same UUID, because they have no serial number.
    static let laptop = Info(id: "builtin", frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                             name: "Built-in Retina Display")
    static let twinA = Info(id: "samsung", frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
                            name: "LF24T35")
    static let twinB = Info(id: "samsung", frame: CGRect(x: 3432, y: 0, width: 1920, height: 1080),
                            name: "LF24T35")
    static let all = [laptop, twinA, twinB]
    static let keys = D.keys(for: all)

    static func names(_ idx: [Int]) -> String { idx.map { keys[$0] }.joined(separator: ",") }
    static func plan(_ mode: D.Mode, _ selection: Set<String>, cursor: CGPoint?,
                     liveOn: Int? = nil, locked: Bool = false) -> String {
        let p = D.plan(displays: all, keys: keys, mode: mode, selection: selection,
                       cursor: cursor, liveOn: liveOn, liveLocked: locked)
        return "\(p.live.map { keys[$0] } ?? "-") | \(names(p.resting))"
    }
    static func sorted(_ s: Set<String>) -> String { s.sorted().joined(separator: ",") }

    static let onLaptop = CGPoint(x: 700, y: 500)
    static let onTwinA = CGPoint(x: 2000, y: 500)
    static let onTwinB = CGPoint(x: 4000, y: 500)

    static func main() {
        if CommandLine.arguments.contains("--dump") { dump(); return }

        print("IslandDisplays — telling displays apart")

        check("a display with its own UUID", keys[0], "builtin#1")
        check("twins are told apart, left to right", "\(keys[1]) \(keys[2])", "samsung#1 samsung#2")
        check("…however the screens are listed",
              D.keys(for: [laptop, twinB, twinA]), ["builtin#1", "samsung#2", "samsung#1"])
        let anonymous = Info(id: nil, frame: CGRect(x: 0, y: 0, width: 800, height: 600), name: "Projector")
        check("no UUID falls back to the name", D.keys(for: [anonymous]), ["Projector#1"])
        check("a bare UUID from an older build means both twins",
              D.matches(entry: "samsung", key: "samsung#2"), true)
        check("…a key means exactly one", D.matches(entry: "samsung#1", key: "samsung#2"), false)
        check("…and a UUID is not a prefix of another", D.matches(entry: "sam", key: "samsung#1"), false)
        check("Settings numbers the twins", D.labels(for: all),
              ["Built-in Retina Display", "LF24T35 (1)", "LF24T35 (2)"])

        print("\nIslandDisplays — the four modes")

        check("before there were modes, nothing selected meant following the pointer",
              D.migratedMode(stored: nil, selection: []), D.Mode.cursor)
        check("…and a selection meant those displays",
              D.migratedMode(stored: nil, selection: ["samsung"]), D.Mode.custom)
        check("a stored mode wins", D.migratedMode(stored: "all", selection: ["samsung"]), D.Mode.all)
        check("a mode from a newer build falls back",
              D.migratedMode(stored: "everywhere", selection: []), D.Mode.cursor)

        check("following the pointer: on its display, nothing resting",
              plan(.cursor, [], cursor: onTwinB), "samsung#2 | ")
        check("…the pointer between displays keeps it where it was",
              plan(.cursor, [], cursor: CGPoint(x: -500, y: -500), liveOn: 1), "samsung#1 | ")
        check("…an open card is not taken out from under the hand",
              plan(.cursor, [], cursor: onTwinB, liveOn: 0, locked: true), "builtin#1 | ")
        check("every display: live under the pointer, resting on the others",
              plan(.all, [], cursor: onTwinA), "samsung#1 | builtin#1,samsung#2")
        check("the main display: it never follows the pointer",
              plan(.main, [], cursor: onTwinB, liveOn: 0), "builtin#1 | ")
        check("…even when it was somewhere else",
              plan(.main, [], cursor: onTwinB, liveOn: 2), "builtin#1 | ")
        check("custom, one twin: only that one",
              plan(.custom, ["samsung#2"], cursor: onLaptop), "samsung#2 | ")
        check("custom, two displays: live on the pointer's, resting on the other",
              plan(.custom, ["builtin#1", "samsung#2"], cursor: onTwinB), "samsung#2 | builtin#1")
        check("…the pointer on a display not chosen leaves it where it was",
              plan(.custom, ["builtin#1", "samsung#2"], cursor: onTwinA, liveOn: 0),
              "builtin#1 | samsung#2")
        check("a bare UUID still means both twins",
              plan(.custom, ["samsung"], cursor: onLaptop, liveOn: 1), "samsung#1 | samsung#2")
        check("custom with nothing attached falls back to the main display",
              plan(.custom, ["a-display-that-went-away#1"], cursor: onTwinA), "builtin#1 | ")
        check("no displays at all is nothing, not a crash",
              D.plan(displays: [], keys: [], mode: .all, selection: [], cursor: .zero,
                     liveOn: nil, liveLocked: false), D.Plan(live: nil, resting: []))
        // The pointer pressed against the top of the screen — where the notch
        // is — reads the display's maxY, which CGRect.contains leaves out.
        check("the very top row of a screen is on it",
              D.pointer(CGPoint(x: 700, y: 982), isOn: laptop.frame), true)
        check("…and the bottom row of the one above is not",
              D.pointer(CGPoint(x: 700, y: 0), isOn: laptop.frame), false)

        print("\nIslandDisplays — where on each")

        check("a display with a position of its own",
              D.position(for: "samsung#2", positions: ["samsung#2": "right:0.4"], fallback: "top-centre"),
              "right:0.4")
        check("…its twin keeps the default",
              D.position(for: "samsung#1", positions: ["samsung#2": "right:0.4"], fallback: "top-centre"),
              "top-centre")

        print("\nIslandDisplays — dropped on another display")

        func drop(_ mode: D.Mode, _ selection: Set<String>, from: String?, to: String) -> String {
            let r = D.afterDrop(mode: mode, selection: selection, keys: keys, origin: from, target: to)
            return "\(r.mode.rawValue) \(sorted(r.selection))"
        }
        check("following the pointer, nothing to change",
              drop(.cursor, [], from: "builtin#1", to: "samsung#1"), "cursor ")
        check("every display, nothing to change", drop(.all, [], from: "builtin#1", to: "samsung#1"), "all ")
        check("the main display, dropped on it", drop(.main, [], from: "builtin#1", to: "builtin#1"), "main ")
        check("the main display, dropped elsewhere: that display, chosen",
              drop(.main, [], from: "builtin#1", to: "samsung#2"), "custom samsung#2")
        check("one chosen display: the choice moves with it",
              drop(.custom, ["builtin#1"], from: "builtin#1", to: "samsung#1"), "custom samsung#1")
        check("several: the one it came from is swapped",
              drop(.custom, ["builtin#1", "samsung#1"], from: "builtin#1", to: "samsung#2"),
              "custom samsung#1,samsung#2")
        check("dropped on one already chosen, nothing to change",
              drop(.custom, ["builtin#1", "samsung#1"], from: "builtin#1", to: "samsung#1"),
              "custom builtin#1,samsung#1")
        check("a bare UUID is split into its twins before it is edited",
              drop(.custom, ["samsung"], from: "samsung#1", to: "builtin#1"),
              "custom builtin#1,samsung#2")
        check("a chosen display that is not attached is remembered",
              drop(.custom, ["builtin#1", "gone#1"], from: "builtin#1", to: "samsung#1"),
              "custom gone#1,samsung#1")

        print("\nIslandDisplays — ticked and unticked on the island itself")

        func tick(_ key: String, _ mode: D.Mode, _ selection: Set<String>, on attached: [String]? = nil) -> String {
            let r = D.toggling(key, mode: mode, selection: selection, keys: attached ?? keys)
            return "\(r.mode.rawValue) \(sorted(r.selection))"
        }
        check("one display out of every display leaves the others",
              tick("samsung#1", .all, []), "custom builtin#1,samsung#2")
        check("…and out of following the pointer, which could be on any of them",
              tick("samsung#1", .cursor, []), "custom builtin#1,samsung#2")
        check("one more", tick("samsung#1", .main, []), "custom builtin#1,samsung#1")
        check("the last one missing is every display",
              tick("samsung#1", .custom, ["builtin#1", "samsung#2"]), "all builtin#1,samsung#1,samsung#2")
        check("the last one there cannot go", tick("samsung#1", .custom, ["samsung#1"]), "custom samsung#1")
        check("…even beside a chosen display that is not attached",
              tick("samsung#1", .custom, ["samsung#1", "gone#1"]), "custom gone#1,samsung#1")
        check("a chosen display that is not attached is remembered",
              tick("samsung#1", .custom, ["builtin#1", "gone#1"]), "custom builtin#1,gone#1,samsung#1")
        check("one display alone is always on it", tick("builtin#1", .cursor, [], on: ["builtin#1"]), "cursor ")

        print("\nIslandDisplays — duplicated onto another display")

        func occupied(_ mode: D.Mode, _ selection: Set<String>, from: String?) -> String {
            sorted(D.occupied(keys: keys, mode: mode, selection: selection, origin: from))
        }
        check("following the pointer, only the one it was picked up on has one",
              occupied(.cursor, [], from: "samsung#1"), "samsung#1")
        check("on every display, there is nowhere to put another",
              occupied(.all, [], from: "builtin#1"), "builtin#1,samsung#1,samsung#2")
        check("among chosen ones, those", occupied(.custom, ["builtin#1", "samsung#2"], from: "samsung#2"),
              "builtin#1,samsung#2")

        func duplicate(_ mode: D.Mode, _ selection: Set<String>, from: String?, to: String) -> String {
            let r = D.duplicating(onto: to, origin: from, mode: mode, selection: selection, keys: keys)
            return "\(r.mode.rawValue) \(sorted(r.selection))"
        }
        check("following the pointer: the one it left and the one it went to",
              duplicate(.cursor, [], from: "builtin#1", to: "samsung#1"), "custom builtin#1,samsung#1")
        check("the main display: it and the other",
              duplicate(.main, [], from: "builtin#1", to: "samsung#2"), "custom builtin#1,samsung#2")
        check("onto the last display without one: every display",
              duplicate(.custom, ["builtin#1", "samsung#2"], from: "builtin#1", to: "samsung#1"),
              "all builtin#1,samsung#1,samsung#2")
        check("never two on one display",
              duplicate(.custom, ["builtin#1", "samsung#2"], from: "builtin#1", to: "samsung#2"),
              "custom builtin#1,samsung#2")
        check("…nor on the one it left", duplicate(.cursor, [], from: "builtin#1", to: "builtin#1"), "cursor ")
        check("a chosen display that is not attached is remembered",
              duplicate(.custom, ["builtin#1", "gone#1"], from: "builtin#1", to: "samsung#1"),
              "custom builtin#1,gone#1,samsung#1")

        print("")
        if failures == 0 {
            print("All island display tests passed.")
        } else {
            print("\(failures) failure(s).")
            exit(1)
        }
    }

    // MARK: – The table the other two ports read

    /// `display` rows give the frames and keys; the other rows give the
    /// question and Swift's answer. Lists are comma-separated, "-" is none.
    static func dump() {
        for (i, d) in all.enumerated() {
            print(["display", keys[i], "\(d.frame.minX)", "\(d.frame.minY)",
                   "\(d.frame.width)", "\(d.frame.height)"].joined(separator: "\t"))
        }
        let cursors: [(String, CGPoint?)] = [
            ("laptop", onLaptop), ("twinA", onTwinA), ("twinB", onTwinB),
            ("nowhere", CGPoint(x: -500, y: -500)), ("none", nil),
            ("top-of-laptop", CGPoint(x: 700, y: 982)),
        ]
        let selections: [Set<String>] = [
            [], ["builtin#1"], ["samsung#2"], ["samsung"], ["builtin#1", "samsung#2"], ["gone#1"],
        ]
        for mode in D.Mode.allCases {
            for sel in selections {
                for (cName, c) in cursors {
                    for liveOn in [nil, 0, 2] as [Int?] {
                        for locked in [false, true] {
                            let p = D.plan(displays: all, keys: keys, mode: mode, selection: sel,
                                           cursor: c, liveOn: liveOn, liveLocked: locked)
                            print(["plan", mode.rawValue, sel.isEmpty ? "-" : sorted(sel), cName,
                                   liveOn.map(String.init) ?? "-", locked ? "1" : "0",
                                   p.live.map(String.init) ?? "-",
                                   p.resting.isEmpty ? "-" : p.resting.map(String.init).joined(separator: ",")]
                                .joined(separator: "\t"))
                        }
                    }
                }
            }
        }
        let moves: [(String?, String)] = [
            ("builtin#1", "samsung#1"), ("builtin#1", "builtin#1"), ("samsung#1", "samsung#2"), (nil, "samsung#2"),
        ]
        for mode in D.Mode.allCases {
            for sel in selections {
                for (from, to) in moves {
                    let r = D.afterDrop(mode: mode, selection: sel, keys: keys, origin: from, target: to)
                    print(["drop", mode.rawValue, sel.isEmpty ? "-" : sorted(sel), from ?? "-", to,
                           r.mode.rawValue, r.selection.isEmpty ? "-" : sorted(r.selection)]
                        .joined(separator: "\t"))
                }
            }
        }
        // What the island itself changes: a tick on its menu or its mini-map,
        // and a duplicate put down.
        for mode in D.Mode.allCases {
            for sel in selections {
                for key in keys {
                    let r = D.toggling(key, mode: mode, selection: sel, keys: keys)
                    print(["toggle", mode.rawValue, sel.isEmpty ? "-" : sorted(sel), key,
                           r.mode.rawValue, r.selection.isEmpty ? "-" : sorted(r.selection)]
                        .joined(separator: "\t"))
                }
                for (from, to) in moves {
                    let r = D.duplicating(onto: to, origin: from, mode: mode, selection: sel, keys: keys)
                    let had = D.occupied(keys: keys, mode: mode, selection: sel, origin: from)
                    print(["duplicate", mode.rawValue, sel.isEmpty ? "-" : sorted(sel), from ?? "-", to,
                           had.isEmpty ? "-" : sorted(had),
                           r.mode.rawValue, r.selection.isEmpty ? "-" : sorted(r.selection)]
                        .joined(separator: "\t"))
                }
            }
        }
    }
}
