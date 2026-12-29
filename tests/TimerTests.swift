import Foundation

// The timer's arithmetic: how a time is written, how the wheels turn, the light
// around the island, and the alarm as one recording. `--dump light|face|mix|sounds`
// writes the tables the TypeScript twins are checked against.

typealias Light = TimerLightMotion

func f(_ v: Double) -> String { String(format: "%.6f", v == 0 ? 0 : v) }
func row(_ kind: String, _ values: [String]) { print(([kind] + values).joined(separator: "\t")) }

// MARK: What happens to a timer, one thing after another

struct Story {
    let name: String
    /// When it is told something, and what.
    let told: [(at: Double, aim: Light.Aim)]
    let until: Double

    /// Where the light is at `now`, `loud` being the alarm's voice throughout.
    func state(_ now: Double, loud: Double?, still: Bool) -> Light.State {
        told.reduce(Light.State()) { s, next in
            next.at <= now ? Light.turn(s, to: next.aim, next.at, loud: loud, still: still) : s
        }
    }
    func look(_ now: Double, loud: Double? = nil, still: Bool = false) -> Light.Look {
        Light.look(state(now, loud: loud, still: still), now, loud: loud, still: still)
    }
    /// The same, for the other side to read.
    var written: String {
        told.map { at, aim in
            switch aim {
            case .off:                     return "\(at) off"
            case .counting(let e, let t, let c): return "\(at) counting \(e) \(t) \(c.r) \(c.g) \(c.b)"
            case .paused(let left, let t): return "\(at) paused \(left) \(t)"
            case .ringing(let c):          return "\(at) ringing \(c ? 1 : 0)"
            case .waiting(let c):          return "\(at) waiting \(c ? 1 : 0)"
            case .hearing(let c):          return "\(at) hearing \(c ? 1 : 0)"
            case .thanking:                return "\(at) thanking"
            }
        }.joined(separator: ";")
    }
}

let orange = Light.RGB(255, 159, 10), green = Light.RGB(48, 209, 88)
let stories = [
    Story(name: "a minute, start to answer", told: [
        (0, .counting(ends: 60, total: 60, tint: orange)), (60, .ringing(christmas: false)), (63, .thanking), (64.3, .off),
    ], until: 66),
    Story(name: "paused, resumed, a minute more", told: [
        (0, .counting(ends: 100, total: 100, tint: orange)), (20, .paused(left: 80, total: 100)),
        (30, .counting(ends: 110, total: 100, tint: orange)), (30.4, .counting(ends: 170, total: 139.6, tint: orange)),
    ], until: 40),
    Story(name: "paused inside the last ten, and stopped", told: [
        (0, .counting(ends: 30, total: 30, tint: green)), (24, .paused(left: 6, total: 30)),
        (26, .counting(ends: 32, total: 30, tint: green)), (28, .off),
    ], until: 30),
    Story(name: "a minute more inside the last ten", told: [
        (0, .counting(ends: 20, total: 20, tint: orange)), (15, .counting(ends: 80, total: 65, tint: orange)),
    ], until: 18),
    Story(name: "five seconds in all, ringing Christmas until it gives up", told: [
        (0, .counting(ends: 5, total: 5, tint: orange)), (5, .ringing(christmas: true)), (65.2, .waiting(christmas: true)),
    ], until: 70),
    Story(name: "choosing a sound", told: [
        (0, .hearing(christmas: false)), (2, .hearing(christmas: true)), (4, .off),
    ], until: 6),
]

let islands = [
    Light.Island(width: 330, height: 32, corner: 12), Light.Island(width: 640, height: 190, corner: 24),
    Light.Island(width: 900, height: 260, corner: 24), Light.Island(width: 640, height: 190, corner: 24, edge: .bottom),
    Light.Island(width: 46, height: 180, corner: 14, edge: .left, shoulder: 1),
    Light.Island(width: 46, height: 180, corner: 14, edge: .right, shoulder: 1),
    Light.Island(width: 640, height: 190, corner: 24, edge: .right, shoulder: 0.3),
    Light.Island(width: 330, height: 32, corner: 14, edge: .none), Light.Island(width: 330, height: 32, corner: 12, lift: 0.3),
    Light.Island(width: 330, height: 32, corner: 12, lift: 1),
]

/// A sound for the arithmetic, and not for the ears: any fixed numbers do.
let noise = AlarmMix.Recording(rate: 4000, samples: (0..<6000).map { (i: Int) -> Int16 in
    let v: Int = i * i * 7 + i * 31
    return Int16(v % 24001 - 12000)
})

// MARK: The tables

func dumpLight() {
    for (kind, v) in [("glide", Light.glide), ("tinting", Light.tinting), ("crossing", Light.crossing),
                      ("settling", Light.settling), ("last", Light.last), ("thanks", Light.thanks),
                      ("thanksFade", Light.thanksFade), ("breathing", Light.breathing), ("reach", Light.reach),
                      ("sideReach", Light.sideReach), ("flare", Light.flare), ("shoulderFlare", Light.shoulderFlare),
                      ("bleed", Light.bleed), ("partySpan", Light.partySpan), ("partyTurn", Light.partyTurn),
                      ("firstSparks", Double(Light.firstSparks)), ("moreSparks", Double(Light.moreSparks)),
                      ("sparkEvery", Light.sparkEvery), ("sparkLife", Light.sparkLife)] {
        row("const", [kind, f(v)])
    }
    for (name, colours) in [("gold", [Light.gold, Light.goldCore]), ("grey", [Light.grey]), ("amber", Light.amber),
                            ("green", Light.green), ("party", Light.party)] {
        row("colour", [name] + colours.flatMap { [f($0.r), f($0.g), f($0.b)] })
    }
    for (name, strokes) in [("solid", Light.solid), ("track", [Light.track]), ("gauge", Light.gauge)] {
        row("stroke", [name] + strokes.flatMap { [f($0.width), f($0.blur), f($0.opacity)] })
    }
    for lit in stride(from: 0.0, through: 1, by: 0.125) { row("white", [f(lit), f(Light.white(lit))]) }
    for story in stories {
        for (loud, still) in [(nil, false), (0.35, false), (nil, true)] as [(Double?, Bool)] {
            var now = 0.0
            while now <= story.until {
                let l = story.look(now, loud: loud, still: still)
                row("look", [story.written, f(now), f(loud ?? -1), still ? "1" : "0"]
                    + [l.share, l.speed, l.glow.r, l.glow.g, l.glow.b, l.core.r, l.core.g, l.core.b,
                       l.gauge, l.amber, l.green, l.party].map(f))
                // How often to draw does not depend on how loud it is.
                if loud == nil {
                    let p = Light.pace(story.state(now, loud: loud, still: still), now, still: still)
                    let every: Double
                    switch p.pace { case .live: every = 0; case .still: every = -1; case .every(let s): every = s }
                    row("pace", [story.written, f(now), "-1", still ? "1" : "0", f(every), f(p.until ?? -1)])
                }
                // Closer together where something has just been said.
                now += story.told.contains { now - $0.at >= -0.001 && now - $0.at < 0.8 } ? 0.21 : 3.1
            }
        }
    }
    for i in islands {
        let line = Light.outline(i)
        let given = [f(i.width), f(i.height), f(i.corner), i.edge.rawValue, f(i.shoulder), f(i.lift)]
        row("line", given + [f(Double(line.count)), f(Light.length(line))]
            + stride(from: 0, to: line.count, by: 3).flatMap { [f(line[$0].x), f(line[$0].y)] })
        row("seams", given + Light.seams(i).flatMap { [f($0.minX), f($0.minY), f($0.width), f($0.height)] })
        for share in [0.002, 0.1, 0.63, 1] {
            let lit = Light.lit(line, share: share)
            row("lit", given + [f(share), f(Double(lit.count)), f(Light.length(lit))]
                + [lit.first, lit.last].flatMap { [f($0?.x ?? 0), f($0?.y ?? 0)] })
        }
    }
    let line = Light.outline(islands[1])
    for (t, stop) in [(0, .infinity), (0.3, .infinity), (1.1, .infinity), (7.77, .infinity), (3, 2.2), (9, 2.2)] as [(Double, Double)] {
        let all = Light.sparks(line, t, stop: stop)
        row("sparks", [f(t), stop.isFinite ? f(stop) : "-1", f(Double(all.count))] + all.prefix(4).flatMap {
            [f($0.x), f($0.y), f($0.tailX), f($0.tailY), f($0.size), f(Double($0.colour)), f($0.opacity)]
        })
    }
}

func dumpFace() {
    for v in [-1, 0, 0.001, 0.4, 1, 9.99, 10, 59.2, 60, 61, 299.5, 1500, 3599, 3599.4, 3600, 3661, 36000, 86399] {
        row("clock", [f(v), TimerFace.clock(v)])
        row("tick", [f(v), f(TimerFace.nextTick(max(0, v)))])
    }
    for v in [1, 45, 60, 90, 1500, 2700, 3600, 3900, 7200, 86399] as [Double] { row("length", [f(v), TimerFace.length(v)]) }
    for d in stride(from: -5.0, through: 5, by: 0.4) {
        let r = TimerFace.row(d)
        row("row", [f(d), f(r.angle), f(r.scale), f(r.opacity)])
    }
    for (offset, speed) in [(0.4, 0), (0.6, 0), (-2, -30), (12.2, 40), (12.2, -400), (57, 90), (30.49, 0.1)] as [(Double, Double)] {
        for top in [23, 59] {
            row("stop", [f(offset), f(speed), "\(top)", "\(TimerFace.stop(offset, speed: speed, top: top))"])
        }
    }
    for (before, digit) in [(nil, 7), (2, 3), (2, 5), (5, 9), (6, 1), (45, 5), (0, 0)] as [(Int?, Int)] {
        for top in [23, 59] {
            row("typed", ["\(before ?? -1)", "\(digit)", "\(top)", "\(TimerFace.typed(before, digit, top: top))"])
        }
    }
}

func dumpMix() {
    func say(_ given: [String], _ m: AlarmMix.Mix) {
        let every = max(1, m.samples.count / 40)
        row("mix", given + ["\(m.samples.count)", "\(m.samples.reduce(0) { $0 + abs(Int($1)) })", "\(m.levels.count)"]
            + stride(from: 0, to: m.samples.count, by: every).prefix(40).map { "\(m.samples[$0])" }
            + [0, 0.013, 0.5, 1.234, m.seconds - 0.03, m.seconds + 1].map { f(m.level(at: $0)) })
    }
    for (loop, soft, seconds) in [(1.2, true, 12), (0.7, false, 5), (0.05, false, 2)] as [(Double, Bool, Double)] {
        say(["ring", f(loop), soft ? "1" : "0", f(seconds)], AlarmMix.ring(noise, loop: loop, soft: soft, seconds: seconds))
    }
    for (loop, turns) in [(1.2, 1), (1, 2)] as [(Double, Int)] {
        say(["preview", f(loop), "\(turns)", "0"], AlarmMix.preview(noise, loop: loop, turns: turns))
    }
}

func dumpSounds() {
    row("standard", [AlarmSound.standard])
    row("times", [AlarmMix.ringing, AlarmMix.softFrom, AlarmMix.softOver, AlarmMix.lastFade, AlarmMix.levelRate].map(f))
    for s in AlarmSound.all { row("sound", [s.id, s.name, s.christmas ? "1" : "0", f(s.loop), "\(s.turns)", s.file]) }
}

// MARK: The tests

@main enum TimerTests {
    static func main() {
        if let at = CommandLine.arguments.firstIndex(of: "--dump") {
            switch CommandLine.arguments.dropFirst(at + 1).first {
            case "light": dumpLight()
            case "face": dumpFace()
            case "mix": dumpMix()
            case "sounds": dumpSounds()
            default: print("--dump light|face|mix|sounds"); exit(2)
            }
            return
        }

        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print("  \(ok ? "✓" : "✗") \(what)")
            if !ok { failures += 1 }
        }
        func near(_ a: Double, _ b: Double, _ by: Double = 0.001) -> Bool { abs(a - b) <= by }

        print("— The light never steps")
        for story in stories {
            // At sixty frames a second: how much one frame differs from the next,
            // in length and in light. The most it is ever asked to do is to go
            // from out to full, and that takes it half a second.
            var jump = 0.0, flash = 0.0, now = 1.0 / 60
            var before = story.look(0)
            while now < story.until {
                let l = story.look(now)
                if before.gauge > 0.02, l.gauge > 0.02 { jump = max(jump, abs(l.share - before.share)) }
                flash = max(flash, abs(l.gauge - before.gauge), abs(l.amber - before.amber),
                            abs(l.green - before.green), abs(l.party - before.party))
                before = l
                now += 1.0 / 60
            }
            check(jump < 0.05 && flash < 0.09, "\(story.name): at most \(f(jump)) of its length and \(f(flash)) of its light a frame")
        }
        for story in stories {
            for (n, told) in story.told.enumerated() where n > 0 {
                let a = story.look(told.at - 0.0001), b = story.look(told.at)
                // Dark, or down to nothing: there is no light to be met.
                guard a.gauge > 0.02, b.gauge > 0.02, a.share > 0.001 else { continue }
                check(near(a.share, b.share) && near(a.speed, b.speed, 0.01),
                      "\(story.name): told something at \(told.at) s, it is met where it was and as fast")
            }
        }

        print("— It says the time left")
        let run = stories[0]
        for left in [55, 40, 25, 12] as [Double] {
            check(near(run.look(60 - left).share, left / 60), "\(Int(left)) s left of a minute")
        }
        check(near(run.look(55).share, 0.5), "the last ten have the whole light to themselves: 5 s is half of it")
        check(near(run.look(59.99).share, 0.001, 0.002), "and it is out when they are")
        check(run.look(59).glow == Light.gold, "in gold")
        check(run.look(30).glow == orange, "and in the timer's own colour before that")
        check(stories[1].look(29).glow == Light.grey, "grey while it is paused")
        check(near(stories[1].look(25).share, stories[1].look(29.9).share, 0.00001), "and it keeps still")
        check(near(stories[1].look(39).share, (170.0 - 39) / 139.6), "a minute more: as long as what is left now")
        check(near(run.look(0.4, still: true).share, 59.6 / 60), "with less motion, it is where it belongs at once")

        print("— Nothing is drawn that does not move")
        func pace(_ aim: Light.Aim, _ since: Double, still: Bool = false) -> Light.Pace {
            Light.pace(Light.turn(Light.State(), to: aim, 0), since, still: still).pace
        }
        check(pace(.off, 2) == .still && pace(.paused(left: 5, total: 60), 2) == .still, "off, or paused")
        check(pace(.waiting(christmas: false), Light.breathing + 1) == .still, "an alarm left alone for ten minutes")
        check(pace(.thanking, Light.thanks) == .still, "an answered one")
        check(pace(.ringing(christmas: true), 2, still: true) == .still, "a ringing one, with less motion")
        check(pace(.counting(ends: 1500, total: 1500, tint: orange), 5) == .every(0.5), "twenty-five minutes: twice a second")
        check(pace(.counting(ends: 1500, total: 1500, tint: orange), 1495) == .live, "and every frame at the end")
        let told = Light.turn(Light.State(), to: .counting(ends: 1500, total: 1500, tint: orange), 0)
        check(Light.pace(told, 5).until == 1490, "which it wakes up for")

        print("— The line")
        let closed = Light.outline(islands[0]), open = Light.outline(islands[1])
        check(near(closed[0].x - 165, open[0].x - 320) && closed[0].y == 0, "its ends stay where they are when the island opens")
        for i in islands {
            let line = Light.outline(i), lit = Light.lit(line, share: 0.5)
            let side = i.edge == .left || i.edge == .right
            let middle = side && i.lift < 0.5 ? i.height / 2 : i.width / 2
            func along(_ p: Light.Point) -> Double { side && i.lift < 0.5 ? p.y : p.x }
            check(near(along(lit[0]) - middle, middle - along(lit[lit.count - 1])), "\(i.edge) \(Int(i.width))×\(Int(i.height)): lit evenly about the middle")
        }
        check(Light.lit(open, share: 0).isEmpty, "nothing left, nothing lit")

        print("— Times")
        check(TimerFace.clock(1500) == "25:00" && TimerFace.clock(3600) == "1:00:00", "25:00 and 1:00:00")
        check(TimerFace.clock(0.2) == "0:01" && TimerFace.clock(0) == "0:00", "zero only when the time is up")
        check(TimerFace.length(2700) == "45 min" && TimerFace.length(3900) == "1 h 05", "45 min and 1 h 05")
        check(near(TimerFace.nextTick(12.3), 0.3) && TimerFace.nextTick(12) == 1, "the figures change on the second")
        check(TimerFace.stop(58, speed: 90, top: 59) == 59 && TimerFace.stop(1, speed: -90, top: 59) == 0, "a wheel stops at its ends")
        check(TimerFace.typed(4, 5, top: 59) == 45 && TimerFace.typed(4, 5, top: 23) == 5, "typing 45: minutes, but not hours")

        print("— The alarm")
        let m = AlarmMix.ring(noise, loop: 1.2, soft: true, seconds: 12)
        check(near(m.seconds, 12), "as long as it was asked to be")
        check(m.level(at: 0.8) < m.level(at: 9.5) * 0.45, "a soft start is soft")
        check(abs(Int(m.samples[m.samples.count - 1])) < 20, "and it ends in silence")
        check(m.level(at: -1) == 0 && m.level(at: 99) == 0, "no light before it or after it")
        let written = AlarmMix.wav(m)
        check(AlarmMix.read([UInt8](written))?.samples == m.samples, "written as a file and read back, it is the same")
        check(AlarmMix.read(Array("RIFF----WAVEdata".utf8)) == nil && AlarmMix.read([]) == nil, "and something else is not a sound")

        print("— The sounds")
        check(AlarmSound.standard == "arcade" && AlarmSound.find("gone").id == "arcade", "Arcade, and for a sound that is gone too")
        check(AlarmSound.group(christmas: false).count == 11 && AlarmSound.group(christmas: true).count == 6, "eleven, and six for Christmas")
        check(Set(AlarmSound.all.map(\.id)).count == AlarmSound.all.count, "each once")
        for s in AlarmSound.all {
            let path = "NotchBuddy/Resources/sounds/\(s.file).wav"
            guard let bytes = FileManager.default.contents(atPath: path), let r = AlarmMix.read([UInt8](bytes)) else {
                check(false, "\(s.id): \(path) is a mono 16-bit WAV"); continue
            }
            let seconds = Double(r.samples.count) / Double(r.rate)
            let peak = r.samples.reduce(0) { max($0, abs(Int($1))) }
            let mix = AlarmMix.ring(r, loop: s.loop, soft: false)
            let clipped = mix.samples.filter { abs(Int($0)) >= 32767 }.count
            check(seconds >= s.loop - 0.01 && peak > 6000 && clipped < 20,
                  "\(s.id): \(String(format: "%.1f", seconds)) s around a turn of \(s.loop), and a minute of it does not clip")
        }

        print(failures == 0 ? "All timer tests passed" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
