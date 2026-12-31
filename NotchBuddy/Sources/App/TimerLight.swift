import AppKit
import Combine
import SwiftUI

/// The light around the island while a timer runs, and what it is saying.
///
/// One of it, like the timer: the outline, the ring on the pause button and the
/// one in the closed bar are all drawn from it, so they cannot drift apart.
///
/// It costs what it moves. Something changing, or the last ten seconds, is
/// drawn at the display's own rate; a long timer moves a fraction of a point at
/// a time and is drawn a few times a second, which looks the same; paused, or
/// with no timer, nothing is drawn at all.
@MainActor
final class TimerLight: ObservableObject {
    static let shared = TimerLight()

    @Published private(set) var state = TimerLightMotion.State()
    @Published private(set) var pace: TimerLightMotion.Pace = .still
    /// Whether there is anything to draw.
    @Published private(set) var isOn = false

    /// The clock every frame is drawn from, and the timer's own.
    static var now: Double { Date().timeIntervalSinceReferenceDate }
    static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private var thanked: Double?
    private var next: DispatchWorkItem?
    /// A Christmas alarm throws sparks from when it starts until it stops, and
    /// the last of them finish their fall.
    private(set) var party: (from: Double, until: Double)?

    private init() {}

    /// Somebody answered the alarm.
    func thank() {
        thanked = Self.now
        sync()
    }

    /// Looks at the timer and at the alarm, and says what they say.
    func sync() {
        let aim = currentAim()
        if case .thanking = aim {} else { thanked = nil }
        guard aim != state.aim else { return }
        let now = Self.now
        state = TimerLightMotion.turn(state, to: aim, now, loud: AlarmPlayer.shared.level(at: now), still: Self.still)
        if aim == .ringing(christmas: true) {
            party = (now, .infinity)
        } else if let going = party {
            party = (going.from, min(going.until, now))
        }
        plan()
    }

    private func currentAim() -> TimerLightMotion.Aim {
        let timer = FocusTimer.shared, playing = AlarmPlayer.shared.playing
        if timer.alarm != nil {
            let christmas = AlarmSound.find(AppState.shared.alarmSound).christmas
            return playing?.use == .ring ? .ringing(christmas: christmas) : .waiting(christmas: christmas)
        }
        if let ends = timer.endsAt {
            return .counting(ends: ends.timeIntervalSinceReferenceDate, total: timer.total,
                             tint: Self.rgb(timer.kind.hex))
        }
        if let left = timer.pausedRemaining { return .paused(left: left, total: timer.total) }
        if let playing { return .hearing(christmas: AlarmSound.find(playing.id).christmas) }
        if let thanked, Self.now - thanked < TimerLightMotion.thanks { return .thanking }
        return .off
    }

    /// How often to draw from here on, and a look back when that changes.
    private func plan() {
        next?.cancel()
        next = nil
        let now = Self.now
        let (pace, until) = TimerLightMotion.pace(state, now, still: Self.still)
        if self.pace != pace { self.pace = pace }
        let lit = pace != .still || !TimerLightMotion.look(state, now, still: Self.still).isDark
        if isOn != lit { isOn = lit }
        guard let until else {
            if state.aim == .thanking { sync() }
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.plan() }
        next = work
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + max(0, until - now) + 0.01, execute: work)
    }

    // MARK: Drawing from it

    /// When to draw, for every view that shows it.
    var schedule: AnimationTimelineSchedule {
        switch pace {
        case .live:             return AnimationTimelineSchedule()
        case .every(let every): return AnimationTimelineSchedule(minimumInterval: every)
        case .still:            return AnimationTimelineSchedule(paused: true)
        }
    }

    func look(_ now: Double) -> TimerLightMotion.Look {
        TimerLightMotion.look(state, now, loud: AlarmPlayer.shared.level(at: now), still: Self.still)
    }

    static func rgb(_ hex: String) -> TimerLightMotion.RGB {
        let v = Int(hex.drop { $0 == "#" }, radix: 16) ?? 0xFF9F0A
        return TimerLightMotion.RGB(Double(v >> 16 & 0xFF), Double(v >> 8 & 0xFF), Double(v & 0xFF))
    }
}

private extension Color {
    init(_ c: TimerLightMotion.RGB) {
        self.init(.sRGB, red: c.r / 255, green: c.g / 255, blue: c.b / 255)
    }
}

// MARK: - Around the island

/// The light itself, under the island's black and following its edge.
///
/// Animatable as the outline is, so while the island opens, folds or is carried
/// the light is on it at every frame of the spring and not at the end of it.
struct TimerLightHalo: ViewModifier, Animatable {
    var shape: IslandShape
    @ObservedObject private var light = TimerLight.shared

    init(shape: IslandShape) { self.shape = shape }

    nonisolated var animatableData: IslandShape.AnimatableData {
        get { shape.animatableData }
        set { shape.animatableData = newValue }
    }

    func body(content: Content) -> some View {
        content.overlay(alignment: .topLeading) {
            if light.isOn {
                TimelineView(light.schedule) { _ in
                    let now = TimerLight.now
                    TimerLightCanvas(island: island, look: light.look(now), now: now,
                                     party: light.party, still: TimerLight.still)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                // Outside the canvas, which reaches the screen a frame after
                // the island does: this has to be exactly under its join.
                Path { p in TimerLightMotion.seams(island).forEach { p.addRect($0) } }
                    .fill(Color.black)
                    .allowsHitTesting(false)
            }
        }
    }

    private var island: TimerLightMotion.Island { Self.island(shape) }

    /// The outline as the lights round it are worked out from.
    static func island(_ shape: IslandShape) -> TimerLightMotion.Island {
        let edge: TimerLightMotion.Edge = shape.square.flatMap { .init(rawValue: $0.rawValue) } ?? .none
        // As far off its bezel as the outline is drawn (`IslandShape.path`).
        let lift = IslandMotion.smooth(0, IslandPlacement.loose, abs(shape.gap))
        return TimerLightMotion.Island(width: shape.width, height: shape.height, corner: shape.cornerRadius,
                                       edge: edge, shoulder: shape.shoulder, lift: lift)
    }
}

private struct TimerLightCanvas: View {
    let island: TimerLightMotion.Island
    let look: TimerLightMotion.Look
    let now: Double
    let party: (from: Double, until: Double)?
    let still: Bool

    var body: some View {
        let line = TimerLightMotion.outline(island)
        let area = Self.area(line)
        Canvas { context, _ in
            var context = context
            context.translateBy(x: -area.minX, y: -area.minY)
            paint(context, line)
        }
        .frame(width: area.width, height: area.height)
        .offset(x: area.minX, y: area.minY)
    }

    /// Big enough for the glow, in steps: a canvas the size of the outline
    /// would be made again at every frame of an opening.
    private static func area(_ line: [TimerLightMotion.Point]) -> CGRect {
        let bleed = TimerLightMotion.bleed
        let xs = line.map(\.x), ys = line.map(\.y)
        let x0 = ((xs.min() ?? 0) - bleed).rounded(.down), y0 = ((ys.min() ?? 0) - bleed).rounded(.down)
        let w = (xs.max() ?? 0) + bleed - x0, h = (ys.max() ?? 0) + bleed - y0
        return CGRect(x: x0, y: y0, width: (w / 64).rounded(.up) * 64, height: (h / 64).rounded(.up) * 64)
    }

    private func paint(_ context: GraphicsContext, _ line: [TimerLightMotion.Point]) {
        let whole = Self.path(line)
        if look.gauge > 0.002 {
            group(context, look.gauge) { layer in
                let lit = Self.path(TimerLightMotion.lit(line, share: look.share))
                let glow = GraphicsContext.Shading.color(Color(look.glow))
                stroke(layer, whole, TimerLightMotion.track, glow)
                guard !lit.isEmpty else { return }
                let last = TimerLightMotion.gauge.count - 1
                for (n, s) in TimerLightMotion.gauge.enumerated() {
                    stroke(layer, lit, s, n == last ? .color(Color(look.core)) : glow)
                }
            }
        }
        solid(context, whole, look.amber, TimerLightMotion.amber)
        solid(context, whole, look.green, TimerLightMotion.green)
        if look.party > 0.002 {
            group(context, look.party) { layer in
                for (n, s) in TimerLightMotion.solid.enumerated() {
                    let line: Double = 0.45 + 0.55 * TimerLightMotion.white(look.party)
                    stroke(layer, whole, s, colours(lighter: n == 4 ? line : n == 3 ? 0.45 : 0))
                }
            }
        }
        if let party, !still { sparks(context, line, party) }
    }

    private func solid(_ context: GraphicsContext, _ whole: Path, _ lit: Double, _ palette: [TimerLightMotion.RGB]) {
        guard lit > 0.002 else { return }
        group(context, lit) { layer in
            let line = TimerLightMotion.mix(palette[2], palette[3], TimerLightMotion.white(lit))
            let colours = [palette[0], palette[1], palette[1], palette[2], line]
            for (s, colour) in zip(TimerLightMotion.solid, colours) { stroke(layer, whole, s, .color(Color(colour))) }
        }
    }

    /// Several strokes as lit as one.
    private func group(_ context: GraphicsContext, _ opacity: Double, _ draw: (GraphicsContext) -> Void) {
        var context = context
        context.opacity = opacity
        if opacity > 0.998 { draw(context) } else { context.drawLayer { draw($0) } }
    }

    private func stroke(_ context: GraphicsContext, _ path: Path, _ s: TimerLightMotion.Stroke,
                        _ shading: GraphicsContext.Shading) {
        var context = context
        context.opacity *= s.opacity
        context.addFilter(.blur(radius: s.blur))
        context.stroke(path, with: shading, style: StrokeStyle(lineWidth: s.width, lineCap: .round, lineJoin: .round))
    }

    /// Every colour, going round.
    private func colours(lighter: Double) -> GraphicsContext.Shading {
        let all = TimerLightMotion.party.map { TimerLightMotion.lighter($0, lighter) }
        let count = Double(all.count)
        let stops = (all + [all[0]]).enumerated().map { Gradient.Stop(color: Color($1), location: Double($0) / count) }
        let turns: Double = now / TimerLightMotion.partyTurn
        let x: Double = still ? 0 : (turns - turns.rounded(.down)) * TimerLightMotion.partySpan
        return .linearGradient(Gradient(stops: stops), startPoint: CGPoint(x: x, y: 0),
                               endPoint: CGPoint(x: x + TimerLightMotion.partySpan, y: 0), options: .repeat)
    }

    private func sparks(_ context: GraphicsContext, _ line: [TimerLightMotion.Point],
                        _ party: (from: Double, until: Double)) {
        var context = context
        context.blendMode = .plusLighter
        for s in TimerLightMotion.sparks(line, now - party.from, stop: party.until - party.from) {
            var streak = Path()
            streak.move(to: CGPoint(x: s.tailX, y: s.tailY))
            streak.addLine(to: CGPoint(x: s.x, y: s.y))
            context.stroke(streak, with: .color(Color(TimerLightMotion.party[s.colour]).opacity(s.opacity)),
                           style: StrokeStyle(lineWidth: s.size * 2, lineCap: .round))
        }
    }

    private static func path(_ line: [TimerLightMotion.Point]) -> Path {
        var p = Path()
        p.addLines(line.map { CGPoint(x: $0.x, y: $0.y) })
        return p
    }
}

// MARK: - The ring

/// The same light as a ring: around the pause button, and in the closed bar.
struct TimerRing: View {
    let radius: CGFloat
    let line: CGFloat
    /// Behind another card, or closed: it keeps still and costs nothing.
    var live = true
    @ObservedObject private var light = TimerLight.shared

    var body: some View {
        ZStack {
            Circle().stroke(lineWidth: line).opacity(0.28)
            if live {
                TimelineView(light.schedule) { _ in arc(light.look(TimerLight.now).share) }
            } else {
                arc(light.look(TimerLight.now).share)
            }
        }
        .frame(width: radius * 2, height: radius * 2)
        .accessibilityHidden(true)
    }

    private func arc(_ share: Double) -> some View {
        Circle()
            .trim(from: 0, to: share)
            .stroke(style: StrokeStyle(lineWidth: line, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .opacity(share < 0.002 ? 0 : 1)
    }
}
