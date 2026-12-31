import SwiftUI

// The snow on the island's floor, drawn.
//
// `IslandSnow` is the arithmetic; this is the three things around it: where the
// pointer is, a ticker that runs only while something is moving, and a canvas.
//
// A detail, and it has to stay one. It sits under everything the island shows,
// takes no clicks, keeps inside the 10 pt every view leaves above the floor,
// and gets out of the way of the auto-close hairline, which is drawn on the
// same edge.

/// What the snow needs to know from the rest of the island.
///
/// The controller already reads the pointer sixty times a second to decide
/// when the panel takes the mouse, and the hairline already works out ten
/// times a second whether it is showing. Both hand the answer here rather than
/// the snow asking again — and only a *change* is published, so a pointer
/// crossing the island costs the views nothing until it reaches the snow.
@MainActor
final class IslandSnowInput: ObservableObject {
    static let shared = IslandSnowInput()

    /// The pointer, from the island's left edge and above its floor.
    private(set) var x: CGFloat = 0
    private(set) var above: CGFloat = 0
    /// The pointer is in the snow, or close enough that it is about to be.
    @Published private(set) var near = false
    /// The auto-close hairline is on screen.
    @Published private(set) var counting = false

    /// How far the snow's floor is above the island's own bottom edge: a
    /// docked tab's is above its shoulder. Zero for a bar or a card.
    private(set) var floor: CGFloat = 0
    private(set) var width: CGFloat = 0

    func track(x: CGFloat, above: CGFloat, width: CGFloat, height: CGFloat) {
        let above = above - floor
        self.x = x
        self.above = above
        self.width = width
        let now = above >= -2 && above <= CGFloat(IslandSnow.touch) + 4 && x >= -4 && x <= width + 4
        if now != near { near = now }
    }

    func setFloor(_ height: CGFloat) { floor = height }

    func pointerLeft() { if near { near = false } }

    func setCounting(_ on: Bool) { if on != counting { counting = on } }

    /// Nil unless the pointer is where the snow can feel it.
    var pointer: (x: Double, above: Double)? {
        near ? (x: Double(x), above: Double(above)) : nil
    }
}

/// Steps the snow, and only while there is something to step.
///
/// Sixty times a second while the pointer is in it or anything is still
/// moving; twice a second while the island is open and the bank is getting
/// deeper; not at all the rest of the time. A resting bar with settled snow
/// on it has no timer.
@MainActor
final class IslandSnowDriver: ObservableObject {
    /// The one under the island itself, for its twin mid-carry.
    static weak var onIsland: IslandSnowDriver?

    private(set) var snow = IslandSnow()

    var width: Double = 0
    var expanded = false
    /// How far left of the island's edge the layer starts — an ear, when
    /// the floor runs out onto the ears. The pointer is told from the
    /// island's edge, so it is moved over by as much.
    var reach: Double = 0

    private var timer: Timer?
    private var interval: TimeInterval = 0
    private var last: Date?

    /// Something changed — the pointer arrived, the island opened or closed.
    func wake() { schedule(every: 1.0 / 60.0) }

    func stop() {
        timer?.invalidate()
        timer = nil
        interval = 0
        last = nil
    }

    private func schedule(every seconds: TimeInterval) {
        guard seconds != interval || timer == nil else { return }
        timer?.invalidate()
        interval = seconds
        let timer = Timer(timeInterval: seconds, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        guard timer != nil else { return }
        let now = Date()
        // A long gap is the ticker having been stopped, not a long frame.
        let elapsed = last.map { now.timeIntervalSince($0) } ?? interval
        let dt = elapsed > 1 || elapsed <= 0 ? 1.0 / 60.0 : elapsed
        last = now

        let input = IslandSnowInput.shared
        snow.step(dt: dt, width: width, expanded: expanded,
                  pointer: input.pointer.map { (x: $0.x + reach, above: $0.above) })
        objectWillChange.send()

        if input.near || !snow.isSettled {
            schedule(every: 1.0 / 60.0)
        } else if expanded && snow.isGrowing {
            schedule(every: 0.5)
        } else {
            stop()
        }
    }
}

/// The layer `IslandContainer` puts just above the island's black.
struct IslandSnowLayer: View {
    @ObservedObject var state: AppState
    let width: CGFloat
    /// How far left of the island's edge the layer starts: an ear, against
    /// the bottom bezel, where the floor runs out onto the ears.
    var reach: CGFloat = 0
    /// The island is a resting docked tab, whose snow is at its foot
    /// (`IslandSnowFootLayer`): this one steps aside until it opens.
    var foot = false
    /// Drawn again on the carry's still windows (`IslandCarryTwin`): the same
    /// snow, which the island's own layer goes on stepping.
    let twin: Bool

    @ObservedObject private var input = IslandSnowInput.shared
    @StateObject private var driver: IslandSnowDriver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var inSeason = IslandSnowLayer.seasonOpen()

    init(state: AppState, width: CGFloat, reach: CGFloat = 0, foot: Bool = false, twin: Bool = false) {
        self.state = state
        self.width = width
        self.reach = reach
        self.foot = foot
        self.twin = twin
        _driver = StateObject(wrappedValue: twin ? IslandSnowDriver.onIsland ?? IslandSnowDriver() : IslandSnowDriver())
    }

    /// The snow keeps the season the Christmas wardrobe does. Always in a
    /// debug build, so it can be worked on in July.
    static func seasonOpen() -> Bool {
        #if DEBUG
        return true
        #else
        return MochiFestive.isInSeason(Date())
        #endif
    }

    private var showing: Bool { state.islandSnow && inSeason && state.mode != .hidden }

    var body: some View {
        Group {
            if showing {
                // Reduce Motion: the bank as it drifted, and nothing else. No
                // growing, no ploughing, no flakes — and no ticker.
                IslandSnowCanvas(width: width, snow: reduceMotion ? IslandSnow() : driver.snow)
                    .pastFloor()
                    .opacity(input.counting || foot ? 0 : 1)
                    .animation(.easeInOut(duration: 0.25), value: input.counting)
                    // Put down as a tab, it lies there until the tab's own
                    // snow has gathered over it.
                    .animation(.easeInOut(duration: 0.2)
                        .delay(foot && !state.foldingCard ? 0.15 : 0), value: foot)
                    .transition(.opacity)
            }
        }
        .frame(width: width, height: IslandSnowCanvas.band, alignment: .bottomLeading)
        .animation(.easeInOut(duration: 0.2), value: showing)
        .onAppear { sync() }
        .onChange(of: state.mode) { _, _ in
            inSeason = IslandSnowLayer.seasonOpen()
            sync()
        }
        .onChange(of: state.islandSnow) { _, _ in sync() }
        .onChange(of: input.near) { _, _ in sync() }
        .onChange(of: reduceMotion) { _, _ in sync() }
        .onChange(of: width) { _, _ in sync() }
        .onChange(of: reach) { _, _ in if !twin { driver.reach = Double(reach) } }
        .onChange(of: foot) { _, _ in sync() }
    }

    /// Tell the ticker what the island is doing, and start it or stop it.
    private func sync() {
        guard !twin else { return }
        IslandSnowDriver.onIsland = driver
        driver.width = Double(width)
        driver.reach = Double(reach)
        input.setFloor(foot ? IslandTabLayout.earRadius : 0)
        driver.expanded = state.mode == .expanded
        if showing && !foot && !reduceMotion { driver.wake() } else { driver.stop() }
    }
}

/// Snow coming down across the whole island.
///
/// The one part of this that is drawn *over* what the island shows, and it is
/// made so that it cannot get in the way: no flake is as much as half
/// opaque, none is wider than 3.4 pt, and the layer is blended as `screen`, which
/// can only lighten. White text under a flake is exactly as white as it was;
/// what the eye gets is snow falling behind the words.
///
/// Thirty frames a second while the island is on screen, and unmounted — no
/// ticker at all — when it is hidden, out of season, switched off or the
/// system asks for less motion.
struct IslandSnowfallLayer: View {
    @ObservedObject var state: AppState
    let width: CGFloat
    let height: CGFloat
    /// A resting docked tab has its own snow blowing in, and one is enough.
    var foot = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showing: Bool {
        state.islandSnow && state.mode != .hidden && !foot && !reduceMotion && IslandSnowLayer.seasonOpen()
    }

    var body: some View {
        Group {
            if showing {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    let time = timeline.date.timeIntervalSinceReferenceDate
                    Canvas { context, size in
                        IslandSnowfallLayer.draw(&context, size: size, time: time)
                    }
                }
                .blendMode(.screen)
                .transition(.opacity)
            }
        }
        .frame(width: width, height: height)
        .animation(.easeInOut(duration: 0.3), value: showing)
    }

    /// Every flake that is over the island right now.
    static func draw(_ context: inout GraphicsContext, size: CGSize, time: Double) {
        let mid = Double(size.width) / 2
        let height = Double(size.height)
        // The field repeats down the island, for one taller than a period.
        let repeats = Int((height / IslandSnow.fallPeriod).rounded(.up))
        for i in 0..<IslandSnow.fallCount {
            let flake = IslandSnow.falling(i, time: time)
            guard abs(flake.x) <= mid + 2 else { continue }
            for k in 0..<max(1, repeats) {
                let y = flake.y + Double(k) * IslandSnow.fallPeriod
                let visible = IslandSnow.fallVisibility(y: y, height: height)
                guard visible > 0 else { continue }
                let r = flake.radius
                let dot = Path(ellipseIn: CGRect(x: mid + flake.x - r, y: y - r,
                                                 width: r * 2, height: r * 2))
                context.fill(dot, with: .color(.white.opacity(flake.alpha * visible)))
            }
        }
    }
}

/// Lets the bank down onto the island's floor, `y` under its top.
///
/// An effect and not a frame or an `.offset`: picked up out of an open card,
/// the island is still settling from one spring when it morphs on another, and
/// those two then ran some frames behind the outline. The bank hung in the air
/// with a black strip under it. This is worked out with the outline, on the
/// same frame, and the snow is moved as one: told of the move themselves, the
/// bank and what is under it went there at the pace they were fading in.
struct IslandSnowFloor: ViewModifier, Animatable {
    var y: CGFloat

    nonisolated var animatableData: CGFloat {
        get { y }
        set { y = newValue }
    }

    func body(content: Content) -> some View {
        content.transaction({ $0.animation = nil }) {
            $0.geometryGroup().offset(y: y - IslandSnowCanvas.band)
        }
    }
}

/// The bank and the flakes, in a strip along the floor.
///
/// A `Shape`, like the island it lies in, and animatable in width for the same
/// reason: the snow springs open with the island instead of jumping to where
/// the island is going.
struct IslandSnowCanvas: View {
    var width: CGFloat
    let snow: IslandSnow

    /// Tall enough for the highest heap and the highest flake above it.
    static let band: CGFloat = 28

    var body: some View {
        IslandSnowShape(width: width, snow: snow)
            .fill(LinearGradient(
                stops: [
                    .init(color: Color(hex: "#FFFFFF"),
                          location: 1 - CGFloat(IslandSnow.capHeight) / IslandSnowCanvas.band),
                    .init(color: Color(hex: "#D3E2F2"), location: 1),
                ],
                startPoint: .top, endPoint: .bottom))
            .frame(width: max(0, width), height: IslandSnowCanvas.band)
    }

    /// The bank, and on down past the floor: a card against a side has a lower
    /// ear, and the snow lies in it too. What cuts the snow to the outline leaves
    /// this only there. As wide as any card, so that it has no size to spring.
    func pastFloor() -> some View {
        overlay(alignment: .bottom) {
            Rectangle().fill(Color(hex: "#D3E2F2"))
                .frame(width: IslandWindowController.panelWidth * 2, height: IslandSnowCanvas.band)
                .offset(y: IslandSnowCanvas.band)
        }
    }
}

private struct IslandSnowShape: Shape {
    var width: CGFloat
    let snow: IslandSnow

    var animatableData: CGFloat {
        get { width }
        set { width = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let floor = Double(rect.maxY)
        let mid = Double(width) / 2
        let columns = IslandSnow.visible(width: Double(width))
        func x(_ i: Int) -> Double { mid + Double(i - IslandSnow.columns / 2) * IslandSnow.pitch }

        var path = Path()
        path.move(to: CGPoint(x: x(columns.lowerBound), y: floor))
        for i in columns {
            path.addLine(to: CGPoint(x: x(i), y: floor - snow.height(i)))
        }
        path.addLine(to: CGPoint(x: x(columns.upperBound), y: floor))
        path.closeSubpath()

        // A flake fades by getting smaller: one fill, one colour.
        for flake in snow.flakes {
            let r = flake.size * min(1, flake.life / 0.25)
            path.addEllipse(in: CGRect(x: mid + flake.x - r, y: floor - flake.y - r,
                                       width: r * 2, height: r * 2))
        }
        return path
    }
}

// MARK: - The foot of a docked tab

/// The one snow every docked tab shows, the live island's and its copies on
/// the other displays: the pointer takes the live island from one to another,
/// and the snow must not start again each time it does.
@MainActor
final class IslandSnowFootField {
    static let shared = IslandSnowFootField()

    private(set) var foot = IslandSnowFootField.make(height: IslandTabLayout.height(slots: IslandTabLayout.defaultSlots))
    private var last: Date?

    private static func make(height: CGFloat) -> IslandSnowFoot {
        IslandSnowFoot(width: Double(IslandTabLayout.width), height: Double(height),
                       ear: Double(IslandTabLayout.earRadius), corner: Double(IslandTabLayout.cornerRadius))
    }

    static func still(height: CGFloat) -> IslandSnowFoot {
        .still(width: Double(IslandTabLayout.width), height: Double(height),
               ear: Double(IslandTabLayout.earRadius), corner: Double(IslandTabLayout.cornerRadius))
    }

    /// The snow at `date`. Asked by every tab on screen, so each asks only for
    /// what has gone by since the last one did.
    func at(_ date: Date, height: CGFloat, mirrored: Bool) -> IslandSnowFoot {
        foot.resize(height: Double(height))
        let gone = last.map { date.timeIntervalSince($0) } ?? 0
        guard gone > 0 || last == nil else { return foot }
        last = date
        let input = IslandSnowInput.shared
        // Only a pointer on a resting tab: over a card or a bar it is
        // somewhere else entirely.
        let pointer = input.floor > 0 ? input.pointer : nil
        // A long gap is the tab having been away, not a long frame.
        foot.step(dt: min(gone, 0.05), pointer: pointer.map {
            (x: mirrored ? Double(input.width) - $0.x : $0.x, above: $0.above)
        })
        return foot
    }
}

/// Snow blowing into a resting docked tab and gathering at its foot.
///
/// As big as the tab at rest and drawn as though it hung on the left bezel;
/// whoever places it keeps it on the island's bottom corner there and clips it
/// to the outline. Thirty frames a second, sixty while the pointer is in it,
/// and unmounted when the tab is hidden, open, or the snow is off.
struct IslandSnowFootLayer: View {
    @ObservedObject var state: AppState
    /// The tab hangs on the right bezel: the same snow, the other way round.
    var mirrored = false
    var shown = true

    @ObservedObject private var input = IslandSnowInput.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var height: CGFloat { IslandTabLayout.height(slots: state.tabSlots.count) }
    private var showing: Bool {
        shown && state.islandSnow && state.mode != .hidden && IslandSnowLayer.seasonOpen()
    }

    var body: some View {
        Group {
            if showing {
                Group {
                    if reduceMotion {
                        IslandSnowFootCanvas(foot: IslandSnowFootField.still(height: height), time: nil)
                    } else {
                        TimelineView(.animation(minimumInterval: input.near ? 1.0 / 60.0 : 1.0 / 30.0)) { timeline in
                            IslandSnowFootCanvas(
                                foot: IslandSnowFootField.shared.at(timeline.date, height: height, mirrored: mirrored),
                                time: timeline.date.timeIntervalSinceReferenceDate)
                        }
                    }
                }
                // Folding, the card is still far wider than the foot when the
                // mode changes: the foot waits for the outline to reach it. Put
                // down from a hand, it is a tab already.
                .transition(.asymmetric(
                    insertion: .opacity.animation(state.foldingCard
                        ? .easeOut(duration: 0.28).delay(0.2) : .easeOut(duration: 0.2).delay(0.1)),
                    removal: .opacity.animation(.easeOut(duration: 0.12))))
            }
        }
        .frame(width: IslandTabLayout.width, height: height)
        .scaleEffect(x: mirrored ? -1 : 1, y: 1)
        .animation(.easeOut(duration: 0.28), value: showing)
    }
}

/// One frame of it.
private struct IslandSnowFootCanvas: View {
    let foot: IslandSnowFoot
    /// Nil when nothing may move, the glints included.
    let time: Double?

    /// Where the bank catches the light, how fast, and out of step.
    private static let glints: [(x: Double, speed: Double, phase: Double)] =
        [(9, 1.7, 0), (22, 2.3, 2.1), (35, 1.3, 4.0), (47, 2.0, 1.2)]

    var body: some View {
        Canvas { context, _ in draw(&context) }
    }

    private func draw(_ context: inout GraphicsContext) {
        let sprites = IslandSnowSprites.all.map { context.resolve($0) }
        func flake(_ x: Double, _ y: Double, _ radius: Double, _ turn: Double, _ kind: Int, _ alpha: Double) {
            guard alpha > 0.01, sprites.indices.contains(kind) else { return }
            var c = context
            c.opacity = alpha
            c.translateBy(x: x, y: y)
            c.rotate(by: .radians(turn))
            let d = radius * 1.55
            c.draw(sprites[kind], in: CGRect(x: -d, y: -d, width: 2 * d, height: 2 * d))
        }

        for f in foot.falling where f.x > -4 && f.y > -4 {
            flake(f.x, f.y, f.radius, f.turn, f.kind, foot.alpha(f))
        }

        // The bank, down past the shoulder: the outline cuts it, so it fills
        // the corner against the bezel.
        let width = foot.width, bottom = foot.height + 24
        var crest = Path(), under = Path()
        crest.move(to: CGPoint(x: -2, y: foot.surface(0)))
        for x in stride(from: 0, through: width, by: 1) {
            let y = foot.surface(x)
            crest.addLine(to: CGPoint(x: x, y: y))
            let below = CGPoint(x: x, y: y + 2.2)
            if x == 0 { under.move(to: below) } else { under.addLine(to: below) }
        }
        var bank = crest
        bank.addLine(to: CGPoint(x: width + 2, y: foot.surface(width)))
        bank.addLine(to: CGPoint(x: width + 2, y: bottom))
        bank.addLine(to: CGPoint(x: -2, y: bottom))
        bank.closeSubpath()
        context.fill(bank, with: .linearGradient(
            Gradient(colors: [Color(hex: "#FFFFFF"), Color(hex: "#CFDCEC")]),
            startPoint: CGPoint(x: 0, y: foot.floor - 10), endPoint: CGPoint(x: 0, y: foot.height)))
        // A cool shade just under the crest, so it reads as a soft heap.
        var inside = context
        inside.clip(to: bank)
        inside.stroke(under, with: .color(Color(red: 160 / 255, green: 185 / 255, blue: 215 / 255).opacity(0.35)),
                      lineWidth: 1.6)

        for q in foot.resting {
            flake(q.x, foot.bed(at: q.x) - q.radius * 0.3 * q.left, q.radius, q.turn, q.kind,
                  IslandSnowFoot.smooth(0, 1, q.left))
        }

        if let time {
            for glint in Self.glints {
                let a = pow(max(0, sin(time * glint.speed + glint.phase)), 6) * foot.grown
                guard a >= 0.02 else { continue }
                let x = glint.x, y = foot.surface(x) + 0.8
                var star = Path()
                star.addLines([(0, -2.2), (0.5, -0.5), (2.2, 0), (0.5, 0.5), (0, 2.2), (-0.5, 0.5), (-2.2, 0), (-0.5, -0.5)]
                    .map { CGPoint(x: x + $0.0, y: y + $0.1) })
                star.closeSubpath()
                context.fill(star, with: .color(.white.opacity(a)))
            }
        }

        // What the pointer kicks up.
        for f in foot.bank.flakes {
            flake(f.x + width / 2, foot.floor - f.y, f.size * min(1, f.life / 0.25), 0, 0, 1)
        }
    }
}

/// Soft flakes rather than discs: two plain puffs and four little clumps, each
/// with a feathered edge. Drawn once.
private enum IslandSnowSprites {
    static let all: [Image] = (0..<IslandSnowFoot.kinds).compactMap { (kind: Int) -> Image? in
        // Small: a flake is ten pixels at the most, and a big picture shrunk
        // to that would shimmer as it turns.
        let side = 24, scale = Double(side) / 64
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        c.scaleBy(x: scale, y: scale)
        var puffs: [(x: Double, y: Double, r: Double, a: Double)] = []
        if kind < 2 {
            puffs = [(32, 32, 27, 1)]
        } else {
            puffs = [(32, 32, 23, 0.9)]
            for i in 0..<6 {
                let angle = Double(kind) + Double(i) * 1.05, out = Double(9 + (i * 5 + kind * 3) % 5)
                puffs.append((32 + out * cos(angle), 32 + out * sin(angle), Double(11 + (i * 3 + kind) % 5), 0.5))
            }
        }
        for p in puffs {
            // Typed step by step: in one expression, Xcode 26.6 refuses it.
            let alphas: [Double] = [p.a, p.a * 0.8, 0]
            let colors: [CGColor] = alphas.map { (alpha: Double) -> CGColor in
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: CGFloat(alpha))
            }
            guard let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 0.45, 1]) else { continue }
            let centre = CGPoint(x: p.x, y: p.y)
            c.drawRadialGradient(g, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: p.r, options: [])
        }
        return c.makeImage().map { Image(decorative: $0, scale: 1) }
    }
}
