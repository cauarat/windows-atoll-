import CoreGraphics
import Foundation

// One island becoming two. What must hold: it starts in the hand and ends
// exactly at home, the neck is there at the start of a split and gone after it,
// and no flight throws the half off the screen.
//
// `--dump` prints the table the TypeScript port is checked against.

@main
enum IslandMitosisTests {
    typealias M = IslandMitosisMotion

    static let places: [(name: String, hand: CGRect, home: CGRect)] = [
        ("near", CGRect(x: 700, y: 60, width: 360, height: 32), CGRect(x: 720, y: 0, width: 360, height: 32)),
        ("far", CGRect(x: 500, y: 980, width: 360, height: 32), CGRect(x: 720, y: 0, width: 360, height: 32)),
        ("tab", CGRect(x: 700, y: 400, width: 360, height: 32), CGRect(x: 0, y: 380, width: 44, height: 220)),
        ("next display", CGRect(x: 2600, y: 500, width: 360, height: 32), CGRect(x: 720, y: 0, width: 360, height: 32)),
        ("still", CGRect(x: 720, y: 0, width: 360, height: 32), CGRect(x: 720, y: 0, width: 360, height: 32)),
    ]
    static let times: [CGFloat] = [0, 0.1, 0.25, 0.42, 0.46, 0.5, 0.6, 0.75, 0.9, 1]

    static func main() {
        if CommandLine.arguments.contains("--dump") { dump(); return }
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print("  \(ok ? "✓" : "✗") \(what)")
            if !ok { failures += 1 }
        }
        func near(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.midX - b.midX) < 0.01 && abs(a.midY - b.midY) < 0.01
                && abs(a.width - b.width) < 0.01 && abs(a.height - b.height) < 0.01
        }

        for p in places where p.name != "still" {
            print("\n\(p.name)")
            check(near(M.split(0, hand: p.hand, home: p.home).half, p.hand), "a split starts in the hand")
            check(near(M.split(1, hand: p.hand, home: p.home).half, p.home), "…and ends exactly at home")
            check(M.split(0.1, hand: p.hand, home: p.home).neck > 0, "…joined by a neck at first")
            check(M.split(0.5, hand: p.hand, home: p.home).neck == 0, "…which has snapped half way")
            check(near(M.intoHand(0, hand: p.hand, home: p.home).half, p.home), "a fuse starts at home")
            check(near(M.intoHand(1, hand: p.hand, home: p.home).half, p.hand), "…and ends in the hand")
            check(near(M.homeward(0, from: p.hand, home: p.home).half, p.hand), "a way home starts where it was let go")
            check(near(M.homeward(1, from: p.hand, home: p.home).half, p.home), "…and ends exactly at home")
            // How far past home it goes, along the way it came.
            let dx = p.home.midX - p.hand.midX, dy = p.home.midY - p.hand.midY, d = hypot(dx, dy)
            let past = stride(from: CGFloat(0), through: 1, by: 0.01).map { t -> CGFloat in
                let h = M.split(t, hand: p.hand, home: p.home).half
                return ((h.midX - p.hand.midX) * dx + (h.midY - p.hand.midY) * dy) / d - d
            }.max() ?? 0
            check(past < 20, "it goes past home by a few points only (\(Int(past.rounded())))")
        }
        print("\nstill")
        let s = places.last!
        check(times.allSatisfy { M.split($0, hand: s.hand, home: s.home).half == s.home }, "nothing to split over no distance")
        check(M.snapAt < M.splitDuration, "the neck snaps during the split")
        print(failures == 0 ? "\nAll passed" : "\n\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    static func dump() {
        func n(_ v: CGFloat) -> String {
            let s = String(format: "%.4f", Double(v))
            return s == "-0.0000" ? "0.0000" : s
        }
        func b(_ r: CGRect) -> [String] { [n(r.midX), n(r.midY), n(r.width), n(r.height)] }
        for p in places {
            for t in times {
                for (kind, f) in [("split", M.split(t, hand: p.hand, home: p.home)),
                                  ("intoHand", M.intoHand(t, hand: p.hand, home: p.home)),
                                  ("homeward", M.homeward(t, from: p.hand, home: p.home))] {
                    print(([kind, n(t)] + b(p.hand) + b(p.home) + b(f.half) + [n(f.neck), n(f.home)])
                        .joined(separator: "\t"))
                }
            }
        }
    }
}
