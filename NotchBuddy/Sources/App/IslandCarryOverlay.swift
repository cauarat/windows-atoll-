import AppKit
import SwiftUI

/// What is drawn around an island in the hand on a Mac with more than one
/// display: the two halves joining and parting, a ring on every display that
/// can take a copy, and the line under the hand that says what ⌥ does.
///
/// One click-through panel per display, over the drop zones and under the
/// island, for the length of a carry and no longer.
@MainActor
final class IslandCarryOverlay {
    let model = IslandCarryOverlayModel()
    private var panels: [NSPanel] = []

    /// Puts a panel over each display, all of them clear until there is
    /// something to draw. Done at the lift, so ⌥ answers in the same frame.
    func open(over displays: [(screen: NSScreen, key: String)]) {
        close()
        panels = displays.map { display in
            let p = NSPanel(contentRect: display.screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            p.ignoresMouseEvents = true
            p.isReleasedWhenClosed = false
            p.animationBehavior = .none
            p.contentView = NSHostingView(rootView: Localizing {
                IslandCarryOverlayView(model: self.model, key: display.key, frame: display.screen.frame)
            })
            p.setFrame(display.screen.frame, display: false)
            p.orderFrontRegardless()
            return p
        }
    }

    /// Back over the drop zones, which come to the front of the same level
    /// each time they are shown again.
    func raise() { for p in panels { p.orderFrontRegardless() } }

    func close() {
        for p in panels { p.orderOut(nil) }
        panels = []
        model.clear()
    }
}

/// The carried island itself, drawn by a still window on every display.
///
/// With a Space per display, macOS's default, a window is shown on one display
/// at a time. The island's own window follows the hand, and at the line between
/// two displays that cut the island in half until macOS moved the window over,
/// and for one frame of the move showed it at the far corner of the display it
/// was arriving on: Notchy in two places. These windows never move, so there is
/// no move to get wrong. Each covers its display and draws the whole island at
/// the same place on the desk, and the edges of the displays do the cutting.
///
/// The island's own window goes on following the hand, out of sight: it is
/// what everything else measures from, and what takes over again once it has
/// been put down.
@MainActor
final class IslandCarryTwin {
    private struct Stage {
        let panel: NSPanel
        let drawing: NSView
        let screen: CGRect
    }
    private var stages: [Stage] = []
    private weak var live: NSWindow?
    /// Which hand-over a delayed step belongs to: a newer one makes it stale.
    private var generation = 0
    /// Two frames of the slowest display: what is taken away waits until what
    /// replaces it has been drawn, or there is a frame with neither.
    private static let overlap = 0.034

    /// Enough for the windows to be drawn, and not to be seen.
    private static let faint = 0.01
    /// When what was put up last has been drawn.
    private var drawnBy = 0.0
    /// Put up for a press that is not a carry yet.
    private var isReady = false

    /// Whether the island on screen is this one.
    private(set) var isDrawing = false

    /// How see-through the island is, whichever window draws it.
    var alpha: CGFloat {
        get { isDrawing ? stages.first?.panel.alphaValue ?? 1 : live?.alphaValue ?? 1 }
        set {
            if isDrawing { for s in stages { s.panel.alphaValue = newValue } } else { live?.alphaValue = newValue }
        }
    }

    /// What a jolt of the island is played on, beside its own window's layer.
    var layers: [CALayer] { stages.compactMap(\.drawing.layer) }

    /// At the press, which may yet be a click: the windows are put up and drawn,
    /// too faint to see, so that a lift has only to swap one for the other. Put
    /// up at the lift, they made it wait, and both were in sight while the hand
    /// was already moving: two Notchys, a hand's travel apart.
    func ready(over live: NSWindow, island: CGRect) {
        guard !isDrawing, NSScreen.screens.count > 1, NSScreen.screensHaveSeparateSpaces else { return }
        self.live = live
        generation += 1
        if stages.isEmpty || stages.map(\.screen) != NSScreen.screens.map(\.frame) {
            build(for: live, island: island.size)
            drawnBy = CACurrentMediaTime() + Self.overlap
        }
        isReady = true
        follow(live.frame, island: island)
        layout()
        for s in stages {
            s.panel.alphaValue = Self.faint
            s.panel.orderFrontRegardless()
        }
    }

    /// The press came to nothing.
    func unready() { if isReady { close() } }

    /// At the lift, before anything about the island has changed: what is drawn
    /// here starts from the same resting island and goes through the same
    /// changes after it. `delay` keeps a card's own window up while its
    /// contents, which these do not draw, fade out of it.
    func take(over live: NSWindow, island: CGRect, delay: Double) {
        ready(over: live, island: island)
        guard !stages.isEmpty else { return }
        isReady = false
        generation += 1
        guard !isDrawing else { return }
        let mine = generation
        // Pulled off faster than they could be drawn: a frame or two more of
        // the island's own window.
        let wait = max(delay, drawnBy - CACurrentMediaTime())
        guard wait > 0 else {
            show()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == mine else { return }
                self.show()
            }
        }
    }

    private func build(for live: NSWindow, island: CGSize) {
        for s in stages { s.panel.orderOut(nil) }
        stages = NSScreen.screens.map { screen in
            let p = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.level = live.level
            p.collectionBehavior = live.collectionBehavior
            p.ignoresMouseEvents = true
            p.isReleasedWhenClosed = false
            // Gone when told to: a panel put away otherwise blurs and drifts
            // off for a few frames, over the island that took its place.
            p.animationBehavior = .none
            p.alphaValue = 0
            let hosting = NSHostingView(rootView: Localizing {
                IslandRootView(twin: island).environmentObject(AppState.shared).accessibilityHidden(true)
            })
            hosting.sizingOptions = []
            hosting.frame = NSRect(origin: .zero, size: live.frame.size)
            let content = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            content.wantsLayer = true
            content.addSubview(hosting)
            p.contentView = content
            p.setFrame(screen.frame, display: false)
            return Stage(panel: p, drawing: hosting, screen: screen.frame)
        }
        isDrawing = false
    }

    /// One for the other in the same turn, so there is never a frame with both.
    private func show() {
        guard let live else { return }
        let alpha = live.alphaValue
        isDrawing = true
        for s in stages { s.panel.alphaValue = alpha }
        live.alphaValue = 0
    }

    /// The island's window went to `frame`, and the island in it is at `island`.
    func follow(_ frame: CGRect, island: CGRect) {
        for s in stages {
            let o = CGPoint(x: frame.minX - s.screen.minX, y: frame.minY - s.screen.minY)
            if s.drawing.frame.origin != o { s.drawing.setFrameOrigin(o) }
            // Nothing of it on this display: nothing to draw.
            // By a wide margin: `island` is the size it is going to, and it may
            // still be shrinking to it from a wider one.
            let away = !s.screen.intersects(island.insetBy(dx: -200, dy: -200))
            if s.drawing.isHidden != away { s.drawing.isHidden = away }
        }
    }

    /// Drawn now rather than at the end of the turn, for a change that goes
    /// with a move of the window.
    func layout() { for s in stages { s.drawing.layoutSubtreeIfNeeded() } }

    /// Put down: the island's own window takes over, after `delay`.
    func handBack(after delay: Double = 0) {
        guard !stages.isEmpty else { return }
        generation += 1
        let mine = generation
        guard delay > 0 else {
            isDrawing = false
            live?.alphaValue = 1
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.overlap) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.generation == mine else { return }
                    self.close()
                }
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == mine else { return }
                self.handBack()
            }
        }
    }

    /// Gone at once, whoever draws the island next.
    func close() {
        generation += 1
        isDrawing = false
        isReady = false
        for s in stages { s.panel.orderOut(nil) }
        stages = []
    }
}

@MainActor
final class IslandCarryOverlayModel: ObservableObject {
    enum Hint: Equatable {
        case hold, everywhere, here, elsewhere
    }

    /// One of the three motions in `IslandMitosisMotion`, under way.
    struct Flight {
        enum Kind { case split, intoHand, homeward }
        var kind: Kind
        var start: Date
        var duration: Double
        /// Where the carried island is, asked for every frame: the hand goes on
        /// moving. AppKit screen coordinates, as is `home`.
        var hand: @MainActor () -> CGRect
        var home: CGRect
        /// The bezel the island at home is pressed to, whose corners are square.
        var square: IslandAnchor.Bezel?
        /// Whether an island stands at home for the other to join: not when a
        /// carry that never split is given up on.
        var joins: Bool
        /// The resting island as it is in the hand, and as it is at home.
        var carried: IslandReplicaModel
        var resting: IslandReplicaModel
        var isTab: Bool
        /// One is a bar and the other a tab, whose contents differ.
        var turns: Bool

        @MainActor func frame(at now: Date) -> (hand: CGRect, step: IslandMitosisMotion.Frame) {
            let t = CGFloat(min(1, max(0, now.timeIntervalSince(start) / duration)))
            let hand = self.hand()
            switch kind {
            case .split:    return (hand, IslandMitosisMotion.split(t, hand: hand, home: home))
            case .intoHand: return (hand, IslandMitosisMotion.intoHand(t, hand: hand, home: home))
            case .homeward: return (hand, IslandMitosisMotion.homeward(t, from: hand, home: home))
            }
        }
    }

    @Published var flight: Flight?
    /// The displays that can take the copy, and the one it is over.
    @Published private(set) var open: Set<String> = []
    @Published private(set) var hot: String?
    @Published private(set) var hint: Hint?
    /// The carried island, AppKit screen coordinates: the hint rides under it.
    @Published private(set) var hand: CGRect = .zero

    func update(open: Set<String>, hot: String?, hint: Hint?, hand: CGRect) {
        if self.open != open { self.open = open }
        if self.hot != hot { self.hot = hot }
        if self.hint != hint { self.hint = hint }
        if hint != nil, self.hand != hand { self.hand = hand }
    }

    func clear() {
        flight = nil
        update(open: [], hot: nil, hint: nil, hand: .zero)
    }
}

struct IslandCarryOverlayView: View {
    @ObservedObject var model: IslandCarryOverlayModel
    let key: String
    let frame: CGRect

    private static let green = Color(hex: "#30D158")

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ring
            if let flight = model.flight {
                TimelineView(.animation) { context in
                    flying(flight, at: context.date)
                }
                // There whole from its first frame: it takes over from an island
                // that is gone in the same one, and the tag's fade is not its.
                .transition(.identity)
            }
            if let hint = model.hint, frame.contains(CGPoint(x: model.hand.midX, y: model.hand.midY)) {
                pill(hint).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.hint)
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    // MARK: – Where a copy can go

    private var ring: some View {
        let can = model.open.contains(key), hot = model.hot == key
        return RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Self.green.opacity(hot ? 1 : 0.45), lineWidth: hot ? 4 : 2.5)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Self.green.opacity(hot ? 0.35 : 0), lineWidth: 26)
                    .blur(radius: 22))
            .opacity(can ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: can)
            .animation(.easeOut(duration: 0.15), value: hot)
    }

    // MARK: – The line under the hand

    private func pill(_ hint: IslandCarryOverlayModel.Hint) -> some View {
        let hand = local(model.hand)
        // Under the island, or over it where there is nothing under it.
        let below = hand.maxY + 12 + 24 < frame.height
        return Group {
            switch hint {
            case .hold:       Text("Hold ⌥ to duplicate")
            case .everywhere: Text("Already on every display")
            case .here:       Text("Let go to duplicate here")
            case .elsewhere:  Text("Take it to another display")
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(hint == .here ? Color(hex: "#E8FFF0") : Color(hex: "#CFD6E4"))
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color(hex: "#12141B").opacity(0.92)))
        .overlay(Capsule().strokeBorder(hint == .here ? Self.green : Color.white.opacity(0.14), lineWidth: 1))
        .fixedSize()
        .offset(y: (hand.height / 2 + 12 + 12) * (below ? 1 : -1))
        .animation(IslandMotion.carryMorph, value: hand.height)
        .position(x: min(max(hand.midX, 110), frame.width - 110), y: hand.midY)
    }

    // MARK: – The halves

    private func flying(_ flight: IslandCarryOverlayModel.Flight, at now: Date) -> some View {
        let (handOnScreen, step) = flight.frame(at: now)
        let hand = local(handOnScreen), home = local(flight.home), half = local(step.half)
        // What the flying half joins on to, or comes out of.
        let other: CGRect? = flight.kind == .homeward ? (flight.joins ? home : nil) : hand
        return ZStack(alignment: .topLeading) {
            Color.clear
            if flight.kind == .homeward {
                MessageLightFlight(shape: Self.outline(half, of: flight, home: home, settled: Self.late(step.home)),
                                   now: now.timeIntervalSinceReferenceDate)
                    .offset(x: half.minX, y: half.minY)
            }
            if let other, step.neck > 0.5 {
                goo(flight, step: step, half: half, other: other, home: home)
            } else {
                Self.shape(half, of: flight, home: home, settled: Self.late(step.home))
                    .fill(Color.black)
            }

            // What it holds goes with the half, and never past its edge.
            let settled = Self.late(step.home)
            ZStack(alignment: .topLeading) {
                Color.clear
                snow(flight, half: half, home: home, settled: settled)
                contents(of: flight.carried, in: half, fits: flight.turns)
                    .opacity(flight.turns ? max(0, 1 - Double(step.home) * 1.6) : 1)
                // The other shape's only appear once the half is nearly it.
                if flight.turns {
                    contents(of: flight.resting, in: half, fits: true)
                        .opacity(Double(settled))
                }
            }
            .clipShape(Self.shape(half, of: flight, home: home, settled: settled))
        }
    }

    /// The characters and what the island keeps beside them, at the size they
    /// rest at, or as much smaller as the half still has to grow.
    private func contents(of model: IslandReplicaModel, in half: CGRect, fits: Bool) -> some View {
        let size = model.layout?.footprint ?? half.size
        // A tab in the hand is its body alone, without its shoulders.
        let loose = model.layout?.form == .tab && model.layout?.square == nil
        let tall = max(1, size.height - (loose ? 2 * IslandTabLayout.earRadius : 0))
        let fit = fits ? min(1, half.width / max(1, size.width), half.height / tall) : 1
        return IslandReplicaView(model: model, state: AppState.shared, bare: true)
            .frame(width: size.width, height: size.height)
            .scaleEffect(fit)
            .position(x: half.midX, y: half.midY)
    }

    /// The bar's bank lies along the floor of whatever is flying; a tab's own
    /// gathers at its foot as it docks.
    private func snow(_ flight: IslandCarryOverlayModel.Flight, half: CGRect, home: CGRect,
                      settled: CGFloat) -> some View {
        let docked = 1 - Double(Self.gap(half, of: flight, home: home, settled: settled) / IslandPlacement.loose)
        // A tab's floor is its body's, above the shoulder growing under it.
        let tall = max(0, half.height - (flight.isTab ? IslandTabLayout.earRadius * settled : 0))
        return ZStack(alignment: .topLeading) {
            Color.clear
            IslandReplicaSnow(state: AppState.shared, width: half.width, height: tall)
                .opacity(flight.isTab ? 1 - docked : 1)
                .position(x: half.midX, y: half.minY + tall / 2)
            if flight.isTab {
                IslandReplicaSnow(state: AppState.shared, width: flight.home.width, height: flight.home.height,
                                  foot: flight.square)
                    .opacity(docked)
                    .position(x: half.midX, y: half.maxY - flight.home.height / 2)
            }
        }
    }

    /// Two black shapes through a blur and a hard threshold: near enough to
    /// each other they share an outline, which is the neck.
    ///
    /// Only while there is a neck. A canvas is drawn a frame after it is moved,
    /// so its box keeps to what does not move under it: the hand while a half
    /// comes out of it, the display otherwise.
    private func goo(_ flight: IslandCarryOverlayModel.Flight, step: IslandMitosisMotion.Frame,
                     half: CGRect, other: CGRect, home: CGRect) -> some View {
        let box: CGRect
        if flight.kind == .split {
            let reach = other.height * 3 + 30
            let width = max(other.width, home.width) + reach * 2, height = max(other.height, home.height) + reach * 2
            box = CGRect(x: other.midX - width / 2, y: other.midY - height / 2, width: width, height: height)
        } else {
            box = CGRect(origin: .zero, size: frame.size)
        }
        return Canvas { context, _ in
            context.addFilter(.alphaThreshold(min: 0.5, color: .black))
            context.addFilter(.blur(radius: 6))
            context.drawLayer { layer in
                layer.translateBy(x: -box.minX, y: -box.minY)
                layer.fill(Self.shape(half, of: flight, home: home, settled: Self.late(step.home)), with: .color(.black))
                layer.fill(Self.shape(other, of: flight, home: home, settled: flight.kind == .homeward ? 1 : 0), with: .color(.black))
                var neck = Path()
                neck.move(to: CGPoint(x: other.midX, y: other.midY))
                neck.addLine(to: CGPoint(x: half.midX, y: half.midY))
                layer.stroke(neck, with: .color(.black), style: StrokeStyle(lineWidth: step.neck, lineCap: .round))
            }
        }
        .frame(width: box.width, height: box.height)
        .position(x: box.midX, y: box.midY)
    }

    /// 0 until the half is most of the way home, then up to 1.
    private static func late(_ k: CGFloat) -> CGFloat { min(1, max(0, (k - 0.75) / 0.25)) }

    /// The island's silhouette on its way home: out in the open at 0, and at 1
    /// exactly the island that rests there, so nothing changes as it takes over.
    private static func shape(_ r: CGRect, of flight: IslandCarryOverlayModel.Flight, home: CGRect,
                              settled k: CGFloat) -> Path {
        outline(r, of: flight, home: home, settled: k).path(in: r).offsetBy(dx: r.minX, dy: r.minY)
    }

    private static func outline(_ r: CGRect, of flight: IslandCarryOverlayModel.Flight, home: CGRect,
                                settled k: CGFloat) -> IslandShape {
        IslandShape(width: r.width, height: r.height, cornerRadius: IslandConst.roundedCorner, topRadius: 0,
                    square: flight.square, shoulder: flight.isTab ? k : 0, ears: flight.isTab ? 0 : k,
                    gap: gap(r, of: flight, home: home, settled: k))
    }

    /// How far it still is off its bezel, up to `IslandPlacement.loose`: its
    /// ears are for the edge they touch, not for the air on the way there.
    private static func gap(_ r: CGRect, of flight: IslandCarryOverlayModel.Flight, home: CGRect,
                            settled k: CGFloat) -> CGFloat {
        let off: CGFloat
        switch flight.square {
        case .top:    off = r.minY - home.minY
        case .bottom: off = home.maxY - r.maxY
        case .left:   off = r.minX - home.minX
        case .right:  off = home.maxX - r.maxX
        case nil:     off = IslandPlacement.loose
        }
        return max(IslandPlacement.loose * (1 - k), min(IslandPlacement.loose, abs(off)))
    }

    /// AppKit screen coordinates into this panel's, y-down.
    private func local(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX - frame.minX, y: frame.maxY - r.maxY, width: r.width, height: r.height)
    }
}
