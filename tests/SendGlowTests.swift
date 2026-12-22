import CoreGraphics
import Foundation

/// The light a sent message leaves (`SendGlowMotion`): what was approved, held
/// to. `--dump` writes the table the TypeScript port is checked against.
@main
enum SendGlowTests {
    static func main() {
        if CommandLine.arguments.contains("--dump") { dump(); return }
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print("  \(ok ? "✓" : "✗") \(what)")
            if !ok { failures += 1 }
        }
        typealias M = SendGlowMotion

        // A card that stays.
        let stays = M.Times(at: 10, fadeFrom: 10 + M.hold, cutAt: nil)
        check(M.light(9.99, stays) == 0, "dark before the answer")
        check(M.light(10, stays) == 1 && M.light(10.9, stays) == 1, "fully lit for all of the hold")
        check(M.light(10 + M.hold + M.fade, stays) == 0, "dark once it has faded")
        check(stays.goneAt.map { abs($0 - 11.45) < 1e-9 } == true, "and that is when it says it is gone")

        // One that closes, before and after closing.
        let open = M.Times(at: 10, fadeFrom: nil, cutAt: nil)
        check(M.light(60, open) == 1 && open.goneAt == nil, "a card still open stays lit")
        let closing = M.Times(at: 10, fadeFrom: 10.9 + M.afterClosing, cutAt: nil)
        check(M.light(10.9 + 0.45, closing) == 1, "still fully lit when the card has folded")

        // Typing puts it out.
        let cut = M.Times(at: 10, fadeFrom: 10.9, cutAt: 10.4)
        check(M.light(10.4 + M.cut, cut) == 0, "typing puts it out at once")
        check(cut.goneAt.map { abs($0 - 10.55) < 1e-9 } == true, "and it is gone then, not later")

        var falls = true, last = 1.0
        for i in 0...200 {
            let now = M.light(10.9 + Double(i) * 0.005, stays)
            if now > last + 1e-12 { falls = false }
            last = now
        }
        check(falls, "it never brightens again on the way out")

        // The wave.
        check(M.grow(0) == 0 && M.grow(M.wave) == 1, "the wave runs from nothing to everywhere")
        let edges = (0...60).map { M.reach(M.wave * Double($0) / 60, width: 640, height: 160) }
        let moves = zip(edges, edges.dropFirst()).map { $1 - $0 }
        check(moves.max()! - moves.min()! < 1e-9, "at one speed all the way across")
        for (w, h) in [(640.0, 150.0), (640, 420), (380, 34), (30, 200)] {
            check(M.reach(M.wave, width: w, height: h) - M.feather >= hypot(w, h) - 1e-9,
                  "no dark corner left on \(Int(w))×\(Int(h))")
        }

        // Green is green, red is red.
        check(M.palette(sent: true).near.g > M.palette(sent: true).near.r, "green when it went")
        check(M.palette(sent: false).near.r > M.palette(sent: false).near.g, "red when it did not")

        // Mochi.
        let rest = M.hop(0), done = M.hop(M.hopLength)
        for (name, h) in [("starts", rest), ("ends", done)] {
            check(abs(h.y) < 1e-9 && abs(h.sx - 1) < 1e-9 && abs(h.sy - 1) < 1e-9 && abs(h.tilt) < 1e-9,
                  "the hop \(name) standing still")
        }
        let frames = stride(from: 0, through: M.hopLength, by: 1.0 / 240).map(M.hop)
        check(frames.map(\.y).min()! < -0.7, "he does leave the ground")
        check(frames.allSatisfy { $0.sx > 0.8 && $0.sx < 1.2 && $0.sy > 0.8 && $0.sy < 1.2 }, "and stays himself")
        let steps = zip(frames, frames.dropFirst()).map { abs($1.y - $0.y) }
        check(steps.max()! < 0.05, "with no jump between frames")

        print(failures == 0 ? "  all send glow checks passed" : "  \(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }

    static func dump() {
        func row(_ kind: String, _ v: [Double]) {
            print(([kind] + v.map { String(format: "%.6f", $0) }).joined(separator: "\t"))
        }
        // NaN never crosses the table: -1 stands for "not yet".
        let plans: [(Double?, Double?)] = [(nil, nil), (0.9, nil), (1.7, nil), (0.9, 0.4), (nil, 0.4), (0.9, 1.1)]
        for (fade, cut) in plans {
            let times = SendGlowMotion.Times(at: 0, fadeFrom: fade, cutAt: cut)
            for i in stride(from: -0.05, through: 2.4, by: 0.05) {
                row("light", [i, fade ?? -1, cut ?? -1, SendGlowMotion.light(i, times), times.goneAt ?? -1])
            }
        }
        for i in 0...30 {
            let t = Double(i) * 0.02
            for (w, h) in [(640.0, 150.0), (380, 34), (30, 200)] {
                row("wave", [t, w, h, SendGlowMotion.reach(t, width: w, height: h), SendGlowMotion.span(width: w)])
            }
            row("arrow", [t, SendGlowMotion.disc(t), SendGlowMotion.swell(t), SendGlowMotion.stroke(t)])
        }
        for i in 0...80 {
            let u = Double(i) * 0.01, h = SendGlowMotion.hop(u)
            row("hop", [u, h.y, h.sx, h.sy, h.tilt])
        }
    }
}
