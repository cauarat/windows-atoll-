import ActivityKit
import AVFoundation
import AVKit
import os
import SwiftUI
import UIKit
import UserNotifications
import WidgetKit

// MARK: - PiP spike: what the phone is doing, once a minute and at every change (throwaway, never merged)
//
// The minute tick is the main evidence. It runs on the main actor; while iOS keeps the app running it
// lands every 60 s, and a suspended app writes nothing, so a hole in the ticks is a suspension (logged as
// `gap` on the next one). Each tick carries the battery level, the app's own CPU time over the minute, the
// PiP state, the link (pings sent, pongs back, the age of the last pong) and the Live Activity's state.

@MainActor
final class SpikeMonitor: ObservableObject {
    static let shared = SpikeMonitor()

    @Published private(set) var lastPong: Date?
    @Published private(set) var pings = 0
    @Published private(set) var pongs = 0
    @Published private(set) var connects = 0
    @Published private(set) var drops = 0
    @Published private(set) var appGroup = ""
    @Published private(set) var widgetSaw = ""
    @Published private(set) var lastMark = ""
    @Published private(set) var lastTick: Date?

    private var started = false
    private var lastTickAt = Date()
    private var lastCPU = SpikeMonitor.cpuSeconds()
    private var lastEnergy = SpikeMonitor.taskEnergy()
    private var tickDraws: [String: Int] = [:]
    private var quickDraws: [String: Int] = [:]
    private var observers: [NSObjectProtocol] = []
    private var connected = false
    private var linkSince = Date()

    func start() {
        guard !started else { return }
        started = true
        UIDevice.current.isBatteryMonitoringEnabled = true
        let d = UIDevice.current
        let info = Bundle.main.infoDictionary ?? [:]
        log("launch", "\(Self.machine()) iOS \(d.systemVersion) · app \(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?")) · "
            + "\(Bundle.main.bundleIdentifier ?? "?") · PiP supported \(AVPictureInPictureController.isPictureInPictureSupported()) · "
            + "lowPower \(ProcessInfo.processInfo.isLowPowerModeEnabled) · app \(Self.appState()) · battery \(Self.battery())")
        if let p = AppGroupProbe.profile() {
            log("signing", "profile '\(p.name)' · team \(p.team) · expires \(p.expires.map { ISO8601DateFormatter().string(from: $0) } ?? "?") · "
                + "groups \(p.groups) · get-task-allow \(p.getTaskAllow)")
        } else {
            log("signing", "no embedded.mobileprovision")
        }
        probeAppGroup()
        observe()
        PipController.shared.launchSilentAudio()
        Task { await SpikeMonitor.logNotificationSettings() }
        Task { @MainActor in
            while true {
                try? await Task.sleep(for: .seconds(60))
                SpikeMonitor.shared.tick()
            }
        }
        Task { @MainActor in
            while true {
                try? await Task.sleep(for: .seconds(10))
                SpikeMonitor.shared.quickTick()
            }
        }
    }

    // MARK: From the link and the store

    func pinged() { pings += 1 }

    /// From the link's own queue: counted on the main actor.
    nonisolated static func notePing() {
        DispatchQueue.main.async { MainActor.assumeIsolated { SpikeMonitor.shared.pinged() } }
    }

    func pong() {
        pongs += 1
        lastPong = Date()
    }

    func link(_ status: LinkClient.Status) {
        let now = Date()
        let isUp: Bool
        if case .connected = status { isUp = true } else { isUp = false }
        if isUp && !connected {
            connects += 1
            log("link", "UP (#\(connects)) after \(Int(now.timeIntervalSince(linkSince))) s down · app \(Self.appState())")
            linkSince = now
        } else if !isUp && connected {
            drops += 1
            log("link", "DOWN (#\(drops)) after \(Int(now.timeIntervalSince(linkSince))) s up · \(status) · app \(Self.appState())")
            linkSince = now
        }
        connected = isUp
    }

    func mark(_ text: String) {
        lastMark = text
        log("MARK", "\(text) · app \(Self.appState()) · battery \(Self.battery()) · PiP \(PipController.shared.summary)")
    }

    // MARK: The App Group

    func probeAppGroup() {
        appGroup = AppGroupProbe.summary()
        log("appgroup", appGroup)
        let wrote = AppGroupProbe.write("probe-app")
        log("appgroup", wrote)
        if let w = AppGroupProbe.read("probe-widget") {
            widgetSaw = "the widget wrote at \(w["at"] ?? "?") from \(w["bundle"] ?? "?") (\(w["via"] ?? "?"))"
        } else {
            widgetSaw = "nothing from the widget yet (add the spike widget to the Home Screen)"
        }
        log("appgroup", widgetSaw)
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: The minute tick

    func tick() {
        let now = Date()
        let wall = now.timeIntervalSince(lastTickAt)
        if wall > 90 {
            log("gap", "\(Int(wall)) s since the last tick: suspended (or the main thread was blocked)")
        }
        let cpu = Self.cpuSeconds()
        let cpuPercent = wall > 0 ? (cpu - lastCPU) / wall * 100 : 0
        lastCPU = cpu
        let energy = Self.taskEnergy()
        var milliwatts = "?"
        if let energy, let before = lastEnergy, wall > 0 { milliwatts = String(format: "%.0f mW", (energy - before) / wall * 1000) }
        lastEnergy = energy
        lastTickAt = now
        lastTick = now
        let app = UIApplication.shared
        let background = app.applicationState == .background
        let remaining = background ? (app.backgroundTimeRemaining > 1e6 ? "∞" : "\(Int(app.backgroundTimeRemaining)) s") : "-"
        let pongAge = lastPong.map { "\(Int(now.timeIntervalSince($0))) s" } ?? "never"
        let frames = PipController.shared.takeFrameCount()
        let draws = Self.drawsSince(&tickDraws)
        let activities = Activity<MochiActivityAttributes>.activities.map {
            "\($0.activityState) '\($0.content.state.detail.prefix(32))'"
        }
        let category = AVAudioSession.sharedInstance().category.rawValue.replacingOccurrences(of: "AVAudioSessionCategory", with: "")
        log("tick", "battery \(Self.battery()) · powerd \(Self.powerdPercent().map { "\($0) %" } ?? "-") · energy \(milliwatts) · "
            + "bright \(String(format: "%.2f", UIScreen.main.brightness)) · audio \(category) · cpu \(String(format: "%.1f", cpuPercent)) % · memFree \(os_proc_available_memory() / 1_048_576) MB · "
            + "thermal \(Self.thermal()) · lowPower \(ProcessInfo.processInfo.isLowPowerModeEnabled ? 1 : 0) · app \(Self.appState()) · "
            + "bgLeft \(remaining) · protected \(app.isProtectedDataAvailable ? 1 : 0) · PiP \(PipController.shared.summary) · "
            + "frames \(frames) · draws \(draws) · silentPlaying \(PipController.shared.silentPlaying ? 1 : 0) · link \(connected ? "up" : "down") · pings \(pings) pongs \(pongs) lastPong \(pongAge) · "
            + "LA \(activities.isEmpty ? "none" : activities.joined(separator: ", "))")
    }

    /// Every ten seconds with the window open: what was really drawn, so half a minute in another app is enough
    /// to compare the ways of driving the Mochi.
    func quickTick() {
        let drawn = Self.drawsSince(&quickDraws)
        guard PipController.shared.active else { return }
        log("draws", "\(drawn) in 10 s · \(PipController.shared.summary) · mochi \(PipModel.current().state) · app \(Self.appState())")
    }

    private static func drawsSince(_ last: inout [String: Int]) -> String {
        let now = PipDraws.shared.totals()
        let parts = now.compactMap { name, n -> String? in
            let d = n - (last[name] ?? 0)
            return d > 0 ? "\(name) \(d)" : nil
        }
        last = now
        return parts.isEmpty ? "0" : parts.sorted().joined(separator: " + ")
    }

    // MARK: System events

    private func observe() {
        let center = NotificationCenter.default
        func on(_ name: Notification.Name, _ what: @escaping @MainActor (Notification) -> String) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                // Delivered on the main queue (queue: .main), so handing it to the main actor is safe.
                nonisolated(unsafe) let delivered = note
                MainActor.assumeIsolated { SpikeMonitor.shared.log("event", what(delivered)) }
            })
        }
        on(UIApplication.didEnterBackgroundNotification) { _ in
            "app → background · bgLeft \(Int(min(UIApplication.shared.backgroundTimeRemaining, 99_999))) s · PiP \(PipController.shared.summary)"
        }
        on(UIApplication.willEnterForegroundNotification) { _ in "app → foreground" }
        on(UIApplication.didBecomeActiveNotification) { _ in "app active" }
        on(UIApplication.willResignActiveNotification) { _ in "app resigns active" }
        on(UIApplication.protectedDataWillBecomeUnavailableNotification) { _ in "LOCKED (protected data going away)" }
        on(UIApplication.protectedDataDidBecomeAvailableNotification) { _ in "UNLOCKED (protected data back)" }
        on(UIApplication.didReceiveMemoryWarningNotification) { _ in "memory warning · free \(os_proc_available_memory() / 1_048_576) MB" }
        on(UIApplication.willTerminateNotification) { _ in "will terminate" }
        on(UIDevice.batteryLevelDidChangeNotification) { _ in "battery \(Self.battery())" }
        on(UIDevice.batteryStateDidChangeNotification) { _ in "battery state \(Self.battery())" }
        on(ProcessInfo.thermalStateDidChangeNotification) { _ in "thermal \(Self.thermal())" }
        on(Notification.Name.NSProcessInfoPowerStateDidChange) { _ in "low power \(ProcessInfo.processInfo.isLowPowerModeEnabled)" }
        on(AVAudioSession.interruptionNotification) { note in
            let info = note.userInfo ?? [:]
            let type = (info[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let reason = (info[AVAudioSessionInterruptionReasonKey] as? UInt).flatMap(AVAudioSession.InterruptionReason.init(rawValue:))
            let options = (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
            if type == .ended { PipController.shared.resumeSilentAudio() }
            return "audio interruption \(type == .began ? "BEGAN" : type == .ended ? "ENDED" : "?") · reason \(reason.map { "\($0.rawValue)" } ?? "-") · options \(options)"
        }
        on(AVAudioSession.routeChangeNotification) { note in
            "audio route change \((note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) ?? 0)"
        }
        on(AVAudioSession.silenceSecondaryAudioHintNotification) { note in
            "audio secondary hint \((note.userInfo?[AVAudioSessionSilenceSecondaryAudioHintTypeKey] as? UInt) ?? 0) · other playing \(AVAudioSession.sharedInstance().isOtherAudioPlaying)"
        }
        on(AVAudioSession.mediaServicesWereResetNotification) { _ in "MEDIA SERVICES RESET" }
    }

    private static func logNotificationSettings() async {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        SpikeLog.shared.log("notify", "authorization \(s.authorizationStatus.rawValue) · alert \(s.alertSetting.rawValue) · lockScreen \(s.lockScreenSetting.rawValue) · "
                            + "timeSensitive \(s.timeSensitiveSetting.rawValue) (2 = enabled)")
    }

    // MARK: Helpers

    func log(_ category: String, _ message: String) { SpikeLog.shared.log(category, message) }

    static func appState() -> String {
        switch UIApplication.shared.applicationState {
        case .active: return "active"
        case .inactive: return "inactive"
        case .background: return "background"
        @unknown default: return "?"
        }
    }

    static func battery() -> String {
        let d = UIDevice.current
        let level = d.batteryLevel < 0 ? "?" : String(format: "%.2f", d.batteryLevel)
        let state: String
        switch d.batteryState {
        case .unplugged: state = "unplugged"
        case .charging: state = "charging"
        case .full: state = "full"
        default: state = "unknown"
        }
        return "\(level) \(state)"
    }

    static func thermal() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "?"
        }
    }

    nonisolated static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return s(usage.ru_utime) + s(usage.ru_stime)
    }

    /// This process's own energy so far, in joules: what the kernel bills to the app. The PiP window's composition
    /// belongs to the system and is not in it. nil where the kernel does not count it.
    nonisolated static func taskEnergy() -> Double? {
        var info = task_power_info_v2()
        var count = mach_msg_type_number_t(MemoryLayout<task_power_info_v2>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(task_self_trap(), task_flavor_t(TASK_POWER_INFO_V2), $0, &count)
            }
        }
        guard result == KERN_SUCCESS, info.task_energy > 0 else { return nil }
        return Double(info.task_energy) / 1_000_000_000
    }

    /// The battery percentage powerd knows, through IOKit's IOPS calls (not in the iOS SDK), because UIDevice
    /// rounds to 5 %. Spike only; nil when the sandbox or the symbols say no.
    nonisolated static func powerdPercent() -> Int? {
        guard let io = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let copyInfo = dlsym(io, "IOPSCopyPowerSourcesInfo"),
              let copyList = dlsym(io, "IOPSCopyPowerSourcesList"),
              let describe = dlsym(io, "IOPSGetPowerSourceDescription") else { return nil }
        typealias CopyInfo = @convention(c) () -> Unmanaged<CFTypeRef>?
        typealias CopyList = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
        typealias Describe = @convention(c) (CFTypeRef, CFTypeRef) -> Unmanaged<CFDictionary>?
        guard let info = unsafeBitCast(copyInfo, to: CopyInfo.self)()?.takeRetainedValue(),
              let list = unsafeBitCast(copyList, to: CopyList.self)(info)?.takeRetainedValue() else { return nil }
        for source in list as NSArray {
            if let d = unsafeBitCast(describe, to: Describe.self)(info, source as CFTypeRef)?.takeUnretainedValue() as? [String: Any],
               let now = d["Current Capacity"] as? Int { return now }
        }
        return nil
    }

    nonisolated static func machine() -> String {
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
