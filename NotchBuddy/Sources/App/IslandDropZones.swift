import AppKit
import SwiftUI

/// The places a carried island can be let go of to land somewhere exact, drawn
/// over the display under the pointer — the way Wispr Flow shows where its bar
/// can go while you drag it.
///
/// A panel of its own rather than part of the island's: the island's panel is
/// moving with the hand, and these stay put on the screen. It exists only for
/// the length of a carry, so it costs nothing the rest of the time.
@MainActor
final class IslandDropZonesController {
    private var panel: NSPanel?
    private let model = IslandDropZonesModel()
    private var screenID: CGDirectDisplayID?

    /// Shows the zones on `screen`, with `hot` — the one under the pointer —
    /// lit. Everything is y-down from that screen's top-left.
    func show(on screen: NSScreen, zones: [IslandAnchor.DropZone], hot: IslandAnchor.DropZone?,
              pointer: CGPoint, metrics: IslandAnchor.Metrics, work: CGRect) {
        let panel = self.panel ?? makePanel()
        let id = IslandDisplays.runtimeID(for: screen)
        if id != screenID || panel.frame != screen.frame {
            panel.setFrame(screen.frame, display: false)
            screenID = id
        }

        var landing: CGRect? = hot?.landing
        // A side lands where the pointer is along it, not at its middle.
        if let hot, case .dock = hot.kind, work.height > 0 {
            let half = metrics.tab.height / 2
            let cy = min(max(pointer.y, work.minY + half), work.maxY - half)
            landing = CGRect(x: hot.landing.minX, y: cy - half,
                             width: hot.landing.width, height: hot.landing.height)
        }
        model.update(zones: zones, hot: hot.flatMap { h in zones.firstIndex(of: h) }, landing: landing)
        if !panel.isVisible {
            panel.orderFrontRegardless()
            withAnimation(.easeOut(duration: 0.15)) { model.shown = true }
        }
    }

    func hide() {
        guard let panel else { return }
        panel.orderOut(nil)
        model.shown = false
        model.update(zones: [], hot: nil, landing: nil)
        screenID = nil
    }

    private func makePanel() -> NSPanel {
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
        p.contentView = NSHostingView(rootView: IslandDropZonesView(model: model))
        panel = p
        return p
    }
}

/// What the zones panel draws. Its own object, not `AppState`: it changes at
/// the pointer's rate for as long as a carry lasts, and nothing else needs it.
@MainActor
final class IslandDropZonesModel: ObservableObject {
    @Published private(set) var zones: [IslandAnchor.DropZone] = []
    @Published private(set) var hot: Int?
    @Published private(set) var landing: CGRect?
    @Published var shown = false

    func update(zones: [IslandAnchor.DropZone], hot: Int?, landing: CGRect?) {
        if self.zones != zones { self.zones = zones }
        if self.hot != hot { self.hot = hot }
        if self.landing != landing { self.landing = landing }
    }
}

struct IslandDropZonesView: View {
    @ObservedObject var model: IslandDropZonesModel

    /// The app's own accent, the blue the welcome uses.
    private static let accent = Color(hex: "#3B9EFF")

    var body: some View {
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
            // Where the island will land: its silhouette, inside the lit zone.
            if let landing = model.landing {
                RoundedRectangle(cornerRadius: min(10, landing.width / 2, landing.height / 2),
                                 style: .continuous)
                    .fill(Color.black.opacity(0.6))
                    .overlay(
                        RoundedRectangle(cornerRadius: min(10, landing.width / 2, landing.height / 2),
                                         style: .continuous)
                            .strokeBorder(Self.accent, lineWidth: 1.5))
                    .frame(width: landing.width, height: landing.height)
                    .position(x: landing.midX, y: landing.midY)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(model.shown ? 1 : 0)
        .animation(.easeOut(duration: 0.12), value: model.hot)
        .animation(.easeOut(duration: 0.08), value: model.landing)
        .ignoresSafeArea()
    }
}
