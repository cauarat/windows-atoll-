// The app ring's rules: its numbers, where each slot sits, what is on it in
// which order, what a gesture means, which button events it swallows, the
// keyboard, and when to say Accessibility is gone.
//
// Everything here is pure — no panel, no tap, no permission — which is the
// point: these are the rules muscle memory depends on, and the Windows twin is
// held to the same answers through tests/fixtures/app-ring/.
//
// Run with scripts/test-app-ring.sh. `--dump catalog|geometry|actions|mascots|windows` prints
// the tables the parity test compares.

import CoreGraphics
import Foundation

@main
enum AppRingTests {

    nonisolated(unsafe) static var failures = 0

    static func check(_ condition: Bool, _ what: String) {
        print("  \(condition ? "\u{2713}" : "\u{2717}") \(what)")
        if !condition { failures += 1 }
    }

    static func close(_ a: CGFloat, _ b: CGFloat, _ eps: CGFloat = 0.01) -> Bool { abs(a - b) <= eps }

    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--dump"), i + 1 < args.count {
            switch args[i + 1] {
            case "catalog": AppRingCatalog.dumpLines().forEach { print($0) }
            case "geometry": AppRingGeometry.dumpLines().forEach { print($0) }
            case "mascots": AppRingMascots.dumpLines().forEach { print($0) }
            case "actions": RadialAction.dumpLines().forEach { print($0) }
            case "windows": AppRingWindows.dumpLines().forEach { print($0) }
            default: print("unknown table \(args[i + 1])"); exit(2)
            }
            return
        }
        // `--fill items` prints tests/fixtures/app-ring/items.json again with
        // every 'expect' as these rules answer it today.
        if let i = args.firstIndex(of: "--fill"), i + 1 < args.count, args[i + 1] == "items" {
            fillItems()
            return
        }

        catalog()
        geometry()
        dockPlist()
        items()
        itemsFixture()
        gestures()
        gate()
        navigator()
        navigatorFixture()
        access()
        actions()
        mascots()
        windows()

        print("")
        if failures > 0 {
            print("\(failures) check(s) failed")
            exit(1)
        }
        print("All app ring checks passed")
    }

    // MARK: - Catalog

    static func catalog() {
        print("\nCatalog")
        check(AppRingCatalog.slotPitch == AppRingCatalog.iconSize + AppRingCatalog.iconGap, "the pitch is an icon and its gap")
        check(AppRingCatalog.tiers.last == AppRingCatalog.maxSlots, "the largest tier is the most slots there are")
        check(AppRingLook.resolve(.auto, macOSMajor: 26, reduceTransparency: false, increaseContrast: false) == .liquidGlass,
              "automatic is Liquid Glass on macOS 26")
        check(AppRingLook.resolve(.auto, macOSMajor: 15, reduceTransparency: false, increaseContrast: false) == .glass,
              "automatic is Glass before macOS 26")
        check(AppRingLook.resolve(.liquidGlass, macOSMajor: 15, reduceTransparency: false, increaseContrast: false) == .glass,
              "Liquid Glass falls back to Glass where it does not exist")
        check(AppRingLook.resolve(.glass, macOSMajor: 27, reduceTransparency: true, increaseContrast: false) == .outline,
              "Reduce Transparency forces Outline")
        check(AppRingLook.resolve(.liquidGlass, macOSMajor: 27, reduceTransparency: false, increaseContrast: true) == .outline,
              "Increase Contrast forces Outline")
        check(AppRingSideButton.back.buttonNumber == 3 && AppRingSideButton.forward.buttonNumber == 4
              && AppRingSideButton.off.buttonNumber == nil, "side buttons are CGEvent buttons 3 and 4")
        check(AppRingTrackpad.both.clicks && AppRingTrackpad.both.taps && !AppRingTrackpad.click.taps
              && !AppRingTrackpad.tap.clicks && !AppRingTrackpad.off.clicks, "trackpad modes say what they listen for")
        check(AppRingCatalog.Defaults.shortcutCode == 49 && AppRingCatalog.Defaults.shortcutFlags == 1 << 19,
              "the default shortcut is ⌥Space")
    }

    // MARK: - Geometry

    static func geometry() {
        print("\nGeometry")
        check(AppRingGeometry.tier(for: 1) == 8 && AppRingGeometry.tier(for: 8) == 8, "up to 8 items take 8 slots")
        check(AppRingGeometry.tier(for: 9) == 12 && AppRingGeometry.tier(for: 15) == 16
              && AppRingGeometry.tier(for: 24) == 24, "the smallest tier that fits")
        check(AppRingGeometry.tier(for: 40) == 24, "never more than 24")
        let g8 = AppRingGeometry(slotCount: 6)
        check(g8.radius == AppRingCatalog.minRadius, "a small ring keeps the minimum radius")
        let g = AppRingGeometry(slotCount: 15)
        check(g.tier == 16 && close(g.radius, 157.887), "16 slots: radius 16 × 62 ÷ 2π")
        check(close(g.inner, g.radius - 34) && close(g.outer, g.radius + 34), "the band is 68 pt wide")
        check(close(AppRingGeometry(slotCount: 24).radius, 236.83), "24 slots: radius 236.8")

        let up = g.center(ofSlot: 0)
        check(close(up.dx, 0) && close(up.dy, -g.radius), "slot 0 is at 12 o'clock")
        let right = g.center(ofSlot: 4)
        check(close(right.dx, g.radius) && close(right.dy, 0), "a quarter of the way round is 3 o'clock")
        let grown = g.center(ofSlot: 0, scale: 1.35)
        check(close(grown.dy, -(g.radius + 0.35 * 24)), "a magnified icon grows outward, like the Dock's")

        check(abs(AppRingGeometry.angle(of: CGVector(dx: 0, dy: -1))) < 1e-9, "up is angle 0")
        check(abs(AppRingGeometry.angle(of: CGVector(dx: 1, dy: 0)) - .pi / 2) < 1e-9, "right is a quarter turn")
        check(abs(AppRingGeometry.angle(of: CGVector(dx: 0, dy: 1)) - .pi) < 1e-9, "down is half a turn")
        check(abs(AppRingGeometry.angle(of: CGVector(dx: -1, dy: 0)) - 1.5 * .pi) < 1e-9, "left is three quarters")

        var occupied = [Bool](repeating: true, count: 16)
        check(g.aim(CGVector(dx: 20, dy: 0), occupied: occupied) == nil, "inside the dead zone nothing is aimed at")
        check(g.aim(CGVector(dx: 40, dy: 0), occupied: occupied) == 4, "a short flick right aims at 3 o'clock")
        check(g.aim(CGVector(dx: 40, dy: 4), occupied: occupied) == 4, "near enough is the same slot")
        occupied[12] = false
        check(g.aim(CGVector(dx: -60, dy: 0), occupied: occupied) == 11, "an empty slot passes to its neighbour (ties go to the lower)")
        check(g.aim(CGVector(dx: -60, dy: -4), occupied: occupied) == 13, "…and to the nearer one when there is one")
        check(g.hover(CGVector(dx: 0, dy: -(g.outer + 59)), occupied: occupied) == 0, "click mode reaches a little past the ring")
        check(g.hover(CGVector(dx: 0, dy: -(g.outer + 61)), occupied: occupied) == nil, "…and no further")
        check(g.isBeyondCancel(CGVector(dx: g.outer + 121, dy: 0)) && !g.isBeyondCancel(CGVector(dx: g.outer + 119, dy: 0)),
              "cancel starts 120 pt past the ring")

        check(close(g.scale(ofSlot: 7, target: 7), 1.35), "the target is 1.35×")
        check(close(g.scale(ofSlot: 6, target: 7), 1.153, 0.002) && close(g.scale(ofSlot: 8, target: 7), 1.153, 0.002),
              "its neighbours are about 1.15×")
        check(close(g.scale(ofSlot: 5, target: 7), 1.013, 0.002), "two away, about 1.01×")
        check(g.scale(ofSlot: 0, target: 7) < 1.0001 && g.scale(ofSlot: 3, target: nil) == 1, "far away, and with no target, 1×")
        check(close(g.scale(ofSlot: 15, target: 0), g.scale(ofSlot: 1, target: 0)), "the wave wraps round 12 o'clock")

        if let sep = g.separatorAngle(endCount: 3) {
            check(abs(sep - 12.5 * g.step) < 1e-9, "the separator sits half a slot before the end group")
        } else { check(false, "the separator exists") }
        check(g.separatorAngle(endCount: 0) == nil, "no end group, no separator")

        let item = CGSize(width: 44, height: 44)
        let one = g.fanArc(anchor: 0, count: 1, item: item)
        check(one.count == 1 && close(one[0].dx, 0) && close(one[0].dy, -(g.outer + 22 + 22)), "a fan of one sits right past its anchor")
        let seven = g.fanArc(anchor: .pi / 2, count: 7, item: item)
        check(close(seven[3].dx, g.outer + 44) && close(seven[3].dy, 0), "a fan is centred on its anchor")
        check(g.fanHover(CGVector(dx: seven[5].dx, dy: seven[5].dy), anchor: .pi / 2, count: 7, item: item) == 5,
              "the fan item under the pointer is found by angle")
        check(g.fanHover(CGVector(dx: 10, dy: 0), anchor: .pi / 2, count: 7, item: item) == nil, "inside the ring is not the fan")

        // The Clipboard's fan takes every phrase there is room for.
        var least = Int.max, hit = true
        for tier in AppRingCatalog.tiers {
            let ring = AppRingGeometry(slotCount: tier)
            for slot in 0..<tier {
                for width in stride(from: CGFloat(52), through: 104, by: 13) {
                    let anchor = ring.angle(ofSlot: slot)
                    let all = [item] + Array(repeating: CGSize(width: width, height: 30), count: 40)
                    let fits = ring.fanCapacity(anchor: anchor, sizes: all)
                    least = min(least, fits - 1)
                    let run = Array(all.prefix(fits))
                    for (k, v) in ring.fanSpots(anchor: anchor, sizes: run).enumerated()
                    where ring.fanHover(v, anchor: anchor, sizes: run) != k { hit = false }
                }
            }
        }
        check(least >= 14, "fourteen phrases at least stand round any ring at once (\(least))")
        check(hit, "each of them is the one its own middle points at")
        check(g.fanCapacity(anchor: 0, sizes: [item, item]) == 2, "a short fan stands whole")
        check(AppRingGeometry(slotCount: 8).fanArcCapacity(item: item) >= 16, "round buttons go all the way round too")

        let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let corner = AppRingGeometry.clamp(center: CGPoint(x: 5, y: 5), outer: g.outer, in: frame)
        check(close(corner.x, g.outer + 12) && close(corner.y, g.outer + 12), "near a corner it shifts just enough")
        let middle = AppRingGeometry.clamp(center: CGPoint(x: 700, y: 400), outer: g.outer, in: frame)
        check(middle == CGPoint(x: 700, y: 400), "in the open it stays on the pointer")

        // Placed with room for a fan: from a ring pushed into a corner, the
        // fan of any slot, its focused item grown, is still on the screen.
        let placed = AppRingGeometry.clamp(center: CGPoint(x: 5, y: 5), outer: g.placementRadius, in: frame)
        let half = AppRingCatalog.fanItemSize * AppRingCatalog.fanAnchorScale / 2
        var onScreen = true
        for slot in 0..<g.tier {
            // Seven is the widest fan there is: Now Playing's.
            for v in g.fanArc(anchor: g.angle(ofSlot: slot), count: 7, item: item) {
                let c = CGPoint(x: placed.x + v.dx, y: placed.y + v.dy)
                // Only the sides the ring was pushed away from are at stake.
                if c.x - half < frame.minX || c.y - half < frame.minY { onScreen = false }
            }
        }
        check(onScreen, "a ring pushed into a corner still fans out on the screen")
        check(g.placementRadius > g.outer && g.placementRadius < g.reach, "it asks for a fan's depth, no more than the panel draws")
        let tiny = AppRingGeometry.clamp(center: CGPoint(x: 5, y: 5), outer: g.outer, in: CGRect(x: 0, y: 0, width: 300, height: 300))
        check(tiny == CGPoint(x: 150, y: 150), "a screen too small for it gets it centred")
        check(AppRingGeometry.flipped(CGPoint(x: 10, y: 100), primaryHeight: 900) == CGPoint(x: 10, y: 800), "top-left to bottom-left")
    }

    // MARK: - The Dock's plist

    static func dockPlist() {
        print("\nDock plist")
        guard let data = FileManager.default.contents(atPath: "tests/fixtures/app-ring/dock.json"),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            check(false, "tests/fixtures/app-ring/dock.json loads")
            return
        }
        let parsed = AppRingDockPlist.parse(apps: obj["persistent-apps"], others: obj["persistent-others"])
        check(parsed.apps.count == 3, "three apps; the spacer, the website and the text file are skipped")
        check(parsed.apps.first == DockApp(bundleID: "com.apple.Safari", path: "/Applications/Safari.app", label: "Safari"),
              "an app keeps its bundle id, path and label")
        check(parsed.apps.count > 1 && parsed.apps[1].path == "/Applications/Code Editor.app" && parsed.apps[1].label == "Code Editor",
              "a missing label falls back to the file name, decoded")
        check(parsed.apps.count > 2 && parsed.apps[2].path == "/System/Applications/Utilities/Terminal.app"
              && parsed.apps[2].bundleID == nil, "a POSIX path is read as one")
        check(parsed.folders == [DockFolder(path: "/Users/someone/Downloads", label: "Downloads"),
                                 DockFolder(path: "/Users/someone/Projetos Novos", label: "Projetos Novos")],
              "folders, in Dock order, website skipped")
        let empty = AppRingDockPlist.parse(apps: nil, others: "not a list")
        check(empty.apps.isEmpty && empty.folders.isEmpty, "nothing readable gives an empty Dock, not a crash")
    }

    // MARK: - What is on the ring

    static func items() {
        print("\nComposition")
        let dock = [DockApp(bundleID: "com.apple.Safari", path: "/Applications/Safari.app", label: "Safari"),
                    DockApp(bundleID: "com.apple.finder", path: "/System/Library/CoreServices/Finder.app", label: "Finder"),
                    DockApp(bundleID: "com.apple.mail", path: "/System/Applications/Mail.app", label: "Mail")]
        let folders = [DockFolder(path: "/Users/someone/Downloads", label: "Downloads")]
        let running = [RunningAppInfo(bundleID: "com.apple.mail", path: nil, title: "Mail", isActive: true),
                       RunningAppInfo(bundleID: "com.example.Design", path: nil, title: "Design"),
                       RunningAppInfo(bundleID: "com.example.Video", path: nil, title: "Video", isHidden: true)]
        let pins = [AppRingPin(id: "com.example.Sheets", path: nil, title: "Sheets"),
                    AppRingPin(id: "com.apple.Safari", path: nil, title: "Safari")]
        let c = AppRingItems.compose(dock: dock, folders: folders, running: running, pins: pins,
                                     hidden: [], options: .init())
        let ids = c.slots.map { $0?.id ?? "-" }
        check(c.tier == 12, "9 items take 12 slots")
        check(ids.first == "com.apple.finder", "Finder is at 12 o'clock")
        check(Array(ids[1...3]) == ["com.apple.Safari", "com.apple.mail", "com.example.Sheets"],
              "then the Dock's apps in Dock order, then the pins, nothing twice")
        check(Array(ids[4...5]) == ["com.example.Design", "com.example.Video"], "then the open apps the Dock does not keep")
        check(Array(ids[8...11]) == ["folder:/Users/someone/Downloads", "clipboard", "notchy", "trash"],
              "folders, the Clipboard, Notchy and Trash anchored at the end, Trash last")
        check(c.slots[9]?.kind == .clipboard && c.slots[9]?.group == .end, "the Clipboard is a slot of its own kind")
        check(ids[6...7].allSatisfy { $0 == "-" }, "the free slots sit between the two")
        check(c.endCount == 4, "the end group is counted for the separator")
        let mail = c.slots[2]
        check(mail?.isRunning == true && mail?.isFrontmost == true, "a Dock app knows it is running and in front")
        check(c.slots[1]?.isRunning == false, "a Dock app that is not running says so")
        check(c.slots[5]?.isHidden == true, "a hidden app says so")

        let more = running + [RunningAppInfo(bundleID: "com.example.Late", path: nil, title: "Late")]
        let c2 = AppRingItems.compose(dock: dock, folders: folders, running: more, pins: pins, hidden: [], options: .init())
        check(c2.tier == c.tier && Array(c2.slots[0...5]) == Array(c.slots[0...5]) && Array(c2.slots[9...11]) == Array(c.slots[9...11]),
              "an app opening moves nothing else")
        check(c2.slots[6]?.id == "com.example.Late", "it takes the next free slot")

        let hidden = AppRingItems.compose(dock: dock, folders: folders, running: running, pins: pins,
                                          hidden: ["com.apple.Safari", "folder:/Users/someone/Downloads", "com.apple.finder"],
                                          options: .init())
        check(hidden.slots.first??.id == "com.apple.finder", "Finder cannot be hidden")
        check(hidden.slot(ofID: "com.apple.Safari") == nil && hidden.slot(ofID: "folder:/Users/someone/Downloads") == nil,
              "what the user removed stays off")

        var off = AppRingItems.Options()
        off.showDock = false; off.showOtherApps = false; off.showDockFolders = false
        off.showTrash = false; off.showNotchy = false; off.showClipboard = false
        let bare = AppRingItems.compose(dock: dock, folders: folders, running: running, pins: pins, hidden: [], options: off)
        check(bare.items.map(\.id) == ["com.apple.finder", "com.example.Sheets", "com.apple.Safari"],
              "every group can be switched off; Finder and the user's pins stay")

        let many = (0..<40).map { RunningAppInfo(bundleID: "com.example.app\($0)", path: nil, title: "App \($0)") }
        let full = AppRingItems.compose(dock: dock, folders: folders, running: many, pins: [], hidden: [], options: .init())
        check(full.tier == 24 && full.items.count == 24, "too many fill all 24 slots")
        check(full.slots[19]?.kind == .more && full.slots[19]?.count == full.overflow.count, "the last free slot is \"+n\"")
        check(full.items.count - 1 + full.overflow.count == 1 + 2 + 40 + 4, "nothing is lost: on the ring or behind \"+n\"")
        check(full.slots[23]?.id == "trash", "Trash keeps its place")
    }

    // MARK: - Compositions shared with the Windows and Linux ring

    static let itemsPath = "tests/fixtures/app-ring/items.json"

    static func strings(_ a: Any?) -> [String] { (a as? [Any] ?? []).compactMap { $0 as? String } }

    /// One scenario's inputs, composed.
    static func compose(_ s: [String: Any]) -> AppRingComposition {
        func rows(_ key: String) -> [[String: Any]] { s[key] as? [[String: Any]] ?? [] }
        let dock = rows("dock").map {
            DockApp(bundleID: $0["bundleID"] as? String, path: $0["path"] as? String ?? "", label: $0["label"] as? String ?? "")
        }
        let folders = rows("folders").map {
            DockFolder(path: $0["path"] as? String ?? "", label: $0["label"] as? String ?? "")
        }
        var running = rows("running").map {
            RunningAppInfo(bundleID: $0["bundleID"] as? String ?? "", path: $0["path"] as? String,
                           title: $0["title"] as? String ?? "",
                           isActive: $0["active"] as? Bool ?? false, isHidden: $0["hidden"] as? Bool ?? false)
        }
        for k in 0..<((s["manyRunning"] as? NSNumber)?.intValue ?? 0) {
            running.append(RunningAppInfo(bundleID: "com.example.app\(k)", path: nil, title: "App \(k)"))
        }
        let pins = rows("pins").map {
            AppRingPin(id: $0["id"] as? String ?? "", path: nil, title: $0["title"] as? String ?? "")
        }
        let mascots = rows("mascots").map {
            AppRingMascot(pillID: $0["pillID"] as? String ?? "", title: $0["title"] as? String ?? "")
        }
        var options = AppRingItems.Options()
        if let o = s["options"] as? [String: Any] {
            func flag(_ key: String, _ d: Bool) -> Bool { o[key] as? Bool ?? d }
            options.showDock = flag("showDock", true)
            options.showOtherApps = flag("showOtherApps", true)
            options.showDockFolders = flag("showDockFolders", true)
            options.showTrash = flag("showTrash", true)
            options.showNotchy = flag("showNotchy", true)
            options.showClipboard = flag("showClipboard", true)
            options.showMascots = flag("showMascots", true)
        }
        return AppRingItems.compose(dock: dock, folders: folders, running: running, pins: pins,
                                    hidden: Set(strings(s["hidden"])), options: options, mascots: mascots)
    }

    /// What a composition is, as the fixture writes it down.
    static func expectation(_ c: AppRingComposition) -> [String: Any] {
        var e: [String: Any] = [
            "tier": c.tier,
            "endCount": c.endCount,
            "slots": c.slots.map { $0?.id ?? "-" },
            "overflow": c.overflow.map(\.id),
            "running": c.items.filter(\.isRunning).map(\.id),
            "frontmost": c.items.filter(\.isFrontmost).map(\.id),
            "hiddenApps": c.items.filter(\.isHidden).map(\.id),
            "titles": c.items.map(\.title),
        ]
        if let more = c.items.first(where: { $0.kind == .more }) { e["more"] = more.count }
        return e
    }

    static func loadItems() -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: itemsPath) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    static func fillItems() {
        guard var file = loadItems(), var scenarios = file["scenarios"] as? [[String: Any]] else {
            print("cannot read \(itemsPath)")
            exit(2)
        }
        for k in scenarios.indices { scenarios[k]["expect"] = expectation(compose(scenarios[k])) }
        file["scenarios"] = scenarios
        let data = try! JSONSerialization.data(withJSONObject: file,
                                               options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        print(String(decoding: data, as: UTF8.self))
    }

    static func itemsFixture() {
        print("\nCompositions (tests/fixtures/app-ring/items.json)")
        guard let file = loadItems(), let scenarios = file["scenarios"] as? [[String: Any]] else {
            check(false, "\(itemsPath) loads")
            return
        }
        check(scenarios.count >= 8, "it holds the compositions the Windows and Linux ring answers to")
        for s in scenarios {
            let name = s["name"] as? String ?? "?"
            let got = expectation(compose(s)) as NSDictionary
            let want = (s["expect"] as? [String: Any] ?? [:]) as NSDictionary
            check(got == want, name + (got == want ? "" : " — the fixture is stale: bash scripts/test-app-ring.sh --fill items"))
        }
    }

    // MARK: - Gestures

    static func gestures() {
        print("\nGestures (tests/fixtures/app-ring/gesture.json)")
        guard let data = FileManager.default.contents(atPath: "tests/fixtures/app-ring/gesture.json"),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let outer = (obj["outer"] as? NSNumber).map({ CGFloat($0.doubleValue) }),
              let scenarios = obj["scenarios"] as? [[String: Any]] else {
            check(false, "tests/fixtures/app-ring/gesture.json loads")
            return
        }
        for s in scenarios {
            let name = s["name"] as? String ?? "?"
            var m = AppRingTriggerMachine()
            if let dp = s["doublePress"] as? Bool { m.doublePressEnabled = dp }
            var ok = true
            var why = ""
            for (k, step) in (s["steps"] as? [[String: Any]] ?? []).enumerated() {
                guard let input = parseInput(step["in"] as? [Any] ?? []) else { ok = false; why = "step \(k): bad input"; break }
                let got = m.step(input)
                let want = (step["out"] as? [[Any]] ?? []).compactMap(parseOutput)
                if !same(got, want) { ok = false; why = "step \(k): got \(got), want \(want)"; break }
                if let p = step["place"] as? [NSNumber], p.count == 2 {
                    m.placed(center: CGPoint(x: p[0].doubleValue, y: p[1].doubleValue), outer: outer)
                }
            }
            check(ok, name + (ok ? "" : " — " + why))
        }
    }

    static func num(_ a: Any?) -> CGFloat { CGFloat((a as? NSNumber)?.doubleValue ?? .nan) }

    static func parseInput(_ a: [Any]) -> AppRingInput? {
        guard let kind = a.first as? String else { return nil }
        switch kind {
        case "press", "release":
            guard a.count == 5, let src = AppRingTriggerSource(rawValue: a[1] as? String ?? "") else { return nil }
            let p = CGPoint(x: num(a[2]), y: num(a[3]))
            let t = TimeInterval(num(a[4]))
            return kind == "press" ? .press(src, at: p, t: t) : .release(src, at: p, t: t)
        case "move": return a.count == 3 ? .move(to: CGPoint(x: num(a[1]), y: num(a[2]))) : nil
        case "click": return a.count == 3 ? .click(at: CGPoint(x: num(a[1]), y: num(a[2]))) : nil
        case "escape": return .escape
        default: return nil
        }
    }

    static func parseOutput(_ a: [Any]) -> AppRingOutput? {
        guard let kind = a.first as? String else { return nil }
        switch kind {
        case "open": return .open(at: CGPoint(x: num(a[1]), y: num(a[2])), sticky: a[3] as? Bool ?? false)
        case "aim": return a.count > 1 && !(a[1] is NSNull) ? .aim(CGVector(dx: num(a[1]), dy: num(a[2]))) : .aim(nil)
        case "becomeSticky": return .becomeSticky
        case "commit": return .commit(CGVector(dx: num(a[1]), dy: num(a[2])))
        case "close": return .close
        case "previousApp": return .previousApp
        default: return nil
        }
    }

    static func same(_ a: [AppRingOutput], _ b: [AppRingOutput]) -> Bool {
        guard a.count == b.count else { return false }
        for (x, y) in zip(a, b) {
            switch (x, y) {
            case (.aim(let p?), .aim(let q?)), (.commit(let p), .commit(let q)):
                if !close(p.dx, q.dx) || !close(p.dy, q.dy) { return false }
            default:
                if x != y { return false }
            }
        }
        return true
    }

    // MARK: - The button gate

    static func gate() {
        print("\nButton gate")
        var g = AppRingButtonGate()
        check(g.triggerDown(2, ringOpen: false, passThrough: false) == .swallow(report: true), "a middle press opens the ring and is swallowed")
        check(g.dragged(2) == .swallow(report: true), "its drags are the ring's")
        check(g.up(2) == .swallow(report: true), "so is its release")
        check(g.up(2) == .pass, "a release nobody saw pressed passes")
        check(g.triggerDown(2, ringOpen: false, passThrough: true) == .pass, "in a pass-through app the press goes to the app")
        check(g.dragged(2) == .pass, "with its drags")
        check(g.up(2) == .pass, "and its release")
        check(g.triggerDown(2, ringOpen: true, passThrough: true) == .swallow(report: true), "with the ring open, the ring takes it anyway")
        check(g.triggerDown(2, ringOpen: true, passThrough: false) == .swallow(report: false), "a repeat of a held key is swallowed quietly")
        check(g.owns(2), "the gate knows what it holds")
        g.reset()
        check(!g.owns(2) && g.up(2) == .pass, "after a reset nothing stays swallowed")
    }

    // MARK: - The keyboard

    static func navigator() {
        print("\nKeyboard")
        let titles: [String?] = ["Finder", "Safari", "Câmera", nil, "Calendário", "Notchy", "Trash", nil]
        let fans: (Int) -> Int? = { $0 == 5 ? 6 : nil }
        var n = AppRingNavigator()
        check(n.handle(.right, titles: titles, fanCount: fans) == .focus(slot: 0), "→ from nothing starts at Finder")
        check(n.handle(.left, titles: titles, fanCount: fans) == .focus(slot: 6), "← goes round, skipping empty slots")
        n = AppRingNavigator()
        check(n.handle(.left, titles: titles, fanCount: fans) == .focus(slot: 6), "← from nothing starts left of Finder")
        check(n.handle(.left, titles: titles, fanCount: fans) == .focus(slot: 5), "← again")
        check(n.handle(.up, titles: titles, fanCount: fans) == .openFan(slot: 5), "↑ on the Notchy slot opens its fan")
        check(n.handle(.right, titles: titles, fanCount: fans) == .focusFan(index: 1), "→ walks the fan")
        check(n.handle(.enter, titles: titles, fanCount: fans) == .commitFan(slot: 5, index: 1), "Return runs the fan item")
        check(n.handle(.escape, titles: titles, fanCount: fans) == .closeFan, "Esc leaves the fan first")
        check(n.handle(.escape, titles: titles, fanCount: fans) == .close, "then closes the ring")

        n = AppRingNavigator()
        check(n.handle(.text("c"), titles: titles, fanCount: fans) == .focus(slot: 2), "typing jumps to the first match, accents ignored")
        check(n.handle(.text("al"), titles: titles, fanCount: fans) == .focus(slot: 4), "more letters narrow it")
        check(n.handle(.backspace, titles: titles, fanCount: fans) == .focus(slot: 2), "backspace widens it again")
        check(n.handle(.tab, titles: titles, fanCount: fans) == .focus(slot: 4), "Tab goes to the next match")
        check(n.handle(.escape, titles: titles, fanCount: fans) == .focus(slot: 4), "Esc clears what was typed first")
        check(n.filter.isEmpty, "…and the filter is gone")
        check(n.handle(.enter, titles: titles, fanCount: fans) == .commit(slot: 4), "Return runs what has focus")
        check(n.handle(.text("zz"), titles: titles, fanCount: fans) == .focus(slot: nil), "no match, no focus")
        check(AppRingNavigator.matches("Visual Studio Code", "co"), "the start of any word counts")
        check(!AppRingNavigator.matches("Calendário", "end"), "the middle of a word does not")
    }

    static func navigatorFixture() {
        print("\nKeyboard (tests/fixtures/app-ring/navigator.json)")
        guard let data = FileManager.default.contents(atPath: "tests/fixtures/app-ring/navigator.json"),
              let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let scenarios = file["scenarios"] as? [[String: Any]] else {
            check(false, "tests/fixtures/app-ring/navigator.json loads")
            return
        }
        func key(_ v: Any?) -> AppRingNavigator.Key? {
            if let pair = v as? [Any], pair.count == 2, let text = pair[1] as? String { return .text(text) }
            switch v as? String {
            case "left": return .left
            case "right": return .right
            case "up": return .up
            case "down": return .down
            case "enter": return .enter
            case "escape": return .escape
            case "tab": return .tab
            case "backspace": return .backspace
            default: return nil
            }
        }
        func int(_ v: Any?) -> Int? { v is NSNull ? nil : (v as? NSNumber)?.intValue }
        func effect(_ a: [Any]) -> AppRingNavigator.Effect? {
            switch a.first as? String {
            case "none": return AppRingNavigator.Effect.none
            case "focus": return .focus(slot: a.count > 1 ? int(a[1]) : nil)
            case "openFan": return int(a[1]).map { .openFan(slot: $0) }
            case "focusFan": return int(a[1]).map { .focusFan(index: $0) }
            case "closeFan": return .closeFan
            case "commit": return int(a[1]).map { .commit(slot: $0) }
            case "commitFan": return .commitFan(slot: int(a[1]) ?? -1, index: int(a[2]) ?? -1)
            case "close": return .close
            default: return nil
            }
        }
        for s in scenarios {
            let name = s["name"] as? String ?? "?"
            let titles: [String?] = (s["titles"] as? [Any] ?? []).map { $0 as? String }
            let fans = s["fans"] as? [String: Any] ?? [:]
            let fanCount: (Int) -> Int? = { (fans[String($0)] as? NSNumber)?.intValue }
            var n = AppRingNavigator()
            var ok = true
            var why = ""
            for (k, step) in (s["steps"] as? [[String: Any]] ?? []).enumerated() {
                if let p = step["pointer"] {
                    n.pointerFocused(int(p))
                    continue
                }
                guard let pressed = key(step["key"]), let want = effect(step["effect"] as? [Any] ?? []) else {
                    ok = false; why = "step \(k): unreadable"; break
                }
                let got = n.handle(pressed, titles: titles, fanCount: fanCount)
                if got != want { ok = false; why = "step \(k): got \(got), want \(want)"; break }
                if let filter = step["filter"] as? String, n.filter != filter {
                    ok = false; why = "step \(k): typed \"\(n.filter)\", want \"\(filter)\""; break
                }
            }
            check(ok, name + (ok ? "" : " — " + why))
        }
        for row in file["matches"] as? [[Any]] ?? [] {
            guard row.count == 3, let title = row[0] as? String, let typed = row[1] as? String,
                  let want = row[2] as? Bool else { check(false, "a readable 'matches' row"); continue }
            check(AppRingNavigator.matches(title, typed) == want,
                  "\"\(typed)\" \(want ? "finds" : "does not find") \"\(title)\"")
        }
    }

    // MARK: - Accessibility

    static func access() {
        print("\nAccessibility")
        check(AppRingAccessPolicy.trust(isTrusted: true, tapFailed: false) == .granted, "trusted and running is granted")
        check(AppRingAccessPolicy.trust(isTrusted: false, tapFailed: true) == .missing, "not trusted is missing")
        check(AppRingAccessPolicy.trust(isTrusted: true, tapFailed: true) == .stale, "trusted but refused is a stale grant")
        check(AppRingAccessPolicy.shouldOfferCard(ringEnabled: true, trust: .missing, settingsPaneVisible: false,
                                                  offeredForVersion: nil, currentVersion: "34"), "offered when the ring is on and the grant gone")
        check(!AppRingAccessPolicy.shouldOfferCard(ringEnabled: true, trust: .missing, settingsPaneVisible: false,
                                                   offeredForVersion: "34", currentVersion: "34"), "once per version")
        check(AppRingAccessPolicy.shouldOfferCard(ringEnabled: true, trust: .stale, settingsPaneVisible: false,
                                                  offeredForVersion: "33", currentVersion: "34"), "and again after an update")
        check(!AppRingAccessPolicy.shouldOfferCard(ringEnabled: false, trust: .missing, settingsPaneVisible: false,
                                                   offeredForVersion: nil, currentVersion: "34"), "never for somebody who did not turn the ring on")
        check(!AppRingAccessPolicy.shouldOfferCard(ringEnabled: true, trust: .missing, settingsPaneVisible: true,
                                                   offeredForVersion: nil, currentVersion: "34"), "not while Settings already shows it")
        check(!AppRingAccessPolicy.shouldOfferCard(ringEnabled: true, trust: .granted, settingsPaneVisible: false,
                                                   offeredForVersion: nil, currentVersion: "34"), "not when all is well")
    }

    // MARK: - The Notchy slot

    static func actions() {
        print("\nNotchy slot")
        check(RadialAction.sanitized(nil) == RadialAction.defaults, "nothing stored gives the defaults")
        check(RadialAction.sanitized(["clipboard", "gone", "clipboard", "timer"]) == [.clipboard, .timer],
              "unknown and repeated names are dropped")
        check(RadialAction.sanitized(["nope"]) == RadialAction.defaults, "nothing usable gives the defaults")
        let all = RadialAction.allCases.map(\.rawValue) + ["openIsland"]
        check(RadialAction.sanitized(all).count == AppRingCatalog.notchyActionsMax, "at most nine")
        check(Set(RadialAction.allCases.map(\.title)).count == RadialAction.allCases.count, "every action has its own title")
    }

    // MARK: - Mascots

    static func mascots() {
        print("\nMascots on the ring")
        let music = AppRingMascots.music
        let mattermost = "integration_mattermost"
        let ato = "integration_ato"
        let catalog = [AppRingMascots.claudeCode, music, mattermost, ato, AppRingMascots.whatsapp, AppRingMascots.notifications]

        check(AppRingMascots.slots(catalog: catalog, active: [ato, music, mattermost]) == [music, mattermost, ato],
              "the pills that are on, in the catalogue's order")
        check(AppRingMascots.slots(catalog: catalog, active: Set(catalog)).contains(AppRingMascots.claudeCode) == false,
              "never Claude Code: it is a session, not a pill")
        check(AppRingMascots.slots(catalog: catalog, active: []).isEmpty, "nothing on, nothing on the ring")
        check(AppRingMascots.pillID(ofItem: AppRingMascots.itemID(music)) == music
              && AppRingMascots.pillID(ofItem: "com.apple.finder") == nil && AppRingMascots.pillID(ofItem: "notchy") == nil,
              "a mascot's ring id is its own and reads back")

        // Where they stand.
        let dock = [DockApp(bundleID: "com.apple.Safari", path: "/Applications/Safari.app", label: "Safari")]
        let folders = [DockFolder(path: "/Users/someone/Downloads", label: "Downloads")]
        let three = [AppRingMascot(pillID: music, title: "Now Playing"),
                     AppRingMascot(pillID: mattermost, title: "Mattermost"),
                     AppRingMascot(pillID: ato, title: "Ato")]
        let plain = AppRingItems.compose(dock: dock, folders: folders, running: [], pins: [], hidden: [], options: .init())
        let c = AppRingItems.compose(dock: dock, folders: folders, running: [], pins: [], hidden: [],
                                     options: .init(), mascots: three)
        let ids = c.slots.map { $0?.id ?? "-" }
        let n = c.tier
        check(ids[n - 1] == "trash" && ids[n - 2] == "notchy", "Trash and Notchy keep their slots")
        check(ids[n - 3] == "clipboard", "the Clipboard stands next to Notchy")
        check(Array(ids[(n - 6)...(n - 4)]) == ["mascot:" + ato, "mascot:" + mattermost, "mascot:" + music],
              "the first mascot stands next to the Clipboard, the rest walk away from it")
        check(ids[n - 7] == "folder:/Users/someone/Downloads", "the Dock's folders come after the mascots")
        check(c.slots[n - 4]?.kind == .mascot && c.slots[n - 4]?.title == "Now Playing" && c.slots[n - 4]?.group == .end,
              "a mascot is its own kind, named for its pill, in the end group")
        check(c.endCount == plain.endCount + 3, "the separator counts them")
        check(Array(c.slots[0...1]) == Array(plain.slots[0...1]), "nothing clockwise of 12 o'clock moves")

        let fewer = AppRingItems.compose(dock: dock, folders: folders, running: [], pins: [],
                                         hidden: ["mascot:" + mattermost], options: .init(), mascots: three)
        check(fewer.slot(ofID: "mascot:" + mattermost) == nil && fewer.slot(ofID: "mascot:" + music) != nil,
              "a mascot removed from the ring stays off, the others stay on")
        var off = AppRingItems.Options()
        off.showMascots = false
        let none = AppRingItems.compose(dock: dock, folders: folders, running: [], pins: [], hidden: [],
                                        options: off, mascots: three)
        check(none == plain, "switched off, the ring is the ring it was")

        let many = (0..<40).map { RunningAppInfo(bundleID: "com.example.app\($0)", path: nil, title: "App \($0)") }
        let four = three + [AppRingMascot(pillID: AppRingMascots.whatsapp, title: "WhatsApp")]
        let full = AppRingItems.compose(dock: dock, folders: folders, running: many, pins: [], hidden: [],
                                        options: .init(), mascots: four)
        check(full.tier == 24 && four.allSatisfy { full.slot(ofID: "mascot:" + $0.pillID) != nil },
              "a full ring keeps every mascot: \"+n\" takes apps, never one of Notchy's own")
        check(full.overflow.allSatisfy { $0.kind == .app }, "and only apps go behind \"+n\"")
        check(full.slots[23]?.id == "trash" && full.slots[22]?.id == "notchy", "Trash and Notchy still where they were")

        // What each fans out into.
        typealias C = AppRingMascots.Context
        let playing = AppRingMascots.fan(music, C(hasTrack: true, hasVolume: true))
        check(playing.map(\.action) == [.volumeDown, .previousTrack, .seekBack, .playPause, .seekForward, .nextTrack, .volumeUp],
              "Now Playing: the card's transport, with the volume at the two ends")
        check(playing.allSatisfy(\.available), "all of it works while something is loaded")
        let silent = AppRingMascots.fan(music, C(presence: .asleep))
        check(silent.map(\.action) == playing.map(\.action), "asleep, the same buttons in the same places")
        check(silent.filter(\.available).map(\.action) == [.playPause],
              "with nothing loaded only Play / Pause answers; the rest grey out in place")
        check(AppRingMascots.fan(music, C(hasVolume: true)).filter(\.available).map(\.action) == [.volumeDown, .playPause, .volumeUp],
              "the volume works whether or not anything plays")

        for service in [mattermost, ato] {
            check(AppRingMascots.fan(service, C()).map(\.action) == [.openInbox, .reconnect]
                  && AppRingMascots.fan(service, C())[1].available == false,
                  "\(service): the inbox, and a reconnect greyed while it is connected")
            check(AppRingMascots.fan(service, C(presence: .offline))[1].available, "\(service): reconnect answers once it is offline")
        }
        check(AppRingMascots.fan(AppRingMascots.whatsapp, C(presence: .offline, needsQR: true)).map(\.action) == [.openInbox, .showQR],
              "WhatsApp waiting for its QR code offers the code in the reconnect slot")
        check(AppRingMascots.fan(AppRingMascots.whatsapp, C(presence: .offline)).map(\.action) == [.openInbox, .reconnect],
              "and a plain reconnect otherwise")
        // Writing to somebody: "New message…" and the recent people, ahead of the rest.
        let writes = AppRingMascots.fan(mattermost, C(composes: true, people: 3))
        check(writes.map(\.action) == [.newMessage, .person, .person, .person, .openInbox, .reconnect]
              && writes.filter { $0.action == .person }.map(\.index) == [0, 1, 2],
              "a service that knows its people offers \"New message…\" and each recent one, in order")
        check(AppRingMascots.fan(mattermost, C(composes: true)).map(\.action) == [.newMessage, .openInbox, .reconnect],
              "with nobody recent yet, \"New message…\" is still there")
        check(AppRingMascots.fan(mattermost, C(composes: true, people: 40)).filter { $0.action == .person }.count == AppRingMascots.peopleOnFan,
              "never more people than the fan has room for")
        check(AppRingMascots.fan(mattermost, C(composes: true, people: 40)).count <= AppRingCatalog.fanArcMax,
              "and a full fan of people still fits the arc")
        let cut = AppRingMascots.fan(mattermost, C(presence: .offline, composes: true, people: 2))
        check(cut.filter { $0.action == .newMessage || $0.action == .person }.allSatisfy { !$0.available }
              && cut.last?.action == .reconnect && cut.last?.available == true,
              "offline, the people are still there to see and cannot be written to; reconnect answers")
        check(AppRingMascots.fan(AppRingMascots.whatsapp, C(presence: .offline, needsQR: true, composes: true, people: 1)).map(\.action)
              == [.newMessage, .person, .openInbox, .showQR], "WhatsApp's QR code keeps the last slot")
        check(!AppRingMascotAction.newMessage.keepsOpen && !AppRingMascotAction.person.keepsOpen,
              "writing to somebody leaves the ring for the island")

        check(AppRingMascots.fan(AppRingMascots.notifications, C()).map(\.available) == [true, false]
              && AppRingMascots.fan(AppRingMascots.notifications, C(unread: 2)).map(\.available) == [true, true],
              "Notifications: the queue, and \"mark all as read\" once something waits")
        check(AppRingMascots.fan(AppRingMascots.claudeCode, C()).isEmpty && AppRingMascots.fan("timer", C()).isEmpty,
              "anything else has no fan")
        check(catalog.allSatisfy { AppRingMascots.fan($0, C(hasTrack: true, hasVolume: true, unread: 9)).count <= AppRingCatalog.fanArcMax },
              "every fan fits the arc")

        let stays = AppRingMascotAction.allCases.filter(\.keepsOpen)
        check(Set(stays) == Set(playing.map(\.action)), "the player's buttons keep the ring open, to be pressed in runs")
        check(Set(AppRingMascotAction.allCases.map(\.title)).count == AppRingMascotAction.allCases.count
              && Set(AppRingMascotAction.allCases.map(\.icon)).count == AppRingMascotAction.allCases.count,
              "every action has its own title and its own symbol")

        // Volume: the keys' own sixteenths.
        check(close(CGFloat(AppRingMascots.volume(0.5, steps: 1)), 0.5625, 0.0001)
              && close(CGFloat(AppRingMascots.volume(0.5, steps: -1)), 0.4375, 0.0001), "one press is a sixteenth")
        check(AppRingMascots.volume(1, steps: 1) == 1 && AppRingMascots.volume(0, steps: -1) == 0, "it stops at both ends")
        check(AppRingMascots.volume(0.97, steps: 1) == 1 && AppRingMascots.volume(0.03, steps: -1) == 0,
              "a level between two notches lands on one")
        var level = 0.0
        for _ in 0..<16 { level = AppRingMascots.volume(level, steps: 1) }
        check(level == 1, "sixteen presses up from silence is exactly full")
        check(AppRingMascots.volume(-3, steps: 1) == 0.0625 && AppRingMascots.volume(9, steps: -1) == 0.9375,
              "a level out of range is brought back before it is moved")

        check(AppRingMascots.seekSymbol(seconds: 10, forward: true) == "goforward.10"
              && AppRingMascots.seekSymbol(seconds: 30, forward: false) == "gobackward.30", "a skip SF Symbols has a dial for wears its number")
        check(AppRingMascots.seekSymbol(seconds: 7, forward: true) == "goforward"
              && AppRingMascots.seekSymbol(seconds: 120, forward: false) == "gobackward", "any other wears the plain dial")

        // Every title is a catalogue key: translated where it is drawn.
        if let data = FileManager.default.contents(atPath: "i18n/catalog.json"),
           let strings = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let missing = AppRingMascotAction.allCases.map(\.title).filter { !$0.isEmpty && strings[$0] == nil }
            check(missing.isEmpty, "every title is in i18n/catalog.json\(missing.isEmpty ? "" : " — missing: \(missing)")")
        } else {
            check(false, "i18n/catalog.json loads")
        }
    }

    // MARK: - Windows

    static func windows() {
        print("\nWindows")
        typealias W = AppRingWindows
        let big = CGRect(x: 0, y: 0, width: 800, height: 600)
        check(W.qualifies(AppRingAXWindow(frame: big)), "a standard window counts")
        check(!W.qualifies(AppRingAXWindow(subrole: "AXDialog", frame: big))
              && !W.qualifies(AppRingAXWindow(subrole: "AXFloatingWindow", frame: big))
              && !W.qualifies(AppRingAXWindow(role: "AXSheet", subrole: "", frame: big)),
              "dialogs, palettes and sheets do not")
        check(!W.qualifies(AppRingAXWindow(frame: CGRect(x: 0, y: 0, width: 1512, height: 33))),
              "a strip a few points high is not a window")
        check(W.qualifies(AppRingAXWindow(minimized: true, frame: .zero)), "a minimised window counts, whatever its size")

        let list = W.windows([
            AppRingAXWindow(title: "Old", minimized: true, frame: big, windowNumber: 1),
            AppRingAXWindow(title: "Front", frame: big, windowNumber: 2),
            AppRingAXWindow(subrole: "AXDialog", title: "Save", frame: big, windowNumber: 3),
            AppRingAXWindow(title: "Back", frame: big, windowNumber: 4),
        ], app: "x")
        check(list.map(\.title) == ["Front", "Back", "Old"], "front to back, the minimised last")
        check(list.map(\.id) == ["w2", "w4", "w1"], "a window is known by the window server's number")
        check(W.windows([AppRingAXWindow(frame: big)], app: "x").first?.id == "wx.0",
              "or, without one, by its app and its place")

        check(W.badge(0) == nil, "no window, no number")
        check(W.badge(1) == "1" && W.badge(42) == "42", "one window already shows a 1")
        check(W.badge(100) == "99+", "past 99 it says 99+")

        // Safari: the script's ids are window numbers.
        let frames = ["w21": CGRect(x: 0, y: 0, width: 1200, height: 800),
                      "w22": CGRect(x: 40, y: 40, width: 1000, height: 700)]
        let wins = [AppRingWindow(id: "w21", kind: .window, title: "News", windowNumber: 21),
                    AppRingWindow(id: "w22", kind: .window, title: "Mail", windowNumber: 22)]
        let safari = W.tabs(script: [
            AppRingScriptWindow(id: "21", current: 2, tabs: [.init(title: "A", url: "https://www.a.com/"),
                                                             .init(title: "News", url: "https://b.org/")]),
        ], windows: wins, frames: frames, numbered: true, app: "s")
        check(safari.map(\.title) == ["A", "News", "Mail"], "a window's tabs, then a window the script does not list")
        check(safari[0].kind == .tab && safari[0].windowNumber == 21 && safari[0].tabIndex == 1 && !safari[0].showing,
              "a tab knows its window and its place")
        check(safari[1].showing, "the tab its window shows borrows the window's preview")
        check(safari[0].host == "a.com", "a tab's site, without www.")
        check(safari[2].kind == .window, "the unlisted window is still a window")

        // Chromium: ids are the browser's own; the frame says which window.
        let chrome = W.tabs(script: [
            AppRingScriptWindow(id: "22", bounds: CGRect(x: 41, y: 39, width: 999, height: 701), current: 1,
                                tabs: [.init(title: "Mail", url: "https://m.com/")]),
        ], windows: wins, frames: frames, numbered: false, app: "c")
        check(chrome.first?.windowNumber == 22, "a Chromium window is found by its frame, not by an id that only looks like a number")
        check(chrome.count == 2 && chrome[1].id == "w21", "the window it did not find stays a window")

        let twins = [AppRingWindow(id: "w31", kind: .window, title: "One", windowNumber: 31),
                     AppRingWindow(id: "w32", kind: .window, title: "Two - Profile", windowNumber: 32)]
        let same = CGRect(x: 0, y: 0, width: 900, height: 600)
        let pick = W.matchIndex(AppRingScriptWindow(id: "7", bounds: same, current: 1,
                                                    tabs: [.init(title: "Two", url: "")]),
                                in: twins, frames: ["w31": same, "w32": same], numbered: false)
        check(pick == 1, "two windows on one frame: the one titled after the tab it shows")

        let away = W.tabs(script: [AppRingScriptWindow(id: "9", current: 1, tabs: [.init(title: "Far", url: "")])],
                          windows: [], frames: [:], numbered: false, app: "c")
        check(away.count == 1 && away[0].windowNumber == nil && away[0].scriptWindow == "9",
              "a window on another Space keeps its tabs, for the script to bring forward")
        let hidden = W.tabs(script: [AppRingScriptWindow(id: "9", visible: false, tabs: [.init(title: "X", url: "")])],
                            windows: [], frames: [:], numbered: false, app: "c")
        check(hidden.isEmpty, "an invisible window's tabs are not counted")
        let mini = W.tabs(script: [AppRingScriptWindow(id: "8", minimized: true, visible: false, tabs: [.init(title: "M", url: "")]),
                                   AppRingScriptWindow(id: "9", tabs: [.init(title: "F", url: "")])],
                          windows: [], frames: [:], numbered: false, app: "c")
        check(mini.map(\.title) == ["F", "M"] && mini[1].minimized, "a minimised window's tabs come last, dimmed")

        check(W.notificationBadge(nil) == nil && W.notificationBadge("") == nil && W.notificationBadge("0") == nil,
              "no label, no red badge")
        check(W.notificationBadge("11") == "11" && W.notificationBadge("1,234") == "99+", "the Dock's count, 99+ past 99")
        check(W.notificationBadge("•") == "•" && W.notificationBadge("!") == "!", "a dot or a mark as the Dock has it")

        // The column: beside the ring on the slot's side, centred on its height.
        let g = AppRingGeometry(slotCount: 16)
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let mid = CGPoint(x: 720, y: 450)
        let right = W.column(geometry: g, slot: 4, count: 2, center: mid, frame: screen)
        check(right.onRight && close(right.frame.minX, g.outer + W.columnGap), "a slot on the right: the column on the right")
        check(close(right.frame.midY, 0) && right.rows == 2, "centred on the slot's height, a card per window")
        check(close(right.frame.height, 2 * W.card.height + W.cardGap), "cards a gap apart")
        let left = W.column(geometry: g, slot: 12, count: 3, center: mid, frame: screen)
        check(!left.onRight && close(left.frame.maxX, -(g.outer + W.columnGap)), "on the left, on the left")
        let many = W.column(geometry: g, slot: 4, count: 30, center: mid, frame: screen)
        check(many.rows == W.columnCardsMax, "eight cards at most; the rest scroll")
        let edge = W.column(geometry: g, slot: 4, count: 3, center: CGPoint(x: 1180, y: 450), frame: screen)
        check(!edge.onRight, "no room on its side: the other side")
        let top = W.column(geometry: g, slot: 2, count: 6, center: CGPoint(x: 720, y: 220), frame: screen)
        check(close(220 + top.frame.minY, AppRingCatalog.screenMargin), "kept on the screen at the top")
        let short = W.column(geometry: g, slot: 4, count: 12, center: mid, frame: CGRect(x: 0, y: 0, width: 1440, height: 400))
        check(short.rows == 4, "as many as the screen holds")

        let third = CGVector(dx: many.frame.midX, dy: many.frame.minY + W.rowTop(2) + 10)
        check(W.row(at: third, column: many, scroll: 0, count: 30) == 2
              && W.row(at: third, column: many, scroll: 5, count: 30) == 7, "a card is found under the pointer, scrolled or not")
        let shy = CGVector(dx: many.frame.minX - W.columnGap + 2, dy: many.frame.minY + W.rowTop(1) + 10)
        check(W.row(at: shy, column: many, scroll: 0, count: 30) == 1, "a flick that stops just short of a card lands on it")
        check(W.row(at: CGVector(dx: many.frame.midX, dy: many.frame.maxY), column: many, scroll: 0, count: 30) == 7,
              "the last edge is the last card")
        check(W.row(at: CGVector(dx: many.frame.maxX + W.columnGap + 2, dy: many.frame.midY), column: many,
                     scroll: 0, count: 30) == nil, "well past the column is no card")
        check(W.scroll(keeping: 12, from: 0, rows: 8, count: 30) == 5, "scrolled just enough to show a card below")
        check(W.scroll(keeping: 2, from: 8, rows: 8, count: 30) == 2, "or one above")
        check(W.scroll(keeping: 29, from: 0, rows: 8, count: 30) == 22, "never past the end")
    }
}
