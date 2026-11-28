import CoreGraphics
import Foundation

/// Where the island goes when it is dropped, over made-up displays.
///
/// `--dump` writes the same cases as a table, checked in as
/// `tests/fixtures/island-anchor.tsv` and read by `island-anchor-parity.ts` and
/// by the Rust tests: three hand-kept ports of this arithmetic — Swift,
/// TypeScript and Rust — drift silently otherwise, and here that means the
/// window ending up in one place and the island drawn in another, which is an
/// island nobody can click.
@main
enum IslandAnchorTests {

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

    typealias A = IslandAnchor

    // MARK: – The displays and the two islands

    /// The PC's own numbers — `COMPACT_W`, `NOTCH_H`, `PANEL_W`, `PANEL_H`.
    static let pc = A.Metrics(rest: CGSize(width: 288, height: 32),
                              panel: CGSize(width: 760, height: 700))
    /// A MacBook's notch and its tail, inside the 1200×820 panel.
    static let mac = A.Metrics(rest: CGSize(width: 185 + 160, height: 32),
                               panel: CGSize(width: 1200, height: 820))
    /// An external display's resting bar on a Mac: 80 × 24, plus the tail.
    static let macPlain = A.Metrics(rest: CGSize(width: 80 + 160, height: 24),
                                    panel: CGSize(width: 1200, height: 820))

    struct Display {
        let name: String
        let screen: CGSize
        /// y-down, inside the screen.
        let work: CGRect
    }

    /// 1080p with a 40 pt taskbar along the bottom.
    static let pc1080 = Display(name: "pc-1080", screen: CGSize(width: 1920, height: 1080),
                                work: CGRect(x: 0, y: 0, width: 1920, height: 1040))
    /// A 14" MacBook Pro: a 37 pt menu bar over the notch, the Dock hidden.
    static let macbook = Display(name: "macbook", screen: CGSize(width: 1512, height: 982),
                                 work: CGRect(x: 0, y: 37, width: 1512, height: 945))
    /// A 1080p external display on a Mac: 25 pt menu bar, a 70 pt Dock below.
    static let external = Display(name: "external", screen: CGSize(width: 1920, height: 1080),
                                  work: CGRect(x: 0, y: 25, width: 1920, height: 985))

    /// Every combination the table covers: which island, which platform's
    /// rules, on which display.
    static let combos: [(String, A.Metrics, String, A.Rules, Display)] = [
        ("pc", pc, "pc", .pc, pc1080),
        ("mac", mac, "mac", .mac, macbook),
        ("mac-plain", macPlain, "mac", .mac, external),
    ]

    /// Releases worth naming, as (pointer, carried centre), y-down on the screen.
    /// The carried island is centred on the pointer unless it was held off-centre.
    static func drops(_ d: Display) -> [(String, CGPoint, CGPoint)] {
        let w = d.screen.width, h = d.screen.height
        let wy = d.work.minY, wb = d.work.maxY
        func at(_ x: CGFloat, _ y: CGFloat) -> (CGPoint, CGPoint) { (CGPoint(x: x, y: y), CGPoint(x: x, y: y)) }
        let list: [(String, (CGPoint, CGPoint))] = [
            ("the very top of the notch", at(w / 2, 0)),
            ("top left, under the menu bar", at(150, wy + 16)),
            ("top right", at(w - 150, wy + 16)),
            ("bottom left", at(150, wb - 16)),
            ("bottom centre", at(w / 2, wb - 16)),
            ("bottom right", at(w - 150, wb - 16)),
            ("along the top, off to one side", at(w * 0.31, wy + 20)),
            ("the open middle", at(w * 0.36, h * 0.48)),
            ("low but not on the edge", at(w * 0.62, wb - 140)),
            ("hard against the left, halfway down", at(2, h / 2)),
            ("against the right, high up", at(w - 6, wy + 140)),
            ("against the right, very low", at(w - 6, wb - 10)),
            ("held by one end, out in the open",
             (CGPoint(x: w * 0.5, y: h * 0.4), CGPoint(x: w * 0.5 + 120, y: h * 0.4))),
        ]
        return list.map { ($0.0, $0.1.0, $0.1.1) }
    }

    // MARK: – The checks

    static func main() {
        if CommandLine.arguments.contains("--dump") { dump(); return }

        print("IslandAnchor — reading the preference")

        check("one of the six", A.isFree("bottom-right"), false)
        check("a dropped point", A.isFree("free:0.5,0.5"), true)
        check("a dock", A.isDock("right:0.42"), true)
        check("a dock is not a dropped point", A.isFree("left:0.5"), false)
        check("both spellings of centre", A.align(of: "top-center"), A.Align.centre)
        check("a value from a newer build falls back rather than vanishing",
              A.parseFree("free:banana") == nil, true)
        check("…and so does a broken dock", A.parseDock("left:banana") == nil, true)
        check("a point out of range is pulled back in",
              A.parseFree("free:2,-1")!, A.FreePoint(fx: 1, fy: 0))
        check("a dock out of range too", A.parseDock("right: 7")!, A.DockPoint(side: .right, fy: 1))
        check("written the way it is read", A.formatFree(0.73456, 0.88211), "free:0.7346,0.8821")
        check("a dock is written the same way", A.formatDock(.left, 0.5), "left:0.5")
        // The downgrade path: an older build has no docks, and reads one as the
        // bottom-right corner — a place, rather than nowhere.
        check("an older build reads a dock as bottom…", A.edge(of: "left:0.4"), A.Edge.bottom)
        check("…right", A.align(of: "left:0.4"), A.Align.right)

        print("\nIslandAnchor — the Mac starts in the notch")

        // The regression this suite exists to stop repeating. The PC default is
        // bottom-right, next to the clock, because a PC has no notch; shipping
        // that same default on a Mac drew Mochi in the bottom-right corner of
        // the screen, and an island that is not in the notch reads as a broken
        // app rather than as a setting nobody chose.
        check("the default is the notch, not the PC's corner", A.defaultPosition, "top-centre")
        let home = A.resolve(A.defaultPosition, areaW: 1512, areaH: 945, metrics: mac)
        check("it hugs the top edge", home.hug == .top, true)
        check("it rests as the bar", A.form(home), A.Form.bar)
        // Centred across the panel and flush with its top edge, which is the
        // literal `(frame.width - w) / 2` and `frame.height - h` the window
        // controller used before any of this was configurable.
        check("centred across the panel", A.islandX(home, w: 345, metrics: mac), (1200 - CGFloat(345)) / 2)
        check("flush with the panel's top edge", A.islandY(home, h: 32, metrics: mac), CGFloat(0))
        let notch = A.restingRect(A.defaultPosition, screen: macbook.screen, work: macbook.work,
                                  metrics: mac, rules: .mac)
        check("over the menu bar, at the very top of the screen", notch.minY, CGFloat(0))
        check("centred on the screen", notch.midX, macbook.screen.width / 2)

        print("\nIslandAnchor — the rest of the top edge on a Mac")

        // Anywhere but the notch, the bar would sit on the Apple menu or the
        // status items: under the menu bar instead.
        let topLeft = A.restingRect("top-left", screen: macbook.screen, work: macbook.work,
                                    metrics: mac, rules: .mac)
        check("top left sits under the menu bar", topLeft.minY, macbook.work.minY)
        check("…against the left edge", topLeft.minX, CGFloat(0))
        let pcTopLeft = A.restingRect("top-left", screen: pc1080.screen, work: pc1080.work,
                                      metrics: pc, rules: .pc)
        check("a PC has no menu bar: top left is the very top", pcTopLeft.minY, CGFloat(0))
        let pcBottom = A.restingRect("bottom-centre", screen: pc1080.screen, work: pc1080.work,
                                     metrics: pc, rules: .pc)
        check("a PC keeps its 2 px above the taskbar", pcBottom.maxY, CGFloat(1038))

        print("\nIslandAnchor — placing a dropped island")

        let mid = A.freeGeometry(fx: 0.5, fy: 0.25, areaW: 1920, areaH: 1040, metrics: pc)
        check("the top half grows downward", mid.grow, A.Edge.top)
        check("the panel is centred on the drop", mid.winX, CGFloat(580))
        check("the island's centre lands on the drop", mid.winX + mid.offX, CGFloat(960))

        let low = A.freeGeometry(fx: 0.5, fy: 0.75, areaW: 1920, areaH: 1040, metrics: pc)
        check("the bottom half grows upward", low.grow, A.Edge.bottom)
        check("the island's centre still lands on the drop",
              low.winY + low.offY - pc.rest.height / 2, 0.75 * 1040)

        // Near an edge the panel stops at the work area, and the island slides
        // in rather than hanging off it.
        let edge = A.freeGeometry(fx: 0.02, fy: 0.5, areaW: 1920, areaH: 1040, metrics: pc)
        check("the panel never leaves the work area", edge.winX, CGFloat(0))
        let wide = A.islandX(A.resolve("free:0.02,0.5", areaW: 1920, areaH: 1040, metrics: pc),
                             w: 640, metrics: pc)
        check("a wide view slides inward instead of off the screen", wide >= 0, true)

        // Hugging means touching: square corners a few points short of the
        // bezel read as a mistake.
        let nearTop = A.resolve("free:0.4,0.02", areaW: 1920, areaH: 1040, metrics: pc)
        check("dropped near the top it hugs the top", nearTop.hug == .top, true)
        check("…pressed all the way up",
              (nearTop.free?.winY ?? -1) + A.islandY(nearTop, h: 32, metrics: pc), CGFloat(0))
        let nearBottom = A.resolve("free:0.7,0.985", areaW: 1920, areaH: 1040, metrics: pc)
        check("…and near the bottom, all the way down",
              (nearBottom.free?.winY ?? -1) + A.islandY(nearBottom, h: 32, metrics: pc) + 32,
              CGFloat(1040))
        let open = A.resolve("free:0.5,0.5", areaW: 1920, areaH: 1040, metrics: pc)
        check("out in the open it hugs nothing", open.hug == nil, true)
        check("…and has no square corners", A.squareEdge(open) == nil, true)

        print("\nIslandAnchor — docking against a side")

        let left = A.resolve("left:0.5", areaW: 1512, areaH: 945, metrics: mac)
        check("a dock rests as a tab", A.form(left), A.Form.tab)
        check("its square corners are against the left bezel", A.squareEdge(left)!, A.Bezel.left)
        check("the tab is flush with the left edge", A.islandX(left, w: mac.tab.width, metrics: mac), CGFloat(0))
        check("a card opens out of that edge", A.islandX(left, w: 640, metrics: mac), CGFloat(0))
        let leftRest = A.restingRect("left:0.5", screen: macbook.screen, work: macbook.work,
                                     metrics: mac, rules: .mac)
        check("the tab is centred where it was put", leftRest.midY, macbook.work.minY + 945 / 2)
        let leftCard = A.islandY(left, h: 240, metrics: mac) + (left.dock?.winY ?? 0)
        check("an open card is centred on the tab", leftCard + 120, CGFloat(945) / 2)

        let right = A.resolve("right:0.5", areaW: 1512, areaH: 945, metrics: mac)
        let rightRest = A.restingRect("right:0.5", screen: macbook.screen, work: macbook.work,
                                      metrics: mac, rules: .mac)
        check("its square corners are against the right bezel", A.squareEdge(right)!, A.Bezel.right)
        check("the tab is flush with the right edge", rightRest.maxX, CGFloat(1512))
        let rightCard = (right.dock?.winX ?? 0) + A.islandX(right, w: 640, metrics: mac) + 640
        check("a card opens out of the right edge", rightCard, CGFloat(1512))

        let low2 = A.restingRect("right:1", screen: macbook.screen, work: macbook.work,
                                 metrics: mac, rules: .mac)
        check("pulled to the very bottom, the tab stays on the screen", low2.maxY, macbook.work.maxY)

        print("\nIslandAnchor — the zones a drag lights up")

        for (mName, m, rName, rules, d) in combos {
            let zs = A.zones(screen: d.screen, work: d.work, metrics: m, rules: rules)
            check("\(mName)/\(rName) on \(d.name): six spots and two sides", zs.count, 8)
            let inside = zs.allSatisfy { z in
                if case .dock = z.kind { return z.rect.minX <= z.landing.minX && z.landing.maxX <= z.rect.maxX }
                return z.rect.contains(z.landing)
            }
            check("…every landing spot is inside its zone", inside, true)
            var overlaps = 0
            for i in zs.indices { for j in zs.indices where j > i && zs[i].rect.intersects(zs[j].rect) { overlaps += 1 } }
            check("…and no two zones overlap", overlaps, 0)
        }
        let top = A.zone(at: CGPoint(x: 756, y: 0),
                         in: A.zones(screen: macbook.screen, work: macbook.work, metrics: mac, rules: .mac))
        check("the very top row of the screen is the notch's", top.map { kind($0.kind) } ?? "nil", "top-centre")

        print("\nIslandAnchor — where a drop lands")

        check("let go on a spot, it is that spot",
              A.dropPosition(pointer: CGPoint(x: 1770, y: 1024), centre: CGPoint(x: 1770, y: 1024),
                             screen: pc1080.screen, work: pc1080.work, metrics: pc, rules: .pc),
              "bottom-right")
        check("let go against a side, it docks there at that height",
              A.dropPosition(pointer: CGPoint(x: 4, y: 520), centre: CGPoint(x: 4, y: 520),
                             screen: pc1080.screen, work: pc1080.work, metrics: pc, rules: .pc),
              "left:0.5")
        check("…held high, it still fits on the screen",
              A.dropPosition(pointer: CGPoint(x: 1915, y: 100), centre: CGPoint(x: 1915, y: 100),
                             screen: pc1080.screen, work: pc1080.work, metrics: pc, rules: .pc),
              "right:0.0962")
        // The thing the zones must not do: an island let go along an edge but
        // nowhere near a spot is still free, or free placement along that edge
        // would have been quietly taken away.
        check("along the top but off the spots, it stays where it was put",
              A.isFree(A.dropPosition(pointer: CGPoint(x: 600, y: 16), centre: CGPoint(x: 600, y: 16),
                                      screen: pc1080.screen, work: pc1080.work, metrics: pc, rules: .pc)),
              true)
        check("out in the open, it is where its centre was carried",
              A.dropPosition(pointer: CGPoint(x: 700, y: 500), centre: CGPoint(x: 820, y: 500),
                             screen: pc1080.screen, work: pc1080.work, metrics: pc, rules: .pc),
              "free:0.4271,0.4808")

        print(failures == 0 ? "\nAll good." : "\n\(failures) failed.")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: – The table the other two ports read

    static func f(_ v: CGFloat) -> String { "\(v)" }

    static func kind(_ k: A.DropZone.Kind) -> String {
        switch k {
        case .preset(let n): return n
        case .dock(let s): return "dock-\(s.rawValue)"
        }
    }

    /// Every row is tab-separated and starts with what it is. Numbers are
    /// Swift's own `CGFloat` description: "580.0", "62.5".
    static func dump() {
        for (name, m) in [("pc", pc), ("mac", mac), ("mac-plain", macPlain)] {
            print(["metrics", name, f(m.rest.width), f(m.rest.height), f(m.panel.width), f(m.panel.height),
                   f(m.tab.width), f(m.tab.height)].joined(separator: "\t"))
        }
        for (name, r) in [("pc", A.Rules.pc), ("mac", A.Rules.mac)] {
            print(["rules", name, r.topOverFrame.map(\.rawValue).joined(separator: ","), f(r.bottomGap)]
                .joined(separator: "\t"))
        }
        for d in [pc1080, macbook, external] {
            print(["display", d.name, f(d.screen.width), f(d.screen.height),
                   f(d.work.minX), f(d.work.minY), f(d.work.width), f(d.work.height)].joined(separator: "\t"))
        }
        for input in ["free:0.734,0.882", "free:2,-1", "free:banana", "left:0.25", "right: 7",
                      "left:banana", "top-center", "bottom-left", "something-new"] {
            let stored: String
            if let p = A.parseDock(input) { stored = A.formatDock(p.side, p.fy) }
            else if let p = A.parseFree(input) { stored = A.formatFree(p.fx, p.fy) }
            else { stored = "\(A.edge(of: input).rawValue)-\(A.align(of: input).rawValue)" }
            print(["parse", input, stored].joined(separator: "\t"))
        }
        for (mName, m, rName, rules, d) in combos {
            for z in A.zones(screen: d.screen, work: d.work, metrics: m, rules: rules) {
                print(["zone", mName, rName, d.name, kind(z.kind),
                       f(z.rect.minX), f(z.rect.minY), f(z.rect.width), f(z.rect.height),
                       f(z.landing.minX), f(z.landing.minY), f(z.landing.width), f(z.landing.height)]
                    .joined(separator: "\t"))
            }
            for (label, p, c) in drops(d) {
                let stored = A.dropPosition(pointer: p, centre: c, screen: d.screen, work: d.work,
                                            metrics: m, rules: rules)
                let a = A.resolve(stored, areaW: d.work.width, areaH: d.work.height, metrics: m)
                let o = A.panelOrigin(stored, screen: d.screen, work: d.work, metrics: m, rules: rules)
                let r = A.restingRect(stored, screen: d.screen, work: d.work, metrics: m, rules: rules)
                print([
                    "case", mName, rName, d.name, label,
                    f(p.x), f(p.y), f(c.x), f(c.y), stored,
                    a.edge.rawValue, a.align.rawValue, a.hug?.rawValue ?? "-",
                    A.squareEdge(a)?.rawValue ?? "-", A.form(a).rawValue,
                    f(o.x), f(o.y), f(r.minX), f(r.minY), f(r.width), f(r.height),
                    f(A.islandX(a, w: 640, metrics: m)), f(A.islandY(a, h: 160, metrics: m)),
                ].joined(separator: "\t"))
            }
        }
    }
}
