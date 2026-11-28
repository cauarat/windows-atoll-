import AppKit
import SwiftUI

/// Where Notchy sits, on a map of the displays as they are arranged.
///
/// Each display is drawn where macOS has it, with a small island at the spot
/// that display keeps. The little island can be dragged — within a display to
/// put it somewhere else on it, with the same zones a carry of the real one
/// lights up, or onto another display to send it there. In Custom, a click on a
/// display ticks it. Each display also has a menu with every spot by name, which
/// is the way in for the keyboard and VoiceOver: a drag is never the only way.
struct IslandDisplayMapView: View {
    @ObservedObject var state: AppState

    /// Bumped when displays come, go or move, so the map is drawn again.
    @State private var generation = 0
    /// The little island being dragged: which display it came from, and where
    /// it is on the map.
    @State private var drag: (from: String, at: CGPoint)?

    /// The map's height at most; it is as wide as the window lets it be.
    private static let maxHeight: CGFloat = 170

    /// One attached display, measured the way the island measures it.
    private struct Tile {
        let key: String
        let label: String
        let screen: NSScreen
        let size: CGSize
        let work: CGRect
        let metrics: IslandAnchor.Metrics
        let position: String
        let isMain: Bool
    }

    private var tiles: [Tile] {
        _ = generation
        let attached = IslandDisplays.attached()
        let labels = IslandDisplays.labels(for: attached.map { IslandDisplays.info(for: $0.screen) })
        return attached.enumerated().map { i, entry in
            let geometry = IslandWindowController.screenGeometry(for: entry.screen)
            let (size, work) = IslandWindowController.layout(of: entry.screen)
            return Tile(key: entry.key, label: labels[i], screen: entry.screen, size: size, work: work,
                        metrics: IslandWindowController.metrics(for: geometry),
                        position: state.position(for: entry.key), isMain: i == 0)
        }
    }

    var body: some View {
        let tiles = self.tiles
        let allowed = Set(IslandDisplays.allowed(keys: tiles.map(\.key), mode: state.islandDisplayMode,
                                                 selection: state.displaySelection)
            .map { tiles[$0].key })
        GeometryReader { proxy in
            let layout = Self.layout(tiles, width: proxy.size.width)
            ZStack(alignment: .topLeading) {
                ForEach(Array(tiles.enumerated()), id: \.element.key) { i, tile in
                    tileView(tile, rect: layout.rects[i], scale: layout.scale,
                             shown: allowed.contains(tile.key),
                             onDrop: { point in finishDrag(from: tile.key, at: point, tiles: tiles, layout: layout) })
                }
                if let drag {
                    // The island in the hand, over whatever display it is on.
                    Capsule()
                        .fill(Color.black)
                        .overlay(Capsule().strokeBorder(Color.accentColor, lineWidth: 1))
                        .frame(width: 22, height: 6)
                        .position(drag.at)
                        .allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: "map")
        }
        .frame(height: Self.maxHeight)
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didChangeScreenParametersNotification)) { _ in generation += 1 }
    }

    // MARK: – Layout

    /// The displays scaled into the width there is, as macOS arranges them.
    private static func layout(_ tiles: [Tile], width: CGFloat) -> (rects: [CGRect], scale: CGFloat) {
        let frames = tiles.map(\.screen.frame)
        guard let first = frames.first else { return ([], 1) }
        let box = frames.dropFirst().reduce(first) { $0.union($1) }
        let scale = min(width / max(box.width, 1), maxHeight / max(box.height, 1))
        let used = CGSize(width: box.width * scale, height: box.height * scale)
        let inset = CGPoint(x: (width - used.width) / 2, y: (maxHeight - used.height) / 2)
        let rects = frames.map { f in
            // AppKit counts up from the bottom; the map counts down from its top.
            CGRect(x: inset.x + (f.minX - box.minX) * scale,
                   y: inset.y + (box.maxY - f.maxY) * scale,
                   width: f.width * scale, height: f.height * scale)
                .insetBy(dx: 2, dy: 2)
        }
        return (rects, scale)
    }

    // MARK: – One display

    @ViewBuilder
    private func tileView(_ tile: Tile, rect: CGRect, scale: CGFloat, shown: Bool,
                          onDrop: @escaping (CGPoint) -> Void) -> some View {
        let custom = state.islandDisplayMode == .custom
        let dragging = drag.map { rect.contains($0.at) } ?? false
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(shown ? 0.10 : 0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(dragging || (custom && shown) ? Color.accentColor : Color.primary.opacity(0.25),
                                      lineWidth: dragging || (custom && shown) ? 2 : 1))
                .frame(width: rect.width, height: rect.height)

            // Its name, inside it and under everything else on it. Hung below
            // the tile, a display stacked over another put its name on the one
            // underneath, where that one's island then sat on it.
            Text(verbatim: tile.label)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: max(rect.width - 8, 1))
                .position(x: rect.width / 2, y: rect.height / 2)
                .allowsHitTesting(false)

            // The zones, while the little island is over this display.
            if dragging, let drag {
                let local = CGPoint(x: (drag.at.x - rect.minX) / scale, y: (drag.at.y - rect.minY) / scale)
                let zones = IslandAnchor.zones(screen: tile.size, work: tile.work,
                                               metrics: tile.metrics, rules: .mac)
                let hot = IslandAnchor.zone(at: local, in: zones)
                ForEach(Array(zones.enumerated()), id: \.offset) { _, zone in
                    let isHot = zone == hot
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(isHot ? Color.accentColor : Color.primary.opacity(0.3), lineWidth: 1)
                        .background(RoundedRectangle(cornerRadius: 3).fill(isHot ? Color.accentColor.opacity(0.2) : .clear))
                        .frame(width: zone.rect.width * scale, height: zone.rect.height * scale)
                        .position(x: zone.rect.midX * scale, y: zone.rect.midY * scale)
                }
            }

            if drag?.from != tile.key {
                miniIsland(tile, scale: scale)
                    .opacity(shown ? 1 : 0.35)
                    .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("map"))
                        .onChanged { value in drag = (tile.key, value.location) }
                        .onEnded { value in onDrop(value.location) })
            }
        }
        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { if custom { toggle(tile.key) } }
        .contextMenu { menu(for: tile) }
        .offset(x: rect.minX, y: rect.minY)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: tile.label))
        .accessibilityValue(Text(loc: Self.title(of: tile.position)))
        .accessibilityAddTraits(custom && shown ? .isSelected : [])
        .accessibilityActions { menu(for: tile) }
    }

    /// The island where this display keeps it, at the map's scale — never so
    /// small it disappears.
    private func miniIsland(_ tile: Tile, scale: CGFloat) -> some View {
        let r = IslandAnchor.restingRect(tile.position, screen: tile.size, work: tile.work,
                                         metrics: tile.metrics, rules: .mac)
        let tab = IslandAnchor.isDock(tile.position)
        let w = max(r.width * scale, tab ? 5 : 18)
        let h = max(r.height * scale, tab ? 14 : 5)
        return RoundedRectangle(cornerRadius: min(w, h) / 2, style: .continuous)
            .fill(Color.black)
            .overlay(RoundedRectangle(cornerRadius: min(w, h) / 2, style: .continuous)
                .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5))
            .frame(width: w, height: h)
            .contentShape(Rectangle().inset(by: -6))
            .position(x: min(max(r.midX * scale, w / 2), tile.size.width * scale - w / 2),
                      y: min(max(r.midY * scale, h / 2), tile.size.height * scale - h / 2))
            .help(L("Drag to move it, or onto another display."))
    }

    // MARK: – Choosing

    @ViewBuilder
    private func menu(for tile: Tile) -> some View {
        ForEach(IslandAnchor.presets, id: \.0) { value, label in
            Button(L(key: label)) { place(value, on: tile.key) }
        }
        ForEach(IslandAnchor.docks, id: \.0) { side, label in
            Button(L(key: label)) { place(IslandAnchor.formatDock(side, 0.5), on: tile.key) }
        }
        Divider()
        Button(L("Use the default")) { state.setPosition(nil, for: tile.key) }
        if state.islandDisplayMode == .custom {
            Divider()
            Button(L(isTicked(tile.key) ? "Hide on this display" : "Show on this display")) {
                toggle(tile.key)
            }
        }
    }

    private func place(_ position: String, on key: String) {
        state.setPosition(position, for: key)
    }

    /// Let go of the little island: on a display, it lands where the real one
    /// would — and on another display, the choice of displays follows it.
    private func finishDrag(from origin: String, at point: CGPoint,
                            tiles: [Tile], layout: (rects: [CGRect], scale: CGFloat)) {
        defer { drag = nil }
        guard let i = layout.rects.firstIndex(where: { $0.contains(point) }) else { return }
        let tile = tiles[i], rect = layout.rects[i]
        let local = CGPoint(x: (point.x - rect.minX) / layout.scale, y: (point.y - rect.minY) / layout.scale)
        let position = IslandAnchor.dropPosition(pointer: local, centre: local, screen: tile.size,
                                                 work: tile.work, metrics: tile.metrics, rules: .mac)
        state.setPosition(position, for: tile.key)
        guard tile.key != origin else { return }
        let after = IslandDisplays.afterDrop(mode: state.islandDisplayMode, selection: state.displaySelection,
                                             keys: tiles.map(\.key), origin: origin, target: tile.key)
        if after.selection != state.displaySelection { state.displaySelection = after.selection }
        if after.mode != state.islandDisplayMode { state.islandDisplayMode = after.mode }
    }

    private func isTicked(_ key: String) -> Bool {
        state.displaySelection.contains { IslandDisplays.matches(entry: $0, key: key) }
    }

    /// Ticks or unticks a display in Custom. Never the last one attached: an
    /// island with no display to live on just looks broken.
    private func toggle(_ key: String) {
        let keys = tiles.map(\.key)
        // Bare UUIDs from an older build become one key per display first, so
        // unticking one twin leaves the other ticked.
        var set = Set<String>()
        for entry in state.displaySelection {
            let hits = keys.filter { IslandDisplays.matches(entry: entry, key: $0) }
            if hits.isEmpty { set.insert(entry) } else { set.formUnion(hits) }
        }
        if set.contains(key) {
            let attachedTicked = set.filter { keys.contains($0) }
            guard attachedTicked.count > 1 else { return }
            set.remove(key)
        } else {
            set.insert(key)
        }
        state.displaySelection = set
    }

    /// What to call a position.
    static func title(of position: String) -> String {
        if let d = IslandAnchor.parseDock(position) {
            return IslandAnchor.docks.first { $0.0 == d.side }?.1 ?? "Right edge"
        }
        if IslandAnchor.isFree(position) { return "Where you dropped it" }
        let e = IslandAnchor.edge(of: position).rawValue, a = IslandAnchor.align(of: position).rawValue
        return IslandAnchor.presets.first { $0.0 == "\(e)-\(a)" }?.1 ?? "Top centre"
    }
}
