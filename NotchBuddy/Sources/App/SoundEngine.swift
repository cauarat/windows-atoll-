import AVFoundation
import AppKit

/// Preloaded WAV players with near-zero latency.
/// Volume default 0.12 (matches prototype: gain ×6 then vol=0.12).
@MainActor
final class SoundEngine {
    static let shared = SoundEngine()

    var enabled: Bool = true
    var volume: Float = 0.12 {
        didSet {
            nonisolated(unsafe) let all = players
            let v = volume
            queue.async { all.values.forEach { $0.forEach { $0.volume = v } } }
        }
    }

    /// Where the players are started. `play()` is a round trip to the audio
    /// server — priming and starting a queue, several milliseconds — and the
    /// island plays "open" in the very frame its spring starts, so on the main
    /// thread that was the opening's first frame lost. Serial, so two sounds
    /// asked in order still start in order.
    private let queue = DispatchQueue(label: "notchy.sound", qos: .userInteractive)

    // Pool of 3 players per sound to allow overlapping playback
    private var players: [String: [AVAudioPlayer]] = [:]

    private init() {
        preload()
    }

    private func preload() {
        let names = ["peek","open","close","hover","blip","slap","annoyed","dizzy","greet",
                     "work","finish","error","approval","question","approve","gulp","tick",
                     "send","love","pop","proud","wink","yawn","attach","think","search",
                     "rate","sleep"]
        for name in names {
            guard let url = Bundle.main.url(forResource: name, withExtension: "wav", subdirectory: "sounds") else { continue }
            var pool: [AVAudioPlayer] = []
            for _ in 0..<3 {
                if let p = try? AVAudioPlayer(contentsOf: url) {
                    p.volume = volume
                    p.prepareToPlay()
                    pool.append(p)
                }
            }
            if !pool.isEmpty { players[name] = pool }
        }
    }

    func play(_ name: String) {
        guard enabled && AppState.shared.soundEnabled && AppState.shared.isEnabled else { return }
        guard let pool = players[name] else { return }
        // Find a player that is not currently playing
        nonisolated(unsafe) let free = pool
        let v = volume
        queue.async {
            let player = free.first { !$0.isPlaying } ?? free[0]
            player.currentTime = 0
            player.volume = v
            player.play()
        }
    }
}
