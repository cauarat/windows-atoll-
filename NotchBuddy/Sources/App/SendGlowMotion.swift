import CoreGraphics
import Foundation

/// The light a sent message leaves on the island: green once it has gone, red
/// when it has not.
///
/// It comes out of the arrow that was pressed, floods the black, holds, and
/// goes out. A card that closes after sending closes still lit, and the light
/// goes out on the resting island; a card that stays — Home, or any message
/// that did not go — goes dark where it is, and what was typed comes back.
///
/// Pure: seconds and sizes in, numbers out. `windows/src/core/sendGlow.ts` is
/// the same arithmetic, checked against `tests/fixtures/send-glow.tsv`.
enum SendGlowMotion {

    // MARK: Times, in seconds

    /// Fully lit, before anything else happens.
    static let hold: Double = 0.9
    /// The light going out.
    static let fade: Double = 0.55
    /// How long after a card starts to close its light starts to go.
    static let afterClosing: Double = 0.8
    /// Going out at once: somebody started typing again, or sent again.
    static let cut: Double = 0.15
    /// The wave, from the arrow to the far corner.
    static let wave: Double = 0.4

    // MARK: Colours

    /// How much of the black the light covers.
    static let strength: Double = 0.90
    /// The outer glow, as a share of the light.
    static let halo: Double = 0.6

    struct RGB: Equatable, Sendable { var r: Double, g: Double, b: Double }

    struct Palette: Sendable {
        /// At the arrow, and far from it.
        var near: RGB, far: RGB
        /// The arrow's own disc.
        var disc: RGB
    }

    static let green = Palette(near: RGB(r: 34, g: 197, b: 94), far: RGB(r: 21, g: 128, b: 61),
                               disc: RGB(r: 22, g: 163, b: 74))
    static let red = Palette(near: RGB(r: 239, g: 68, b: 68), far: RGB(r: 153, g: 27, b: 27),
                             disc: RGB(r: 200, g: 38, b: 38))
    static func palette(sent: Bool) -> Palette { sent ? green : red }

    // MARK: The light

    struct Times: Equatable, Sendable {
        /// When the answer came back: sent, or not.
        var at: Double
        /// When it starts to go out. Nil while nobody knows yet: the card is
        /// still up, and closing it is what decides.
        var fadeFrom: Double?
        /// When it was put out early.
        var cutAt: Double?

        /// When there is nothing left to draw, or nil while that is not known.
        var goneAt: Double? {
            let ends = [fadeFrom.map { $0 + SendGlowMotion.fade }, cutAt.map { $0 + SendGlowMotion.cut }]
            return ends.compactMap { $0 }.min()
        }
    }

    /// How lit it is, 0…1.
    static func light(_ now: Double, _ times: Times) -> Double {
        guard now >= times.at else { return 0 }
        var lit: Double = 1
        if let from = times.fadeFrom { lit *= 1 - smooth((now - from) / fade) }
        if let from = times.cutAt { lit *= 1 - smooth((now - from) / cut) }
        return lit
    }

    /// How far the wave has gone, 0…1, `t` seconds after the answer. The same
    /// speed all the way: a wave that eases out looks as if it had stopped
    /// half way across the card.
    static func grow(_ t: Double) -> Double { clamp(t / wave) }

    /// The wave's edge, in points, on a card this big: past the far corner at
    /// the end, with `feather` of soft edge inside it.
    static func reach(_ t: Double, width: Double, height: Double) -> Double {
        grow(t) * (hypot(width, height) + feather)
    }
    static let feather: Double = 120

    /// How far from the arrow the near colour has turned into the far one.
    static func span(width: Double) -> Double { max(60, width * 0.75) }

    // MARK: The arrow

    /// The disc's turn from white to its colour.
    static func disc(_ t: Double) -> Double { smooth(t / 0.18) }
    /// The small swell as it turns.
    static func swell(_ t: Double) -> Double { 1 + 0.22 * sin(.pi * clamp(t / 0.32)) }
    /// How much of the tick, or of the cross, is drawn.
    static func stroke(_ t: Double) -> Double { out((t - 0.08) / 0.25) }
    /// How far the arrow flies on, the way it points, out of the disc, in points.
    static let flight: Double = 9

    // MARK: Mochi

    /// What Mochi waits before moving, and how long he moves for.
    static let hopDelay: Double = 0.06
    static let hopLength: Double = 0.77

    struct Hop: Equatable, Sendable {
        /// Down is positive, in units of half his height.
        var y: Double
        var sx: Double
        var sy: Double
        /// Radians.
        var tilt: Double
    }

    /// The hop itself, `u` seconds into it: he crouches, goes up, comes down
    /// and gives a little under his weight. His feet stay where they were.
    static func hop(_ u: Double) -> Hop {
        let crouch: Double = sin(.pi * clamp(u / 0.16))
        let air: Double = clamp((u - 0.13) / 0.42)
        let land: Double = sin(.pi * clamp((u - 0.55) / 0.22))
        let stretch: Double = 0.07 * sin(.pi * air)
        let up: Double = 0.74 * 4 * air * (1 - air)
        let sy: Double = 1 - 0.15 * crouch + stretch - 0.12 * land
        let sx: Double = 1 + 0.12 * crouch - 0.8 * stretch + 0.10 * land
        let tilt: Double = -7 * .pi / 180 * sin(2 * .pi * air)
        return Hop(y: 0.91 * (1 - sy) - up, sx: sx, sy: sy, tilt: tilt)
    }

    // MARK: Curves

    static func clamp(_ v: Double) -> Double { min(1, max(0, v)) }
    static func smooth(_ v: Double) -> Double { let t = clamp(v); return t * t * (3 - 2 * t) }
    static func out(_ v: Double) -> Double { 1 - pow(1 - clamp(v), 3) }
}
