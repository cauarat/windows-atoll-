import AVFoundation
import Combine
import Foundation

/// The timer's alarm, and the same sound played to somebody choosing one.
///
/// Apart from `SoundEngine` because it is another kind of sound: that one keeps
/// two dozen short effects ready and fires them at a whisper; this plays one
/// long recording at a volume of its own, can be stopped, and tells the light
/// how loud it is at every moment.
@MainActor
final class AlarmPlayer: ObservableObject {
    static let shared = AlarmPlayer()

    enum Use: Sendable { case ring, preview }

    struct Playing: Equatable {
        var id: String
        var use: Use
        /// When it was first heard. Nil for the moment it takes to get ready.
        var since: Double?
    }

    @Published private(set) var playing: Playing?

    var volume: Float = 0.6 {
        didSet { deck.setVolume(volume) }
    }

    private let deck = AlarmDeck()
    private var levels: AlarmMix.Mix?
    private var ending: DispatchWorkItem?
    /// Counts what was asked for, so an answer about the one before is dropped.
    private var turn = 0

    private init() {}

    /// Gets the alarm ready a few seconds early, so it rings on the second.
    func prepare(_ id: String, soft: Bool) {
        deck.prepare(AlarmDeck.Job(id: AlarmSound.find(id).id, use: .ring, soft: soft))
    }

    /// The time is up: a minute of it, or until `stop()`.
    func ring(_ id: String, soft: Bool) { play(id, .ring, soft: soft) }

    /// Once or twice through, for somebody listening to it.
    func preview(_ id: String) { play(id, .preview, soft: false) }

    func stop() {
        turn += 1
        ending?.cancel()
        ending = nil
        levels = nil
        deck.stop()
        guard playing != nil else { return }
        playing = nil
        TimerLight.shared.sync()
    }

    /// Whoever was trying sounds has left. An alarm is not theirs to stop.
    func endPreview() {
        if playing?.use == .preview { stop() }
    }

    /// How loud it is right now, 0…1, or nil when nothing can be heard.
    func level(at now: Double) -> Double? {
        guard let since = playing?.since, let levels else { return nil }
        return levels.level(at: now - since)
    }

    private func play(_ id: String, _ use: Use, soft: Bool) {
        turn += 1
        let asked = turn
        ending?.cancel()
        ending = nil
        levels = nil
        let sound = AlarmSound.find(id)
        playing = Playing(id: sound.id, use: use, since: nil)
        deck.play(AlarmDeck.Job(id: sound.id, use: use, soft: soft), volume: volume) { [weak self] mix, since in
            guard let self, self.turn == asked else { return }
            guard let mix else {
                // No such file, or no way to play it. An alarm still has to
                // be heard, so the small effect it used to be stands in.
                self.stop()
                if use == .ring { SoundEngine.shared.play("finish") }
                return
            }
            self.started(mix, since: since)
        }
        TimerLight.shared.sync()
    }

    private func started(_ mix: AlarmMix.Mix, since: Double) {
        levels = mix
        playing?.since = since
        let work = DispatchWorkItem { [weak self] in self?.stop() }
        ending = work
        let left: Double = mix.seconds - (Date().timeIntervalSinceReferenceDate - since)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, left), execute: work)
    }
}

/// Everything that waits for the disk or for the audio server, on a queue of
/// its own. Nothing outside the queue touches what it holds.
private final class AlarmDeck: @unchecked Sendable {
    struct Job: Equatable, Sendable {
        var id: String
        var use: AlarmPlayer.Use
        var soft: Bool
    }

    private let queue = DispatchQueue(label: "notchy.alarm", qos: .userInitiated)
    private var player: AVAudioPlayer?
    private var fading: [AVAudioPlayer] = []
    private var ready: (job: Job, mix: AlarmMix.Mix)?

    func prepare(_ job: Job) {
        queue.async { _ = self.mix(job) }
    }

    func play(_ job: Job, volume: Float,
              started: @escaping @MainActor @Sendable (AlarmMix.Mix?, Double) -> Void) {
        queue.async {
            self.fadeOut()
            guard let mix = self.mix(job), let player = try? AVAudioPlayer(data: AlarmMix.wav(mix)) else {
                DispatchQueue.main.async { started(nil, 0) }
                return
            }
            // The player has its own copy, and a minute of sound is four
            // megabytes: nothing keeps it for the next time.
            self.ready = nil
            player.volume = volume
            let plays = player.play()
            let since = Date().timeIntervalSinceReferenceDate
            self.player = plays ? player : nil
            DispatchQueue.main.async { started(plays ? mix : nil, since) }
        }
    }

    func setVolume(_ volume: Float) {
        queue.async { self.player?.volume = volume }
    }

    func stop() {
        queue.async {
            self.ready = nil
            self.fadeOut()
        }
    }

    /// Cut off, a loud sound clicks; a tenth of a second is enough not to.
    private func fadeOut() {
        guard let going = player else { return }
        player = nil
        going.setVolume(0, fadeDuration: 0.09)
        fading.append(going)
        queue.asyncAfter(deadline: .now() + 0.14) { self.fading.removeFirst().stop() }
    }

    private func mix(_ job: Job) -> AlarmMix.Mix? {
        if let ready, ready.job == job { return ready.mix }
        let sound = AlarmSound.find(job.id)
        guard let url = Bundle.main.url(forResource: sound.file, withExtension: "wav", subdirectory: "sounds"),
              let data = try? Data(contentsOf: url), let recording = AlarmMix.read([UInt8](data)) else { return nil }
        let mix = job.use == .ring
            ? AlarmMix.ring(recording, loop: sound.loop, soft: job.soft)
            : AlarmMix.preview(recording, loop: sound.loop, turns: sound.turns)
        ready = (job, mix)
        return mix
    }
}
