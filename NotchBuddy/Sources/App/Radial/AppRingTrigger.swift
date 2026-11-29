import CoreGraphics
import Foundation

/// What the input layer tells the gesture machine. Points are in the event
/// tap's space: global, origin at the top left of the primary display, y down.
enum AppRingInput: Equatable, Sendable {
    /// The trigger went down: a mouse button, the shortcut, three fingers.
    case press(AppRingTriggerSource, at: CGPoint, t: TimeInterval)
    /// That trigger came back up.
    case release(AppRingTriggerSource, at: CGPoint, t: TimeInterval)
    case move(to: CGPoint)
    /// A click while the ring is open for clicking.
    case click(at: CGPoint)
    case escape
}

/// What the machine asks for. Whether a direction lands on a slot is the
/// controller's business: it knows the ring. The machine only knows phases.
enum AppRingOutput: Equatable, Sendable {
    /// Show the ring for a press at this point; `sticky` when it opens for
    /// clicking straight away (a three-finger tap).
    case open(at: CGPoint, sticky: Bool)
    /// The direction to aim along, measured from the press point while held
    /// and from the ring's centre while open for clicking. Nil: no target.
    case aim(CGVector?)
    /// Released quickly without aiming: stay up for a click.
    case becomeSticky
    /// Run whatever this direction lands on.
    case commit(CGVector)
    case close
    /// Pressed twice, quickly, in the middle: back to the app before.
    case previousApp
}

/// Turns presses, moves and releases into "open", "aim", "commit" and "close".
///
/// Pure, so every rule that decides what a gesture means is tested, and the
/// Windows twin (`gesture.rs`) runs the same fixtures
/// (`tests/fixtures/app-ring/gesture.json`).
struct AppRingTriggerMachine: Equatable, Sendable {

    enum Phase: Equatable, Sendable {
        case idle
        case holding(AppRingTriggerSource, from: CGPoint, since: TimeInterval)
        case sticky(pressedAt: CGPoint, openedAt: TimeInterval)
    }

    private(set) var phase: Phase = .idle
    /// The ring's centre once the controller has placed it (it may move off
    /// the press point to stay on screen) and its outer radius.
    private(set) var center: CGPoint = .zero
    private(set) var outer: CGFloat = 0
    private(set) var far = false
    var doublePressEnabled = AppRingCatalog.Defaults.doublePress

    var isOpen: Bool { phase != .idle }

    /// The controller placed the ring.
    mutating func placed(center: CGPoint, outer: CGFloat) {
        self.center = center
        self.outer = outer
    }

    /// A commit that opened a fan (the Notchy slot, "+n") keeps the ring up
    /// for the next click. Dated far enough back that it is never mistaken
    /// for the first half of a double press.
    mutating func stayOpenForClick(at p: CGPoint) {
        phase = .sticky(pressedAt: p, openedAt: -.infinity)
        far = false
    }

    /// The controller closed the ring for a reason of its own: a commit from
    /// the keyboard, a Space change, the master switch.
    mutating func reset() {
        phase = .idle
        far = false
    }

    mutating func step(_ input: AppRingInput) -> [AppRingOutput] {
        switch (phase, input) {

        case (.idle, .press(let source, let p, let t)):
            // A three-finger tap, or a button somewhere: nothing is held, so
            // there is nothing to flick with — it opens for clicking.
            if source == .trackpadTap || source == .button {
                phase = .sticky(pressedAt: p, openedAt: t)
                return [.open(at: p, sticky: true)]
            }
            phase = .holding(source, from: p, since: t)
            far = false
            return [.open(at: p, sticky: false)]

        case (.idle, _):
            return []

        case (.holding(_, let from, _), .move(let q)):
            far = isFar(q)
            let v = CGVector(dx: q.x - from.x, dy: q.y - from.y)
            let aimed = !far && AppRingGeometry.length(v) > AppRingCatalog.deadZone
            return [.aim(aimed ? v : nil)]

        case (.holding(let source, let from, let since), .release(let s, let q, let t)):
            guard s == source else { return [] }
            if isFar(q) { phase = .idle; return [.close] }
            let v = CGVector(dx: q.x - from.x, dy: q.y - from.y)
            if AppRingGeometry.length(v) > AppRingCatalog.deadZone {
                phase = .idle
                return [.commit(v)]
            }
            if t - since <= AppRingCatalog.quickPress {
                phase = .sticky(pressedAt: from, openedAt: since)
                return [.becomeSticky]
            }
            // Held, then let go without going anywhere: "never mind".
            phase = .idle
            return [.close]

        case (.holding, .escape):
            phase = .idle
            return [.close]

        case (.holding, _):
            // Another source pressing or releasing while one is held, or a
            // click: the held trigger owns the gesture.
            return []

        case (.sticky, .move(let q)):
            let v = CGVector(dx: q.x - center.x, dy: q.y - center.y)
            return [.aim(inReach(v) ? v : nil)]

        case (.sticky, .click(let q)):
            let v = CGVector(dx: q.x - center.x, dy: q.y - center.y)
            phase = .idle
            return inReach(v) ? [.commit(v)] : [.close]

        case (.sticky(let pressedAt, let openedAt), .press(_, let q, let t)):
            phase = .idle
            let fromPress = CGVector(dx: q.x - pressedAt.x, dy: q.y - pressedAt.y)
            if doublePressEnabled, t - openedAt <= AppRingCatalog.doublePress,
               AppRingGeometry.length(fromPress) <= AppRingCatalog.deadZone {
                return [.close, .previousApp]
            }
            let v = CGVector(dx: q.x - center.x, dy: q.y - center.y)
            return inReach(v) ? [.commit(v)] : [.close]

        case (.sticky, .escape):
            phase = .idle
            return [.close]

        case (.sticky, .release):
            // The release of the press that made it sticky, or of a second
            // press that already closed it: nothing to do.
            return []
        }
    }

    private func isFar(_ q: CGPoint) -> Bool {
        outer > 0 && AppRingGeometry.length(CGVector(dx: q.x - center.x, dy: q.y - center.y))
            > outer + AppRingCatalog.cancelBeyond
    }

    private func inReach(_ v: CGVector) -> Bool {
        let d = AppRingGeometry.length(v)
        return d > AppRingCatalog.deadZone && d < outer + AppRingCatalog.stickyReach
    }
}

/// Decides, on the event tap's thread, which button events the ring takes and
/// which go on to the app under the pointer.
///
/// The one rule that matters: a release goes where its press went. A press the
/// ring swallowed has its release swallowed too, or the app below gets an
/// orphan up; a press that went to the app has its release go to the app too,
/// or the app is left believing a button is still down. A release nobody saw
/// pressed passes — a stray up is harmless, a swallowed one is not.
struct AppRingButtonGate: Equatable, Sendable {

    enum Decision: Equatable, Sendable {
        /// Let the event through untouched.
        case pass
        /// Swallow it. `report` says whether the ring needs to hear about it.
        case swallow(report: Bool)
    }

    private var owners: [Int64: Bool] = [:]   // button or key → owned by the ring

    /// A trigger went down. `passThrough`: the app under the pointer is one the
    /// user lets keep its middle click.
    mutating func triggerDown(_ id: Int64, ringOpen: Bool, passThrough: Bool) -> Decision {
        if owners[id] == true { return .swallow(report: false) }    // key repeat
        if !ringOpen && passThrough {
            owners[id] = false
            return .pass
        }
        owners[id] = true
        return .swallow(report: true)
    }

    mutating func up(_ id: Int64) -> Decision {
        guard let owned = owners.removeValue(forKey: id) else { return .pass }
        return owned ? .swallow(report: true) : .pass
    }

    /// A drag (or a repeat) of a button already down.
    func dragged(_ id: Int64) -> Decision {
        owners[id] == true ? .swallow(report: true) : .pass
    }

    func owns(_ id: Int64) -> Bool { owners[id] == true }

    /// The hardware says nothing is held, or the tap was turned back on after
    /// a timeout: forget everything, so nothing stays swallowed.
    mutating func reset() { owners.removeAll() }
}
