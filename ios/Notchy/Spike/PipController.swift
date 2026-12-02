import AVFoundation
import AVKit
import CoreMedia
import Observation
import SwiftUI
import UIKit

// MARK: - PiP spike: Mochi in a Picture in Picture window (throwaway branch, never merged)
//
// Two ways to fill the window, switchable from the spike panel, so one install tests both:
//
// - **Video call** (`ContentSource(activeVideoCallSourceView:contentViewController:)`): the window
//   hosts a live SwiftUI view, the island's Mochi and ticker, drawn by this process at the chosen
//   frame rate. Apple's header says this source is for active video calls only — an App Review risk.
// - **Sample buffers** (`ContentSource(sampleBufferDisplayLayer:playbackDelegate:)`): the window plays
//   frames this app renders from BotEngine with ImageRenderer and enqueues as live video.
//
// Either one needs the audio background mode and an active `.playback` session; `.mixWithOthers`
// keeps the user's music playing. AVKit's delegate protocols are not main-actor annotated, so every
// callback here is `nonisolated` and hops to the main queue itself (a main-actor closure called from
// elsewhere would trap: see CLAUDE.md).

@MainActor
final class PipController: NSObject, ObservableObject {
    static let shared = PipController()

    enum Mode: String, CaseIterable, Identifiable {
        case videoCall
        case sampleBuffer
        var id: String { rawValue }
        var label: String { self == .videoCall ? "Video call view" : "Sample buffers" }
    }

    @Published var mode: Mode { didSet { guard mode != oldValue else { return }; save(); log("mode", mode.rawValue); rebuildSoon() } }
    @Published var fps: Double { didSet { guard fps != oldValue else { return }; save(); log("fps", "\(Int(fps))"); updateLoop() } }
    @Published var autoStart: Bool {
        didSet { save(); pip?.canStartPictureInPictureAutomaticallyFromInline = autoStart; log("autoStart", "\(autoStart)") }
    }
    @Published var mixWithOthers: Bool { didSet { guard mixWithOthers != oldValue else { return }; save(); configureAudio() } }
    @Published var silentAudio: Bool { didSet { guard silentAudio != oldValue else { return }; save(); updateSilentAudio() } }
    /// 0 = off; otherwise minutes per step of the 30 → 5 → 1 fps ladder that starts with the window.
    @Published var ladderMinutes: Int { didSet { save() } }
    /// Video call mode: the app's own clock redraws Mochi at `fps`. iOS 27 stops the presentation loop
    /// of views hosted in the video-call window (they advance only on a forced UI pass: Azure ACS
    /// SwiftPM-AzureCommunicationCalling issue 17), so a TimelineView there may freeze; off compares.
    @Published var appClock: Bool { didSet { guard appClock != oldValue else { return }; save(); log("appClock", "\(appClock)"); updateLoop() } }
    /// Video call mode: a layout pass on the hosted view every frame, the workaround that issue reports.
    @Published var forceLayout: Bool { didSet { guard forceLayout != oldValue else { return }; save(); log("forceLayout", "\(forceLayout)") } }

    @Published private(set) var possible = false
    @Published private(set) var active = false
    @Published private(set) var suspended = false
    @Published private(set) var lastEvent = ""

    let supported = AVPictureInPictureController.isPictureInPictureSupported()
    let displayLayer = AVSampleBufferDisplayLayer()

    private var pip: AVPictureInPictureController?
    private var kvo: [NSKeyValueObservation] = []
    private weak var source: PipSourceUIView?
    private var callVC: AVPictureInPictureVideoCallViewController?
    private var frameTimer: DispatchSourceTimer?
    /// Mochi for the window, stepped by the frame loop (sample buffers, and the video call's app clock).
    let engine = BotEngine()
    let clock = PipClock()
    private var windowUp = false
    private var lastFlushLog = Date.distantPast
    private var engineState: BotState?
    private var pool: CVPixelBufferPool?
    private var poolSize = (0, 0)
    private var frameCount = 0
    private var silentPlayer: AVAudioPlayer?
    private var ladderTask: Task<Void, Never>?
    private let playback = SpikePlaybackDelegate()

    /// The window's shape: wide like the island. The video call view asks for it with
    /// `preferredContentSize`; the sample buffers carry it in their pixel size.
    static let design = CGSize(width: 320, height: 136)
    static let pixelScale: CGFloat = 2

    private override init() {
        let d = UserDefaults.standard
        mode = Mode(rawValue: d.string(forKey: "spike.mode") ?? "") ?? .videoCall
        fps = d.object(forKey: "spike.fps") as? Double ?? 30
        autoStart = d.object(forKey: "spike.autoStart") as? Bool ?? true
        mixWithOthers = d.object(forKey: "spike.mix") as? Bool ?? true
        silentAudio = d.object(forKey: "spike.silent") as? Bool ?? false
        ladderMinutes = d.object(forKey: "spike.ladder") as? Int ?? 0
        appClock = d.object(forKey: "spike.appClock") as? Bool ?? true
        forceLayout = d.object(forKey: "spike.forceLayout") as? Bool ?? false
        super.init()
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
    }

    var summary: String {
        "\(mode.rawValue) \(Int(fps))fps \(active ? "ACTIVE" : "off")\(suspended ? " SUSPENDED" : "")\(possible ? "" : " not-possible")"
            + "\(silentAudio ? " +silent" : "")\(mode == .videoCall ? (appClock ? " appClock" : " timeline") : "")\(forceLayout ? " +layout" : "")"
    }

    func takeFrameCount() -> Int {
        defer { frameCount = 0 }
        return frameCount
    }

    // MARK: Building the controller

    func attach(_ view: PipSourceUIView) {
        guard source !== view else { return }
        source = view
        rebuild()
        if silentAudio { updateSilentAudio() }
    }

    /// Letting go of the controller while its window is up leaves an orphan window that nothing can stop (it happened on
    /// the phone, 2026-12-02): a change of mode closes the window first and builds the new one on `didStop`.
    private func rebuildSoon() {
        guard windowUp || active else { rebuild(); return }
        rebuildWhenStopped = true
        pip?.stopPictureInPicture()
    }

    func rebuild() {
        guard let source, source.window != nil else { return }
        if let pip, pip.isPictureInPictureActive { pip.stopPictureInPicture() }
        kvo.removeAll()
        pip?.delegate = nil
        pip = nil
        callVC = nil
        ladderTask?.cancel()
        configureAudio()
        displayLayer.removeFromSuperlayer()

        let content: AVPictureInPictureController.ContentSource
        switch mode {
        case .videoCall:
            let vc = AVPictureInPictureVideoCallViewController()
            vc.preferredContentSize = Self.design
            let host = UIHostingController(rootView: PipRoot(live: true))
            host.view.backgroundColor = .black
            host.view.frame = vc.view.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            vc.addChild(host)
            vc.view.addSubview(host.view)
            host.didMove(toParent: vc)
            callVC = vc
            content = AVPictureInPictureController.ContentSource(activeVideoCallSourceView: source, contentViewController: vc)
        case .sampleBuffer:
            displayLayer.frame = source.bounds
            source.layer.addSublayer(displayLayer)
            content = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: displayLayer, playbackDelegate: playback)
        }
        // Where PiP is not supported (the simulator says so) the initializer returns nil although Swift
        // imports it as non-optional; touching that object traps. Check the raw pointer first.
        guard supported else {
            log("build", "PiP is not supported on this device: no controller")
            return
        }
        let controller = AVPictureInPictureController(contentSource: content)
        guard unsafeBitCast(controller, to: UnsafeRawPointer?.self) != nil else {
            log("build", "AVPictureInPictureController(contentSource:) returned nil for \(mode.rawValue)")
            return
        }
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = autoStart
        controller.requiresLinearPlayback = true
        pip = controller
        kvo = Self.observe(controller)
        updateLoop()
        log("build", "\(mode.rawValue) · autoStart \(autoStart) · source \(Int(source.bounds.width))×\(Int(source.bounds.height)) · supported \(supported)")
    }

    func start() {
        guard let pip else {
            log("start", "no controller: the source view is not on screen")
            return
        }
        log("start", "asked · possible \(pip.isPictureInPicturePossible)")
        configureAudio()
        pip.startPictureInPicture()
    }

    func stop() {
        log("stop", "asked")
        pip?.stopPictureInPicture()
    }

    // MARK: Audio

    private func configureAudio() {
        // Its init sets the ambient category; let it happen before ours, not in the middle of a test.
        _ = SoundEngine.shared
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: mixWithOthers ? [.mixWithOthers] : [])
            try session.setActive(true)
            log("audio", "playback\(mixWithOthers ? " +mixWithOthers" : "") active · other audio playing \(session.isOtherAudioPlaying)")
        } catch {
            log("audio", "session failed: \(error.localizedDescription)")
        }
    }

    /// The classic way to keep an iPhone app running: play silence, forever. A variant to compare
    /// against the window alone, not a plan (App Review refuses it: guideline 2.5.4).
    private func updateSilentAudio() {
        if silentAudio {
            if silentPlayer == nil, let player = try? AVAudioPlayer(data: Self.silentWAV()) {
                player.numberOfLoops = -1
                silentPlayer = player
            }
            configureAudio()
            silentPlayer?.play()
            log("audio", "silent loop ON (playing \(silentPlayer?.isPlaying ?? false))")
        } else {
            silentPlayer?.stop()
            log("audio", "silent loop off")
        }
    }

    var silentPlaying: Bool { silentPlayer?.isPlaying ?? false }

    /// A call, Siri or an alarm pauses the loop for good unless the app plays it again (the WhatsApp call of
    /// 2026-12-02 left it stopped, and the next lock put the app to sleep).
    func resumeSilentAudio() {
        guard silentAudio else { return }
        configureAudio()
        silentPlayer?.play()
        log("audio", "silent loop resumed after an interruption (playing \(silentPlaying))")
    }

    /// The switch is remembered between launches, the player is not.
    func launchSilentAudio() {
        if silentAudio { updateSilentAudio() }
    }

    /// One second of 8 kHz, 16-bit mono silence, as a WAV file.
    static func silentWAV() -> Data {
        let rate: UInt32 = 8000, samples = 8000
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + samples * 2))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(samples * 2))
        d.append(Data(count: samples * 2))
        return d
    }

    // MARK: The fps ladder (30 → 5 → 1), for the battery runs

    private func startLadder() {
        ladderTask?.cancel()
        guard ladderMinutes > 0 else { return }
        let minutes = ladderMinutes
        ladderTask = Task { @MainActor in
            for step in [30.0, 5.0, 1.0] {
                guard !Task.isCancelled else { return }
                PipController.shared.fps = step
                SpikeLog.shared.log("ladder", "fps \(Int(step)) for \(minutes) min · battery \(SpikeMonitor.battery())")
                try? await Task.sleep(for: .seconds(minutes * 60))
            }
            guard !Task.isCancelled else { return }
            SpikeLog.shared.log("ladder", "done, staying at 1 fps · battery \(SpikeMonitor.battery())")
        }
    }

    // MARK: The frame loop

    /// One loop for both modes, at `fps`: it steps Mochi, then enqueues a frame (sample buffers, always,
    /// so the inline layer has a picture) or ticks the clock the window's SwiftUI view redraws from
    /// (video call with the app clock, only while the window is up).
    private func updateLoop() {
        frameTimer?.cancel()
        frameTimer = nil
        let wanted: Bool
        switch mode {
        case .sampleBuffer: wanted = pip != nil
        case .videoCall: wanted = appClock && windowUp
        }
        guard wanted else { return }
        let interval = 1.0 / max(1, fps)
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(max(1, Int(interval * 100))))
        timer.setEventHandler { MainActor.assumeIsolated { PipController.shared.frame() } }
        timer.resume()
        frameTimer = timer
    }

    private func frame() {
        stepEngine()
        switch mode {
        case .sampleBuffer:
            enqueueFrame()
        case .videoCall:
            clock.tick &+= 1
            if forceLayout, let view = callVC?.view {
                view.setNeedsLayout()
                view.layoutIfNeeded()
            }
        }
        let second = Int(Date().timeIntervalSince1970)
        if second != clock.second { clock.second = second }
        frameCount += 1
    }

    /// Frames since launch, for the turning hand in sample-buffer mode.
    private var steps = 0
    private var rebuildWhenStopped = false

    private func stepEngine() {
        steps &+= 1
        let model = PipModel.current()
        if model.state != engineState {
            engine.setState(model.state, force: engineState == nil)
            engineState = model.state
        }
        engine.bodyColor = model.color.flatMap(cgColorFromHex)
        engine.character = model.character
        engine.particleOverhang = PipMochiGeometry.overhang
        // The island's pace: it steps 0.05 a frame whatever the frame rate (BotCanvasView).
        engine.update(dt: 0.05)
    }

    // MARK: Sample buffers

    private func enqueueFrame() {
        let model = PipModel.current()
        let engine = self.engine
        let phase = Double(steps) * .pi / 15
        let view = PipCard(model: model, fps: fps) { PipEngineMochi(engine: engine, phase: phase) }
            .frame(width: Self.design.width, height: Self.design.height)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = Self.pixelScale
        renderer.isOpaque = true
        guard let image = renderer.cgImage, let buffer = sampleBuffer(from: image) else { return }
        let output = displayLayer.sampleBufferRenderer
        // Locked for ~30 s, the layer stops decoding until flushed (Apple forums 745840).
        if output.status == .failed || output.requiresFlushToResumeDecoding {
            if Date().timeIntervalSince(lastFlushLog) > 10 {
                lastFlushLog = Date()
                log("layer", "flush · status \(output.status.rawValue) · requiresFlush \(output.requiresFlushToResumeDecoding) · "
                    + "error \(output.error.map { "\(($0 as NSError).domain) \(($0 as NSError).code)" } ?? "-")")
            }
            output.flush()
        }
        output.enqueue(buffer)
    }

    private func sampleBuffer(from image: CGImage) -> CMSampleBuffer? {
        let w = image.width, h = image.height
        if pool == nil || poolSize != (w, h) {
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: w,
                kCVPixelBufferHeightKey: h,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            ]
            var created: CVPixelBufferPool?
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &created)
            pool = created
            poolSize = (w, h)
        }
        guard let pool else { return nil }
        var pixels: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixels) == kCVReturnSuccess, let pixels else { return nil }
        CVPixelBufferLockBaseAddress(pixels, [])
        let context = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        CVPixelBufferUnlockBaseAddress(pixels, [])
        guard context != nil else { return nil }

        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixels, formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(max(1, fps))),
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixels, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }

    // MARK: State from AVKit

    nonisolated private static func observe(_ controller: AVPictureInPictureController) -> [NSKeyValueObservation] {
        [
            controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { _, change in report("possible", change.newValue) },
            controller.observe(\.isPictureInPictureActive, options: [.new]) { _, change in report("active", change.newValue) },
            controller.observe(\.isPictureInPictureSuspended, options: [.new]) { _, change in report("suspended", change.newValue) },
        ]
    }

    nonisolated private static func report(_ key: String, _ value: Bool?) {
        let v = value ?? false
        DispatchQueue.main.async { MainActor.assumeIsolated { PipController.shared.changed(key, v) } }
    }

    private func changed(_ key: String, _ value: Bool) {
        switch key {
        case "possible": possible = value
        case "active": active = value
        case "suspended": suspended = value
        default: break
        }
        log("kvo", "\(key) = \(value) · app \(SpikeMonitor.appState())")
    }

    nonisolated fileprivate static func event(_ text: String, windowUp: Bool? = nil) {
        SpikeLog.shared.log("pip", text)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let me = PipController.shared
                me.lastEvent = text
                if text == "didStart" { me.startLadder() }
                if text == "didStop" { me.ladderTask?.cancel() }
                if let windowUp {
                    me.windowUp = windowUp
                    me.updateLoop()
                }
                if text == "didStop", me.rebuildWhenStopped {
                    me.rebuildWhenStopped = false
                    me.rebuild()
                }
            }
        }
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(mode.rawValue, forKey: "spike.mode")
        d.set(fps, forKey: "spike.fps")
        d.set(autoStart, forKey: "spike.autoStart")
        d.set(mixWithOthers, forKey: "spike.mix")
        d.set(silentAudio, forKey: "spike.silent")
        d.set(ladderMinutes, forKey: "spike.ladder")
        d.set(appClock, forKey: "spike.appClock")
        d.set(forceLayout, forKey: "spike.forceLayout")
    }

    private func log(_ category: String, _ message: String) { SpikeLog.shared.log("pip." + category, message) }
}

extension PipController: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Self.event("willStart", windowUp: true)
    }
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) { Self.event("didStart") }
    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: any Error) {
        let e = error as NSError
        Self.event("failedToStart \(e.domain) \(e.code) \(e.localizedDescription)", windowUp: false)
    }
    nonisolated func pictureInPictureControllerWillStopPictureInPicture(_ controller: AVPictureInPictureController) { Self.event("willStop") }
    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        Self.event("didStop", windowUp: false)
    }
    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        Self.event("restoreUI")
        completionHandler(true)
    }
}

/// Live content, always playing, nothing to seek: the PiP window shows no scrubber.
final class SpikePlaybackDelegate: NSObject, AVPictureInPictureSampleBufferPlaybackDelegate, @unchecked Sendable {
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        SpikeLog.shared.log("pip", "setPlaying \(playing) (the user pressed play/pause)")
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { false }

    func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
        SpikeLog.shared.log("pip", "renderSize \(newRenderSize.width)×\(newRenderSize.height)")
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime,
                                    completion completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    func pictureInPictureControllerShouldProhibitBackgroundAudioPlayback(_ controller: AVPictureInPictureController) -> Bool { false }
}

// MARK: - The view PiP starts from

/// The inline view the window grows out of and goes back to. AVKit watches its frame and visibility to
/// decide whether to start by itself when the app leaves the screen; in sample-buffer mode it holds the
/// display layer.
final class PipSourceUIView: UIView {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { PipController.shared.attach(self) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        for sub in layer.sublayers ?? [] where sub is AVSampleBufferDisplayLayer { sub.frame = bounds }
    }
}

struct PipSourceRepresentable: UIViewRepresentable {
    func makeUIView(context: Context) -> PipSourceUIView {
        let v = PipSourceUIView()
        v.backgroundColor = .clear
        return v
    }

    func updateUIView(_ uiView: PipSourceUIView, context: Context) {}
}

/// What the window's SwiftUI view redraws from when the app clock drives it: `tick` every frame (Mochi),
/// `second` once a second (the card, for the pong age). Observation keeps the two apart, so the card is
/// not re-laid out thirty times a second.
@MainActor @Observable
final class PipClock {
    var tick = 0
    var second = 0
}
