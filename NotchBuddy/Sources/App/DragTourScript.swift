import CoreGraphics
import Foundation

/// What the walkthrough of "take me anywhere" shows, one after the other.
enum DragTourStep: Int, CaseIterable, Sendable {
    /// From the top to the right side, where the bar turns into a tab.
    case side
    /// From one side to the other, and back to the top.
    case sides
    /// Across to another display. Left out on a Mac with one.
    case display
    /// ⌥ in the middle of a carry: it parts in two, and there is one on each
    /// display. Left out on a Mac with one, too.
    case twin
    /// Escape, with the island in the hand.
    case escape
    /// The user's own turn.
    case yours
}

/// The walkthrough, written down: where the pointer goes, how long it takes,
/// when it holds and when it lets go.
///
/// Pure on purpose, like `IslandAnchor`, and tested the same way: the demo
/// moves the real island on whatever displays there are, and a target that
/// fell between two zones would teach the wrong thing on that Mac alone.
enum DragTourScript {

    /// Where a beat takes the pointer. Worked out as the beat starts, from the
    /// displays and from where the island is by then.
    enum Spot: Equatable, Sendable {
        /// The part of the resting island a hand would take: the end of the
        /// bar, or the handle under a tab.
        case grip
        /// Out in the open, on the way to somewhere.
        case open, low, change
        /// Inside the strip down the right side, and a little deeper in it.
        case right, rightEnd
        case left
        /// Inside the zone at the top, where Notchy lives.
        case topIn
        /// The far side of the other display.
        case far
        /// Out of the way, for the words to be read.
        case rest, farRest
    }

    /// What the picture of the key does: Escape, or ⌥ in `twin`.
    enum Key: Equatable, Sendable { case show, down, up, hide }

    struct Beat: Equatable, Sendable {
        var seconds: Double
        /// Nil stays where it is.
        var to: Spot?
        /// How far the path bows to one side, in points.
        var arc: CGFloat
        /// Whether the button is held.
        var press: Bool
        /// The step's second line comes up.
        var says: Bool
        var key: Key?
        /// Escape: what is in the hand goes back.
        var cancels: Bool
        /// ⌥ is held, which makes two of what is in the hand.
        var option: Bool

        init(_ seconds: Double, _ to: Spot? = nil, arc: CGFloat = 0, press: Bool = false,
             says: Bool = false, key: Key? = nil, cancels: Bool = false, option: Bool = false) {
            self.seconds = seconds
            self.to = to
            self.arc = arc
            self.press = press
            self.says = says
            self.key = key
            self.cancels = cancels
            self.option = option
        }
    }

    /// Where the island has to be before a step begins.
    enum Start: Equatable, Sendable { case top, right }

    static func start(of step: DragTourStep) -> Start { step == .sides ? .right : .top }

    static func steps(displays: Int) -> [DragTourStep] {
        DragTourStep.allCases.filter { ![.display, .twin].contains($0) || displays > 1 }
    }

    /// A step that has been shown waits for "Next". False, it goes on by itself
    /// a moment later. `WAITS_FOR_NEXT` on the PC.
    static let waitsForNext = true

    /// The end of each: the hand has let go, and the words wait to be read past.
    static func beats(of step: DragTourStep) -> [Beat] {
        switch step {
        case .side: [
            Beat(1.3, .grip, arc: 10), Beat(0.3), Beat(0.2, press: true),
            Beat(0.9, .open, arc: -14, press: true), Beat(0.8, .right, press: true),
            Beat(1.1, .rightEnd, press: true), Beat(0.05),
            Beat(1.0, .rest, says: true),
        ]
        case .sides: [
            Beat(1.1, .grip), Beat(0.25), Beat(0.2, press: true),
            Beat(1.3, .left, arc: 22, press: true), Beat(0.5, press: true), Beat(0.05),
            Beat(0.9, .open), Beat(0.7), Beat(0.8, .grip, says: true), Beat(0.25), Beat(0.2, press: true),
            Beat(1.1, .topIn, arc: 14, press: true), Beat(0.4, press: true), Beat(0.05),
            Beat(0.9, .rest),
        ]
        case .display: [
            Beat(1.3, .grip), Beat(0.25), Beat(0.2, press: true),
            Beat(0.8, .low, arc: -12, press: true), Beat(2.7, .far, arc: 16, press: true),
            Beat(0.6, press: true), Beat(0.05), Beat(1.0, .farRest),
        ]
        case .twin: [
            Beat(1.2, .grip), Beat(0.25), Beat(0.2, press: true),
            Beat(0.9, .low, arc: -12, press: true), Beat(0.7, press: true, key: .show),
            // It parts here, and the half has gone home before the way on.
            Beat(1.4, press: true, key: .down, option: true),
            Beat(2.7, .far, arc: 16, press: true, says: true, option: true),
            Beat(0.6, press: true, option: true), Beat(0.35, option: true), Beat(0.35, key: .up),
            Beat(1.0, .farRest, key: .hide),
        ]
        case .escape: [
            Beat(1.2, .grip), Beat(0.25), Beat(0.2, press: true),
            Beat(1.1, .change, arc: 14, press: true), Beat(0.8, press: true, key: .show),
            Beat(0.18, key: .down, cancels: true), Beat(0.5, key: .up), Beat(0.6, key: .hide),
            Beat(0.9, .rest),
        ]
        case .yours: []
        }
    }

    /// The nominal length of a step, which the bar above the words fills over.
    static func length(of step: DragTourStep) -> Double { beats(of: step).reduce(0) { $0 + $1.seconds } }

    /// No faster than a hand: on a wide display the same share of the screen is
    /// a longer way, and it takes longer.
    static let topSpeed: CGFloat = 1700

    static func seconds(_ beat: Beat, distance: CGFloat) -> Double {
        max(beat.seconds, Double(distance / topSpeed))
    }

    // MARK: – The displays

    /// The desk, in AppKit's own coordinates: y up, all displays in one space.
    struct Stage: Equatable, Sendable {
        struct Display: Equatable, Sendable {
            var frame: CGRect
            var work: CGRect
        }
        /// Where the walkthrough takes place.
        var home: Display
        /// Where the steps that cross over go.
        var other: Display?
        /// Every display, the two above included.
        var all: [CGRect]
        /// The upper edge of the words, which nothing is shown behind.
        var captionTop: CGFloat

        /// The display nearest to the first of `displays`, which is the home.
        init(home: Display, others: [Display], captionTop: CGFloat) {
            self.home = home
            self.captionTop = captionTop
            all = [home.frame] + others.map(\.frame)
            func gap(_ r: CGRect) -> CGFloat {
                let dx = max(0, r.minX - home.frame.maxX, home.frame.minX - r.maxX)
                let dy = max(0, r.minY - home.frame.maxY, home.frame.minY - r.maxY)
                return hypot(dx, dy)
            }
            other = others.min { gap($0.frame) < gap($1.frame) }
        }
    }

    /// Where `spot` is. `island` is the island at rest.
    static func point(_ spot: Spot, island: CGRect, isTab: Bool, stage: Stage) -> CGPoint {
        let f = stage.home.frame, w = stage.home.work
        // The room above the words, which is what the shares are of.
        let free = f.maxY - stage.captionTop
        func at(_ fx: CGFloat, _ fy: CGFloat) -> CGPoint {
            CGPoint(x: f.minX + fx * f.width, y: f.maxY - fy * free)
        }
        func level(_ x: CGFloat, _ fy: CGFloat) -> CGPoint { CGPoint(x: x, y: f.maxY - fy * free) }
        switch spot {
        case .grip:
            // A tab is carried by its handle: its own buttons change places
            // when they are dragged. A bar is taken near its end, clear of the
            // camera, where a pointer cannot be seen.
            if isTab { return CGPoint(x: island.midX, y: island.minY - 12) }
            return CGPoint(x: island.maxX - min(36, island.width * 0.2), y: island.midY)
        case .open:     return at(0.6, 0.42)
        case .low:      return at(0.55, 0.5)
        case .change:   return at(0.3, 0.62)
        case .right:    return level(w.maxX - 72, 0.6)
        case .rightEnd: return level(w.maxX - 58, 0.6)
        case .left:     return level(w.minX + 62, 0.52)
        case .topIn:    return CGPoint(x: f.midX + 30, y: f.maxY - 42)
        case .rest:     return at(0.62, 0.72)
        case .far:      return far(stage)
        case .farRest:
            guard let o = stage.other else { return at(0.62, 0.72) }
            return CGPoint(x: o.frame.minX + 0.6 * o.frame.width, y: o.frame.maxY - 0.62 * o.frame.height)
        }
    }

    /// The side of the other display to dock on: the far one, unless the way
    /// there leaves the desk, as it does over a corner where two displays of
    /// different heights meet.
    private static func far(_ stage: Stage) -> CGPoint {
        guard let o = stage.other else { return point(.open, island: .zero, isTab: false, stage: stage) }
        let start = point(.low, island: .zero, isTab: false, stage: stage)
        let h = stage.home.frame
        let left = o.work.minX + 64, right = o.work.maxX - 64
        let xs = o.frame.midX < h.midX ? [left, right] : [right, left]
        let shared = (max(o.frame.minY, h.minY), min(o.frame.maxY, h.maxY))
        // Clear of the corners, where the strip gives way to them.
        let low = o.work.minY + o.work.height * 0.25, high = o.work.minY + o.work.height * 0.75
        var ys = [o.frame.midY]
        if shared.1 > shared.0 { ys.append(min(max((shared.0 + shared.1) / 2, low), high)) }
        ys += [low, high]
        for x in xs {
            for y in ys where staysOnDesk(from: start, to: CGPoint(x: x, y: y), arc: 16, stage: stage) {
                return CGPoint(x: x, y: y)
            }
        }
        return CGPoint(x: xs[0], y: ys[0])
    }

    static func staysOnDesk(from a: CGPoint, to b: CGPoint, arc: CGFloat, stage: Stage) -> Bool {
        (0...60).allSatisfy { i in
            let p = path(from: a, to: b, arc: arc, at: Double(i) / 60)
            return stage.all.contains { $0.insetBy(dx: -1, dy: -1).contains(p) }
        }
    }

    // MARK: – The way there

    /// Slow, fast, slow, bowing `arc` points to one side in the middle.
    static func path(from a: CGPoint, to b: CGPoint, arc: CGFloat, at t: Double) -> CGPoint {
        let u = min(max(t, 0), 1), q = CGFloat(u * u * (3 - 2 * u))
        let dx = b.x - a.x, dy = b.y - a.y
        let length = hypot(dx, dy)
        guard length > 0.5 else { return b }
        let bow = arc * sin(.pi * q)
        return CGPoint(x: a.x + dx * q + dy / length * bow, y: a.y + dy * q - dx / length * bow)
    }

    // MARK: – The words
    //
    // English, which is the catalogue's key; translated where they are drawn.

    struct Words: Equatable, Sendable {
        var title: String
        var text: String
        /// What the text becomes further into the step.
        var later: String?
    }

    static func words(of step: DragTourStep) -> Words {
        switch step {
        case .side:
            Words(title: "Take Notchy to the side",
                  text: "Hold and drag. The light outline shows where it will dock.",
                  later: "Near the edge it turns into a tab. Let go, and it docks.")
        case .sides:
            Words(title: "Switch sides, or go back to the top",
                  text: "Hold the handle under the tab and take it to the other side.",
                  later: "To bring it back, just drag it to the top.")
        case .display:
            Words(title: "Move to the other display",
                  text: "Drag straight from one display to the other. It crosses in one piece.")
        case .twin:
            Words(title: "Duplicate Notchy: one on each display",
                  text: "With it in your hand, hold the ⌥ Option key: it splits in two.",
                  later: "Take the copy to the other display and let go. One stays on each.")
        case .escape:
            Words(title: "Changed your mind? Press Esc",
                  text: "With Notchy still in your hand, Esc sends it back to where it was.")
        case .yours:
            Words(title: "Now it's up to you",
                  text: "Pick Notchy up and let go of it on one of the sides.",
                  later: "It can float free too. To dock it, get closer to a side.")
        }
    }

    static let done = Words(title: "There, that's it",
                            text: "It stays where you let go of it. You can see this again anytime.")
}

/// The light on the island when it is the user's turn, over and over: the wave
/// a sent message leaves on it (`SendGlowMotion`), in white. Between two waves
/// the light around it goes down and never out.
enum DragTourPulse {
    /// From one wave to the next.
    static let every = 2.4
    /// Fully lit once the wave is across, and then going out.
    static let hold = 0.4
    static let fade = 0.8
    /// The light around the island between two waves, as a share of its most.
    static let low = 0.5
    /// All of it coming on, and going as a hand takes the island.
    static let on = 0.3

    /// One pulse of the button to go on.
    static let calls = 1.2
    /// How far out a pulse is, nought to one, `t` seconds after the first
    /// began: up in a little less than half of it, and back down.
    static func call(at t: Double) -> Double {
        let at = max(0, t).truncatingRemainder(dividingBy: calls) / calls
        let x = at < 0.45 ? at / 0.45 : (1 - at) / 0.55
        return x * x * (3 - 2 * x)
    }
    static let off = 0.3

    /// White where it comes from, silver by the time it is at Mochi, who is
    /// white himself and would be lost in it.
    static let white = SendGlowMotion.Palette(near: .init(r: 255, g: 255, b: 255), far: .init(r: 160, g: 167, b: 184),
                                              disc: .init(r: 255, g: 255, b: 255))

    /// Which wave it is `t` seconds in, and how far into it.
    static func wave(_ t: Double) -> (number: Int, at: Double) {
        let n = (max(0, t) / every).rounded(.down)
        return (Int(n), max(0, t) - n * every)
    }

    /// How lit the island's black is, `u` seconds into a wave.
    static func flood(_ u: Double) -> Double {
        1 - SendGlowMotion.smooth((u - SendGlowMotion.wave - hold) / fade)
    }

    /// The light around it, 0…1.
    static func halo(_ u: Double) -> Double {
        low + (1 - low) * SendGlowMotion.smooth(u / SendGlowMotion.wave) * flood(u)
    }

    /// The whole of it, `t` seconds after it came on and `gone` after it was
    /// told to go.
    static func level(_ t: Double, gone: Double?) -> Double {
        SendGlowMotion.smooth(t / on) * (1 - SendGlowMotion.smooth((gone ?? 0) / off))
    }
}
