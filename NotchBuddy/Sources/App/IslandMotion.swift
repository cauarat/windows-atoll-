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
        withAnimation(animation, change)
        object.objectWillChange.send()
    }
}
