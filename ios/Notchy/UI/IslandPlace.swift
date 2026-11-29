import SwiftUI

// MARK: - Where the island sits on the phone
//
// The desktop's "Where Notchy sits" (docs/SPEC.md §1bis), cut down to what a phone screen has room for:
// the top, hanging from the Dynamic Island the way the island hangs from the notch, or the bottom, within
// reach of a thumb. No side tab and no spot out in the open. The two are stored under the desktop's own
// names (IslandAnchor.swift), so a phone, a Mac and a PC mean the same thing by them.
//
// Carried by the empty middle of its header, the island lights the same zones the desktop draws, one per
// place: the place where it lands, plus the desktop's magnet all round, inside the screen.

enum PhoneIslandPlace: String, CaseIterable {
    case top = "top-centre"
    case bottom = "bottom-centre"

    /// The UserDefaults key. A value this build does not know (a desktop place, a later phone's) reads as
    /// the default.
    static let key = "phoneIslandPosition"

    /// The Mac's opening spring (IslandMotion.open), which a dropped island lands with there too.
    static let landing = Animation.spring(response: 0.34, dampingFraction: 0.78)

    var label: LocalizedStringKey {
        switch self {
        case .top: return "Top"
        case .bottom: return "Bottom"
        }
    }
}

/// The two places, measured on this screen: where the island lands at each, and the zone a release
/// lands it from. Everything is in the window's coordinates, the status bar and the home indicator
/// included, which is what a drag in the `.global` space reports.
struct IslandPlaces {
    /// How near a place a release still counts as aimed at it: IslandAnchor.magnet, the desktop's.
    static let magnet: CGFloat = 48

    var screen: CGSize
    var islandWidth: CGFloat
    /// The island's header and card, without the strip it covers at the edge it sits against.
    var core: CGFloat
    /// The status bar and the Dynamic Island, which the island covers at the top.
    var topStrip: CGFloat
    /// The home indicator, which it covers at the bottom.
    var bottomStrip: CGFloat

    func landing(_ place: PhoneIslandPlace) -> CGRect {
        let x = (screen.width - islandWidth) / 2
        switch place {
        case .top:
            return CGRect(x: x, y: 0, width: islandWidth, height: core + topStrip)
        case .bottom:
            let h = core + bottomStrip
            return CGRect(x: x, y: screen.height - h, width: islandWidth, height: h)
        }
    }

    /// The middle of the island's header at `place`: what a carry holds it by.
    func headerMid(_ place: PhoneIslandPlace) -> CGFloat {
        let land = landing(place)
        return (place == .top ? land.minY + topStrip : land.minY) + Self.header / 2
    }

    /// The header's height (MainView).
    static let header: CGFloat = 40

    /// The area a release lands on `place` from: its landing and the magnet around it, as the desktop's
    /// zones are. The island is nearly as wide as the screen, so on a phone a zone is a band across it.
    func zone(_ place: PhoneIslandPlace) -> CGRect {
        landing(place)
            .insetBy(dx: -Self.magnet, dy: -Self.magnet)
            .intersection(CGRect(origin: .zero, size: screen))
    }

    /// The place whose zone is under `point`, or nil between them. Where both are, on a screen too short
    /// for two, the nearer landing wins, as on the desktop.
    func place(at point: CGPoint) -> PhoneIslandPlace? {
        PhoneIslandPlace.allCases
            .filter { zone($0).contains(point) }
            .min { abs(landing($0).midY - point.y) < abs(landing($1).midY - point.y) }
    }
}

/// The island in the hand.
struct IslandCarry: Equatable {
    /// Where on the header the finger holds it, from the header's middle: at most half its height.
    var grab: CGFloat = 0
    /// Where the finger is, in the window's coordinates. Nil from the moment the hold is recognised until
    /// the finger first moves.
    var finger: CGPoint?

    /// How far the island has been carried from `place`, whose header's middle is at `headerMid`.
    func dy(headerMid: CGFloat) -> CGFloat {
        guard let finger else { return 0 }
        return finger.y - grab - headerMid
    }
}

/// The zones a carry lights up, drawn as the desktop draws them (IslandDropZonesView): rounded 16, black at
/// 22 % with a white 55 % edge of 1.5; the one under the finger in the app's blue at 22 % with an edge of
/// 2.5, and the island's silhouette where it will land. Never in the way of a touch.
struct IslandDropZonesView: View {
    let places: IslandPlaces
    let hot: PhoneIslandPlace?

    private static let accent = Color(hex: "#3B9EFF")

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(PhoneIslandPlace.allCases, id: \.self) { place in
                let zone = places.zone(place)
                let isHot = hot == place
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isHot ? Self.accent.opacity(0.22) : Color.black.opacity(0.22))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(isHot ? Self.accent : Color.white.opacity(0.55), lineWidth: isHot ? 2.5 : 1.5))
                    .shadow(color: .black.opacity(0.25), radius: 6)
                    .frame(width: zone.width, height: zone.height)
                    .position(x: zone.midX, y: zone.midY)
            }
            // Where the island will land: its own outline, flat against the edge it is going to.
            if let hot {
                let land = places.landing(hot).insetBy(dx: 0.75, dy: 0.75)
                let outline = IslandShape(cornerRadius: hot == .top ? 34 : 0, topRadius: hot == .top ? 0 : 34)
                outline
                    .fill(Color.black.opacity(0.6))
                    .overlay(outline.stroke(Self.accent, lineWidth: 1.5))
                    .frame(width: land.width, height: land.height)
                    .position(x: land.midX, y: land.midY)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.12), value: hot)
    }
}
