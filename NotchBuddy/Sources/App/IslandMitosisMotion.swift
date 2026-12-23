import CoreGraphics
import Foundation

/// How one island becomes two, and two become one.
///
/// Holding ⌥ while carrying the island splits it there and then: a half pulls
/// out of the hand, a neck stretches between them and snaps, and the half
/// springs back to where the island was picked up. Letting go of ⌥, or of the
/// copy where it cannot land, plays the join.
///
/// Pure: a time from 0 to 1 and two rectangles in, one rectangle and the
/// thickness of the neck out. Either y direction, as long as both rectangles
/// use the same one. `windows/src/core/mitosis.ts` is the same arithmetic,
/// checked against `tests/fixtures/island-mitosis.tsv`.
enum IslandMitosisMotion {

    struct Frame: Equatable, Sendable {
        /// The half that is flying.
        var half: CGRect
        /// How thick the neck between the two is. Zero once it has snapped.
        var neck: CGFloat
        /// How much of the way home the half is, 0…1: what it blends from the
        /// carried bar's looks to the resting island's by.
        var home: CGFloat
    }

    /// Seconds.
    static let splitDuration: Double = 0.76
    static let intoHandDuration: Double = 0.30
    static let homewardDuration: Double = 0.38
    /// When the neck snaps, and both halves feel it.
    static let snapAt: Double = 0.30

    /// The share of a split spent stretching.
    private static let stretch: CGFloat = 0.42

    /// ⌥ went down: out of the `hand`, and home.
    static func split(_ t: CGFloat, hand: CGRect, home: CGRect) -> Frame {
        let dx = home.midX - hand.midX, dy = home.midY - hand.midY
        let distance = hypot(dx, dy)
        guard distance > 0.5 else { return Frame(half: home, neck: 0, home: 1) }
        // It stretches as far as a neck can hold, then the neck goes and the
        // half springs the rest of the way.
        let reach = min(distance, hand.height * 2.1)
        let along = t < stretch
            ? reach * easeInOut(t / stretch)
            : reach + (distance - reach) * easeOutBack((t - stretch) / (1 - stretch), travel: distance - reach)
        let k = min(1, along / distance)
        let size = CGSize(width: mix(hand.width, home.width, k), height: mix(hand.height, home.height, k))
        let centre = CGPoint(x: hand.midX + dx / distance * along, y: hand.midY + dy / distance * along)
        let thin = pow(max(0, 1 - t / (stretch + 0.04)), 0.7)
        return Frame(half: rect(centre, size), neck: hand.height * 0.9 * thin, home: k)
    }

    /// ⌥ came up: the half at `home` flies back into the hand.
    static func intoHand(_ t: CGFloat, hand: CGRect, home: CGRect) -> Frame {
        let k = t * t * t
        return Frame(half: mix(home, hand, k), neck: joining(t, height: hand.height), home: 1 - k)
    }

    /// Let go where it cannot land, or given up on: what was in the hand, at
    /// `from`, flies home.
    static func homeward(_ t: CGFloat, from: CGRect, home: CGRect) -> Frame {
        let k = easeInOut(t)
        return Frame(half: mix(from, home, k), neck: joining(t, height: home.height), home: k)
    }

    // MARK: – Curves

    private static func joining(_ t: CGFloat, height: CGFloat) -> CGFloat {
        height * 0.9 * max(0, (t - 0.55) / 0.45)
    }

    static func easeInOut(_ t: CGFloat) -> CGFloat {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    /// Goes a little past the end and comes back — by about 10 pt however far
    /// it came. A plain overshoot is a share of the way: from the bottom of a
    /// tall display it threw the half clean off the top of it.
    static func easeOutBack(_ t: CGFloat, travel: CGFloat) -> CGFloat {
        let c = 1.45 * min(1, sqrt(133 / max(travel, 1)))
        return 1 + (c + 1) * pow(t - 1, 3) + c * pow(t - 1, 2)
    }

    private static func mix(_ a: CGFloat, _ b: CGFloat, _ k: CGFloat) -> CGFloat { a + (b - a) * k }

    private static func mix(_ a: CGRect, _ b: CGRect, _ k: CGFloat) -> CGRect {
        rect(CGPoint(x: mix(a.midX, b.midX, k), y: mix(a.midY, b.midY, k)),
             CGSize(width: mix(a.width, b.width, k), height: mix(a.height, b.height, k)))
    }

    private static func rect(_ centre: CGPoint, _ size: CGSize) -> CGRect {
        CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2,
               width: size.width, height: size.height)
    }
}
