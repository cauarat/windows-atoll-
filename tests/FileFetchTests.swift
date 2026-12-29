import Foundation

/// The trip out to Finder for a file, with a card waiting: when the card stays,
/// when it comes back, and when it goes again.
@main
enum FileFetchTests {

    static var failures = 0

    static func check(_ label: String, _ ok: Bool) {
        print("  \(ok ? "✓" : "✗") \(label)")
        if !ok { failures += 1 }
    }

    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    static func after(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    static func main() {
        print("Seeing a drag of files")

        var f = FileFetch()
        func frame(_ down: Bool, _ count: Int, files: Bool = true, watching: Bool = true) -> FileFetch.Drag? {
            f.frame(watching: watching, buttonDown: down, changeCount: count) { files }
        }
        check("what an old drag left behind is not one", frame(true, 7) == nil && !f.dragging)
        check("nor is a press", frame(true, 7) == nil)
        check("a count that moves under the button is", frame(true, 8) == .began && f.dragging)
        check("said once", frame(true, 8) == nil && f.dragging)
        check("letting go ends it", frame(false, 8) == .ended && !f.dragging)
        check("said once too", frame(false, 8) == nil)
        check("the next one is seen as well", frame(true, 9) == .began)
        _ = frame(false, 9)
        check("dragging words is not dragging files", frame(true, 10, files: false) == nil && !f.dragging)
        _ = frame(false, 10)
        check("a count that moved with no button down is no drag", frame(false, 11) == nil && frame(true, 11) == nil)
        _ = frame(false, 11)
        check("nobody watching, nothing seen", frame(true, 12, watching: false) == nil)
        check("…and what went by meanwhile is not taken for one", frame(true, 13) == nil && !f.dragging)
        check("a drag is followed to its end, watched or not",
              frame(true, 14) == .began && frame(true, 14, watching: false) == nil && f.dragging
              && frame(false, 14, watching: false) == .ended)

        print("The card that waits")

        var w = FileFetch()
        func holds(_ s: TimeInterval, catching: Bool = true, composing: Bool = true, finder: Bool = true) -> Bool {
            w.holds(catching: catching, composing: composing, finderInFront: finder, now: after(s))
        }
        w.pointerLeft(at: start)
        check("the pointer went to Finder: it stays", holds(1))
        check("…for as long as its patience", holds(FileFetch.patience - 1))
        check("…and no longer", !holds(FileFetch.patience + 1))
        check("anywhere else, it folds as it always did", !holds(1, finder: false))
        check("a card that is only read does not wait", !holds(1, composing: false))
        check("nor one nobody is picked on yet", !holds(1, catching: false))
        w.pointerCame()
        w.pointerLeft(at: after(100))
        check("the pointer coming back starts it over", holds(101))

        _ = w.frame(watching: true, buttonDown: false, changeCount: 1) { true }
        _ = w.frame(watching: true, buttonDown: true, changeCount: 2) { true }
        check("files in the hand hold it past any patience", holds(9999, finder: false))
        check("…a card being read too", holds(9999, composing: false, finder: false))
        check("…but not one that takes no files", !holds(9999, catching: false))

        print("The card called back")

        var c = FileFetch()
        check("nothing folded, nothing to call back", !c.callsBack(now: start))
        c.folded(unwritten: true, at: start)
        check("folded by the pointer leaving: files bring it back", c.callsBack(now: after(5)))
        check("…for a while", c.callsBack(now: after(FileFetch.callback - 1)))
        check("…not for ever", !c.callsBack(now: after(FileFetch.callback + 1)))
        c.folded(unwritten: false, at: after(6))
        check("closed on purpose, it stays closed", !c.callsBack(now: after(7)))

        c.folded(unwritten: true, at: start)
        c.cameBack()
        check("called back once, not twice", !c.callsBack(now: after(1)))
        check("let go of elsewhere, it goes again", c.settles(visited: false, holdsSomething: false))
        check("…once", !c.settles(visited: false, holdsSomething: false))
        c.cameBack()
        check("a file on it keeps it", !c.settles(visited: false, holdsSomething: true))
        c.cameBack()
        check("so does the pointer having come to it", !c.settles(visited: true, holdsSomething: false))
        check("a card nobody called back is not the drag's to fold", !c.settles(visited: false, holdsSomething: false))

        print("")
        if failures == 0 { print("All file fetch tests passed.") }
        else { print("\(failures) failure(s)."); exit(1) }
    }
}
