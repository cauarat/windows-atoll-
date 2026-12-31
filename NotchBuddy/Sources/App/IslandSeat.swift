import SwiftUI

/// The island's black and the lights round it, put where they are at every
/// frame by the outline itself.
///
/// Laid out like the rest of the island, the outline had its size from one
/// spring and its place from another, SwiftUI's own for whatever moves in a
/// layout. The two start together and end together, and on a busy frame one
/// was seen to run a few frames ahead of the other: a card 550 pt wide standing
/// where one of 430 goes, 60 pt off its middle, with as much of the light on
/// the edge of the screen missing on its other side.
///
/// Here the size has the one spring there is. The point of the island that
/// stays put (`IslandPlacement.hold`) and the size the outline has now give
/// its corner, so whatever that spring does the island is in its place.
///
/// What is on the island or hung off it goes with it the same way
/// (`islandRide`).
struct IslandSeat<Content: View>: View, Animatable {
    var shape: IslandShape
    let pin: IslandPin
    /// Drawn from the island's top left corner, for the outline as it is and
    /// that corner's place in the panel.
    let content: (IslandShape, CGPoint) -> Content

    init(shape: IslandShape, placement: IslandPlacement,
         @ViewBuilder content: @escaping (IslandShape, CGPoint) -> Content) {
        self.shape = shape
        pin = IslandPin(placement, size: CGSize(width: shape.width, height: shape.height))
        self.content = content
    }

    nonisolated var animatableData: IslandShape.AnimatableData {
        get { shape.animatableData }
        set { shape.animatableData = newValue }
    }

    var body: some View {
        IslandPinned(size: CGSize(width: shape.width, height: shape.height), pin: pin) { origin in
            ZStack(alignment: .topLeading) {
                content(shape, origin)
            }
            .frame(width: max(0, shape.width), height: max(0, shape.height), alignment: .topLeading)
            .offset(x: origin.x, y: origin.y)
            // Every frame is told where it is: a spring on the way there would
            // be the second one again.
            .transaction { $0.animation = nil }
        }
    }
}

/// The point of the island that stays put.
struct IslandPin {
    /// Where it is in the panel, and which one of the island's it is.
    var at: CGPoint
    var hold: CGPoint
    /// The size it is worked out for, not used to draw: a spring is
    /// stopped by a value that changes (`IslandMotion.still`), and on a
    /// change of display that hair may be the only one.
    var resting: CGSize

    init(_ placement: IslandPlacement, size: CGSize) {
        at = placement.held(w: size.width, h: size.height)
        hold = placement.hold
        resting = size
    }
}

/// Hands on where the corner of an island this size is.
///
/// The place moves apart from the size: in the hand it follows the pointer
/// with no spring at all, and would end the one the outline is on.
private struct IslandPinned<Content: View>: View, Animatable {
    /// As it is now: whoever makes one is on the island's spring.
    let size: CGSize
    var pin: IslandPin
    @ViewBuilder let content: (CGPoint) -> Content

    nonisolated var animatableData: AnimatablePair<CGPoint.AnimatableData,
                                                   AnimatablePair<CGPoint.AnimatableData, CGSize.AnimatableData>> {
        get { .init(pin.at.animatableData, .init(pin.hold.animatableData, pin.resting.animatableData)) }
        set {
            pin.at.animatableData = newValue.first
            pin.hold.animatableData = newValue.second.first
            pin.resting.animatableData = newValue.second.second
        }
    }

    var body: some View {
        content(CGPoint(x: pin.at.x - pin.hold.x * size.width,
                        y: pin.at.y - pin.hold.y * size.height))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// `islandRide`.
private struct IslandRide: ViewModifier, Animatable {
    var size: CGSize
    let pin: IslandPin

    nonisolated var animatableData: CGSize.AnimatableData {
        get { size.animatableData }
        set { size.animatableData = newValue }
    }

    func body(content: Content) -> some View {
        IslandPinned(size: size, pin: pin) { origin in
            // The place alone is without a spring. What is inside keeps its
            // own, worked out from the corner and not from the panel: a group,
            // or the corner moving under them would end them.
            content.transaction({ $0.animation = nil }) { $0.geometryGroup().offset(x: origin.x, y: origin.y) }
        }
    }
}

/// A card's contents, in the card as it is at every frame: as wide as it, held
/// where it is and cut to its shape by the one outline that is drawn.
///
/// Scaled, placed and cut on springs of their own, they ran behind the black
/// coming out of a tab: a row of buttons on the snow under the card, and the
/// other end of it missing.
struct IslandCardFit: ViewModifier, Animatable {
    var shape: IslandShape
    /// How far down the contents start.
    let top: CGFloat
    /// How far in from the card's left edge.
    var lead: CGFloat
    /// The size they are laid out at, to be made as small as the card with it.
    /// Nil leaves them as they are.
    let full: CGSize?
    /// The tab they come out of and go into.
    let tab: CGSize

    nonisolated var animatableData: AnimatablePair<IslandShape.AnimatableData, CGFloat> {
        get { .init(shape.animatableData, lead) }
        set {
            shape.animatableData = newValue.first
            lead = newValue.second
        }
    }

    /// How big they are in a card this wide, 0…1.
    nonisolated static func scale(_ width: CGFloat, of full: CGSize?) -> CGFloat {
        guard let full, full.width > 0 else { return 1 }
        return min(1, max(0, width / full.width))
    }

    /// 1 down to half size, gone by an eighth: smoothstep between.
    nonisolated static func opacity(_ scale: CGFloat) -> CGFloat {
        let t = min(1, max(0, (scale - 0.12) / 0.38))
        return t * t * (3 - 2 * t)
    }

    /// How far down their top is at that scale: from the middle of the tab to
    /// the top of the card. By the scale alone, so a card given another height
    /// on the way does not move them.
    nonisolated static func drop(_ scale: CGFloat, of full: CGSize?, tab: CGSize) -> CGFloat {
        guard let full, full.width > tab.width else { return 0 }
        let least = tab.width / full.width
        return (1 - scale) * (tab.height - full.height * least) / (2 * (1 - least))
    }

    func body(content: Content) -> some View {
        let s = Self.scale(shape.width, of: full)
        content
            // Of no size of their own: they come and go, and what they fill
            // would spring from nothing as a card is put in.
            .frame(width: 0, height: 0, alignment: .topLeading)
            // None of this is on a spring: it is told at every frame. What moves
            // inside keeps its own, worked out from the contents' corner.
            .transaction({ $0.animation = nil }) {
                $0.geometryGroup()
                    .scaleEffect(s, anchor: .topLeading)
                    .opacity(Self.opacity(s))
                    .offset(x: lead, y: top + Self.drop(s, of: full, tab: tab))
                    .frame(width: max(0, shape.width), height: max(0, shape.height), alignment: .topLeading)
                    .clipShape(shape)
            }
    }
}

/// What rests on the island, cut to the outline while a card opens out of it or
/// folds into it.
struct IslandColumnClip: Shape {
    var outline: IslandShape
    /// At rest: nothing is cut.
    let loose: Bool

    nonisolated var animatableData: IslandShape.AnimatableData {
        get { outline.animatableData }
        set { outline.animatableData = newValue }
    }

    nonisolated func path(in rect: CGRect) -> Path {
        loose ? Path(rect.insetBy(dx: -1000, dy: -1000)) : outline.path(in: rect)
    }
}

/// The foot of a docked tab, kept on the bezel's bottom corner of the outline
/// as it is, and lowered by as much of the shoulder as it has lost.
struct IslandFootFit: ViewModifier, Animatable {
    var shape: IslandShape
    let mirrored: Bool

    nonisolated var animatableData: IslandShape.AnimatableData {
        get { shape.animatableData }
        set { shape.animatableData = newValue }
    }

    func body(content: Content) -> some View {
        content
            // Hung from its corner, whatever its own size is doing.
            .frame(width: 0, height: 0, alignment: mirrored ? .bottomTrailing : .bottomLeading)
            .transaction({ $0.animation = nil }) {
                $0.geometryGroup()
                    .offset(x: mirrored ? shape.width : 0,
                            y: shape.height + IslandTabLayout.earRadius * (1 - shape.shoulder))
                    .frame(width: max(0, shape.width), height: max(0, shape.height), alignment: .topLeading)
                    .clipShape(shape)
            }
    }
}

extension View {
    /// Laid out from the island's top left corner, and carried by it: where the
    /// black is at this very frame, not where a spring of its own has got to.
    /// `size` is the one the island is going to.
    func islandRide(_ size: CGSize, _ placement: IslandPlacement) -> some View {
        modifier(IslandRide(size: size, pin: IslandPin(placement, size: size)))
    }
}
