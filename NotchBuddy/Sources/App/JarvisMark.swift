#if !APPSTORE

import SwiftUI

/// Jarvis's own mark, from his site: the radar, its sweep turning round the
/// lit core. The one on his headset, seen straight on and small.
///
/// Drawn on its own dark glass, so it reads the same on the island and on a
/// light Settings window.
struct JarvisMark: View {
    let side: CGFloat
    /// Whether the sweep turns. It only does so on an open island: at rest it
    /// stands still, and costs nothing.
    var turns = false

    @ObservedObject private var state = AppState.shared
    @ObservedObject private var looks = JarvisLookStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let light = Color(hex: looks.worn.light)
        if turns && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: state.mode != .expanded)) { timeline in
                // The pace of the radar on his headset, at rest.
                let t = timeline.date.timeIntervalSinceReferenceDate * 1.6
                mark(light, spin: t.truncatingRemainder(dividingBy: .pi * 2))
            }
        } else {
            mark(light, spin: -.pi * 0.45)
        }
    }

    private func mark(_ light: Color, spin: Double) -> some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2
            ctx.translateBy(x: size.width / 2, y: size.height / 2)
            func disc(_ k: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: -r * k, y: -r * k, width: r * k * 2, height: r * k * 2))
            }
            ctx.fill(disc(1), with: .color(Color(hex: "#07090D")))
            ctx.stroke(disc(0.8), with: .color(.white.opacity(0.2)), lineWidth: max(r * 0.09, 0.6))

            // Bright at its head, gone at its tail.
            let length = 2.3, steps = 12
            for i in 0..<steps {
                var arc = Path()
                arc.addArc(center: .zero, radius: r * 0.8,
                           startAngle: .radians(spin + length * Double(i) / Double(steps)),
                           endAngle: .radians(spin + length * Double(i + 1) / Double(steps) + (i < steps - 1 ? 0.03 : 0)),
                           clockwise: false)
                ctx.stroke(arc, with: .color(light.opacity(pow(Double(i + 1) / Double(steps), 0.8))), lineWidth: r * 0.24)
            }
            ctx.stroke(disc(0.4), with: .color(light), lineWidth: max(r * 0.12, 0.8))
            ctx.fill(disc(0.17), with: .color(light))
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

#endif
