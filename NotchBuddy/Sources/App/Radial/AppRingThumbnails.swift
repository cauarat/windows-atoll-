import AppKit
import ScreenCaptureKit

/// Pictures of an app's windows, for its fan on the ring.
///
/// ScreenCaptureKit, which needs Screen Recording. Without it nothing here
/// runs — not even the call that lists what could be captured, because that
/// call is what puts the system prompt up, and a prompt under the ring is
/// one nobody can answer. Settings asks instead (`request()`), and until it
/// is granted each window shows as a card with its title.
///
/// A window is captured off screen as readily as on it: one minimised or on
/// another Space comes back as it last looked. One that has never been drawn
/// comes back transparent, and is left to its card. The pictures are small
/// (twice a tile's size), kept in memory only, and dropped when the ring
/// closes. Nothing here runs while the ring is closed.
enum AppRingThumbnails {

    /// Granted, as far as this process knows. Never prompts.
    static var allowed: Bool { CGPreflightScreenCaptureAccess() }

    /// Puts up the system prompt (once per app identity) and opens the pane,
    /// where the switch is if the prompt was already spent.
    @MainActor
    static func request() {
        if !CGRequestScreenCaptureAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Captures `numbers` and hands each picture to the ring as it comes.
    static func capture(_ numbers: [UInt32], generation: Int) {
        guard allowed, !numbers.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            guard let windows = await Shareable.shared.windows(generation: generation) else { return }
            let wanted = numbers.compactMap { n in windows[n].map { (n, Handle(window: $0)) } }
            await withTaskGroup(of: Void.self) { group in
                for (number, handle) in wanted {
                    group.addTask {
                        guard let image = await picture(of: handle.window) else { return }
                        let box = Handle.Image(image: image)
                        await MainActor.run {
                            AppRingController.shared.thumbnailArrived(number, box.image, generation: generation)
                        }
                    }
                }
            }
        }
    }

    /// ScreenCaptureKit's objects are only ever read here, once each, from
    /// the task that captures them.
    private struct Handle: @unchecked Sendable {
        let window: SCWindow
        struct Image: @unchecked Sendable { let image: CGImage }
    }

    private static func picture(of window: SCWindow) async -> CGImage? {
        let frame = window.frame
        guard frame.width >= 1, frame.height >= 1 else { return nil }
        let box = CGSize(width: AppRingWindows.tile.width * 2, height: AppRingWindows.tile.height * 2)
        let scale = min(box.width / frame.width, box.height / frame.height, 1)
        let config = SCStreamConfiguration()
        config.width = max(1, Int((frame.width * scale).rounded()))
        config.height = max(1, Int((frame.height * scale).rounded()))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        guard let image = try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config) else { return nil }
        return isBlank(image) ? nil : image
    }

    /// Transparent all over: a window that has never been drawn.
    static func isBlank(_ image: CGImage) -> Bool {
        let w = 16, h = 10
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return false }
        return !stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] > 8 }
    }

    /// What may be captured, listed once per opening of the ring.
    private final class Shareable: @unchecked Sendable {
        static let shared = Shareable()
        private let lock = NSLock()
        private var generation = -1
        private var byNumber: [UInt32: SCWindow] = [:]

        func windows(generation g: Int) async -> [UInt32: SCWindow]? {
            if let cached = lock.withLock({ generation == g ? byNumber : nil }) { return cached }
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            else { return nil }
            var map: [UInt32: SCWindow] = [:]
            for w in content.windows { map[w.windowID] = w }
            lock.withLock {
                generation = g
                byNumber = map
            }
            return map
        }
    }
}
