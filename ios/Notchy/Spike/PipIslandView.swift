import SwiftUI

// MARK: - PiP spike: what the window shows (throwaway branch, never merged)
//
// The resting island in a wide window: Mochi on the left, the session in focus on the right with its
// last two steps, as the island's ticker shows them. A waiting request turns it amber with "Open Notchy
// to answer" (no button: a PiP window takes no touches). The bottom line is for the spike only: link,
// age of the last pong, frame rate, so a glance at the window says whether the app is still alive.

/// What the window draws, taken from the store at render time.
struct PipModel {
    var state: BotState
    var color: String?
    var character: MochiCharacter
    var title: String
    var subtitle: String
    var steps: [String]
    var stepLabel: String?
    var waiting: String?
    var connected: Bool
    var pongAge: Int?
    var busy: Bool

    @MainActor static func current() -> PipModel {
        make(store: PhoneStore.shared, monitor: SpikeMonitor.shared)
    }

    @MainActor static func make(store: PhoneStore, monitor: SpikeMonitor) -> PipModel {
        let focus = store.sessions.first { $0.pillId == store.focusedPillId } ?? store.sessions.first
        // The last tests: an idle Mochi looks frozen, so he is always at work unless he has to ask something.
        let state: BotState = store.approval != nil ? .approval : store.question != nil ? .question
            : store.isConnected ? .working : .sleeping
        let color: String? = {
            guard let s = focus, let c = s.color, s.pillId != "integration_claude", c.uppercased() != "#F5F6F8" else { return nil }
            return c
        }()
        var waiting: String?
        if let a = store.approval { waiting = String(localized: "\(store.agentName(a.pillId)) needs permission") }
        else if let q = store.question { waiting = String(localized: "\(store.agentName(q.pillId)) is asking") }
        let steps: [String] = {
            guard let s = focus else { return [] }
            let all = s.steps.isEmpty ? (s.statusText.isEmpty ? [] : [s.statusText]) : s.steps
            return Array(all.suffix(s.state == .finished ? 1 : 2))
        }()
        return PipModel(
            state: state, color: color, character: focus?.character ?? MochiCharacter(),
            title: focus.map { $0.project ?? $0.agent } ?? (store.isConnected ? "Notchy" : store.computerName),
            subtitle: focus.flatMap { $0.project == nil ? nil : $0.agent } ?? "",
            steps: steps,
            stepLabel: focus.flatMap { $0.stepCount > 1 ? "\(min($0.stepIndex + 1, $0.stepCount))/\($0.stepCount)" : nil },
            waiting: waiting,
            connected: store.isConnected,
            pongAge: monitor.lastPong.map { Int(Date().timeIntervalSince($0)) },
            busy: focus?.state.isBusy ?? false)
    }
}

/// How often each kind of Mochi has really been drawn since launch. SwiftUI calls a Canvas closure when it renders,
/// so this is the window's own evidence of movement; the frame timer's count only says the app stepped.
final class PipDraws: @unchecked Sendable {
    static let shared = PipDraws()
    private let lock = NSLock()
    private var counts: [String: Int] = [:]

    func add(_ name: String) {
        lock.lock(); defer { lock.unlock() }
        counts[name, default: 0] += 1
    }

    func totals() -> [String: Int] {
        lock.lock(); defer { lock.unlock() }
        return counts
    }
}

/// A hand that turns with every frame, in a corner of Mochi's canvas, so a frozen window can be told from a Mochi with
/// nothing to do. One turn a second at 30 frames a second.
enum PipSweep {
    static func draw(_ context: GraphicsContext, size: CGSize, phase: Double) {
        let c = CGPoint(x: 13, y: size.height - 13)
        context.stroke(Path(ellipseIn: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18)),
                       with: .color(.white.opacity(0.4)), lineWidth: 1)
        var hand = Path()
        hand.move(to: c)
        hand.addLine(to: CGPoint(x: c.x + 8 * cos(phase), y: c.y + 8 * sin(phase)))
        context.stroke(hand, with: .color(Color(hex: "#34D399")), lineWidth: 3)
    }
}

/// Mochi's canvas around his body, as SizedMochi lays it out (diameter / 0.6, 40 pt for particles).
enum PipMochiGeometry {
    static let diameter: CGFloat = 54
    static let overhang: CGFloat = 40
    static var canvas: CGFloat { diameter / 0.6 }
}

/// The window's layout, shared by both modes; `mochi` is the live SwiftUI Mochi (video call) or a
/// Canvas drawn from the frame loop's engine (sample buffers).
struct PipCard<Mochi: View>: View {
    let model: PipModel
    let fps: Double
    @ViewBuilder let mochi: () -> Mochi

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            ZStack {
                BotGlow(state: model.state, diameter: PipMochiGeometry.diameter)
                mochi()
                    .frame(width: PipMochiGeometry.canvas, height: PipMochiGeometry.canvas + PipMochiGeometry.overhang)
                    .offset(y: -PipMochiGeometry.overhang / 2)
            }
            .frame(width: PipMochiGeometry.canvas, height: PipMochiGeometry.canvas)
            .frame(width: 104)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle().fill(model.connected ? IslandPalette.added : Color(hex: "#F5A524")).frame(width: 7, height: 7)
                    Text(verbatim: model.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(IslandPalette.text)
                        .lineLimit(1)
                        .layoutPriority(1)
                    Text(verbatim: model.subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(IslandPalette.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if let step = model.stepLabel {
                        Text(verbatim: step)
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundColor(IslandPalette.tertiary)
                            .fixedSize()
                    }
                }
                if let waiting = model.waiting {
                    Text(verbatim: waiting)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Color(hex: "#F5A524"))
                        .lineLimit(1)
                    Text("Open Notchy to answer")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(IslandPalette.text)
                        .lineLimit(1)
                } else if model.steps.isEmpty {
                    Text("Waiting for the next prompt")
                        .font(.system(size: 12.5))
                        .foregroundColor(IslandPalette.tertiary)
                        .lineLimit(1)
                } else {
                    ForEach(Array(model.steps.enumerated()), id: \.offset) { i, line in
                        PipTickerRow(text: line, current: i == model.steps.count - 1 && model.busy)
                    }
                }
                Spacer(minLength: 0)
                Text(verbatim: statusLine)
                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                    .foregroundColor(IslandPalette.faint)
                    .lineLimit(1)
            }
            .padding(.vertical, 12)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(
            ZStack {
                Color.black
                if model.waiting != nil {
                    RadialGradient(gradient: Gradient(stops: [
                        .init(color: Color(hex: "#F5A524").opacity(0.32), location: 0),
                        .init(color: .clear, location: 0.7),
                    ]), center: UnitPoint(x: 0.5, y: 1.3), startRadius: 0, endRadius: 260)
                }
            }
        )
    }

    private var statusLine: String {
        let link = model.connected ? "link up" : "link DOWN"
        let pong = model.pongAge.map { "pong \($0) s ago" } ?? "no pong yet"
        return "\(link) · \(pong) · \(Int(fps)) fps"
    }
}

/// The island's ticker row without its display-rate shimmer, so the window's cost is Mochi's frame rate.
struct PipTickerRow: View {
    let text: String
    var current: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: current ? "chevron.right" : "checkmark")
                .font(.system(size: current ? 9 : 8, weight: current ? .medium : .regular))
                .foregroundColor(current ? IslandPalette.secondary : IslandPalette.faint)
                .frame(width: 12)
            Text(verbatim: text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(current ? IslandPalette.text : IslandPalette.tertiary)
                .lineLimit(1).truncationMode(.tail)
        }
        .frame(height: 20, alignment: .leading)
    }
}

/// Mochi drawn from an engine that someone else steps (the sample-buffer frame loop).
struct PipEngineMochi: View {
    let engine: BotEngine
    var phase: Double = 0

    var body: some View {
        Canvas { context, size in
            PipDraws.shared.add("buffer")
            engine.drawHandsBehind(context: context, size: size)
            engine.draw(context: context, size: size)
            engine.drawHandsAndExtras(context: context, size: size)
            PipSweep.draw(context, size: size, phase: phase)
        }
    }
}

/// The live window content (video call mode), and the inline preview the window grows from.
struct PipIslandView: View {
    /// The PiP window's own copy, as opposed to the inline preview.
    var live = false
    @EnvironmentObject private var store: PhoneStore
    @EnvironmentObject private var pip: PipController
    @EnvironmentObject private var monitor: SpikeMonitor

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / PipController.design.width, geo.size.height / PipController.design.height)
            if live && pip.appClock {
                // Redrawn by the app's clock: the card once a second, Mochi every frame.
                let _ = pip.clock.second
                let model = PipModel.make(store: store, monitor: monitor)
                fitted(scale: scale, in: geo.size) {
                    PipCard(model: model, fps: pip.fps) { PipClockMochi(engine: pip.engine, clock: pip.clock) }
                }
            } else {
                // SwiftUI's own schedules: once a second for the card, Mochi's TimelineView at `fps`.
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let model = PipModel.make(store: store, monitor: monitor)
                    fitted(scale: scale, in: geo.size) {
                        PipCard(model: model, fps: pip.fps) {
                            PhoneBotView(state: model.state, color: model.color, character: model.character,
                                         particleOverhang: PipMochiGeometry.overhang, interactive: false, fps: pip.fps,
                                         overlay: live ? { context, size, now in
                                             PipDraws.shared.add("timeline")
                                             PipSweep.draw(context, size: size, phase: now * 2 * .pi)
                                         } : nil)
                        }
                    }
                }
            }
        }
        .background(Color.black)
    }

    private func fitted<Content: View>(scale: CGFloat, in size: CGSize, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(width: PipController.design.width, height: PipController.design.height)
            .scaleEffect(scale)
            .frame(width: size.width, height: size.height)
    }
}

/// Mochi as the frame loop left him; redrawn whenever the clock ticks.
struct PipClockMochi: View {
    let engine: BotEngine
    let clock: PipClock

    var body: some View {
        let tick = clock.tick
        Canvas { context, size in
            PipDraws.shared.add("clock")
            engine.drawHandsBehind(context: context, size: size)
            engine.draw(context: context, size: size)
            engine.drawHandsAndExtras(context: context, size: size)
            PipSweep.draw(context, size: size, phase: Double(tick) * .pi / 15)
        }
    }
}

/// The hosting controller's root: environment objects are not inherited across UIKit.
struct PipRoot: View {
    var live = false

    var body: some View {
        PipIslandView(live: live)
            .environmentObject(PhoneStore.shared)
            .environmentObject(PipController.shared)
            .environmentObject(SpikeMonitor.shared)
            .environment(\.colorScheme, .dark)
    }
}
