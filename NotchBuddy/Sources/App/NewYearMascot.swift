import SwiftUI

/// The person's own mascot on the card of the new year: the one they used the
/// most, in the clothes it wears. It looks at the pointer and leans to it, is
/// glad of one that comes close, and of the new year.
struct NewYearMascot: View {
    @ObservedObject var state: AppState
    /// Whose it is, nil for the island's own.
    let pill: String?
    /// Where it stands on the card.
    let spot: NewYearRules.Spot
    /// The year has turned.
    let glad: Bool
    /// On the island the pointer is with. On the others it looks about, and
    /// makes no sound.
    let live: Bool
    let awake: Bool
    /// One instant, for looking at it offscreen.
    var at: Double?

    @StateObject private var pal = NewYearPal()

    /// Of its body. All it throws up has room around that.
    static let radius: CGFloat = 34
    private static let room = CGSize(width: 180, height: 200)

    var body: some View {
        TimelineView(.animation(paused: !awake || at != nil)) { timeline in
            Canvas { context, size in
                let now = at ?? timeline.date.timeIntervalSinceReferenceDate
                pal.engine.character = state.character(for: pill)
                pal.dress(pill, now)
                pal.step(now, to: live ? pointer : nil, glad: glad, still: NewYear.still)
                pal.draw(context, size, now)
            }
        }
        .frame(width: Self.room.width, height: Self.room.height)
        .contentShape(Circle().inset(by: Self.room.width / 2 - Self.radius * 1.3))
        .onTapGesture { pal.touch() }
        .allowsHitTesting(live)
    }

    /// From its middle, both counted from the top left of the display.
    private var pointer: CGPoint {
        CGPoint(x: state.mousePosition.x - state.islandScreenMinX - spot.x,
                y: state.mousePosition.y - state.islandScreenMinY - spot.y)
    }
}

/// What it is doing. A class, so that it goes on between two frames.
@MainActor
final class NewYearPal: ObservableObject {
    let engine = BotEngine()
    private var ato: AtoBotDriver?
    private var dressed: String??
    private var last: Double?
    /// How far it has leaned from its place.
    private var lean = CGPoint.zero
    private var isNear = false, wasGlad: Bool?
    private var petted = -Double.infinity

    func dress(_ pill: String?, _ now: Double) {
        guard dressed != .some(pill) else { return }
        dressed = .some(pill)
        engine.bodyColor = pill.flatMap { PillCatalog.definition(for: $0) }.flatMap { cgColorFromHex($0.color) }
        engine.wholeArches = true
        engine.setState(.idle, force: true)
        ato = pill == MessageSource.ato.pillID ? AtoBotDriver(lively: true) : nil
        if let ato {
            // Its welcome is for when somebody opens it, and here it would be
            // over the numbers: gone through before anything is drawn.
            for ago in [20.0, 10, 0.05] { _ = ato.frame(now: now - ago, state: .idle, reaction: AtoReaction.from(engine)) }
        }
    }

    func step(_ now: Double, to pointer: CGPoint?, glad: Bool, still: Bool) {
        let dt = min(0.05, max(0, now - (last ?? now)))
        last = now
        let R = NewYearMascot.radius
        let at = pointer ?? CGPoint(x: sin(now * 0.5) * 90, y: 20 + sin(now * 0.37) * 30)
        engine.lookX = tanh(at.x / 120)
        engine.lookY = -tanh(at.y / 100)

        // To the pointer's side, and never under it.
        let k = CGFloat(1 - pow(0.0025, dt)), most: CGFloat = still ? 0 : 13, far = hypot(at.x, at.y)
        let go = most * min(1, max(0, (far - R * 0.6) / (R * 1.6))) / max(1, far)
        lean.x += (at.x * go - lean.x) * k
        lean.y += (at.y * go * 0.55 - lean.y) * k

        if pointer != nil {
            if far < R * 1.45, !isNear, now - petted > 1.4 {
                petted = now
                engine.triggerEmote(.happy, duration: 1.3, silent: true)
                if !still { engine.squash() }
            }
            isNear = far < R * (isNear ? 1.8 : 1.45)
        }
        if glad, wasGlad == false {
            petted = now + 1
            engine.triggerEmote(.happy, duration: 2.2, silent: true)
            if !still {
                engine.squash()
                engine.emit(.star, count: 5)
            }
        }
        wasGlad = glad

        engine.update(dt: dt)
        if most > 0, !engine.locks.contains("tilt") { engine.tilt += (lean.x / most * 0.13 - engine.tilt) * k }
    }

    /// A click on it.
    func touch() {
        petted = last ?? 0
        engine.triggerEmote(.love, duration: 1.6)
        SoundEngine.shared.play("love")
    }

    func draw(_ context: GraphicsContext, _ size: CGSize, _ now: Double) {
        let W = NewYearMascot.radius / 0.3, canvas = CGSize(width: W, height: W)
        var c = context
        c.translateBy(x: (size.width - W) / 2 + lean.x, y: (size.height - W) / 2 + lean.y)
        if let ato {
            let frame = ato.frame(now: now, state: .idle, reaction: AtoReaction.from(engine))
            AtoBotView.draw(frame, in: c, size: canvas, festive: engine.character.festive, time: now)
            engine.drawParticlesOnly(context: c, size: canvas)
        } else {
            engine.draw(context: c, size: canvas)
            engine.drawHandsAndExtras(context: c, size: canvas)
        }
    }
}
