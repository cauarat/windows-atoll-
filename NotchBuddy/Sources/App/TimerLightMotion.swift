import CoreGraphics
import Foundation

/// The light around the island that is the time left.
///
/// It is as long as what is left of the timer: the whole outline at the start,
/// a point under the middle at the end. It never steps. How long it is comes
/// from the clock itself, at whatever moment it is asked, and every change to
/// the timer — a start, a pause, a minute more, the last ten seconds, the alarm
/// — is met from where the light was and as fast as it was moving, so the eye
/// has nothing to catch on.
///
/// Pure: times and sizes in, numbers out. `windows/src/core/timerLight.ts` is
/// the same arithmetic, checked against `tests/fixtures/timer-light.tsv`.
enum TimerLightMotion {

    // MARK: Times, in seconds

    /// How quickly the length catches up after a change: the time constant of
    /// a critically damped spring, so it arrives without passing by.
    static let glide: Double = 0.16
    /// One colour turning into another.
    static let tinting: Double = 0.3
    /// One kind of light giving way to another.
    static let crossing: Double = 0.35
    /// After this, a change has finished showing.
    static let settling: Double = 1.1
    /// The seconds that are counted one by one, with a light of their own.
    static let last: Double = 10
    /// The green light of an alarm that was answered…
    static let thanks: Double = 1.3
    /// …which goes out over the end of it.
    static let thanksFade: Double = 0.5
    /// How long an alarm nobody answers goes on breathing before it keeps
    /// still. It stays lit until somebody does.
    static let breathing: Double = 600

    // MARK: Colours

    struct RGB: Equatable, Sendable {
        var r: Double, g: Double, b: Double
        init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    }

    static let gold = RGB(255, 190, 61)
    static let goldCore = RGB(255, 244, 210)
    static let grey = RGB(125, 130, 140)
    /// From the outer glow to the line itself.
    static let amber = [RGB(191, 64, 13), RGB(255, 140, 13), RGB(255, 217, 77), RGB(255, 247, 232)]
    static let green = [RGB(26, 128, 77), RGB(51, 209, 122), RGB(102, 235, 153), RGB(242, 255, 247)]
    /// The Christmas sounds light every colour, and it travels.
    static let party = [RGB(255, 59, 107), RGB(180, 77, 255), RGB(77, 125, 255), RGB(33, 212, 232),
                        RGB(62, 230, 138), RGB(255, 210, 74), RGB(255, 138, 60)]
    /// How far one turn of the colours is, in points, and how long it takes.
    static let partySpan: Double = 560
    static let partyTurn: Double = 3
    static func lighter(_ c: RGB, _ k: Double) -> RGB {
        RGB(c.r + (255 - c.r) * k, c.g + (255 - c.g) * k, c.b + (255 - c.b) * k)
    }
    /// How white the line itself is: all of it when the light is full. Dimmed
    /// as it is, white would turn grey, so it takes the colour of its glow.
    static func white(_ lit: Double) -> Double { smooth((lit - 0.35) / 0.6) }

    // MARK: Strokes

    struct Stroke: Equatable, Sendable {
        var width: Double, blur: Double, opacity: Double
        init(_ width: Double, _ blur: Double, _ opacity: Double) {
            self.width = width; self.blur = blur; self.opacity = opacity
        }
    }

    /// The light when it says something, outermost first: the last is the line.
    static let solid = [Stroke(40, 21.5, 0.85), Stroke(27, 29.6, 0.9), Stroke(17.5, 12.1, 1),
                        Stroke(12, 4, 1), Stroke(5.6, 0.47, 1)]
    /// The light when it counts: where it has been, then the glow, then the line.
    static let track = Stroke(4, 0.47, 0.25)
    static let gauge = [Stroke(40, 21.5, 0.85), Stroke(16, 6.7, 1), Stroke(5.6, 0.47, 1)]
    /// The furthest any of it reaches from the outline.
    static let bleed: Double = 90

    // MARK: What it is saying

    enum Aim: Equatable, Sendable {
        case off
        case counting(ends: Double, total: Double, tint: RGB)
        case paused(left: Double, total: Double)
        /// The time is up, and it can be heard.
        case ringing(christmas: Bool)
        /// The time is up and nobody has answered: silent, still lit.
        case waiting(christmas: Bool)
        /// Somebody is choosing a sound.
        case hearing(christmas: Bool)
        /// It was answered.
        case thanking
    }

    /// What is drawn at one moment.
    struct Look: Equatable, Sendable {
        /// How much of the outline is lit, 0…1, and how fast that is changing.
        var share: Double = 0
        var speed: Double = 0
        var glow = gold
        var core = goldCore
        /// How lit each kind of light is, 0…1.
        var gauge: Double = 0
        var amber: Double = 0
        var green: Double = 0
        var party: Double = 0

        var isDark: Bool { gauge < 0.002 && amber < 0.002 && green < 0.002 && party < 0.002 }
    }

    struct State: Equatable, Sendable {
        /// Where it was when it was last told something.
        var from = Look()
        var at: Double = 0
        var aim: Aim = .off
    }

    /// Told something new: whatever is on screen is where it starts from.
    static func turn(_ s: State, to aim: Aim, _ now: Double, loud: Double? = nil, still: Bool = false) -> State {
        var from = look(s, now, loud: loud, still: still)
        // Nothing was lit, so nothing has to be left: it fills from the middle.
        if from.gauge < 0.02 { from.share = 0; from.speed = 0 }
        return State(from: from, at: now, aim: aim)
    }

    /// What to draw now. `loud` is how loud the alarm is at this moment, 0…1,
    /// or nil when it makes no sound.
    static func look(_ s: State, _ now: Double, loud: Double? = nil, still: Bool = false) -> Look {
        // The last ten seconds start by themselves, half way through whatever
        // was asked for: they are one more change, met like the others.
        if case .counting(let ends, let total, _) = s.aim, total > last {
            let ten: Double = ends - last
            guard now >= ten else { return blend(s, now, ending: false, loud: loud, still: still) }
            if s.at < ten {
                let before = blend(s, ten, ending: false, loud: loud, still: still)
                return blend(State(from: before, at: ten, aim: s.aim), now, ending: true, loud: loud, still: still)
            }
            return blend(s, now, ending: true, loud: loud, still: still)
        }
        if case .paused(let left, let total) = s.aim {
            return blend(s, now, ending: total > last && left <= last, loud: loud, still: still)
        }
        return blend(s, now, ending: false, loud: loud, still: still)
    }

    private static func blend(_ s: State, _ now: Double, ending: Bool, loud: Double?, still: Bool) -> Look {
        let t: Double = max(0, now - s.at)
        var goal = goal(s, now, ending: ending, loud: loud, still: still)
        let start = still ? goal : self.goal(s, s.at, ending: ending, loud: loud, still: still)

        // The length: what is off the mark dies away, taking its speed with it.
        if !still {
            let off: Double = s.from.share - start.share
            let push: Double = s.from.speed - start.speed + off / glide
            let decay: Double = exp(-t / glide)
            goal.speed += (push - (off + push * t) / glide) * decay
            goal.share = clamp(goal.share + (off + push * t) * decay)
        }

        let tint: Double = s.from.gauge < 0.02 ? 1 : smooth(t / tinting)
        goal.glow = mix(s.from.glow, goal.glow, tint)
        goal.core = mix(s.from.core, goal.core, tint)
        let cross: Double = smooth(t / crossing)
        goal.gauge = s.from.gauge + (goal.gauge - s.from.gauge) * cross
        goal.amber = s.from.amber + (goal.amber - s.from.amber) * cross
        goal.green = s.from.green + (goal.green - s.from.green) * cross
        goal.party = s.from.party + (goal.party - s.from.party) * cross
        return goal
    }

    /// Where it is going, as if it were already there.
    private static func goal(_ s: State, _ now: Double, ending: Bool, loud: Double?, still: Bool) -> Look {
        var g = Look()
        g.share = s.from.share
        g.glow = s.from.glow
        g.core = s.from.core
        let t: Double = max(0, now - s.at)
        switch s.aim {
        case .off:
            break
        case .counting(let ends, let total, let tint):
            let left: Double = max(0, ends - now)
            let whole: Double = ending ? last : max(total, 0.001)
            let gilded = ending || total <= last
            g.share = clamp(left / whole)
            g.speed = left > 0 ? -1 / whole : 0
            g.glow = gilded ? gold : tint
            g.core = gilded ? goldCore : tint
            g.gauge = 1
        case .paused(let left, let total):
            g.share = clamp(left / (ending ? last : max(total, 0.001)))
            g.glow = grey
            g.core = grey
            g.gauge = 0.6
        case .ringing(let christmas), .waiting(let christmas):
            var lit: Double = 0.9
            if !still {
                if case .ringing = s.aim, let loud { lit = 0.45 + 0.55 * min(1, loud * 1.7) }
                else { lit = 0.55 + 0.2 * sin(t / 0.9) * clamp((breathing - t) / 10) }
            }
            g.share = 0
            if christmas { g.party = lit } else { g.amber = lit }
        case .hearing(let christmas):
            let lit: Double = still ? 0.6 : 0.2 + 0.75 * min(1, (loud ?? 0) * 1.7)
            if christmas { g.party = lit } else { g.amber = lit }
        case .thanking:
            g.green = clamp((thanks - t) / thanksFade)
        }
        return g
    }

    // MARK: How often to draw it

    enum Pace: Equatable, Sendable {
        /// Every frame.
        case live
        /// Every so many seconds: often enough that no step can be seen.
        case every(Double)
        /// It is not moving, or it is not there.
        case still
    }

    /// How often it has to be drawn from now on, and when to ask again.
    static func pace(_ s: State, _ now: Double, still: Bool = false) -> (pace: Pace, until: Double?) {
        let settled: Double = s.at + settling
        switch s.aim {
        case .off, .paused:
            return now < settled ? (.live, settled) : (.still, nil)
        case .counting(let ends, let total, _):
            let ten: Double = total > last ? ends - last : -.infinity
            if now >= ten { return (.live, nil) }
            return now < settled ? (.live, min(settled, ten)) : (step(total: total), ten)
        case .ringing, .hearing:
            return still ? (now < settled ? (.live, settled) : (.still, nil)) : (.live, nil)
        case .waiting:
            if now < settled { return (.live, settled) }
            let ends: Double = s.at + breathing
            return still || now >= ends ? (.still, nil) : (.every(1.0 / 15), ends)
        case .thanking:
            let ends: Double = s.at + thanks
            return now < ends ? (.live, ends) : (.still, nil)
        }
    }

    /// A quarter of a point at each end of the light, on an open card.
    static func step(total: Double) -> Pace {
        let interval: Double = 0.5 * total / 1000
        return interval < 1.0 / 40 ? .live : .every(min(0.5, interval))
    }

    // MARK: The outline

    struct Point: Equatable, Sendable {
        var x: Double, y: Double
        init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    }

    enum Edge: String, Sendable, CaseIterable { case top, bottom, left, right, none }

    struct Island: Equatable, Sendable {
        var width: Double
        var height: Double
        /// The two corners away from the edge.
        var corner: Double
        var edge: Edge = .top
        /// 1 for a tab resting against a side, whose own shoulders are inside it.
        var shoulder: Double = 0
        /// 1 once it is in the hand, off its edge.
        var lift: Double = 0
    }

    /// How far the light runs along the edge, either side of the middle. The
    /// same whether the island is open or closed, so its ends do not move when
    /// it opens.
    static let reach: Double = 335
    /// The same along a side, past the island's own end.
    static let sideReach: Double = 40
    /// The curve from the edge down onto the island, and how round a corner is.
    static let flare: Double = 14
    static let shoulderFlare: Double = 17
    private static let bend: Double = 0.44
    private static let bends = 12

    /// The line the light follows, from one end to the other, as points close
    /// enough together to be a curve.
    static func outline(_ i: Island) -> [Point] {
        guard i.edge != .none, i.lift < 0.5 else { return loop(i) }
        let side = i.edge == .left || i.edge == .right
        let along: Double = side ? i.height : i.width
        let deep: Double = side ? i.width : i.height
        let let_go: Double = 1 - 2 * max(0, i.lift)
        let shoulder: Double = side ? clamp(i.shoulder) : 0
        let half: Double = max(1, along / 2 - shoulderFlare * shoulder)
        let f: Double = min(flare + (shoulderFlare - flare) * shoulder, deep / 2) * let_go
        let r: Double = max(0, min(i.corner, deep - f, half))
        let far: Double = side ? along / 2 + sideReach : max(reach, along / 2 + flare + 1)
        let tail: Double = max(0, far - half - f) * let_go

        // One half, from the end on the edge to the middle of the far side:
        // `s` along the edge, `d` away from it.
        var line = [Point(-(half + f + tail), 0)]
        curve(&line, Point(-(half + f), 0), Point(-(half + f * bend), 0), Point(-half, f * bend), Point(-half, f))
        curve(&line, Point(-half, deep - r), Point(-half, deep - r * bend), Point(-half + r * bend, deep),
              Point(-half + r, deep))
        let whole = line + line.reversed().map { Point(-$0.x, $0.y) }
        return whole.map { p in
            switch i.edge {
            case .bottom: return Point(i.width / 2 + p.x, i.height - p.y)
            case .left:   return Point(p.y, i.height / 2 + p.x)
            case .right:  return Point(i.width - p.y, i.height / 2 + p.x)
            default:      return Point(i.width / 2 + p.x, p.y)
            }
        }
    }

    /// Where the island's body meets the two ears beside it. Each is drawn on
    /// its own, and for the frames of a spring that put the join between two
    /// pixels, a hair of light would show through: it is covered there. Not to
    /// the ear's tip, which is thinner than the cover.
    static func seams(_ i: Island) -> [CGRect] {
        let side = i.edge == .left || i.edge == .right
        guard i.edge != .none, i.lift < 0.5, !side || i.shoulder < 0.001 else { return [] }
        let deep: Double = 0.6 * min(flare, (side ? i.width : i.height) / 2) * (1 - 2 * max(0, i.lift))
        return [0, side ? i.height : i.width].map { at in
            switch i.edge {
            case .bottom: return CGRect(x: at - 1, y: i.height - deep, width: 2, height: deep)
            case .left:   return CGRect(x: 0, y: at - 1, width: deep, height: 2)
            case .right:  return CGRect(x: i.width - deep, y: at - 1, width: deep, height: 2)
            default:      return CGRect(x: at - 1, y: 0, width: 2, height: deep)
            }
        }
    }

    /// All the way round, starting and ending in the middle of the top.
    private static func loop(_ i: Island) -> [Point] {
        let w: Double = i.width, h: Double = i.height
        let r: Double = max(0, min(i.corner, w / 2, h / 2)), b: Double = r * bend
        var line = [Point(w / 2, 0)]
        curve(&line, Point(r, 0), Point(b, 0), Point(0, b), Point(0, r))
        curve(&line, Point(0, h - r), Point(0, h - b), Point(b, h), Point(r, h))
        return line + line.reversed().map { Point(w - $0.x, $0.y) }
    }

    private static func curve(_ line: inout [Point], _ a: Point, _ b: Point, _ c: Point, _ d: Point) {
        for n in 0...bends {
            let t = Double(n) / Double(bends), u: Double = 1 - t
            let k0: Double = u * u * u, k1: Double = 3 * u * u * t, k2: Double = 3 * u * t * t, k3: Double = t * t * t
            line.append(Point(k0 * a.x + k1 * b.x + k2 * c.x + k3 * d.x,
                              k0 * a.y + k1 * b.y + k2 * c.y + k3 * d.y))
        }
    }

    static func length(_ line: [Point]) -> Double {
        zip(line, line.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    /// The part of a line between two shares of its length.
    static func part(_ line: [Point], from: Double, to: Double) -> [Point] {
        let whole: Double = length(line)
        let a: Double = clamp(from) * whole, b: Double = clamp(to) * whole
        guard b > a, line.count > 1 else { return [] }
        var out: [Point] = []
        var walked: Double = 0
        for (p, q) in zip(line, line.dropFirst()) {
            let d: Double = hypot(q.x - p.x, q.y - p.y)
            defer { walked += d }
            guard d > 0, walked + d >= a, walked <= b else { continue }
            func at(_ s: Double) -> Point { Point(p.x + (q.x - p.x) * s / d, p.y + (q.y - p.y) * s / d) }
            if out.isEmpty { out.append(at(max(0, a - walked))) }
            out.append(at(min(d, b - walked)))
        }
        return out
    }

    /// The lit part: `share` of it, around the middle.
    static func lit(_ line: [Point], share: Double) -> [Point] {
        share < 0.004 ? [] : part(line, from: 0.5 - share / 2, to: 0.5 + share / 2)
    }

    // MARK: Sparks

    /// The Christmas sounds throw a few. Each is where it would be by now, so
    /// there is nothing to keep between two frames.
    struct Spark: Equatable, Sendable {
        var x: Double, y: Double
        /// Where it was a moment ago: it is drawn as a streak.
        var tailX: Double, tailY: Double
        var size: Double
        var colour: Int
        var opacity: Double
    }

    static let firstSparks = 40
    static let moreSparks = 5
    static let sparkEvery: Double = 0.42
    static let sparkLife: Double = 1.6

    /// Everything in the air `t` seconds after it started, falling away from
    /// `edge`. No new ones after `stop`.
    static func sparks(_ line: [Point], _ t: Double, stop: Double = .infinity) -> [Spark] {
        guard t >= 0, line.count > 1 else { return [] }
        let whole: Double = length(line)
        var out: [Spark] = []
        let newest = Int(min(t, stop) / sparkEvery), oldest = max(0, Int(((t - sparkLife) / sparkEvery).rounded(.up)))
        guard newest >= oldest else { return [] }
        for batch in oldest...newest {
            let age: Double = t - Double(batch) * sparkEvery
            for n in 0..<(batch == 0 ? firstSparks : moreSparks) {
                let seed = batch * 64 + n
                let life: Double = 0.7 + 0.9 * chance(seed, 0)
                guard age < life else { continue }
                let start = point(line, chance(seed, 1), whole)
                let vx: Double = (chance(seed, 2) - 0.5) * 50, vy: Double = 20 + 70 * chance(seed, 3)
                let fall: Double = vy + 80 * age
                let x: Double = start.x + vx * age, y: Double = start.y + 2 + vy * age + 40 * age * age
                out.append(Spark(x: x, y: y, tailX: x - vx * 0.035, tailY: y - fall * 0.035,
                                 size: 0.7 + 0.9 * chance(seed, 4),
                                 colour: Int(chance(seed, 5) * Double(party.count)), opacity: 1 - age / life))
            }
        }
        return out
    }

    private static func point(_ line: [Point], _ share: Double, _ whole: Double) -> Point {
        var left: Double = share * whole
        for (p, q) in zip(line, line.dropFirst()) {
            let d: Double = hypot(q.x - p.x, q.y - p.y)
            if d > 0, left <= d { return Point(p.x + (q.x - p.x) * left / d, p.y + (q.y - p.y) * left / d) }
            left -= d
        }
        return line[line.count - 1]
    }

    /// The same number for the same spark, on every platform: 0 up to 1.
    static func chance(_ seed: Int, _ which: Int) -> Double {
        var h = UInt32(truncatingIfNeeded: seed &* 8 &+ which) &* 2_654_435_761
        h = (h ^ (h >> 15)) &* 2_246_822_519
        h = (h ^ (h >> 13)) &* 3_266_489_917
        return Double(h ^ (h >> 16)) / 4_294_967_296
    }

    // MARK: Curves

    static func clamp(_ v: Double) -> Double { min(1, max(0, v)) }
    static func smooth(_ v: Double) -> Double { let t = clamp(v); return t * t * (3 - 2 * t) }
    static func mix(_ a: RGB, _ b: RGB, _ k: Double) -> RGB {
        RGB(a.r + (b.r - a.r) * k, a.g + (b.g - a.g) * k, a.b + (b.b - a.b) * k)
    }
}
