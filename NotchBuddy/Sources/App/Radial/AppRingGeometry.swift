import CoreGraphics
import Foundation

/// Where everything on the app ring sits, and which slot a flick means.
///
/// Pure — no AppKit — so the tests and the Windows twin check every number.
///
/// Conventions, the same everywhere the ring is drawn or aimed:
/// - angles in radians, clockwise from 12 o'clock;
/// - vectors in a y-down frame (SwiftUI's, and the event tap's), so a slot at
///   3 o'clock sits at (+r, 0) and one at 6 o'clock at (0, +r).
struct AppRingGeometry: Equatable, Sendable {
    let tier: Int
    let radius: CGFloat

    init(slotCount: Int) {
        let t = Self.tier(for: slotCount)
        tier = t
        radius = max(AppRingCatalog.minRadius,
                     CGFloat(t) * AppRingCatalog.slotPitch / (2 * .pi))
    }

    /// The smallest tier that holds `count`, capped at the largest.
    static func tier(for count: Int) -> Int {
        AppRingCatalog.tiers.first { $0 >= count } ?? AppRingCatalog.maxSlots
    }

    var inner: CGFloat { radius - AppRingCatalog.bandWidth / 2 }
    var outer: CGFloat { radius + AppRingCatalog.bandWidth / 2 }
    var step: Double { 2 * .pi / Double(tier) }

    func angle(ofSlot i: Int) -> Double { Double(i) * step }

    static func offset(angle: Double, distance: CGFloat) -> CGVector {
        CGVector(dx: distance * CGFloat(sin(angle)), dy: -distance * CGFloat(cos(angle)))
    }

    /// A slot's centre. A magnified icon grows outward from the ring's inner
    /// edge, the way a Dock icon grows up from the Dock.
    func center(ofSlot i: Int, scale: CGFloat = 1) -> CGVector {
        Self.offset(angle: angle(ofSlot: i),
                    distance: radius + (scale - 1) * AppRingCatalog.iconSize / 2)
    }

    func runningDot(ofSlot i: Int) -> CGVector {
        Self.offset(angle: angle(ofSlot: i), distance: radius - AppRingCatalog.runningDotInset)
    }

    func marker(ofSlot i: Int) -> CGVector {
        Self.offset(angle: angle(ofSlot: i), distance: inner - AppRingCatalog.markerInset)
    }

    /// Where the separator crosses the band: half a slot before the first slot
    /// of the group anchored at the end.
    func separatorAngle(endCount: Int) -> Double? {
        guard endCount > 0, endCount < tier else { return nil }
        return Double(tier - endCount) * step - step / 2
    }

    // MARK: Aiming

    /// The angle of a vector, clockwise from 12 o'clock, in [0, 2π).
    static func angle(of v: CGVector) -> Double {
        var a = atan2(Double(v.dx), Double(-v.dy))
        if a < 0 { a += 2 * .pi }
        return a
    }

    static func length(_ v: CGVector) -> CGFloat { hypot(v.dx, v.dy) }

    static func angularGap(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 2 * .pi)
        return min(d, 2 * .pi - d)
    }

    /// The occupied slot nearest an angle. Ties go to the lower index, so the
    /// answer never depends on floating-point noise.
    func nearestSlot(to a: Double, occupied: [Bool]) -> Int? {
        var best: Int?
        var bestGap = Double.infinity
        for i in 0..<min(tier, occupied.count) where occupied[i] {
            let gap = Self.angularGap(a, angle(ofSlot: i))
            if gap < bestGap - 1e-9 {
                best = i
                bestGap = gap
            }
        }
        return best
    }

    /// The slot a flick means: past the dead zone, the occupied slot nearest
    /// the direction of travel. `v` runs from where the trigger was pressed.
    func aim(_ v: CGVector, occupied: [Bool]) -> Int? {
        guard Self.length(v) > AppRingCatalog.deadZone else { return nil }
        return nearestSlot(to: Self.angle(of: v), occupied: occupied)
    }

    /// Hovering in click mode: measured from the ring's centre, out to a
    /// little past its edge.
    func hover(_ fromCenter: CGVector, occupied: [Bool]) -> Int? {
        let d = Self.length(fromCenter)
        guard d > AppRingCatalog.deadZone, d < outer + AppRingCatalog.stickyReach else { return nil }
        return nearestSlot(to: Self.angle(of: fromCenter), occupied: occupied)
    }

    /// Far enough past the ring that letting go means "never mind".
    func isBeyondCancel(_ fromCenter: CGVector) -> Bool {
        Self.length(fromCenter) > outer + AppRingCatalog.cancelBeyond
    }

    // MARK: Magnification

    /// Slots apart, the short way round.
    func slotDistance(_ i: Int, _ j: Int) -> Int {
        let d = abs(i - j) % tier
        return min(d, tier - d)
    }

    /// The Dock's magnification: the target at `targetScale`, its neighbours
    /// on a wave that dies out within two slots.
    func scale(ofSlot i: Int, target: Int?) -> CGFloat {
        guard let t = target else { return 1 }
        let d = Double(slotDistance(i, t))
        let wave = exp(-pow(d / AppRingCatalog.waveWidth, 2))
        return 1 + (AppRingCatalog.targetScale - 1) * CGFloat(wave)
    }

    // MARK: Fans

    /// Item centres on an arc outside the ring, centred on `anchor`.
    func fanArc(anchor: Double, count: Int, item: CGSize) -> [CGVector] {
        guard count > 0 else { return [] }
        let rf = outer + AppRingCatalog.fanGap + item.height / 2
        let pitch = Double((item.width + AppRingCatalog.fanItemGap) / rf)
        return (0..<count).map { k in
            Self.offset(angle: anchor + (Double(k) - Double(count - 1) / 2) * pitch, distance: rf)
        }
    }

    /// The fan item a pointer means, by angle, once it is past the ring.
    func fanHover(_ fromCenter: CGVector, anchor: Double, count: Int, item: CGSize) -> Int? {
        guard count > 0, Self.length(fromCenter) > outer else { return nil }
        let rf = outer + AppRingCatalog.fanGap + item.height / 2
        let pitch = Double((item.width + AppRingCatalog.fanItemGap) / rf)
        let a = Self.angle(of: fromCenter)
        var best: Int?
        var bestGap = Double.infinity
        for k in 0..<count {
            let ak = anchor + (Double(k) - Double(count - 1) / 2) * pitch
            let gap = Self.angularGap(a, ak)
            if gap < bestGap - 1e-9 {
                best = k
                bestGap = gap
            }
        }
        // Past the last item by more than half a pitch is not "the last item".
        return bestGap <= pitch * 0.75 ? best : nil
    }

    /// Half the side of the square the panel draws in: the ring, a fan of
    /// window tiles, the magnified icons and a margin for their shadows.
    var reach: CGFloat { outer + AppRingCatalog.fanGap + 52 + 34 }

    /// How far from its centre the ring needs the screen to go on: the band,
    /// and a fan's depth beyond it with its focused item grown. The ring is
    /// placed by this rather than by `outer`, or one opened against an edge
    /// fans out off the screen — and the Notchy slot and the mascots, the
    /// slots that have fans, stand together on its left.
    var placementRadius: CGFloat {
        outer + AppRingCatalog.fanGap + AppRingCatalog.fanItemSize * AppRingCatalog.fanAnchorScale
    }

    // MARK: Placement

    /// Moves a centre just enough for the ring to stay `screenMargin` inside
    /// `frame`. Any frame works, so long as both axes run the same way as `p`.
    static func clamp(center p: CGPoint, outer: CGFloat, in frame: CGRect) -> CGPoint {
        let m = outer + AppRingCatalog.screenMargin
        let x = frame.width >= 2 * m ? min(max(p.x, frame.minX + m), frame.maxX - m) : frame.midX
        let y = frame.height >= 2 * m ? min(max(p.y, frame.minY + m), frame.maxY - m) : frame.midY
        return CGPoint(x: x, y: y)
    }

    /// The event tap's space (origin at the top left of the primary display,
    /// y down) to AppKit's (bottom left, y up), and back: the same flip.
    static func flipped(_ p: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: p.x, y: primaryHeight - p.y)
    }

    static func flipped(_ r: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }
}

extension AppRingGeometry {

    /// The numbers the parity test compares, three decimals each.
    static func dumpLines() -> [String] {
        func n(_ v: CGFloat) -> String { String(format: "%.3f", Double(v)) }
        func a(_ v: Double) -> String { String(format: "%.3f", v * 180 / .pi) }
        var out: [String] = []
        for count in [1, 6, 8, 9, 12, 13, 15, 16, 20, 24, 30] {
            let g = AppRingGeometry(slotCount: count)
            out.append("ring.\(count)\ttier=\(g.tier) radius=\(n(g.radius)) inner=\(n(g.inner)) outer=\(n(g.outer)) reach=\(n(g.reach)) placement=\(n(g.placementRadius))")
        }
        let g = AppRingGeometry(slotCount: 15)
        for i in 0..<g.tier {
            let c = g.center(ofSlot: i)
            out.append("slot.16.\(i)\tangle=\(a(g.angle(ofSlot: i))) x=\(n(c.dx)) y=\(n(c.dy))")
        }
        for i in 0..<g.tier {
            out.append("scale.16.target7.\(i)\t\(n(g.scale(ofSlot: i, target: 7)))")
        }
        let c7 = g.center(ofSlot: 7, scale: g.scale(ofSlot: 7, target: 7))
        out.append("magnified.16.7\tx=\(n(c7.dx)) y=\(n(c7.dy))")
        if let s = g.separatorAngle(endCount: 3) { out.append("separator.16.3\t\(a(s))") }
        for (k, v) in g.fanArc(anchor: g.angle(ofSlot: 14), count: 7,
                               item: CGSize(width: AppRingCatalog.fanItemSize, height: AppRingCatalog.fanItemSize)).enumerated() {
            out.append("fan.16.14.\(k)\tx=\(n(v.dx)) y=\(n(v.dy))")
        }
        let frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        for p in [CGPoint(x: 10, y: 10), CGPoint(x: 720, y: 450), CGPoint(x: 1430, y: 890)] {
            let q = clamp(center: p, outer: g.outer, in: frame)
            out.append("clamp.\(n(p.x)),\(n(p.y))\t\(n(q.x)),\(n(q.y))")
        }
        return out
    }
}
