import AVFoundation
import Foundation

/// The speakers for the turn of the year (`NewYearSoundRules`): the clock on
/// one player, started at once, and all that comes with the turn on another,
/// put together while the numbers run.
///
/// One of it however many displays the showing is on. What is heard follows
/// the fireworks of the display the live island is on.
@MainActor
final class NewYearSound {
    static let shared = NewYearSound()

    private let deck = NewYearDeck()
    private var on: NewYearRules.Show?

    private init() {}

    /// The sound of `show`, from wherever it is by now. Again with other
    /// sparks, and only what comes from the turn on is made anew.
    func play(_ show: NewYearRules.Show, _ sparks: [NewYearRules.Spark], width: Double, volume: Float) {
        let again = on?.turn == show.turn
        on = show
        deck.setVolume(volume)
        if show.counts, !again { deck.count(show.turn) }
        deck.night(NewYearSoundRules.score(sparks, width: width, seed: Int(show.turn)), turn: show.turn, end: show.end - show.turn)
    }

    func setVolume(_ volume: Float) {
        guard on != nil else { return }
        deck.setVolume(volume)
    }

    /// `over` that many seconds: it goes out as fast as what is seen.
    func stop(over: Double) {
        guard on != nil else { return }
        on = nil
        deck.stop(over)
    }
}

/// Everything that waits for the disk or for the audio server, on a queue of
/// its own. Nothing outside the queue touches what it holds.
final class NewYearDeck: @unchecked Sendable {
    typealias Rules = NewYearSoundRules

    private let queue = DispatchQueue(label: "notchy.new-year", qos: .userInitiated)
    private var clock: AVAudioPlayer?
    private var night: AVAudioPlayer?
    private var volume: Float = 0
    /// Counts what was asked for: what was stopped does not start later.
    private var turn = 0

    /// A player asked to start at an instant needs to hear of it this early.
    private static let notice: Double = 0.12

    func setVolume(_ v: Float) {
        queue.async {
            self.volume = v
            self.clock?.volume = v
            self.night?.volume = v
        }
    }

    func count(_ at: Double) {
        queue.async {
            self.clock?.stop()
            self.clock = Self.url(.count).flatMap { try? AVAudioPlayer(contentsOf: $0) }
            self.start(self.clock, zero: at - Rules.lead)
        }
    }

    func night(_ score: [Rules.Piece], turn at: Double, end: Double) {
        queue.async {
            self.turn += 1
            let mix = Rules.mix(score, Self.takes(score), end: end)
            let new = try? AVAudioPlayer(data: Rules.wav(mix))
            self.night?.stop()
            self.night = new
            self.start(new, zero: at)
        }
    }

    func stop(_ over: Double) {
        queue.async {
            self.turn += 1
            let asked = self.turn
            nonisolated(unsafe) let going = [self.clock, self.night].compactMap { $0 }
            going.forEach { $0.setVolume(0, fadeDuration: over) }
            self.queue.asyncAfter(deadline: .now() + over + 0.05) {
                going.forEach { $0.stop() }
                guard self.turn == asked else { return }
                self.clock = nil
                self.night = nil
            }
        }
    }

    /// From its beginning at `zero`, or from as far in as that is behind.
    private func start(_ player: AVAudioPlayer?, zero: Double) {
        guard let player else { return }
        player.prepareToPlay()
        let now = Date().timeIntervalSinceReferenceDate, wait = max(Self.notice, zero - now), into = now + wait - zero
        guard into < player.duration else { return }
        if into > 0.001 {
            // Come into the middle of a sound, it rises: cut, it would click.
            player.currentTime = into
            player.volume = 0
            player.play(atTime: player.deviceCurrentTime + wait)
            nonisolated(unsafe) let late = player
            let asked = turn
            queue.asyncAfter(deadline: .now() + wait) {
                if self.turn == asked { late.setVolume(self.volume, fadeDuration: 0.06) }
            }
        } else {
            player.volume = volume
            player.play(atTime: player.deviceCurrentTime + wait)
        }
    }

    // MARK: The recordings

    private static func url(_ take: Rules.Take) -> URL? {
        Bundle.main.url(forResource: take.file, withExtension: "m4a", subdirectory: "sounds")
    }

    private static func takes(_ score: [Rules.Piece]) -> [Rules.Take: Rules.Sound] {
        let all = Array(Set(score.map(\.take)))
        return Dictionary(uniqueKeysWithValues: all.compactMap { take in
            url(take).flatMap(read).map { (take, $0) }
        })
    }

    static func read(_ url: URL) -> Rules.Sound? {
        guard let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate == Rules.rate,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil, let data = buffer.floatChannelData else { return nil }
        let n = Int(buffer.frameLength), last = Int(file.processingFormat.channelCount) - 1
        func channel(_ c: Int) -> [Float] { Array(UnsafeBufferPointer(start: data[min(c, last)], count: n)) }
        return .init(left: channel(0), right: channel(1))
    }
}
