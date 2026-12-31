import CoreGraphics
import Foundation

/// The turn of the year, without a screen: when it is shown, and what is on it
/// at any instant.
///
/// Everything here is a function of the time it is handed, so the tests can
/// stand at any second of it and the drawing keeps nothing between two frames.
enum NewYearRules {
    static let year = 2027
    /// Verbatim: a number would be grouped into 2.027 by half the languages.
    static let title = String(year)

    // MARK: When

    /// The turn everybody sees at once, whatever their clock says, in GMT:
    /// 18:00 in Brasília. The one place to move it.
    static let together = (year: 2026, month: 12, day: 30, hour: 21)

    /// The two turns: everybody at once (`together`), and the clock's own
    /// midnight.
    enum Moment: String, CaseIterable, Sendable {
        case together, midnight
        /// Where it is written down that this machine has seen it. The first
        /// has a name of its own since 0.1.48: before, it played on one display
        /// only, and whoever saw that sees all of it once after the update.
        var key: String { "newYearShown.\(year).\(self == .together ? "everywhere" : rawValue)" }
    }

    struct Window: Equatable, Sendable {
        var moment: Moment
        var at: Date
        /// Past it, nobody is wished anything.
        var until: Date
    }

    /// The card opens this long before the turn, for the ten numbers.
    static let lead: Double = 10
    /// And stays this long after it, a little longer with a recap to read.
    static let stay: Double = 10.4
    static let stayRecap: Double = 12.5
    /// Fewer seconds than this left and there is no count worth starting.
    static let shortest: Double = 3
    /// Opened after the turn, the year changes as soon as the card is there.
    static let opening: Double = 0.45
    /// After a launch, for the greeting and what else has something to say.
    static let settle: Double = 7
    /// How often a busy island is asked again.
    static let retry: Double = 3
    /// The same, right after the walkthrough of what is new, which it follows.
    static let retryToured: Double = 0.5
    /// From the walkthrough's end to the card: the islands are back by then.
    static let breath: Double = 0.8
    /// From the answer to the card that offers it, for it to have begun.
    static let answer: Double = 1.5
    /// How long the walkthrough's last words stay when this comes after them.
    static let lastWords: Double = 4.5
    /// After a display came or went, for the greeting.
    static let steady: Double = 2
    /// The longest an island takes to fold.
    static let folding: Double = 0.65

    static func windows(_ calendar: Calendar = .current) -> [Window] {
        func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ zone: TimeZone) -> Date {
            var c = Calendar(identifier: .gregorian)
            c.timeZone = zone
            return c.date(from: DateComponents(year: y, month: m, day: d, hour: h)) ?? .distantPast
        }
        let midnight = day(year, 1, 1, 0, calendar.timeZone)
        return [
            Window(moment: .together, at: day(together.year, together.month, together.day, together.hour, .gmt), until: midnight),
            Window(moment: .midnight, at: midnight, until: day(year, 1, 1, 12, calendar.timeZone)),
        ]
    }

    /// The setting is there until the 6th of January, like the snow's.
    static func seasonOpen(_ now: Date, _ calendar: Calendar = .current) -> Bool {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = calendar.timeZone
        guard let end = c.date(from: DateComponents(year: year, month: 1, day: 7)) else { return false }
        return now < end
    }

    enum Plan: Equatable, Sendable {
        case nothing
        case wait(until: Date)
        /// The numbers, then the year at `turn`.
        case count(Moment, turn: Date)
        /// The turn is behind, or it follows the walkthrough: no numbers, only
        /// the year, whenever the island has the time.
        case greet(Moment)
    }

    /// `toured`: they have just been shown what is new, which ends with it,
    /// whatever was seen before and until the season is over.
    static func plan(_ now: Date, _ windows: [Window], seen: Set<Moment>, toured: Bool = false) -> Plan {
        let left = windows.filter { toured && $0.at <= now || !seen.contains($0.moment) && now < $0.until }
            .sorted { $0.at < $1.at }
        // The nearer turn first: a greeting left over from the one before does
        // not talk over its numbers.
        let next = left.first { now < $0.at }
        if let next {
            let away = next.at.timeIntervalSince(now)
            if away <= lead {
                return away >= shortest ? .count(next.moment, turn: next.at) : .wait(until: next.at)
            }
            // The year, and the island folded again before the numbers.
            if away > lead + stayRecap + 5, let late = left.first(where: { $0.at <= now }) { return .greet(late.moment) }
            return .wait(until: next.at.addingTimeInterval(-lead))
        }
        return left.last.map { .greet($0.moment) } ?? .nothing
    }

    /// What the island is doing when its card is asked for.
    struct Island: Equatable, Sendable {
        /// Switched off, asleep under a welcome, saying hello, on a screen of
        /// its own, in the hand, or with somebody writing in it.
        var held = false
        /// An approval or a question on its way or on screen, or an alarm.
        var asks = false
        /// Another card is on it, or about to be.
        var card = false
        /// What's new is on it, which comes up by itself after an update.
        var news = false
    }

    /// Whether the card may open. The numbers cannot wait and take the place of
    /// a card that only tells something; a greeting has all day.
    static func mayOpen(_ island: Island, counting: Bool) -> Bool {
        if island.held || island.asks || island.news { return false }
        return counting || !island.card
    }

    // MARK: What is on it

    /// One showing. Seconds since the reference date.
    struct Show: Equatable, Sendable {
        var opened: Double
        var turn: Double
        /// There are numbers of the person's own to tell, and the card grows.
        var recap = false
        /// The card was taken away before its end.
        var cut: Double?

        var end: Double { turn + (recap ? NewYearRules.stayRecap : NewYearRules.stay) }
        /// The card grows, and the light blinks from here with or without it.
        var grow: Double { turn + 2.3 }
        /// When there is nothing left to draw.
        var gone: Double {
            cut.map { min($0 + NewYearRules.cutFade, end + NewYearRules.fade) } ?? end + NewYearRules.fade
        }

        /// When the island folds on the displays the pointer is not on, if it
        /// has not by then.
        var folds: Double { cut ?? end + 0.1 }
        /// The instants something other than the drawing has to happen at.
        var stops: [Double] { cut == nil ? [turn, grow, folds, gone] : [gone] }

        func turned(_ now: Double) -> Bool { now >= turn }
        /// Opened after the turn there is no number, only the year.
        var counts: Bool { turn - opened > 1 }
        /// The number on the card: 10 down to 1.
        func number(_ now: Double) -> Int {
            min(Int(NewYearRules.lead), max(1, Int((turn - now - 1e-6).rounded(.up))))
        }
    }

    static let fade: Double = 0.9
    static let cutFade: Double = 0.5

    /// The card, and what it grows to.
    static let width: Double = 640
    static let closed: Double = 150
    static let grown: Double = 262
    /// The spring it grows on, which does not pass its end: 2π / √130 s.
    static let growResponse: Double = 0.551
    /// The same spring, solved, for what has to know the card's size.
    static func height(_ s: Show, _ now: Double, still: Bool) -> Double {
        guard s.recap, now >= s.grow else { return closed }
        let x = (now - s.grow) * 2 * .pi / growResponse
        return still ? grown : closed + (grown - closed) * (1 - (1 + x) * exp(-x))
    }

    /// Where a thing's middle is, and how it looks there.
    struct Spot: Equatable, Sendable {
        var x: Double, y: Double
        var opacity: Double = 1, scale: Double = 1, blur: Double = 0
    }
    /// What the card's contents are laid out in: always its full width, and its
    /// height at the moment.
    struct Page: Equatable, Sendable {
        var height = NewYearRules.closed
        /// Beside Mochi, or not when the characters are hidden.
        var left: Double = 150
        /// How wide the two halves of the wish are written.
        var word: Double, year: Double
        static let right: Double = 24
        var middle: Double { NewYearRules.width / 2 + (left - Self.right) / 2 }
        var room: Double { NewYearRules.width - left - Self.right }
    }

    /// The whole of it comes in as the card opens.
    static func arrival(_ s: Show, _ now: Double) -> Double { smooth((now - s.opened - 0.12) / 0.4) }

    /// Nothing slides under reduced motion: what was there goes and what is
    /// next comes, around the instant the card has its other size.
    private static func dip(_ s: Show, _ now: Double, still: Bool) -> Double {
        still && s.recap ? smooth(abs(now - s.grow) / 0.35) : 1
    }
    /// Where the wish stands in the grown card, the line under it and the tiles.
    /// Clear of a notch in the display, which is 38 deep in the middle of it.
    static let top: Double = 55
    private static let under: Double = 83
    private static let tiles: Double = 107
    /// How far the wish has gone up, out of the way of the numbers under it.
    private static func raised(_ s: Show, _ now: Double, still: Bool) -> Double {
        guard s.recap else { return 0 }
        return still ? (now >= s.grow ? 1 : 0) : ease((now - s.grow) / 0.75)
    }
    /// The line everything on the reel stands on, and its size there.
    private static func headline(_ s: Show, _ now: Double, _ page: Page, still: Bool) -> (y: Double, scale: Double) {
        let g = raised(s, now, still: still), y = page.height / 2 - 9
        return (y + (top - y) * g, 1 - 0.47 * g)
    }
    private static let gap: Double = 15
    /// How far the year has made room for its word, and how small they are.
    private static func paired(_ s: Show, _ now: Double, _ page: Page, still: Bool) -> (by: Double, fit: Double) {
        let j = still ? (now >= s.turn ? 1 : 0) : ease((now - s.turn - 0.1) / 0.7)
        return (j, 1 - (1 - min(1, (page.room - 8) / (page.word + gap + page.year))) * j)
    }

    /// One reel, that ten numbers and then the year roll up on, each in the half
    /// second after it is due.
    static let roll: Double = 0.5
    static let row: Double = 62
    struct Item: Equatable, Sendable {
        /// 10 down to 1, then 0 for the year.
        var number: Int
        var spot: Spot
    }
    static func reel(_ s: Show, _ now: Double, _ page: Page, still: Bool) -> [Item] {
        let line = headline(s, now, page, still: still), first = s.number(s.opened)
        let dip = dip(s, now, still: still)
        var on = s.turned(now) ? [0, 1] : [s.number(now), s.number(now) + 1]
        on.removeAll { $0 > first || !s.counts && $0 > 0 }
        return on.compactMap { n in
            let since = now - (s.turn - Double(n)), left = since - 1, year = n == 0
            // Already there when the card opened, unless it opened for it.
            let here = !year && n == first
            var spot = Spot(x: page.middle, y: line.y)
            if still {
                spot.opacity = (here ? 1 : smooth(since / 0.2)) * (year ? 1 : 1 - smooth(left / 0.2))
            } else {
                let a = here ? 1 : out(since / roll), b = year ? 0 : out(left / roll)
                let off = (1 - a) * row - b * row
                spot.y += off
                spot.blur = abs(off) / row * 3
                // It shows only near its place, clear of the line under it.
                spot.opacity = (here ? 1 : smooth((a - 0.4) / 0.55)) * (year ? 1 : 1 - smooth((left - roll * 0.12) / (roll * 0.6)))
            }
            if year {
                let pair = paired(s, now, page, still: still)
                spot.scale = line.scale * pair.fit
                spot.x += (page.word + gap) / 2 * pair.by * spot.scale
            }
            spot.opacity *= dip
            return spot.opacity > 0.002 ? Item(number: n, spot: spot) : nil
        }
    }

    /// "Happy", which slides in with the year at one distance from it.
    static func word(_ s: Show, _ now: Double, _ page: Page, still: Bool) -> Spot? {
        let u = now - s.turn, seen = smooth(still ? u / 0.2 : (u - 0.18) / 0.5) * dip(s, now, still: still)
        guard s.turned(now), seen > 0.002 else { return nil }
        let line = headline(s, now, page, still: still), pair = paired(s, now, page, still: still)
        let scale = line.scale * pair.fit
        let x = (page.word + gap) / 2 * pair.by - (page.word + page.year) / 2 - gap
        return Spot(x: page.middle + x * scale - 10 * (1 - pair.by), y: line.y, opacity: seen, scale: scale,
                    blur: (1 - pair.by) * 4)
    }

    /// The small line under the numbers, the one under the wish, and the one
    /// over the recap.
    enum Sub: CaseIterable, Sendable { case until, wish, since }
    static func sub(_ which: Sub, _ s: Show, _ now: Double, _ page: Page, still: Bool) -> Spot? {
        let u = now - s.turn, more = s.recap ? now - s.grow : -99
        let seen: Double = switch which {
        case .until: s.counts ? 1 - smooth((u + 0.22) / 0.24) : 0
        case .wish: smooth((u - 0.35) / 0.4) * (1 - smooth((more + (still ? 0.35 : 0.15)) / 0.3))
        case .since: smooth((more - 0.35) / 0.5)
        }
        guard seen > 0.002 else { return nil }
        return Spot(x: page.middle, y: which == .since ? under : page.height / 2 + 37, opacity: seen)
    }

    /// Tile `n` of `of` under the wish, in the grown card.
    static func tile(_ n: Int, of: Int, _ page: Page) -> CGRect {
        let between = 12.0, w = (page.room - between * Double(of - 1)) / Double(max(1, of))
        return CGRect(x: page.left + Double(n) * (w + between), y: tiles, width: w, height: grown - tiles - 20)
    }
    /// How much of it there is, 0…1, and how far below its place it is.
    static func tileIn(_ n: Int, _ s: Show, _ now: Double, still: Bool) -> (opacity: Double, below: Double) {
        guard s.recap else { return (0, 18) }
        let a = ease((now - s.grow - 0.28 - Double(n) * 0.12) / 0.6)
        return (a, still ? 0 : (1 - a) * 18)
    }
    /// Its number, counting up to `value`.
    static func counted(_ n: Int, to value: Int, _ s: Show, _ now: Double, still: Bool) -> Int {
        still ? value : Int((Double(value) * out((now - s.grow - 0.45 - Double(n) * 0.12) / 1.7)).rounded())
    }

    /// The character's middle: he smiles at the turn, and hops twice.
    static func mochi(_ s: Show, _ now: Double, _ page: Page, still: Bool) -> Spot {
        let t = clamp((now - s.turn) / 1.1), hop = still ? 0 : abs(sin(t * 2 * .pi)) * 9 * (1 - t)
        return Spot(x: 82, y: page.height / 2 + 3 - hop, opacity: dip(s, now, still: still))
    }
    static func happy(_ s: Show, _ now: Double) -> Bool { now >= s.turn + 0.12 }

    // MARK: Its light

    /// How much of the line is lit, from the island's middle out to both ends.
    /// It draws in as the seconds go, never quite to nothing, and at the turn
    /// runs out again from there.
    static let least: Double = 0.045
    static func share(_ s: Show, _ now: Double, still: Bool) -> Double {
        if still { return 1 }
        let u = now - s.turn
        return u < 0 ? max(least, min(1, -u / lead)) : spread(u)
    }
    /// How far out it has run, that long after the turn.
    private static func spread(_ u: Double) -> Double { least + (1 - least) * ease(u / 1.25) }

    /// Both lights, on and off.
    private static func lit(_ s: Show, _ now: Double, still: Bool) -> Double {
        var on = smooth((now - s.opened - 0.1) / 0.5) * (1 - smooth((now - s.end) / fade)) * dip(s, now, still: still)
        if let cut = s.cut { on *= 1 - smooth((now - cut) / cutFade) }
        return on
    }
    /// The gold of the numbers, a little brighter as each of them comes, the year
    /// too.
    static func gold(_ s: Show, _ now: Double, still: Bool) -> Double {
        let u = now - s.turn
        guard u < 1.1 else { return 0 }
        let into = u - u.rounded(.down), beat = still ? 0 : exp(-into * 4) * (1 - exp(-into * 30))
        return lit(s, now, still: still) * (0.86 + 0.14 * beat) * (1 - smooth((u - 0.3) / 0.8))
    }
    /// Every colour, coming up under the gold at the turn. It blinks like a
    /// message's light once the wish has been read.
    static let blink: Double = 1.1
    static func party(_ s: Show, _ now: Double, still: Bool) -> Double {
        guard s.turned(now) else { return 0 }
        let on = lit(s, now, still: still) * smooth((now - s.turn) / 0.4), b = now - s.grow
        guard b > 0, !still else { return on }
        return on * (1 - (1 - (0.54 + 0.46 * cos(2 * .pi * b / blink))) * smooth(b / 0.4))
    }

    /// Where the colours have got to, along the edge.
    static let span: Double = 700
    static func run(_ s: Show, _ now: Double, gold: Bool, still: Bool) -> Double {
        if still { return 0 }
        return (max(0, now - (gold ? s.opened : s.turn)) * (gold ? 190 : span / 3)).truncatingRemainder(dividingBy: span)
    }

    // MARK: The line of light

    struct RGB: Equatable, Sendable {
        var r: Double, g: Double, b: Double
        init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    }
    struct Stroke: Equatable, Sendable {
        var width: Double, blur: Double, opacity: Double
        init(_ width: Double, _ blur: Double, _ opacity: Double) {
            self.width = width; self.blur = blur; self.opacity = opacity
        }
    }

    /// From the widest glow inwards. The line itself is `tips`, over these.
    static let partyGlow = [Stroke(34, 18, 0.9), Stroke(23, 23, 0.92), Stroke(14, 9.7, 1)]
    static let partyLine = Stroke(9.6, 3.2, 1)
    static let goldGlow = [Stroke(34, 18, 0.85), Stroke(13, 5.4, 1)]
    /// The line is this many strokes, each shorter and wider than the one
    /// before, so that it ends in a point rather than in a stub.
    static let tips = 9
    static func tip(_ n: Int) -> Stroke {
        Stroke(1.1 + 3.4 * pow(Double(n) / Double(tips - 1), 0.7), 0.5, n == tips - 1 ? 1 : 0.3)
    }
    /// How much less of the line than its first stroke stroke `n` lights.
    static func lag(_ n: Int, _ share: Double) -> Double {
        Double(n) * 0.0075 * min(1, share * 5) * (share > 0.94 ? (1 - share) / 0.06 : 1)
    }
    static let core = RGB(255, 244, 210)
    static let gold = [RGB(255, 176, 46), RGB(255, 206, 92), RGB(255, 190, 61), RGB(255, 150, 38),
                       RGB(255, 190, 61), RGB(255, 222, 130)]
    /// The colours of the turn, of its light and of what flies off it.
    static let vivid = [RGB(255, 59, 107), RGB(180, 77, 255), RGB(77, 125, 255), RGB(33, 212, 232),
                        RGB(62, 230, 138), RGB(255, 210, 74), RGB(255, 138, 60)]
    static func lighter(_ c: RGB, _ k: Double) -> RGB {
        RGB(c.r + (255 - c.r) * k, c.g + (255 - c.g) * k, c.b + (255 - c.b) * k)
    }
    /// The glow rounds the corner between the island and its edge wider than the
    /// line does, or it would be a square of light.
    static let flare: Double = 14
    static let glowFlare: Double = 34
    /// How far the light reaches from the line.
    static let depth: Double = 64

    enum Edge: String, Sendable, CaseIterable { case top, bottom, left, right }
    struct Point: Equatable, Sendable {
        var x: Double, y: Double
        init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    }

    /// A line of light, as its two halves from the middle of the island's free
    /// side.
    struct Line: Equatable, Sendable {
        var back: [Point], on: [Point]
        /// How much longer the way round the island is than the way past it.
        var detour: Double = 0
        /// All the way round, in the open: the two ends meet.
        var closed = false

        /// The part of it within `reach` of its middle, from end to end.
        func lit(_ reach: Double) -> [Point] {
            guard reach > 0 else { return [] }
            return NewYearRules.part(back, reach).reversed() + NewYearRules.part(on, reach).dropFirst()
        }
        /// The point that far along, back below zero.
        func at(_ d: Double) -> Point { NewYearRules.part(d < 0 ? back : on, abs(d)).last ?? on[0] }
        func placed(_ x: Double, _ y: Double) -> Line {
            var line = self
            line.back = back.map { Point($0.x + x, $0.y + y) }
            line.on = on.map { Point($0.x + x, $0.y + y) }
            return line
        }
    }

    /// The island as it lies on its edge: its outline, and the edge of the
    /// screen to each side. `before` and `after` are how far that goes on, from
    /// the island's middle.
    static func line(width: Double, height: Double, corner: Double, edge: Edge, shoulder: Double = 0,
                     glow: Bool, before: Double, after: Double) -> Line {
        let side = edge == .left || edge == .right
        let along = side ? height : width, deep = side ? width : height
        let inset: Double = side ? 17 * clamp(shoulder) : 0
        let half = max(1, along / 2 - inset)
        let r = max(0, min(corner, deep - min(flare, deep / 2), half))
        let f = min(glow ? glowFlare : flare + (side ? 3 * clamp(shoulder) : 0), max(0, deep - r))
        let k = 0.44
        var b = [Point(0, deep)]
        curve(&b, Point(half - r, deep), Point(half - r * k, deep), Point(half, deep - r * k), Point(half, deep - r))
        curve(&b, Point(half, f), Point(half, f * k), Point(half + f * k, 0), Point(half + f, 0))
        let detour = length(b) - half - f
        var a = b.map { Point(-$0.x, $0.y) }
        a.append(Point(-max(before, half + f), 0))
        b.append(Point(max(after, half + f), 0))
        func lie(_ p: Point) -> Point {
            switch edge {
            case .top:    Point(width / 2 + p.x, p.y)
            case .bottom: Point(width / 2 + p.x, height - p.y)
            case .left:   Point(p.y, height / 2 + p.x)
            case .right:  Point(width - p.y, height / 2 + p.x)
            }
        }
        return Line(back: a.map(lie), on: b.map(lie), detour: detour)
    }

    /// The island in the open: from the middle of its foot round both sides to
    /// the middle of its top.
    static func ring(width w: Double, height h: Double, corner: Double) -> Line {
        let r = max(0, min(corner, w / 2, h / 2)), k = r * 0.44
        var b = [Point(w / 2, h)]
        curve(&b, Point(w - r, h), Point(w - k, h), Point(w, h - k), Point(w, h - r))
        curve(&b, Point(w, r), Point(w, k), Point(w - k, 0), Point(w - r, 0))
        b.append(Point(w / 2, 0))
        return Line(back: b.map { Point(w - $0.x, $0.y) }, on: b, closed: true)
    }

    /// How far from its middle a line is lit. `card` is the line round the card
    /// at its first size and `far` the way from its middle to the farther end
    /// of the display: whatever size the island has at the moment, the light
    /// stands at one point of the edge for all who draw a piece of it.
    static func reach(_ share: Double, _ line: Line, card: Line, far: Double) -> Double {
        if line.closed { return share * length(line.on) }
        return share * (card.detour + far + depth) + line.detour - card.detour
    }

    static func length(_ line: [Point]) -> Double {
        zip(line, line.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }
    /// The first `reach` of a line.
    static func part(_ line: [Point], _ reach: Double) -> [Point] {
        var walked = 0.0, out = Array(line.prefix(1))
        for (p, q) in zip(line, line.dropFirst()) {
            let d = hypot(q.x - p.x, q.y - p.y)
            guard walked + d < reach else {
                let t = d > 0 ? max(0, reach - walked) / d : 0
                out.append(Point(p.x + (q.x - p.x) * t, p.y + (q.y - p.y) * t))
                break
            }
            walked += d
            out.append(q)
        }
        return out
    }

    private static func curve(_ line: inout [Point], _ a: Point, _ b: Point, _ c: Point, _ d: Point) {
        for n in 0...12 {
            let t = Double(n) / 12, u = 1 - t
            let k0 = u * u * u, k1 = 3 * u * u * t, k2 = 3 * u * t * t, k3 = t * t * t
            line.append(Point(k0 * a.x + k1 * b.x + k2 * c.x + k3 * d.x, k0 * a.y + k1 * b.y + k2 * c.y + k3 * d.y))
        }
    }

    // MARK: Fireworks

    /// The last one goes off this long before the card folds.
    static let hush: Double = 1.4

    /// One point of light, from where and when it starts.
    struct Spark: Equatable, Sendable {
        /// Seconds after the turn.
        var at: Double
        var x: Double, y: Double
        var vx: Double, vy: Double
        var gravity: Double, drag: Double
        var life: Double
        var radius: Double
        /// Of `vivid`; nil is white.
        var colour: Int?
        /// The part of its life it does not fade in.
        var hold: Double = 0
        /// How many seconds of its way it leaves behind it.
        var tail: Double = 0.035
        /// It flickers as it goes out.
        var glitter = false
        var out: Double { at + life }
    }
    struct Streak: Equatable, Sendable {
        var from: Point, to: Point
        var opacity: Double
    }
    /// Wider than this it is no spark, but the flash a burst opens with.
    static let flash: Double = 12
    /// What the sparks of a figure slow down by: where one is to stand, over
    /// this, is how fast it leaves.
    private static let settling: Double = 3.4

    /// What is written on the sky, as points around its middle, one unit tall:
    /// the year, soon after the turn, and later Mochi in a party hat.
    enum Figure: CaseIterable, Sendable {
        case year, mochi
        var at: Double { self == .year ? 1.1 : 5.9 }
        /// For so long nothing else opens over it.
        var stay: Double { 3.1 }
        var width: Double { self == .year ? 3.06 : 1.3 }

        var dots: [(at: Point, colour: Int?)] {
            func arc(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ from: Double, _ to: Double, _ n: Double = 1) -> [Point] {
                (0...48).map {
                    let a = (from + (to - from) * Double($0) / 48) * .pi / 180, c = cos(a), s = sin(a)
                    return Point(x + rx * (c < 0 ? -1 : 1) * pow(abs(c), n), y + ry * (s < 0 ? -1 : 1) * pow(abs(s), n))
                }
            }
            switch self {
            case .year:
                let two = arc(0, -0.21, 0.29, 0.29, -170, 38) + [Point(-0.3, 0.5), Point(0.31, 0.5)]
                let zero = arc(0, 0, 0.3, 0.5, -90, 270), seven = [Point(-0.3, -0.5), Point(0.3, -0.5), Point(-0.09, 0.5)]
                return [two, zero, two, seven].enumerated().flatMap { n, digit in
                    NewYearRules.dots(digit, every: 0.034).map {
                        let x = $0.x + (Double(n) - 1.5) * 0.82
                        let along = clamp(x / 3.06 + 0.5) * Double(vivid.count)
                        return (Point(x, $0.y), min(vivid.count - 1, Int(along)))
                    }
                }
            case .mochi:
                let parts: [([Point], Int?)] = [
                    (arc(0, 0.2, 0.52, 0.36, 0, 360, 0.62), 5),
                    (arc(-0.19, 0.24, 0.09, 0.12, 180, 360), nil), (arc(0.19, 0.24, 0.09, 0.12, 180, 360), nil),
                    ([Point(-0.2, -0.2), Point(0, -0.6), Point(0.2, -0.2)], 1), ([Point(-0.12, -0.33), Point(0.14, -0.3)], 5),
                    (arc(0, -0.67, 0.045, 0.045, 0, 360), 0),
                ]
                return parts.flatMap { line, colour in NewYearRules.dots(line, every: 0.034).map { ($0, colour) } }
            }
        }
    }
    /// Points along a line, this far apart.
    private static func dots(_ line: [Point], every: Double) -> [Point] {
        var out = Array(line.prefix(1)), left = every
        for (p, q) in zip(line, line.dropFirst()) {
            let d = hypot(q.x - p.x, q.y - p.y)
            var at = left
            while at <= d, d > 0 {
                out.append(Point(p.x + (q.x - p.x) * at / d, p.y + (q.y - p.y) * at / d))
                at += every
            }
            left = at - d
        }
        return out
    }
    /// Where on the display a figure goes, and how tall: the middle of the most
    /// room there is beside the card.
    static func place(_ figure: Figure, display: CGSize, card: CGRect) -> (at: Point, tall: Double) {
        let w = Double(display.width), h = Double(display.height), c = card
        let free = [CGRect(x: 0, y: c.maxY, width: w, height: h - c.maxY), CGRect(x: 0, y: 0, width: w, height: c.minY),
                    CGRect(x: 0, y: 0, width: c.minX, height: h), CGRect(x: c.maxX, y: 0, width: w - c.maxX, height: h)]
        func tall(_ r: CGRect) -> Double { min(0.32 * h, r.width / (figure.width + 0.5), r.height / 1.5) }
        let best = free.max { tall($0) < tall($1) }!
        return (Point(best.midX, best.midY), max(1, tall(best)))
    }

    /// Everything that flies in a showing, over the whole of the display:
    /// rockets and what they open into, two figures, and sparks that come off
    /// the line of light, near its middle at first and then as far out as it
    /// has got. `card` is where the card is, that long after the turn.
    static func sparks(display: CGSize, edge: Edge?, corner: Double, until: Double, seed: Int = 7,
                       card: (Double) -> CGRect) -> [Spark] {
        var s = max(1, seed % 2147483647)
        func random(_ from: Double, _ to: Double) -> Double {
            s = s * 16807 % 2147483647
            return from + (to - from) * Double(s) / 2147483647
        }
        func colour() -> Int { min(vivid.count - 1, Int(random(0, Double(vivid.count)))) }
        let w = Double(display.width), h = Double(display.height)
        // Larger on a taller display, and more of them on one with more room.
        let k = min(1.5, max(0.5, h / 1000)), often = min(1.7, max(0.7, (w * h / 1.9e6).squareRoot()))
        let thick = 1.5 + 0.6 * k
        var all: [Spark] = []

        let figures = Figure.allCases.filter { $0.at + 3.5 < until }.map {
            (figure: $0, at: $0.at, place: place($0, display: display, card: card($0.at + 3)))
        }
        /// Where the next one opens: beside the card, not over a figure, and
        /// as far as it can be from the last few.
        var last: [Point] = []
        func spot(_ at: Double) -> Point {
            let keep = card(at).insetBy(dx: -50 * k, dy: -40 * k)
            let taken = figures.filter { at > $0.at - 0.9 && at < $0.at + $0.figure.stay }.map {
                CGRect(x: $0.place.at.x, y: $0.place.at.y, width: 0, height: 0)
                    .insetBy(dx: -($0.figure.width / 2 + 0.25) * $0.place.tall, dy: -0.8 * $0.place.tall)
            }
            var best = Point(w / 2, h * 0.7), far = -1.0
            for _ in 0..<40 {
                let p = Point(random(0.03, 0.97) * w, random(0.07, 0.86) * h), at = CGPoint(x: p.x, y: p.y)
                if keep.contains(at) || taken.contains(where: { $0.contains(at) }) { continue }
                let near = last.map { hypot($0.x - p.x, $0.y - p.y) }.min() ?? 1
                if near > far { (best, far) = (p, near) }
            }
            last = last.suffix(4) + [best]
            return best
        }
        /// Up from the foot of the display, there as its burst opens.
        func rocket(_ at: Double, _ to: Point) {
            let time = random(0.7, 0.95), from = Point(to.x + random(-90, 90) * k, h + 12), slow = 2.2
            guard at - time > 0.1 else { return }
            let go = slow / (1 - exp(-slow * time))
            let v = Point((to.x - from.x) * go, (to.y - from.y) * go)
            all.append(Spark(at: at - time, x: from.x, y: from.y, vx: v.x, vy: v.y, gravity: 0, drag: slow,
                             life: time, radius: 2, colour: 5, hold: 0.8, tail: 0.075))
            for n in 1...9 {
                let t = time * Double(n) / 10, gone = (1 - exp(-slow * t)) / slow
                all.append(Spark(at: at - time + t, x: from.x + v.x * gone, y: from.y + v.y * gone, vx: random(-16, 16),
                                 vy: random(0, 20), gravity: 60, drag: 0, life: random(0.3, 0.6), radius: 0.9, colour: 6))
            }
        }
        func flash(_ at: Double, _ p: Point, _ c: Int, _ radius: Double) {
            all.append(Spark(at: at, x: p.x, y: p.y, vx: 0, vy: 0, gravity: 0, drag: 1, life: 0.32, radius: radius * k, colour: c))
        }
        func burst(_ at: Double, _ size: Double = 1) {
            let p = spot(at), c = colour(), kind = random(0, 1), wide = random(125, 235) * k * size
            if random(0, 1) < 0.6 { rocket(at, p) }
            flash(at, p, c, 130 * size)
            func ring(_ n: Int, _ share: Double, _ c: Int, _ drag: Double, _ even: ClosedRange<Double>,
                      _ dress: (inout Spark) -> Void = { _ in }) {
                for i in 0..<n {
                    let a = (Double(i) + random(0, 0.6)) / Double(n) * 2 * .pi
                    let v = wide * share * drag * random(even.lowerBound, even.upperBound)
                    var one = Spark(at: at, x: p.x, y: p.y, vx: cos(a) * v, vy: sin(a) * v, gravity: 34, drag: drag,
                                    life: random(1.3, 2), radius: thick, colour: random(0, 1) < 0.2 ? nil : c, hold: 0.3, tail: 0.07)
                    dress(&one)
                    all.append(one)
                }
            }
            if kind < 0.42 {
                // One ring inside another of its own colour, and a white heart.
                ring(68, 1, c, 1.9, 0.86...1.05)
                ring(38, 0.56, (c + 3) % vivid.count, 1.9, 0.82...1.1)
                ring(14, 0.2, c, 1.9, 0.5...1.2) { $0.colour = nil; $0.life = random(0.7, 1.1) }
            } else if kind < 0.7 {
                // Gold that hangs like a willow: each has a few of itself
                // behind it on the same way, thinner and sooner out.
                ring(44, 1.1, 5, 1.6, 0.35...1.05) {
                    $0.gravity = 70; $0.life = random(1.7, 2.1); $0.colour = 5; $0.hold = 0.35; $0.tail = 0.06
                    for n in 1...6 {
                        var one = $0
                        one.at += 0.05 * Double(n); one.life -= 0.12 * Double(n); one.radius *= 1 - 0.1 * Double(n)
                        one.glitter = n > 3; one.colour = n > 3 ? 6 : 5
                        all.append(one)
                    }
                }
            } else {
                // Full to the middle, in two colours, and white as it goes out.
                ring(120, 1.05, c, 2.1, 0.12...1.05) {
                    if $0.colour != nil, random(0, 1) < 0.4 { $0.colour = (c + 2) % vivid.count }
                    $0.glitter = $0.colour == nil
                    if $0.glitter { $0.life += 0.2 }
                }
            }
        }
        func write(_ figure: Figure, _ at: Double, _ place: (at: Point, tall: Double)) {
            rocket(at, place.at)
            flash(at, place.at, figure == .year ? 5 : 1, 130)
            for dot in figure.dots {
                all.append(Spark(at: at, x: place.at.x, y: place.at.y, vx: dot.at.x * place.tall * settling + random(-5, 5),
                                 vy: dot.at.y * place.tall * settling + random(-5, 5), gravity: 22, drag: settling,
                                 life: random(3, 3.6), radius: max(1.2, place.tall * 0.0125), colour: dot.colour, hold: 0.72,
                                 tail: 0.03, glitter: true))
            }
        }

        // The line, and its length to each side up to the end of the display.
        func way(_ r: CGRect) -> (line: Line, back: Double, on: Double) {
            guard let edge else {
                let line = ring(width: r.width, height: r.height, corner: corner).placed(r.minX, r.minY)
                return (line, length(line.back), length(line.on))
            }
            let side = edge == .left || edge == .right, mid = side ? r.midY : r.midX
            let line = line(width: r.width, height: r.height, corner: corner, edge: edge, glow: false,
                            before: mid, after: (side ? h : w) - mid).placed(r.minX, r.minY)
            return (line, length(line.back), length(line.on))
        }
        var known = (card: card(0), way: way(card(0)))
        func fall(_ at: Double, _ power: Double) {
            // From where there is light by then, and a little ahead of it.
            let near = min(1, spread(at) + 0.12)
            let r = card(at)
            if r != known.card { known = (r, way(r)) }
            let d = random(-0.8, 0.8) * near * max(known.way.back, known.way.on)
            let p = known.way.line.at(d < 0 ? max(d, -known.way.back) : min(d, known.way.on))
            let go = random(20, 90) * power, j = random(-30, 30) * power
            var v = Point(0, 0)
            switch edge {
            case .top?, .bottom?: v = Point((p.x - r.midX) / (w / 2) * 60 * power + j, edge == .top ? go : -go)
            case .left?, .right?: v = Point(edge == .left ? go : -go, (p.y - r.midY) / (h / 2) * 60 * power + j)
            case nil:
                let dx = (p.x - r.midX) / (r.width / 2), dy = (p.y - r.midY) / (r.height / 2), n = max(0.001, hypot(dx, dy))
                v = Point(dx / n * go * 1.3 + j * 0.6, dy / n * go * 1.3 + j * 0.6)
            }
            all.append(Spark(at: at, x: p.x, y: p.y, vx: v.x, vy: v.y, gravity: edge == .top ? 80 : 46, drag: 0,
                             life: random(0.7, 1.6), radius: random(0.7, 1.6), colour: colour()))
        }

        let long = known.way.back + known.way.on
        for _ in 0..<Int(long / 14) { fall(0.1, 1.7) }
        for f in figures { write(f.figure, f.at, f.place) }
        // Several as the year turns, then one after another, and at the end
        // all that is left at once.
        let finale = until - 1.3
        for n in 0..<Int((6 * often).rounded()) { burst(0.1 + Double(n) * 0.11 / often, 1.1) }
        var at = 0.9
        while at < finale { burst(at); at += random(0.2, 0.44) / often }
        at = finale
        while at < until { burst(at, 1.15); at += random(0.08, 0.15) / often }
        at = 0.2
        while at < until {
            // Thick while the light runs out to the ends, then a drizzle.
            let first = at < 1.2
            fall(at, first ? 1.4 : 1)
            at += (first ? 7 : 40) / long * random(0.5, 1.5)
        }
        return all
    }

    /// One of them `t` seconds after the turn. Solved rather than stepped: a
    /// dropped frame moves nothing off its path.
    static func streak(_ s: Spark, _ t: Double) -> Streak? {
        let age = t - s.at
        guard age >= 0, age < s.life else { return nil }
        let left = exp(-s.drag * age), gone = s.drag > 0 ? (1 - left) / s.drag : age
        let sunk = s.drag > 0 ? (age - gone) / s.drag : age * age / 2
        let vx = s.vx * left, vy = s.vy * left + s.gravity * gone
        let x = s.x + s.vx * gone, y = s.y + s.vy * gone + s.gravity * sunk
        let lived = age / s.life
        var opacity = 1 - clamp((lived - s.hold) / (1 - s.hold))
        if s.glitter, lived > 0.45 { opacity *= 0.3 + 0.7 * abs(sin(age * 21 + s.vx)) }
        let tail = min(s.tail, age)
        return Streak(from: Point(x - vx * tail, y - vy * tail), to: Point(x, y), opacity: opacity)
    }

    static func clamp(_ v: Double) -> Double { min(1, max(0, v)) }
    static func smooth(_ v: Double) -> Double { let t = clamp(v); return t * t * (3 - 2 * t) }
    /// Slower to start and to stop than `smooth`.
    static func ease(_ v: Double) -> Double { let t = clamp(v); return t * t * t * (t * (6 * t - 15) + 10) }
    /// Off at once, and long in arriving.
    static func out(_ v: Double) -> Double { let t = 1 - clamp(v); return 1 - t * t * t * t }
}
