import CoreGraphics
import Foundation

/// The light around the island while a message waits on it: blue as it comes,
/// green once it has been answered. Amber when a meeting is about to start.
///
/// It comes up with the card, steps back while an answer is being written,
/// turns green from the arrow that was pressed at the speed the card itself
/// does (`SendGlowMotion`), and closes with it. A card that closes with nothing
/// answered leaves it blue on the resting island, where it blinks twice and
/// goes out. Picked up, the island blinks the same way until it is put down.
/// A meeting's is there for as long as its card is, blinking or not.
///
/// The line is the timer's own (`TimerLightMotion.outline`), run on along the
/// edge of the screen the island is on from one end to the other: the whole of
/// the top, or the whole of a side.
///
/// Pure: seconds and sizes in, numbers out.
enum MessageLightMotion {
    typealias RGB = TimerLightMotion.RGB
    typealias Stroke = TimerLightMotion.Stroke
    typealias Point = TimerLightMotion.Point
    typealias Island = TimerLightMotion.Island

    // MARK: Times, in seconds

    /// Coming up with the card: a beat after it starts to open.
    static let wait: Double = 0.05
    static let rise: Double = 0.35
    /// Stepping back while somebody writes, and how much of it is left then.
    static let soften: Double = 0.4
    static let soft: Double = 0.4
    /// Back to all of it, once the answer has gone.
    static let turning: Double = 0.4
    /// An answered card's light goes with the green on the island.
    static let afterClosing: Double = SendGlowMotion.afterClosing
    static let fade: Double = SendGlowMotion.fade
    /// A card that closed with nothing answered.
    static let beforeBlinks: Double = 0.5
    static let blink: Double = 1.1
    static let blinks: Double = 2
    static let lastFade: Double = 0.7
    /// The Agenda's card folds and its light goes with it.
    static let meetingFade: Double = 0.9
    /// Something else took the card.
    static let quick: Double = 0.25
    /// The green is at both ends of the edge by then, however far they are.
    static let waved: Double = 1.2

    // MARK: Colours

    /// From the outside in: the glow, and the line it comes from.
    static let strokes = [Stroke(42, 22, 0.90), Stroke(28, 29.6, 0.92), Stroke(17.5, 12.1, 1),
                          Stroke(12, 4, 1), Stroke(5.6, 0.47, 1)]
    /// The first strokes are the glow, which reaches further than the line.
    static let glows = 3
    /// How round each glow turns, from the island's side onto the edge of the
    /// screen. A glow follows the island round its own corners, wider the
    /// further out it is; left to itself in the hollow it does not, and the
    /// dark comes down to a square corner there.
    static let hollow: [Double] = [104, 100, 24]
    static let blue = [RGB(22, 80, 224), RGB(31, 123, 255), RGB(47, 146, 255), RGB(116, 189, 255), RGB(240, 249, 255)]
    static let green = [RGB(10, 125, 60), RGB(18, 165, 81), RGB(34, 197, 94), RGB(116, 240, 162), RGB(240, 255, 245)]
    static let amber = [RGB(179, 106, 0), RGB(232, 154, 16), RGB(255, 176, 32), RGB(255, 210, 122), RGB(255, 248, 236)]

    /// The colour of stroke `n` at this much of its light. Turned down, the
    /// white in the middle goes the colour of the rest, as a real one's does: at
    /// all of its white and half of its light it was a grey line.
    static func ink(_ n: Int, green: Double, amber: Double = 0, lit: Double) -> RGB {
        func of(_ palette: [RGB]) -> RGB {
            n < glows ? palette[n] : TimerLightMotion.mix(palette[glows - 1], palette[n], smooth(lit))
        }
        return TimerLightMotion.mix(cross(of(blue), of(self.amber), amber), of(self.green), green)
    }

    /// One lamp going down as another comes up. Mixed evenly, blue and amber
    /// are a grey half way; two lights are not.
    private static func cross(_ a: RGB, _ b: RGB, _ k: Double) -> RGB {
        guard k > 0 else { return a }
        guard k < 1 else { return b }
        let down = cos(k * .pi / 2), up = sin(k * .pi / 2)
        return RGB(min(255, a.r * down + b.r * up), min(255, a.g * down + b.g * up), min(255, a.b * down + b.b * up))
    }

    // MARK: What it is saying

    enum Aim: Equatable, Sendable {
        case off
        /// A message is up, and nobody is writing.
        case waiting
        case writing
        /// It went, and the card is still up.
        case sent
        /// The card closed on it, answered.
        case answered
        /// …and with nothing answered.
        case unanswered
        /// The island is in somebody's hand, for as long as it is.
        case held
        /// The Agenda is up, for a meeting about to start.
        case meeting(blinks: Bool)
        /// Going out over this long.
        case leaving(Double)

        var isMeeting: Bool { if case .meeting = self { return true } else { return false } }
    }

    struct State: Equatable, Sendable {
        var aim: Aim = .off
        /// Since when, and how lit it was then.
        var at: Double = 0
        var from: Double = 0
        /// How much of the edge past the island was lit then (`along`).
        var along: Double = 1
        /// Its turn to green, and when it went back again for the next message.
        var green: Wave?
        var blueAt: Double?
        /// How amber it was then, and since when it had been blinking, for a
        /// meeting's light to go out on the blink it was in.
        var amber: Double = 0
        var blinksFrom: Double?
    }

    /// The green on its way out from the arrow.
    struct Wave: Equatable, Sendable {
        var at: Double
        /// The speed the green on the card has, in points a second.
        var speed: Double
        /// From the arrow to the furthest end of the light.
        var far: Double

        init(at: Double, width: Double, height: Double, far: Double) {
            self.at = at
            speed = (hypot(width, height) + SendGlowMotion.feather) / SendGlowMotion.wave
            self.far = far
        }

        private var whole: Double { far + SendGlowMotion.feather }
        var lasts: Double { min(MessageLightMotion.waved, whole / speed) }

        /// One speed all the way. Only from one corner of a wide display to the
        /// other would that take too long: there it picks up past the card.
        func reach(_ now: Double) -> Double {
            let t = max(0, now - at), waved = MessageLightMotion.waved
            let short: Double = whole - speed * waved
            guard short > 0, t > SendGlowMotion.wave else { return speed * t }
            let k: Double = (t - SendGlowMotion.wave) / (waved - SendGlowMotion.wave)
            return speed * t + short * k * k
        }
    }

    /// `wave` is the green to come, for `.sent`.
    static func turn(_ s: State, to aim: Aim, _ now: Double, wave: Wave? = nil, still: Bool = false) -> State {
        guard aim != s.aim else { return s }
        // Lit by the hand alone, it is the island's and never the edge's.
        let edge: Double = s.aim == .off && aim == .held ? 0 : along(s, now)
        var next = State(aim: aim, at: now, from: level(s, now, still: still), along: edge,
                         green: s.green, blueAt: s.blueAt, amber: amber(s, now))
        // Coming up from dark there is no colour to come from.
        if next.from <= 0.002 { next.amber = aim.isMeeting ? 1 : 0 }
        if s.aim == .meeting(blinks: true), !still, now > s.at + wait + rise { next.blinksFrom = s.at + wait + rise }
        // The blue is back: what was green before it is over.
        if let back = next.blueAt, now - back >= fade { next.green = nil; next.blueAt = nil }
        switch aim {
        case .off: next = State()
        case .sent: next.green = wave ?? Wave(at: now, width: 0, height: 0, far: 0); next.blueAt = nil
        case .waiting where next.green != nil && next.blueAt == nil,
             .held where next.green != nil && next.blueAt == nil,
             .meeting where next.green != nil && next.blueAt == nil: next.blueAt = now
        default: break
        }
        return next
    }

    /// How lit it is, 0…1.
    static func level(_ s: State, _ now: Double, still: Bool = false) -> Double {
        let t = now - s.at
        switch s.aim {
        case .off: return 0
        case .waiting: return mix(s.from, 1, smooth((t - (s.from > 0 ? 0 : wait)) / rise))
        case .writing: return mix(s.from, soft, smooth(t / soften))
        // The green is all there wherever it has got to, as it is on the card.
        case .sent: return still ? mix(s.from, 1, smooth(t / turning)) : 1
        case .answered: return s.from * (1 - smooth((t - afterClosing) / fade))
        case .leaving(let over): return (s.blinksFrom.map { blinking(now - $0) } ?? s.from) * (1 - smooth(t / over))
        case .unanswered:
            // Whoever had started to write left it dimmed: it says so in full.
            let k = t - beforeBlinks
            guard k > 0 else { return mix(s.from, 1, smooth(t / beforeBlinks)) }
            let whole: Double = still ? 0 : blink * blinks
            return k < whole ? blinking(k) : 1 - smooth((k - whole) / lastFade)
        case .held:
            let k = t - beforeBlinks
            guard k > 0 else { return mix(s.from, 1, smooth(t / beforeBlinks)) }
            return still ? 1 : blinking(k)
        case .meeting(let blinks):
            let k = t - (wait + rise)
            guard k > 0 else { return mix(s.from, 1, smooth((t - (s.from > 0 ? 0 : wait)) / rise)) }
            return blinks && !still ? blinking(k) : 1
        }
    }

    /// From all of it down to next to nothing and back, over and over.
    private static func blinking(_ t: Double) -> Double { 0.54 + 0.46 * cos(2 * .pi * t / blink) }

    /// How much of the edge past the island is lit, 0…1, whatever the level.
    /// In the hand the light is round the island alone, and it goes out there
    /// too; a message brings the edge back.
    static func along(_ s: State, _ now: Double) -> Double {
        switch s.aim {
        case .held: return mix(s.along, 0, smooth((now - s.at) / soften))
        case .off, .leaving: return s.along
        case .waiting, .writing, .sent, .answered, .unanswered, .meeting:
            return mix(s.along, 1, smooth((now - s.at) / rise))
        }
    }

    /// How amber it is, 0 blue to 1.
    static func amber(_ s: State, _ now: Double) -> Double {
        switch s.aim {
        case .off, .leaving: return s.amber
        default: return mix(s.amber, s.aim.isMeeting ? 1 : 0, smooth((now - s.at) / rise))
        }
    }

    /// How much of that the blue has while the green is still on its way to it:
    /// dimmed for the writing, it comes back as it did before.
    static func ahead(_ s: State, _ now: Double, still: Bool = false) -> Double {
        guard s.aim == .sent, !still else { return 1 }
        return mix(s.from, 1, smooth((now - s.at) / turning))
    }

    /// The colour of it: how green, 0 blue to 1, and how far from the arrow.
    struct Tint: Equatable, Sendable {
        var green: Double
        /// Blue past this. Nil when it is the same all along.
        var reach: Double?
    }

    static func tint(_ s: State, _ now: Double, still: Bool = false) -> Tint {
        guard let green = s.green else { return Tint(green: 0) }
        let k: Double = s.blueAt.map { 1 - smooth((now - $0) / fade) } ?? 1
        if still { return Tint(green: k * smooth((now - green.at) / turning)) }
        // A hair early: `movesUntil` says this very moment, and dates round.
        return Tint(green: k, reach: now - green.at >= green.lasts - 0.001 ? nil : green.reach(now))
    }

    /// Whether none of the edge is lit, nor going to be as things are.
    static func edgeless(_ s: State) -> Bool {
        switch s.aim {
        case .off: return true
        case .held, .leaving: return s.along == 0
        case .waiting, .writing, .sent, .answered, .unanswered, .meeting: return false
        }
    }

    /// Until when it moves; past it a frame is like the one before. Nil while
    /// there is nothing to draw, and no end to it while it blinks in the hand
    /// or for a meeting.
    static func movesUntil(_ s: State, still: Bool = false) -> Double? {
        let own: Double
        switch s.aim {
        case .off: return nil
        case .waiting: own = wait + rise
        case .writing: own = soften
        case .sent: own = turning
        case .answered: own = afterClosing + fade
        case .unanswered: own = beforeBlinks + (still ? 0 : blink * blinks) + lastFade
        case .held: own = still ? beforeBlinks : .infinity
        case .meeting(let blinks): own = blinks && !still ? .infinity : wait + rise
        case .leaving(let over): own = over
        }
        return max(s.at + own, s.green.map { $0.at + max(turning, $0.lasts) } ?? 0, s.blueAt.map { $0 + fade } ?? 0)
    }

    /// Whether it is out once it has stopped moving.
    static func ends(_ aim: Aim) -> Bool {
        switch aim {
        case .off, .answered, .unanswered, .leaving: return true
        case .waiting, .writing, .sent, .held, .meeting: return false
        }
    }

    /// Whether the light goes on with the card, from the message it is lit for
    /// to `next`: only to one that came after it. `newestFirst` is everything
    /// held, and one no longer there was older than all of it.
    static func goesOn(to next: String, from lit: String, newestFirst: [String]) -> Bool {
        guard next != lit, let at = newestFirst.firstIndex(of: next) else { return false }
        return at < newestFirst.firstIndex(of: lit) ?? .max
    }

    // MARK: Where it runs

    /// The line round the island, and how much of the edge past it is lit.
    struct Track: Equatable, Sendable {
        var line: [Point]
        /// Nil when all of it is: on its edge, and all the way round an island
        /// on no edge.
        var fade: Fade?
        /// What each glow has filled in beside the island (`hollows`).
        var hollows: [[[Point]]] = []
    }

    /// The edge going dark as the island is taken off it, furthest out first.
    struct Fade: Equatable, Sendable {
        var upright: Bool
        /// All of it between these two, along the edge…
        var from: Double, to: Double
        /// …and `rest` of it this much further out, on both sides.
        var tail: Double
        var rest: Double
        /// The same for the glow. It is wider than the last of the tail, which
        /// would cut it off square: it is let past as the line itself ends.
        var spill: Double = 0

        func opacity(_ at: Double, glow: Bool = false) -> Double {
            let out: Double = max(from - at, at - to), least: Double = glow ? max(rest, spill) : rest
            return out <= 0 ? 1 : MessageLightMotion.mix(least, 1, MessageLightMotion.ease(1 - out / tail))
        }
    }

    static let tail: Double = 140
    /// About how far the glow reaches from its line.
    static let glowing: Double = 60

    /// How much of the edge away from the island is lit: all of it on its edge,
    /// and none well before it is off it (`Island.lift`), where the line closes
    /// round the island.
    static func edge(lift: Double) -> Double { clamp(1 - 4 * max(0, lift)) }

    /// `before` and `after` are how far the line runs past the island along its
    /// edge: to the left or up, and to the right or down. `share` is how much
    /// of that is lit (`along`).
    static func track(_ i: Island, before: Double, after: Double, share: Double = 1) -> Track {
        guard i.edge != .none, i.lift < 0.5 else { return Track(line: loose(i)) }
        var line = TimerLightMotion.outline(i)
        let upright = i.edge == .left || i.edge == .right
        let along: Double = upright ? i.height : i.width
        // Both ends of the line lie on the edge itself, clear of the curve
        // onto the island even in a corner of the screen.
        let flare = TimerLightMotion.flare
        let first: Double = min(-flare - 1, -before), last: Double = along + max(flare + 1, after)
        if upright {
            line[0].y = first
            line[line.count - 1].y = last
        } else {
            line[0].x = first
            line[line.count - 1].x = last
        }
        let round = hollow.map { hollows(i, radius: $0) }
        let rest = edge(lift: i.lift) * share
        guard rest < 1 else { return Track(line: line, hollows: round) }
        let tail: Double = tail * max(0.01, min(1, 2 * (1 - 2 * i.lift)))
        let spill: Double = ease(1 - tail / glowing)
        if spill > 0 {
            // Nothing is lit past the tail by now, so the line can end with it.
            let ends = (max(first, -flare - tail), min(last, along + flare + tail))
            if upright {
                line[0].y = ends.0
                line[line.count - 1].y = ends.1
            } else {
                line[0].x = ends.0
                line[line.count - 1].x = ends.1
            }
        }
        return Track(line: line, fade: Fade(upright: upright, from: -flare, to: along + flare,
                                            tail: tail, rest: rest, spill: spill), hollows: round)
    }

    /// All the way round an island on no edge. A tab in the hand is its body
    /// alone, without the room its shoulders take above and below it.
    private static func loose(_ i: Island) -> [Point] {
        let inset: Double = TimerLightMotion.shoulderFlare * clamp(i.shoulder)
        var body = i
        body.height = max(1, i.height - 2 * inset)
        return TimerLightMotion.outline(body).map { Point($0.x, $0.y + inset) }
    }

    /// The two hollows between the island's sides and the edge it is on, filled
    /// as far as a curve `radius` round that runs from the one to the other.
    /// Each is closed under the island and has the curve first, `bows` + 1
    /// points of it. None for an island on no edge.
    static func hollows(_ i: Island, radius: Double) -> [[Point]] {
        guard i.edge != .none, i.lift < 0.5 else { return [] }
        let side = i.edge == .left || i.edge == .right
        let along: Double = side ? i.height : i.width, deep: Double = side ? i.width : i.height
        let half: Double = max(1, along / 2 - (side ? TimerLightMotion.shoulderFlare * clamp(i.shoulder) : 0))
        // No rounder than there is a side to run down, so a resting island
        // keeps a glow its own size; and gone as the line closes in the hand.
        let round: Double = min(radius, deep) * (1 - 2 * max(0, i.lift))
        guard round > 1 else { return [] }
        let corner: Double = max(0, min(i.corner, deep, half))
        let straight: Double = deep - corner
        // Where the curve's centre is, out from the side, and where it leaves
        // the island: the straight of its side, or, too round for that, the
        // corner the side ends in.
        var out = round, from = Double.pi
        if round > straight {
            let up: Double = round - straight
            let across: Double = ((round + corner) * (round + corner) - up * up).squareRoot()
            out = across - corner
            from = .pi + atan2(up, across)
        }
        // `o` out from the side, `d` away from the edge.
        var shape: [(o: Double, d: Double)] = (0...bows).map { n in
            let a: Double = mix(from, 1.5 * .pi, Double(n) / Double(bows))
            return (out + round * cos(a), round + round * sin(a))
        }
        shape += [(-corner, 0), (-corner, min(round, straight))]
        return [-1.0, 1].map { way in
            shape.map { p in
                let s: Double = way * (half + p.o)
                switch i.edge {
                case .bottom: return Point(i.width / 2 + s, i.height - p.d)
                case .left: return Point(p.d, i.height / 2 + s)
                case .right: return Point(i.width - p.d, i.height / 2 + s)
                default: return Point(i.width / 2 + s, p.d)
                }
            }
        }
    }

    static let bows = 24

    /// The rest of the edge: what the island's own window does not reach.
    ///
    /// Sizes are the display's, from its top left and downwards.
    struct Band: Equatable, Sendable {
        var edge: TimerLightMotion.Edge
        /// Against the edge, from one end of the display to the other.
        var frame: CGRect
        /// Where the island's window is not, along it.
        var parts: [ClosedRange<Double>]
        var upright: Bool { edge == .left || edge == .right }
        /// The edge itself, across the band.
        var line: Double {
            switch edge {
            case .bottom: return frame.height
            case .right: return frame.width
            default: return 0
            }
        }
    }

    /// Further from the edge than any of the glow goes.
    static let depth: Double = 120

    /// `at` is where the edge is: a y for the top and the bottom, an x for the
    /// sides. `window` is the island's own.
    static func band(_ edge: TimerLightMotion.Edge, at: Double, display: CGSize, window: CGRect) -> Band? {
        let upright = edge == .left || edge == .right
        let whole: Double = upright ? display.height : display.width
        let from: Double = upright ? window.minY : window.minX, to: Double = upright ? window.maxY : window.maxX
        let frame: CGRect
        switch edge {
        case .none: return nil
        case .top: frame = CGRect(x: 0, y: at, width: whole, height: depth)
        case .bottom: frame = CGRect(x: 0, y: at - depth, width: whole, height: depth)
        case .left: frame = CGRect(x: at, y: 0, width: depth, height: whole)
        case .right: frame = CGRect(x: at - depth, y: 0, width: depth, height: whole)
        }
        var parts: [ClosedRange<Double>] = []
        if from > 0.5 { parts.append(0...min(whole, from)) }
        if to < whole - 0.5 { parts.append(max(0, to)...whole) }
        return Band(edge: edge, frame: frame, parts: parts)
    }

    /// From a point on the display to the furthest end of the edge.
    static func far(_ p: CGPoint, _ edge: TimerLightMotion.Edge, at: Double, display: CGSize) -> Double {
        switch edge {
        case .none: return 0
        case .top, .bottom: return hypot(max(p.x, display.width - p.x), p.y - at)
        case .left, .right: return hypot(p.x - at, max(p.y, display.height - p.y))
        }
    }

    // MARK: Curves

    static func clamp(_ v: Double) -> Double { min(1, max(0, v)) }
    static func smooth(_ v: Double) -> Double { let t = clamp(v); return t * t * (3 - 2 * t) }
    /// Softer at both ends: a fade with no line where it starts.
    static func ease(_ v: Double) -> Double { let t = clamp(v); return t * t * t * (t * (6 * t - 15) + 10) }
    static func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
}
