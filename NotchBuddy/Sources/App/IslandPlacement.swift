import CoreGraphics

/// Where the island is drawn inside its panel, for the display it is on.
///
/// Published on `AppState` by the window controller, and read by everything
/// that has to agree about where the island is: the drawing, the ring of
/// buttons around it, the hit test, Mochi's eyes. Everything here is y-down
/// from the panel's top-left, like `IslandAnchor`; AppKit's flip happens once,
/// in `IslandPanel.islandFrame`.
struct IslandPlacement: Equatable {
    var anchor: IslandAnchor.Resolved
    var metrics: IslandAnchor.Metrics
    /// The display's work area inside the panel — where a ring button can be
    /// both drawn and reached.
    var workInPanel: CGRect
    /// Top centre on a display with a notch: the one place the resting island
    /// hides inside the cutout. Anywhere else, even on that same display, it
    /// rests where it can be seen.
    var isNotchHome: Bool
    /// While the island is carried: its resting centre inside the panel.
    var carriedCentre: CGPoint? = nil
    /// While it is carried over a side strip: the tab it would dock as.
    var carriedForm: IslandAnchor.Form? = nil
    /// While it is carried over a side strip: the side it would dock on.
    var carriedBezel: IslandAnchor.Bezel? = nil
    /// How far the island is off its bezel, from 0 pressed against it to
    /// `loose`, where it is off it for good. What melts its outline into the
    /// edge of the screen is there only while it touches (`IslandShape.gap`).
    var gap: CGFloat = 0

    /// Off its bezel by this much, it is out in the open.
    static let loose: CGFloat = 14

    /// The notch, before any display has been measured.
    static let notch: IslandPlacement = {
        let metrics = IslandAnchor.Metrics(
            rest: CGSize(width: IslandConst.notchWidth + 160, height: IslandConst.notchHeight),
            panel: CGSize(width: 1200, height: 820))
        return IslandPlacement(
            anchor: IslandAnchor.resolve(IslandAnchor.defaultPosition, areaW: 0, areaH: 0, metrics: metrics),
            metrics: metrics,
            workInPanel: CGRect(origin: .zero, size: metrics.panel),
            isNotchHome: true)
    }()

    var isCarried: Bool { carriedCentre != nil }

    /// What the resting island looks like right now: the bar, or a docked tab.
    var form: IslandAnchor.Form {
        if isCarried { return carriedForm ?? .bar }
        return IslandAnchor.form(anchor)
    }

    /// The side whose corners go square against the bezel. A carried island is
    /// out in the open, so it is rounded all the way round.
    var squareEdge: IslandAnchor.Bezel? {
        isCarried ? nil : IslandAnchor.squareEdge(anchor)
    }

    /// The bezel the island is drawn against: the one it rests on, and in the
    /// hand the one it was picked up from, or would dock on.
    var bezel: IslandAnchor.Bezel? {
        (isCarried ? carriedBezel : nil) ?? IslandAnchor.squareEdge(anchor)
    }

    /// Out of the hand, and pressed against whatever bezel it rests on.
    mutating func putDown() {
        carriedCentre = nil
        carriedForm = nil
        carriedBezel = nil
        gap = 0
    }

    /// The island's top-left inside the panel, for an island `w` × `h`.
    func origin(w: CGFloat, h: CGFloat) -> CGPoint {
        if let c = carriedCentre { return CGPoint(x: c.x - w / 2, y: c.y - h / 2) }
        return CGPoint(x: IslandAnchor.islandX(anchor, w: w, metrics: metrics),
                       y: IslandAnchor.islandY(anchor, h: h, metrics: metrics))
    }

    /// Where each ring button is drawn around an island of `size`: on its own
    /// side, unless that side faces a bezel. At the notch nothing moves.
    func placed(_ buttons: [IslandEdgeButton], islandSize size: CGSize) -> [PlacedEdgeButton] {
        guard !buttons.isEmpty else { return [] }
        let o = origin(w: size.width, h: size.height)
        let reachable = CGRect(origin: .zero, size: metrics.panel)
            .intersection(workInPanel)
            .offsetBy(dx: -o.x, dy: -o.y)
        let blocked = IslandEdgeLayout.blocked(island: CGRect(origin: .zero, size: size), area: reachable)
        return IslandEdgeLayout.placed(buttons, blocked: blocked)
    }
}
