import AppKit
import Combine
import SwiftUI
#if DEBUG
import notify
#endif

/// The light a message brings to the island (`MessageLightMotion`), when
/// Settings has it on: only for the services it is for, and only for a message
/// that opened the island by arriving. It blinks round an island in the hand
/// as well, message or not. The Agenda has it too, in amber, for a meeting
/// about to start: a switch of its own, beside the Agenda's others.
///
/// One of it, because there is one island. Nothing ticks unless it is moving:
/// a card left open is lit and still, and with nothing lit there is no view.
@MainActor
final class MessageLight: ObservableObject {
    static let shared = MessageLight()

    @Published private(set) var state = MessageLightMotion.State()
    /// Whether there is anything to draw, and whether it changes by itself.
    @Published private(set) var isOn = false
    @Published private(set) var isMoving = false

    /// The clock every frame is drawn from, the sent light's own.
    static var now: Double { SendGlow.now }
    static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// How big the card it came up with is, open.
    private var open = CGSize(width: IslandConst.expandedWidth, height: 0)
    /// Where the pressed arrow was, from the island's bottom right corner.
    private(set) var arrow = CGSize(width: 40, height: 40)

    /// The message it is lit for.
    private var key: String?
    private var next: DispatchWorkItem?
    /// The meeting it is lit for has begun.
    private var begins: DispatchWorkItem?
    private var watches: Set<AnyCancellable> = []

    static func lights(_ source: MessageSource) -> Bool { source == .ato || source == .mattermost }

    private init() {
        let state = AppState.shared
        // Each of these is told the new value before it is there.
        state.$mode.removeDuplicates().sink { [weak self] mode in
            if mode == .expanded { self?.opened() } else { self?.closed() }
        }.store(in: &watches)
        state.$view.removeDuplicates().sink { [weak self] _ in
            // A turn later: a card closing by itself goes back to Home first and
            // folds straight after, and that is `closed()`'s to speak for.
            DispatchQueue.main.async { self?.movedOn() }
        }.store(in: &watches)
        state.$messageLight.removeDuplicates().sink { [weak self] on in
            guard let self, !on, !self.state.aim.isMeeting else { return }
            self.turn(.off)
        }.store(in: &watches)
        // The island leaves the screen, and what it had lit goes with it.
        state.$isEnabled.removeDuplicates().sink { [weak self] on in
            if !on { self?.turn(.off) }
        }.store(in: &watches)
        SendGlow.shared.$notice.removeDuplicates().sink { [weak self] notice in
            self?.answer(notice)
        }.store(in: &watches)
        // Off its place and into the hand, and put down again: a press that is
        // only a click never gets here.
        state.$islandSpot.map(\.placement.isCarried).removeDuplicates().dropFirst().sink { [weak self] carried in
            if carried { self?.pickedUp() } else { self?.putDown() }
        }.store(in: &watches)
        // Read somewhere else, or opened where it came from.
        MessageInbox.shared.$unreadCount.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.follow() }
        }.store(in: &watches)
        // Nobody is writing on it any more, and it may be on the next one now.
        MessageInbox.shared.$answeringID.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.follow() }
        }.store(in: &watches)
    }

    // MARK: What happens to the card

    /// A message opened the island, or came to a card already open.
    func arrived() {
        let app = AppState.shared
        guard app.mode == .expanded, app.view == .message else { return }
        guard app.messageLight, let message = MessageInbox.shared.active, Self.lights(message.source) else {
            leftCard()
            return
        }
        key = message.id
        measure()
        turn(app.isReplying ? .writing : .waiting)
    }

    /// The Agenda opened, or was open already, for a meeting about to start.
    func meetingDue(_ start: Date?) {
        #if !APPSTORE
        let app = AppState.shared
        guard AgendaSettings.light, app.mode == .expanded, app.view.isAgenda else { return }
        key = nil
        turn(.meeting(blinks: AgendaSettings.lightBlinks))
        // A card pinned open is there all through the meeting, and what this
        // says is that one is coming.
        begins?.cancel()
        begins = nil
        guard let start else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state.aim.isMeeting else { return }
            self.turn(.leaving(MessageLightMotion.meetingFade))
        }
        begins = work
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + max(0, start.timeIntervalSinceNow), execute: work)
        #endif
    }

    /// Its switch, or how it blinks, changed in Settings.
    func meetingSettingsChanged() {
        #if !APPSTORE
        guard state.aim.isMeeting else { return }
        turn(AgendaSettings.light ? .meeting(blinks: AgendaSettings.lightBlinks) : .off)
        #endif
    }

    private func measure() {
        let app = AppState.shared
        let (w, h) = islandSize(mode: .expanded, view: .message, nw: app.notchWidth, nh: app.notchHeight,
                                attachments: app.replyAttachments.count, notice: app.replyNotice != nil,
                                bodyOverflow: app.messageBodyOverflow, form: app.islandPlacement.form,
                                tabSlots: app.tabSlots.count)
        open = CGSize(width: w, height: h)
    }

    /// The cursor went into the reply, or out of it.
    func writing(_ on: Bool) {
        guard isOn, state.aim == .waiting || state.aim == .writing else { return }
        // The field gives the cursor up while the message is on its way: that
        // is not somebody leaving it.
        if !on, SendGlow.shared.holdsCard { return }
        turn(on ? .writing : .waiting)
    }

    private func answer(_ notice: SendGlow.Notice?) {
        guard isOn, let notice, notice.key == key else { return }
        switch state.aim {
        case .waiting, .writing:
            if notice.sent, notice.closes {
                arrow = notice.arrow
                turn(.sent)
            } else if notice.sent {
                // Answered from somewhere that is not the card, like the banner.
                turn(.leaving(MessageLightMotion.fade))
            } else {
                // It did not go, and the card says so in red: still waiting.
                DispatchQueue.main.async { [weak self] in self?.settle() }
            }
        case .sent where notice.times.fadeFrom != nil || notice.times.cutAt != nil:
            // Either the card is closing, which `closed()` is told of too, or
            // the next message takes its place once this turn is over.
            DispatchQueue.main.async { [weak self] in self?.handedOn() }
        case .unanswered where notice.sent:
            // It went after the card had been put away: the island's own green
            // is there to say so.
            turn(.leaving(MessageLightMotion.quick))
        default: break
        }
    }

    /// Whether the message it is lit for is still waiting for an answer. One
    /// on its way is not: whatever becomes of it, the card's own light says so.
    private var waits: Bool {
        let inbox = MessageInbox.shared
        return inbox.answered?.id != key && inbox.unread.contains { $0.id == key }
    }

    /// The message the card has gone on to, when the light goes on with it:
    /// one that came while this one was up. What was already waiting has had
    /// its light, and lit again for it the island would look unanswered.
    private var successor: InboxMessage? {
        let inbox = MessageInbox.shared
        guard let key, let message = inbox.active, Self.lights(message.source),
              MessageLightMotion.goesOn(to: message.id, from: key, newestFirst: inbox.messages.map(\.id))
        else { return nil }
        return message
    }

    /// The card went on to another message with nothing sent.
    private func follow() {
        let app = AppState.shared
        guard isOn else { return }
        if state.aim == .unanswered {
            if !waits { turn(.leaving(MessageLightMotion.quick)) }
            return
        }
        guard state.aim == .waiting || state.aim == .writing,
              app.mode == .expanded, app.view == .message,
              MessageInbox.shared.active?.id != key else { return }
        if let message = successor { key = message.id } else { leftCard() }
    }

    private func settle() {
        guard isOn, state.aim == .waiting || state.aim == .writing else { return }
        turn(AppState.shared.isReplying ? .writing : .waiting)
    }

    private func handedOn() {
        let app = AppState.shared
        guard isOn, state.aim == .sent, app.mode == .expanded else { return }
        guard app.view == .message, let message = successor else {
            turn(.leaving(MessageLightMotion.fade))
            return
        }
        key = message.id
        turn(.waiting)
    }

    /// Opened again with the last light still on it. For a message, `arrived`
    /// comes straight after and takes it up from wherever it is.
    private func opened() {
        guard isOn, MessageLightMotion.ends(state.aim) else { return }
        turn(.leaving(MessageLightMotion.quick))
    }

    private func closed() {
        // Picked up by its card it folds in the hand, which has the light now.
        guard isOn, state.aim != .held, !MessageLightMotion.ends(state.aim) else { return }
        guard !state.aim.isMeeting else {
            turn(.leaving(MessageLightMotion.meetingFade))
            return
        }
        // It may have grown since: files put on it, a longer message.
        measure()
        if state.aim == .sent {
            turn(.answered)
        } else if waits {
            turn(.unanswered)
        } else {
            // Read somewhere else, or opened where it came from: nothing is
            // waiting any more.
            turn(.leaving(MessageLightMotion.fade))
        }
    }

    private func movedOn() {
        let app = AppState.shared
        let stays = state.aim.isMeeting ? app.view.isAgenda : app.view == .message
        guard app.mode == .expanded, !stays else { return }
        leftCard()
    }

    /// Something else is on the card.
    private func leftCard() {
        guard isOn, state.aim != .held, !MessageLightMotion.ends(state.aim) else { return }
        turn(.leaving(MessageLightMotion.quick))
    }

    // MARK: In the hand

    private func pickedUp() {
        guard AppState.shared.messageLight else { return }
        turn(.held)
    }

    /// Let go, wherever that was. A message that came meanwhile opens the
    /// island straight after, and `arrived` takes the light up from here.
    private func putDown() {
        guard state.aim == .held else { return }
        let app = AppState.shared
        if app.mode == .expanded, app.view == .message, waits {
            turn(app.isReplying ? .writing : .waiting)
        } else {
            // Flying back to where it was, it is out as it gets there.
            let flies = AppDelegate.shared?.islandController?.tourIsFlying == true
            turn(.leaving(flies ? IslandMitosisMotion.homewardDuration : MessageLightMotion.lastFade))
        }
    }

    // MARK: Phases

    private func turn(_ aim: MessageLightMotion.Aim) {
        guard aim != state.aim else { return }
        var wave: MessageLightMotion.Wave?
        if aim == .sent {
            measure()
            wave = .init(at: Self.now, width: open.width, height: open.height,
                         far: MessageLightEdge.shared.sent(from: arrow, on: open))
        }
        state = MessageLightMotion.turn(state, to: aim, Self.now, wave: wave, still: Self.still)
        plan()
    }

    /// Whether to draw, and every frame of it or not; looked at again when
    /// that changes.
    private func plan() {
        next?.cancel()
        next = nil
        let until = MessageLightMotion.movesUntil(state, still: Self.still)
        let moving = until.map { $0 > Self.now } ?? false
        if !moving, MessageLightMotion.ends(state.aim) {
            if state.aim != .off { state = MessageLightMotion.State() }
            key = nil
            if isOn { isOn = false; MessageLightEdge.shared.hide() }
        } else {
            if !isOn { isOn = true }
            MessageLightEdge.shared.show()
        }
        if isMoving != moving { isMoving = moving }
        // In the hand it blinks on until it is put down.
        guard moving, let until, until.isFinite else { return }
        let work = DispatchWorkItem { [weak self] in self?.plan() }
        next = work
        // A frame past the end, so the last one drawn is the last there is.
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, until - Self.now) + 0.03, execute: work)
    }
}

private extension Color {
    init(_ c: MessageLightMotion.RGB) {
        self.init(.sRGB, red: c.r / 255, green: c.g / 255, blue: c.b / 255)
    }
}

// MARK: - Around the island

/// The light itself, under the island's black and following its edge.
///
/// Animatable as the outline is, like the timer's (`TimerLightHalo`): it is on
/// the edge at every frame of a spring, and not at the end of it. Its ends are
/// the window's, so it is told where in there the island really is
/// (`IslandSeat`): worked out again here, it could be cut short of one end.
struct MessageLightHalo: ViewModifier, Animatable {
    var shape: IslandShape
    /// Where the island's top left corner is in its own window, and how big
    /// that window is.
    var origin: CGPoint
    var panel: CGSize
    @ObservedObject private var light = MessageLight.shared

    init(shape: IslandShape, origin: CGPoint, panel: CGSize) {
        self.shape = shape
        self.origin = origin
        self.panel = panel
    }

    nonisolated var animatableData: IslandShape.AnimatableData {
        get { shape.animatableData }
        set { shape.animatableData = newValue }
    }

    func body(content: Content) -> some View {
        content.overlay(alignment: .topLeading) {
            if light.isOn {
                TimelineView(.animation(minimumInterval: nil, paused: !light.isMoving)) { _ in
                    MessageLightCanvas(track: track, area: area, state: light.state, now: MessageLight.now,
                                       arrow: arrow, still: MessageLight.still)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                // It comes up by its own level, as its other half in
                // `MessageLightEdge` does: faded in with the card as well, the
                // two would not be as bright.
                .transition(.identity)
                // As the timer's: exactly under the island's join with its ears.
                Path { p in TimerLightMotion.seams(island).forEach { p.addRect($0) } }
                    .fill(Color.black)
                    .allowsHitTesting(false)
                    .transition(.identity)
            }
        }
    }

    private var island: MessageLightMotion.Island { TimerLightHalo.island(shape) }

    /// The island's own window, from the island's top left corner. What it cuts
    /// off goes on in the window behind it (`MessageLightEdge`).
    private var window: CGRect {
        CGRect(origin: CGPoint(x: -origin.x, y: -origin.y), size: panel)
    }

    private var track: MessageLightMotion.Track {
        // On past the window's end, for the glow to be cut there and not to
        // go out there.
        let window = window, bleed = MessageLightMotion.depth
        let upright = shape.square == .left || shape.square == .right
        return MessageLightMotion.track(
            island,
            before: bleed - (upright ? window.minY : window.minX),
            after: bleed + (upright ? window.maxY - shape.height : window.maxX - shape.width),
            share: MessageLightMotion.along(light.state, MessageLight.now))
    }

    /// Big enough for the glow, in steps across the edge: a canvas the size of
    /// the outline would be made again at every frame of an opening.
    private var area: CGRect {
        let window = window, bleed = TimerLightMotion.bleed
        func step(_ v: CGFloat) -> CGFloat { ((v + 2 * bleed) / 64).rounded(.up) * 64 }
        var area = CGRect(x: -bleed, y: -bleed, width: step(shape.width), height: step(shape.height))
        switch shape.square {
        case .top?, .bottom?: area.origin.x = window.minX; area.size.width = window.width
        case .left?, .right?: area.origin.y = window.minY; area.size.height = window.height
        case nil: break
        }
        return area
    }

    /// The arrow's place, drawn in with the card as it folds, where the green
    /// on the card starts from too (`SendGlowWash`).
    private var arrow: CGPoint {
        let k: CGFloat = min(1, shape.width / IslandConst.expandedWidth)
        return CGPoint(x: shape.width - light.arrow.width * k,
                       y: shape.height - min(light.arrow.height * k, shape.height / 2))
    }
}

/// The light round an island flying back to where it was picked up, which is
/// drawn by nobody's window but the flight's (`IslandCarryOverlayView`). It
/// goes out on the way.
struct MessageLightFlight: View {
    let shape: IslandShape
    let now: Double
    @ObservedObject private var light = MessageLight.shared

    init(shape: IslandShape, now: Double) {
        self.shape = shape
        self.now = now
    }

    var body: some View {
        // Until it is on its way out, the island it left is still there with it.
        if light.isOn, case .leaving = light.state.aim {
            let past = MessageLightMotion.tail
            MessageLightCanvas(
                track: MessageLightMotion.track(TimerLightHalo.island(shape), before: past, after: past, share: 0),
                area: CGRect(x: 0, y: 0, width: shape.width, height: shape.height).insetBy(dx: -past, dy: -past),
                state: light.state, now: now, arrow: .zero, still: MessageLight.still)
        }
    }
}

private struct MessageLightCanvas: View {
    let track: MessageLightMotion.Track
    /// What to draw of it.
    let area: CGRect
    let state: MessageLightMotion.State
    let now: Double
    let arrow: CGPoint
    let still: Bool

    var body: some View {
        Canvas { context, _ in
            let lit = MessageLightMotion.level(state, now, still: still)
            guard lit > 0.002 else { return }
            var context = context
            // A canvas does not stop at its own edge, and what went past this
            // one's would add up with the light of the window next to it.
            context.clip(to: Path(CGRect(origin: .zero, size: area.size)))
            context.translateBy(x: -area.minX, y: -area.minY)
            context.opacity = lit
            context.drawLayer { paint($0, area, lit) }
        }
        .frame(width: area.width, height: area.height)
        .offset(x: area.minX, y: area.minY)
    }

    private func paint(_ context: GraphicsContext, _ area: CGRect, _ lit: Double) {
        var path = Path()
        path.addLines(track.line.map { CGPoint(x: $0.x, y: $0.y) })
        let tint = MessageLightMotion.tint(state, now, still: still)
        let amber = MessageLightMotion.amber(state, now)
        guard let reach = tint.reach else { return strokes(context, path, tint.green, amber, lit) }
        // Added up, the two are one light that changes colour: laid one over
        // the other there would be a dark ring where they meet.
        var rest = context
        let ahead = MessageLightMotion.ahead(state, now, still: still)
        rest.opacity = ahead
        rest.drawLayer { layer in
            strokes(layer, path, 0, amber, lit * ahead)
            wave(layer, area, reach, keeps: false)
        }
        var over = context
        over.blendMode = .plusLighter
        over.drawLayer { layer in
            strokes(layer, path, tint.green, amber, lit)
            wave(layer, area, reach, keeps: true)
        }
    }

    private func strokes(_ context: GraphicsContext, _ path: Path, _ green: Double, _ amber: Double, _ lit: Double) {
        let glows = MessageLightMotion.glows
        for part in [0..<glows, glows..<MessageLightMotion.strokes.count] {
            context.drawLayer { layer in
                for n in part {
                    let s = MessageLightMotion.strokes[n]
                    let colour = MessageLightMotion.ink(n, green: green, amber: amber, lit: lit)
                    var one = layer
                    one.opacity = s.opacity
                    one.addFilter(.blur(radius: s.blur))
                    let ink = GraphicsContext.Shading.color(Color(colour))
                    let style = StrokeStyle(lineWidth: s.width, lineCap: .round, lineJoin: .round)
                    guard n < track.hollows.count, !track.hollows[n].isEmpty else {
                        one.stroke(path, with: ink, style: style)
                        continue
                    }
                    // One shape before it is blurred: each blurred by itself,
                    // they would add up where they meet.
                    one.drawLayer { whole in
                        whole.stroke(path, with: ink, style: style)
                        for hollow in track.hollows[n] {
                            let points = hollow.map { CGPoint(x: $0.x, y: $0.y) }
                            whole.fill(Path { $0.addLines(points); $0.closeSubpath() }, with: ink)
                            whole.stroke(Path { $0.addLines(Array(points.prefix(MessageLightMotion.bows + 1))) },
                                         with: ink, style: style)
                        }
                    }
                }
                if let fade = track.fade { ends(layer, fade, glow: part.lowerBound < glows) }
            }
        }
    }

    /// Fades what is in the layer along the edge of the screen.
    private func ends(_ context: GraphicsContext, _ fade: MessageLightMotion.Fade, glow: Bool) {
        let start: Double = fade.from - fade.tail, end: Double = fade.to + fade.tail
        let steps = 12
        var stops: [Gradient.Stop] = []
        for from in [start, fade.to] {
            for n in 0...steps {
                let at: Double = from + fade.tail * Double(n) / Double(steps)
                stops.append(.init(color: .black.opacity(fade.opacity(at, glow: glow)), location: (at - start) / (end - start)))
            }
        }
        var context = context
        context.blendMode = .destinationIn
        context.fill(Path(area), with: .linearGradient(
            Gradient(stops: stops),
            startPoint: fade.upright ? CGPoint(x: 0, y: start) : CGPoint(x: start, y: 0),
            endPoint: fade.upright ? CGPoint(x: 0, y: end) : CGPoint(x: end, y: 0)))
    }

    /// Keeps what the wave has reached, or what it has not.
    private func wave(_ context: GraphicsContext, _ area: CGRect, _ reach: Double, keeps: Bool) {
        let radius: Double = max(1, reach)
        let edge: Double = max(0, reach - SendGlowMotion.feather)
        let near: Double = edge > 0 ? 1 : MessageLightMotion.clamp(reach / SendGlowMotion.feather)
        let stops: [Gradient.Stop] = [.init(color: .black.opacity(near), location: 0),
                                      .init(color: .black.opacity(near), location: edge / radius),
                                      .init(color: .clear, location: 1)]
        var context = context
        context.blendMode = keeps ? .destinationIn : .destinationOut
        context.fill(Path(area), with: .radialGradient(Gradient(stops: stops), center: arrow,
                                                       startRadius: 0, endRadius: radius))
    }
}

// MARK: - Along the rest of the edge

/// The light past the island's own window, which is a good deal smaller than a
/// display: the same line, drawn on to both ends of the edge the island is on.
///
/// One click-through window along that edge, under the island and over the menu
/// bar, there for as long as the light is and no longer. It is drawn only where
/// the island's window is not, so the two meet and never add up.
@MainActor
final class MessageLightEdge: ObservableObject {
    static let shared = MessageLightEdge()

    @Published private(set) var band: MessageLightMotion.Band?
    /// How much of it is lit: it goes dark as the island is taken off its edge.
    @Published private(set) var share: Double = 1
    /// Where the pressed arrow was, on the display.
    private(set) var arrow = CGPoint.zero

    private var panel: NSPanel?
    private var watches: Set<AnyCancellable> = []

    private init() {}

    /// Where the island is: its display, its window there, and the edge it is
    /// on. Points from the display's top left, downwards.
    private struct Spot {
        var screen: NSScreen
        var window: CGRect
        var placement: IslandPlacement
        var edge: TimerLightMotion.Edge
        var at: Double
    }

    private func spot() -> Spot? {
        guard let island = AppDelegate.shared?.islandController?.window, island.isVisible,
              let screen = island.screen else { return nil }
        let placement = AppState.shared.islandPlacement
        let f = screen.frame, w = island.frame
        let window = CGRect(x: w.minX - f.minX, y: f.maxY - w.maxY, width: w.width, height: w.height)
        // Whatever its size, it is on its edge.
        let size = CGSize(width: 100, height: 100)
        let o = placement.origin(w: size.width, h: size.height)
        let edge = placement.squareEdge.flatMap { TimerLightMotion.Edge(rawValue: $0.rawValue) } ?? .none
        let at: CGFloat
        switch edge {
        case .top, .none: at = window.minY + o.y
        case .bottom: at = window.minY + o.y + size.height
        case .left: at = window.minX + o.x
        case .right: at = window.minX + o.x + size.width
        }
        return Spot(screen: screen, window: window, placement: placement, edge: edge, at: at)
    }

    /// The arrow of a card this big was pressed, `arrow` from its bottom right
    /// corner. How far the light goes from there.
    func sent(from arrow: CGSize, on card: CGSize) -> Double {
        guard let spot = spot() else { return 0 }
        let o = spot.placement.origin(w: card.width, h: card.height)
        self.arrow = CGPoint(x: spot.window.minX + o.x + card.width - arrow.width,
                             y: spot.window.minY + o.y + card.height - arrow.height)
        return MessageLightMotion.far(self.arrow, spot.edge, at: spot.at, display: spot.screen.frame.size)
    }

    /// The light is on, or has turned to something else.
    func show() {
        if watches.isEmpty { watch() }
        place()
    }

    private func watch() {
        // A turn later: the island's place is told before it is there, and its
        // window goes to it straight after.
        AppState.shared.$islandSpot.map(\.placement).removeDuplicates().dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.place() }
        }.store(in: &watches)
        NotificationCenter.default.publisher(for: NSWindow.didMoveNotification).sink { [weak self] note in
            let moved = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard moved === AppDelegate.shared?.islandController?.window else { return }
                self?.place()
            }
        }.store(in: &watches)
    }

    func hide() {
        watches = []
        panel?.orderOut(nil)
        panel = nil
        band = nil
        share = 1
    }

    private func place() {
        guard !watches.isEmpty, let spot = spot() else { return }
        // In the hand it only goes dark, where it was.
        guard !spot.placement.isCarried else {
            let lift = IslandMotion.smooth(0, IslandPlacement.loose, abs(spot.placement.gap))
            let left = MessageLightMotion.edge(lift: lift)
            if left < share { share = left }
            return
        }
        // Lit by the hand alone, the light is round the island and nowhere else.
        guard !MessageLightMotion.edgeless(MessageLight.shared.state) else { return }
        let new = MessageLightMotion.band(spot.edge, at: spot.at, display: spot.screen.frame.size, window: spot.window)
        if band != new { band = new }
        if share < 1 { withAnimation(.easeInOut(duration: MessageLightMotion.rise)) { share = 1 } }
        guard let new, !new.parts.isEmpty else {
            panel?.orderOut(nil)
            return
        }
        let f = spot.screen.frame
        let frame = NSRect(x: f.minX + new.frame.minX, y: f.maxY - new.frame.maxY,
                           width: new.frame.width, height: new.frame.height)
        let panel = panel ?? make(frame)
        self.panel = panel
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func make(_ frame: NSRect) -> NSPanel {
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
        p.contentView = NSHostingView(rootView: MessageLightEdgeView())
        p.setFrame(frame, display: false)
        return p
    }
}

private struct MessageLightEdgeView: View {
    @ObservedObject private var edge = MessageLightEdge.shared
    @ObservedObject private var light = MessageLight.shared

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let band = edge.band, light.isOn {
                TimelineView(.animation(minimumInterval: nil, paused: !light.isMoving)) { _ in
                    let now = MessageLight.now
                    ZStack(alignment: .topLeading) {
                        ForEach(band.parts, id: \.self) { part in
                            MessageLightCanvas(track: Self.track(band), area: Self.area(band, part),
                                               state: light.state, now: now,
                                               arrow: CGPoint(x: edge.arrow.x - band.frame.minX,
                                                              y: edge.arrow.y - band.frame.minY),
                                               still: MessageLight.still)
                        }
                    }
                    .opacity(MessageLightMotion.along(light.state, now))
                }
            }
        }
        .opacity(edge.share)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The edge from end to end and past both, straight.
    private static func track(_ band: MessageLightMotion.Band) -> MessageLightMotion.Track {
        let past = MessageLightMotion.depth
        let ends: [Double] = [-past, (band.upright ? band.frame.height : band.frame.width) + past]
        return .init(line: ends.map { band.upright ? .init(band.line, $0) : .init($0, band.line) })
    }

    private static func area(_ band: MessageLightMotion.Band, _ part: ClosedRange<Double>) -> CGRect {
        let long: Double = part.upperBound - part.lowerBound
        return band.upright
            ? CGRect(x: 0, y: part.lowerBound, width: band.frame.width, height: long)
            : CGRect(x: part.lowerBound, y: 0, width: long, height: band.frame.height)
    }
}

#if DEBUG
/// Made-up messages, for looking at the light without anybody having written:
/// the two buttons under its switch in Settings, and, for a script,
///
///     notifyutil -p fr.louisraille.NotchBuddy.rehearse.ato
///
/// (`mattermost`, `whatsapp`, and `-fail` after either for one whose answer
/// does not go). They arrive by the way a real one does, and what is answered
/// to them reaches nobody (`SendGlowRehearsal.answers`). `agenda` is a meeting
/// about to start, on a day made up for it.
@MainActor
enum MessageLightRehearsal {
    static func listen() {
        for source in MessageSource.allCases {
            for fails in [false, true] {
                var token: Int32 = 0
                notify_register_dispatch("fr.louisraille.NotchBuddy.rehearse.\(source.rawValue)\(fails ? "-fail" : "")",
                                         &token, .main) { _ in
                    MainActor.assumeIsolated { arrive(source, fails: fails) }
                }
            }
        }
        #if !APPSTORE
        var agenda: Int32 = 0
        notify_register_dispatch("fr.louisraille.NotchBuddy.rehearse.agenda", &agenda, .main) { _ in
            MainActor.assumeIsolated { AgendaClient.shared.rehearse() }
        }
        #endif
        // `NOTCHY_SIMULATE_POINTER` without starting over: the same walk, read
        // from `defaults write com.cauarati.Notchy rehearsePointer "x,y,ms"`.
        var token: Int32 = 0
        notify_register_dispatch("fr.louisraille.NotchBuddy.rehearse.pointer", &token, .main) { _ in
            MainActor.assumeIsolated {
                guard let walk = UserDefaults.standard.string(forKey: "rehearsePointer") else { return }
                AppDelegate.shared?.islandController?.simulatePointer(walk)
            }
        }
    }

    static func arrive(_ source: MessageSource, fails: Bool = false) {
        MessageInbox.shared.ingest(InboxMessage(
            id: SendGlowRehearsal.id(fails: fails), source: source, kind: .directMessage, sender: "Ana (teste)",
            channel: nil, conversationID: "seed-\(source.rawValue)", body: "Você consegue me mandar o arquivo hoje?",
            timestamp: Date(), link: nil))
    }
}
#endif
