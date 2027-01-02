import Foundation

/// What the turn of the year sounds like: a clock over the ten numbers, a bell
/// at the turn, and a firework for every one that opens on the display.
///
/// A function of the showing and of its sparks, like the rest of it
/// (`NewYearRules`): what is heard is worked out from what is seen, so that the
/// two cannot come apart. The rules alone; `NewYearSound` has the speakers.
enum NewYearSoundRules {
    /// Every recording is of this many samples a second, in two channels.
    static let rate: Double = 44_100

    /// One of the recordings in `Resources/sounds`. The bursts, their crackle
    /// and the ones far off are of real fireworks (`docs/SPEC.md`).
    enum Take: Hashable, Sendable {
        case count, turn, far, boom(Int), glitter(Int)

        var file: String {
            switch self {
            case .count: "newyear-count"
            case .turn: "newyear-turn"
            case .far: "newyear-far"
            case .boom(let n): "newyear-boom-\(n)"
            case .glitter(let n): "newyear-glitter-\(n)"
            }
        }
        static let booms = 9, glitters = 4
        /// Everything heard from the turn on.
        static let night: [Take] = [.turn, .far] + (0..<booms).map { .boom($0) } + (0..<glitters).map { .glitter($0) }
    }

    /// The clock begins this long before the turn, and its last stroke rings on
    /// a little past it.
    static let lead: Double = 10

    /// One recording, where it goes and how it is played.
    struct Piece: Equatable, Sendable {
        var take: Take
        /// Seconds after the turn.
        var at: Double
        var gain: Double
        /// From the left, −1, to the right, 1.
        var pan: Double = 0
        /// How fast it is played: slower is deeper, and larger.
        var speed: Double = 1
        /// Far away there is nothing left above this many hertz.
        var dull: Double?
    }

    /// How loud, for the slider that every sound of the app has. It ends at 0.2,
    /// which is what suits a short cue; here it is all of it.
    static func volume(_ slider: Double) -> Float { Float(min(1, max(0, slider) * 5)) }

    // MARK: What is heard

    static let music: Double = 0.76
    static let distance: Double = 0.42
    /// Between two that go off right in front of somebody.
    static let apart: Double = 0.28

    /// From the turn on. `sparks` nil or empty is a showing with no fireworks:
    /// the bell, and nothing that is not there to see.
    static func score(_ sparks: [NewYearRules.Spark], width: Double, seed: Int) -> [Piece] {
        var all = [Piece(take: .turn, at: 0, gain: music)]
        let opened = sparks.indices.filter { sparks[$0].radius > NewYearRules.flash }
        guard !opened.isEmpty else { return all }
        all.append(Piece(take: .far, at: 0.1, gain: distance))

        var s = max(1, (seed &* 31 &+ 17) % 2147483647)
        if s < 0 { s = 1 - s }
        func random(_ from: Double, _ to: Double) -> Double {
            s = s * 16807 % 2147483647
            return from + (to - from) * Double(s) / 2147483647
        }
        var last: [Int] = [], lastGlitter = -1, close = -1.0
        for i in opened.sorted(by: { sparks[$0].at < sparks[$1].at }) {
            let flash = sparks[i], across = NewYearRules.clamp(flash.x / max(1, width))
            // The two that are written on the sky are the ones to be felt.
            let figure = sparks.dropFirst(i + 1).first.map { $0.life >= 3 } ?? false
            let near = figure || flash.at - close > apart && random(0, 1) < 0.5
            if near { close = flash.at }
            var take = 0
            repeat { take = min(Take.booms - 1, Int(random(0, Double(Take.booms)))) } while last.contains(take)
            last = last.suffix(2) + [take]
            let pan = (across * 2 - 1) * 0.7
            // Light comes first. Less so than outside, where nobody would take
            // the one for the other.
            let late = near ? random(0.02, 0.05) : random(0.07, 0.2)
            all.append(Piece(take: .boom(take), at: flash.at + late,
                             gain: figure ? 0.8 : near ? random(0.5, 0.72) : random(0.22, 0.38), pan: pan,
                             speed: figure ? 0.84 : near ? random(0.9, 1.04) : random(0.84, 1.1),
                             dull: near ? nil : random(1100, 3200)))
            // Those that go out glittering can be heard to.
            guard sparks.dropFirst(i + 1).prefix(12).contains(where: \.glitter), near || random(0, 1) < 0.35 else { continue }
            var which = 0
            repeat { which = min(Take.glitters - 1, Int(random(0, Double(Take.glitters)))) } while which == lastGlitter
            lastGlitter = which
            all.append(Piece(take: .glitter(which), at: flash.at + late + random(0.4, 0.7),
                             gain: near ? random(0.42, 0.64) : random(0.2, 0.34), pan: pan * 0.8, speed: random(0.94, 1.08)))
        }
        return all
    }

    // MARK: Put together

    /// One recording, read.
    struct Sound: Equatable, Sendable {
        var left: [Float]
        var right: [Float]
        var count: Int { min(left.count, right.count) }
        var seconds: Double { Double(count) / rate }
        /// As they lie in a file: left, right, left, right.
        var woven: [Int16] {
            var out = [Int16](repeating: 0, count: count * 2)
            for i in 0..<count {
                out[2 * i] = Int16(max(-1, min(1, left[i])) * 32767)
                out[2 * i + 1] = Int16(max(-1, min(1, right[i])) * 32767)
            }
            return out
        }
    }

    /// How loud the loudest of it may be.
    static let top: Float = 0.89

    /// All of `score` as one recording from the turn on, so that nothing has to
    /// start on time but that. It goes out with the light, from `end`.
    static func mix(_ score: [Piece], _ takes: [Take: Sound], end: Double) -> Sound {
        let n = Int((end + NewYearRules.fade) * rate)
        guard n > 0 else { return Sound(left: [], right: []) }
        var out = Sound(left: [Float](repeating: 0, count: n), right: [Float](repeating: 0, count: n))
        for piece in score {
            guard let take = takes[piece.take] else { continue }
            add(piece, take, to: &out)
        }
        let from = Int(end * rate)
        for i in max(0, from)..<max(from, n) {
            let g = Float(1 - NewYearRules.smooth((Double(i) / rate - end) / NewYearRules.fade))
            out.left[i] *= g
            out.right[i] *= g
        }
        hold(&out)
        return out
    }

    private static func add(_ piece: Piece, _ take: Sound, to out: inout Sound) {
        let first = Int((piece.at * rate).rounded()), n = take.count
        // The music as it was made; a burst as loud wherever it is.
        let turn = (piece.pan + 1) * .pi / 4, middle = piece.pan == 0
        let l = Float(piece.gain * (middle ? 1 : cos(turn) * 2.0.squareRoot()))
        let r = Float(piece.gain * (middle ? 1 : sin(turn) * 2.0.squareRoot()))
        var lowL = Dull(piece.dull), lowR = Dull(piece.dull)
        let speed = piece.speed, plain = speed == 1
        out.left.withUnsafeMutableBufferPointer { outL in
            out.right.withUnsafeMutableBufferPointer { outR in
                take.left.withUnsafeBufferPointer { inL in
                    take.right.withUnsafeBufferPointer { inR in
                        for i in 0..<Int(Double(max(0, n - 1)) / speed) {
                            let to = first + i
                            if to >= outL.count { break }
                            var a: Float, b: Float
                            if plain {
                                a = inL[i]; b = inR[i]
                            } else {
                                let at = Double(i) * speed, q = Int(at), f = Float(at - Double(q))
                                a = inL[q] + (inL[q + 1] - inL[q]) * f
                                b = inR[q] + (inR[q + 1] - inR[q]) * f
                            }
                            if piece.dull != nil { a = lowL.pass(a); b = lowR.pass(b) }
                            guard to >= 0 else { continue }
                            outL[to] += a * l
                            outR[to] += b * r
                        }
                    }
                }
            }
        }
    }

    /// What is left of a sound that comes from far away.
    private struct Dull {
        private var b0: Float = 1, a1: Float = 0, a2: Float = 0
        private var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0

        init(_ hertz: Double?) {
            guard let hertz else { return }
            let w = 2 * Double.pi * hertz / rate, c = cos(w), a = sin(w) / 1.414
            b0 = Float((1 - c) / 2 / (1 + a))
            a1 = Float(-2 * c / (1 + a))
            a2 = Float((1 - a) / (1 + a))
        }
        mutating func pass(_ x: Float) -> Float {
            let y = b0 * (x + 2 * x1 + x2) - a1 * y1 - a2 * y2
            (x2, x1, y2, y1) = (x1, x, y1, y)
            return y
        }
    }

    /// Several bursts over a bell are more than a speaker has. The loudest of
    /// it is turned down just before it comes, and let back up slowly.
    static func hold(_ s: inout Sound) {
        let block = 64, ahead = 4, n = s.count, blocks = (n + block - 1) / block
        guard blocks > 0 else { return }
        var need = [Float](repeating: 1, count: blocks)
        for b in 0..<blocks {
            var peak: Float = 0
            for i in b * block..<min(n, (b + 1) * block) { peak = max(peak, abs(s.left[i]), abs(s.right[i])) }
            if peak > top { need[b] = top / peak }
        }
        // As low as the lowest of the next few, and back in a tenth of a second.
        let back = Float(1 - exp(-Double(block) / rate / 0.1))
        var gains = [Float](repeating: 1, count: blocks + 1), now: Float = 1
        for b in 0..<blocks {
            let low = need[b..<min(blocks, b + ahead + 1)].min() ?? 1
            now = low < now ? low : now + (min(1, low) - now) * back
            gains[b] = now
        }
        gains[blocks] = now
        // Between two blocks it moves in a line, never above what either needs.
        for b in 0..<blocks {
            let from = b == 0 ? gains[0] : min(gains[b - 1], need[b]), to = min(gains[b], need[b])
            guard from < 1 || to < 1 else { continue }
            for i in b * block..<min(n, (b + 1) * block) {
                let g = from + (to - from) * Float(i - b * block) / Float(block)
                s.left[i] *= g
                s.right[i] *= g
            }
        }
    }

    /// A file that is nothing but `sound`, for a player to be handed.
    static func wav(_ sound: Sound) -> Data {
        let samples = sound.woven, bytes = samples.count * 2, r = Int(rate)
        var data = Data(capacity: 44 + bytes)
        func put(_ text: String) { data.append(contentsOf: text.utf8) }
        func put(_ v: Int, _ size: Int) { for n in 0..<size { data.append(UInt8(truncatingIfNeeded: v >> (8 * n))) } }
        put("RIFF"); put(36 + bytes, 4); put("WAVEfmt "); put(16, 4); put(1, 2); put(2, 2)
        put(r, 4); put(r * 4, 4); put(4, 2); put(16, 2); put("data"); put(bytes, 4)
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}
