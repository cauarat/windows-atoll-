import AppKit
import SwiftUI

/// Jarvis, alive: the look chosen in Settings, in the mood he is given.
///
/// Moved by the same clock as every other mascot on the island. With the island
/// hidden the ticker stops, and his radar with it: it has no clock of its own.
struct JarvisMascotView: View {
    let mood: BotState
    /// The canvas's side, like every mascot's: the body takes 60 % of it, and
    /// the headset, a hat and the badge need the rest.
    let size: CGFloat
    /// Extra room above, for what floats off him (the z's of a sleeping one).
    let overhang: CGFloat
    /// Standing still: his card is built, and another one is over it.
    var paused = false

    @ObservedObject private var state = AppState.shared
    @ObservedObject private var looks = JarvisLookStore.shared
    @StateObject private var engine: BotEngine
    @State private var place = ScreenPlace()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(mood: BotState, size: CGFloat, overhang: CGFloat = 0, paused: Bool = false, mini: Bool = false,
         eyeTrim: CGFloat = 1) {
        self.mood = mood
        self.size = size
        self.overhang = overhang
        self.paused = paused
        _engine = StateObject(wrappedValue: {
            let e = BotEngine()
            // The size of a pill or of the resting bar, or a slot on the tab:
            // bigger eyes, and a look that wanders instead of following the
            // pointer.
            e.isMini = mini || size <= 40
            e.eyeTrim = eyeTrim
            e.particleOverhang = overhang
            return e
        }())
    }

    var body: some View {
        // Not faster than 60: a card he pinned can stay up all afternoon.
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused || state.mode == .hidden)) { timeline in
            Canvas { context, canvas in
                let now = timeline.date.timeIntervalSinceReferenceDate
                let dt = max(0, min(0.05, now - place.lastFrame))
                place.lastFrame = now
                // Every frame: the look can change in Settings, and the season
                // can end, while he is on screen.
                engine.wear(looks.worn)
                let look = place.look()
                engine.lookX = look.x
                engine.lookY = look.y
                engine.update(dt: dt)
                if !reduceMotion { engine.turnRadar(dt) }
                if engine.isMini {
                    engine.draw(context: context, size: canvas)
                } else {
                    engine.drawHandsBehind(context: context, size: canvas)
                    engine.draw(context: context, size: canvas)
                    engine.drawHandsAndExtras(context: context, size: canvas)
                }
            }
        }
        .frame(width: size, height: size + overhang)
        .background(ScreenPlaceReader(place: place))
        .onAppear { engine.setState(mood, force: true) }
        .onChange(of: mood) { _, mood in engine.setState(mood) }
        .accessibilityHidden(true)
    }
}

#if !APPSTORE
/// Jarvis on the docked tab: himself, drawn as large as the characters he
/// stands in line with, rather than his radar on a disc. He works while he is
/// working, and sleeps when Jarvis cannot be reached.
struct JarvisTabMascot: View {
    /// The canvas's side: the slot's own, as the other characters have it.
    let size: CGFloat
    /// His eyes, brought down as the other characters' are on the tab.
    var eyeTrim: CGFloat = 1
    @ObservedObject private var store = JarvisStore.shared

    /// A little smaller than the others, so the cups of his headset stay as
    /// clear of the tab's edges as their bodies do, under the pointer too.
    private static let headsetRoom: CGFloat = 0.9

    var body: some View {
        JarvisMascotView(mood: store.isBusy ? .working : store.link == .down ? .sleeping : .idle,
                         size: size * Self.headsetRoom, mini: true, eyeTrim: eyeTrim)
            .frame(width: size, height: size)
    }
}
#endif

/// Where he is on the screen, so he can look at the pointer from wherever he
/// was put. A class, written and read from inside the canvas without asking
/// SwiftUI to draw again.
@MainActor
private final class ScreenPlace {
    weak var view: NSView?
    var lastFrame: Double = 0

    /// The engine's own look: x to the right and y up, −1…1.
    func look() -> CGPoint {
        guard let view, let window = view.window else { return .zero }
        let middle = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let here = window.convertPoint(toScreen: middle), pointer = NSEvent.mouseLocation
        return CGPoint(x: tanh((pointer.x - here.x) / 260), y: tanh((pointer.y - here.y) / 200))
    }
}

private struct ScreenPlaceReader: NSViewRepresentable {
    let place: ScreenPlace

    /// Never in the way of a click meant for what he stands on.
    final class Marker: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> NSView {
        let view = Marker()
        place.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { place.view = view }
}

/// Jarvis standing still and facing you: the picture and the tiles in Settings.
/// Drawn once per change, with no ticker, like `CharacterPreviewView`.
struct JarvisStillView: View {
    let look: JarvisLook
    /// The canvas's side.
    let size: CGFloat

    var body: some View {
        Canvas { context, canvas in
            let engine = BotEngine()
            engine.festiveStill = true
            engine.wear(look)
            engine.setState(.idle, force: true)
            engine.update(dt: 0.6)
            engine.yaw = 0; engine.pitch = 0; engine.roll = 0; engine.tilt = 0
            engine.open = 1; engine.sx = 1; engine.sy = 1; engine.ox = 0; engine.oy = 0
            engine.draw(context: context, size: canvas)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension BotEngine {
    /// Dress as Jarvis. Cheap enough to be pushed every frame. Here and not with
    /// his headset, which the iPhone app compiles too and has no `NSColor`.
    func wear(_ look: JarvisLook) {
        guard jarvis != look else { return }
        jarvis = look
        // In sRGB, unlike `cgColorFromHex`, whose generic RGB shows his gray
        // lighter than the one that was approved.
        bodyColor = NSColor(Color(hex: look.tone)).usingColorSpace(.sRGB)?.cgColor
        character = look.character
    }
}
