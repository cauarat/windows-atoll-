import AppKit
import SwiftUI

/// The turn of the year on a display the live island is not on: the island that
/// rests there opens, counts, tells and folds with the live one, in its own
/// place, with its own light and its own fireworks.
///
/// Only a picture. The resting island (`IslandReplicaController`) steps aside
/// for it, and still takes the clicks. Made as the showing opens and gone once
/// it has folded: nothing of it is there on any other day.
@MainActor
final class NewYearCopy {
    private let id: CGDirectDisplayID
    private var screen: NSScreen
    private let model: NewYearCopyModel
    private let panel: NSPanel
    private let overlay = NewYearOverlay()
    /// When it began to fold.
    private var folded: Double?

    /// On screen at once, drawn as the island rests there.
    init(on screen: NSScreen, id: CGDirectDisplayID, resting: IslandMode) {
        self.id = id
        self.screen = screen
        let at = Self.spot(on: screen)
        model = NewYearCopyModel(at, resting: resting)
        panel = NSPanel(contentRect: at.panel, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        let model = model
        let host = NSHostingView(rootView: Localizing {
            NewYearCopyView(copy: model, state: AppState.shared).accessibilityHidden(true)
        })
        host.sizingOptions = []
        panel.contentView = host
        panel.setFrame(at.panel, display: false)
        host.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        panel.orderFrontRegardless()
        cover()
    }

    private static func spot(on screen: NSScreen) -> NewYearCopyModel.Spot {
        let stage = IslandWindowController.newYearStage(on: screen)
        let (frame, layout) = IslandReplicaController.resting(on: screen)
        let f = stage.screen, w = stage.window
        return .init(stage: stage, layout: layout,
                     rest: CGRect(x: frame.minX - f.minX - w.minX, y: f.maxY - frame.maxY - w.minY,
                                  width: frame.width, height: frame.height))
    }

    /// The resting island steps aside, and holds the card's place for the mouse.
    private func cover() {
        let f = model.spot.stage.screen, card = model.spot.stage.card(model.height)
        AppDelegate.shared?.replicas[id]?.cover(NSRect(x: f.minX + card.minX, y: f.maxY - card.maxY,
                                                       width: card.width, height: card.height))
    }

    private func light(_ show: NewYearRules.Show) {
        let stage = model.spot.stage
        overlay.open(stage, show, NewYear.sparks(stage, show, id))
    }

    /// `still`: the showing was on already when this display came.
    func open(_ show: NewYearRules.Show, grown: Bool = false, still: Bool = false) {
        model.open(height: grown ? NewYearRules.grown : NewYearRules.closed, still: still)
        cover()
        light(show)
    }

    func grow() {
        guard folded == nil else { return }
        model.grow()
        cover()
    }

    func fold() {
        guard folded == nil else { return }
        folded = NewYear.now
        model.fold(to: AppState.shared.mode == .expanded ? .compact : AppState.shared.mode)
    }

    /// Displays were rearranged, or this one keeps its island somewhere else.
    func place(on screen: NSScreen, _ show: NewYearRules.Show?) {
        self.screen = screen
        let at = Self.spot(on: screen)
        if at != model.spot {
            model.place(at)
            panel.setFrame(at.panel, display: false)
            if NewYear.shared.isMoving, let show { light(show) }
        }
        cover()
    }

    /// The light and the fireworks are over: folds if it has not, and leaves
    /// the display to the island that rests there.
    func settle(_ done: @escaping @MainActor () -> Void) {
        fold()
        overlay.close()
        let wait = max(0, (folded ?? 0) + NewYearRules.folding - NewYear.now)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [self] in
            close()
            done()
        }
    }

    func close() {
        overlay.close()
        AppDelegate.shared?.replicas[id]?.cover(nil)
        // Under this one for an instant, rather than nothing at all.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [panel] in
            panel.orderOut(nil)
            panel.contentView = nil
        }
    }
}

/// What moves on it, each on the spring the live island has for the same.
@MainActor
final class NewYearCopyModel: ObservableObject {
    struct Spot: Equatable {
        var stage: NewYear.Stage
        var layout: IslandReplicaModel.Layout
        /// The resting island's window, in this one.
        var rest: CGRect
        /// This window, as AppKit places it.
        var panel: NSRect {
            NSRect(x: stage.screen.minX + stage.window.minX, y: stage.screen.maxY - stage.window.maxY,
                   width: stage.window.width, height: stage.window.height)
        }
    }

    @Published private(set) var spot: Spot
    @Published private(set) var isOpen = false
    @Published private(set) var size: CGSize
    /// What the card's contents keep while the shape folds over them.
    @Published private(set) var foldSize: CGSize?
    /// How it rests: a bar or a tab, or hidden.
    @Published private(set) var resting: IslandMode
    private(set) var height = NewYearRules.closed

    init(_ spot: Spot, resting: IslandMode) {
        self.spot = spot
        self.resting = resting
        size = Self.rest(spot.layout, resting)
    }

    var isTab: Bool { spot.layout.form == .tab }

    static func rest(_ layout: IslandReplicaModel.Layout, _ mode: IslandMode) -> CGSize {
        let (w, h) = islandSize(mode: mode, view: .overview, nw: layout.geometry.width, nh: layout.geometry.height,
                                form: layout.form, tabSlots: AppState.shared.tabSlots.count)
        return CGSize(width: w, height: h)
    }

    private func turn(_ open: Bool, _ to: CGSize, still: Bool = false) {
        let motion = IslandMotion.modeChange(shrinking: !open, travel: max(abs(to.width - size.width), abs(to.height - size.height)),
                                             onTab: isTab)
        withAnimation(still ? nil : motion) {
            isOpen = open
            size = to
        }
    }

    func open(height: Double, still: Bool) {
        self.height = height
        turn(true, CGSize(width: NewYearRules.width, height: height), still: still)
    }

    func grow() {
        height = NewYearRules.grown
        withAnimation(NewYear.growing) { size.height = height }
    }

    func fold(to mode: IslandMode) {
        foldSize = size
        resting = mode
        turn(false, Self.rest(spot.layout, mode))
    }

    func place(_ spot: Spot) {
        self.spot = spot
        if !isOpen { size = Self.rest(spot.layout, resting) }
    }
}

/// Drawn as `IslandContainer` draws the live one, in the same order.
struct NewYearCopyView: View {
    @ObservedObject var copy: NewYearCopyModel
    @ObservedObject var state: AppState

    var body: some View {
        let w = copy.size.width, h = copy.size.height
        let place = copy.spot.stage.placement, outline = outline(w, h)
        ZStack(alignment: .topLeading) {
            Color.clear
            if state.isEnabled {
                IslandSeat(shape: outline, placement: place) { outline, _ in
                    Color.clear
                        .frame(width: outline.width, height: outline.height)
                        .modifier(NewYearLightHalo(shape: outline, on: copy.spot.stage))
                    outline.fill(Color.black)
                }
                island(w, h, outline).islandRide(CGSize(width: w, height: h), place)
                // What the island holds at rest stays where it rests, and on the
                // black: a long tab is taller than the card.
                ZStack(alignment: .topLeading) {
                    Color.clear
                    if !copy.isOpen, copy.resting != .hidden {
                        CopyRest(layout: copy.spot.layout, state: state)
                            .frame(width: copy.spot.rest.width, height: copy.spot.rest.height)
                            .offset(x: copy.spot.rest.minX, y: copy.spot.rest.minY)
                            .transition(copy.isTab
                                ? .asymmetric(
                                    insertion: AnyTransition.opacity.animation(
                                        .easeOut(duration: IslandMotion.tabContentFadeIn).delay(IslandMotion.tabContentDelay)),
                                    removal: AnyTransition.opacity.animation(.easeOut(duration: 0.1)))
                                : AnyTransition.opacity.animation(.easeInOut(duration: 0.25)))
                    }
                }
                .mask { IslandSeat(shape: outline, placement: place) { outline, _ in outline.fill() } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var hidden: Bool { !copy.isOpen && copy.resting == .hidden }

    private func outline(_ w: CGFloat, _ h: CGFloat) -> IslandShape {
        let square = copy.spot.layout.square
        let shoulder: CGFloat = copy.isTab && !copy.isOpen && !hidden ? 1 : 0
        return IslandShape(width: w, height: h,
                           cornerRadius: copy.isOpen ? IslandConst.expandedCorner : IslandConst.roundedCorner,
                           topRadius: 0, square: square, shoulder: shoulder,
                           ears: square != nil && !hidden && shoulder == 0 ? 1 : 0,
                           gap: square == nil ? IslandPlacement.loose : 0)
    }

    /// All that goes on the black.
    private func island(_ w: CGFloat, _ h: CGFloat, _ outline: IslandShape) -> some View {
        let open = copy.isOpen, tab = copy.isTab
        return ZStack(alignment: .topLeading) {
            if state.islandSnow, IslandSnowLayer.seasonOpen(), !hidden {
                snow(w, h, outline, lying: !tab || open, shoulder: outline.shoulder,
                     reach: outline.square == .bottom && outline.ears > 0 ? IslandTabLayout.bezelEar : 0)
            }
            card(w, h, outline)
            IslandSnowfallLayer(state: state, width: w, height: h, foot: tab && !open)
                .clipShape(outline)
            mochi(w, h)
        }
        .frame(width: w, height: h, alignment: .topLeading)
    }

    /// The bank on the floor of a bar or a card, and what blows in at the foot
    /// of a tab.
    @ViewBuilder
    private func snow(_ w: CGFloat, _ h: CGFloat, _ outline: IslandShape, lying: Bool, shoulder: CGFloat,
                      reach: CGFloat) -> some View {
        let right = copy.spot.layout.square == .right
        IslandSnowCanvas(width: w + 2 * reach, snow: IslandSnow())
            .pastFloor()
            // The fade alone: told of the width too, the bank narrowed ahead of the
            // folding card and left a bare corner by the bezel.
            .animation(.easeInOut(duration: 0.2)) { $0.opacity(lying ? 1 : 0) }
            .frame(width: w + 2 * reach, height: IslandSnowCanvas.band, alignment: .bottomLeading)
            .modifier(IslandSnowFloor(y: h - IslandTabLayout.earRadius * shoulder))
            .clipShape(outline.offset(x: reach))
            .offset(x: -reach)
        if copy.isTab {
            IslandSnowFootLayer(state: state, mirrored: right, shown: !lying)
                .modifier(IslandFootFit(shape: outline, mirrored: right))
        }
    }

    private func card(_ w: CGFloat, _ h: CGFloat, _ outline: IslandShape) -> some View {
        let open = copy.isOpen, tab = copy.isTab
        // At rest in a tab, laid out as it will be opened: it grows with the card.
        let size = copy.foldSize ?? CGSize(width: tab ? NewYearRules.width : w, height: open || !tab ? h : NewYearRules.closed)
        return NewYearCardView(state: state, copy: .init(isTab: tab, isOpen: open))
            .padding(EdgeInsets(top: NewYearCardView.above, leading: NewYearCardView.beside,
                                bottom: NewYearCardView.below, trailing: NewYearCardView.beside))
            .frame(width: size.width, height: size.height)
            .opacity(open || tab ? 1 : 0)
            .animation(open ? (tab ? IslandMotion.tabOpen : IslandMotion.open)
                            : .easeOut(duration: IslandMotion.contentFadeOut), value: open)
            .modifier(IslandCardFit(shape: outline, top: 0, lead: tab || open ? 0 : (w - size.width) / 2,
                                    full: tab ? size : nil, tab: IslandTabLayout.size(slots: state.tabSlots.count)))
    }

    /// He leaves his place for the card's own, who wears the hat.
    @ViewBuilder
    private func mochi(_ w: CGFloat, _ h: CGFloat) -> some View {
        let open = copy.isOpen, tab = copy.isTab
        let (cx, cy, diameter, opacity) = botPosition(
            mode: open ? .expanded : copy.resting, view: open ? .newYear : .overview, islandW: w, islandH: h,
            uploadProgress: 0, hasNotch: copy.spot.layout.inNotch, tabMochiSlot: state.tabMochiSlot)
        let settling: Animation = tab ? IslandMotion.tabClose : .spring(response: 0.5, dampingFraction: 0.72)
        if !tab || state.tabCharacter == AppState.tabCharacterAutomatic && state.tabMochiSlot != nil {
            BotCanvasView(state: state, passive: true)
                .frame(width: diameter / 0.6, height: diameter / 0.6)
                .opacity(opacity)
                .position(x: cx, y: cy)
                .animation(settling, value: cx)
                .animation(settling, value: cy)
                .animation(settling, value: diameter)
                .mask(alignment: .topLeading) { Rectangle().frame(width: w, height: h) }
        }
    }
}

/// The resting island without its black, its snow and Mochi.
private struct CopyRest: View {
    @StateObject private var model = IslandReplicaModel()
    let layout: IslandReplicaModel.Layout
    @ObservedObject var state: AppState

    init(layout: IslandReplicaModel.Layout, state: AppState) {
        self.layout = layout
        self.state = state
        let model = IslandReplicaModel()
        model.update(layout)
        _model = StateObject(wrappedValue: model)
    }

    var body: some View {
        IslandReplicaView(model: model, state: state, bare: true, withoutMochi: true)
            .onChange(of: layout) { _, new in model.update(new) }
    }
}
