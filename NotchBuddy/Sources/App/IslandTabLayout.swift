import CoreGraphics
import Foundation

/// The docked tab, laid out: the island resting against a side of the screen,
/// drawn the way OpenBot hangs its dock off an edge.
///
/// A column of 34 pt slots on the tab's midline — Mochi on top, then whatever
/// is pinned, then a "+" — between two shoulders that melt into the bezel: a
/// concave ear where the black leaves the screen edge, a short straight, a
/// convex corner into the inner side. Under the bottom tip, a handle that
/// curls the same way as that shoulder.
///
/// Every number the tab is drawn from lives here, once. Island-local and
/// y-down, with the bezel at x = 0; a right dock is the mirror image, which
/// `mirrored` hands back. Pure, so it is asserted headlessly and so
/// `windows/src/core/tab.ts` and `windows/src-tauri/src/tab.rs` can be held to
/// the same table (`tests/fixtures/island-tab.tsv`).
enum IslandTabLayout {

    // MARK: – The numbers

    /// How wide the tab is: a disc and its margins.
    static let width: CGFloat = 56
    /// A slot's disc — the ring's buttons are the same size (`IslandEdgeLayout.diameter`).
    static let disc: CGFloat = 34
    /// Between two discs.
    static let gap: CGFloat = 20
    /// From one slot's centre to the next.
    static var pitch: CGFloat { disc + gap }
    /// The concave ear where the outline leaves the bezel.
    static let earRadius: CGFloat = 17
    /// The convex corner into the inner side.
    static let cornerRadius: CGFloat = 20
    /// How deep each shoulder is: the ear and the corner, one above the other.
    static var shoulder: CGFloat { earRadius + cornerRadius }
    /// The first slot's centre, below the top tip.
    static let firstSlot: CGFloat = 47
    /// Full-width body kept below the last slot's centre, before the shoulder.
    static let tail: CGFloat = 14
    /// The "+" glyph, a thin plus with no disc.
    static let plusGlyph: CGFloat = 10
    /// Mochi and the "+": what the tab holds with nothing pinned.
    static let defaultSlots = 2
    /// More than this and the tab outgrows any screen worth docking to.
    static let maxSlots = 12
    /// The other characters, when they are shown: the same four the bar's mini grid keeps.
    static let maxCharacters = 4
    /// The handle: a quarter arc under the bottom tip.
    static let handleRadius: CGFloat = 22
    /// Its centre is this far under the bottom tip.
    static let handleDrop: CGFloat = 17
    /// The band kept under the tab for the handle — `IslandGrab.handleReach`.
    static let handleReach: CGFloat = 24
    /// The stroke the handle is drawn with.
    static let handleStroke: CGFloat = 4
    /// A disc under the pointer grows by this much.
    static let hoverScale: CGFloat = 1.08
    /// How much of a mini's big eyes a character keeps on the tab: at 34 pt he
    /// is no pill of the bar (`BotEngine.eyeTrim`).
    static let eyeTrim: CGFloat = 0.78

    /// The card the "+" opens: pin or unpin anything the ring can hold.
    static let pickerWidth: CGFloat = 220
    static let pickerRow: CGFloat = 28
    static let pickerHeader: CGFloat = 24
    static let pickerInset: CGFloat = 8
    static let pickerDivider: CGFloat = 9
    static let pickerGap: CGFloat = 10

    // MARK: – Height and slots

    /// How tall a tab with this many slots is, the "+" counted, tip to tip.
    static func height(slots n: Int) -> CGFloat {
        let n = min(max(n, 1), maxSlots)
        return firstSlot + pitch * CGFloat(n - 1) + tail + shoulder
    }

    static func size(slots n: Int) -> CGSize {
        CGSize(width: width, height: height(slots: n))
    }

    /// The most slots a tab can hold on a work area this tall, its handle included.
    static func maxSlots(fitting h: CGFloat) -> Int {
        var n = 1
        while n < maxSlots && height(slots: n + 1) + handleReach <= h { n += 1 }
        return n
    }

    static func slotCenter(_ i: Int) -> CGPoint {
        CGPoint(x: width / 2, y: firstSlot + pitch * CGFloat(i))
    }

    static func slotRect(_ i: Int) -> CGRect {
        let c = slotCenter(i)
        return CGRect(x: c.x - disc / 2, y: c.y - disc / 2, width: disc, height: disc)
    }

    /// Which slot an island-local point is on, across the tab's whole width
    /// and half a pitch above and below the slot's centre. The shoulders are
    /// nobody's.
    static func slot(at p: CGPoint, slots n: Int) -> Int? {
        guard n > 0, p.x >= 0, p.x <= width else { return nil }
        let half = pitch / 2
        for i in 0..<min(n, maxSlots) {
            let cy = slotCenter(i).y
            if p.y >= cy - half && p.y < cy + half { return i }
        }
        return nil
    }

    // MARK: – The outline

    /// The eight points the outline turns at, for a tab this size. Named so
    /// the ports can be compared on them rather than on the curves between.
    struct Outline: Equatable {
        /// Where the ear leaves the bezel, top.
        var topTip: CGPoint
        /// Where the top ear ends and the straight begins.
        var topEarEnd: CGPoint
        /// Where the straight ends and the corner begins.
        var topStraightEnd: CGPoint
        /// Where the corner meets the inner side.
        var topCornerEnd: CGPoint
        var bottomCornerStart: CGPoint
        var bottomStraightStart: CGPoint
        var bottomEarStart: CGPoint
        var bottomTip: CGPoint
        var points: [CGPoint] {
            [topTip, topEarEnd, topStraightEnd, topCornerEnd,
             bottomCornerStart, bottomStraightStart, bottomEarStart, bottomTip]
        }
    }

    /// The turning points of an outline with these radii. `ear` and `corner`
    /// are taken as given, so the shape can be drawn part-way between today's
    /// square-against-the-bezel rectangle (ear 0, corner 14) and the tab.
    static func outline(width w: CGFloat, height h: CGFloat, mirrored: Bool,
                        ear: CGFloat = earRadius, corner: CGFloat = cornerRadius) -> Outline {
        let d = ear + corner
        let x: (CGFloat) -> CGFloat = mirrored ? { w - $0 } : { $0 }
        return Outline(
            topTip: CGPoint(x: x(0), y: 0),
            topEarEnd: CGPoint(x: x(ear), y: ear),
            topStraightEnd: CGPoint(x: x(w - corner), y: ear),
            topCornerEnd: CGPoint(x: x(w), y: d),
            bottomCornerStart: CGPoint(x: x(w), y: h - d),
            bottomStraightStart: CGPoint(x: x(w - corner), y: h - ear),
            bottomEarStart: CGPoint(x: x(ear), y: h - ear),
            bottomTip: CGPoint(x: x(0), y: h))
    }

    /// The outline as a path. Built for a left dock and mirrored for a right
    /// one, so the two can never disagree.
    ///
    /// Angles are CoreGraphics' in a y-down space: `clockwise: true` walks the
    /// angle down, which is what `IslandShape` has always passed for its corners.
    static func outlinePath(width w: CGFloat, height h: CGFloat, mirrored: Bool,
                            ear: CGFloat = earRadius, corner: CGFloat = cornerRadius) -> CGPath {
        let ear = max(0, min(ear, w / 2, h / 2)), corner = max(0, min(corner, w / 2, h / 2))
        let o = outline(width: w, height: h, mirrored: false, ear: ear, corner: corner)
        let p = CGMutablePath()
        p.move(to: o.topTip)
        if ear > 0 {
            p.addArc(center: CGPoint(x: ear, y: 0), radius: ear,
                     startAngle: .pi, endAngle: .pi / 2, clockwise: true)
        }
        p.addLine(to: o.topStraightEnd)
        if corner > 0 {
            p.addArc(center: CGPoint(x: w - corner, y: ear + corner), radius: corner,
                     startAngle: 3 * .pi / 2, endAngle: 0, clockwise: false)
        }
        p.addLine(to: o.bottomCornerStart)
        if corner > 0 {
            p.addArc(center: CGPoint(x: w - corner, y: h - ear - corner), radius: corner,
                     startAngle: 0, endAngle: .pi / 2, clockwise: false)
        }
        p.addLine(to: o.bottomEarStart)
        if ear > 0 {
            p.addArc(center: CGPoint(x: ear, y: h), radius: ear,
                     startAngle: 3 * .pi / 2, endAngle: .pi, clockwise: true)
        }
        p.closeSubpath()
        guard mirrored else { return p }
        var flip = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)
        return p.copy(using: &flip) ?? p
    }

    // MARK: – The ears a bar or a card grows against its bezel

    /// Where a bar or a card meets its bezel it keeps its whole rectangle and
    /// grows two ears outside it: concave fillets of this radius at its two
    /// corners on the bezel, so the black flows into the edge instead of
    /// meeting it square — the prototype's `#island::before/::after`, 14 pt.
    /// The tab alone wears the dock's shoulders (`outlinePath`) instead.
    static let bezelEar: CGFloat = 14

    /// The two ears for a rectangle `w` by `h` against `bezel`, as closed
    /// subpaths outside it, island-local. Built against the top; the others
    /// are this turned.
    ///
    /// They wind the way the rectangle does, and are turned and never mirrored
    /// so that they always do. Where an ear and the rectangle share a pixel, a
    /// fill adds up how much of it each covers; wound against each other the two
    /// cancel instead, and a hair of nothing is left down the join.
    static func earsPath(width w: CGFloat, height h: CGFloat, bezel: IslandAnchor.Bezel,
                         ear e: CGFloat = bezelEar) -> CGPath {
        let p = CGMutablePath()
        guard e > 0 else { return p }
        let l = bezel == .top || bezel == .bottom ? w : h
        // The left ear: the fillet between the bezel, the left edge and the
        // circle at (-e, e). Angles are CoreGraphics' in a y-down space.
        p.move(to: CGPoint(x: -e, y: 0))
        p.addLine(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: 0, y: e))
        p.addArc(center: CGPoint(x: -e, y: e), radius: e,
                 startAngle: 2 * .pi, endAngle: 3 * .pi / 2, clockwise: true)
        p.closeSubpath()
        // The right ear, the same the other way round.
        p.move(to: CGPoint(x: l, y: 0))
        p.addLine(to: CGPoint(x: l + e, y: 0))
        p.addArc(center: CGPoint(x: l + e, y: e), radius: e,
                 startAngle: 3 * .pi / 2, endAngle: .pi, clockwise: true)
        p.closeSubpath()
        var t: CGAffineTransform
        switch bezel {
        case .top:    return p
        case .bottom: t = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case .left:   t = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: h)
        case .right:  t = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: w, ty: 0)
        }
        return p.copy(using: &t) ?? p
    }

    // MARK: – The handle

    /// An arc, as `Path.addArc` takes one in a y-down view: `clockwise` walks
    /// the angle down.
    struct Arc: Equatable {
        var center: CGPoint
        var radius: CGFloat
        var startDegrees: CGFloat
        var endDegrees: CGFloat
        var clockwise: Bool
    }

    /// The handle under a tab this tall: from the top of its circle, on the
    /// midline just above the bottom tip, round to the circle's bezel-side
    /// point — curling toward the bezel and up, the way the shoulder above it
    /// does.
    static func handle(height h: CGFloat, mirrored: Bool) -> Arc {
        let cx = mirrored ? width - width / 2 : width / 2
        return Arc(center: CGPoint(x: cx, y: h + handleDrop), radius: handleRadius,
                   startDegrees: 270, endDegrees: mirrored ? 360 : 180, clockwise: !mirrored)
    }

    /// Where the handle's ink stops, below the bottom tip: inside `handleReach`.
    static func handleInkBottom(height h: CGFloat) -> CGFloat {
        h + handleDrop + handleStroke / 2
    }

    // MARK: – The picker

    static func pickerSize(rows: Int, dividers: Int) -> CGSize {
        CGSize(width: pickerWidth,
               height: pickerInset * 2 + pickerHeader
                   + pickerRow * CGFloat(max(0, rows)) + pickerDivider * CGFloat(max(0, dividers)))
    }

    /// Where the picker goes, island-local: beside the tab, `pickerGap` off its
    /// inner side, centred on the slot that opened it, and kept inside `within`
    /// (the work area, in the same coordinates).
    static func pickerOrigin(forSlot i: Int, size: CGSize, mirrored: Bool, within: CGRect) -> CGPoint {
        let x = mirrored ? -size.width - pickerGap : width + pickerGap
        var y = slotCenter(i).y - size.height / 2
        y = min(y, within.maxY - size.height)
        y = max(y, within.minY)
        return CGPoint(x: x, y: y)
    }

    // MARK: – What the slots hold

    enum Slot: Equatable, Sendable {
        /// The tab's own character: the focused task's, or the one chosen for it.
        case mochi
        /// The focus timer or the glass of water, while one is waiting.
        case cue
        /// Another task's character, when every character is shown.
        case character(String)
        /// A pinned button: a pill id or an `IslandEdgeAction`.
        case pinned(String)
        /// The "+".
        case add

        var key: String {
            switch self {
            case .mochi: return "mochi"
            case .cue: return "cue"
            case .character(let id): return "character:" + id
            case .pinned(let id): return "pinned:" + id
            case .add: return "add"
            }
        }
    }

    /// Whether a slot can be taken off the tab with a right-click, and put
    /// back by its row in the "+" card: everything but the "+" itself, which
    /// is the way back.
    static func removable(_ slot: Slot) -> Bool { slot != .add }

    /// The column, top to bottom: Mochi, the cue if one waits, the other
    /// characters, what is pinned, the "+". Never more than `maxSlots`, and
    /// the "+" is always last — what is cut is cut from before it.
    ///
    /// `hidden` is what was right-clicked off the tab, by slot key; `order`
    /// is the column as it was last dragged into shape, also by key. A pinned
    /// button that is taken off is taken out of `pinned` instead, so its tick
    /// goes out of the "+" card with it.
    static func slots(pinned: [String], characters: [String], cue: Bool,
                      hidden: [String] = [], order: [String] = []) -> [Slot] {
        var out: [Slot] = [.mochi]
        if cue { out.append(.cue) }
        out += characters.prefix(maxCharacters).map(Slot.character)
        out += pinned.map(Slot.pinned)
        if !hidden.isEmpty {
            let away = Set(hidden)
            out = out.filter { !away.contains($0.key) }
        }
        out = ordered(out, by: order)
        if out.count > maxSlots - 1 { out = Array(out.prefix(maxSlots - 1)) }
        out.append(.add)
        return out
    }

    /// The column in the order it was dragged into: what `order` names, in
    /// its order, then everything it has never seen — a button pinned since
    /// the last drag, a task that has just started — at the end, where a
    /// freshly pinned button has always gone.
    static func ordered(_ slots: [Slot], by order: [String]) -> [Slot] {
        guard !order.isEmpty else { return slots }
        var rest = slots
        var out: [Slot] = []
        for key in order {
            guard let i = rest.firstIndex(where: { $0.key == key }) else { continue }
            out.append(rest.remove(at: i))
        }
        return out + rest
    }

    // MARK: – Moving a button along the column
    //
    // A dock's buttons are arranged on the dock: press one, drag it up or
    // down, let go. Every slot but the "+" can be moved — Mochi, the cue, a
    // character, a pinned button — and none of them can pass the "+", which
    // is always last.

    /// The run a button can be dragged along: the whole column above the "+",
    /// or nil with fewer than two in it — one button has nowhere to go, so a
    /// press on it carries the tab as a press on any other slot does.
    static func movableRange(in slots: [Slot]) -> Range<Int>? {
        let n = slots.count - (slots.last == .add ? 1 : 0)
        return n > 1 ? 0..<n : nil
    }

    /// A button on the move: the slot it came from, where its centre is now
    /// (island-local, y down), and the slot it would land in.
    struct Drag: Equatable, Sendable {
        var from: Int
        var y: CGFloat
        var to: Int
    }

    /// The slot a dragged button lands in: the one of the run whose centre is
    /// nearest `y`, never outside it.
    static func dropIndex(y: CGFloat, run: Range<Int>) -> Int {
        let first = slotCenter(run.lowerBound).y
        let i = run.lowerBound + Int(((y - first) / pitch).rounded())
        return min(max(i, run.lowerBound), run.upperBound - 1)
    }

    /// Where the dragged button's centre draws: under the pointer, kept
    /// within half a pitch of the run's ends so it never leaves the column.
    static func dragY(_ y: CGFloat, run: Range<Int>) -> CGFloat {
        min(max(y, slotCenter(run.lowerBound).y - pitch / 2), slotCenter(run.upperBound - 1).y + pitch / 2)
    }

    /// The slot each entry of the column draws in while one is dragged: the
    /// ones between where it came from and where it would land step aside by
    /// one, the rest stay. The dragged one answers `to`, but draws at `y`.
    static func drawnIndex(_ i: Int, drag: Drag) -> Int {
        if i == drag.from { return drag.to }
        if drag.from < drag.to && i > drag.from && i <= drag.to { return i - 1 }
        if drag.to < drag.from && i >= drag.to && i < drag.from { return i + 1 }
        return i
    }

    /// The list after the drop — the column's keys, or any list laid along
    /// `run`. `from` and `to` are slots of the column; `run` says where the
    /// list starts in it.
    static func reordered(_ list: [String], from: Int, to: Int, run: Range<Int>) -> [String] {
        let a = from - run.lowerBound
        let b = to - run.lowerBound
        guard a != b, list.indices.contains(a), list.indices.contains(b) else { return list }
        var next = list
        let item = next.remove(at: a)
        next.insert(item, at: b)
        return next
    }

    /// The id a pinned slot's key carries, or nil for any other key: the way
    /// back from a column of keys to the pinned list.
    static func pinnedID(ofKey key: String) -> String? {
        let mark = "pinned:"
        return key.hasPrefix(mark) ? String(key.dropFirst(mark.count)) : nil
    }
}
