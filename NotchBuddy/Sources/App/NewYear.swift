import AppKit
import Combine
import SwiftUI
import notify

/// The turn of the year on the island: ten numbers, the wish, what the person
/// did with Notchy, and fireworks around it.
///
/// One timer, set for ten seconds before the turn, and nothing at all once both
/// turns are behind (`NewYearRules.windows`). What is drawn is worked out from
/// the time alone, so between the two there is nothing to keep up to date.
@MainActor
final class NewYear: ObservableObject {
    static let shared = NewYear()

    /// The showing on now, or the last one while its card is still open.
    @Published private(set) var show: NewYearRules.Show?
    /// Something of it is moving. False, nothing is drawn again.
    @Published private(set) var isMoving = false

    /// Where the island was when it began. It is not carried while it is on.
    struct Stage: Equatable {
        /// The display, as AppKit places it.
        var screen: CGRect
        /// The island's window on it, from its top left.
        var window: CGRect
        var placement: IslandPlacement

        /// An open or closed island of this size, on the display.
        func island(_ size: CGSize) -> CGRect {
            let o = placement.origin(w: size.width, h: size.height)
            return CGRect(origin: CGPoint(x: window.minX + o.x, y: window.minY + o.y), size: size)
        }
        func card(_ height: Double = NewYearRules.closed) -> CGRect {
            island(CGSize(width: NewYearRules.width, height: height))
        }
        var edge: NewYearRules.Edge? { placement.squareEdge.flatMap { .init(rawValue: $0.rawValue) } }
        /// The part of the display the overlay draws on.
        func cut(_ show: NewYearRules.Show) -> CGRect {
            NewYearRules.cut(display: screen.size, card: card(show.recap ? NewYearRules.grown : NewYearRules.closed), edge: edge)
        }
        func sparks(_ show: NewYearRules.Show, seed: Int) -> [NewYearRules.Spark] {
            NewYearRules.sparks(display: screen.size, edge: edge, corner: IslandConst.expandedCorner,
                                until: show.end - show.turn - NewYearRules.hush, seed: seed) {
                card(NewYearRules.height(show, show.turn + $0, still: false))
            }
        }

        /// The line of light round an island of this size, on the display and
        /// past both its ends.
        func line(_ island: CGRect, corner: Double, shoulder: Double = 0, glow: Bool) -> NewYearRules.Line {
            guard let edge else {
                return NewYearRules.ring(width: island.width, height: island.height, corner: corner)
                    .placed(island.minX, island.minY)
            }
            let side = edge == .left || edge == .right, past = NewYearRules.depth
            let mid = side ? island.midY : island.midX, long = side ? screen.height : screen.width
            return NewYearRules.line(width: island.width, height: island.height, corner: corner, edge: edge,
                                     shoulder: shoulder, glow: glow, before: mid + past, after: long - mid + past)
                .placed(island.minX, island.minY)
        }
        /// How far along `line` the light is.
        func reach(_ share: Double, _ line: NewYearRules.Line, card: NewYearRules.Line) -> Double {
            let at = self.card(), side = edge == .left || edge == .right
            let mid = side ? at.midY : at.midX, long = side ? screen.height : screen.width
            return NewYearRules.reach(share, line, card: card, far: max(mid, long - mid))
        }
    }
    private(set) var stage: Stage?
    private(set) var sparks: [NewYearRules.Spark] = []
    /// What it tells of the person, and since when.
    private(set) var recap: (tiles: [RecapRules.Tile], since: Date) = ([], Date())

    static var now: Double { Date().timeIntervalSinceReferenceDate }
    static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// What the card grows on for the recap (`NewYearRules.height`).
    static var growing: Animation? {
        still ? nil : .spring(response: NewYearRules.growResponse, dampingFraction: 1)
    }

    private var moment: NewYearRules.Moment?
    private var timer: Timer?
    private var watches: Set<AnyCancellable> = []
    private let overlay = NewYearOverlay()
    /// Nothing is said before this: the app or the Mac has only just started.
    private var settled = Date.distantPast
    /// A made-up turn, for looking at it on any day. Shown however often.
    private var made: NewYearRules.Window?
    private var seenNow: Set<NewYearRules.Moment> = []
    /// Played for a look (`rehearse`): nothing is written down as seen.
    private var rehearsing = false

    private init() {}

    // MARK: When

    func start() {
        guard settled == .distantPast else { return }
        settled = Date().addingTimeInterval(NewYearRules.settle)
        #if DEBUG
        listen()
        // `NOTCHY_NEW_YEAR_IN=<seconds>` turns the year that long after the
        // launch, whatever the date and whatever has been seen. Below zero it
        // is already behind.
        if let away = ProcessInfo.processInfo.environment["NOTCHY_NEW_YEAR_IN"].flatMap(Double.init) {
            let at = Date().addingTimeInterval(away)
            made = .init(moment: .together, at: at, until: at.addingTimeInterval(3600))
        }
        #endif
        guard NewYearRules.plan(Date(), windows, seen: seen) != .nothing else { return }
        watch()
        look()
    }

    private func watch() {
        guard watches.isEmpty else { return }
        AppState.shared.$newYearShow.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.look() }
        }.store(in: &watches)
        AppState.shared.$mode.map { _ in () }.merge(with: AppState.shared.$view.map { _ in () },
                                                    AppState.shared.$islandSpot.map { _ in () })
            .sink { [weak self] _ in
                guard self?.show != nil else { return }
                DispatchQueue.main.async { self?.check() }
            }.store(in: &watches)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.didWakeNotification)
            .merge(with: workspace.publisher(for: NSWorkspace.screensDidWakeNotification))
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.settled = max(self.settled, Date().addingTimeInterval(4))
                    self.look()
                }
            }.store(in: &watches)
        NotificationCenter.default.publisher(for: .NSSystemClockDidChange)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                MainActor.assumeIsolated { self?.look() }
            }.store(in: &watches)
    }

    private var windows: [NewYearRules.Window] { made.map { [$0] } ?? NewYearRules.windows() }
    private var seen: Set<NewYearRules.Moment> {
        guard made == nil else { return seenNow }
        return Set(NewYearRules.Moment.allCases.filter { UserDefaults.standard.bool(forKey: $0.key) })
    }

    private func mark(_ moment: NewYearRules.Moment) {
        if rehearsing { return }
        if made == nil { UserDefaults.standard.set(true, forKey: moment.key) } else { seenNow.insert(moment) }
    }

    /// Looks at the clock, and does what it is time for or sets the timer.
    private func look() {
        // While one is on, the timer is its own.
        guard show == nil || !isMoving else { return }
        timer?.invalidate()
        timer = nil
        guard AppState.shared.newYearShow else { return }
        let now = Date()
        switch NewYearRules.plan(now, windows, seen: seen) {
        case .nothing: break
        case .wait(let until): arm(until)
        case .count(let moment, let turn):
            if !open(moment, turn: turn.timeIntervalSinceReferenceDate) { arm(now.addingTimeInterval(0.5)) }
        case .greet(let moment):
            guard now >= settled else { return arm(settled) }
            if !open(moment, turn: nil) { arm(now.addingTimeInterval(NewYearRules.retry)) }
        }
    }

    private func arm(_ date: Date) {
        timer?.invalidate()
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        timer.tolerance = 0
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Nobody is there to see it: the display sleeps, or the Mac is locked.
    private static var isAway: Bool {
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { return true }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    // MARK: On

    /// Puts the card up, `turn` nil for a year that has already turned. False
    /// when the island has something better to do.
    private func open(_ moment: NewYearRules.Moment, turn: Double?) -> Bool {
        guard let app = AppDelegate.shared, app.islandIsRunning, let controller = app.islandController,
              !Self.isAway, let stage = controller.newYearStage,
              NewYearRules.mayOpen(controller.newYearIsland, counting: turn != nil) else { return false }
        let now = Self.now
        self.stage = stage
        self.moment = moment
        let count = told()
        recap = (RecapRules.tiles(count), count.since ?? Date())
        let new = NewYearRules.Show(opened: now, turn: turn ?? now + NewYearRules.opening, recap: !recap.tiles.isEmpty)
        sparks = Self.still ? [] : stage.sparks(new, seed: Int(new.turn))
        show = new
        AppState.shared.newYearGrowth = 0
        isMoving = true
        controller.notify(.newYear)
        guard isUp else {
            show = nil
            isMoving = false
            return false
        }
        overlay.open(stage, new)
        next()
        return true
    }

    /// The person's own numbers, as they are when the card opens.
    private func told() -> RecapRules.Count {
        let count = Recap.shared.read()
        #if DEBUG
        if rehearsing, RecapRules.tiles(count).isEmpty { return .init(replies: 128, open: 214 * 3600, since: count.since) }
        #endif
        return count
    }

    private var isUp: Bool { AppState.shared.mode == .expanded && AppState.shared.view == .newYear }

    /// Seconds the card still has.
    var left: Double { show.map { $0.end - Self.now } ?? 0 }
    /// The card is not folded by a pointer that leaves before the end.
    var holdsCard: Bool { isMoving && show?.cut == nil && left > 0 }

    /// The card went away, or the island was picked up.
    private func check() {
        // Over, and somebody was still on the card: it is its first size again
        // the next time.
        if !isMoving, !isUp { AppState.shared.newYearGrowth = 0 }
        guard isMoving, var show, show.cut == nil, let moment else { return }
        let now = Self.now, picked = AppState.shared.islandPlacement.isCarried
        guard !isUp || picked, now < show.end - 0.2 else { return }
        show.cut = now
        self.show = show
        // Closed by hand, that was the answer. Taken by another card before
        // the turn, the wish is still to come.
        if picked || AppState.shared.mode != .expanded { mark(moment) }
        next()
    }

    /// To the turn, to where the card grows, then to the end.
    private func next() {
        guard let show else { return }
        let now = Self.now
        if show.cut == nil, let moment, now >= show.turn { mark(moment) }
        if show.cut == nil, show.recap, now >= show.grow, isUp {
            AppState.shared.newYearGrowth = NewYearRules.grown - NewYearRules.closed
        }
        guard now < show.gone else { return finish() }
        let stops = show.cut == nil ? [show.turn, show.grow, show.gone] : [show.gone]
        let until = stops.first { $0 > now } ?? show.gone
        timer?.invalidate()
        let timer = Timer(fire: Date(timeIntervalSinceReferenceDate: until + 0.004), interval: 0, repeats: false) {
            [weak self] _ in MainActor.assumeIsolated { self?.next() }
        }
        timer.tolerance = 0
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func finish() {
        isMoving = false
        rehearsing = false
        overlay.close()
        sparks = []
        if !isUp {
            show = nil
            AppState.shared.newYearGrowth = 0
        }
        look()
    }

    #if DEBUG
    /// A showing that nothing drives, for drawing one instant of it offscreen.
    func pose(_ show: NewYearRules.Show, _ stage: Stage, _ tiles: [RecapRules.Tile] = [], since: Date = Date()) {
        self.stage = stage
        self.show = show
        recap = (tiles, since)
        sparks = stage.sparks(show, seed: 7)
        isMoving = true
    }

    /// The whole of it now, from ten, on any day and whatever the switch says:
    /// the button beside that switch, and for a script
    ///
    ///     notifyutil -p fr.louisraille.NotchBuddy.rehearse.new-year
    ///
    /// The numbers told are 128 and 214 hours until there are real ones.
    func rehearse() {
        guard !isMoving else { return }
        watch()
        rehearsing = true
        if !open(.together, turn: Self.now + NewYearRules.lead) { rehearsing = false }
    }

    private func listen() {
        var token: Int32 = 0
        notify_register_dispatch("fr.louisraille.NotchBuddy.rehearse.new-year", &token, .main) { _ in
            MainActor.assumeIsolated { NewYear.shared.rehearse() }
        }
    }
    #endif
}

extension Color {
    fileprivate init(_ c: NewYearRules.RGB) {
        self.init(.sRGB, red: c.r / 255, green: c.g / 255, blue: c.b / 255)
    }
}

// MARK: - The light

/// The light around the island, under its black and following its outline at
/// every frame of a spring, like the timer's (`TimerLightHalo`).
struct NewYearLightHalo: ViewModifier, Animatable {
    var shape: IslandShape
    var placement: IslandPlacement
    var twin: Bool
    @ObservedObject private var year = NewYear.shared

    init(shape: IslandShape, placement: IslandPlacement, twin: Bool) {
        self.shape = shape
        self.placement = placement
        self.twin = twin
    }

    nonisolated var animatableData: IslandShape.AnimatableData {
        get { shape.animatableData }
        set { shape.animatableData = newValue }
    }

    func body(content: Content) -> some View {
        content.overlay(alignment: .topLeading) {
            if !twin, year.isMoving, let show = year.show, let stage = year.stage, !placement.isCarried {
                let island = stage.island(CGSize(width: shape.width, height: shape.height))
                TimelineView(.animation) { time in
                    let now = time.date.timeIntervalSinceReferenceDate
                    ZStack(alignment: .topLeading) {
                        NewYearLightCanvas(show: show, now: now, stage: stage, glow: line(stage, island, glow: true),
                                           thin: line(stage, island, glow: false), area: area(stage, island),
                                           still: NewYear.still)
                            .offset(x: -island.minX, y: -island.minY)
                        if NewYear.still, show.recap { larger(show, now, stage, island) }
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.identity)
                // As the timer's: exactly under the island's join with its ears.
                Path { p in TimerLightMotion.seams(plain).forEach { p.addRect($0) } }
                    .fill(Color.black)
                    .allowsHitTesting(false)
                    .transition(.identity)
            }
        }
    }

    /// Under reduced motion the larger card does not grow, it comes: its black
    /// is there, behind the island, by the time the island is that size.
    private func larger(_ show: NewYearRules.Show, _ now: Double, _ stage: NewYear.Stage, _ island: CGRect) -> some View {
        var big = shape
        big.height = NewYearRules.grown
        let at = stage.island(CGSize(width: shape.width, height: big.height))
        return big.fill(Color.black)
            .frame(width: at.width, height: at.height)
            .offset(x: at.minX - island.minX, y: at.minY - island.minY)
            .opacity(show.cut == nil && now < show.end ? NewYearRules.smooth((now - show.grow + 0.4) / 0.35) : 0)
    }

    private var plain: TimerLightMotion.Island {
        let edge: TimerLightMotion.Edge = shape.square.flatMap { .init(rawValue: $0.rawValue) } ?? .none
        return .init(width: shape.width, height: shape.height, corner: shape.cornerRadius, edge: edge,
                     shoulder: shape.shoulder, lift: 0)
    }

    private func line(_ stage: NewYear.Stage, _ island: CGRect, glow: Bool) -> NewYearRules.Line {
        stage.line(island, corner: shape.cornerRadius, shoulder: shape.shoulder, glow: glow)
    }

    /// Big enough for the glow, in steps across the edge, and to the window's
    /// ends along it.
    private func area(_ stage: NewYear.Stage, _ island: CGRect) -> CGRect {
        let past = NewYearRules.depth
        func step(_ v: CGFloat) -> CGFloat { ((v + 2 * past) / 64).rounded(.up) * 64 }
        var area = CGRect(x: island.minX - past, y: island.minY - past, width: step(shape.width), height: step(shape.height))
        switch shape.square {
        case .top?, .bottom?: area.origin.x = stage.window.minX; area.size.width = stage.window.width
        case .left?, .right?: area.origin.y = stage.window.minY; area.size.height = stage.window.height
        case nil: break
        }
        return area
    }
}

/// Part of the light, in the display's own points: what the island's window and
/// the overlay each draw of it are two cuts of one picture.
private struct NewYearLightCanvas: View {
    let show: NewYearRules.Show
    let now: Double
    let stage: NewYear.Stage
    let glow: NewYearRules.Line
    let thin: NewYearRules.Line
    let area: CGRect
    let still: Bool

    var body: some View {
        Canvas { context, _ in
            let gold = NewYearRules.gold(show, now, still: still), party = NewYearRules.party(show, now, still: still)
            guard gold > 0.002 || party > 0.002 else { return }
            var context = context
            context.clip(to: Path(CGRect(origin: .zero, size: area.size)))
            context.translateBy(x: -area.minX, y: -area.minY)
            // Both of them on the same line while one gives way to the other.
            let share = NewYearRules.share(show, now, still: still), whole = share > 0.999
            let card = stage.line(stage.card(), corner: IslandConst.expandedCorner, glow: false)
            func path(_ line: NewYearRules.Line, _ lag: Int) -> Path {
                let part = whole ? 1 : share - NewYearRules.lag(lag, share)
                return Path { p in
                    p.addLines(line.lit(stage.reach(part, line, card: card)).map { CGPoint(x: $0.x, y: $0.y) })
                    if whole, line.closed { p.closeSubpath() }
                }
            }
            func layer(_ opacity: Double, _ glows: [NewYearRules.Stroke], _ under: NewYearRules.Stroke?,
                       core: Color, ink: (Double) -> GraphicsContext.Shading) {
                guard opacity > 0.002 else { return }
                var context = context
                context.opacity = opacity
                context.drawLayer { context in
                    let round = path(glow, 0)
                    for s in glows { Self.stroke(context, round, s, ink(0)) }
                    if let under { Self.stroke(context, path(thin, 2), under, ink(0.45)) }
                    // Whole, they all lie under the widest.
                    for n in (whole ? NewYearRules.tips - 1 : 0)..<NewYearRules.tips {
                        Self.stroke(context, path(thin, n + 1), NewYearRules.tip(n), .color(core))
                    }
                }
            }
            layer(party, NewYearRules.partyGlow, NewYearRules.partyLine, core: .white) {
                colours(NewYearRules.vivid, gold: false, lighter: $0)
            }
            layer(gold, NewYearRules.goldGlow, nil, core: Color(NewYearRules.core)) {
                colours(NewYearRules.gold, gold: true, lighter: $0)
            }
        }
        .frame(width: area.width, height: area.height)
        .offset(x: area.minX, y: area.minY)
    }

    nonisolated private static func stroke(_ context: GraphicsContext, _ path: Path, _ s: NewYearRules.Stroke, _ ink: GraphicsContext.Shading) {
        var one = context
        one.opacity *= s.opacity
        one.addFilter(.blur(radius: s.blur))
        one.stroke(path, with: ink, style: StrokeStyle(lineWidth: s.width, lineCap: .round, lineJoin: .round))
    }

    /// The colours one after another, running along the edge.
    private func colours(_ ring: [NewYearRules.RGB], gold: Bool, lighter: Double) -> GraphicsContext.Shading {
        let last = Double(ring.count)
        let stops = (ring + [ring[0]]).enumerated().map {
            Gradient.Stop(color: Color(NewYearRules.lighter($1, lighter)), location: Double($0) / last)
        }
        let from = NewYearRules.run(show, now, gold: gold, still: still), to = from + NewYearRules.span
        let side = stage.edge == .left || stage.edge == .right
        return .linearGradient(Gradient(stops: stops),
                               startPoint: side ? CGPoint(x: 0, y: from) : CGPoint(x: from, y: 0),
                               endPoint: side ? CGPoint(x: 0, y: to) : CGPoint(x: to, y: 0), options: .repeat)
    }
}

// MARK: - Over the display

/// The rest of the edge's light, and the fireworks: a window over the part of
/// the display they are in, under the island, that nothing can click or type
/// into. It is there for the showing and gone after it.
@MainActor
final class NewYearOverlay {
    private var panel: NSPanel?

    func open(_ stage: NewYear.Stage, _ show: NewYearRules.Show) {
        close()
        let cut = stage.cut(show)
        let frame = CGRect(x: stage.screen.minX + cut.minX, y: stage.screen.maxY - cut.maxY,
                           width: cut.width, height: cut.height)
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.contentView = NSHostingView(rootView: NewYearOverlayView(cut: cut))
        p.setFrame(frame, display: false)
        p.orderFrontRegardless()
        panel = p
    }

    func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}

struct NewYearOverlayView: View {
    /// The part of the display this is.
    let cut: CGRect
    /// One instant, for looking at it offscreen.
    var at: Double?
    @ObservedObject private var year = NewYear.shared

    init(cut: CGRect, at: Double? = nil) {
        self.cut = cut
        self.at = at
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let show = year.show, let stage = year.stage {
                if let at {
                    drawn(show, stage, at)
                } else if year.isMoving {
                    TimelineView(.animation) { drawn(show, stage, $0.date.timeIntervalSinceReferenceDate) }
                }
            }
        }
        .frame(width: cut.width, height: cut.height)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drawn(_ show: NewYearRules.Show, _ stage: NewYear.Stage, _ now: Double) -> some View {
        let parts = Self.rest(stage).map { $0.intersection(cut) }.filter { $0.width > 0.5 && $0.height > 0.5 }
        // Past the island's window the line is the edge, whatever size the
        // island is at the moment.
        let line = stage.line(stage.card(), corner: IslandConst.expandedCorner, glow: false)
        return ZStack(alignment: .topLeading) {
            ForEach(parts.indices, id: \.self) { n in
                NewYearLightCanvas(show: show, now: now, stage: stage, glow: line, thin: line, area: parts[n],
                                   still: NewYear.still)
                    .offset(x: -cut.minX, y: -cut.minY)
            }
            if show.turned(now), !year.sparks.isEmpty {
                NewYearFireworks(sparks: year.sparks, show: show, now: now, cut: cut)
            }
        }
    }

    /// Where along the edge the island's own window is not.
    private static func rest(_ stage: NewYear.Stage) -> [CGRect] {
        guard let edge = stage.edge else { return [] }
        let size = stage.screen.size, w = stage.window, card = stage.card(), past = NewYearRules.depth
        let at: CGFloat = switch edge {
        case .top: card.minY
        case .bottom: card.maxY
        case .left: card.minX
        case .right: card.maxX
        }
        switch edge {
        case .top, .bottom:
            return [CGRect(x: 0, y: at - past, width: max(0, w.minX), height: 2 * past),
                    CGRect(x: w.maxX, y: at - past, width: max(0, size.width - w.maxX), height: 2 * past)]
        case .left, .right:
            return [CGRect(x: at - past, y: 0, width: 2 * past, height: max(0, w.minY)),
                    CGRect(x: at - past, y: w.maxY, width: 2 * past, height: max(0, size.height - w.maxY))]
        }
    }
}

/// Short strokes of light that add up where they cross.
private struct NewYearFireworks: View {
    let sparks: [NewYearRules.Spark]
    let show: NewYearRules.Show
    let now: Double
    let cut: CGRect

    var body: some View {
        Canvas { context, _ in
            let t = now - show.turn
            var context = context
            context.blendMode = .plusLighter
            context.translateBy(x: -cut.minX, y: -cut.minY)
            if let cut = show.cut {
                context.opacity = 1 - NewYearRules.smooth((now - cut) / NewYearRules.cutFade)
            }
            for spark in sparks {
                guard let s = NewYearRules.streak(spark, t) else { continue }
                var line = Path()
                line.move(to: CGPoint(x: s.from.x, y: s.from.y))
                line.addLine(to: CGPoint(x: s.to.x, y: s.to.y))
                let ink = spark.colour.map { Color(NewYearRules.vivid[$0]) } ?? .white
                context.stroke(line, with: .color(ink.opacity(s.opacity)),
                               style: StrokeStyle(lineWidth: spark.radius * 2, lineCap: .round))
            }
        }
    }
}
