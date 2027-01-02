import CoreGraphics
import Foundation

/// The light a message brings to the island (`MessageLightMotion`): what was
/// approved, held to.
@main
enum MessageLightTests {
    static func main() {
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print("  \(ok ? "✓" : "✗") \(what)")
            if !ok { failures += 1 }
        }
        func near(_ a: Double, _ b: Double, _ by: Double = 1e-6) -> Bool { abs(a - b) < by }
        typealias M = MessageLightMotion
        let w: Double = 640, h: Double = 170
        /// From the arrow of a card in the middle of a wide display to its end.
        let wide = M.Wave(at: 120, width: w, height: h, far: 2000)
        func even(_ green: Double) -> M.Tint { M.Tint(green: green) }

        /// The largest step between two frames a 240th of a second apart.
        func leap(_ s: M.State, _ from: Double, _ to: Double) -> Double {
            var last = M.level(s, from), most = 0.0
            for t in stride(from: from, through: to, by: 1.0 / 240) {
                let now = M.level(s, t)
                most = max(most, abs(now - last))
                last = now
            }
            return most
        }

        // It comes.
        let off = M.State()
        check(M.level(off, 100) == 0 && M.movesUntil(off) == nil, "dark, and nothing ticking, before a message")
        let up = M.turn(off, to: .waiting, 100)
        check(M.level(up, 100) == 0, "it comes up from dark")
        check(M.level(up, 100.4) == 1 && M.movesUntil(up) == 100.4, "all of it 0.4 s after the card starts to open")
        check(M.level(up, 160) == 1, "and stays for as long as the card does")
        check(M.tint(up, 160) == even(0), "blue")
        check(M.turn(up, to: .waiting, 130) == up, "another message on the same card does not start it again")

        // Somebody writes.
        let writing = M.turn(up, to: .writing, 110)
        check(M.level(writing, 110) == 1 && near(M.level(writing, 110.4), 0.4), "it steps back to 40 % for the writing")
        let left = M.turn(writing, to: .waiting, 112)
        check(near(M.level(left, 112), 0.4) && M.level(left, 113) == 1, "and comes back if the field is left")

        // It went.
        let sent = M.turn(writing, to: .sent, 120, wave: wide)
        check(M.level(sent, 120) == 1, "the green is as bright as the card's from the first frame")
        check(near(M.ahead(sent, 120), 0.4) && M.ahead(sent, 120.4) == 1,
              "the blue it has not reached yet comes back from where the writing left it")
        check(near(M.level(sent, 120, still: true), 0.4) && M.level(sent, 120.4, still: true) == 1
                && M.ahead(sent, 120, still: true) == 1, "with motion reduced it all comes back together")
        check(M.ahead(up, 100) == 1 && M.ahead(M.turn(sent, to: .waiting, 121), 121) == 1, "nothing is held back otherwise")
        check(M.tint(sent, 120) == M.Tint(green: 1, reach: 0), "green starts at the arrow")
        /// How far the green is, every hundredth of a second of its way.
        func way(_ wave: M.Wave) -> [Double] {
            stride(from: 0, through: wave.lasts, by: 0.01).map { wave.reach(wave.at + $0) }
        }
        let steps = zip(way(wide), way(wide).dropFirst()).map { $1 - $0 }
        check((steps.max() ?? 0) - (steps.min() ?? 9) < 1e-6, "and runs at one speed to the end of the edge")
        check(near(wide.reach(120.2), SendGlowMotion.reach(0.2, width: w, height: h)), "the speed of the green on the card")
        check(M.tint(sent, 120 + wide.lasts) == even(1), "all green after that")
        check(near(wide.reach(120 + wide.lasts), 2000 + SendGlowMotion.feather) && wide.lasts < M.waved,
              "with both ends of a wide display reached")
        // From one corner of it to the other.
        let corner = M.Wave(at: 120, width: w, height: h, far: 3440)
        let run = zip(way(corner), way(corner).dropFirst()).map { $1 - $0 }
        check(corner.lasts == M.waved && near(corner.reach(120 + M.waved), 3440 + SendGlowMotion.feather),
              "from a corner it is there in time too")
        check(zip(run, run.dropFirst()).allSatisfy { $1 >= $0 - 1e-6 && $1 - $0 < 1 }, "picking up on the way, never slowing")

        // The card closes on it.
        let answered = M.turn(sent, to: .answered, 121)
        check(M.level(answered, 121.79) == 1, "still lit while the card folds")
        check(M.level(answered, 121 + M.afterClosing + M.fade) == 0, "out with the green on the island")
        check(M.movesUntil(answered) == 121 + M.afterClosing + M.fade && M.ends(.answered), "and gone then")

        // …or with nothing answered.
        let closed = M.turn(up, to: .unanswered, 200)
        let k = 200 + M.beforeBlinks
        check(M.level(closed, k) == 1, "a card closed with no answer folds lit")
        check(near(M.level(closed, k + 0.55), 0.08) && near(M.level(closed, k + 1.1), 1)
                && near(M.level(closed, k + 1.65), 0.08) && near(M.level(closed, k + 2.2), 1), "blinks twice")
        check(near(M.level(closed, k + 2.9), 0) && M.movesUntil(closed).map { near($0, k + 2.9) } == true, "and goes out")
        check(M.tint(closed, k + 1) == even(0), "blue to the end")
        let half = M.turn(writing, to: .unanswered, 200)
        check(near(M.level(half, 200), 0.4) && near(M.level(half, k), 1), "closed half way through writing, it says it in full")
        check(M.level(closed, k + 0.7, still: true) == 0
                && M.movesUntil(closed, still: true).map { near($0, k + 0.7) } == true, "no blinking with motion reduced")

        // In the hand it blinks until it is put down.
        let taken = M.turn(off, to: .held, 300)
        let grip = 300 + M.beforeBlinks
        check(M.level(taken, 300) == 0 && near(M.level(taken, grip), 1), "picked up, it comes up from dark")
        let quiet = M.turn(up, to: .unanswered, 300)
        check(stride(from: 0, to: M.blink * M.blinks, by: 0.01).allSatisfy {
            near(M.level(taken, grip + $0), M.level(quiet, grip + $0))
        }, "and blinks as it does for a message with no answer")
        check(near(M.level(taken, grip + 60 * M.blink), 1) && near(M.level(taken, grip + 60.5 * M.blink), 0.08),
              "for as long as it is held, a minute on")
        check(!M.ends(.held) && M.movesUntil(taken) == .infinity, "it never settles by itself")
        let dimmed = M.turn(writing, to: .held, 300)
        check(near(M.level(dimmed, 300), 0.4) && near(M.level(dimmed, grip), 1),
              "with a message up already it goes on from however lit that was")
        check(M.level(taken, grip, still: true) == 1 && M.level(taken, grip + 0.55, still: true) == 1
                && M.movesUntil(taken, still: true) == grip, "steady, and nothing ticking, with motion reduced")
        check(M.tint(taken, 310) == even(0), "blue")
        let green = M.turn(sent, to: .held, 122)
        check(M.tint(green, 122).green == 1 && M.tint(green, 122 + M.fade) == even(0), "and back to blue if it was green")

        // …and is put down, at the brightest and at the darkest of a blink.
        for (n, what) in [(3.0, "the top"), (3.5, "the bottom")] {
            let at = grip + n * M.blink, down = M.turn(taken, to: .leaving(M.lastFade), at)
            check(near(M.level(down, at), M.level(taken, at)) && M.level(down, at + M.lastFade) == 0
                    && M.movesUntil(down) == at + M.lastFade && M.ends(down.aim), "put down at \(what) of a blink, it goes out")
        }
        let let_go = M.turn(taken, to: .leaving(M.lastFade), 305), back = M.turn(taken, to: .waiting, 305)
        let met = M.turn(let_go, to: .waiting, 305.2)
        check(near(M.level(back, 305), M.level(taken, 305)) && M.level(back, 306) == 1
                && near(M.level(met, 305.2), M.level(let_go, 305.2)) && M.level(met, 306) == 1,
              "or stays for a message, from wherever it had got to")

        // The hand's light is round the island, and a message's along the edge.
        check(M.along(up, 100) == 1 && M.along(closed, 200) == 1 && M.along(sent, 121) == 1, "a message lights the whole edge")
        check(M.along(taken, 300) == 0 && M.along(let_go, 305.3) == 0 && M.edgeless(taken) && M.edgeless(let_go),
              "the hand none of it, nor as it lets go")
        let off_edge = M.turn(up, to: .held, 300)
        check(M.along(off_edge, 300) == 1 && M.along(off_edge, 300 + M.soften) == 0 && !M.edgeless(off_edge),
              "picked up under a message, the edge goes dark")
        check(M.along(met, 305.2) == 0 && M.along(met, 305.2 + M.rise) == 1 && !M.edgeless(met), "and comes back with the next one")

        // A meeting about to start: amber, for as long as its card is up.
        let blinking = M.Aim.meeting(blinks: true), steady = M.Aim.meeting(blinks: false)
        let due = M.turn(off, to: blinking, 400), calm = M.turn(off, to: steady, 400), lit = 400 + M.wait + M.rise
        check(M.level(due, 400) == 0 && near(M.level(due, lit), 1) && M.amber(due, 400) == 1 && M.amber(due, 460) == 1,
              "a meeting's comes up from dark, amber from the first frame")
        check(near(M.level(due, lit + 0.5 * M.blink), 0.08) && near(M.level(due, lit + 40 * M.blink), 1)
                && M.movesUntil(due) == .infinity && !M.ends(blinking), "and blinks for as long as the card is up")
        check(stride(from: 0, to: 30, by: 0.1).allSatisfy { near(M.level(calm, lit + $0), 1) }
                && M.movesUntil(calm).map { near($0, lit) } == true, "or stays lit, with nothing ticking, when it is not to blink")
        check(near(M.level(due, lit + 0.55, still: true), 1) && M.movesUntil(due, still: true).map { near($0, lit) } == true,
              "nor does it with motion reduced")
        check(M.along(due, 400) == 1 && !M.edgeless(due) && M.tint(due, 410) == even(0), "the whole edge, and none of it green")
        let gone = [0.0, 0.3, 0.5, 0.8].map { M.turn(due, to: .leaving(M.meetingFade), lit + (3 + $0) * M.blink) }
        check(gone.allSatisfy { s in
            near(M.level(s, s.at), M.level(due, s.at)) && M.level(s, s.at + M.meetingFade) == 0
                && M.movesUntil(s) == s.at + M.meetingFade && M.amber(s, s.at + 0.4) == 1
                && stride(from: 0, to: M.meetingFade, by: 0.05).allSatisfy {
                    near(M.level(s, s.at + $0), M.level(due, s.at + $0) * (1 - M.smooth($0 / M.meetingFade)))
                }
        }, "the card folds, and it goes out on the blink it was in, amber to the end")
        let early = M.turn(due, to: .leaving(M.quick), 400.2)
        check(near(M.level(early, 400.2), M.level(due, 400.2)) && M.level(early, 400.2 + M.quick) == 0, "even before it was all up")
        let swapped = M.turn(due, to: steady, 405.3), back_on = M.turn(calm, to: blinking, 405.3)
        check(near(M.level(swapped, 405.3), M.level(due, 405.3)) && near(M.level(swapped, 406), 1)
                && near(M.level(back_on, 405.3), 1), "changed in Settings while it is up, it goes on from there")
        // From a message's to a meeting's, and the other way.
        let into = M.turn(up, to: blinking, 420), from_due = M.turn(due, to: .waiting, 420)
        check(M.amber(into, 420) == 0 && M.amber(into, 420 + M.rise) == 1 && near(M.level(into, 420), 1), "blue goes over to amber")
        check(M.amber(from_due, 420) == 1 && M.amber(from_due, 420 + M.rise) == 0 && near(M.level(from_due, 420), M.level(due, 420)),
              "and amber to blue for a message that takes its place")
        let was_green = M.turn(sent, to: blinking, 122)
        check(M.tint(was_green, 122).green == 1 && M.tint(was_green, 122 + M.fade) == even(0), "or from the green of an answer")
        check(M.amber(M.turn(M.turn(due, to: .off, 430), to: .waiting, 440), 440) == 0, "and the next message's is blue again")

        // The next message takes the answered one's place.
        let next = M.turn(sent, to: .waiting, 121)
        check(M.tint(next, 121).green == 1 && M.tint(next, 121).reach == M.tint(sent, 121).reach
                && M.tint(next, 121 + M.fade) == even(0), "green goes back to blue for the next one, from wherever it is")
        let again = M.turn(M.turn(next, to: .writing, 125), to: .sent, 126, wave: .init(at: 126, width: w, height: h, far: 2000))
        check(M.tint(again, 126) == M.Tint(green: 1, reach: 0), "and answering that one turns it green again")
        let late = M.turn(M.turn(sent, to: .answered, 121), to: .waiting, 122)
        check(M.tint(late, 122) == even(1) && M.level(late, 123) == 1,
              "one that comes as the green goes out takes it up from there")
        check(M.turn(up, to: .off, 150) == M.State(), "switched off in Settings, it is off at once")

        // …but not one that was already waiting.
        let inbox = ["came since", "lit", "old", "older"]
        check(M.goesOn(to: "came since", from: "lit", newestFirst: inbox), "it goes on to a message that came in the meantime")
        check(!M.goesOn(to: "old", from: "lit", newestFirst: inbox) && !M.goesOn(to: "older", from: "lit", newestFirst: inbox),
              "and not to an older one, which would look unanswered all over again")
        check(!M.goesOn(to: "lit", from: "lit", newestFirst: inbox) && !M.goesOn(to: "gone", from: "lit", newestFirst: inbox)
                && M.goesOn(to: "older", from: "let go", newestFirst: inbox), "nor to itself, nor to one that is not there")
        let out = M.turn(sent, to: .leaving(M.fade), 122)
        check(M.tint(out, 122.3) == even(1) && M.level(out, 122 + M.fade) == 0, "green to the end when nothing takes its place")

        // Nothing jumps.
        let all: [(M.State, Double)] = [(up, 100), (writing, 110), (left, 112), (sent, 120), (answered, 121),
                                        (closed, 200), (half, 200), (next, 121), (late, 122),
                                        (let_go, 305), (back, 305), (met, 305.2),
                                        (calm, 400), (swapped, 405.3), (from_due, 420), (early, 400.2)] + gone.map { ($0, $0.at) }
        let carried: [(M.State, Double)] = [(taken, 300), (dimmed, 300), (green, 122), (off_edge, 300),
                                            (due, 400), (back_on, 405.3), (into, 420), (was_green, 122)]
        check((all + carried).allSatisfy { leap($0.0, $0.1, $0.1 + 5) < 0.03 }, "no step from one frame to the next")
        check(all.allSatisfy { s, _ in
            guard let end = M.movesUntil(s) else { return false }
            return M.level(s, end) == M.level(s, end + 60)
                && M.amber(s, end) == M.amber(s, end + 60) && M.tint(s, end) == M.tint(s, end + 60) && M.along(s, end) == M.along(s, end + 60)
        }, "and it is still once it says so")

        // Where it runs: the whole of the top, or the whole of a side.
        let top = M.Island(width: 640, height: 170, corner: 26, edge: .top, shoulder: 0, lift: 0)
        let t = M.track(top, before: 400, after: 400)
        check(t.line.first == .init(-400, 0) && t.line.last == .init(1040, 0) && t.fade == nil,
              "on along the top edge, and nowhere fading")
        let side = M.Island(width: 640, height: 170, corner: 26, edge: .right, shoulder: 0, lift: 0)
        let r = M.track(side, before: 445, after: 445)
        check(r.line.first == .init(640, -445) && r.line.last == .init(640, 615) && r.fade == nil,
              "on along the right edge, above the card and below it")
        let tight = M.track(top, before: 0, after: -5)
        check((tight.line.first?.x ?? 0) < tight.line[1].x && (tight.line.last?.x ?? 0) > tight.line[tight.line.count - 2].x,
              "never back over itself in a corner of the screen")

        // …past the island's own window, in one behind it.
        let display = CGSize(width: 3440, height: 1440)
        let above = M.band(.top, at: 0, display: display, window: CGRect(x: 1120, y: 0, width: 1200, height: 820))
        check(above?.frame == CGRect(x: 0, y: 0, width: 3440, height: M.depth) && above?.line == 0
                && above?.parts == [0...1120, 2320...3440], "the rest of the top, from corner to corner")
        let retina = CGSize(width: 1800, height: 1169)
        let beside = M.band(.right, at: 1800, display: retina, window: CGRect(x: 600, y: 234, width: 1200, height: 820))
        check(beside?.frame == CGRect(x: 1800 - M.depth, y: 0, width: M.depth, height: 1169) && beside?.line == M.depth
                && beside?.parts == [0...234, 1054...1169], "the rest of the side, from top to bottom")
        let under = M.band(.bottom, at: 1100, display: retina, window: CGRect(x: 0, y: 280, width: 1200, height: 820))
        check(under?.frame.maxY == 1100 && under?.line == M.depth && under?.parts == [1200...1800],
              "along the bottom over the Dock, on one side only from a corner")
        check(M.band(.none, at: 0, display: retina, window: .zero) == nil, "and none for an island on no edge")
        check(near(M.far(CGPoint(x: 2000, y: 130), .top, at: 0, display: display), hypot(2000, 130))
                && near(M.far(CGPoint(x: 1760, y: 700), .right, at: 1800, display: retina), hypot(40, 700)),
              "the green goes as far as the furthest corner")

        // Taken off its edge.
        var held = top
        var last = 1.0, falls = true
        for n in 1..<50 {
            held.lift = Double(n) / 100
            let f = M.track(held, before: 400, after: 400).fade
            let out = f?.opacity(-400) ?? 1, near = f?.opacity(-20) ?? 1
            falls = falls && out <= last && near >= out
            last = out
        }
        check(falls && last == 0 && M.edge(lift: 0) == 1 && M.edge(lift: 0.3) == 0, "the edge goes dark, furthest out first")
        check((M.track(held, before: 400, after: 400).fade?.tail ?? 99) < 10, "and nothing is left of it when the line closes")
        let cut = M.track(held, before: 400, after: 400)
        if let f = cut.fade {
            check(f.opacity(f.to + f.tail) == 0 && f.opacity(f.to + f.tail, glow: true) > 0.9,
                  "the glow by then is let past the end of it, not cut off square")
            check(cut.line.first?.x == f.from - f.tail && cut.line.last?.x == f.to + f.tail,
                  "for the line ends there too")
        }
        var before = held
        before.lift = 0.3
        if let f = M.track(before, before: 400, after: 400).fade {
            check(f.opacity(f.to + f.tail, glow: true) == 0, "while there is room for it, it goes dark with the line")
        }
        let loose = M.Island(width: 640, height: 170, corner: 26, edge: .none, shoulder: 0, lift: 1)
        check(M.track(loose, before: 100, after: 100).fade == nil, "all the way round an island on no edge")
        let alone = M.track(top, before: 400, after: 400, share: 0).fade
        check(alone?.opacity(-10) == 1 && alone?.opacity(640) == 1 && alone?.opacity(-M.tail - 20) == 0
                && alone?.opacity(-400) == 0, "on its edge with the edge dark, it runs out a little way past the island")
        // A tab in the hand is drawn without the room its shoulders take.
        let tab = M.Island(width: 44, height: 180, corner: 14, edge: .right, shoulder: 1, lift: 1)
        let ys = M.track(tab, before: 100, after: 100).line.map(\.y), xs = M.track(tab, before: 100, after: 100).line.map(\.x)
        check(near(ys.min() ?? 0, TimerLightMotion.shoulderFlare) && near(ys.max() ?? 0, 180 - TimerLightMotion.shoulderFlare)
                && near(xs.min() ?? 9, 0) && near(xs.max() ?? 0, 44), "round the body of a tab in the hand")

        // The hollows beside it, round where the glow would leave a square corner.
        func arc(_ p: [M.Point]) -> [M.Point] { Array(p.prefix(M.bows + 1)) }
        /// How far off the island's side, and off the edge, a point of the hollow after it is.
        func from(_ i: M.Island, _ p: M.Point) -> (out: Double, up: Double) {
            switch i.edge {
            case .bottom: return (p.x - i.width, i.height - p.y)
            case .left: return (p.y - i.height, p.x)
            case .right: return (p.y - i.height, i.width - p.x)
            default: return (p.x - i.width, p.y)
            }
        }
        for edge in [TimerLightMotion.Edge.top, .bottom, .left, .right] {
            let card = M.Island(width: 640, height: 400, corner: 26, edge: edge, shoulder: 0, lift: 0)
            let both = M.hollows(card, radius: 100)
            let line = arc(both[1]).map { from(card, $0) }
            check(both.count == 2 && near(line[0].out, 0) && near(line[0].up, 100)
                    && near(line[M.bows].out, 100) && near(line[M.bows].up, 0),
                  "a round hollow on the \(edge.rawValue), from the island's side to the edge of the screen")
            check(line[1].out < 0.02 * 100 && line[M.bows - 1].up < 0.02 * 100
                    && zip(line, line.dropFirst()).allSatisfy { $1.out > $0.out - 1e-9 && $1.up < $0.up + 1e-9 },
                  "running into both without a corner")
            let far = arc(both[0]).map { p -> (Double, Double) in
                let upright = edge == .left || edge == .right
                let across = from(card, upright ? M.Point(p.x, 400 - p.y) : M.Point(640 - p.x, p.y))
                return (across.out, across.up)
            }
            check(zip(far, line).allSatisfy { near($0.0, $1.out) && near($0.1, $1.up) }, "and the same on the other side")
        }
        let bar = M.Island(width: 180, height: 32, corner: 14, edge: .bottom, shoulder: 0, lift: 0)
        check(M.hollow.allSatisfy { r in
            M.hollows(bar, radius: r).allSatisfy { $0.allSatisfy { $0.y >= -1e-9 && $0.y <= 32 + 1e-9 } }
        }, "never taller than the island it is beside")
        check(M.track(top, before: 0, after: 0).hollows.count == M.glows && M.hollow.count == M.glows, "one for each glow")
        check(M.hollows(loose, radius: 100).isEmpty && M.hollows(held, radius: 100).allSatisfy { arc($0).allSatisfy { $0.y < 2.1 } }
                && M.track(tab, before: 0, after: 0).hollows.isEmpty, "none left once it is off its edge")
        /// The furthest any point goes as the island changes a little.
        func moves(_ a: M.Island, _ b: M.Island) -> Double {
            zip(M.hollows(a, radius: 100).joined(), M.hollows(b, radius: 100).joined())
                .map { hypot($0.x - $1.x, $0.y - $1.y) }.max() ?? 0
        }
        var most = 0.0
        for n in 0..<368 {
            var a = bar, b = bar
            a.height = 32 + Double(n); b.height = 33 + Double(n)
            most = max(most, moves(a, b))
        }
        check(most < 6, "growing with the island as it opens, with no jump")
        most = 0
        for n in 0..<48 {
            var a = top, b = top
            a.lift = Double(n) / 100; b.lift = Double(n + 1) / 100
            most = max(most, moves(a, b))
        }
        check(most < 6, "and going with its edge as it is taken off it")

        // Its line goes down with it: white hot at full light, and at low light the
        // colour of what glows round it, not a grey thread left on the outline.
        func parts(_ c: M.RGB) -> [Double] { [c.r, c.g, c.b] }
        func same(_ a: M.RGB, _ b: M.RGB) -> Bool { zip(parts(a), parts(b)).allSatisfy { near($0, $1) } }
        /// 0 for a grey, 1 for a colour with nothing of another in it.
        func strength(_ c: M.RGB) -> Double { let p = parts(c); return p.max()! <= 0 ? 0 : 1 - p.min()! / p.max()! }
        for (name, green, amber, palette) in [("blue", 0.0, 0.0, M.blue), ("green", 1.0, 0.0, M.green), ("amber", 0.0, 1.0, M.amber)] {
            check(palette.indices.allSatisfy { same(M.ink($0, green: green, amber: amber, lit: 1), palette[$0]) },
                  "at full light the \(name) is the one it has always been")
            check((0..<M.glows).allSatisfy { n in [0, 0.3, 0.7].allSatisfy { same(M.ink(n, green: green, amber: amber, lit: $0), palette[n]) } },
                  "the \(name) round it keeps its colour, dim or not")
            check((M.glows..<palette.count).allSatisfy { strength(M.ink($0, green: green, amber: amber, lit: 0.1)) > 0.6 },
                  "dim, the line is \(name) and not grey")
            let down = stride(from: 1.0, through: 0, by: -0.02).map { strength(M.ink(palette.count - 1, green: green, amber: amber, lit: $0)) }
            check(zip(down, down.dropFirst()).allSatisfy { $1 >= $0 - 1e-9 && $1 - $0 < 0.06 }, "going there with no jump")
        }

        let turning = stride(from: 0.0, through: 1, by: 0.02).map { M.ink(2, green: 0, amber: $0, lit: 1) }
        check(turning.allSatisfy { parts($0).max()! > 200 }, "from blue to amber it is never duller than either")
        check(zip(turning, turning.dropFirst()).allSatisfy { a, b in zip(parts(a), parts(b)).allSatisfy { abs($0 - $1) < 14 } },
              "and gets there with no jump")

        print(failures == 0 ? "  All message light checks passed" : "  \(failures) message light check(s) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
