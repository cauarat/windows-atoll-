import Foundation

/// The trip out to Finder for a file, with a card waiting to be written on.
///
/// A card opened to write to somebody folds when the pointer comes to it and
/// goes with nothing written (`ComposeRules.holdsCard`), and fetching a file
/// looks exactly like that: the pointer has to leave to pick the file up. The
/// card was gone before the drag began, and the file landed on a closed island.
///
/// So the card waits for somebody who went to Finder, and one that folded
/// anyway comes back, for the same person, the moment files are being dragged.
/// Pure, so `tests/FileFetchTests.swift` can ask it: the controller hands it
/// the button, the drag pasteboard's count and what is in front.
struct FileFetch: Equatable, Sendable {
    /// How long an unwritten card waits for somebody who went to Finder.
    static let patience: TimeInterval = 30
    /// How long after it folded a drag of files still brings it back.
    static let callback: TimeInterval = 120

    /// Files are being dragged, somewhere on the Mac.
    private(set) var dragging = false
    /// The card on screen is one a drag brought back.
    private(set) var broughtBack = false

    /// When the pointer went off the card. Nil while it is on it.
    private var leftAt: Date?
    /// When an unwritten card folded because the pointer left it.
    private var foldedAt: Date?
    /// The drag pasteboard's change count, as last seen with no drag running.
    private var knownCount: Int?

    enum Drag: Equatable, Sendable { case began, ended }

    // MARK: The drag

    /// One frame: whether a drag of files just began, or just ended.
    ///
    /// A drag puts what it carries on the drag pasteboard as it starts, so a
    /// count that moves with the button down is a drag starting. What was
    /// there before is the last one's, whenever that was: the first frame of a
    /// watch only takes note of it.
    mutating func frame(watching: Bool, buttonDown: Bool, changeCount: Int,
                        holdsFiles: () -> Bool) -> Drag? {
        guard watching || dragging else { knownCount = nil; return nil }
        if dragging {
            guard !buttonDown else { return nil }
            dragging = false
            knownCount = changeCount
            return .ended
        }
        let known = knownCount
        knownCount = changeCount
        guard let known, known != changeCount, buttonDown, holdsFiles() else { return nil }
        dragging = true
        return .began
    }

    // MARK: The card waiting

    mutating func pointerLeft(at now: Date) { leftAt = now }
    mutating func pointerCame() { leftAt = nil }

    /// Whether the card stays without the pointer: while files are on their way
    /// to it, or — a card being written on, with nothing on it yet — while
    /// Finder is where the user went, for as long as `patience`.
    func holds(catching: Bool, composing: Bool, finderInFront: Bool, now: Date) -> Bool {
        guard catching else { return false }
        if dragging { return true }
        guard composing, finderInFront, let leftAt else { return false }
        return now.timeIntervalSince(leftAt) < Self.patience
    }

    // MARK: The card called back

    /// The card folded. `unwritten` is one the pointer left with nothing on
    /// it; closed any other way it was put away on purpose, and stays away.
    mutating func folded(unwritten: Bool, at now: Date) {
        leftAt = nil
        broughtBack = false
        foldedAt = unwritten ? now : nil
    }

    /// Whether files dragged now bring the last card back.
    func callsBack(now: Date) -> Bool {
        guard let foldedAt else { return false }
        return now.timeIntervalSince(foldedAt) < Self.callback
    }

    /// The card is back up for the drag.
    mutating func cameBack() {
        foldedAt = nil
        broughtBack = true
    }

    /// The drag that brought the card back is over. True when the card should
    /// go with it: nothing was dropped on it, and nobody came to it.
    mutating func settles(visited: Bool, holdsSomething: Bool) -> Bool {
        defer { broughtBack = false }
        return broughtBack && !visited && !holdsSomething
    }
}
