import AppKit
import SwiftUI

/// Mochi at rest on the displays the live island is not on — in "every
/// display", or on the displays ticked in "custom".
///
/// There is exactly one live island: it owns every view, the drop zone, the
/// event monitors and the sounds, and it goes to the display the pointer is on.
/// These are the others, the resting island and nothing more, so several cost
/// no more than their drawing — and nothing at all while they are hidden.
///
/// Resting copies existed once before and were taken out because they did not
/// answer the mouse: something shaped like the island that never opens reads as
/// broken. These answer. The live island moves to the pointer's display as soon
/// as the pointer gets there, so a copy is rarely under a hand at all; when it
/// is — the live island held open on another display — a click on it brings the
/// live island over and opens it there.
@MainActor
final class IslandReplicas {
    /// By runtime id: the two Samsungs on this Mac share a UUID, never an id.
    private var byScreen: [CGDirectDisplayID: IslandReplicaController] = [:]

    /// One resting island on each of `screens`, and none anywhere else.
    func sync(resting screens: [NSScreen], running: Bool) {
        var wanted: [CGDirectDisplayID: NSScreen] = [:]
        if running {
            for screen in screens {
                if let id = IslandDisplays.runtimeID(for: screen) { wanted[id] = screen }
            }
        }
        for (id, replica) in byScreen where wanted[id] == nil {
            replica.close()
            byScreen[id] = nil
        }
        for (id, screen) in wanted {
            if let replica = byScreen[id] {
                replica.place(on: screen)
            } else {
                let replica = IslandReplicaController(screen: screen)
                byScreen[id] = replica
                replica.show()
            }
        }
    }

    /// The displays that have one.
    var screens: [CGDirectDisplayID: NSScreen] { byScreen.mapValues(\.screen) }

    subscript(id: CGDirectDisplayID) -> IslandReplicaController? { byScreen[id] }

    /// A position changed: each copy goes to its display's own spot.
    func relayout() {
        for replica in byScreen.values { replica.relayout() }
    }
}

@MainActor
final class IslandReplicaController {
    private let panel: NSPanel
    private let model = IslandReplicaModel()
    private(set) var screen: NSScreen
    private var covered: NSRect?

    init(screen: NSScreen) {
        self.screen = screen
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        // As small as the resting island, so taking the mouse takes nothing
        // from anything beside it.
        panel.ignoresMouseEvents = false

        let click = IslandReplicaClickView(frame: .zero)
        click.onClick = { [weak self] in
            if self?.covered == nil { self?.summon() }
        }
        click.onMenu = { [weak self] in
            guard let self, self.covered == nil else { return }
            IslandDisplayMenu.show(for: self.screen)
        }
        let host = NSHostingView(rootView: IslandReplicaView(model: model, state: AppState.shared))
        host.autoresizingMask = [.width, .height]
        click.addSubview(host)
        panel.contentView = click
        relayout()
    }

    func place(on screen: NSScreen) {
        self.screen = screen
        relayout()
    }

    /// Puts the copy where this display keeps its island.
    func relayout() {
        let (frame, layout) = Self.resting(on: screen)
        panel.setFrame(covered ?? frame, display: false)
        model.update(layout)
    }

    /// Another window draws the island on this display, at `rect`, for as long
    /// as this is not nil (`NewYearCopy`). This one shows nothing meanwhile,
    /// and keeps the clicks on that from reaching what is behind it.
    func cover(_ rect: NSRect?) {
        guard covered != rect else { return }
        covered = rect
        model.cover(rect != nil)
        relayout()
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
    }

    /// Where the resting island is on `screen` — AppKit coordinates — and how
    /// it is drawn there.
    static func resting(on screen: NSScreen) -> (frame: NSRect, layout: IslandReplicaModel.Layout) {
        let geometry = IslandWindowController.screenGeometry(for: screen)
        let metrics = IslandWindowController.metrics(for: geometry)
        let (size, work) = IslandWindowController.layout(of: screen)
        let position = AppState.shared.position(for: IslandDisplays.key(for: screen))
        let anchor = IslandAnchor.resolve(position, areaW: work.width, areaH: work.height, metrics: metrics)
        // The compact footprint: the most of the screen a resting island takes.
        // A hidden one is drawn inside it, against its bezel.
        let rest = IslandAnchor.restingRect(position, screen: size, work: work, metrics: metrics, rules: .mac)
        let f = screen.frame
        let frame = NSRect(x: f.minX + rest.minX, y: f.maxY - rest.maxY,
                           width: rest.width, height: rest.height)
        let home = anchor.dock == nil && anchor.free == nil && anchor.edge == .top && anchor.align == .centre
        return (frame, IslandReplicaModel.Layout(
            geometry: geometry,
            form: IslandAnchor.form(anchor),
            square: IslandAnchor.squareEdge(anchor),
            hug: anchor.hug,
            inNotch: geometry.hasNotch && home,
            footprint: rest.size))
    }

    func show() { panel.orderFrontRegardless() }

    /// Always called before the controller is dropped. Deliberately not a
    /// `deinit`: `deinit` on a `@MainActor` class is not guaranteed to run on
    /// the main actor, so taking the panel away there would mean either a hop
    /// or a trap during teardown.
    func close() { panel.orderOut(nil) }

    private func summon() {
        AppDelegate.shared?.summonIsland(to: screen)
    }
}

/// Where a copy is and what shape it takes. Its own object, so a copy redraws
/// when its display's position changes without anything on `AppState` doing so.
@MainActor
final class IslandReplicaModel: ObservableObject {
    struct Layout: Equatable {
        var geometry: IslandScreenGeometry
        var form: IslandAnchor.Form
        var square: IslandAnchor.Bezel?
        var hug: IslandAnchor.Edge?
        var inNotch: Bool
        var footprint: CGSize
    }

    @Published private(set) var layout: Layout?
    @Published private(set) var isCovered = false

    func cover(_ covered: Bool) { isCovered = covered }

    func update(_ layout: Layout) {
        if self.layout != layout { self.layout = layout }
    }
}

/// Takes every click on the copy, before SwiftUI does.
final class IslandReplicaClickView: NSView {
    var onClick: (() -> Void)?
    /// A right-click, or the control-click that is one on a trackpad.
    var onMenu: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { onMenu?() } else { onClick?() }
    }
    override func rightMouseDown(with event: NSEvent) { onMenu?() }
}

/// The resting island, drawn on its own: the shape, Mochi, and what the compact
/// bar keeps on its right. Never the cards, which belong to the live island.
struct IslandReplicaView: View {
    @ObservedObject var model: IslandReplicaModel
    @ObservedObject var state: AppState
    /// Without the black and the snow on its floor: something else draws the
    /// shape, and moves it.
    var bare = false
    /// Mochi is drawn, and moved, by something else as well.
    var withoutMochi = false
    @ObservedObject private var hydration = HydrationStore.shared
    /// Started or stopped from the ring, nothing else here would change.
    @ObservedObject private var timer = FocusTimer.shared

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let layout = model.layout, state.isEnabled, !model.isCovered {
                resting(layout)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func resting(_ layout: IslandReplicaModel.Layout) -> some View {
        // A copy rests the way the live island would: open over there means
        // compact here, which is what it folds back to.
        let mode: IslandMode = state.mode == .expanded ? .compact : state.mode
        let (w, h) = islandSize(mode: mode, view: .overview,
                                nw: layout.geometry.width, nh: layout.geometry.height,
                                form: layout.form, tabSlots: state.tabSlots.count)
        let W = layout.footprint.width, H = layout.footprint.height
        // Against the bezel the footprint is pressed to.
        let x: CGFloat = layout.form == .tab
            ? (layout.square == .left ? 0 : W - w)
            : (W - w) / 2
        let y: CGFloat = layout.form == .tab ? (H - h) / 2
            : layout.hug == .top ? 0 : layout.hug == .bottom ? H - h : (H - h) / 2
        let (cx, cy, diameter, opacity) = botPosition(
            mode: mode, view: .overview, islandW: w, islandH: h, uploadProgress: 0,
            hasNotch: layout.inNotch, tabMochiSlot: state.tabMochiSlot)
        let resting = IslandRestingLayout(width: w, height: h)

        // Hidden in a notch, there is nothing to see — and nothing to draw.
        if !(mode == .hidden && layout.inNotch) {
            ZStack(alignment: .topLeading) {
                // A resting tab with its shoulders, a bar with its ears, as
                // the live island rests; the hidden strip has neither.
                let tab = layout.form == .tab && mode == .compact
                let shape = IslandShape(width: w, height: h, cornerRadius: IslandConst.roundedCorner,
                                        topRadius: 0, square: layout.square,
                                        shoulder: tab ? 1 : 0,
                                        ears: layout.square != nil && !tab && mode != .hidden ? 1 : 0)
                shape.fill(Color.black).opacity(bare ? 0 : 1)
                // A message sent from the live island lights this one too.
                SendGlowWash(width: w, height: h)
                    .mask { ZStack { shape.fill(); shape.fill(); shape.fill() } }
                // The snow the live island wears. A tab's is the very same
                // snow, so it carries on as the pointer takes the live island
                // from one display to another; a bar's is its bank, settled.
                if !bare && mode != .hidden {
                    IslandReplicaSnow(state: state, width: w, height: h, foot: tab ? layout.square : nil)
                        .clipShape(shape)
                        .allowsHitTesting(false)
                }
                // A tab wearing a chosen character draws that one in Mochi's
                // slot below, as the live island does.
                let wearsOther = layout.form == .tab && mode == .compact
                    && state.tabCharacter != AppState.tabCharacterAutomatic
                if opacity > 0, diameter > 0, !state.hideCharacters || mode == .compact, !wearsOther, !withoutMochi {
                    BotCanvasView(state: state, passive: true)
                        .frame(width: diameter / 0.6, height: diameter / 0.6)
                        .position(x: cx, y: cy)
                        .allowsHitTesting(false)
                }
                if mode == .compact {
                    Group {
                        if layout.form == .tab {
                            IslandTabContent(state: state, hydration: hydration, passive: true)
                        } else if timer.isEngaged {
                            CompactTimerBadge(narrow: resting.isVertical)
                                .frame(maxWidth: resting.isVertical ? w - 4 : CompactTimerBadge.reach)
                                .position(x: resting.isVertical ? resting.contentCenter.x
                                            : w - CompactTimerBadge.reach / 2,
                                          y: resting.isVertical ? resting.contentCenter.y : h / 2)
                        } else if hydration.enabled && hydration.awaiting {
                            CompactHydrationCue(level: hydration.level)
                                .position(x: resting.contentCenter.x, y: resting.contentCenter.y)
                        } else if !state.hideCharacters {
                            CompactMiniGrid(state: state)
                                .scaleEffect(resting.miniGridScale)
                                .position(x: resting.contentCenter.x, y: resting.contentCenter.y)
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
            .frame(width: w, height: h, alignment: .topLeading)
            .offset(x: x, y: y)
            .animation(IslandMotion.forGrowing(mode == .compact), value: mode)
        }
    }
}

/// The snow of a resting island, in season: a bar's bank, or what has gathered
/// at the foot of a tab docked on `foot`.
struct IslandReplicaSnow: View {
    @ObservedObject var state: AppState
    let width: CGFloat
    let height: CGFloat
    var foot: IslandAnchor.Bezel? = nil

    var body: some View {
        ZStack(alignment: .topLeading) {
            if state.islandSnow && IslandSnowLayer.seasonOpen() {
                if let foot {
                    IslandSnowFootLayer(state: state, mirrored: foot == .right)
                } else {
                    IslandSnowCanvas(width: width, snow: IslandSnow())
                        .frame(width: width, height: height, alignment: .bottomLeading)
                    IslandSnowfallLayer(state: state, width: width, height: height)
                }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }
}
