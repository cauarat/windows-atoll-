import Combine
import SwiftUI

/// The island's open and close motion, in one place.
///
/// Every dimension that grows or shrinks with the island — the window, the
/// container's width and height, its corner radius — reads these, so the whole
/// shape moves as one object rather than as several things that happen to be
/// animating nearby.
///
/// Opening springs and closing runs a curve: a spring overshoots, which reads as
/// life on the way out of the notch and as a wobble on the way back in.
///
/// Kept in step with `windows/src/core/anim.ts`, which has the same two
/// constants and integrates the same spring.
enum IslandMotion {

    /// SwiftUI spring response, seconds. Also how long the FSM waits for the
    /// open animation to land before starting a notification's hold.
    static let openResponse: Double = 0.34
    static let openDamping: Double = 0.78

    /// Close curve duration, seconds.
    static let closeDuration: Double = 0.22

    /// Growing: springs, with a little overshoot.
    static let open: Animation = .spring(response: openResponse, dampingFraction: openDamping)

    /// Shrinking: a curve, so the island settles into the notch without wobbling.
    static let close: Animation = .timingCurve(0.45, 0, 0.2, 1, duration: closeDuration)

    /// The motion for a change in this direction.
    static func forGrowing(_ growing: Bool) -> Animation { growing ? open : close }

    /// How far a change has to be before it gets the calmest spring.
    static let fullTravel: CGFloat = 400

    /// Growing, with the overshoot taken out in proportion to the distance.
    ///
    /// At damping 0.78 the open spring overshoots about 4.5 %. Over the 16 pt a
    /// card grows nobody sees it; over the 490 pt to a full screen it is a 20 pt
    /// bounce of the top of the display, at speed. At zero travel this is the
    /// shipping spring exactly, so nothing that exists today moves.
    static func grow(travel d: CGFloat) -> Animation {
        let t = Double(min(1, abs(d) / fullTravel))
        return .spring(response: openResponse + 0.16 * t,
                       dampingFraction: min(0.96, openDamping + 0.18 * t))
    }

    /// Shrinking, lengthened in proportion to the distance — the mirror of
    /// `grow(travel:)`, and the same 0.16 s of slack over the same 400 pt.
    ///
    /// The close curve is 0.22 s whatever it is closing. Over the 16 pt a card
    /// gives back that is right. Over the 600 pt a full screen gives back it is
    /// a snap, against an opening spring that takes half again as long to
    /// settle — which is what made shutting the site feel like a different
    /// animation from opening it. At zero travel this is the shipping curve
    /// exactly, so nothing small moves.
    static func shrink(travel d: CGFloat) -> Animation {
        let t = Double(min(1, abs(d) / fullTravel))
        return .timingCurve(0.45, 0, 0.2, 1, duration: closeDuration + 0.16 * t)
    }

    // MARK: Folding back into a docked tab

    /// Spring response for a card folding back into a docked tab, seconds.
    ///
    /// The close curve is built to tuck a card back under the bezel it came
    /// out of, and it can be quick because the notch hides the end of it. A
    /// tab has no notch: a 640 pt card turns into a 60 pt column out in the
    /// open, watched the whole way. On the 0.22 s curve that read as a snap:
    /// the card went blank, slid sideways as a black slab and then jumped
    /// into the tab. Critically damped, so it slows into the tab and never
    /// overshoots it, over about the time the card took to open.
    static let tabCloseResponse: Double = 0.46

    /// Shrinking into a docked tab.
    static let tabClose: Animation = .spring(response: tabCloseResponse, dampingFraction: 1.0)

    /// How long a card's contents take to fade as it folds, seconds. Short of
    /// the fold itself, so the words are gone before the shape is small enough
    /// to cut them, and long enough to be seen going rather than vanishing.
    static let contentFadeOut: Double = 0.16

    /// The tab's own column fades back in once the card is most of the way to
    /// being a tab again, not while it is still a wide black card.
    static let tabContentDelay: Double = 0.22
    static let tabContentFadeIn: Double = 0.22

    /// The fold for a card closing: the tab's spring into a docked tab, the
    /// travel-scaled curve everywhere else.
    static func shrink(travel d: CGFloat, intoTab: Bool) -> Animation {
        intoTab ? tabClose : shrink(travel: d)
    }

    /// Opening out of a docked tab: the fold played forwards. On the notch's
    /// quicker, slightly bouncy spring the card burst out of the tab faster
    /// than it went back in, overshot, and its contents arrived full size
    /// ahead of the shape that had to hold them. One spring both ways makes
    /// it read as one gesture.
    static let tabOpen: Animation = tabClose

    /// The spring for a mode change: the tab's own both ways on a docked tab,
    /// the notch's everywhere else.
    static func modeChange(shrinking: Bool, travel d: CGFloat, onTab: Bool) -> Animation {
        if onTab { return shrinking ? tabClose : tabOpen }
        return shrinking ? shrink(travel: d) : open
    }

    /// How long a card takes to grow out of a tab or fold back into one, near
    /// enough for the spring to have settled, seconds.
    static let tabMorphDuration: Double = 0.6

    // MARK: In the hand

    /// Everything the island does in a hand, and on its way out of it: the bar
    /// standing up as a tab and lying back down, the ears and shoulders it
    /// grows as it is put down, the glide into its spot. One spring for all of
    /// it, so the shape and what it holds arrive together, and without a
    /// bounce, which at a bezel read as the island missing its place.
    static let carryMorph: Animation = .spring(response: 0.43, dampingFraction: 1.0)

    /// 0 up to `a`, 1 from `b`, and an S between.
    static func smooth(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }
}

// MARK: - Animating a change on an ObservableObject

extension IslandMotion {

    /// `withAnimation`, for a change to an `ObservableObject` that other
    /// changes may follow before the turn ends.
    ///
    /// SwiftUI keeps one pending transaction. When the object changes again
    /// under a different one — plainly, after this animated change — SwiftUI
    /// first commits the pending transaction, synchronously, from inside
    /// `objectWillChange`. `@Published` sends that in `willSet`, before the
    /// new value is stored, so every view that commit builds or re-evaluates
    /// reads the property as it was and is marked up to date, and nothing
    /// tells it otherwise until something else on the object changes.
    ///
    /// That is how a "New message" list opened from the ring drew Home inside
    /// its own 240 pt: `setMode` animated the island open on Home, then
    /// `openByRequest` set `.compose` outside the animation. The cards the
    /// opening inserted were built in that commit, still on Home — the
    /// header's Home tab lit, Home's card drawn — while Mochi and the island's
    /// size, which were on screen before and read again afterwards, followed
    /// `.compose`. It stayed so until anything else on `AppState` changed.
    ///
    /// Sending `objectWillChange` straight after commits the animated
    /// transaction here, where everything it touches has been stored; what
    /// follows in the same turn is then an ordinary change, read once it is.
    /// tests/IslandMotionCommitTests.swift renders the shape.
    @MainActor
    static func animate<Object: ObservableObject>(
        _ animation: Animation, committing object: Object, _ change: () -> Void
    ) where Object.ObjectWillChangePublisher == ObservableObjectPublisher {
        commit(Transaction(animation: animation), to: object, change)
    }

    /// The same for a change that brings its own transaction: one that must
    /// not animate at all, say.
    ///
    /// An island already on screen is not safe from it either. A change under
    /// a second transaction reaches the views one at a time, and one of the
    /// first can commit what is pending when the next is told: it is drawn
    /// again before the new value is there, and is not told a second time.
    /// Which views come first is anyone's guess, so it went wrong now and
    /// then. That is how an island that hopped from a bar on one display to a
    /// docked tab on the next stayed a 380 pt bar against the side, with the
    /// tab's handle under it. tests/IslandHopTests.swift renders that shape.
    @MainActor
    static func commit<Object: ObservableObject>(
        _ transaction: Transaction = Transaction(), to object: Object, _ change: () -> Void
    ) where Object.ObjectWillChangePublisher == ObservableObjectPublisher {
        withTransaction(transaction, change)
        object.objectWillChange.send()
    }

    /// For what has to be there at once, with nothing left springing: the
    /// island put down on another display.
    ///
    /// Turning animations off is not that. SwiftUI leaves a spring already
    /// running to finish, and adds what is left of it to the new value. A card
    /// still folding when the pointer crossed to the next display was drawn
    /// there 824 pt wide and 76 less than nothing high, for as long as the
    /// spring had to go, and heights below zero have crashed the app. An
    /// animation that takes over the one that is running and is over at once
    /// leaves the new value alone.
    ///
    /// Only for values that change: one that is set to what it already was
    /// stays on its spring.
    static var still: Transaction {
        var t = Transaction(animation: Animation(Halt()))
        // Nor may a view put an animation of its own in its place.
        t.disablesAnimations = true
        return t
    }

    private struct Halt: CustomAnimation {
        func animate<V: VectorArithmetic>(value: V, time: TimeInterval,
                                          context: inout AnimationContext<V>) -> V? { nil }

        func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval,
                                              context: inout AnimationContext<V>) -> Bool { true }
    }
}
