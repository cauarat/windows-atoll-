import CoreGraphics
import Foundation

/// The turn of the year: two instants, what is done at each, what is drawn and
/// heard, and what it tells of the person.
@main
struct NewYearTests {
    typealias R = NewYearRules

    nonisolated(unsafe) static var checks = 0
    nonisolated(unsafe) static var failures = 0

    static func check(_ ok: Bool, _ what: String) {
        checks += 1
        if !ok { failures += 1; print("  ✗ \(what)") }
    }

    static func instant(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
    static func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }
    static let brasilia = calendar("America/Sao_Paulo")
    /// Whatever hour everybody turns at.
    static let together = calendar("GMT").date(from: DateComponents(
        year: R.together.year, month: R.together.month, day: R.together.day, hour: R.together.hour))!

    static func main() {
        windows()
        plans()
        manners()
        numbers()
        reel()
        card()
        light()
        contour()
        fireworks()
        recap()
        mascot()
        score()
        mix()
        print("NewYear: \(checks - failures)/\(checks) checks passed")
        if failures > 0 { exit(1) }
    }

    static func windows() {
        check(R.title == "2027", "the year is never grouped")
        check(together == instant("2026-12-30T21:00:00Z"), "everybody turns at 18:00 in Brasília")
        for (zone, midnight, noon) in [("America/Sao_Paulo", "2027-01-01T03:00:00Z", "2027-01-01T15:00:00Z"),
                                       ("Europe/Warsaw", "2026-12-31T23:00:00Z", "2027-01-01T11:00:00Z"),
                                       ("Asia/Tokyo", "2026-12-31T15:00:00Z", "2027-01-01T03:00:00Z"),
                                       ("America/Los_Angeles", "2027-01-01T08:00:00Z", "2027-01-01T20:00:00Z")] {
            let w = R.windows(calendar(zone))
            check(w.count == 2, "\(zone): two turns")
            check(w[0].at == together, "\(zone): the first is the same instant for everybody")
            check(w[0].until == instant(midnight), "\(zone): until the local midnight")
            check(w[1].at == instant(midnight), "\(zone): the second is the local midnight")
            check(w[1].until == instant(noon), "\(zone): until noon")
        }
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = brasilia.timeZone
        check(R.windows(buddhist) == R.windows(brasilia), "another calendar changes nothing")
        check(R.seasonOpen(instant("2026-12-30T12:00:00Z"), brasilia), "the setting is there before")
        check(R.seasonOpen(instant("2027-01-07T02:59:00Z"), brasilia), "and all of the 6th of January")
        check(!R.seasonOpen(instant("2027-01-07T03:00:00Z"), brasilia), "and gone on the 7th")
    }

    static func plans() {
        let w = R.windows(brasilia)
        let a = together, b = instant("2027-01-01T03:00:00Z")
        func plan(_ at: Date, _ seen: Set<R.Moment> = []) -> R.Plan { R.plan(at, w, seen: seen) }

        check(plan(a.addingTimeInterval(-3600)) == .wait(until: a.addingTimeInterval(-10)), "one timer, to ten seconds before")
        check(plan(a.addingTimeInterval(-10)) == .count(.together, turn: a), "ten seconds before, the count")
        check(plan(a.addingTimeInterval(-4)) == .count(.together, turn: a), "a late start still counts")
        check(plan(a.addingTimeInterval(-2)) == .wait(until: a), "two seconds are no count")
        check(plan(a) == .greet(.together), "at the turn, the year")
        check(plan(a.addingTimeInterval(20 * 3600)) == .greet(.together), "opened the next day, still")
        check(plan(a, [.together]) == .wait(until: b.addingTimeInterval(-10)), "seen: on to midnight")
        check(plan(b.addingTimeInterval(-20)) == .wait(until: b.addingTimeInterval(-10)),
              "a greeting left over does not run into midnight's count")
        check(plan(b.addingTimeInterval(-10)) == .count(.midnight, turn: b), "midnight counts too")
        check(plan(b.addingTimeInterval(60)) == .greet(.midnight), "just after midnight, midnight's")
        check(plan(b.addingTimeInterval(60), [.midnight]) == .nothing, "the first is over at midnight")
        check(plan(b.addingTimeInterval(12 * 3600 - 1)) == .greet(.midnight), "until noon")
        check(plan(b.addingTimeInterval(12 * 3600)) == .nothing, "and not after")
        check(plan(instant("2027-03-01T12:00:00Z")) == .nothing, "nothing in March")
        check(plan(a, [.together, .midnight]) == .nothing, "both seen, nothing is armed")
        check(R.Moment.together.key != R.Moment.midnight.key, "each is written down on its own")
        check(R.Moment.together.key != "newYearShown.2027.together" && R.Moment.midnight.key == "newYearShown.2027.midnight",
              "the first is seen once more after 0.1.47, midnight is not")

        // The end of the walkthrough of what is new.
        let both: Set<R.Moment> = [.together, .midnight]
        func toured(_ now: Date, _ seen: Set<R.Moment> = both) -> R.Plan { R.plan(now, w, seen: seen, toured: true) }
        check(toured(a.addingTimeInterval(3600)) == .greet(.together), "after the walkthrough it plays, seen or not")
        check(toured(a.addingTimeInterval(3600), []) == .greet(.together), "and once, not twice")
        check(toured(b.addingTimeInterval(3 * 86400)) == .greet(.midnight), "in January too")
        check(toured(b.addingTimeInterval(-27), [.together]) == .wait(until: b.addingTimeInterval(-10)),
              "the real numbers are too near")
        check(toured(b.addingTimeInterval(-28), [.together]) == .greet(.together)
              && 28 - R.lead > R.opening + R.stayRecap + R.fade + R.folding, "before that it is over in time for them")
        check(toured(b.addingTimeInterval(-5), [.together]) == .count(.midnight, turn: b), "and they are never missed for it")

        // East of Brasília by enough, midnight comes before anybody else's.
        let tokyo = R.windows(calendar("Asia/Tokyo"))
        check(R.plan(instant("2026-12-31T14:59:50Z"), tokyo, seen: [.together])
            == .count(.midnight, turn: instant("2026-12-31T15:00:00Z")), "Tokyo turns at its own midnight")
    }

    static func manners() {
        let free = R.Island()
        check(R.mayOpen(free, counting: true) && R.mayOpen(free, counting: false), "a free island opens")
        for (name, island) in [("held", R.Island(held: true)), ("asking", R.Island(asks: true)), ("news", R.Island(news: true))] {
            check(!R.mayOpen(island, counting: true), "\(name): no count")
            check(!R.mayOpen(island, counting: false), "\(name): no greeting")
        }
        check(R.mayOpen(R.Island(card: true), counting: true), "the count cannot wait for a card")
        check(!R.mayOpen(R.Island(card: true), counting: false), "the greeting can")
    }

    static let show = R.Show(opened: 990, turn: 1000, recap: true)
    static let plain = R.Show(opened: 990, turn: 1000)
    static let late = R.Show(opened: 999.55, turn: 1000, recap: true)
    static let page = R.Page(word: 143, year: 150)
    /// Every hundredth of a second of it.
    static func through(_ from: Double, _ to: Double, _ each: (Double) -> Void) {
        for n in 0...Int(((to - from) * 100).rounded()) { each(from + Double(n) / 100) }
    }

    static func numbers() {
        check(show.number(990) == 10, "it opens on 10")
        var said: [Int] = []
        through(990, 999.99) { let k = show.number($0); if said.last != k { said.append(k) } }
        check(said == Array((1...10).reversed()), "every number once, down to 1")
        check(!show.turned(999.99) && show.turned(1000), "the year turns on the second")
        check(show.counts && !late.counts, "opened after the turn there is no count")
        check(plain.end == 1010.4 && show.end == 1012.5, "a recap stays a little longer")
        check(show.gone > show.end && show.grow > show.turn && show.grow < show.end, "the card goes first, then the light")
        var cut = show; cut.cut = 995
        check(cut.gone == 995 + R.cutFade, "taken away, it is over at once")
        cut.cut = show.gone - 0.1
        check(cut.gone == show.gone, "but never later than it would have been")

        check(show.stops == [show.turn, show.grow, show.folds, show.gone] && show.stops == show.stops.sorted(),
              "the other displays turn, grow, fold and go, in that order")
        check(show.folds > show.end && show.folds < show.gone, "they fold with the live island, not after it")
        cut.cut = 995
        check(cut.folds == 995 && cut.stops == [cut.gone], "taken away, they fold at once and only have to go")
    }

    static func reel() {
        func at(_ t: Double, still: Bool = false) -> [R.Item] { R.reel(show, t, page, still: still) }
        func one(_ n: Int, _ t: Double, still: Bool = false) -> R.Spot? { at(t, still: still).first { $0.number == n }?.spot }
        let line = R.closed / 2 - 9

        for n in 1...10 {
            let rests = 1000 - Double(n) + 0.75
            check(at(rests).count == 1 && one(n, rests).map { $0.opacity > 0.999 && abs($0.y - line) < 0.01 && $0.scale == 1 } == true,
                  "\(n) stands alone on the line")
        }
        check(one(10, 990)?.opacity == 1, "ten is there when the card opens")
        check(one(1, 1000.05) != nil, "the last number is still leaving after the turn")
        // The year comes up exactly as each number did.
        for t in [0.02, 0.1, 0.2, 0.3, 0.45] {
            let a = one(3, 997 + t), b = one(0, 1000 + t)
            check((a == nil) == (b == nil) && abs((a?.y ?? 0) - (b?.y ?? 0)) < 1e-6 && abs((a?.opacity ?? 0) - (b?.opacity ?? 0)) < 1e-6,
                  "+\(t): the year is one more item of the reel")
            let c = one(4, 997 + t), d = one(1, 1000 + t)
            check((c == nil) == (d == nil) && abs((c?.y ?? 0) - (d?.y ?? 0)) < 1e-6, "+\(t): and 1 leaves as 4 did")
        }
        // Nothing jumps from one frame to the next, and it is never empty.
        for still in [false, true] {
            var last: [Int: R.Spot] = [:], jump = 0.0, flash = 0.0, thin = 1.0, crossed = false
            through(990.6, 1012.4) { t in
                let now = Dictionary(uniqueKeysWithValues: at(t, still: still).map { ($0.number, $0.spot) })
                for (n, spot) in now {
                    if let was = last[n], was.opacity > 0.05, !(still && abs(t - show.grow) < 0.02) {
                        jump = max(jump, hypot(spot.x - was.x, spot.y - was.y))
                    }
                    if t > 990.6 { flash = max(flash, abs(spot.opacity - (last[n]?.opacity ?? 0))) }
                    // Half of a digit's ink is 23, of the small line's 5.
                    if spot.opacity > 0.6, t < show.grow, spot.y + 23 > R.closed / 2 + 37 - 5 { crossed = true }
                }
                if !still || abs(t - show.grow) > 0.35 { thin = min(thin, now.values.map(\.opacity).max() ?? 0) }
                last = now
            }
            check(jump < 8, "still \(still): nothing jumps (\(jump))")
            check(flash < 0.15, "still \(still): nothing flashes (\(flash))")
            check(thin > (still ? 0.3 : 0.15), "still \(still): never an empty card (\(thin))")
            check(!crossed, "still \(still): a number is not all there while it crosses the line under it")
        }
        // The word and the year are one thing.
        var gap = (99.0, 0.0), left = 0.0, right = 0.0, seen = false
        through(1000.19, 1012.4) { t in
            guard let word = R.word(show, t, page, still: false), let year = one(0, t) else { return }
            seen = true
            let g = (year.x - word.x) / year.scale - (page.word + page.year) / 2
            gap = (min(gap.0, g), max(gap.1, g))
            left = max(left, page.left - (word.x - page.word / 2 * word.scale))
            right = max(right, year.x + page.year / 2 * year.scale - (R.width - R.Page.right))
        }
        check(seen && gap.0 > 14.9 && gap.1 < 28, "they never come closer than their gap, nor drift (\(gap))")
        check(right <= 0.01, "the year stays on the card")
        check(R.word(show, 999.99, page, still: false) == nil && R.word(show, 1000.1, page, still: false) == nil, "no word before the year")
        let word = R.word(show, 1001.5, page, still: false)!, year = one(0, 1001.5)!
        check(abs((word.x - page.word / 2 * word.scale + year.x + page.year / 2 * year.scale) / 2 - page.middle) < 0.01, "the wish is in the middle")
        check(word.opacity == 1 && word.blur == 0 && word.y == year.y, "and on one line")
        let long = R.Page(word: 420, year: 150)
        let w = R.word(show, 1002, long, still: false)!, y = R.reel(show, 1002, long, still: false)[0].spot
        check(w.x - 210 * w.scale >= long.left && y.x + 75 * y.scale <= R.width - R.Page.right, "a longer language is written smaller")

        // The small lines take turns.
        func sub(_ which: R.Sub, _ t: Double, _ s: R.Show = show) -> Double { R.sub(which, s, t, page, still: false)?.opacity ?? 0 }
        check(sub(.until, 995) == 1 && sub(.until, 1000.03) == 0, "\"until\" is gone by the turn")
        check(sub(.wish, 1000.3) == 0 && sub(.wish, 1001) == 1 && sub(.wish, show.grow + 0.2) == 0, "the wish has its time")
        check(sub(.since, show.grow + 0.3) == 0 && sub(.since, show.grow + 1) == 1, "then the recap")
        check(sub(.wish, 1009, plain) == 1 && sub(.since, 1009, plain) == 0, "which is not there without numbers")
        check(sub(.until, 999.6, late) == 0 && R.reel(late, 999.7, page, still: false).isEmpty, "a greeting has nothing to count")
        check(R.reel(late, 1000.6, page, still: false).map(\.number) == [0], "only the year")
    }

    static func card() {
        check(R.height(plain, 1009, still: false) == R.closed, "without a recap it keeps its size")
        check(R.height(show, show.grow, still: false) == R.closed, "with one it grows later")
        check(abs(R.height(show, show.grow + 1.2, still: false) - R.grown) < 0.2, "and is there in about a second")
        check(R.height(show, show.grow, still: true) == R.grown, "reduced motion: at once")
        var last = R.closed, back = false, past = false
        through(show.grow, show.end) { let h = R.height(show, $0, still: false); if h < last { back = true }; if h > R.grown { past = true }; last = h }
        check(!back && !past, "it never bounces")
        // The same spring, stepped: what SwiftUI runs on `growResponse`.
        let k = pow(2 * Double.pi / R.growResponse, 2)
        var x = 0.0, v = 0.0, off = 0.0
        for n in 1...12_000 {
            v += (k * (1 - x) - 2 * k.squareRoot() * v) * 1e-4; x += v * 1e-4
            off = max(off, abs(R.closed + (R.grown - R.closed) * x - R.height(show, show.grow + Double(n) * 1e-4, still: false)))
        }
        check(off < 0.1, "solved as stepped (\(off))")

        let tall = R.Page(height: R.grown, word: 143, year: 150)
        let two = [R.tile(0, of: 2, tall), R.tile(1, of: 2, tall)], one = R.tile(0, of: 1, tall)
        check(two[0].minX == 150 && two[1].maxX == 616 && two[1].minX - two[0].maxX == 12 && two[0].width == two[1].width, "two tiles share the width")
        check(one.minX == 150 && one.maxX == 616, "one has all of it")
        check(two[0].maxY == R.grown - 20, "and there is air under them")
        check(R.counted(0, to: 128, show, show.grow, still: false) == 0 && R.counted(0, to: 128, show, show.grow + 2.3, still: false) == 128, "they count up")
        check(R.counted(1, to: 214, show, show.grow, still: true) == 214, "or are just there")
        check(R.tileIn(0, plain, 1008, still: false).opacity == 0, "no recap, no tiles")
        let wish = R.reel(show, show.end, tall, still: false)[0].spot
        // Half of a digit's ink is 23; the deepest notch is 38.
        let since = R.sub(.since, show, show.end, tall, still: false)!
        check(wish.y == R.top && wish.y - 23 * wish.scale > 38 + 3, "the wish is under the notch")
        check(wish.y + 33 * wish.scale < since.y - 7 && since.y + 9 < two[0].minY, "and over the line over the tiles")
        check(R.reel(show, 995.5, page, still: false).allSatisfy { $0.spot.y - 23 > 38 + 3 }, "so are the numbers")
        check(!R.happy(show, 1000) && R.happy(show, 1000.2), "he smiles at the turn")
        check(R.mochi(show, 1000.27, page, still: false).y < R.closed / 2 - 2 && R.mochi(show, 1000.27, page, still: true).y == R.closed / 2 + 3, "and hops, or not")
        check(R.arrival(show, 990) == 0 && R.arrival(show, 990.6) == 1, "it comes in with the card")
    }

    static func light() {
        for still in [false, true] {
            check(R.gold(show, 990, still: still) < 0.001, "dark when it opens")
            check(R.gold(show, 995.5, still: still) >= 0.85, "lit during the count")
            check(R.gold(show, 1001.2, still: still) == 0 && R.party(show, 999.9, still: still) == 0, "gold before, colours after")
            check(R.party(show, show.gone, still: still) < 0.005, "out at the end")
            var cut = show; cut.cut = 1002
            check(R.party(cut, 1002 + R.cutFade, still: still) < 0.001, "out when it is taken away")
            var least = 9.0, last = (R.gold(show, 990.7, still: still), 0.0), jump = 0.0
            through(990.7, show.grow - 0.4) {
                let now = (R.gold(show, $0, still: still), R.party(show, $0, still: still))
                least = min(least, max(now.0, now.1))
                jump = max(jump, abs(now.0 - last.0), abs(now.1 - last.1))
                last = now
            }
            check(least > 0.7, "still \(still): it never goes out at the turn (\(least))")
            check(jump < 0.06, "still \(still): nor jumps (\(jump))")
        }
        var last = R.share(show, 990, still: false), grew = false, stood = false, jump = 0.0
        through(990.01, 999.99) { let s = R.share(show, $0, still: false); if s > last { grew = true }; if s == last && s > R.least { stood = true }; last = s }
        check(!grew && !stood, "the gold draws in all the time")
        check(last == R.least, "to a last bit, and never to nothing")
        through(1000, 1002) { let s = R.share(show, $0, still: false); jump = max(jump, abs(s - last)); if s < last { grew = true }; last = s }
        check(!grew && jump < 0.03 && last == 1, "and runs out again from there (\(jump))")
        check(R.share(show, 997, still: true) == 1, "reduced motion: all of it, always")

        let top = R.party(show, show.grow + 2 * R.blink, still: false), low = R.party(show, show.grow + 2.5 * R.blink, still: false)
        check(abs(top - 1) < 0.001 && abs(low - 0.08) < 0.001, "it blinks like a message's light")
        check(R.party(show, show.grow + 2.5 * R.blink, still: true) == 1, "or keeps still")
        check(R.party(plain, plain.grow + 2.5 * R.blink, still: false) < 0.1, "with a recap or without")
        check(R.run(show, 1003, gold: false, still: true) == 0, "reduced motion: the colours keep still")
        check(R.run(show, 1003.1, gold: false, still: false) != R.run(show, 1003, gold: false, still: false), "or run")
        check((0..<R.tips).allSatisfy { R.lag($0 + 1, R.least) < R.least && R.lag($0 + 1, 1) == 0 && R.lag($0 + 1, 0.5) > R.lag($0, 0.5) },
              "a point at each end, and none once it is whole")
        check(zip((0..<R.tips).map(R.tip), (1..<R.tips).map(R.tip)).allSatisfy { $0.width < $1.width }, "each stroke wider than the one before")
    }

    static func contour() {
        for edge in R.Edge.allCases {
            let side = edge == .left || edge == .right, long = side ? 982.0 : 1512, mid = long / 2
            func line(_ w: Double, _ h: Double, glow: Bool = false) -> R.Line {
                R.line(width: w, height: h, corner: 22, edge: edge, glow: glow, before: mid + R.depth, after: long - mid + R.depth)
            }
            func near(_ p: R.Point, _ w: Double, _ h: Double) -> Double {
                switch edge { case .top: p.y; case .bottom: h - p.y; case .left: p.x; case .right: w - p.x }
            }
            func along(_ p: R.Point, _ w: Double, _ h: Double) -> Double { side ? p.y - h / 2 : p.x - w / 2 }
            let card = line(640, 150)
            for (w, h) in [(640.0, 150.0), (640, 262), (320, 80)] {
                for glow in [false, true] {
                    let l = line(w, h, glow: glow), deep = side ? w : h, name = "\(edge) \(Int(w))×\(Int(h)) glow \(glow)"
                    check(l.on[0] == l.back[0] && near(l.on[0], w, h) == deep && along(l.on[0], w, h) == 0, "\(name): from the middle of its free side")
                    check((l.on + l.back).allSatisfy { near($0, w, h) >= -0.001 && near($0, w, h) <= deep + 0.001 }, "\(name): stays on the island")
                    check(near(l.on.last!, w, h) == 0 && near(l.back.last!, w, h) == 0, "\(name): and ends on the edge")
                    check(abs(R.length(l.on) - R.length(l.back)) < 0.01, "\(name): as long to both sides")
                    // Whatever the island's size, its light and the rest of the
                    // edge's stand at one point.
                    for share in [0.75, 0.9, 1] {
                        let reach = R.reach(share, l, card: card, far: mid), at = l.at(reach), should = card.at(R.reach(share, card, card: card, far: mid))
                        check(near(at, w, h) < 0.001 && abs(along(at, w, h) - along(should, 640, 150)) < 0.01, "\(name): \(share) of it is one place for everybody")
                    }
                    check(along(l.at(R.reach(1, l, card: card, far: mid)), w, h) >= mid + R.depth - 0.01, "\(name): all of it is past the display's end")
                }
            }
            let lit = card.lit(100)
            check(abs(R.length(lit) - 200) < 0.01, "\(edge): as much to each side")
        }
        let ring = R.ring(width: 640, height: 262, corner: 22), half = R.length(ring.on)
        check(ring.closed && ring.on[0] == R.Point(320, 262) && ring.on.last! == R.Point(320, 0) && ring.back.last! == R.Point(320, 0),
              "loose: from the middle of its foot, meeting over its top")
        check(abs(half - R.length(ring.back)) < 0.01 && half > 640 + 262 - 44 && half < 640 + 262, "loose: round its corners, both ways alike")
        check(R.reach(0.5, ring, card: ring, far: 0) == half / 2, "loose: measured along the outline")
        check(ring.placed(10, 20).on[0] == R.Point(330, 282), "put where the card is")
        check(ring.lit(0).isEmpty, "none of it is nothing")
    }

    static func fireworks() {
        let size = CGSize(width: 1512, height: 982), whole = CGRect(origin: .zero, size: size)
        let places: [(R.Edge?, (Double) -> CGRect)] = [
            (.top, { CGRect(x: 436, y: 0, width: 640, height: $0) }),
            (.bottom, { CGRect(x: 436, y: 982 - $0, width: 640, height: $0) }),
            (.left, { CGRect(x: 0, y: 491 - $0 / 2, width: 640, height: $0) }),
            (.right, { CGRect(x: 872, y: 491 - $0 / 2, width: 640, height: $0) }),
            (nil, { CGRect(x: 436, y: 420, width: 640, height: $0) }),
        ]
        for (edge, place) in places {
            let name = edge?.rawValue ?? "loose", until = show.end - show.turn - R.hush
            func card(_ t: Double) -> CGRect { place(R.height(show, show.turn + t, still: false)) }
            func made(_ seed: Int) -> [R.Spark] { R.sparks(display: size, edge: edge, corner: 22, until: until, seed: seed, card: card) }
            let all = made(11)
            check(all == made(11) && all != made(12), "\(name): one seed, one show")
            check(all.allSatisfy { $0.at >= 0.1 && $0.at < until + 0.31 }, "\(name): none in the last seconds")
            check((all.map(\.out).max() ?? 99) < show.gone - show.turn, "\(name): all out before the light")

            // A flash is where something opens: a burst, or one of the figures.
            let opened = all.filter { $0.radius > R.flash }, falling = all.filter { $0.gravity == (edge == .top ? 80 : 46) && $0.drag == 0 }
            check(opened.allSatisfy { !card($0.at).contains(CGPoint(x: $0.x, y: $0.y)) && whole.contains(CGPoint(x: $0.x, y: $0.y)) }, "\(name): opened outside the card")
            check(opened.filter { $0.at < 0.8 }.count >= 4, "\(name): several as the year turns")
            check(Set(opened.map { Int($0.x / 378) * 2 + Int($0.y / 491) }).count >= 7, "\(name): all over the display")
            let times = opened.map(\.at).sorted()
            check(zip(times, times.dropFirst()).allSatisfy { $1 - $0 < 0.7 }, "\(name): never a dull moment")
            let end = Double(times.filter { $0 > until - 1.3 }.count) / 1.3, mid = Double(times.filter { $0 > 2 && $0 < until - 1.3 }.count) / (until - 3.3)
            check(end > mid * 1.8, "\(name): the most at the end (\(end), \(mid))")
            // As many alive at once as a frame can draw.
            let most = stride(from: 0.0, to: 12, by: 0.1).map { t in all.filter { $0.at <= t && t < $0.out }.count }.max()!
            check(most > 400 && most < 3000, "\(name): \(most) at once")

            // The two figures: whole, beside the card, and nothing opens on them.
            for f in R.Figure.allCases {
                let (at, tall) = R.place(f, display: size, card: card(f.at + 3))
                let mine = all.filter { $0.at == f.at && $0.x == at.x && $0.y == at.y && $0.radius < R.flash }
                check(mine.count == f.dots.count && tall > 100, "\(name): \(f) in \(mine.count) sparks, \(Int(tall)) tall")
                let there = mine.compactMap { R.streak($0, f.at + 1.6)?.to }
                check(there.count == mine.count && zip(there, f.dots).allSatisfy {
                    hypot($0.x - at.x - $1.at.x * tall, $0.y - at.y - $1.at.y * tall) < 14
                }, "\(name): \(f) opens into itself")
                check(there.allSatisfy { whole.contains(CGPoint(x: $0.x, y: $0.y)) && !card(f.at + 1.6).contains(CGPoint(x: $0.x, y: $0.y)) },
                      "\(name): \(f) in full view")
                check(!opened.contains { $0.at > f.at && $0.at < f.at + f.stay && abs($0.x - at.x) < f.width / 2 * tall && abs($0.y - at.y) < tall / 2 },
                      "\(name): nothing opens on \(f)")
            }

            // They come off the line of light, where there is light by then.
            var far = 0.0, dark = 0
            for p in falling {
                let r = card(p.at), side = edge == .left || edge == .right
                let away: Double = switch edge {
                case .top: p.vy; case .bottom: -p.vy; case .left: p.vx; case .right: -p.vx
                case nil: (p.x - r.midX) / r.width * p.vx + (p.y - r.midY) / r.height * p.vy
                }
                if away < 0, edge != nil || p.life > 1.2 { far += 1 }
                let mid = side ? abs(p.y - r.midY) : abs(p.x - r.midX)
                if p.at < 0.3, edge == .top || edge == .bottom, mid > 180 { dark += 1 }
            }
            check(far < Double(falling.count) * (edge == nil ? 0.15 : 0.001), "\(name): away from the island's edge (\(far) of \(falling.count))")
            check(dark == 0, "\(name): near the middle first")
            let first = Double(falling.filter { $0.at > 0.2 && $0.at < 1.2 }.count), then = Double(falling.filter { $0.at > 2 }.count) / (until - 2)
            check(first > then * 3 && then > 5, "\(name): thick as the light runs out, then a drizzle (\(first), \(then))")
        }

        let s = R.Spark(at: 1, x: 100, y: 100, vx: 60, vy: -40, gravity: 34, drag: 1.7, life: 1.2, radius: 1.5, colour: 0)
        check(R.streak(s, 0.99) == nil && R.streak(s, 2.2) == nil, "nothing before or after its life")
        check(R.streak(s, 1)?.to == R.Point(100, 100) && R.streak(s, 1)?.opacity == 1, "it starts where it starts")
        check(abs((R.streak(s, 1.6)?.opacity ?? 0) - 0.5) < 1e-9, "half way, half as bright")
        var held = s; held.hold = 0.5; held.glitter = true
        check(R.streak(held, 1.5)?.opacity == 1 && R.streak(held, 2.1)!.opacity < 0.34, "bright for as long as it holds")
        check(R.streak(s, 1.01).map { hypot($0.to.x - $0.from.x, $0.to.y - $0.from.y) < 0.8 } == true, "no tail from before it was there")
        // Against the same thing stepped finely, as the first version was.
        for drag in [0, 1.7] {
            var p = s; p.drag = drag
            var x = p.x, y = p.y, vx = p.vx, vy = p.vy
            let q = 1e-5
            for _ in 0..<100_000 { let k = exp(-drag * q); vx *= k; vy = vy * k + p.gravity * q; x += vx * q; y += vy * q }
            let end = R.streak(p, 2)!
            check(hypot(end.to.x - x, end.to.y - y) < 0.01, "drag \(drag): the same place as step by step")
            check(abs((end.to.x - end.from.x) - vx * 0.035) < 0.001 && abs((end.to.y - end.from.y) - vy * 0.035) < 0.001,
                  "drag \(drag): as long as it is fast")
        }
        check(!R.sparks(display: CGSize(width: 100, height: 100), edge: .top, corner: 22, until: 3) { _ in .zero }.isEmpty, "a tiny display is no crash")
    }

    static func recap() {
        typealias C = RecapRules
        check(C.tiles(.init()) == [], "nothing done, nothing told")
        check(C.tiles(.init(replies: 0, open: 3599)) == [], "nor for less than an hour")
        check(C.tiles(.init(replies: 1, open: 0)) == [.replies(1)], "one answer is a number")
        check(C.tiles(.init(replies: 0, open: 3600)) == [.hours(1)], "one hour is")
        check(C.tiles(.init(replies: 128, open: 214.9 * 3600)) == [.replies(128), .hours(214)], "whole hours, answers first")
        check(C.stretch(from: 100, to: 700) == 600 && C.stretch(from: 100, to: 100.5) == 0.5, "the time between two looks")
        check(C.stretch(from: 700, to: 100) == 0, "never back")
        check(C.stretch(from: 0, to: 90_000) == 0, "never a day at once")
        check(C.stretch(from: 0, to: C.every + C.slack) > 0, "a late timer still counts")
        check(C.made("128,214") == C.Count(replies: 128, open: 214 * 3600) && C.made("128") == nil && C.made("a,b") == nil, "made up for a look")
    }

    static func mascot() {
        typealias C = RecapRules
        check(C.most([:]) == nil && C.most(["a": 0]) == nil, "nobody used, nobody's mascot")
        check(C.most(["a": 2, "b": 5, "c": 4]) == "b", "the one used most")
        check((0..<20).allSatisfy { _ in C.most(["b": 3, "a": 3, "c": 3]) == "a" }, "the same one of two alike")
        check(C.used("a", C.used("a", ["b": 1])) == ["a": 2, "b": 1], "one more each time")
        check(C.used("a", ["a": .max]) == ["a": .max], "and never past the end")
    }

    typealias N = NewYearSoundRules

    static func night(_ size: CGSize = CGSize(width: 1800, height: 1169), _ seed: Int = 7) -> (R.Show, [R.Spark]) {
        let s = R.Show(opened: 0, turn: 10, recap: true)
        return (s, R.sparks(display: size, edge: .top, corner: 24, until: s.end - s.turn - R.hush, seed: seed) { _ in
            CGRect(x: 580, y: 0, width: 640, height: 150)
        })
    }

    static func score() {
        check(N.score([], width: 1800, seed: 1) == [.init(take: .turn, at: 0, gain: N.music)], "nothing to see, the bell alone")
        for seed in [1, 7, 820_454_400, -3] {
            let (_, sparks) = night(.init(width: 1800, height: 1169), 7), all = N.score(sparks, width: 1800, seed: seed)
            check(all == N.score(sparks, width: 1800, seed: seed), "\(seed): the same again")
            let booms = all.compactMap { p -> (N.Piece, Int)? in if case .boom(let n) = p.take { (p, n) } else { nil } }
            let flashes = sparks.filter { $0.radius > R.flash }.sorted { $0.at < $1.at }
            check(booms.count == flashes.count && booms.count > 30, "\(seed): one for every firework")
            check(zip(booms, flashes).allSatisfy { (0.01...0.25).contains($0.0.at - $1.at) }, "\(seed): just after its light")
            check(zip(booms, flashes).allSatisfy { abs($0.0.pan - ($1.x / 1800 * 2 - 1) * 0.7) < 0.001 || $1.x < 0 || $1.x > 1800 },
                  "\(seed): from where it is")
            check(booms.allSatisfy { (0..<N.Take.booms).contains($0.1) }, "\(seed): of the ones there are")
            check((2..<booms.count).allSatisfy { Set([booms[$0].1, booms[$0 - 1].1, booms[$0 - 2].1]).count == 3 },
                  "\(seed): never the same of the last three")
            check(all.allSatisfy { $0.gain > 0 && $0.gain <= 1 && (0.8...1.15).contains($0.speed) }, "\(seed): nothing out of proportion")
            check(all.filter { $0.take == .turn }.count == 1 && all.filter { $0.take == .far }.count == 1, "\(seed): one bell, one distance")
        }
        check(N.volume(0) == 0 && N.volume(0.12) == 0.6 && N.volume(0.2) == 1 && N.volume(3) == 1 && N.volume(-1) == 0, "the slider")
        check(Set(N.Take.night.map(\.file)).count == N.Take.night.count, "a file each")
        let sounds = "NotchBuddy/Resources/sounds/"
        check(([.count] + N.Take.night).allSatisfy { FileManager.default.fileExists(atPath: sounds + $0.file + ".m4a") }, "and all of them there")
    }

    static func mix() {
        func tone(_ v: Float, _ seconds: Double) -> N.Sound {
            let n = Int(seconds * N.rate)
            return .init(left: [Float](repeating: v, count: n), right: [Float](repeating: v, count: n))
        }
        let short = N.mix([.init(take: .turn, at: 0.5, gain: 0.5)], [.turn: tone(1, 0.2)], end: 2)
        check(short.count == Int((2 + R.fade) * N.rate), "to the end of the light")
        check(short.left[Int(0.49 * N.rate)] == 0 && abs(short.left[Int(0.6 * N.rate)] - 0.5) < 0.001 && short.left[Int(0.75 * N.rate)] == 0,
              "where it was put, as loud as asked")
        let left = N.mix([.init(take: .boom(0), at: 0, gain: 0.4, pan: -0.7)], [.boom(0): tone(1, 1)], end: 2)
        check(left.left[20_000] > 3 * left.right[20_000], "from its side")
        let slow = N.mix([.init(take: .boom(0), at: 0, gain: 0.4, speed: 0.5)], [.boom(0): tone(1, 0.5)], end: 2)
        check(slow.left[Int(0.95 * N.rate)] > 0.39 && slow.left[Int(1.05 * N.rate)] == 0, "half as fast, twice as long")
        let loud = N.mix([.init(take: .turn, at: 0, gain: 1), .init(take: .far, at: 0.5, gain: 1)], [.turn: tone(0.8, 3), .far: tone(0.9, 1)], end: 2)
        check(loud.left.allSatisfy { abs($0) <= N.top + 0.0001 }, "never more than the speaker has")
        check(abs(loud.left[Int(0.3 * N.rate)] - 0.8) < 0.001, "and untouched where it is not too much")
        check(abs(loud.left.last ?? 1) < 0.001, "out with the light")
        check(N.mix([.init(take: .far, at: 0, gain: 1)], [:], end: 1).left.allSatisfy { $0 == 0 }, "a recording that is not there is silence")
        let file = N.wav(short)
        check(file.count == 44 + short.count * 4 && file.prefix(4) == Data("RIFF".utf8), "a file of it")
        let (s, sparks) = night()
        let takes = Dictionary(uniqueKeysWithValues: N.Take.night.map { ($0, tone(0.2, 2)) })
        let whole = N.mix(N.score(sparks, width: 1800, seed: 7), takes, end: s.end - s.turn)
        check(whole.left.allSatisfy { $0.isFinite && abs($0) <= N.top + 0.0001 }, "the whole night")
    }
}
