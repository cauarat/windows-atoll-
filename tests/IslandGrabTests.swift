import CoreGraphics
import Foundation

/// Picking the island up, without a pointer: where a press can start it, when
/// a press becomes a drag, the island staying shut under the hand that just
/// put it down, and a card opened by a click staying open until the pointer
/// has been on it. `core/grab.ts` is checked against the same cases by
/// `tests/island-grab.ts`.
@main
enum IslandGrabTests {

    static var failures = 0

    static func check(_ label: String, _ got: Any, _ expected: Any) {
        let g = String(describing: got), e = String(describing: expected)
        if g == e {
            print("  ✓ \(label)")
        } else {
            print("  ✗ \(label)")
            print("    got:      \(g)")
            print("    expected: \(e)")
            failures += 1
        }
    }

    typealias G = IslandGrab

    static func main() {
        print("IslandGrab — where a press can pick it up")

        // A 640-wide card on a MacBook whose notch is 185 wide.
        let zone = G.headerZone(islandWidth: 640, notchWidth: 185)
        check("the middle of the header, as wide as the notch", zone,
              CGRect(x: 227.5, y: 0, width: 185, height: 42))
        check("clear of the tabs on the left", zone.minX >= G.headerButtons, true)
        check("clear of the icons on the right", zone.maxX <= 640 - G.headerButtons, true)
        let narrow = G.headerZone(islandWidth: 300, notchWidth: 185)
        check("on a narrow card it shrinks rather than cover a button", narrow.width, CGFloat(60))
        check("…and with no room left, there is no zone", G.headerZone(islandWidth: 200, notchWidth: 185).width,
              CGFloat(0))
        let handle = G.handleZone(tab: CGSize(width: 56, height: 152))
        check("a tab's handle is just past its lower end", handle.minY, CGFloat(152))
        check("…as wide as the tab", (handle.minX, handle.width), (CGFloat(0), CGFloat(56)))
        check("…and reaches 24 under it", handle.height, CGFloat(24))

        print("\nIslandGrab — when a press becomes a drag")

        var g = G.Gesture()
        check("nothing pressed, nothing moves", g.move(to: CGPoint(x: 50, y: 50)), G.Outcome.none)
        g.press(at: CGPoint(x: 10, y: 10))
        check("a hand that wavers stays a click", g.move(to: CGPoint(x: 13, y: 12)), G.Outcome.none)
        check("…so letting go is the click it always was", g.release(), G.Outcome.click)
        g.press(at: CGPoint(x: 10, y: 10))
        check("past four points it lifts", g.move(to: CGPoint(x: 15, y: 10)), G.Outcome.lift)
        check("…once", g.move(to: CGPoint(x: 400, y: 300)), G.Outcome.none)
        check("…and is carried", g.isCarrying, true)
        check("letting go drops it", g.release(), G.Outcome.drop)
        check("…and the gesture is over", g.isActive, false)
        check("a release with nothing pressed is nothing", g.release(), G.Outcome.none)
        g.press(at: .zero)
        g.cancel()
        check("cancelled, a release is nothing", g.release(), G.Outcome.none)

        print("\nIslandGrab — after the drop")

        var gate = G.HoverGate()
        check("normally the pointer on it is over it", gate.hovering(inside: true), true)
        check("…and a pointer elsewhere is not", gate.hovering(inside: false), false)
        gate.afterDrop()
        check("just dropped, the hand on it does not open it", gate.hovering(inside: true), false)
        check("…however long it stays", gate.hovering(inside: true), false)
        check("leaving does not open it either", gate.hovering(inside: false), false)
        check("coming back does", gate.hovering(inside: true), true)
        check("and leaving again is a leave", gate.hovering(inside: false), false)

        print("\nIslandGrab — opened by a click")

        var clicked = G.HoverGate()
        clicked.afterClickOpen()
        check("a click-opened card waits for the pointer", clicked.awaitingPointer, true)
        check("a pointer off the card still counts as on it", clicked.hovering(inside: false), true)
        check("…however long it stays off", clicked.hovering(inside: false), true)
        check("reaching the card ends the wait", clicked.hovering(inside: true), true)
        check("…and nothing is waiting any more", clicked.awaitingPointer, false)
        check("leaving after that is a leave", clicked.hovering(inside: false), false)
        clicked.afterClickOpen()
        clicked.folded()
        check("folded before the pointer got there, elsewhere is elsewhere",
              clicked.hovering(inside: false), false)
        clicked.afterDrop()
        clicked.afterClickOpen()
        check("a click after a drop ends the quiet", clicked.quiet, false)
        check("…and the card it opened waits too", clicked.hovering(inside: false), true)

        print("\nIslandGrab — a card that changes shape as it opens")

        // The island keeps a pointer that has not moved when it changes shape
        // under it. A card asked for from the ring changes the island's view,
        // so that grace was read as the pointer arriving, on the first frame,
        // and the card folded half a second later with nobody near it.
        var shaped = G.HoverGate()
        shaped.afterClickOpen()
        check("a shape that changed is not the pointer arriving",
              shaped.hovering(inside: false, reshaped: true), true)
        check("…so the card still waits for it", shaped.awaitingPointer, true)
        check("…and stays once the grace is over", shaped.hovering(inside: false), true)
        check("the pointer arriving ends the wait", shaped.hovering(inside: true), true)
        check("…after which a shape changing under it keeps it",
              shaped.hovering(inside: false, reshaped: true), true)
        check("…and leaving is leaving", shaped.hovering(inside: false), false)

        print("\nIslandGrab — a card to write on")

        var under = G.HoverGate()
        under.afterClickOpen(untilVisited: true)
        check("opened under the pointer, it is on it", under.hovering(inside: true), true)
        check("…and stays on it for as long as it rests there", under.hovering(inside: true), true)
        check("moving off is not leaving: it never came", under.hovering(inside: false), true)
        check("…however long it stays off", under.hovering(inside: false), true)
        check("coming back is the visit", under.hovering(inside: true), true)
        check("…and leaving after that is a leave", under.hovering(inside: false), false)

        var far = G.HoverGate()
        far.afterClickOpen(untilVisited: true)
        check("opened away from the pointer, it waits", far.hovering(inside: false), true)
        check("…the pointer arriving is the visit", far.hovering(inside: true), true)
        check("…and leaving is a leave", far.hovering(inside: false), false)

        var tab = G.HoverGate()
        tab.afterClickOpen()
        check("a tab's card the pointer is already on", tab.hovering(inside: true), true)
        check("…folds when it leaves, as before", tab.hovering(inside: false), false)

        var gone = G.HoverGate()
        gone.afterClickOpen(untilVisited: true)
        check("a card to write on, up under the pointer", gone.hovering(inside: true), true)
        gone.folded()
        gone.afterClickOpen()
        check("…that folded leaves nothing for the next one: on it…", gone.hovering(inside: true), true)
        check("…and off it is a leave", gone.hovering(inside: false), false)

        print(failures == 0 ? "\nAll good." : "\n\(failures) failed.")
        exit(failures == 0 ? 0 : 1)
    }
}
