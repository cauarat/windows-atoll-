import Foundation

/// The alarm as one recording, made before it is played.
///
/// The turns are laid over each other with their tails, the soft start and the
/// last fade are already in it, and so is how loud it is at every moment, for
/// the light to follow. Playing it is then a single `play()`: nothing has to be
/// scheduled in time, and a busy moment cannot open a gap between two turns.
///
/// Pure: samples in, samples out. `windows/src/core/alarmMix.ts` is the same
/// arithmetic, checked against `tests/fixtures/alarm-mix.tsv`.
enum AlarmMix {

    /// How long it rings by itself before it gives up, in seconds.
    static let ringing: Double = 60
    /// The soft start: from this share of the volume to all of it…
    static let softFrom: Double = 0.18
    /// …over this many seconds.
    static let softOver: Double = 9
    /// The last seconds of a minute of ringing, going down to nothing.
    static let lastFade: Double = 1.5
    /// How often the loudness is noted, per second.
    static let levelRate: Double = 50

    struct Recording: Equatable, Sendable {
        var rate: Int
        /// Mono, 16 bit.
        var samples: [Int16]
    }

    struct Mix: Equatable, Sendable {
        var rate: Int
        var samples: [Int16]
        /// 0…1, `levelRate` times a second, already smoothed.
        var levels: [Double]

        var seconds: Double { rate > 0 ? Double(samples.count) / Double(rate) : 0 }

        /// How loud it is `t` seconds in, between two notes of it.
        func level(at t: Double) -> Double {
            guard t >= 0, !levels.isEmpty else { return 0 }
            let at: Double = t * AlarmMix.levelRate
            let i = Int(at)
            guard i < levels.count - 1 else { return i == levels.count - 1 ? levels[i] : 0 }
            let part: Double = at - Double(i)
            return levels[i] + (levels[i + 1] - levels[i]) * part
        }
    }

    // MARK: The mix

    /// A minute of `sound`, for when the time is up.
    static func ring(_ sound: Recording, loop: Double, soft: Bool, seconds: Double = ringing) -> Mix {
        mix(sound, loop: loop, turns: Int((seconds / max(loop, 0.1)).rounded(.up)),
            seconds: seconds, soft: soft, fade: lastFade)
    }

    /// A turn or two of it, for somebody choosing.
    static func preview(_ sound: Recording, loop: Double, turns: Int) -> Mix {
        let tail: Double = max(0, Double(sound.samples.count) / Double(max(sound.rate, 1)) - loop)
        return mix(sound, loop: loop, turns: turns, seconds: loop * Double(turns) + tail,
                   soft: false, fade: 0)
    }

    private static func mix(_ sound: Recording, loop: Double, turns: Int, seconds: Double,
                            soft: Bool, fade: Double) -> Mix {
        let rate = Double(sound.rate)
        let count = Int((seconds * rate).rounded())
        let step = max(1, Int((loop * rate).rounded()))
        var sum = [Float](repeating: 0, count: count)
        sound.samples.withUnsafeBufferPointer { from in
            sum.withUnsafeMutableBufferPointer { to in
                for turn in 0..<max(0, turns) {
                    let start = turn * step
                    guard start < count else { break }
                    for i in 0..<min(from.count, count - start) { to[start + i] += Float(from[i]) }
                }
            }
        }

        let window = max(1, Int(rate / levelRate))
        let ease: Double = min(1, 14 / levelRate)
        var samples = [Int16](repeating: 0, count: count)
        var levels: [Double] = []
        levels.reserveCapacity(count / window + 1)
        var smoothed: Double = 0
        sum.withUnsafeBufferPointer { from in
            samples.withUnsafeMutableBufferPointer { to in
                var at = 0
                while at < count {
                    let end = min(count, at + window)
                    var power: Double = 0
                    for i in at..<end {
                        let t: Double = Double(i) / rate
                        var gain: Double = soft ? softGain(t) : 1
                        if fade > 0 { gain *= min(1, max(0, (seconds - t) / fade)) }
                        let v: Double = min(32767, max(-32768, Double(from[i]) * gain))
                        power += (v / 32768) * (v / 32768)
                        to[i] = Int16(v.rounded())
                    }
                    let loud: Double = min(1, (power / Double(end - at)).squareRoot() * 4.5)
                    smoothed += (loud - smoothed) * ease
                    levels.append(smoothed)
                    at = end
                }
            }
        }
        return Mix(rate: sound.rate, samples: samples, levels: levels)
    }

    static func softGain(_ t: Double) -> Double {
        softFrom + (1 - softFrom) * min(1, max(0, t / softOver))
    }

    // MARK: Files

    /// The samples in a mono 16-bit WAV, or nil for anything else.
    static func read(_ wav: [UInt8]) -> Recording? {
        func number(_ at: Int, _ bytes: Int) -> Int {
            var v = 0
            for i in 0..<bytes { v |= Int(wav[at + i]) << (8 * i) }
            return v
        }
        func tag(_ at: Int) -> String { String(decoding: wav[at..<(at + 4)], as: UTF8.self) }
        guard wav.count > 12, tag(0) == "RIFF", tag(8) == "WAVE" else { return nil }
        var at = 12
        var rate = 0
        while at + 8 <= wav.count {
            let size = number(at + 4, 4)
            let body = at + 8
            if tag(at) == "fmt " {
                guard body + 16 <= wav.count, number(body, 2) == 1, number(body + 2, 2) == 1,
                      number(body + 14, 2) == 16 else { return nil }
                rate = number(body + 4, 4)
            } else if tag(at) == "data" {
                guard rate > 0 else { return nil }
                let count = min(size, wav.count - body) / 2
                let samples: [Int16] = (0..<count).map { i in
                    Int16(bitPattern: UInt16(wav[body + 2 * i]) | UInt16(wav[body + 2 * i + 1]) << 8)
                }
                return Recording(rate: rate, samples: samples)
            }
            at = body + size + size % 2
        }
        return nil
    }

    /// The mix as a WAV, which is what a player takes.
    static func wav(_ mix: Mix) -> Data {
        var out = Data(capacity: 44 + mix.samples.count * 2)
        func put(_ v: Int, _ bytes: Int) { for i in 0..<bytes { out.append(UInt8((v >> (8 * i)) & 0xFF)) } }
        let size = mix.samples.count * 2
        out.append(contentsOf: Array("RIFF".utf8)); put(36 + size, 4)
        out.append(contentsOf: Array("WAVEfmt ".utf8)); put(16, 4)
        put(1, 2); put(1, 2); put(mix.rate, 4); put(mix.rate * 2, 4); put(2, 2); put(16, 2)
        out.append(contentsOf: Array("data".utf8)); put(size, 4)
        mix.samples.withUnsafeBytes { out.append(contentsOf: $0) }
        return out
    }
}
