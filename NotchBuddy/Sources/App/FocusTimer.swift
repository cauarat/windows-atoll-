import Foundation
import Combine

/// A focus or break countdown.
///
/// A singleton rather than `@State` in the view, and that is not a style choice:
/// `IslandContentView` builds every `IslandView` body on every render and hides
/// the inactive ones with `opacity(0)`, so state owned by the timer tab would be
/// rebuilt and lost, and a ticker living there would run while you were looking
/// at Home. The view reads this; this owns the clock.
///
/// Shaped like `MessageInbox`: `@MainActor`, `ObservableObject`, `.shared`.
@MainActor
final class FocusTimer: ObservableObject {
    static let shared = FocusTimer()

    enum Kind: String, Codable {
        case focus, rest, deep
        /// Any length that is not one of the three.
        case timer

        var label: String {
            switch self {
            case .focus: return "Focus"
            case .rest:  return "Break"
            case .deep:  return "Deep Work"
            case .timer: return "Timer"
            }
        }

        /// What the card says when the time is up.
        var over: String {
            switch self {
            case .focus: return "Focus is over"
            case .rest:  return "Break is over"
            case .deep:  return "Deep Work is over"
            case .timer: return "Time's up"
            }
        }

        /// Focus is the app's working colour, a break is calmer, deep work is
        /// the one you are not meant to interrupt.
        var hex: String {
            switch self {
            case .focus, .timer: return "#FF9F0A"
            case .rest:  return "#30D158"
            case .deep:  return "#D946EF"
            }
        }
    }

    /// The three named lengths, in minutes.
    static let presets: [(kind: Kind, minutes: Int)] = [
        (.focus, 25), (.rest, 5), (.deep, 45)
    ]

    /// What a length is called: a preset's name if it is one's, else a timer.
    static func kind(for seconds: TimeInterval) -> Kind {
        presets.first { TimeInterval($0.minutes * 60) == seconds }?.kind ?? .timer
    }

    @Published private(set) var kind: Kind = .focus
    /// Nil when nothing is running.
    @Published private(set) var endsAt: Date?
    /// Set while paused, so resuming does not lose the time left.
    @Published private(set) var pausedRemaining: TimeInterval?
    /// How long the current run was asked for, for the progress ring.
    @Published private(set) var total: TimeInterval = 0

    /// A timer that ran out and that nobody has answered.
    struct Alarm: Equatable {
        var kind: Kind
        var total: TimeInterval
        /// It makes a sound: the app's sounds are on.
        var heard: Bool
        /// Within its minute. After it the sound has stopped by itself, and
        /// only the light is left.
        var fresh: Bool
    }
    @Published private(set) var alarm: Alarm?

    var isRunning: Bool { endsAt != nil }
    var isPaused: Bool { pausedRemaining != nil }
    var isActive: Bool { isRunning || isPaused }
    /// The time is up, answered or not yet heard to the end.
    var isRinging: Bool { alarm != nil }
    /// It has something to show in the closed bar: a countdown, or an alarm
    /// nobody has answered.
    var isEngaged: Bool { isActive || isRinging }

    /// Seconds left, never negative. Safe to call every frame.
    var remaining: TimeInterval {
        if let paused = pausedRemaining { return paused }
        guard let endsAt else { return 0 }
        return max(0, endsAt.timeIntervalSinceNow)
    }

    /// 0 at the start, 1 when it is done.
    var progress: Double {
        guard total > 0 else { return 0 }
        return min(max(1 - remaining / total, 0), 1)
    }

    /// `m:ss`, or `h:mm:ss` once there is an hour to show.
    var clock: String { TimerFace.clock(remaining) }

    /// What the picker is set to, before anything has started. Hours, minutes
    /// and seconds are kept apart rather than as one number of seconds so each
    /// wheel can be turned without the other two drifting.
    @Published var pickerHours = 0
    @Published var pickerMinutes = 25
    @Published var pickerSeconds = 0
    var pickerTotal: TimeInterval {
        TimeInterval(pickerHours * 3600 + pickerMinutes * 60 + pickerSeconds)
    }
    var pickerKind: Kind { Self.kind(for: pickerTotal) }

    /// Fires once, at the end. Cancellable, which is why it is a work item and
    /// not a repeating `Timer` — the house idiom for a deadline.
    private var finishWork: DispatchWorkItem?
    /// Gets the alarm ready just before it is needed.
    private var readyWork: DispatchWorkItem?
    /// The end of the alarm's minute.
    private var hushWork: DispatchWorkItem?

    private init() {}

    // MARK: – Controls

    func start(_ kind: Kind, minutes: Int) {
        start(kind, seconds: TimeInterval(minutes) * 60)
    }

    /// Loads a preset into the picker without starting it, so the wheels show
    /// what Start is about to do.
    func load(minutes: Int) {
        pickerHours = minutes / 60
        pickerMinutes = minutes % 60
        pickerSeconds = 0
    }

    /// Start, from whatever the wheels say.
    func startFromPicker() {
        start(pickerKind, seconds: pickerTotal)
    }

    /// Each wheel, clamped to what it can mean.
    func setPicker(hours: Int? = nil, minutes: Int? = nil, seconds: Int? = nil) {
        if let hours { pickerHours = min(max(hours, 0), 23) }
        if let minutes { pickerMinutes = min(max(minutes, 0), 59) }
        if let seconds { pickerSeconds = min(max(seconds, 0), 59) }
    }

    func start(_ kind: Kind, seconds: TimeInterval) {
        guard seconds > 0 else { return }
        silence()
        self.kind = kind
        total = seconds
        pausedRemaining = nil
        endsAt = Date().addingTimeInterval(seconds)
        arm(seconds)
        SoundEngine.shared.play("blip")
        TimerLight.shared.sync()
    }

    func pause() {
        guard let endsAt else { return }
        pausedRemaining = max(0, endsAt.timeIntervalSinceNow)
        self.endsAt = nil
        cancel()
        TimerLight.shared.sync()
    }

    func resume() {
        guard let left = pausedRemaining, left > 0 else { return }
        pausedRemaining = nil
        endsAt = Date().addingTimeInterval(left)
        arm(left)
        TimerLight.shared.sync()
    }

    /// Gives up on the countdown, or answers the alarm.
    func stop() {
        cancel()
        let answered = alarm != nil
        silence()
        endsAt = nil
        pausedRemaining = nil
        total = 0
        if answered { TimerLight.shared.thank() } else { TimerLight.shared.sync() }
    }

    /// The same again, from the alarm.
    func repeatLast() {
        guard let alarm else { return }
        start(alarm.kind, seconds: alarm.total)
    }

    /// Adds a minute to whatever is running — the "just a bit more" button.
    /// The light only starts over from full if there is now more left than
    /// there was to begin with.
    func extend(by seconds: TimeInterval = 60) {
        guard isActive else { return }
        if let paused = pausedRemaining {
            pausedRemaining = paused + seconds
        } else if let endsAt {
            let later = endsAt.addingTimeInterval(seconds)
            self.endsAt = later
            arm(max(0, later.timeIntervalSinceNow))
        }
        total = max(total, remaining)
        TimerLight.shared.sync()
    }

    /// Sounds were switched off: an alarm goes on, without its voice.
    func mute() {
        guard alarm?.heard == true else { return }
        alarm?.heard = false
        AlarmPlayer.shared.stop()
    }

    // MARK: – The deadline

    /// Against the clock on the wall, not the time the Mac has been awake: a
    /// lid closed for ten minutes is ten minutes gone.
    private func arm(_ seconds: TimeInterval) {
        cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.finishWork = nil
            self.ring()
        }
        finishWork = work
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + seconds, execute: work)

        let ready = DispatchWorkItem {
            guard AppState.shared.soundEnabled else { return }
            AlarmPlayer.shared.prepare(AppState.shared.alarmSound, soft: AppState.shared.alarmSoftStart)
        }
        readyWork = ready
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + max(0, seconds - 5), execute: ready)
    }

    private func cancel() {
        finishWork?.cancel()
        finishWork = nil
        readyWork?.cancel()
        readyWork = nil
    }

    private func ring() {
        let state = AppState.shared
        let finished = kind
        let heard = state.soundEnabled && state.isEnabled
        alarm = Alarm(kind: kind, total: total, heard: heard, fresh: true)
        endsAt = nil
        pausedRemaining = nil
        total = 0
        if heard { AlarmPlayer.shared.ring(state.alarmSound, soft: state.alarmSoftStart) }
        TimerLight.shared.sync()

        let hush = DispatchWorkItem { [weak self] in
            self?.alarm?.fresh = false
            self?.hushWork = nil
            AlarmPlayer.shared.stop()
        }
        hushWork = hush
        DispatchQueue.main.asyncAfter(deadline: .now() + AlarmMix.ringing + 0.2, execute: hush)
        NotificationCenter.default.post(name: .focusTimerFinished, object: finished)
    }

    /// No alarm, and nothing playing: neither it nor a sound being tried.
    private func silence() {
        hushWork?.cancel()
        hushWork = nil
        if alarm != nil { alarm = nil }
        AlarmPlayer.shared.stop()
    }
}

extension Notification.Name {
    /// A focus or break ran out. Object is the `FocusTimer.Kind` that ended.
    static let focusTimerFinished = Notification.Name("focusTimerFinished")
}
