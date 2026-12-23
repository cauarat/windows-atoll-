import SwiftUI

/// The user's turn: the light of a sent message, in white, coming back for as long
/// as the walkthrough waits for the user to take the island.
///
/// Nil the moment it is out, like `SendGlow.notice`, and every view that draws
/// a frame at a time is inside an `if let` on it: nothing ticks otherwise.
@MainActor
final class DragTourLight: ObservableObject {
    static let shared = DragTourLight()

    struct Times: Equatable {
        var on: Double
        var off: Double?
    }

    @Published private(set) var times: Times?
    /// The last wave Mochi has hopped for.
    private var hopped = -1
    private var plan: Task<Void, Never>?

    var isOn: Bool { times != nil && times?.off == nil }

    func set(_ lit: Bool) {
        guard lit != isOn else { return }
        plan?.cancel()
        plan = nil
        guard lit else {
            times?.off = SendGlow.now
            // A frame past the end, so the last one drawn is dark.
            plan = Task { [weak self] in
                try? await Task.sleep(for: .seconds(DragTourPulse.off + 0.03))
                guard !Task.isCancelled else { return }
                self?.times = nil
            }
            return
        }
        hopped = -1
        times = Times(on: SendGlow.now)
    }

    /// Every frame of the walkthrough: Mochi hops as each wave reaches him.
    func beat() {
        guard let times, times.off == nil else { return }
        let wave = DragTourPulse.wave(SendGlow.now - times.on).number
        guard wave != hopped else { return }
        hopped = wave
        NotificationCenter.default.post(name: .botSent, object: true)
    }

    /// The light around the island at `now`, 0…1.
    static func halo(_ now: Double, _ times: Times, still: Bool) -> Double {
        let t = now - times.on
        return DragTourPulse.level(t, gone: times.off.map { now - $0 })
            * (still ? 0.85 : DragTourPulse.halo(DragTourPulse.wave(t).at))
    }
}

/// The white over the island's black, under everything it shows.
struct DragTourWash: View {
    let width: CGFloat
    let height: CGFloat
    @ObservedObject private var light = DragTourLight.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The ears are the island's black too, and they grow outside its frame:
    /// left dark, they are the first thing seen on a white island.
    private let ear = IslandTabLayout.bezelEar

    var body: some View {
        // Standing still it would only be in the way of what the island says.
        if let times = light.times, !reduceMotion {
            TimelineView(.animation) { timeline in
                let now: Double = timeline.date.timeIntervalSinceReferenceDate
                Canvas { context, size in
                    let t = now - times.on, u = DragTourPulse.wave(t).at
                    DragTourPulse.white.flood(
                        &context, size, from: CGPoint(x: size.width, y: size.height / 2), t: u,
                        light: DragTourPulse.flood(u) * DragTourPulse.level(t, gone: times.off.map { now - $0 }),
                        still: false)
                }
            }
            .frame(width: width + 2 * ear, height: height + 2 * ear)
            .padding(-ear)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// The white spilling out around the island. Under the black, so only what
/// falls outside it is seen.
struct DragTourHalo: View {
    let shape: IslandShape
    @ObservedObject private var light = DragTourLight.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let times = light.times {
            TimelineView(.animation) { timeline in
                let lit = DragTourLight.halo(timeline.date.timeIntervalSinceReferenceDate, times, still: reduceMotion)
                shape.fill(Color.black)
                    .shadow(color: .white.opacity(lit), radius: 4)
                    .shadow(color: .white.opacity(lit), radius: 12)
                    .shadow(color: .white.opacity(lit * 0.9), radius: 26)
                    // On a white window the white would be lost without it.
                    .shadow(color: .black.opacity(lit * 0.3), radius: 22)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// The same light on the edge of the words, so the two are seen to go together.
struct DragTourEdge: View {
    let radius: CGFloat
    @ObservedObject private var light = DragTourLight.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if let times = light.times {
            TimelineView(.animation) { timeline in
                let lit = DragTourLight.halo(timeline.date.timeIntervalSinceReferenceDate, times, still: reduceMotion)
                ZStack {
                    shape.strokeBorder(Color.white.opacity(lit * 0.5), lineWidth: 7).blur(radius: 6)
                    shape.strokeBorder(Color.white.opacity(lit * 0.9), lineWidth: 1.5)
                }
                .clipShape(shape)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
