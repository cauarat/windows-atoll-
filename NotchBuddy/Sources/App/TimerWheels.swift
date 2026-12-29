import AppKit
import SwiftUI

/// Hours, minutes and seconds, as three wheels: scrolled, dragged, clicked on,
/// or typed into.
struct TimerWheels: View {
    let live: Bool
    let still: Bool
    @ObservedObject private var timer = FocusTimer.shared
    @FocusState private var focus: Int?
    /// The keyboard was used last, so it is worth showing where it is.
    @State private var keyed = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 9)
                .fill(Color.white.opacity(0.1))
                .frame(height: TimerFace.row)
                .offset(y: 46)
            HStack(spacing: 0) {
                wheel(0, timer.pickerHours, "Hours") { timer.setPicker(hours: $0) }
                wheel(1, timer.pickerMinutes, "Minutes") { timer.setPicker(minutes: $0) }
                wheel(2, timer.pickerSeconds, "Seconds") { timer.setPicker(seconds: $0) }
            }
            .padding(.horizontal, 4)
            unit("h", 45)
            unit("min", 117)
            unit("s", 190)
        }
        .foregroundColor(Color(hex: "#F5F6F8"))
        .frame(width: 226, height: 122)
    }

    private func wheel(_ index: Int, _ value: Int, _ name: LocalizedStringKey,
                       _ set: @escaping (Int) -> Void) -> some View {
        TimerWheel(index: index, value: value, name: name, live: live, still: still,
                   focus: $focus, keyed: $keyed, set: set)
    }

    private func unit(_ name: String, _ x: CGFloat) -> some View {
        Text(verbatim: name)
            .font(.system(size: 12, weight: .semibold))
            .frame(height: 31)
            .offset(x: x, y: 46)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct TimerWheel: View {
    let index: Int
    let value: Int
    let name: LocalizedStringKey
    let live: Bool
    let still: Bool
    let focus: FocusState<Int?>.Binding
    @Binding var keyed: Bool
    let set: (Int) -> Void

    /// Where the wheel stands, in rows. Between two while it turns.
    @State private var offset: Double
    /// Where it is seen to stand: while it turns by itself, `offset` is
    /// already where it is going.
    @State private var seen: Seen
    @State private var grabbed: (at: Double, moved: Bool)?
    @State private var typed: (number: Int, at: Date)?
    @State private var settling: DispatchWorkItem?

    final class Seen {
        var offset: Double
        init(_ offset: Double) { self.offset = offset }
    }

    init(index: Int, value: Int, name: LocalizedStringKey, live: Bool, still: Bool,
         focus: FocusState<Int?>.Binding, keyed: Binding<Bool>, set: @escaping (Int) -> Void) {
        self.index = index
        self.value = value
        self.name = name
        self.live = live
        self.still = still
        self.focus = focus
        _keyed = keyed
        self.set = set
        _offset = State(initialValue: Double(value))
        _seen = State(initialValue: Seen(Double(value)))
    }

    private var top: Int { TimerFace.tops[index] }

    var body: some View {
        TimerWheelRows(offset: offset, top: top, seen: seen)
            .frame(maxWidth: .infinity)
            .frame(height: 122)
            .contentShape(Rectangle())
            .background(TimerWheelScroll(live: live, turn: scrolled))
            .overlay {
                if keyed, focus.wrappedValue == index {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(Color(hex: "#4DADFF"), lineWidth: 2)
                        .padding(1)
                        .allowsHitTesting(false)
                }
            }
            .gesture(drag)
            .focusable(live)
            .focusEffectDisabled()
            .focused(focus, equals: index)
            .onKeyPress(phases: [.down, .repeat], action: pressed)
            // A preset, or anything else that is not a hand on this wheel.
            .onChange(of: value) { _, now in
                if Int(offset.rounded()) != now { roll(to: now, slowly: true) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(name))
            .accessibilityValue(Text(verbatim: "\(value)"))
            .accessibilityAdjustableAction { direction in
                roll(to: value + (direction == .increment ? 1 : -1))
            }
    }

    // MARK: Turning

    /// Turns to a row by itself.
    private func roll(to row: Int, slowly: Bool = false) {
        settling?.cancel()
        let row = min(top, max(0, row))
        withAnimation(still ? nil : .smooth(duration: slowly ? 0.5 : 0.3)) { offset = Double(row) }
        if row != value { set(row) }
    }

    /// Turned by hand, to a place that need not be a row.
    private func turn(to place: Double) {
        let place = min(Double(top), max(0, place)), row = Int(place.rounded())
        offset = place
        guard row != value else { return }
        set(row)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    // MARK: By hand

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { hand in
                var grab = grabbed ?? (seen.offset, false)
                settling?.cancel()
                if abs(hand.translation.height) > 3 { grab.moved = true }
                grabbed = grab
                if grab.moved { turn(to: grab.at - hand.translation.height / TimerFace.row) }
            }
            .onEnded { hand in
                let moved = grabbed?.moved ?? false
                grabbed = nil
                if moved {
                    roll(to: TimerFace.stop(offset, speed: -hand.velocity.height / TimerFace.row, top: top))
                } else {
                    roll(to: value + Int(((hand.location.y - 61) / TimerFace.row).rounded()))
                }
                keyed = false
                // The panel first: it has to be key before anything in it can
                // hear the keyboard.
                NotificationCenter.default.post(name: .islandWantsKeyboard, object: nil)
                focus.wrappedValue = index
            }
    }

    private func scrolled(_ rows: Double, smooth: Bool) {
        if smooth {
            turn(to: seen.offset - rows)
            settling?.cancel()
            // The fingers, and then what they left it rolling with, are over
            // when nothing more arrives.
            let work = DispatchWorkItem { roll(to: Int(seen.offset.rounded())) }
            settling = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        } else {
            roll(to: Int(offset.rounded()) - Int(rows))
        }
    }

    // MARK: By keyboard

    private func pressed(_ press: KeyPress) -> KeyPress.Result {
        keyed = true
        switch press.key {
        case .upArrow:   roll(to: value - 1)
        case .downArrow: roll(to: value + 1)
        case .pageUp:    roll(to: value - 10)
        case .pageDown:  roll(to: value + 10)
        case .return, KeyEquivalent("\u{3}"): FocusTimer.shared.startFromPicker()
        default:
            guard press.modifiers.isDisjoint(with: [.command, .control, .option]),
                  let digit = press.characters.first?.wholeNumberValue, (0...9).contains(digit) else { return .ignored }
            let recent = typed.flatMap { Date().timeIntervalSince($0.at) < TimerFace.typing ? $0.number : nil }
            let number = TimerFace.typed(recent, digit, top: top)
            typed = (number, Date())
            roll(to: number)
        }
        return .handled
    }
}

/// The numbers, bent round the wheel. Animatable on where it stands, so turning
/// passes every number on the way.
private struct TimerWheelRows: View, Animatable {
    var offset: Double
    let top: Int
    let seen: TimerWheel.Seen

    nonisolated var animatableData: Double {
        get { offset }
        set { offset = newValue }
    }

    var body: some View {
        let _ = (seen.offset = offset)
        let middle = Int(offset.rounded())
        ZStack(alignment: .topLeading) {
            ForEach(max(0, middle - TimerFace.around)...min(top, middle + TimerFace.around), id: \.self) { n in
                let far: Double = Double(n) - offset
                let row = TimerFace.row(far)
                Text(verbatim: "\(n)")
                    .font(.system(size: 22, weight: .medium).monospacedDigit())
                    .frame(width: 38, height: TimerFace.row, alignment: .trailing)
                    .scaleEffect(row.scale)
                    .rotation3DEffect(.degrees(row.angle), axis: (x: 1, y: 0, z: 0), perspective: 38 / 260)
                    .opacity(row.opacity)
                    .offset(y: 46 + far * TimerFace.row)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.4),
                                     .init(color: .black, location: 0.6), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
    }
}

/// Hears the scroll wheel over a wheel, which SwiftUI has no gesture for.
///
/// It listens for the event rather than taking it as the view under the
/// pointer, so clicks and drags still reach what is drawn over it.
private struct TimerWheelScroll: NSViewRepresentable {
    let live: Bool
    /// How many rows, down being positive, and whether it is a hand on a
    /// trackpad rather than the clicks of a mouse wheel.
    let turn: (_ rows: Double, _ smooth: Bool) -> Void

    func makeNSView(context: Context) -> Ear { Ear() }
    func updateNSView(_ view: Ear, context: Context) {
        view.turn = turn
        view.live = live
    }
    static func dismantleNSView(_ view: Ear, coordinator: ()) { view.live = false }

    final class Ear: NSView {
        var turn: ((Double, Bool) -> Void)?
        /// A scroll that began here is this wheel's until it ends, wherever
        /// the pointer is by then.
        private var mine = false
        private var monitor: Any?

        var live = false {
            didSet {
                guard live != oldValue else { return }
                if live {
                    monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                        MainActor.assumeIsolated { self?.hears(event) ?? false } ? nil : event
                    }
                } else {
                    monitor.map(NSEvent.removeMonitor)
                    monitor = nil
                    mine = false
                }
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func hears(_ event: NSEvent) -> Bool {
            if event.phase.contains(.began) || event.phase.contains(.mayBegin)
                || (event.phase.isEmpty && event.momentumPhase.isEmpty) {
                mine = event.window === window && bounds.contains(convert(event.locationInWindow, from: nil))
            }
            guard mine else { return false }
            let by = Double(event.scrollingDeltaY)
            guard by != 0 else { return true }
            if event.hasPreciseScrollingDeltas {
                turn?(by / TimerFace.row, true)
            } else {
                // A notch is a row, and a quick spin three.
                turn?(min(3, max(1, abs(by).rounded())) * (by < 0 ? -1 : 1), false)
            }
            return true
        }
    }
}
