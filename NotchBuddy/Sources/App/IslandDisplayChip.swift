import AppKit
import Combine
import SwiftUI

/// The little map that comes up beside the island once it has been put down:
/// every display, with Notchy drawn exactly where it sits on each, and a click
/// to have it there or not.
///
/// The moment somebody has just moved the island is the moment they think about
/// which displays it is on, so that is when the choice is in front of them. It
/// goes away by itself, and never comes up during a carry, where it would be in
/// the way of a spot somebody might want.
@MainActor
final class IslandDisplayChip {
    private var panel: NSPanel?
    private var key: String?
    private var hiding: DispatchWorkItem?
    private var monitors: [Any] = []
    private var modeWatch: AnyCancellable?

    /// How long it stays when nobody goes near it, and once they have left it.
    private static let stay: TimeInterval = 5
    private static let linger: TimeInterval = 1.8
    /// How far from the island, and from the edges of the display.
    private static let gap: CGFloat = 10
    private static let margin: CGFloat = 6

    var isShown: Bool { panel != nil }

    /// Beside the island resting on `screen`. Nothing with one display: there
    /// is nothing to choose.
    func show(on screen: NSScreen) {
        hide()
        guard NSScreen.screens.count > 1, let key = IslandDisplays.key(for: screen) else { return }
        self.key = key

        let host = IslandDisplayChipHost(rootView: AnyView(Localizing {
            IslandDisplayChipView(state: AppState.shared, here: key)
        }))
        host.onHover = { [weak self] inside in
            if inside { self?.hiding?.cancel() } else { self?.arm(Self.linger) }
        }
        let size = host.fittingSize
        let p = NSPanel(contentRect: Self.frame(size, on: screen), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.isReleasedWhenClosed = false
        p.contentView = host
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            p.animator().alphaValue = 1
        }
        panel = p
        watch()
        arm(Self.stay)
    }

    func hide() {
        hiding?.cancel()
        hiding = nil
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors = []
        modeWatch = nil
        panel?.orderOut(nil)
        panel = nil
        key = nil
    }

    /// The displays or the choice changed: beside an island that is no longer
    /// there it has nothing to belong to.
    func validate() {
        guard let key else { return }
        let state = AppState.shared
        let keys = IslandDisplays.attached().map(\.key)
        let shown = IslandDisplays.shown(keys: keys, mode: state.islandDisplayMode, selection: state.displaySelection)
        if keys.count < 2 || !shown.contains(key) || !state.isEnabled { hide() }
    }

    private func arm(_ delay: TimeInterval) {
        hiding?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.hide() }
        }
        hiding = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// A click anywhere else and Escape close it, as they would a menu; a card
    /// opening takes its place. Watched only while it is up.
    private func watch() {
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.hide() }
            },
            NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53 else { return }
                MainActor.assumeIsolated { self?.hide() }
            },
            NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                MainActor.assumeIsolated {
                    if let self, event.window !== self.panel { self.hide() }
                }
                return event
            },
        ].compactMap { $0 }
        modeWatch = AppState.shared.$mode.removeDuplicates().sink { [weak self] mode in
            MainActor.assumeIsolated { if mode == .expanded { self?.hide() } }
        }
    }

    /// On the side of the island that faces into the display.
    private static func frame(_ size: CGSize, on screen: NSScreen) -> NSRect {
        let (island, layout) = IslandReplicaController.resting(on: screen)
        let f = screen.frame
        var origin: CGPoint
        if layout.form == .tab {
            origin = CGPoint(x: layout.square == .right ? island.minX - gap - size.width : island.maxX + gap,
                             y: island.midY - size.height / 2)
        } else {
            origin = CGPoint(x: island.midX - size.width / 2,
                             y: island.midY >= f.midY ? island.minY - gap - size.height : island.maxY + gap)
        }
        origin.x = min(max(origin.x, f.minX + margin), f.maxX - margin - size.width)
        origin.y = min(max(origin.y, f.minY + margin), f.maxY - margin - size.height)
        return NSRect(origin: origin, size: size)
    }
}

/// Answers the first click, and knows when the pointer is on it — both in an
/// app that is not the active one, which Notchy never is.
private final class IslandDisplayChipHost: NSHostingView<AnyView> {
    var onHover: ((Bool) -> Void)?
    private var area: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(a)
        area = a
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        if event.trackingArea === area { onHover?(true) }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if event.trackingArea === area { onHover?(false) }
    }
}

struct IslandDisplayChipView: View {
    @ObservedObject var state: AppState
    /// The display it is on.
    let here: String

    @State private var hovered: String?
    /// The last display with a Notchy was clicked: it shakes its head.
    @State private var refused = 0

    private static let accent = Color(hex: "#3B9EFF")
    private static let tileHeight: CGFloat = 46

    private struct Tile: Identifiable {
        let id: String
        let name: String
        let size: CGSize
        let rest: CGRect
        let layout: IslandReplicaModel.Layout
        var width: CGFloat { (size.width / max(size.height, 1) * IslandDisplayChipView.tileHeight).rounded() }
    }

    private var tiles: [Tile] {
        let attached = IslandDisplays.attached()
        let labels = IslandDisplays.labels(for: attached.map { IslandDisplays.info(for: $0.screen) })
        return attached.enumerated().map { i, display in
            let f = display.screen.frame
            let (rest, layout) = IslandReplicaController.resting(on: display.screen)
            return Tile(id: display.key, name: labels[i], size: f.size,
                        rest: CGRect(x: rest.minX - f.minX, y: f.maxY - rest.maxY, width: rest.width, height: rest.height),
                        layout: layout)
        }
    }

    var body: some View {
        let tiles = self.tiles
        let keys = tiles.map(\.id)
        let shown = IslandDisplays.shown(keys: keys, mode: state.islandDisplayMode, selection: state.displaySelection)
        VStack(alignment: .leading, spacing: 5) {
            Text("Notchy on your displays")
                .font(.system(size: 10.5))
                .foregroundStyle(Color(hex: "#9AA1AE"))
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(tiles.enumerated()), id: \.element.id) { i, tile in
                    button(tile, index: i, on: shown.contains(tile.id), last: shown == [tile.id], keys: keys)
                }
                Rectangle()
                    .fill(Color.white.opacity(0.12))
                    .frame(width: 1, height: Self.tileHeight)
                everyDisplay
                    .frame(height: Self.tileHeight)
            }
        }
        .padding(.init(top: 7, leading: 10, bottom: 6, trailing: 10))
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(hex: "#16181F").opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .fixedSize()
        .environment(\.colorScheme, .dark)
    }

    // MARK: – One display

    private func button(_ tile: Tile, index: Int, on: Bool, last: Bool, keys: [String]) -> some View {
        Button {
            if last {
                withAnimation(.linear(duration: 0.3)) { refused += 1 }
            } else {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                    state.chooseDisplays(IslandDisplays.toggling(
                        tile.id, mode: state.islandDisplayMode, selection: state.displaySelection, keys: keys))
                }
            }
        } label: {
            VStack(spacing: 3) {
                picture(tile, index: index, on: on)
                    .modifier(IslandChipShake(turns: last ? CGFloat(refused) : 0))
                Group {
                    if tile.id == here { Text("this one") } else { Text(verbatim: tile.name) }
                }
                .font(.system(size: 9.5))
                .foregroundStyle(Color(hex: "#8A92A4"))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: tile.width)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = tile.id } else if hovered == tile.id { hovered = nil }
        }
        .help(last ? L("Notchy needs to be on at least one display")
                   : L(on ? "Hide on this display" : "Show on this display"))
        .accessibilityLabel(Text(verbatim: tile.name))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The display as a small copy of itself, the Notchy where it sits there
    /// and in the shape it has there: solid where it is, an outline where it
    /// would be.
    private func picture(_ tile: Tile, index: Int, on: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let hot = hovered == tile.id
        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: Self.wallpapers[index % Self.wallpapers.count],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .opacity(on ? 0.95 : 0.5)
            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 3)
            mini(tile, on: on, hot: hot)
        }
        .frame(width: tile.width, height: Self.tileHeight)
        .background(Color(hex: "#0E1016"))
        .clipShape(shape)
        .overlay {
            if on {
                shape.strokeBorder(Self.accent, lineWidth: 1.5)
            } else {
                shape.strokeBorder(hot ? Self.accent : Color.white.opacity(0.35),
                                   style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
        }
        .overlay {
            if tile.id == here {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 2)
                    .padding(-2.5)
            }
        }
    }

    private func mini(_ tile: Tile, on: Bool, hot: Bool) -> some View {
        let k = Self.tileHeight / max(tile.size.height, 1)
        let tab = tile.layout.form == .tab
        let square = tile.layout.square
        let w = max(tile.rest.width * k, tab ? 5 : 13), h = max(tile.rest.height * k, tab ? 13 : 5)
        // Clear of the rounded corners, but flush with the edge it is against.
        let sides: CGFloat = tab ? 0 : 3
        let x = min(max(tile.rest.midX * k - w / 2, sides), tile.width - w - sides)
        let y = square == .top ? 0
            : square == .bottom ? Self.tileHeight - h
            : min(max(tile.rest.midY * k - h / 2, 3), Self.tileHeight - h - 3)
        let r = min(w, h) / 2
        let outline = UnevenRoundedRectangle(
            topLeadingRadius: square == .top || square == .left ? 0 : r,
            bottomLeadingRadius: square == .bottom || square == .left ? 0 : r,
            bottomTrailingRadius: square == .bottom || square == .right ? 0 : r,
            topTrailingRadius: square == .top || square == .right ? 0 : r, style: .continuous)
        return outline
            .fill(LinearGradient(colors: [Color(hex: "#8B5CF6"), Color(hex: "#6D3FE0")],
                                 startPoint: .top, endPoint: .bottom))
            .opacity(on ? 1 : hot ? 0.55 : 0.12)
            .overlay {
                if !on {
                    outline.strokeBorder(Color(hex: "#C4AAFF").opacity(0.8),
                                         style: StrokeStyle(lineWidth: 1, dash: [2, 1.5]))
                }
            }
            .shadow(color: Color(hex: "#8B5CF6").opacity(on ? 0.55 : 0), radius: 3)
            .frame(width: w, height: h)
            .offset(x: x, y: y)
    }

    // MARK: – Every display

    private var everyDisplay: some View {
        let all = state.islandDisplayMode == .all
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                state.chooseDisplays(all ? (.custom, [here]) : (.all, state.displaySelection))
            }
        } label: {
            HStack(spacing: 4) {
                if all { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                Text("All")
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(all ? Color.white : Color(hex: "#DFE5EF"))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(all ? Self.accent.opacity(0.22) : Color.white.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(all ? Self.accent : Color.white.opacity(0.14), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("On every display"))
        .accessibilityLabel(Text("On every display"))
        .accessibilityAddTraits(all ? .isSelected : [])
    }

    /// Made up, not the real wallpapers: reading those files can put a privacy
    /// prompt on the screen, for a picture 80 pt wide.
    private static let wallpapers: [[Color]] = [
        [Color(hex: "#27406B"), Color(hex: "#5B3A78")],
        [Color(hex: "#1F5450"), Color(hex: "#2A3F73")],
        [Color(hex: "#6B3A4C"), Color(hex: "#3B2F66")],
        [Color(hex: "#3F4A2C"), Color(hex: "#1F4A5A")],
    ]
}

/// Side to side twice for every whole turn.
private struct IslandChipShake: GeometryEffect {
    var turns: CGFloat
    var animatableData: CGFloat {
        get { turns }
        set { turns = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 3 * sin(turns * .pi * 4), y: 0))
    }
}
