import SwiftUI

// MARK: - Mochi on the phone
//
// The island's BotCanvasView without AppState: a TimelineView drives a Canvas that calls the very
// same BotEngine. The eyes follow a finger instead of the mouse, a tap is a poke (too many and he gets
// dizzy, as on the Mac), and the colour and character come from the pill he stands for.

struct PhoneBotView: View {
    var state: BotState
    /// The pill's colour; nil is Mochi's own state colours (working blue, thinking purple…).
    var color: String?
    var character: MochiCharacter = MochiCharacter()
    var particleOverhang: CGFloat = 0
    var mini = false
    var interactive = true
    var paused = false
    /// Each change is a happy emote, as the Mac's island gives one when it is taken up to be carried.
    var cheer = 0
    /// Ato's own mascot in Mochi's place, doing this, moved by the same engine as the island moves it
    /// (BotCanvasView); nil for everybody else, who is a Mochi.
    var ato: AtoState? = nil
    /// Dancing along, as the island's Mochi does while music plays.
    var dancing = false
    /// Whether he greets when he first shows. Not when he comes back to a card that went without him.
    var greets = true

    @StateObject private var engine = BotEngine()
    /// The big Ato plays its gestures at rest, a mini one does not, as on the island.
    @StateObject private var bigAto = AtoBotDriver(lively: true)
    @StateObject private var miniAto = AtoBotDriver(lively: false)
    @State private var look: CGPoint = .zero
    @State private var greeted = false

    var body: some View {
        TimelineView(.animation(paused: paused)) { timeline in
            Canvas { context, size in
                let now = timeline.date.timeIntervalSinceReferenceDate
                let dt = min(0.05, now - engine.lastTime)
                engine.isMini = mini
                engine.lookX = look.x
                engine.lookY = look.y
                engine.particleOverhang = particleOverhang
                engine.bodyColor = color.flatMap(cgColorFromHex)
                engine.character = character
                engine.setDancing(dancing)
                engine.update(dt: dt)
                var ctx = context
                engine.applyDance(&ctx, size: size)
                if let ato {
                    let frame = (mini ? miniAto : bigAto).frame(now: now, state: ato, reaction: AtoReaction.from(engine))
                    AtoBotView.draw(frame, in: ctx, size: size, overhang: mini ? 0 : particleOverhang,
                                    festive: engine.character.festive, time: now)
                    engine.drawParticlesOnly(context: ctx, size: size)
                } else if mini {
                    engine.draw(context: ctx, size: size)
                } else {
                    engine.drawHandsBehind(context: ctx, size: size)
                    engine.draw(context: ctx, size: size)
                    engine.drawHandsAndExtras(context: ctx, size: size)
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(interactive ? drag : nil)
        .simultaneousGesture(interactive ? TapGesture().onEnded { engine.slap() } : nil)
        .onChange(of: state) { _, new in engine.setState(new) }
        .onChange(of: cheer) { _, _ in engine.triggerEmote(.happy) }
        .onAppear {
            engine.isMini = mini
            engine.setState(state, force: true)
            if !mini && !greeted && greets {
                greeted = true
                engine.greet()
            }
        }
    }

    /// The eyes follow the finger while it is down, and drift back when it lifts.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                look = CGPoint(x: tanh(value.translation.width / 120), y: -tanh(value.translation.height / 100))
            }
            .onEnded { _ in
                withAnimation(.easeOut(duration: 0.4)) { look = .zero }
            }
    }
}

/// The soft light behind Mochi on the island (BotPlacement), by state.
struct BotGlow: View {
    var state: BotState
    var diameter: CGFloat

    var body: some View {
        Circle()
            .fill(RadialGradient(gradient: Gradient(stops: [
                .init(color: Self.color(state), location: 0),
                .init(color: .clear, location: 0.62),
            ]), center: .center, startRadius: 0, endRadius: diameter * 1.1))
            .frame(width: diameter * 2.2, height: diameter * 2.2)
            .blur(radius: 6)
            .opacity(Self.opacity(state))
            .animation(.easeInOut(duration: 0.4), value: state)
            .allowsHitTesting(false)
    }

    static func color(_ s: BotState) -> Color {
        switch s {
        case .working:   return Color(hex: "#3B9EFF")
        case .thinking:  return Color(hex: "#A78BFA")
        case .searching: return Color(hex: "#6366F1")
        case .approval:  return Color(hex: "#F5A524")
        case .error:     return Color(hex: "#F4505E")
        case .finished:  return Color(hex: "#34D399")
        case .ratelimit: return Color(hex: "#F59E0B")
        default:         return Color.white
        }
    }

    static func opacity(_ s: BotState) -> Double {
        switch s {
        case .idle, .sleeping: return 0.15
        case .dizzy:           return 0.0
        default:               return 0.65
        }
    }
}

/// Mochi at the size the island draws him: `diameter` is his body, the canvas around him is what the
/// engine needs for hands, hats and particles.
struct SizedMochi: View {
    var state: BotState
    var color: String?
    var character: MochiCharacter
    var diameter: CGFloat
    var glow = true
    var interactive = true
    var cheer = 0
    var ato: AtoState? = nil
    var dancing = false
    var greets = true

    var body: some View {
        let canvas = diameter / 0.6
        let overhang: CGFloat = 40
        ZStack {
            if glow { BotGlow(state: state, diameter: diameter) }
            PhoneBotView(state: state, color: color, character: character, particleOverhang: overhang, interactive: interactive,
                         cheer: cheer, ato: ato, dancing: dancing, greets: greets)
                .frame(width: canvas, height: canvas + overhang)
                .offset(y: -overhang / 2)
        }
        .frame(width: canvas, height: canvas)
    }
}

/// A pill's little Mochi, as in the island's pill column (MiniBotCanvasView). `size` is the canvas; his body is 0.6 of it.
struct MiniMochi: View {
    var state: BotState
    var color: String?
    var character: MochiCharacter
    var size: CGFloat = 30
    var ato: AtoState? = nil
    var dancing = false

    var body: some View {
        PhoneBotView(state: state, color: color, character: character, mini: true, interactive: false, ato: ato, dancing: dancing)
            .frame(width: size, height: size)
    }
}

// MARK: - A service's Mochi

extension PillInfo {
    /// Ato is its own mascot and not a Mochi: what that one is doing, and nil for everybody else.
    var ato: AtoState? {
        source == .ato ? AtoState(state, link: link ?? .connected, presence: presence) : nil
    }
}

extension SizedMochi {
    /// The Mochi of a service's pill, as big as the island draws the one it wears: its own character and colour, asleep
    /// with its pill, faded while its service cannot be reached — and Ato as Ato.
    init(_ pill: PillInfo, diameter: CGFloat, cheer: Int = 0, greets: Bool = true) {
        self.init(state: pill.shownState, color: pill.bodyColor, character: pill.character, diameter: diameter,
                  cheer: cheer, ato: pill.ato, greets: greets)
    }
}

extension MiniMochi {
    /// The same Mochi, small.
    init(_ pill: PillInfo, size: CGFloat, dancing: Bool = false) {
        self.init(state: pill.shownState, color: pill.bodyColor, character: pill.character, size: size,
                  ato: pill.ato, dancing: dancing)
    }
}
