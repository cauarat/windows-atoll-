import AppKit
import SwiftUI

/// The places a carried island can be let go of to land somewhere exact, drawn
/// over the display under the pointer — the way Wispr Flow shows where its bar
/// can go while you drag it.
///
/// Panels of their own rather than part of the island's: the island's panel is
/// moving with the hand, and these stay put on the screen. One for each
/// display, made at the press: a single one had to be resized from display to
/// display in the middle of a carry, and showed what it held on the last one.
/// They are on screen only for the length of a carry, so they cost nothing the
/// rest of the time.
@MainActor
final class IslandDropZonesController {
    @MainActor
    private final class Display {
        let panel: NSPanel
        let model = IslandDropZonesModel()
        var isUp = false
        /// Which fade an `orderOut` belongs to: shown again since, it is stale.
        var generation = 0

        init(panel: NSPanel) { self.panel = panel }
    }

    private var displays: [CGDirectDisplayID: Display] = [:]

    /// The pointer went down on an island of this size: what a carry will show
    /// is made now, so that its first frame is not spent making it.
    func ready(island: CGSize) {
        let screens = NSScreen.screens
        let ids = Set(screens.compactMap { IslandDisplays.runtimeID(for: $0) })
        for (id, display) in displays where !ids.contains(id) {
            display.panel.orderOut(nil)
            displays[id] = nil
        }
        for screen in screens {
            guard let display = display(for: screen), !display.isUp else { continue }
            display.model.lift(width: island.width)
        }
    }

    /// Shows the zones on `screen`, with `hot` — the one under the pointer —
    /// lit, and where `island` lands in it. Everything is y-down from that
    /// screen's top-left. True when the zones have just come up.
    @discardableResult
    func show(on screen: NSScreen, zones: [IslandAnchor.DropZone], hot: IslandAnchor.DropZone?,
              pointer: CGPoint, metrics: IslandAnchor.Metrics, work: CGRect, island: CGRect) -> Bool {
        guard let display = display(for: screen) else { return false }
        for other in displays.values where other !== display { fade(other) }

        var mark: IslandLandingMark? = nil
        switch hot?.kind {
        case .preset(let name)?:
            mark = IslandLandingMark(rect: hot?.landing ?? .zero, isTab: false,
                                     bezel: IslandAnchor.edge(of: name) == .top ? .top : .bottom)
        case .dock(let side)?:
            var rect = hot?.landing ?? .zero
            // A side lands where the pointer is along it, not at its middle.
            if work.height > 0 {
                let half = metrics.tab.height / 2
                rect.origin.y = min(max(pointer.y, work.minY + half), work.maxY - half) - half
            }
            mark = IslandLandingMark(rect: rect, isTab: true, bezel: side == .left ? .left : .right)
        case nil:
            break
        }
        display.model.update(zones: zones, hot: hot.flatMap { h in zones.firstIndex(of: h) },
                             mark: mark, island: island)
        guard !display.isUp else { return false }
        display.isUp = true
        display.generation += 1
        display.panel.orderFrontRegardless()
        withAnimation(.easeOut(duration: 0.15)) { display.model.shown = true }
        return true
    }

    /// Let go over a display: the zones go at once, and the outline stays until
    /// the island has arrived in it.
    func land() {
        for display in displays.values {
            display.model.land()
            fade(display, after: IslandMotion.tabMorphDuration)
        }
    }

    /// The carry came to nothing here.
    func hide() {
        for display in displays.values where display.isUp {
            display.model.aimed = false
            fade(display)
        }
    }

    private func fade(_ display: Display, after seconds: Double = 0.18) {
        guard display.isUp else { return }
        display.isUp = false
        display.generation += 1
        let generation = display.generation
        withAnimation(.easeOut(duration: 0.15)) { display.model.shown = false }
        if seconds < IslandMotion.tabMorphDuration { display.model.aimed = false }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard generation == display.generation else { return }
            display.panel.orderOut(nil)
        }
    }

    private func display(for screen: NSScreen) -> Display? {
        guard let id = IslandDisplays.runtimeID(for: screen) else { return nil }
        let display = displays[id] ?? makeDisplay()
        displays[id] = display
        if display.panel.frame != screen.frame { display.panel.setFrame(screen.frame, display: false) }
        return display
    }

    private func makeDisplay() -> Display {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        // Over the menu bar, under the island being carried across it.
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        // The zones do their own fading, and AppKit's on top of it held them back.
        p.animationBehavior = .none
        let display = Display(panel: p)
        p.contentView = NSHostingView(rootView: IslandDropZonesView(model: display.model))
        return display
    }
}

/// The spot an island lands on: its own silhouette there.
struct IslandLandingMark: Equatable {
    var rect: CGRect
    var isTab: Bool
    var bezel: IslandAnchor.Bezel

    /// The same for every spot along one strip, and different for each place.
    var place: String { isTab ? bezel.rawValue : "\(rect)" }

    /// The island's silhouette there, ears and shoulders with it, from its own
    /// top left corner.
    @MainActor
    var outline: Path { IslandLandingOutline.outline(self) }
}

/// What the zones panel draws. Its own object, not `AppState`: it changes at
/// the pointer's rate for as long as a carry lasts, and nothing else needs it.
@MainActor
final class IslandDropZonesModel: ObservableObject {
    @Published private(set) var zones: [IslandAnchor.DropZone] = []
    @Published private(set) var hot: Int?
    /// Kept after the pointer leaves it, to fade out where it was.
    @Published private(set) var mark: IslandLandingMark?
    @Published var aimed = false
    /// Counts the times the pointer has come to a place to land.
    @Published private(set) var visit = 0
    /// How far the island is from the mark, centre to centre, and how wide.
    @Published private(set) var distance: CGFloat = 0
    @Published private(set) var width: CGFloat = 0
    @Published private(set) var landed = false
    @Published var shown = false

    func lift(width: CGFloat) {
        landed = false
        aimed = false
        self.width = width
    }

    func update(zones: [IslandAnchor.DropZone], hot: Int?, mark: IslandLandingMark?, island: CGRect) {
        if self.zones != zones { self.zones = zones }
        if self.hot != hot { self.hot = hot }
        if landed { landed = false }
        if width != island.width { width = island.width }
        guard let mark else {
            if aimed { aimed = false }
            return
        }
        if !aimed || self.mark?.place != mark.place { visit += 1 }
        if !aimed { aimed = true }
        if self.mark != mark { self.mark = mark }
        let distance = hypot(island.midX - mark.rect.midX, island.midY - mark.rect.midY)
        if self.distance != distance { self.distance = distance }
    }

    func land() {
        hot = nil
        guard aimed, let mark else { return }
        landed = true
        distance = 0
        width = mark.rect.width
    }
}

struct IslandDropZonesView: View {
    @ObservedObject var model: IslandDropZonesModel

    /// The app's own accent, the blue the welcome uses.
    private static let accent = Color(hex: "#3B9EFF")

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(Array(model.zones.enumerated()), id: \.offset) { index, zone in
                    let hot = model.hot == index
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(hot ? Self.accent.opacity(0.22) : Color.black.opacity(0.22))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(hot ? Self.accent : Color.white.opacity(0.55),
                                              lineWidth: hot ? 2.5 : 1.5))
                        .shadow(color: .black.opacity(0.25), radius: 6)
                        .frame(width: zone.rect.width, height: zone.rect.height)
                        .position(x: zone.rect.midX, y: zone.rect.midY)
                }
            }
            .opacity(model.shown ? 1 : 0)
            // Where the island will land: the outline of what it will be there.
            // It thins out as the island closes on it and is gone before the
            // two touch, so there is only ever one island to look at.
            if let mark = model.mark {
                IslandLandingOutline(mark: mark, distance: model.distance, width: model.width)
                    // The island changes size, and lands, on this spring too.
                    .animation(IslandMotion.carryMorph, value: Settle(width: model.width, landed: model.landed))
                    .frame(width: mark.rect.width, height: mark.rect.height)
                    .position(x: mark.rect.midX, y: mark.rect.midY)
                    // Along a strip it follows the pointer.
                    .animation(.easeOut(duration: 0.08), value: mark)
                    .opacity(model.aimed ? 1 : 0)
                    .animation(.easeOut(duration: 0.12), value: model.aimed)
                    // Each time the pointer comes to a place it is a new one,
                    // there from the start: it never travels between places.
                    .id(model.visit)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeOut(duration: 0.12), value: model.hot)
        .animation(.easeOut(duration: 0.12), value: model.visit)
        .ignoresSafeArea()
    }

    private struct Settle: Equatable {
        var width: CGFloat
        var landed: Bool
    }
}

/// The silhouette of the island at rest on `mark`, as light as it is far away.
private struct IslandLandingOutline: View, Animatable {
    var mark: IslandLandingMark
    var distance: CGFloat
    /// The island's own width: over a strip it is still a bar at first, and
    /// covers the mark from further off than a tab does.
    var width: CGFloat

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(distance, width) }
        set {
            distance = newValue.first
            width    = newValue.second
        }
    }

    var body: some View {
        let away = distance + 0.25 * abs(width - mark.rect.width)
        Self.outline(mark)
            .stroke(Color.white, lineWidth: 1.5)
            .opacity(0.55 * IslandMotion.smooth(8, 68, away))
    }

    /// One line all the way round. The ears are pieces of their own beside the
    /// body, which a fill does not mind; a line would show where they meet.
    static func outline(_ mark: IslandLandingMark) -> Path {
        let size = mark.rect.size
        let whole = IslandShape(width: size.width, height: size.height,
                                cornerRadius: IslandConst.roundedCorner, topRadius: 0,
                                square: mark.bezel, shoulder: mark.isTab ? 1 : 0)
            .path(in: CGRect(origin: .zero, size: size))
        guard !mark.isTab else { return whole }
        return whole.union(Path(IslandTabLayout.earsPath(width: size.width, height: size.height, bezel: mark.bezel)))
    }
}
