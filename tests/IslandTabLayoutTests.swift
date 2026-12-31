import CoreGraphics
import Foundation

/// The docked tab's geometry, without a screen: how tall it is for what it
/// holds, where each slot sits, which slot a point is on, the outline's
/// turning points, the handle's arc, and where the picker opens. `--dump`
/// writes the same cases as a table, checked in as
/// tests/fixtures/island-tab.tsv, which `tests/island-tab.ts` holds
/// windows/src/core/tab.ts to and windows/src-tauri/src/tab.rs reads.
@main
enum IslandTabLayoutTests {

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

    /// Which way each subpath winds: true for the way a rectangle does.
    static func turns(_ path: CGPath) -> [Bool] {
        var areas: [CGFloat] = [], last = CGPoint.zero, first = CGPoint.zero
        func line(to p: CGPoint) { areas[areas.count - 1] += last.x * p.y - p.x * last.y; last = p }
        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint: areas.append(0); first = e.points[0]; last = first
            case .addLineToPoint: line(to: e.points[0])
            case .addQuadCurveToPoint: line(to: e.points[0]); line(to: e.points[1])
            case .addCurveToPoint: line(to: e.points[0]); line(to: e.points[1]); line(to: e.points[2])
            case .closeSubpath: line(to: first)
            @unknown default: break
            }
        }
        return areas.map { $0 > 0 }
    }

    /// A slot, or none: spelt out so a `nil` reads as one.
    static func checkSlot(_ label: String, _ got: Int?, _ expected: Int?) {
        check(label, got.map(String.init) ?? "none", expected.map(String.init) ?? "none")
    }

    typealias T = IslandTabLayout

    /// A bounding box to the hundredth: arcs leave a femto-point of noise.
    static func rounded(_ r: CGRect) -> CGRect {
        let f = { (v: CGFloat) in (v * 100).rounded() / 100 + 0 }
        return CGRect(x: f(r.minX), y: f(r.minY), width: f(r.width), height: f(r.height))
    }

    static func main() {
        if CommandLine.arguments.contains("--dump") { dump(); return }

        print("IslandTabLayout — the numbers the owner signed off")
        check("56 wide", T.width, CGFloat(56))
        check("a 34 pt disc, the ring's", T.disc, CGFloat(34))
        check("54 from one slot to the next", T.pitch, CGFloat(54))
        check("a 37 pt shoulder at each end", T.shoulder, CGFloat(37))
        check("Mochi and the + is 152 tall", T.height(slots: 2), CGFloat(152))
        check("three pinned buttons make it 314", T.height(slots: 5), CGFloat(314))
        check("one slot is the floor", T.height(slots: 0), T.height(slots: 1))
        check("twelve slots is the ceiling", T.height(slots: 40), T.height(slots: 12))
        check("the window keeps 24 under the tip for the handle", T.handleReach, CGFloat(24))
        check("…which IslandGrab reaches", IslandGrab.handleReach, T.handleReach)
        check("…and the handle's ink stays inside it", T.handleInkBottom(height: 152) <= 152 + T.handleReach, true)
        check("the handle band is the tab's own width", IslandGrab.handleZone(tab: T.size(slots: 5)),
              CGRect(x: 0, y: 314, width: 56, height: 24))
        check("the anchor's default tab is Mochi and the +", IslandAnchor.defaultTab, T.size(slots: T.defaultSlots))

        print("\nIslandTabLayout — slots")
        check("the first slot is 47 under the tip, on the midline", T.slotCenter(0), CGPoint(x: 28, y: 47))
        check("the next is a pitch down", T.slotCenter(1), CGPoint(x: 28, y: 101))
        check("a slot's disc", T.slotRect(0), CGRect(x: 11, y: 30, width: 34, height: 34))
        checkSlot("the midline of the first slot is slot 0", T.slot(at: CGPoint(x: 28, y: 47), slots: 2), 0)
        checkSlot("half a pitch down it is still slot 0", T.slot(at: CGPoint(x: 28, y: 73.9), slots: 2), 0)
        checkSlot("…and then it is slot 1", T.slot(at: CGPoint(x: 28, y: 74), slots: 2), 1)
        checkSlot("the edge of the tab counts", T.slot(at: CGPoint(x: 56, y: 47), slots: 2), 0)
        checkSlot("off the tab is nothing", T.slot(at: CGPoint(x: 56.1, y: 47), slots: 2), nil)
        checkSlot("the top shoulder is nobody's", T.slot(at: CGPoint(x: 28, y: 5), slots: 2), nil)
        checkSlot("below the last slot's band is nobody's", T.slot(at: CGPoint(x: 28, y: 290), slots: 5), nil)
        checkSlot("a slot the tab does not have is nobody's", T.slot(at: CGPoint(x: 28, y: 155), slots: 2), nil)

        print("\nThe ears outside a bar or a card against its bezel")
        check("the ear is the prototype's 14", T.bezelEar, CGFloat(14))
        let top = T.earsPath(width: 200, height: 38, bezel: .top)
        check("top: two ears, one each side, as tall as the ear",
              rounded(top.boundingBoxOfPath), CGRect(x: -14, y: 0, width: 228, height: 14))
        check("top: the corner of the left ear is black", top.contains(CGPoint(x: -1, y: 1)), true)
        check("top: the far side of it is hollow", top.contains(CGPoint(x: -10, y: 10)), false)
        check("top: the right ear likewise", top.contains(CGPoint(x: 201, y: 1)), true)
        check("top: …hollow away from the corner", top.contains(CGPoint(x: 210, y: 10)), false)
        check("top: nothing inside the rectangle", top.contains(CGPoint(x: 100, y: 7)), false)
        let bottom = T.earsPath(width: 200, height: 38, bezel: .bottom)
        check("bottom: the ears hang at the bottom",
              rounded(bottom.boundingBoxOfPath), CGRect(x: -14, y: 24, width: 228, height: 14))
        check("bottom: black at the corner", bottom.contains(CGPoint(x: -1, y: 37)), true)
        check("bottom: hollow away from it", bottom.contains(CGPoint(x: -10, y: 28)), false)
        let leftEars = T.earsPath(width: 56, height: 152, bezel: .left)
        check("left: the ears stand above and below, against the bezel",
              rounded(leftEars.boundingBoxOfPath), CGRect(x: 0, y: -14, width: 14, height: 180))
        check("left: black at the top corner", leftEars.contains(CGPoint(x: 1, y: -1)), true)
        check("left: hollow away from it", leftEars.contains(CGPoint(x: 10, y: -10)), false)
        check("left: black at the bottom corner", leftEars.contains(CGPoint(x: 1, y: 153)), true)
        let rightEars = T.earsPath(width: 56, height: 152, bezel: .right)
        check("right: likewise on the right",
              rounded(rightEars.boundingBoxOfPath), CGRect(x: 42, y: -14, width: 14, height: 180))
        check("right: black at the bottom corner", rightEars.contains(CGPoint(x: 55, y: 153)), true)
        check("right: hollow away from it", rightEars.contains(CGPoint(x: 46, y: 162)), false)
        for (bezel, ears) in [("top", top), ("bottom", bottom), ("left", leftEars), ("right", rightEars)] {
            check("\(bezel): both wind as the rectangle does, so nothing shows at the join",
                  turns(ears), turns(CGPath(rect: CGRect(x: 0, y: 0, width: 9, height: 9), transform: nil)) + turns(
                      CGPath(rect: CGRect(x: 0, y: 0, width: 9, height: 9), transform: nil)))
        }
        check("no ear draws nothing", T.earsPath(width: 200, height: 38, bezel: .top, ear: 0).isEmpty, true)

        print("\nMoving a button along the column")
        // Mochi, the cue, a, b, c, the "+": everything above the "+" moves,
        // so the run is slots 0 to 4.
        let column = T.slots(pinned: ["a", "b", "c"], characters: [], cue: true)
        let whole = 0..<5
        let r = 2..<5
        check("a column of five under the + is the run 0..<5", T.movableRange(in: column).map { "\($0)" } ?? "nil", "\(whole)")
        check("Mochi and the + alone is no run at all",
              T.movableRange(in: T.slots(pinned: [], characters: [], cue: false)).map { "\($0)" } ?? "nil", "nil")
        check("Mochi and one button is a run of two",
              T.movableRange(in: T.slots(pinned: ["a"], characters: [], cue: false)).map { "\($0)" } ?? "nil", "0..<2")
        check("the + is never in it", T.removable(.add), false)
        check("every other slot is", T.removable(.cue) && T.removable(.mochi) && T.removable(.pinned("a")), true)
        let y2 = T.slotCenter(2).y
        checkSlot("at its own centre a button lands where it was", T.dropIndex(y: y2, run: r), 2)
        checkSlot("just under half a pitch down it is still slot 2", T.dropIndex(y: y2 + 26.9, run: r), 2)
        checkSlot("…and just over, slot 3", T.dropIndex(y: y2 + 27.1, run: r), 3)
        checkSlot("it cannot pass the +", T.dropIndex(y: 1000, run: r), 4)
        checkSlot("it cannot pass the cue", T.dropIndex(y: -100, run: r), 2)
        checkSlot("over the whole column it can reach Mochi's slot", T.dropIndex(y: -100, run: whole), 0)
        check("the dragged centre stops half a pitch under the run", T.dragY(1000, run: r), T.slotCenter(4).y + 27)
        check("…and half a pitch above it", T.dragY(-100, run: r), y2 - 27)
        check("…and is the pointer's in between", T.dragY(y2 + 40, run: r), y2 + 40)
        let down = T.Drag(from: 2, y: 0, to: 4)
        check("a dragged to the end: b steps up", T.drawnIndex(3, drag: down), 2)
        check("…c steps up", T.drawnIndex(4, drag: down), 3)
        check("…a answers where it would land", T.drawnIndex(2, drag: down), 4)
        check("…the + stays", T.drawnIndex(5, drag: down), 5)
        let up = T.Drag(from: 4, y: 0, to: 2)
        check("c dragged to the top: a steps down", T.drawnIndex(2, drag: up), 3)
        check("…b steps down", T.drawnIndex(3, drag: up), 4)
        check("…Mochi stays", T.drawnIndex(0, drag: up), 0)
        check("a dropped at the end", T.reordered(["a", "b", "c"], from: 2, to: 4, run: r).joined(separator: ","), "b,c,a")
        check("c dropped at the top", T.reordered(["a", "b", "c"], from: 4, to: 2, run: r).joined(separator: ","), "c,a,b")
        check("b dropped where it was", T.reordered(["a", "b", "c"], from: 3, to: 3, run: r).joined(separator: ","), "a,b,c")
        check("a drop outside the list changes nothing", T.reordered(["a", "b", "c"], from: 2, to: 9, run: r).joined(separator: ","), "a,b,c")
        check("a column's keys reorder the same way",
              T.reordered(column.dropLast().map(\.key), from: 0, to: 4, run: whole).joined(separator: ","),
              "cue,pinned:a,pinned:b,pinned:c,mochi")
        check("only a pinned key carries an id",
              [T.pinnedID(ofKey: "pinned:integration_ato"), T.pinnedID(ofKey: "mochi")].map { $0 ?? "-" },
              ["integration_ato", "-"])
        check("a work area 200 tall takes two slots", T.maxSlots(fitting: 200), 2)
        check("…500 takes eight", T.maxSlots(fitting: 500), 8)
        check("…and nothing is ever under one", T.maxSlots(fitting: 10), 1)

        print("\nIslandTabLayout — the column")
        check("nothing pinned: Mochi and the +", T.slots(pinned: [], characters: [], cue: false).map(\.key),
              ["mochi", "add"])
        check("a cue goes right under Mochi",
              T.slots(pinned: ["integration_mattermost"], characters: ["x"], cue: true).map(\.key),
              ["mochi", "cue", "character:x", "pinned:integration_mattermost", "add"])
        check("four characters at most", T.slots(pinned: [], characters: ["a", "b", "c", "d", "e"], cue: false).count, 6)
        let many = T.slots(pinned: (0..<20).map { "p\($0)" }, characters: [], cue: false)
        check("twelve slots at most, the + last", (many.count, many.last?.key ?? ""), (12, "add"))

        print("\nIslandTabLayout — what was put away, and what was dragged where")
        check("a right-clicked slot is gone from the column",
              T.slots(pinned: ["a", "b"], characters: ["x"], cue: true,
                      hidden: ["cue", "character:x"]).map(\.key),
              ["mochi", "pinned:a", "pinned:b", "add"])
        check("Mochi can be put away like anything else",
              T.slots(pinned: ["a"], characters: [], cue: false, hidden: ["mochi"]).map(\.key),
              ["pinned:a", "add"])
        check("the order is kept by key, the + still last",
              T.slots(pinned: ["a", "b"], characters: [], cue: true,
                      order: ["pinned:b", "mochi", "cue", "pinned:a"]).map(\.key),
              ["pinned:b", "mochi", "cue", "pinned:a", "add"])
        check("what the order has never seen goes to the end",
              T.slots(pinned: ["a", "b"], characters: [], cue: false,
                      order: ["pinned:b", "mochi"]).map(\.key),
              ["pinned:b", "mochi", "pinned:a", "add"])
        check("an order naming what is not there changes nothing else",
              T.slots(pinned: ["a"], characters: [], cue: false,
                      order: ["cue", "pinned:gone", "pinned:a"]).map(\.key),
              ["pinned:a", "mochi", "add"])
        check("put away and dragged, together",
              T.slots(pinned: ["a", "b"], characters: ["x"], cue: true,
                      hidden: ["mochi"], order: ["pinned:b", "cue"]).map(\.key),
              ["pinned:b", "cue", "character:x", "pinned:a", "add"])

        print("\nIslandTabLayout — the outline")
        let o = T.outline(width: 56, height: 152, mirrored: false)
        check("the top tip is on the bezel", o.topTip, CGPoint(x: 0, y: 0))
        check("the ear ends a radius in and down", o.topEarEnd, CGPoint(x: 17, y: 17))
        check("the straight runs to the corner", o.topStraightEnd, CGPoint(x: 36, y: 17))
        check("the corner meets the inner side a shoulder down", o.topCornerEnd, CGPoint(x: 56, y: 37))
        check("the bottom tip is on the bezel", o.bottomTip, CGPoint(x: 0, y: 152))
        let m = T.outline(width: 56, height: 152, mirrored: true)
        check("mirrored, the tips are on the other bezel", (m.topTip, m.bottomTip),
              (CGPoint(x: 56, y: 0), CGPoint(x: 56, y: 152)))
        let path = T.outlinePath(width: 56, height: 314, mirrored: false)
        check("the path fills the tab's box", rounded(path.boundingBox), CGRect(x: 0, y: 0, width: 56, height: 314))
        check("the first disc is inside it", path.contains(CGPoint(x: 11, y: 30)) && path.contains(CGPoint(x: 45, y: 64)), true)
        check("the inner corner above the shoulder is outside it", path.contains(CGPoint(x: 55, y: 2)), false)
        check("the ear is cut out", path.contains(CGPoint(x: 8, y: 2)), false)
        check("…but the bezel side of the ear is black", path.contains(CGPoint(x: 0.5, y: 6)), true)
        let rest = T.outlinePath(width: 56, height: 152, mirrored: false, ear: 0, corner: 14)
        check("with no ear and today's corner it is today's rectangle", rounded(rest.boundingBox),
              CGRect(x: 0, y: 0, width: 56, height: 152))
        check("…square against the bezel", rest.contains(CGPoint(x: 0.5, y: 0.5)), true)
        let right = T.outlinePath(width: 56, height: 152, mirrored: true)
        check("a right dock is the mirror image", right.contains(CGPoint(x: 55.5, y: 6)) && !right.contains(CGPoint(x: 0.5, y: 6)), true)

        print("\nIslandTabLayout — the handle")
        let left = T.handle(height: 152, mirrored: false)
        check("centred on the midline, 17 under the tip", left.center, CGPoint(x: 28, y: 169))
        check("a 22 pt quarter arc", (left.radius, left.startDegrees, left.endDegrees), (CGFloat(22), CGFloat(270), CGFloat(180)))
        check("walking the angle down, toward the bezel", left.clockwise, true)
        let rightHandle = T.handle(height: 152, mirrored: true)
        check("mirrored, it walks up to the other bezel", (rightHandle.endDegrees, rightHandle.clockwise), (CGFloat(360), false))
        check("its ink ends 19 under the tip", T.handleInkBottom(height: 152), CGFloat(171))

        print("\nIslandTabLayout — the picker")
        check("thirteen rows and a divider", T.pickerSize(rows: 13, dividers: 1), CGSize(width: 220, height: 413))
        let size = T.pickerSize(rows: 13, dividers: 1)
        let within = CGRect(x: -600, y: -300, width: 1000, height: 900)
        check("on a right dock it opens to the left, centred on its slot",
              T.pickerOrigin(forSlot: 3, size: size, mirrored: true, within: within), CGPoint(x: -230, y: 2.5))
        check("on a left dock it opens to the right",
              T.pickerOrigin(forSlot: 3, size: size, mirrored: false, within: within).x, CGFloat(66))
        check("…and never leaves the work area",
              T.pickerOrigin(forSlot: 3, size: size, mirrored: true, within: CGRect(x: -600, y: 0, width: 1000, height: 300)).y,
              CGFloat(0))

        if failures > 0 {
            print("\n\(failures) check(s) failed")
            exit(1)
        }
        print("\nIsland tab layout: all cases passed")
    }

    // MARK: – The table the other two ports read

    static func f(_ v: CGFloat) -> String { String(format: "%.2f", v) }
    static func f(_ p: CGPoint) -> String { f(p.x) + "\t" + f(p.y) }

    static func dump() {
        var rows: [String] = []
        for (name, value) in [("width", T.width), ("disc", T.disc), ("gap", T.gap), ("pitch", T.pitch),
                              ("ear", T.earRadius), ("corner", T.cornerRadius), ("shoulder", T.shoulder),
                              ("first", T.firstSlot), ("tail", T.tail), ("plus", T.plusGlyph),
                              ("handleRadius", T.handleRadius), ("handleDrop", T.handleDrop),
                              ("handleReach", T.handleReach), ("handleStroke", T.handleStroke),
                              ("hoverScale", T.hoverScale), ("pickerWidth", T.pickerWidth),
                              ("pickerRow", T.pickerRow), ("pickerHeader", T.pickerHeader),
                              ("pickerInset", T.pickerInset), ("pickerDivider", T.pickerDivider),
                              ("pickerGap", T.pickerGap)] {
            rows.append(["const", name, f(value)].joined(separator: "\t"))
        }
        rows.append(["count", "defaultSlots", "\(T.defaultSlots)"].joined(separator: "\t"))
        rows.append(["count", "maxSlots", "\(T.maxSlots)"].joined(separator: "\t"))
        rows.append(["count", "maxCharacters", "\(T.maxCharacters)"].joined(separator: "\t"))
        for n in 1...T.maxSlots { rows.append(["height", "\(n)", f(T.height(slots: n))].joined(separator: "\t")) }
        for i in 0..<T.maxSlots { rows.append(["slot", "\(i)", f(T.slotCenter(i))].joined(separator: "\t")) }
        for (x, y, n) in [(28, 47, 2), (28, 19.9, 2), (28, 20, 2), (28, 73.9, 2), (28, 74, 2), (56, 47, 2), (56.1, 47, 2),
                          (-0.1, 47, 2), (28, 5, 2), (28, 155, 2), (10, 150, 5), (28, 263, 5), (28, 289.9, 5), (28, 290, 5)]
            as [(CGFloat, CGFloat, Int)] {
            let hit = T.slot(at: CGPoint(x: x, y: y), slots: n)
            rows.append(["hit", f(x), f(y), "\(n)", hit.map(String.init) ?? "-"].joined(separator: "\t"))
        }
        for (side, mirrored) in [("left", false), ("right", true)] {
            for h in [CGFloat(152), 314] {
                let a = T.handle(height: h, mirrored: mirrored)
                rows.append(["handle", side, f(h), f(a.center), f(a.radius), f(a.startDegrees), f(a.endDegrees),
                             a.clockwise ? "1" : "0"].joined(separator: "\t"))
                rows.append(["ink", side, f(h), f(T.handleInkBottom(height: h))].joined(separator: "\t"))
                for (ear, corner) in [(T.earRadius, T.cornerRadius), (CGFloat(0), CGFloat(14))] {
                    let o = T.outline(width: T.width, height: h, mirrored: mirrored, ear: ear, corner: corner)
                    rows.append((["outline", side, f(h), f(ear), f(corner)] + o.points.map(f)).joined(separator: "\t"))
                }
            }
        }
        for (r, d) in [(13, 1), (7, 0), (0, 0)] {
            let s = T.pickerSize(rows: r, dividers: d)
            rows.append(["picker", "\(r)", "\(d)", f(s.width), f(s.height)].joined(separator: "\t"))
        }
        let size = T.pickerSize(rows: 13, dividers: 1)
        for (side, mirrored) in [("left", false), ("right", true)] {
            for (slot, within) in [(3, CGRect(x: -600, y: -300, width: 1000, height: 900)),
                                   (3, CGRect(x: -600, y: 0, width: 1000, height: 300)),
                                   (1, CGRect(x: -600, y: -100, width: 1000, height: 460))] {
                let p = T.pickerOrigin(forSlot: slot, size: size, mirrored: mirrored, within: within)
                rows.append(["origin", side, "\(slot)", f(within.minX), f(within.minY), f(within.width), f(within.height),
                             f(p)].joined(separator: "\t"))
            }
        }
        for h in [CGFloat(10), 100, 200, 500, 1000] {
            rows.append(["maxfit", f(h), "\(T.maxSlots(fitting: h))"].joined(separator: "\t"))
        }
        let cases: [([String], [String], Bool)] = [
            ([], [], false),
            (["integration_mattermost"], ["x"], true),
            ([], ["a", "b", "c", "d", "e"], false),
            ((0..<20).map { "p\($0)" }, [], false),
            (["timer", "hydration"], ["a", "b"], true),
        ]
        for (pinned, chars, cue) in cases {
            let kinds = T.slots(pinned: pinned, characters: chars, cue: cue).map(\.key).joined(separator: ",")
            rows.append(["slots", pinned.isEmpty ? "-" : pinned.joined(separator: ","),
                         chars.isEmpty ? "-" : chars.joined(separator: ","), cue ? "1" : "0", kinds].joined(separator: "\t"))
        }
        // The same, with what a right-click put away and what a drag put in
        // order: the column answers both, so both sides have to agree on it.
        let arranged: [([String], [String], Bool, [String], [String])] = [
            (["a", "b"], ["x"], true, ["cue", "character:x"], []),
            (["a"], [], false, ["mochi"], []),
            (["a", "b"], [], true, [], ["pinned:b", "mochi", "cue", "pinned:a"]),
            (["a", "b"], [], false, [], ["pinned:b", "mochi"]),
            (["a"], [], false, [], ["cue", "pinned:gone", "pinned:a"]),
            (["a", "b"], ["x"], true, ["mochi"], ["pinned:b", "cue"]),
            ((0..<20).map { "p\($0)" }, [], true, ["mochi"], ["pinned:p9", "cue"]),
        ]
        for (pinned, chars, cue, hidden, order) in arranged {
            let kinds = T.slots(pinned: pinned, characters: chars, cue: cue,
                                hidden: hidden, order: order).map(\.key).joined(separator: ",")
            rows.append(["arranged", pinned.isEmpty ? "-" : pinned.joined(separator: ","),
                         chars.isEmpty ? "-" : chars.joined(separator: ","), cue ? "1" : "0",
                         hidden.isEmpty ? "-" : hidden.joined(separator: ","),
                         order.isEmpty ? "-" : order.joined(separator: ","), kinds].joined(separator: "\t"))
        }
        print(rows.joined(separator: "\n"))
    }
}
