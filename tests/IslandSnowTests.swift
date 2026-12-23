import Foundation

// The snow on the island's floor: what it promises, and a script both
// platforms run.
//
// `--dump` prints the script's samples for tests/island-snow-parity.ts, which
// runs the same steps through windows/src/island/snow.ts and compares.

@main
enum IslandSnowTests {
    static var failures = 0

    static func check(_ ok: Bool, _ what: String) {
        print("  \(ok ? "✓" : "✗") \(what)")
        if !ok { failures += 1 }
    }

    /// One line of the dump: a name, then numbers.
    static func sample(_ name: String, _ snow: IslandSnow, width: Double) -> String {
        var values: [Double] = [snow.depth, snow.openFor, snow.isSettled ? 1 : 0, Double(snow.flakes.count)]
        let visible = IslandSnow.visible(width: width)
        for i in stride(from: visible.lowerBound, through: visible.upperBound, by: 4) {
            values.append(snow.height(i))
        }
        for flake in snow.flakes {
            values += [flake.x, flake.y, flake.vx, flake.vy, flake.life, flake.size]
        }
        return ([name] + values.map { String(format: "%.9f", $0) }).joined(separator: "\t")
    }

    /// The script. tests/island-snow-parity.ts has the same steps, in the same
    /// order: change one and change the other.
    static func script() -> [String] {
        var lines: [String] = []
        var snow = IslandSnow()
        let frame = 1.0 / 60.0

        // Open for twenty seconds, at the slow tick.
        for _ in 0..<40 { snow.step(dt: 0.5, width: 640, expanded: true, pointer: nil) }
        lines.append(sample("grown", snow, width: 640))

        // Swept to the right, 600 points a second.
        var x = 120.0
        while x <= 520 {
            snow.step(dt: frame, width: 640, expanded: true, pointer: (x: x, above: 3))
            x += 10
        }
        lines.append(sample("swept", snow, width: 640))

        // Held still in the snow for half a second.
        for _ in 0..<30 { snow.step(dt: frame, width: 640, expanded: true, pointer: (x: 300, above: 2)) }
        lines.append(sample("parted", snow, width: 640))

        // Swept back, faster.
        x = 500
        while x >= 100 {
            snow.step(dt: frame, width: 640, expanded: true, pointer: (x: x, above: 5))
            x -= 16
        }
        lines.append(sample("swept-back", snow, width: 640))

        // Left alone for three seconds.
        for _ in 0..<180 { snow.step(dt: frame, width: 640, expanded: true, pointer: nil) }
        lines.append(sample("refilling", snow, width: 640))

        // Closed.
        for _ in 0..<30 { snow.step(dt: frame, width: 288, expanded: false, pointer: nil) }
        lines.append(sample("closed", snow, width: 288))

        // The falling flakes have no state, so a few of them at a few moments
        // is the whole comparison.
        var falling: [Double] = []
        for time in [0, 1.5, 1234.567] {
            for i in [0, 1, 57, IslandSnow.fallCount - 1] {
                let flake = IslandSnow.falling(i, time: time)
                falling += [flake.x, flake.y, flake.radius, flake.alpha,
                            IslandSnow.fallVisibility(y: flake.y, height: 120)]
            }
        }
        lines.append((["falling"] + falling.map { String(format: "%.9f", $0) }).joined(separator: "\t"))

        // The foot of a docked tab: left alone, ploughed, a slot more, two
        // fewer, and with less motion.
        var foot = IslandSnowFoot(width: 56, height: 206, ear: 17, corner: 20)
        lines.append(sample("foot", foot))
        for _ in 0..<(60 * 12) { foot.step(dt: frame, pointer: nil) }
        lines.append(sample("foot-falling", foot))
        for i in 0..<23 { foot.step(dt: frame, pointer: (x: 50 - 2 * Double(i), above: 4)) }
        lines.append(sample("foot-ploughed", foot))
        foot.resize(height: 260)
        for _ in 0..<(30 * 6) { foot.step(dt: 1.0 / 30.0, pointer: nil) }
        lines.append(sample("foot-taller", foot))
        foot.resize(height: 152)
        for _ in 0..<(60 * 4) { foot.step(dt: frame, pointer: nil) }
        lines.append(sample("foot-shorter", foot))
        lines.append(sample("foot-still", .still(width: 56, height: 206, ear: 17, corner: 20)))
        return lines
    }

    static func sample(_ name: String, _ foot: IslandSnowFoot) -> String {
        var values: [Double] = [foot.time, Double(foot.met), Double(foot.landed), Double(foot.falling.count),
                                Double(foot.resting.count), Double(foot.bank.flakes.count)]
        for x in stride(from: 0.0, through: 56, by: 4) { values += [foot.surface(x), foot.bed(at: x)] }
        for f in foot.falling {
            values += [f.x, f.y, f.vx, f.vy, f.radius, f.turn, f.spent ?? -1, Double(f.kind), foot.alpha(f)]
        }
        for q in foot.resting { values += [q.x, q.left] }
        for f in foot.bank.flakes { values += [f.x, f.y] }
        return ([name] + values.map { String(format: "%.9f", $0) }).joined(separator: "\t")
    }

    /// The snow at a docked tab's foot: comes in, stays in, lies down.
    static func foot() {
        print("\nAt a docked tab's foot")
        let frame = 1.0 / 60.0
        for height in [152.0, 206.0, 260.0, 692.0] {
            var foot = IslandSnowFoot(width: 56, height: height, ear: 17, corner: 20)
            let start = foot.surface(28)
            var out = 0, bad = 0, up = 0, jump = 0.0
            var free = (dx: 0.0, dy: 0.0)
            for _ in 0..<(60 * 40) {
                let before = foot.falling
                foot.step(dt: frame, pointer: nil)
                for (a, b) in zip(before, foot.falling) {
                    if !b.x.isFinite || !b.y.isFinite { bad += 1 }
                    if b.y > foot.ear, b.x > foot.wall(at: b.y) - b.radius + 1e-9 { out += 1 }
                    guard b.age > a.age else { continue }   // landed, and another came in
                    if b.y < a.y { up += 1 }
                    if a.spent == nil && b.spent == nil {
                        jump = max(jump, abs(b.vx - a.vx), abs(b.vy - a.vy))
                        free.dx += b.x - a.x
                        free.dy += b.y - a.y
                    }
                }
            }
            let angle = atan2(free.dx, free.dy) * 180 / Double.pi
            check(out == 0 && bad == 0, "\(Int(height)) pt: no flake leaves by the open side")
            check(up == 0 && jump < 8, "never rises and never jerks (\(String(format: "%.1f", jump)))")
            check(abs(angle - IslandSnowFoot.angle) < 4, "blows in at about 20 degrees (\(String(format: "%.1f", angle)))")
            check(foot.met > 20 && foot.landed > 60, "meets the side \(foot.met) times and lands \(foot.landed)")
            check(foot.surface(28) < start - 2, "gathers from a dusting into a bank")
            check(foot.surface(52) < foot.surface(4), "leaning the way the wind blows")
        }

        var foot = IslandSnowFoot(width: 56, height: 206, ear: 17, corner: 20)
        for _ in 0..<(60 * 20) { foot.step(dt: frame, pointer: nil) }
        let lying = foot.surface(28)
        for x in stride(from: 50.0, through: 6, by: -2) { foot.step(dt: frame, pointer: (x: x, above: 4)) }
        check(foot.surface(28) > lying + 2, "the pointer ploughs it")
        check(foot.bank.flakes.allSatisfy { abs($0.x) <= 28 }, "and what it throws stays inside")
        for _ in 0..<(60 * 20) { foot.step(dt: frame, pointer: nil) }
        check(abs(foot.surface(28) - lying) < 1.5, "and it fills back in")

        let depth = foot.floor - foot.surface(28)
        foot.resize(height: 260)
        check(abs(foot.floor - foot.surface(28) - depth) < 1e-9, "a new slot leaves the bank as it was")
        for _ in 0..<(60 * 5) { foot.step(dt: frame, pointer: nil) }
        foot.resize(height: 152)
        for _ in 0..<(60 * 5) { foot.step(dt: frame, pointer: nil) }
        check(foot.falling.allSatisfy { $0.y <= foot.ear || $0.x <= foot.wall(at: $0.y) },
              "and one taken away leaves nothing outside")
        let still = IslandSnowFoot.still(width: 56, height: 206, ear: 17, corner: 20)
        check(still.falling.isEmpty && still.surface(28) < still.floor - 3, "with less motion it only lies there")
    }

    static func main() {
        if CommandLine.arguments.contains("--dump") {
            print(script().joined(separator: "\n"))
            return
        }
        let frame = 1.0 / 60.0
        foot()

        print("\nThe bank")
        check(IslandSnow.depth(openFor: 0) == IslandSnow.restDepth, "opens at the resting depth")
        var last = IslandSnow.restDepth
        var monotone = true
        for second in 1...300 {
            let d = IslandSnow.depth(openFor: Double(second))
            if d < last || d > IslandSnow.maxDepth { monotone = false }
            last = d
        }
        check(monotone, "only gets deeper, and never past the maximum")
        check(IslandSnow.maxDepth - IslandSnow.depth(openFor: IslandSnow.grownAfter) < 0.03,
              "has finished growing by the time the clock stops")
        check(IslandSnow.shape.allSatisfy { $0 >= 0.44 - 1e-9 && $0 <= 1 + 1e-9 },
              "has a surface between 0.44 and 1 of its depth")
        check(IslandSnow.capHeight < 10, "stays inside the 10 pt every view leaves above the floor")

        print("\nLeft alone")
        var snow = IslandSnow()
        check(snow.isSettled && !snow.isGrowing, "starts settled")
        for _ in 0..<120 { snow.step(dt: 0.5, width: 640, expanded: true, pointer: nil) }
        check(abs(snow.depth - IslandSnow.depth(openFor: 60)) < 1e-9, "is as deep as a minute open makes it")
        check(snow.isSettled && snow.isGrowing, "is settled while it grows: a slow tick is enough")
        for _ in 0..<240 { snow.step(dt: 0.5, width: 640, expanded: true, pointer: nil) }
        check(!snow.isGrowing, "stops growing, so the ticker can stop")
        snow.step(dt: frame, width: 640, expanded: true, pointer: (x: 300, above: 40))
        check(snow.isSettled, "ignores a pointer that is above it")
        snow.step(dt: frame, width: 640, expanded: true, pointer: (x: 700, above: 3))
        check(snow.isSettled, "ignores a pointer that is beside the island")

        print("\nSwept")
        let centre = IslandSnow.column(at: 0)
        let before = snow.height(centre)
        var x = 200.0
        var thrown = 0
        var overCap = false
        while x <= 440 {
            snow.step(dt: frame, width: 640, expanded: true, pointer: (x: x, above: 3))
            thrown = max(thrown, snow.flakes.count)
            for i in 0..<IslandSnow.columns where snow.height(i) > IslandSnow.capHeight || snow.height(i) < 0 {
                overCap = true
            }
            x += 8
        }
        check(snow.height(centre) < before * 0.5, "leaves a gap where the pointer went")
        check(snow.height(centre) >= IslandSnow.dusting * 0.9, "but never sweeps the floor bare")
        check(thrown > 0 && thrown <= IslandSnow.maxFlakes, "throws flakes, and not more than the limit")
        check(snow.flakes.allSatisfy { $0.vx > 0 }, "throws them the way the pointer was going")
        check(!overCap, "never heaps past the cap")
        check(!snow.isSettled, "is moving, so the ticker runs")

        for _ in 0..<(60 * 40) { snow.step(dt: frame, width: 640, expanded: true, pointer: nil) }
        check(snow.isSettled && snow.flakes.isEmpty, "comes to rest once it is left alone")
        check(abs(snow.height(centre) - before) < 0.05, "and the gap has filled back in")

        print("\nA pointer resting in it")
        var still = IslandSnow()
        let resting = still.height(centre)
        for _ in 0..<60 { still.step(dt: frame, width: 640, expanded: false, pointer: (x: 320, above: 2)) }
        check(still.height(centre) < resting * 0.5, "parts the snow")
        check(still.flakes.isEmpty, "and throws nothing")
        let side = IslandSnow.column(at: IslandSnow.radius + 4)
        let other = IslandSnow.column(at: -IslandSnow.radius - 4)
        check(still.offsets[side] > 0 && still.offsets[other] > 0, "to both sides")

        print("\nClosing")
        var closing = IslandSnow()
        for _ in 0..<120 { closing.step(dt: 0.5, width: 640, expanded: true, pointer: nil) }
        for _ in 0..<60 { closing.step(dt: frame, width: 288, expanded: false, pointer: nil) }
        check(closing.depth == IslandSnow.restDepth && closing.isSettled,
              "thins back to the resting depth within a second, and settles")

        print("\nFalling")
        var faint = true, inField = true
        for i in 0..<IslandSnow.fallCount {
            for time in [0, 7.3, 512.9, 86_400.25] {
                let flake = IslandSnow.falling(i, time: time)
                if flake.alpha > 0.45 + 1e-9 || flake.radius > 1.7 + 1e-9 { faint = false }
                if flake.y < 0 || flake.y >= IslandSnow.fallPeriod
                    || abs(flake.x) > IslandSnow.fallField / 2 + 6 { inField = false }
            }
        }
        check(faint, "no flake is as much as half opaque, or wider than 3.4 pt")
        check(inField, "every flake stays in the field, at any hour")
        check(IslandSnow.fallVisibility(y: 0, height: 100) == 0
              && IslandSnow.fallVisibility(y: 100, height: 100) == 0
              && IslandSnow.fallVisibility(y: 101, height: 100) == 0
              && IslandSnow.fallVisibility(y: 50, height: 100) == 1,
              "a flake fades in at the top, out at the floor, and is gone below it")
        let a = IslandSnow.falling(3, time: 10), b = IslandSnow.falling(3, time: 10.5)
        check(b.y > a.y && b.y - a.y < 14, "they fall, and slowly")

        print("")
        if failures > 0 {
            print("\(failures) failed")
            exit(1)
        }
        print("All island snow tests passed")
    }
}
