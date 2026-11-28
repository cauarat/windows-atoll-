import CoreGraphics
import Foundation

/// Where the island sits on screen, and what that means inside the panel.
///
/// Three kinds of position. Six names put the island against the top or the
/// bottom edge of the display; a dock holds it against the left or right edge,
/// standing up as a tab; a dropped point puts it anywhere at all — see
/// `FreePoint` below. `IslandAnchor.resolve` turns any of them into the one shape
/// the window controller draws from, so nothing downstream has to know which it
/// was given.
///
/// A port of `windows/src/core/anchor.ts`, value for value, and kept that way by
/// `scripts/test-island-anchor.sh` — which runs the cases here, writes them to
/// `tests/fixtures/island-anchor.tsv`, and checks that the TypeScript and the
/// Rust answer the same. Free of AppKit on purpose, like `IslandScreenGeometry`
/// and `IslandDisplays`, so it can be compiled and asserted with no display
/// attached.
enum IslandAnchor {

    // MARK: – The kinds of position

    /// The island's own pinned edge for a bar: `.top` grows down, `.bottom` up.
    enum Edge: String, Sendable {
        case top, bottom
    }

    /// Where along that edge it sits.
    enum Align: String, Sendable {
        case left, centre, right
    }

    /// The side of the display a docked island stands against.
    enum Side: String, Sendable, CaseIterable {
        case left, right
    }

    /// A screen edge the island is pressed against: where its corners go square
    /// and bleed into the bezel.
    enum Bezel: String, Sendable {
        case top, bottom, left, right
    }

    /// What the resting island looks like: the notch's horizontal bar, or the
    /// tab a docked island stands up into.
    enum Form: String, Sendable {
        case bar, tab
    }

    /// Prefix of a dropped point, as written into the preference.
    static let freePrefix = "free:"

    /// The notch, which is where Mochi lives.
    ///
    /// Deliberately not the same default as the PC, where `anchor.ts` and
    /// `settings.rs` say bottom-right: there is no notch on a PC, so the island
    /// goes next to the clock where the notifications already are. Here the
    /// notch is the whole idea, and an island that starts anywhere else reads
    /// as a broken app rather than as a setting nobody chose.
    static let defaultPosition = "top-centre"

    /// The six names and what to call them, in the order Settings shows them.
    /// The same list as `POSITIONS` in windows/src/core/anchor.ts.
    static let presets: [(String, String)] = [
        ("top-left", "Top left"),
        ("top-centre", "Top centre"),
        ("top-right", "Top right"),
        ("bottom-left", "Bottom left"),
        ("bottom-centre", "Bottom centre"),
        ("bottom-right", "Bottom right"),
    ]

    /// The two docks and what to call them, after the six in Settings.
    static let docks: [(Side, String)] = [
        (.left, "Left edge"),
        (.right, "Right edge"),
    ]

    /// How near a spot a release still counts as aimed at it, in points.
    ///
    /// Around each of the six names it is the margin of the zone a drag lights
    /// up; along the top and bottom of the work area it is how close a dropped
    /// island has to be to press itself flush against the edge. Hugging an edge
    /// — square corners bleeding into the bezel, growing out of it — is most of
    /// what the island looks like, so it is worth a band this wide to land on.
    static let magnet: CGFloat = 48

    /// The sizes the arithmetic needs.
    ///
    /// `rest` is the resting bar, which is what a drop is aiming with — on a
    /// Mac that is the notch and its tail, which every display measures for
    /// itself, so it is passed in rather than written down. `tab` is the same
    /// island docked against a side of the screen and standing up.
    struct Metrics: Equatable, Sendable {
        var rest: CGSize
        var panel: CGSize
        var tab: CGSize

        init(rest: CGSize, panel: CGSize, tab: CGSize? = nil) {
            self.rest = rest
            self.panel = panel
            self.tab = tab ?? IslandAnchor.tabSize(barHeight: rest.height)
        }
    }

    /// The docked tab for a resting bar this tall: the bar stood on its end.
    ///
    /// As thick as the bar is tall — never under 32, because a tab is something
    /// a pointer aims at along the edge of the screen — and long enough for
    /// Mochi at the top and the bar's right-hand side below him.
    static func tabSize(barHeight h: CGFloat) -> CGSize {
        let t = max(32, h)
        return CGSize(width: t, height: 2 * t + 24)
    }

    /// Where a dropped island rests: its centre, as a fraction of the work area.
    ///
    /// Fractions, because the same pair on a screen of another size or another
    /// scale is the same place. Each display keeps its own position now, but a
    /// display that changes resolution still finds the island where it was put.
    struct FreePoint: Equatable, Sendable {
        var fx: CGFloat
        var fy: CGFloat
    }

    /// Where a docked island rests: the side, and the tab's centre as a fraction
    /// of the work area's height.
    struct DockPoint: Equatable, Sendable {
        var side: Side
        var fy: CGFloat
    }

    // MARK: – Reading and writing the preference

    /// Mirrors `edgeOf` in anchor.ts: anything unknown falls back to the default.
    ///
    /// A dock reads as `.bottom` here, and `align(of:)` reads it as `.right`.
    /// That is what an older build does with one — bottom-right, which is a
    /// place, rather than nowhere — so `resolve` asks about docks first.
    static func edge(of p: String) -> Edge {
        p.hasPrefix("top-") ? .top : .bottom
    }

    static func align(of p: String) -> Align {
        if p.hasSuffix("-left") { return .left }
        // Both spellings, so a hand-edited preference still works.
        if p.hasSuffix("-centre") || p.hasSuffix("-center") { return .centre }
        return .right
    }

    static func isFree(_ p: String) -> Bool { p.hasPrefix(freePrefix) }

    static func isDock(_ p: String) -> Bool { parseDock(p) != nil }

    /// `free:0.734,0.882` → the point. Anything malformed reads as not-free.
    static func parseFree(_ p: String) -> FreePoint? {
        guard p.hasPrefix(freePrefix) else { return nil }
        let parts = p.dropFirst(freePrefix.count).split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let fx = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let fy = Double(parts[1].trimmingCharacters(in: .whitespaces)),
              fx.isFinite, fy.isFinite
        else { return nil }
        return FreePoint(fx: CGFloat(min(max(fx, 0), 1)), fy: CGFloat(min(max(fy, 0), 1)))
    }

    /// `right:0.42` → the dock. Anything malformed reads as not-docked.
    static func parseDock(_ p: String) -> DockPoint? {
        for side in Side.allCases {
            let prefix = side.rawValue + ":"
            guard p.hasPrefix(prefix) else { continue }
            let rest = p.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            guard let fy = Double(rest), fy.isFinite else { return nil }
            return DockPoint(side: side, fy: CGFloat(min(max(fy, 0), 1)))
        }
        return nil
    }

    /// Four decimals: a point on an 8K display, and short enough to read in a file.
    /// Trailing zeros dropped, so the three ports write the same string.
    static func fraction(_ n: CGFloat) -> String {
        let v = (min(max(n, 0), 1) * 10_000).rounded() / 10_000
        return v == v.rounded() ? String(Int(v)) : String(Double(v))
    }

    static func formatFree(_ fx: CGFloat, _ fy: CGFloat) -> String {
        "\(freePrefix)\(fraction(fx)),\(fraction(fy))"
    }

    static func formatDock(_ side: Side, _ fy: CGFloat) -> String {
        "\(side.rawValue):\(fraction(fy))"
    }

    // MARK: – Placing a dropped island

    /// The screen edge a dropped point is near enough to hug, or nil out in the open.
    static func hug(fy: CGFloat, areaH: CGFloat, metrics: Metrics) -> Edge? {
        let y = fy * areaH
        if y - metrics.rest.height / 2 <= magnet { return .top }
        if areaH - (y + metrics.rest.height / 2) <= magnet { return .bottom }
        return nil
    }

    /// Panel origin and island offsets for a dropped point, in work-area points.
    ///
    /// Everything here is y-down from the work area's top-left, like the web and
    /// unlike AppKit — the three ports have to agree pixel for pixel, and the
    /// one flip at the call site is cheaper than three sets of arithmetic.
    struct FreeGeometry: Equatable, Sendable {
        /// Panel origin inside the work area.
        var winX: CGFloat
        var winY: CGFloat
        /// The island's resting centre x, inside the panel.
        var offX: CGFloat
        /// The island's pinned edge y, inside the panel.
        var offY: CGFloat
        /// Which of the island's own edges is pinned: `.top` grows down, `.bottom` up.
        var grow: Edge
    }

    /// The whole of free placement, as one function.
    ///
    /// The island grows away from the half it was dropped in, so a point near
    /// the bottom unfolds upward into the room that is there rather than off the
    /// screen. The panel is clamped to the work area; the island is then clamped
    /// inside the panel by `islandX`/`islandY`, which is what makes a wide view
    /// slide inward near an edge instead of hanging off it.
    ///
    /// Dropped near the top or the bottom, it is pressed all the way against
    /// that edge. It hugs it — square corners — so a few points of daylight
    /// under a square corner would read as a mistake rather than a choice.
    static func freeGeometry(
        fx: CGFloat, fy: CGFloat, areaW: CGFloat, areaH: CGFloat, metrics: Metrics,
    ) -> FreeGeometry {
        let halfW = metrics.rest.width / 2
        let halfH = metrics.rest.height / 2
        let cx = min(max(fx * areaW, halfW), max(halfW, areaW - halfW))
        var cy = min(max(fy * areaH, halfH), max(halfH, areaH - halfH))
        switch hug(fy: fy, areaH: areaH, metrics: metrics) {
        case .top?: cy = halfH
        case .bottom?: cy = max(halfH, areaH - halfH)
        case nil: break
        }
        let grow: Edge = cy < areaH / 2 ? .top : .bottom
        let edgeY = grow == .top ? cy - halfH : cy + halfH
        let winX = fit(cx - metrics.panel.width / 2, area: areaW, size: metrics.panel.width)
        let rawY = grow == .top ? edgeY : edgeY - metrics.panel.height
        let winY = fit(rawY, area: areaH, size: metrics.panel.height)
        return FreeGeometry(winX: winX, winY: winY, offX: cx - winX, offY: edgeY - winY, grow: grow)
    }

    /// A panel larger than the display pins to the near corner rather than drifting.
    private static func fit(_ v: CGFloat, area: CGFloat, size: CGFloat) -> CGFloat {
        size >= area ? 0 : min(max(v, 0), area - size)
    }

    // MARK: – Placing a docked island

    /// Panel origin and the tab's place inside it, in work-area points, y-down.
    struct DockGeometry: Equatable, Sendable {
        var side: Side
        /// Panel origin inside the work area.
        var winX: CGFloat
        var winY: CGFloat
        /// The bezel's x inside the panel: 0 on the left, the work area's right
        /// edge on the right. What the island is pressed against.
        var edgeX: CGFloat
        /// The tab's centre y, inside the panel.
        var offY: CGFloat
    }

    /// The whole of docking, as one function.
    ///
    /// The panel stands against the bezel and is centred on the tab, clamped to
    /// the work area. An island that opens from a dock opens out of the edge
    /// and is centred on the tab, so a card is beside the hand that reached for
    /// it rather than at the top of the screen.
    static func dockGeometry(
        side: Side, fy: CGFloat, areaW: CGFloat, areaH: CGFloat, metrics: Metrics,
    ) -> DockGeometry {
        let half = metrics.tab.height / 2
        let cy = min(max(fy * areaH, half), max(half, areaH - half))
        let winX: CGFloat = side == .left
            ? 0 : fit(areaW - metrics.panel.width, area: areaW, size: metrics.panel.width)
        let winY = fit(cy - metrics.panel.height / 2, area: areaH, size: metrics.panel.height)
        let edgeX: CGFloat = side == .left ? 0 : min(metrics.panel.width, areaW - winX)
        return DockGeometry(side: side, winX: winX, winY: winY, edgeX: edgeX, offY: cy - winY)
    }

    // MARK: – What the island reads

    /// A position resolved against a display: the one shape the island draws from.
    struct Resolved: Equatable, Sendable {
        /// The island's own pinned edge. `.top` grows down, `.bottom` grows up.
        /// Meaningless for a dock, which grows out of the side.
        var edge: Edge
        var align: Align
        /// The top or bottom screen edge it is pressed against, or nil.
        var hug: Edge?
        /// Set for a dropped point; nil for one of the six names.
        var free: FreeGeometry?
        /// Set for a dock; nil otherwise.
        var dock: DockGeometry? = nil
    }

    /// Resolves a stored position against the work area it will be placed in.
    ///
    /// The area is only read for a dropped point and a dock, so the six names
    /// still answer before any display has been measured.
    static func resolve(
        _ p: String, areaW: CGFloat, areaH: CGFloat, metrics: Metrics,
    ) -> Resolved {
        if let d = parseDock(p) {
            let g = dockGeometry(side: d.side, fy: d.fy, areaW: areaW, areaH: areaH, metrics: metrics)
            return Resolved(edge: .top, align: d.side == .left ? .left : .right,
                            hug: nil, free: nil, dock: g)
        }
        guard let pt = parseFree(p) else {
            let e = edge(of: p)
            return Resolved(edge: e, align: align(of: p), hug: e, free: nil)
        }
        let free = freeGeometry(fx: pt.fx, fy: pt.fy, areaW: areaW, areaH: areaH, metrics: metrics)
        return Resolved(
            edge: free.grow,
            align: .centre,
            hug: hug(fy: pt.fy, areaH: areaH, metrics: metrics),
            free: free)
    }

    /// A docked island rests as a tab; everywhere else as the bar.
    static func form(_ a: Resolved) -> Form { a.dock == nil ? .bar : .tab }

    /// The bezel whose corners go square, or nil out in the open. The twin of
    /// `radiusCss` in anchor.ts.
    static func squareEdge(_ a: Resolved) -> Bezel? {
        if let d = a.dock { return d.side == .left ? .left : .right }
        switch a.hug {
        case .top?: return .top
        case .bottom?: return .bottom
        case nil: return nil
        }
    }

    /// Island x inside the panel, for an island `w` wide.
    static func islandX(_ a: Resolved, w: CGFloat, metrics: Metrics) -> CGFloat {
        if let d = a.dock {
            return d.side == .left ? d.edgeX : max(0, d.edgeX - w)
        }
        if let free = a.free {
            return min(max(free.offX - w / 2, 0), max(0, metrics.panel.width - w))
        }
        switch a.align {
        case .left:   return 0
        case .centre: return (metrics.panel.width - w) / 2
        case .right:  return metrics.panel.width - w
        }
    }

    /// Island y inside the panel, y-down, for an island `h` tall.
    ///
    /// At the bottom this is rewritten as `h` changes, which is what makes the
    /// island grow upward out of the edge and retract back into it. A dock keeps
    /// the island centred on its tab as it grows, inside the panel.
    static func islandY(_ a: Resolved, h: CGFloat, metrics: Metrics) -> CGFloat {
        if let d = a.dock {
            return min(max(d.offY - h / 2, 0), max(0, metrics.panel.height - h))
        }
        if let free = a.free {
            let y = a.edge == .top ? free.offY : free.offY - h
            return min(max(y, 0), max(0, metrics.panel.height - h))
        }
        return a.edge == .top ? 0 : metrics.panel.height - h
    }

    // MARK: – On the screen

    /// What differs between the platforms about where a named position sits.
    struct Rules: Equatable, Sendable {
        /// Top positions placed against the screen's own top edge rather than
        /// the work area's. On a Mac that is the notch alone: anywhere else
        /// along the top, the resting bar would sit over the menus and the
        /// status items. A PC has no menu bar, so all three.
        var topOverFrame: [Align]
        /// Kept between a bottom position and the bottom of the work area.
        var bottomGap: CGFloat

        static let mac = Rules(topOverFrame: [.centre], bottomGap: 0)
        static let pc = Rules(topOverFrame: [.left, .centre, .right], bottomGap: 2)
    }

    /// The panel's origin on the screen for a stored position.
    ///
    /// `screen` is the display's size and `work` its work area inside it, both
    /// y-down from the display's own top-left; the answer is in the same space.
    /// The window controller flips it once for AppKit.
    static func panelOrigin(
        _ p: String, screen: CGSize, work: CGRect, metrics: Metrics, rules: Rules,
    ) -> CGPoint {
        let a = resolve(p, areaW: work.width, areaH: work.height, metrics: metrics)
        if let d = a.dock { return CGPoint(x: work.minX + d.winX, y: work.minY + d.winY) }
        if let f = a.free { return CGPoint(x: work.minX + f.winX, y: work.minY + f.winY) }
        let area = a.edge == .top && rules.topOverFrame.contains(a.align)
            ? CGRect(origin: .zero, size: screen) : work
        let x: CGFloat
        switch a.align {
        case .left:   x = area.minX
        case .centre: x = area.midX - metrics.panel.width / 2
        case .right:  x = area.maxX - metrics.panel.width
        }
        let y = a.edge == .top ? area.minY : area.maxY - rules.bottomGap - metrics.panel.height
        return CGPoint(x: x, y: y)
    }

    /// Where the resting island sits on the screen for a stored position — what
    /// a zone outlines and what a drop lands on. Same space as `panelOrigin`.
    static func restingRect(
        _ p: String, screen: CGSize, work: CGRect, metrics: Metrics, rules: Rules,
    ) -> CGRect {
        let a = resolve(p, areaW: work.width, areaH: work.height, metrics: metrics)
        let o = panelOrigin(p, screen: screen, work: work, metrics: metrics, rules: rules)
        let size = a.dock == nil ? metrics.rest : metrics.tab
        return CGRect(x: o.x + islandX(a, w: size.width, metrics: metrics),
                      y: o.y + islandY(a, h: size.height, metrics: metrics),
                      width: size.width, height: size.height)
    }

    // MARK: – Where a drop lands

    /// A place a drag can be let go of to land somewhere exact.
    struct DropZone: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case preset(String)
            case dock(Side)
        }
        var kind: Kind
        /// The area a release snaps from — what the overlay outlines.
        var rect: CGRect
        /// Where the island lands. A dock's is at the middle of its side; the
        /// real spot follows the pointer up and down the strip.
        var landing: CGRect
    }

    /// The zones a drag lights up on one display.
    ///
    /// Built from `restingRect`, so a zone is exactly where its island would
    /// land and the overlay can never point at a spot the drop does not reach.
    /// The six names get their landing spot and `magnet` around it; the two
    /// docks get strips down the sides of the work area, between the corners.
    static func zones(
        screen: CGSize, work: CGRect, metrics: Metrics, rules: Rules,
    ) -> [DropZone] {
        let bounds = CGRect(origin: .zero, size: screen)
        var out: [DropZone] = presets.map { name, _ in
            let land = restingRect(name, screen: screen, work: work, metrics: metrics, rules: rules)
            return DropZone(kind: .preset(name),
                            rect: land.insetBy(dx: -magnet, dy: -magnet).intersection(bounds),
                            landing: land)
        }
        let tops = out.filter { if case .preset(let n) = $0.kind { return edge(of: n) == .top }; return false }
        let bottoms = out.filter { if case .preset(let n) = $0.kind { return edge(of: n) == .bottom }; return false }
        let from = tops.map(\.rect.maxY).max() ?? work.minY
        let to = bottoms.map(\.rect.minY).min() ?? work.maxY
        let stripW = metrics.tab.width + magnet
        for side in Side.allCases {
            let x = side == .left ? work.minX : work.maxX - stripW
            out.append(DropZone(
                kind: .dock(side),
                rect: CGRect(x: x, y: from, width: stripW, height: max(0, to - from)),
                landing: restingRect(formatDock(side, 0.5), screen: screen, work: work,
                                     metrics: metrics, rules: rules)))
        }
        return out
    }

    /// The zone under the pointer, or nil out in the open. Where two overlap —
    /// a narrow display — the one whose landing spot is nearest wins.
    static func zone(at p: CGPoint, in zones: [DropZone]) -> DropZone? {
        func d(_ z: DropZone) -> CGFloat {
            hypot(z.landing.midX - p.x, z.landing.midY - p.y)
        }
        return zones.filter { $0.rect.contains(p) }.min { d($0) < d($1) }
    }

    /// What a release stores.
    ///
    /// The zone under the pointer when there is one — the pointer, because that
    /// is what the zone lit up for — and otherwise the place the island's resting
    /// centre was carried to, as a fraction of the work area. Same space as
    /// `panelOrigin`.
    static func dropPosition(
        pointer: CGPoint, centre: CGPoint,
        screen: CGSize, work: CGRect, metrics: Metrics, rules: Rules,
    ) -> String {
        if let z = zone(at: pointer, in: zones(screen: screen, work: work,
                                                metrics: metrics, rules: rules)) {
            switch z.kind {
            case .preset(let name):
                return name
            case .dock(let side):
                guard work.height > 0 else { return formatDock(side, 0.5) }
                let half = metrics.tab.height / 2 / work.height
                let fy = (pointer.y - work.minY) / work.height
                return formatDock(side, min(max(fy, half), max(half, 1 - half)))
            }
        }
        let fx = work.width > 0 ? (centre.x - work.minX) / work.width : 0.5
        let fy = work.height > 0 ? (centre.y - work.minY) / work.height : 0.5
        return formatFree(fx, fy)
    }
}
