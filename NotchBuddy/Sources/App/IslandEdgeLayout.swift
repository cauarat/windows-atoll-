import CoreGraphics
import Foundation

/// Where a button hangs off the island.
enum IslandEdgeSide: String, Codable, CaseIterable, Sendable {
    case left, right, bottom
}

/// One button on the island's border.
///
/// `action` is an opaque id resolved by the view layer — a pill id, a view name
/// or a command. Keeping it a string is what lets this whole file stay free of
/// SwiftUI, so the geometry below can be compiled and asserted headlessly. That
/// matters more here than anywhere else in the app: these rectangles decide
/// what the pointer can click on a transparent panel covering the top of the
/// screen, and getting them wrong makes part of the display unclickable.
struct IslandEdgeButton: Codable, Equatable, Identifiable, Sendable {
    var action: String
    var side: IslandEdgeSide

    var id: String { "\(side.rawValue):\(action)" }

    init(_ action: String, _ side: IslandEdgeSide) {
        self.action = action
        self.side = side
    }
}

/// Where a button is drawn, which is not always the side it was put on.
///
/// A side that faces a bezel has no room: docked against the left of the
/// screen, a button on the island's left would be off it. Draw-only — the
/// stored and offered side is still `IslandEdgeSide`, and moving the island
/// back puts every button back where it was asked for.
enum IslandEdgePlacement: String, CaseIterable, Sendable {
    case left, right, bottom, top
}

/// A button and where it is drawn.
struct PlacedEdgeButton: Equatable, Identifiable, Sendable {
    var button: IslandEdgeButton
    var placement: IslandEdgePlacement
    var id: String { button.id }
}

/// Where the buttons sit, and what the pointer can therefore hit.
///
/// Everything is in island-local coordinates: the origin is the island's
/// top-left corner and y grows downward, as in SwiftUI. The one caller that
/// needs AppKit's y-up panel space converts once, in `chromeFrame`.
enum IslandEdgeLayout {
    static let diameter: CGFloat = 34
    /// Clear air between the island's edge and a button.
    static let gap: CGFloat = 10
    /// Between two buttons on the same side.
    static let spacing: CGFloat = 8

    /// How far a run of `count` buttons reaches along its side.
    static func span(_ count: Int) -> CGFloat {
        count <= 0 ? 0 : CGFloat(count) * diameter + CGFloat(count - 1) * spacing
    }

    /// The buttons on one side, in the order they were given.
    static func buttons(_ all: [IslandEdgeButton], on side: IslandEdgeSide) -> [IslandEdgeButton] {
        all.filter { $0.side == side }
    }

    /// Centre of button `index` of `count` on `side`.
    ///
    /// Side buttons stack down the island's middle; bottom buttons spread
    /// across it. A run longer than the island simply overhangs — the island is
    /// 32 pt tall when it is resting, and two buttons are 76, so this is the
    /// normal case rather than an edge case.
    static func center(side: IslandEdgeSide, index: Int, count: Int,
                       islandWidth w: CGFloat, islandHeight h: CGFloat) -> CGPoint {
        let step = diameter + spacing
        let offset = (CGFloat(index) - CGFloat(count - 1) / 2) * step
        switch side {
        case .left:   return CGPoint(x: -(gap + diameter / 2), y: h / 2 + offset)
        case .right:  return CGPoint(x: w + gap + diameter / 2, y: h / 2 + offset)
        case .bottom: return CGPoint(x: w / 2 + offset, y: h + gap + diameter / 2)
        }
    }

    /// Every button's rect, island-local.
    static func rects(_ all: [IslandEdgeButton],
                      islandWidth w: CGFloat, islandHeight h: CGFloat) -> [CGRect] {
        var out: [CGRect] = []
        for side in IslandEdgeSide.allCases {
            let side_ = buttons(all, on: side)
            for (i, _) in side_.enumerated() {
                let c = center(side: side, index: i, count: side_.count, islandWidth: w, islandHeight: h)
                out.append(CGRect(x: c.x - diameter / 2, y: c.y - diameter / 2,
                                  width: diameter, height: diameter))
            }
        }
        return out
    }

    /// The island plus its buttons, island-local. `(0, 0, w, h)` when there are
    /// none, so an island with no buttons behaves exactly as it does today.
    static func chromeBounds(_ all: [IslandEdgeButton],
                             islandWidth w: CGFloat, islandHeight h: CGFloat) -> CGRect {
        let island = CGRect(x: 0, y: 0, width: w, height: h)
        return rects(all, islandWidth: w, islandHeight: h).reduce(island) { $0.union($1) }
    }

    /// The same thing in the panel's own coordinates, where y grows upward.
    ///
    /// `islandFrame` is the island as the panel sees it. A button below the
    /// island in island-local space is below it on screen too, which in a y-up
    /// space means a *smaller* y — hence the flip rather than a straight offset.
    static func chromeFrame(islandFrame: CGRect, buttons: [IslandEdgeButton]) -> CGRect {
        guard !buttons.isEmpty else { return islandFrame }
        let b = chromeBounds(buttons, islandWidth: islandFrame.width, islandHeight: islandFrame.height)
        return CGRect(
            x: islandFrame.minX + b.minX,
            y: islandFrame.maxY - b.maxY,
            width: b.width,
            height: b.height
        )
    }

    /// The buttons that are actually on screen.
    ///
    /// They belong to the open island, not to the notch: around a resting bar
    /// they would float in the menu bar with nothing to be attached to. One
    /// function rather than a check in each place, because the drawing and the
    /// click-through have to agree exactly — a button drawn with no clickable
    /// area does nothing, and a clickable area with no button steals clicks
    /// from whatever is behind it.
    static func visible(_ all: [IslandEdgeButton], expanded: Bool) -> [IslandEdgeButton] {
        expanded ? all : []
    }

    /// The built-ins that used to be tabs in the island's header, and now hang
    /// underneath it: water, then the calendar. Raw values of
    /// `IslandEdgeAction`, spelled out so this file stays free of SwiftUI.
    static let movedFromHeader = ["hydration", "agenda"]

    /// What a fresh install starts with: the pills the user already chose,
    /// split between the two sides, and what left the header underneath.
    static func defaults(pills: [String]) -> [IslandEdgeButton] {
        let sides = pills.enumerated().map { i, id in
            IslandEdgeButton(id, i.isMultiple(of: 2) ? .left : .right)
        }
        return addingMoved(to: sides)
    }

    /// `list` with whichever of `movedFromHeader` it lacks added underneath.
    /// Anything already there, on whatever side, stays where it is.
    static func addingMoved(to list: [IslandEdgeButton]) -> [IslandEdgeButton] {
        let taken = Set(list.map(\.action))
        return list + movedFromHeader.filter { !taken.contains($0) }.map { IslandEdgeButton($0, .bottom) }
    }

    // MARK: – Out of the way of the bezel

    /// The room one button needs beside the island: the gap, then the button.
    static var reach: CGFloat { gap + diameter }

    /// The placements with no room for a button: less than `reach` between the
    /// island and the edge of `area`, both island-space rects, y-down.
    ///
    /// `area` is what a button can be drawn in and reached — the panel and the
    /// display's work area, together. Under the notch nothing is blocked but the
    /// top, where nothing is ever placed, so every button stays where it was.
    static func blocked(island: CGRect, area: CGRect) -> Set<IslandEdgePlacement> {
        var out = Set<IslandEdgePlacement>()
        if island.minX - area.minX < reach { out.insert(.left) }
        if area.maxX - island.maxX < reach { out.insert(.right) }
        if area.maxY - island.maxY < reach { out.insert(.bottom) }
        if island.minY - area.minY < reach { out.insert(.top) }
        return out
    }

    /// Where each button is drawn: its own side when there is room, else the
    /// row under the island, else the row over it. With nowhere to go it stays
    /// put rather than vanish; the panel clips what does not fit.
    static func placed(_ all: [IslandEdgeButton],
                       blocked: Set<IslandEdgePlacement>) -> [PlacedEdgeButton] {
        all.map { b in
            let own: IslandEdgePlacement
            switch b.side {
            case .left:   own = .left
            case .right:  own = .right
            case .bottom: own = .bottom
            }
            guard blocked.contains(own) else { return PlacedEdgeButton(button: b, placement: own) }
            for fallback in [IslandEdgePlacement.bottom, .top]
            where fallback != own && !blocked.contains(fallback) {
                return PlacedEdgeButton(button: b, placement: fallback)
            }
            return PlacedEdgeButton(button: b, placement: own)
        }
    }

    /// Centre of button `index` of `count` in `placement`. The three sides
    /// answer exactly as `center(side:…)` does; the top row mirrors the bottom.
    static func center(placement: IslandEdgePlacement, index: Int, count: Int,
                       islandWidth w: CGFloat, islandHeight h: CGFloat) -> CGPoint {
        switch placement {
        case .left:
            return center(side: .left, index: index, count: count, islandWidth: w, islandHeight: h)
        case .right:
            return center(side: .right, index: index, count: count, islandWidth: w, islandHeight: h)
        case .bottom:
            return center(side: .bottom, index: index, count: count, islandWidth: w, islandHeight: h)
        case .top:
            let step = diameter + spacing
            let offset = (CGFloat(index) - CGFloat(count - 1) / 2) * step
            return CGPoint(x: w / 2 + offset, y: -(gap + diameter / 2))
        }
    }

    /// How much of a button shows, 0…1, with the island `progress` of the way
    /// open and `w` by `h` at this instant of its spring.
    ///
    /// A button comes in as the edge it hangs off reaches it, not when the
    /// island is asked to open: a row under a card growing out of a tab is
    /// shown from its middle outward as the card's width passes each button,
    /// and a column beside it as its height does. Nothing is ever ahead of the
    /// edge. Played backwards on the close, the outer ones go first and the
    /// rest ride the edge in while they do. Whole once the island is, however
    /// far a long row overhangs it.
    static func reveal(placement: IslandEdgePlacement, center c: CGPoint,
                       islandWidth w: CGFloat, islandHeight h: CGFloat,
                       progress p: CGFloat) -> CGFloat {
        func smooth(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
            let t = min(1, max(0, (x - a) / (b - a)))
            return t * t * (3 - 2 * t)
        }
        // How far inside the edge's run the button's centre is: a whole
        // button in, and it is all there.
        let along: CGFloat
        switch placement {
        case .bottom, .top: along = min(c.x, w - c.x)
        case .left, .right: along = min(c.y, h - c.y)
        }
        let covered = max(min(1, max(0, along / diameter)), smooth(0.9, 1, p))
        return covered * smooth(0.08, 0.55, p)
    }

    /// Every placed button's centre, island-local, in list order.
    static func centers(_ placed: [PlacedEdgeButton],
                        islandWidth w: CGFloat, islandHeight h: CGFloat) -> [CGPoint] {
        placed.map { p in
            let row = placed.filter { $0.placement == p.placement }
            let i = row.firstIndex { $0.id == p.id } ?? 0
            return center(placement: p.placement, index: i, count: row.count, islandWidth: w, islandHeight: h)
        }
    }

    /// The island plus its placed buttons, island-local.
    static func chromeBounds(placed: [PlacedEdgeButton],
                             islandWidth w: CGFloat, islandHeight h: CGFloat) -> CGRect {
        let island = CGRect(x: 0, y: 0, width: w, height: h)
        return centers(placed, islandWidth: w, islandHeight: h).reduce(island) { r, c in
            r.union(CGRect(x: c.x - diameter / 2, y: c.y - diameter / 2, width: diameter, height: diameter))
        }
    }

    /// The same thing in the panel's own y-up coordinates. See the other
    /// `chromeFrame` for why it is a flip rather than an offset.
    static func chromeFrame(islandFrame: CGRect, placed: [PlacedEdgeButton]) -> CGRect {
        guard !placed.isEmpty else { return islandFrame }
        let b = chromeBounds(placed: placed, islandWidth: islandFrame.width, islandHeight: islandFrame.height)
        return CGRect(x: islandFrame.minX + b.minX, y: islandFrame.maxY - b.maxY,
                      width: b.width, height: b.height)
    }
}
