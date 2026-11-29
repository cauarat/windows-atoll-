#if DEBUG
import AppKit

/// Debug builds only: opens the ring frozen on a known state, for screenshots
/// and for comparing with the design canvas and the Windows port. Input cannot
/// be synthesised on the machine this was built on, so this is the way to see
/// the ring without a hand on the mouse.
///
/// - `NOTCHY_SEED_RING=dock|notchy|filter` — what to show (the real Dock, the
///   Notchy slot's fan open, or "ca" typed);
/// - `NOTCHY_RING_STYLE=liquidGlass|glass|outline` — overrides the look;
/// - `NOTCHY_RING_TARGET=<slot>` — the slot aimed at;
/// - `NOTCHY_RING_AT=x,y` — where, in global points from the top left
///   (default: the middle of the main display).
///
/// It opens three seconds after launch, past the greeting, and performs and
/// saves nothing: the first click anywhere closes it.
enum AppRingPreview {
    @MainActor
    static func startIfAsked() {
        let env = ProcessInfo.processInfo.environment
        guard let seed = env["NOTCHY_SEED_RING"] else { return }
        let style = env["NOTCHY_RING_STYLE"].flatMap(AppRingLook.init(rawValue:))
        let target = env["NOTCHY_RING_TARGET"].flatMap(Int.init)
        var at: CGPoint?
        if let raw = env["NOTCHY_RING_AT"] {
            let parts = raw.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2 { at = CGPoint(x: parts[0], y: parts[1]) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            let main = NSScreen.main ?? NSScreen.screens.first
            let fallback = main.map {
                AppRingGeometry.flipped(CGPoint(x: $0.frame.midX, y: $0.frame.midY), primaryHeight: primaryHeight)
            } ?? .zero
            AppRingController.shared.debugOpen(at: at ?? fallback, seed: seed, style: style, target: target)
        }
    }
}
#endif
