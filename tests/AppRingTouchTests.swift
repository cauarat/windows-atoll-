// Three fingers on the trackpad: which frames make a tap, when a left click is
// a three-finger click, and what the setting does next to macOS's own
// three-finger drag and Look up.
//
// Pure — no device, no tap. The watcher feeds AppRingTapRecognizer the same
// shape of frames MultitouchSupport delivers: every contact on the glass, its
// path stage, its place on the surface.
//
// Run with scripts/test-app-ring-touch.sh.

import Foundation

@main
enum AppRingTouchTests {

    nonisolated(unsafe) static var failures = 0

    static func check(_ condition: Bool, _ what: String) {
        print("  \(condition ? "\u{2713}" : "\u{2717}") \(what)")
        if !condition { failures += 1 }
    }

    static func main() {
        taps()
        notTaps()
        counting()
        clicks()
        frames()
        devices()
        plans()

        print("")
        if failures > 0 {
            print("\(failures) check(s) failed")
            exit(1)
        }
        print("All three-finger checks passed")
    }

    // MARK: - Frames

    /// A contact: path id, stage, place. Each finger has its own spot unless
    /// told otherwise, so a finger that is not meant to move does not.
    static func c(_ id: Int32, _ stage: Int32, _ x: Float? = nil, _ y: Float = 0.5) -> AppRingContact {
        AppRingContact(id: id, stage: stage, x: x ?? 0.3 + 0.1 * Float(id), y: y)
    }

    /// Three fingers side by side at one stage.
    static func three(_ stage: Int32, dx: Float = 0) -> [AppRingContact] {
        [c(1, stage, 0.40 + dx), c(2, stage, 0.50 + dx), c(3, stage, 0.60 + dx)]
    }

    /// Feeds the frames in order and returns what the last one said, plus
    /// whether any earlier one already claimed a tap.
    static func run(_ frames: [(TimeInterval, [AppRingContact])],
                    into r: inout AppRingTapRecognizer) -> (last: TimeInterval?, early: Bool) {
        var early = false
        for (i, (t, contacts)) in frames.enumerated() {
            let out = r.frame(contacts, at: t)
            if i == frames.count - 1 { return (out, early) }
            if out != nil { early = true }
        }
        return (nil, early)
    }

    static func recognises(_ frames: [(TimeInterval, [AppRingContact])]) -> TimeInterval? {
        var r = AppRingTapRecognizer()
        let (last, early) = run(frames, into: &r)
        return early ? nil : last
    }

    static func approx(_ a: TimeInterval?, _ b: TimeInterval) -> Bool {
        guard let a else { return false }
        return abs(a - b) < 0.0001
    }

    // MARK: - What a tap is

    static func taps() {
        print("\nA three-finger tap")
        check(approx(recognises([(0.00, three(3)), (0.01, three(4)), (0.12, three(5))]), 0.12),
              "three fingers down together and up together is a tap, as long as it lasted")
        check(approx(recognises([(0.00, [c(1, 3)]), (0.03, [c(1, 4), c(2, 3)]),
                                 (0.06, [c(1, 4), c(2, 4), c(3, 3)]), (0.15, three(5))]), 0.15),
              "landing one after another within 80 ms is still together")
        check(approx(recognises([(0.00, three(3)), (0.10, [c(1, 5), c(2, 4), c(3, 4)]),
                                 (0.15, [c(1, 6), c(2, 5), c(3, 5)])]), 0.15),
              "lifting within 100 ms of each other is still together")
        check(approx(recognises([(0.00, three(3)), (0.05, three(4, dx: 0.02)), (0.12, three(5, dx: 0.02))]), 0.12),
              "a slide of 0.02 surface widths is still a tap")
        check(approx(recognises([(0.00, three(3)), (0.12, [])]), 0.12),
              "fingers that vanish from the frame have lifted")

        var r = AppRingTapRecognizer()
        _ = run([(0.0, three(3)), (0.5, three(4)), (0.6, [])], into: &r)
        let next = run([(1.0, three(3)), (1.1, three(5))], into: &r)
        check(approx(next.last, 0.1) && !next.early, "a long press that was not a tap does not spoil the next one")
    }

    static func notTaps() {
        print("\nNot a tap")
        check(recognises([(0.00, [c(1, 3), c(2, 3)]), (0.10, [c(1, 5), c(2, 5)])]) == nil, "two fingers")
        check(recognises([(0.00, three(3) + [c(4, 3, 0.7)]), (0.10, three(5) + [c(4, 5, 0.7)])]) == nil, "four fingers")
        check(recognises([(0.00, three(3)), (0.05, three(4) + [c(4, 3, 0.7)]), (0.10, [])]) == nil,
              "a fourth finger joining")
        check(recognises([(0.00, three(3)), (0.20, three(4)), (0.35, three(5))]) == nil,
              "held longer than 300 ms")
        check(recognises([(0.00, [c(1, 3)]), (0.05, [c(1, 4), c(2, 3)]), (0.10, [c(1, 4), c(2, 4), c(3, 3)]),
                          (0.20, three(5))]) == nil,
              "the third finger landing 100 ms after the first")
        check(recognises([(0.00, three(3)), (0.08, [c(1, 5), c(2, 4), c(3, 4)]), (0.12, [c(2, 5), c(3, 4)]),
                          (0.20, [c(3, 5)])]) == nil,
              "lifting spread over 120 ms")
        check(recognises([(0.00, three(3)), (0.05, three(4, dx: 0.05)), (0.12, three(5, dx: 0.05))]) == nil,
              "a slide of 0.05 surface widths: a swipe")
        check(recognises([(0.00, three(3)), (0.04, [c(1, 5), c(2, 4), c(3, 4)]), (0.06, three(4)),
                          (0.12, three(5))]) == nil,
              "a finger that lifts and lands again")
        check(recognises([(0.00, [c(1, 3)]), (0.03, [c(1, 5)]), (0.04, [c(2, 3), c(3, 3)]),
                          (0.10, [c(2, 5), c(3, 5)])]) == nil,
              "three fingers that were never on the glass at the same time")
        check(recognises([(0.00, three(1)), (0.05, three(2)), (0.10, three(7)), (0.15, [])]) == nil,
              "fingers hovering above the glass")
    }

    static func counting() {
        print("\nFingers on the glass")
        var r = AppRingTapRecognizer()
        _ = r.frame(three(3), at: 0)
        check(r.touching == 3, "three landing count as three")
        _ = r.frame([c(1, 4), c(2, 4), c(3, 6)], at: 0.05)
        check(r.touching == 2, "a finger lingering above the glass is not on it")
        _ = r.frame(three(2) + [c(4, 1)], at: 0.10)
        check(r.touching == 0, "hover stages count for nothing")
        _ = r.frame([], at: 0.15)
        check(r.touching == 0, "an empty frame is no fingers")
    }

    // MARK: - Clicks

    static func clicks() {
        print("\nThree-finger click")
        check(AppRingTouch.isThreeFingerClick(fingers: 3, age: 0.05), "three fingers in a fresh frame")
        check(!AppRingTouch.isThreeFingerClick(fingers: 3, age: 0.4),
              "a count older than 250 ms is not trusted: frames stop when the watcher does")
        check(!AppRingTouch.isThreeFingerClick(fingers: 3, age: -1), "a count from the future is not trusted")
        check(!AppRingTouch.isThreeFingerClick(fingers: 2, age: 0.05), "two fingers is a right click, not the ring")
        check(!AppRingTouch.isThreeFingerClick(fingers: 4, age: 0.05), "four fingers are the system's")
        check(!AppRingTouch.isThreeFingerClick(fingers: 0, age: 0.05), "a plain click")

        check(AppRingTouch.tapStands(length: 0.12, lastButtonPress: 2.0), "no button near the tap: it stands")
        check(!AppRingTouch.tapStands(length: 0.12, lastButtonPress: 0.08),
              "a button pressed during the tap makes it a click")
        check(!AppRingTouch.tapStands(length: 0.12, lastButtonPress: 0.16),
              "or just before it, within the slack")
        check(AppRingTouch.tapStands(length: 0.12, lastButtonPress: 0.2), "a click well before it does not count")
    }

    // MARK: - Frames that do not add up

    static func frames() {
        print("\nReading MultitouchSupport's records")
        let n = 3
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: n * AppRingContactLayout.stride, alignment: 8)
        defer { buffer.deallocate() }
        buffer.initializeMemory(as: UInt8.self, repeating: 0xEE, count: n * AppRingContactLayout.stride)
        for i in 0..<n {
            let base = i * AppRingContactLayout.stride
            buffer.storeBytes(of: Int32(10 + i), toByteOffset: base + AppRingContactLayout.id, as: Int32.self)
            buffer.storeBytes(of: Int32(4), toByteOffset: base + AppRingContactLayout.stage, as: Int32.self)
            buffer.storeBytes(of: Float(0.25) * Float(i + 1), toByteOffset: base + AppRingContactLayout.x, as: Float.self)
            buffer.storeBytes(of: Float(0.75), toByteOffset: base + AppRingContactLayout.y, as: Float.self)
        }
        let read = AppRingContactLayout.contacts(UnsafeRawPointer(buffer), count: n)
        check(read == [c(10, 4, 0.25, 0.75), c(11, 4, 0.50, 0.75), c(12, 4, 0.75, 0.75)],
              "three 96-byte records: path, stage and place at their offsets, the bytes between ignored")
        check(AppRingContactLayout.contacts(UnsafeRawPointer(buffer), count: 25).isEmpty, "25 records reads nothing")
        check(AppRingContactLayout.contacts(nil, count: 3).isEmpty, "no buffer reads nothing")
        check(AppRingContactLayout.contacts(UnsafeRawPointer(buffer), count: 0).isEmpty, "an empty frame is empty")

        print("\nPlausible frames")
        check(AppRingTouch.isPlausible(three(4)), "three ordinary contacts")
        check(AppRingTouch.isPlausible([]), "no contacts")
        check(!AppRingTouch.isPlausible([c(1, 9)]), "a stage MultitouchSupport never uses")
        check(!AppRingTouch.isPlausible([c(-1, 4)]), "a negative path id")
        check(!AppRingTouch.isPlausible([c(1, 4, .nan)]), "a position that is not a number")
        check(!AppRingTouch.isPlausible([c(1, 4, 3.0)]), "a position far off the surface")
        check(!AppRingTouch.isPlausible(Array(repeating: c(1, 4), count: 25)), "more contacts than fingers")
    }

    static func devices() {
        print("\nWhich devices count")
        check(AppRingTouch.isTrackpad(builtIn: true, surfaceWidth: nil), "the built-in trackpad")
        check(AppRingTouch.isTrackpad(builtIn: false, surfaceWidth: 16_000), "a Magic Trackpad, 160 mm wide")
        check(!AppRingTouch.isTrackpad(builtIn: false, surfaceWidth: 5_500),
              "a Magic Mouse: fingers rest on it while clicking")
        check(!AppRingTouch.isTrackpad(builtIn: false, surfaceWidth: nil), "a device that will not say how big it is")
        check(!AppRingTouch.isTrackpad(builtIn: false, surfaceWidth: 0), "or says nothing useful")
    }

    // MARK: - The setting next to macOS's own gestures

    static func plans() {
        print("\nTrackpad setting")
        let both = AppRingTrackpadPlan(mode: .both, threeFingerDrag: false, lookUpOnTap: false, hasTrackpad: true)
        check(both.listensForClicks && both.listensForTaps && !both.clickYieldsToDrag && !both.tapAlsoLooksUp,
              "click or tap, nothing in the way: both listen, no warning")

        let drag = AppRingTrackpadPlan(mode: .both, threeFingerDrag: true, lookUpOnTap: false, hasTrackpad: true)
        check(!drag.listensForClicks && drag.listensForTaps && drag.clickYieldsToDrag,
              "three-finger drag on: clicks are left to the drag, taps still open the ring")

        let clickOnly = AppRingTrackpadPlan(mode: .click, threeFingerDrag: true, lookUpOnTap: false, hasTrackpad: true)
        check(clickOnly.isIdle && clickOnly.clickYieldsToDrag,
              "click only with three-finger drag on: nothing listens, and Settings says why")

        let lookUp = AppRingTrackpadPlan(mode: .tap, threeFingerDrag: false, lookUpOnTap: true, hasTrackpad: true)
        check(lookUp.listensForTaps && lookUp.tapAlsoLooksUp && !lookUp.listensForClicks,
              "tap with Look up on a three-finger tap: it listens and warns")

        let clickLookUp = AppRingTrackpadPlan(mode: .click, threeFingerDrag: false, lookUpOnTap: true, hasTrackpad: true)
        check(!clickLookUp.tapAlsoLooksUp, "Look up does not matter to clicks")

        let off = AppRingTrackpadPlan(mode: .off, threeFingerDrag: true, lookUpOnTap: true, hasTrackpad: true)
        check(off.isIdle && !off.clickYieldsToDrag && !off.tapAlsoLooksUp, "off: nothing listens, nothing to warn about")

        let none = AppRingTrackpadPlan(mode: .both, threeFingerDrag: true, lookUpOnTap: true, hasTrackpad: false)
        check(none.isIdle && !none.clickYieldsToDrag && !none.tapAlsoLooksUp, "no trackpad: nothing runs and nothing warns")
    }
}
