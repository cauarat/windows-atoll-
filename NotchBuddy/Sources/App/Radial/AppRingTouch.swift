import Foundation

// Three fingers on a Mac trackpad, as rules: which frames make a tap, when a
// left click is a three-finger click, and what the trackpad setting does next
// to the system's own three-finger gestures. Pure — the watcher feeds it
// MultitouchSupport's frames, tests/AppRingTouchTests.swift feeds it tables.
//
// Mac only. Windows and Linux already turn a three-finger tap into a middle
// click in their own touchpad settings, which the ring hears as a middle press.

/// One contact in a frame, as MultitouchSupport reports it.
struct AppRingContact: Equatable, Sendable {
    /// The path: the same finger keeps it from landing to lifting.
    var id: Int32
    /// MultitouchSupport's path stage, 0…7: 3 is make-touch, 4 touching,
    /// 5 break-touch, 6 and 7 the finger lingering above the glass.
    var stage: Int32
    /// Position on the surface, 0…1 from the left and from the bottom.
    var x: Float
    var y: Float

    /// On the glass.
    var isDown: Bool { stage == 3 || stage == 4 }
}

/// MultitouchSupport's per-contact record, as the watcher reads it: 96 bytes,
/// the path id at 16, its stage at 20, the normalised position at 32 and 36 —
/// the layout every published header of the framework agrees on.
/// `AppRingTouch.isPlausible` is the guard against one that moved.
enum AppRingContactLayout {
    static let stride = 96
    static let id = 16
    static let stage = 20
    static let x = 32
    static let y = 36
    /// More contacts than this in one frame reads nothing: it is not a hand.
    static let maxContacts = 20

    /// The contacts in one frame of `count` records.
    static func contacts(_ data: UnsafeRawPointer?, count: Int) -> [AppRingContact] {
        guard let data, count > 0, count <= maxContacts else { return [] }
        return (0..<count).map { i in
            let base = i * stride
            return AppRingContact(id: data.loadUnaligned(fromByteOffset: base + id, as: Int32.self),
                                  stage: data.loadUnaligned(fromByteOffset: base + stage, as: Int32.self),
                                  x: data.loadUnaligned(fromByteOffset: base + x, as: Float.self),
                                  y: data.loadUnaligned(fromByteOffset: base + y, as: Float.self))
        }
    }
}

enum AppRingTouch {
    /// Fingers that make the gesture.
    static let fingers = 3
    /// The three land within this of each other…
    static let landWindow: TimeInterval = 0.08
    /// …lift within this of each other…
    static let liftWindow: TimeInterval = 0.10
    /// …and the whole tap, first landing to last lift, fits in this.
    static let maxDuration: TimeInterval = 0.30
    /// How far any one finger may slide, in surface widths.
    static let maxTravel: Float = 0.03
    /// A finger count older than this is not trusted for a click. Frames stop
    /// when the watcher does, and a stale three must never turn every later
    /// click into the ring.
    static let countFreshness: TimeInterval = 0.25
    /// A button pressed during a tap, or this soon before its end, makes it a
    /// click: the click path, or the system's own three-finger drag, has it.
    static let clickSlack: TimeInterval = 0.05
    /// Frames in a row that do not look like the layout this code reads,
    /// before the watcher stops listening.
    static let badFrameLimit = 30
    /// A surface narrower than this, in hundredths of a millimetre, is a
    /// Magic Mouse: fingers rest on it while clicking, which must stay a click.
    static let minTrackpadWidth: Int32 = 8_000

    /// Whether a left button press is a three-finger click: exactly three
    /// fingers, counted in a frame that is still fresh.
    static func isThreeFingerClick(fingers: Int, age: TimeInterval) -> Bool {
        fingers == Self.fingers && age >= 0 && age <= countFreshness
    }

    /// Whether a recognised tap still stands, given when a mouse button last
    /// went down (seconds ago, as `CGEventSource` reports it).
    static func tapStands(length: TimeInterval, lastButtonPress secondsAgo: TimeInterval) -> Bool {
        secondsAgo > length + clickSlack
    }

    /// Whether a frame looks like MultitouchSupport's layout as the watcher
    /// reads it. A framework that changed underneath gives garbage, and
    /// garbage must not open the ring.
    static func isPlausible(_ contacts: [AppRingContact]) -> Bool {
        contacts.count <= 20 && contacts.allSatisfy { c in
            (0...7).contains(c.stage) && (0..<1_000).contains(c.id)
                && c.x.isFinite && c.y.isFinite
                && (-0.5...1.5).contains(c.x) && (-0.5...1.5).contains(c.y)
        }
    }

    /// Whether a device is a trackpad rather than a mouse with a touch surface.
    static func isTrackpad(builtIn: Bool, surfaceWidth: Int32?) -> Bool {
        if builtIn { return true }
        guard let surfaceWidth, surfaceWidth > 0 else { return false }
        return surfaceWidth >= minTrackpadWidth
    }
}

/// Watches one device's frames for a three-finger tap.
struct AppRingTapRecognizer: Sendable {
    private struct Landing: Sendable {
        var t: TimeInterval
        var x: Float
        var y: Float
    }

    /// Fingers on the glass in the last frame.
    private(set) var touching = 0

    private var active = false
    private var startedAt: TimeInterval = 0
    private var landed: [Int32: Landing] = [:]
    private var lifted: [Int32: TimeInterval] = [:]
    private var travel: Float = 0
    private var peak = 0
    private var spoiled = false

    /// Feeds one frame, `t` in the device's own seconds. Returns the tap's
    /// length when this frame ended one.
    mutating func frame(_ contacts: [AppRingContact], at t: TimeInterval) -> TimeInterval? {
        let down = contacts.filter(\.isDown)
        touching = down.count
        if !active {
            guard !down.isEmpty else { return nil }
            active = true
            startedAt = t
            landed = [:]
            lifted = [:]
            travel = 0
            peak = 0
            spoiled = false
        }
        for c in down {
            if let start = landed[c.id] {
                // Lifted and back on the glass: two taps, or a new finger.
                if lifted[c.id] != nil { spoiled = true }
                let dx = c.x - start.x, dy = c.y - start.y
                travel = max(travel, (dx * dx + dy * dy).squareRoot())
            } else {
                landed[c.id] = Landing(t: t, x: c.x, y: c.y)
                if landed.count > AppRingTouch.fingers { spoiled = true }
            }
        }
        let downIDs = Set(down.map(\.id))
        for id in landed.keys where lifted[id] == nil && !downIDs.contains(id) {
            lifted[id] = t
        }
        peak = max(peak, down.count)
        if t - startedAt > AppRingTouch.maxDuration { spoiled = true }

        guard down.isEmpty else { return nil }
        active = false
        guard !spoiled, landed.count == AppRingTouch.fingers, peak == AppRingTouch.fingers,
              travel <= AppRingTouch.maxTravel else { return nil }
        let lands = landed.values.map(\.t)
        let lifts = Array(lifted.values)
        guard let firstLand = lands.min(), let lastLand = lands.max(),
              let firstLift = lifts.min(), let lastLift = lifts.max(),
              lastLand - firstLand <= AppRingTouch.landWindow,
              lastLift - firstLift <= AppRingTouch.liftWindow else { return nil }
        let length = lastLift - firstLand
        return length <= AppRingTouch.maxDuration ? length : nil
    }
}

/// What the trackpad setting does on this Mac, next to the system's own
/// three-finger gestures.
struct AppRingTrackpadPlan: Equatable, Sendable {
    /// The tap takes left clicks made with three fingers.
    var listensForClicks: Bool
    /// The watcher turns three-finger taps into the ring.
    var listensForTaps: Bool
    /// Three-finger drag is on. It presses the left button as soon as three
    /// fingers move, exactly what a three-finger click looks like, so the ring
    /// leaves those clicks alone rather than eat every drag.
    var clickYieldsToDrag: Bool
    /// Look up is on a three-finger tap, so a tap does both.
    var tapAlsoLooksUp: Bool
    /// A trackpad is there to listen to.
    var hasTrackpad: Bool

    init(mode: AppRingTrackpad, threeFingerDrag: Bool, lookUpOnTap: Bool, hasTrackpad: Bool) {
        self.hasTrackpad = hasTrackpad
        let clicks = hasTrackpad && mode.clicks
        let taps = hasTrackpad && mode.taps
        listensForClicks = clicks && !threeFingerDrag
        listensForTaps = taps
        clickYieldsToDrag = clicks && threeFingerDrag
        tapAlsoLooksUp = taps && lookUpOnTap
    }

    /// Nothing to listen for: no device runs.
    var isIdle: Bool { !listensForClicks && !listensForTaps }
}
