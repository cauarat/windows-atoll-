import SwiftUI

/// The timer card: set a length and start it, watch the one that is running,
/// answer the one that ran out, or choose the sound it ends with.
///
/// The clock lives in `FocusTimer.shared`, not here — see the note on that
/// class. This only draws it, and only ticks while it is the card on screen:
/// `IslandContentView` keeps every card it has built, hidden, so an ungated
/// ticker would run while you are looking at something else.
struct FocusTimerView: View {
    @ObservedObject var state: AppState
    /// Drawn as Home rather than as the timer's own tab.
    var home = false

    @ObservedObject private var timer = FocusTimer.shared
    @State private var choosing = false
    @Environment(\.accessibilityReduceMotion) private var still

    private enum Face { case pick, sounds, running, alarm }
    private var face: Face {
        if timer.isActive { return .running }
        if timer.isRinging { return .alarm }
        return choosing ? .sounds : .pick
    }

    private var live: Bool { state.mode == .expanded && state.view == (home ? .overview : .timer) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // What a face shows is handed to it rather than looked up, so one
            // that is fading out goes on saying what it said.
            if face == .running {
                TimerRunning(kind: timer.kind, ends: timer.endsAt, paused: timer.pausedRemaining,
                             heard: state.soundEnabled, live: live, still: still)
                    .transition(change)
            } else if let alarm = timer.alarm {
                TimerAlarm(alarm: alarm, sound: AlarmSound.find(state.alarmSound).name, live: live, still: still)
                    .transition(change)
            } else if choosing {
                TimerSounds(state: state, live: live, still: still) { choosing = false }
                    .transition(change)
            } else {
                TimerPicker(state: state, live: live, still: still) { choosing = true }
                    .transition(change)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.default, value: face)
        // The Mochi gutter, as every other card leaves it — and closed up the
        // same way when there is no Mochi to leave it for.
        .padding(.leading, IslandConst.lead(98, flush: 16, hidden: state.hideCharacters))
        .padding(.trailing, 10)
        .padding(.top, 9)
        // Somebody who left while listening comes back to the timer, and to
        // silence.
        .onChange(of: live) { _, now in if !now { choosing = false } }
        .onChange(of: timer.isEngaged) { _, now in if now { choosing = false } }
        .onChange(of: choosing) { _, now in if !now { AlarmPlayer.shared.endPreview() } }
        // Closing the island takes every card away, this one with it.
        .onDisappear { AlarmPlayer.shared.endPreview() }
    }

    /// One face gives way to the next: the old one goes, the new one comes into
    /// focus just behind it.
    private var change: AnyTransition {
        let arriving: AnyTransition = still ? .opacity
            : .modifier(active: Unfocused(amount: 1), identity: Unfocused(amount: 0))
        return .asymmetric(insertion: arriving.animation(.easeOut(duration: 0.25).delay(0.06)),
                           removal: .opacity.animation(.easeOut(duration: 0.2)))
    }
}

private struct Unfocused: ViewModifier {
    let amount: Double
    func body(content: Content) -> some View {
        content.opacity(1 - amount).blur(radius: 6 * amount)
    }
}

private enum Tone {
    static let ink = Color(hex: "#F5F6F8")
    static let soft = Color(hex: "#B4B8C0")
    static let dim = Color(hex: "#A3A8B1")
    static let grey = Color(hex: "#8E939C")
    static let amber = Color(hex: "#FFBE3D")
    static let last = Color(hex: "#FFE2A0")
    static let alarm = Color(hex: "#FF9F0A")
}

/// A button of the timer's: a shape that lightens under the pointer, and the
/// round ones give a little when pressed.
private struct TimerPress<S: Shape>: ButtonStyle {
    let shape: S
    let rest: Color
    let over: Color
    var gives = false

    func makeBody(configuration: Configuration) -> some View {
        Pressed(configuration: configuration, style: self)
    }

    private struct Pressed: View {
        let configuration: Configuration
        let style: TimerPress
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .background(style.shape.fill(hovering && isEnabled ? style.over : style.rest))
                .contentShape(style.shape)
                .scaleEffect(style.gives && configuration.isPressed ? 0.93 : 1)
                .animation(.easeOut(duration: 0.15), value: hovering)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .onHover { hovering = $0 }
        }
    }
}

private extension ButtonStyle where Self == TimerPress<RoundedRectangle> {
    /// The quiet grey one.
    static func soft(_ radius: CGFloat, _ rest: Double = 0.07, over: Double = 0.13) -> Self {
        TimerPress(shape: RoundedRectangle(cornerRadius: radius), rest: .white.opacity(rest), over: .white.opacity(over))
    }
}

// MARK: - When to draw

/// On each whole second of what is left, and on nothing between: figures drawn
/// half a second late, or twice for the same number, are why a countdown looks
/// uneven. Without an end it draws once.
struct TimerTicks: TimelineSchedule {
    var ends: Date?

    func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next: Date? = start
        return AnyIterator {
            guard let at = next else { return nil }
            let left: Double = ends?.timeIntervalSince(at) ?? 0
            next = left > 0.001 ? at.addingTimeInterval(TimerFace.nextTick(left)) : nil
            return at
        }
    }

    /// What is left when `date` is drawn. A hair less, since a tick lands on
    /// the second and rounding would put it on either side.
    static func left(_ ends: Date?, _ paused: TimeInterval?, at date: Date) -> Double {
        guard let ends else { return paused ?? 0 }
        return max(0, ends.timeIntervalSince(date) - 0.01)
    }
}

/// When the hour a timer started now would ring at changes: once a minute, on
/// the second it does.
private struct RingTicks: TimelineSchedule {
    /// How long the timer would be. Nil draws once.
    var ahead: TimeInterval?

    func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next: Date? = start
        return AnyIterator {
            guard let at = next else { return nil }
            next = ahead.map { ahead in
                let rings: Double = at.timeIntervalSinceReferenceDate + ahead
                let into: Double = rings.truncatingRemainder(dividingBy: 60)
                return at.addingTimeInterval(60 - into + 0.02)
            }
            return at
        }
    }
}

// MARK: - Nothing running: set a length

private struct TimerPicker: View {
    @ObservedObject var state: AppState
    let live: Bool
    let still: Bool
    let chooseSound: () -> Void
    @ObservedObject private var timer = FocusTimer.shared

    var body: some View {
        HStack(spacing: 18) {
            TimerWheels(live: live, still: still)
            VStack(spacing: 7) {
                HStack(spacing: 6) {
                    ForEach(FocusTimer.presets, id: \.kind) { preset in
                        self.preset(preset.kind, preset.minutes)
                    }
                }
                sound
                start
            }
            .frame(maxWidth: .infinity)
        }
        .frame(height: 122)
        .padding(.top, 2)
    }

    /// Turns the wheels to a named length rather than starting it, so Start is
    /// always the thing that starts something.
    private func preset(_ kind: FocusTimer.Kind, _ minutes: Int) -> some View {
        let colour = Color(hex: kind.hex), chosen = timer.pickerKind == kind
        return Button { timer.load(minutes: minutes) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(loc: kind.label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(colour)
                Text("\(minutes) min")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundColor(Tone.soft)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 40)
        }
        .buttonStyle(TimerPress(shape: RoundedRectangle(cornerRadius: 10),
                                rest: chosen ? colour.opacity(0.24) : .white.opacity(0.07),
                                over: chosen ? colour.opacity(0.24) : .white.opacity(0.13)))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var sound: some View {
        Button(action: chooseSound) {
            HStack(spacing: 7) {
                Image(systemName: state.soundEnabled ? "bell.fill" : "bell.slash.fill")
                    .font(.system(size: 11.5))
                    .foregroundColor(Tone.soft)
                    .frame(width: 14)
                TimelineView(RingTicks(ahead: live && timer.pickerTotal > 0 ? timer.pickerTotal : nil)) { _ in
                    Group {
                        if timer.pickerTotal > 0 {
                            Text("Rings at \(HydrationText.clock(Date().addingTimeInterval(timer.pickerTotal)))")
                        } else {
                            Text("Pick a time")
                        }
                    }
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundColor(Tone.soft)
                }
                Spacer(minLength: 0)
                Text(loc: AlarmSound.find(state.alarmSound).name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Tone.ink)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Tone.soft)
                    .frame(width: 12)
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 34)
        }
        .buttonStyle(.soft(10))
        .accessibilityHint(Text("Sound when it ends"))
    }

    private var start: some View {
        Button { timer.startFromPicker() } label: {
            Text("Start")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(Color(hex: "#3DDC68"))
                .frame(maxWidth: .infinity)
                .frame(height: 34)
        }
        .buttonStyle(TimerPress(shape: Capsule(), rest: Color(hex: "#30D158").opacity(0.24),
                                over: Color(hex: "#30D158").opacity(0.34)))
        .disabled(timer.pickerTotal <= 0)
        .opacity(timer.pickerTotal <= 0 ? 0.4 : 1)
    }
}

// MARK: - Counting

private struct TimerRunning: View {
    let kind: FocusTimer.Kind
    let ends: Date?
    let paused: TimeInterval?
    /// Whether the end of it will make a sound.
    let heard: Bool
    let live: Bool
    let still: Bool

    var body: some View {
        TimelineView(TimerTicks(ends: live ? ends : nil)) { tick in
            face(TimerTicks.left(ends, paused, at: tick.date))
        }
    }

    private func face(_ left: Double) -> some View {
        let last = left <= TimerLightMotion.last, isPaused = paused != nil
        let tone = isPaused ? Tone.grey : last ? Tone.amber : Color(hex: kind.hex)
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(loc: isPaused ? "Paused" : last ? "Almost there" : kind.label)
                        .font(.system(size: 13, weight: .semibold))
                    if let ends, !last {
                        HStack(spacing: 4) {
                            Image(systemName: heard ? "bell.fill" : "bell.slash.fill").font(.system(size: 10))
                            Text(verbatim: HydrationText.clock(ends))
                                .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                        }
                        .foregroundColor(Tone.dim)
                    }
                }
                .frame(height: 19)
                clock(left, last: last)
            }
            .foregroundColor(tone)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 12) {
                round(48, .white.opacity(0.13), .white.opacity(0.2)) { FocusTimer.shared.extend() } label: {
                    Text(verbatim: "+1").font(.system(size: 14, weight: .semibold)).foregroundColor(Tone.ink)
                }
                .accessibilityLabel(Text("+1 min"))

                round(66, tone.opacity(0.24), tone.opacity(0.34)) {
                    if isPaused { FocusTimer.shared.resume() } else { FocusTimer.shared.pause() }
                } label: {
                    ZStack {
                        TimerRing(radius: 31, line: 3.4, live: live)
                        Image(systemName: isPaused ? "play.fill" : "pause.fill").font(.system(size: 22))
                    }
                    .foregroundColor(tone)
                }
                .accessibilityLabel(isPaused ? Text("Resume") : Text("Pause"))

                round(48, .white.opacity(0.13), .white.opacity(0.2)) { FocusTimer.shared.stop() } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundColor(Tone.ink)
                }
                .accessibilityLabel(Text("Cancel"))
            }
        }
        .frame(height: 122)
        .animation(.easeInOut(duration: 0.3), value: tone)
    }

    private func clock(_ left: Double, last: Bool) -> some View {
        let number = Int(left.rounded(.up))
        return Text(verbatim: last ? "\(number)" : TimerFace.clock(left))
            .font(.system(size: 66, weight: .light).monospacedDigit())
            .tracking(-1.32)
            .minimumScaleFactor(0.6)
            .frame(height: 70, alignment: .leading)
            .modifier(TimerPop(number: last ? number : 0, still: still))
            .padding(.leading, -3)
            .accessibilityLabel(Text(verbatim: TimerFace.clock(left)))
    }

    private func round(_ size: CGFloat, _ rest: Color, _ over: Color, action: @escaping () -> Void,
                       @ViewBuilder label: () -> some View) -> some View {
        Button(action: action) { label().frame(width: size, height: size) }
            .buttonStyle(TimerPress(shape: Circle(), rest: rest, over: over, gives: true))
    }
}

/// Each of the last ten numbers lands a little big and settles.
private struct TimerPop: ViewModifier {
    /// The number shown, or 0 when it is not one of the last ten.
    let number: Int
    let still: Bool

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 1.0, trigger: number) { view, scale in
            view.scaleEffect(number > 0 && !still ? scale : 1, anchor: UnitPoint(x: 0, y: 0.6))
        } keyframes: { _ in
            MoveKeyframe(1.12)
            CubicKeyframe(1, duration: 0.5)
        }
    }
}

// MARK: - The time is up

private struct TimerAlarm: View {
    let alarm: FocusTimer.Alarm
    let sound: String
    let live: Bool
    let still: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(loc: alarm.kind.over)
                .font(.system(size: 24, weight: .semibold))
                .tracking(-0.24)
                .foregroundColor(Tone.ink)
                .frame(height: 30)
            HStack(spacing: 8) {
                Text(verbatim: TimerFace.length(alarm.total)).monospacedDigit()
                if !alarm.heard {
                    Image(systemName: "bell.slash.fill").font(.system(size: 11))
                } else if alarm.fresh {
                    TimerBars(live: live, still: still)
                    Text(loc: sound)
                } else {
                    Text(verbatim: "·")
                    Text("stopped ringing by itself")
                }
            }
            .font(.system(size: 13))
            .foregroundColor(Tone.soft)
            .frame(height: 20)
            .padding(.top, 2)

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                answer("Repeat", Tone.ink, .white.opacity(0.15), .white.opacity(0.22)) { FocusTimer.shared.repeatLast() }
                answer("Stop", Color(hex: "#1C1100"), Tone.alarm, Color(hex: "#FFB03A")) { FocusTimer.shared.stop() }
            }
        }
        .lineLimit(1)
        .frame(height: 124)
    }

    private func answer(_ title: LocalizedStringKey, _ ink: Color, _ rest: Color, _ over: Color,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(ink)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
        }
        .buttonStyle(TimerPress(shape: Capsule(), rest: rest, over: over))
    }
}

/// Three bars going up and down: this is what you are hearing.
private struct TimerBars: View {
    let live: Bool
    let still: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !live || still)) { time in
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<3, id: \.self) { n in
                    Capsule().frame(width: 2.5, height: 12 * height(n, time.date.timeIntervalSinceReferenceDate))
                }
            }
            .frame(height: 12, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }

    private func height(_ n: Int, _ now: Double) -> Double {
        guard !still else { return 0.7 }
        let turn: Double = ((now + [0, 0.3, 0.52][n]) / 0.7).truncatingRemainder(dividingBy: 2)
        return 0.2 + 0.8 * TimerLightMotion.smooth(turn > 1 ? 2 - turn : turn)
    }
}

// MARK: - The sound it ends with

private struct TimerSounds: View {
    @ObservedObject var state: AppState
    let live: Bool
    let still: Bool
    let back: () -> Void
    @ObservedObject private var player = AlarmPlayer.shared
    @State private var christmas: Bool

    init(state: AppState, live: Bool, still: Bool, back: @escaping () -> Void) {
        self.state = state
        self.live = live
        self.still = still
        self.back = back
        _christmas = State(initialValue: AlarmSound.find(state.alarmSound).christmas)
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                Button(action: back) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold)).frame(width: 14)
                        Text("Sound when it ends").font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundColor(Tone.ink)
                    .padding(.leading, 2)
                    .padding(.trailing, 8)
                    .frame(height: 26)
                }
                .buttonStyle(.soft(8, 0, over: 0.1))
                Spacer(minLength: 8)
                HStack(spacing: 0) {
                    tab("Normal", false)
                    tab("Christmas", true)
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.1)))
            }
            .frame(height: 26)

            VStack(spacing: 5) {
                let sounds = AlarmSound.group(christmas: christmas)
                ForEach(Array(stride(from: 0, to: sounds.count, by: 4)), id: \.self) { from in
                    HStack(spacing: 6) {
                        ForEach(0..<4, id: \.self) { n in
                            if from + n < sounds.count { choice(sounds[from + n]) } else { Color.clear.frame(height: 27) }
                        }
                    }
                }
            }
        }
        .lineLimit(1)
    }

    private func tab(_ title: LocalizedStringKey, _ value: Bool) -> some View {
        Button { christmas = value } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(christmas == value ? .white : Tone.soft)
                .padding(.horizontal, 12)
                .frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(christmas == value ? Color(hex: "#5A5E67") : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(christmas == value ? .isSelected : [])
    }

    /// Clicking plays it and chooses it: the last one heard is the one kept.
    private func choice(_ sound: AlarmSound) -> some View {
        let chosen = state.alarmSound == sound.id
        let playing = player.playing?.use == .preview && player.playing?.id == sound.id
        return Button {
            if playing { player.endPreview() } else {
                state.alarmSound = sound.id
                player.preview(sound.id)
            }
        } label: {
            HStack(spacing: 4) {
                Text(loc: sound.name).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                if playing {
                    TimerBars(live: live, still: still)
                } else if chosen {
                    Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold))
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(chosen ? Color(hex: "#FFB340") : Tone.ink)
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity)
            .frame(height: 27)
        }
        .buttonStyle(TimerPress(shape: RoundedRectangle(cornerRadius: 8),
                                rest: chosen ? Tone.alarm.opacity(0.25) : .white.opacity(0.07),
                                over: chosen ? Tone.alarm.opacity(0.25) : .white.opacity(0.14)))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

// MARK: - In the closed bar

/// The time left, in the compact bar, while the island is closed: the ring and
/// the figures, or a bell once the time is up.
struct CompactTimerBadge: View {
    /// How much of the bar's right end is its own: what is right of the notch.
    static let reach: CGFloat = 80

    /// Only the figures: a docked bar has no room for more.
    var narrow = false
    @ObservedObject private var timer = FocusTimer.shared
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(TimerTicks(ends: timer.endsAt)) { tick in
            face(TimerTicks.left(timer.endsAt, timer.pausedRemaining, at: tick.date))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    /// How far it keeps from the end of the bar.
    static func inset(_ left: Double) -> CGFloat { left > 3599 ? 10 : 17 }

    @ViewBuilder private func face(_ left: Double) -> some View {
        let last = left <= TimerLightMotion.last, number = Int(left.rounded(.up))
        let figures = last && timer.isActive ? "\(number)" : TimerFace.clock(left)
        if narrow {
            if timer.isRinging {
                Image(systemName: "bell.fill").font(.system(size: 13)).foregroundColor(Tone.alarm)
            } else {
                Text(verbatim: figures)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundColor(tone(last))
            }
        } else {
            let hours = left > 3599, inset = Self.inset(left)
            HStack(spacing: hours ? 5 : 6) {
                if timer.isRinging {
                    Image(systemName: "bell.fill").font(.system(size: 12))
                } else if !last {
                    TimerRing(radius: 7, line: 2.4).frame(width: 17, height: 17)
                }
                Text(verbatim: figures)
                    .font(.system(size: last && timer.isActive ? 19 : hours ? 11.5 : 13,
                                  weight: last && timer.isActive ? .bold : .semibold).monospacedDigit())
                    .modifier(TimerPop(number: last && timer.isActive ? number : 0, still: still))
            }
            .foregroundColor(tone(last))
            .frame(width: Self.reach - inset - 3, alignment: .trailing)
            .padding(.trailing, inset)
        }
    }

    private func tone(_ last: Bool) -> Color {
        if timer.isRinging { return Tone.alarm }
        if timer.isPaused { return Tone.grey }
        return last ? Tone.last : Color(hex: timer.kind.hex)
    }
}
