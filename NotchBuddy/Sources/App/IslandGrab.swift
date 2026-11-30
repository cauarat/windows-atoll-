import CoreGraphics
import Foundation

/// Picking the island up: where a press can start it, and when a press has
/// become a drag.
///
/// The island opens the moment the pointer reaches it, so it is almost never
/// resting under a hand that could press on it. A hold on the resting island
/// was the old way in, and nobody could reach it. The open card is what is
/// under the hand, so that is what can be picked up — by the middle of its
/// header, which every card leaves empty for the notch.
///
/// Pure, so it is asserted headlessly. The window controller and island.ts
/// (`core/grab.ts`) each wire it to their own events.
enum IslandGrab {

    /// How far a press travels before it is a drag rather than a click. Small:
    /// a press here never meant anything else, so there is nothing to protect.
    static let threshold: CGFloat = 4

    /// The band at the top of every open card: 8 pt of padding, then the 34 pt
    /// header with its tabs on the left and its icons on the right.
    static let headerHeight: CGFloat = 42

    /// The header's own buttons reach this far in from each end; the zone stops
    /// short of them on a narrow card.
    static let headerButtons: CGFloat = 120

    /// How far past a docked tab's lower end its handle can be caught —
    /// `IslandTabLayout.handleReach`, the band the window keeps for the arc.
    static let handleReach: CGFloat = 24

    // MARK: – Where a press can pick it up

    /// The middle of the open card's header, island-local and y-down: as wide as
    /// the notch, which is the empty `Spacer` between the tabs and the icons.
    static func headerZone(islandWidth w: CGFloat, notchWidth nw: CGFloat) -> CGRect {
        let zw = min(nw, max(0, w - 2 * headerButtons))
        return CGRect(x: (w - zw) / 2, y: 0, width: zw, height: headerHeight)
    }

    /// The handle under a docked tab, island-local: the band just past the
    /// tab's bottom tip, as wide as the tab — the arc never leaves its width.
    static func handleZone(tab: CGSize) -> CGRect {
        CGRect(x: 0, y: tab.height, width: tab.width, height: handleReach)
    }

    // MARK: – When a press becomes a drag

    enum Outcome: Equatable, Sendable {
        case none
        /// A press that went nowhere: what the press always did.
        case click
        /// The press just travelled past the threshold.
        case lift
        /// Let go while carrying.
        case drop
    }

    struct Gesture: Equatable, Sendable {
        enum Phase: Equatable, Sendable {
            case idle
            case pressed(CGPoint)
            case carrying
        }

        private(set) var phase: Phase = .idle

        var isCarrying: Bool { phase == .carrying }
        var isActive: Bool { phase != .idle }

        mutating func press(at p: CGPoint) { phase = .pressed(p) }

        /// `.lift` the moment a press travels past the threshold, once.
        mutating func move(to p: CGPoint) -> Outcome {
            guard case .pressed(let start) = phase else { return .none }
            guard hypot(p.x - start.x, p.y - start.y) > IslandGrab.threshold else { return .none }
            phase = .carrying
            return .lift
        }

        mutating func release() -> Outcome {
            defer { phase = .idle }
            switch phase {
            case .idle:     return .none
            case .pressed:  return .click
            case .carrying: return .drop
            }
        }

        /// Something else took the press — a sheet, the island going away.
        mutating func cancel() { phase = .idle }
    }

    // MARK: – After the drop

    /// A dropped island lands under the hand that put it there. Opening it
    /// there would undo the drop the moment it happened, so it stays shut until
    /// the pointer has left it once.
    ///
    /// The opposite case lives here too. A card opened by a click can come up
    /// away from the pointer: a docked tab's card is centred on the tab, and a
    /// tall tab's top and bottom slots are outside it. The first frame then
    /// read as the pointer leaving, and the card folded in the same breath as
    /// it opened. So a card opened by a click stays until the pointer has been
    /// on it once; from then on, leaving is leaving.
    struct HoverGate: Equatable, Sendable {
        private(set) var quiet = false
        private(set) var awaitingPointer = false

        mutating func afterDrop() { quiet = true }

        /// A click opened the card. A click is the hand asking for it, so
        /// whatever quiet a drop left is over as well.
        mutating func afterClickOpen() {
            quiet = false
            awaitingPointer = true
        }

        /// The card went — its X, Escape, a notification's hold, a carry —
        /// before the pointer ever reached it: nothing is waiting any more.
        mutating func folded() { awaitingPointer = false }

        /// Whether the pointer counts as over the island: where it is, unless
        /// the island was just put down under it, or just opened by a click
        /// and not reached yet. Asked every frame, inside or not, because a
        /// frame outside is what ends the quiet and a frame inside is what
        /// ends the wait. It answers the hover itself, not a permission to AND
        /// with one: the first cut answered "may it open?" with a yes wherever
        /// the pointer was, and the island took every pointer, anywhere, for
        /// one on it.
        mutating func hovering(inside: Bool) -> Bool {
            if awaitingPointer {
                if inside { awaitingPointer = false }
                return true
            }
            guard quiet else { return inside }
            if !inside { quiet = false }
            return false
        }
    }
}
