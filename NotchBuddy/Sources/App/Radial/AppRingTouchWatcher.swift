#if !APPSTORE
import AppKit
import CoreGraphics
import Foundation
import IOKit
import Synchronization

// Three fingers on the trackpad, from MultitouchSupport — Apple's private
// framework, so not in the App Store build. Every symbol is looked up at run
// time and the feature is simply unavailable when one is missing.
//
// Nothing in this file is `@MainActor`. The frame callback runs on the
// framework's own thread; it touches a Mutex, two atomics and the inbox, and
// that is all. The control side (start, stop, sleep, plug) runs on the main
// queue, through observers that name it.

/// MultitouchSupport's functions, found at run time.
private struct AppRingMTAPI: @unchecked Sendable {
    typealias CreateList = @convention(c) () -> Unmanaged<CFMutableArray>?
    /// device, contacts, count, timestamp, frame. Declared to return an int,
    /// as older headers have it: returning one where void is expected is
    /// harmless, the other way round is not.
    typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?,
                                         Int32, Double, Int32) -> Int32
    typealias Register = @convention(c) (UnsafeMutableRawPointer, Callback) -> Bool
    typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Void
    typealias Stop = @convention(c) (UnsafeMutableRawPointer) -> Void
    typealias IsBuiltIn = @convention(c) (UnsafeMutableRawPointer) -> Bool
    typealias Dimensions = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<Int32>,
                                           UnsafeMutablePointer<Int32>) -> Int32

    let createList: CreateList
    let register: Register
    let unregister: Register
    let start: Start
    let stop: Stop
    let isBuiltIn: IsBuiltIn
    let dimensions: Dimensions?

    static let shared: AppRingMTAPI? = {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_LAZY) else {
            appendAppLog("radial.log", "MultitouchSupport not found — three fingers unavailable")
            return nil
        }
        func find<T>(_ name: String, as type: T.Type) -> T? {
            guard let symbol = dlsym(handle, name) else { return nil }
            return unsafeBitCast(symbol, to: type)
        }
        guard let createList = find("MTDeviceCreateList", as: CreateList.self),
              let register = find("MTRegisterContactFrameCallback", as: Register.self),
              let unregister = find("MTUnregisterContactFrameCallback", as: Register.self),
              let start = find("MTDeviceStart", as: Start.self),
              let stop = find("MTDeviceStop", as: Stop.self),
              let isBuiltIn = find("MTDeviceIsBuiltIn", as: IsBuiltIn.self) else {
            appendAppLog("radial.log", "MultitouchSupport is missing a function — three fingers unavailable")
            return nil
        }
        return AppRingMTAPI(createList: createList, register: register, unregister: unregister,
                            start: start, stop: stop, isBuiltIn: isBuiltIn,
                            dimensions: find("MTDeviceGetSensorSurfaceDimensions", as: Dimensions.self))
    }()
}

/// What the frame callback reads and writes.
private struct AppRingTouchState: Sendable {
    /// One recogniser per device, keyed by its address.
    var recognizers: [UInt: AppRingTapRecognizer] = [:]
    var listensForTaps = false
    var badFrames = 0
    var gaveUp = false
}

private let appRingTouchState = Mutex(AppRingTouchState())

/// The frame callback. A plain function: a C callback is no place for an
/// isolated closure.
private func appRingTouchFrame(_ device: UnsafeMutableRawPointer?, _ data: UnsafeMutableRawPointer?,
                               _ count: Int32, _ timestamp: Double, _ frame: Int32) -> Int32 {
    AppRingTouchWatcher.frame(device: device, data: data, count: Int(count), timestamp: timestamp)
    return 0
}

/// A multitouch device came or went. Runs on the main run loop, where the
/// notification port's source was added.
private func appRingTouchDevicesChanged(_ refcon: UnsafeMutableRawPointer?, _ iterator: io_iterator_t) {
    AppRingTouchWatcher.drain(iterator)
    AppRingTouchWatcher.shared.restart(after: 2)
}

/// Listens to the trackpads while the ring wants three fingers, and only then.
final class AppRingTouchWatcher: @unchecked Sendable {
    static let shared = AppRingTouchWatcher()

    // Guarded by `lock`; the control side only, never the frame callback.
    private let lock = NSLock()
    private var wanted = false
    private var list: CFMutableArray?
    /// The previous list, released one start or stop later: well after the
    /// framework's thread has let go of its devices.
    private var retired: CFMutableArray?
    private var devices: [UnsafeMutableRawPointer] = []
    private var trackpads: Int?
    private var restartGeneration = 0
    private var observers: [NSObjectProtocol] = []
    private var notifyPort: IONotificationPortRef?
    private var plugIterators: [io_iterator_t] = []

    private init() {}

    /// The framework and every function the watcher needs are there.
    var isAvailable: Bool { AppRingMTAPI.shared != nil }

    /// Trackpads connected now (a Magic Mouse is not one). Counted once and
    /// again whenever a device comes or goes.
    var trackpadCount: Int {
        lock.lock()
        defer { lock.unlock() }
        if let trackpads { return trackpads }
        let n = Self.countTrackpads()
        trackpads = n
        return n
    }

    /// From the coordinator, whenever the settings change.
    func update(taps: Bool, clicks: Bool) {
        appRingTouchState.withLock { $0.listensForTaps = taps }
        let want = (taps || clicks) && isAvailable
        lock.lock()
        let was = wanted
        wanted = want
        lock.unlock()
        guard want != was else { return }
        if want {
            installObservers()
            startDevices()
        } else {
            removeObservers()
            stopDevices()
        }
    }

    // MARK: Devices

    private func startDevices() {
        guard let api = AppRingMTAPI.shared else { return }
        lock.lock()
        defer { lock.unlock() }
        guard wanted, list == nil else { return }
        if appRingTouchState.withLock({ $0.gaveUp }) { return }
        guard let made = api.createList()?.takeRetainedValue() else { return }
        var started: [UnsafeMutableRawPointer] = []
        for i in 0..<CFArrayGetCount(made) {
            guard let raw = CFArrayGetValueAtIndex(made, i) else { continue }
            let device = UnsafeMutableRawPointer(mutating: raw)
            guard Self.isTrackpad(device, api: api) else { continue }
            guard api.register(device, appRingTouchFrame) else { continue }
            api.start(device, 0)
            started.append(device)
        }
        list = made
        devices = started
        trackpads = started.count
        appendAppLog("radial.log", "three fingers: watching \(started.count) trackpad(s)")
    }

    private func stopDevices() {
        guard let api = AppRingMTAPI.shared else { return }
        lock.lock()
        for device in devices {
            _ = api.unregister(device, appRingTouchFrame)
            api.stop(device)
        }
        let hadDevices = !devices.isEmpty
        devices = []
        retired = list
        list = nil
        lock.unlock()
        appRingTouchState.withLock { $0.recognizers = [:] }
        AppRingInputTap.setFingers(0)
        if hadDevices { appendAppLog("radial.log", "three fingers: stopped") }
    }

    /// After sleep, a plug, a user switch: the devices are new objects then.
    func restart(after delay: TimeInterval) {
        lock.lock()
        restartGeneration += 1
        let generation = restartGeneration
        lock.unlock()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
            lock.lock()
            let current = generation == restartGeneration && wanted
            trackpads = nil
            lock.unlock()
            guard current else { return }
            stopDevices()
            startDevices()
        }
    }

    private static func isTrackpad(_ device: UnsafeMutableRawPointer, api: AppRingMTAPI) -> Bool {
        var width: Int32 = 0, height: Int32 = 0
        let measured = api.dimensions.map { $0(device, &width, &height) == 0 } ?? false
        return AppRingTouch.isTrackpad(builtIn: api.isBuiltIn(device), surfaceWidth: measured ? width : nil)
    }

    private static func countTrackpads() -> Int {
        guard let api = AppRingMTAPI.shared, let made = api.createList()?.takeRetainedValue() else { return 0 }
        var n = 0
        for i in 0..<CFArrayGetCount(made) {
            guard let raw = CFArrayGetValueAtIndex(made, i) else { continue }
            if isTrackpad(UnsafeMutableRawPointer(mutating: raw), api: api) { n += 1 }
        }
        return n
    }

    // MARK: Frames (the framework's thread)

    /// One frame from one device: the C callback's whole job.
    static func frame(device: UnsafeMutableRawPointer?, data: UnsafeMutableRawPointer?,
                      count: Int, timestamp: Double) {
        let contacts = AppRingContactLayout.contacts(data, count: count)
        let plausible = (0...AppRingContactLayout.maxContacts).contains(count)
            && AppRingTouch.isPlausible(contacts)
        let key = UInt(bitPattern: device)

        enum Outcome { case nothing, fingers(Int), tap(TimeInterval, fingers: Int), giveUp }
        let outcome = appRingTouchState.withLock { s -> Outcome in
            guard !s.gaveUp else { return .nothing }
            guard plausible else {
                s.badFrames += 1
                if s.badFrames >= AppRingTouch.badFrameLimit {
                    s.gaveUp = true
                    return .giveUp
                }
                return .nothing
            }
            s.badFrames = 0
            var r = s.recognizers[key] ?? AppRingTapRecognizer()
            let tap = r.frame(contacts, at: timestamp)
            s.recognizers[key] = r
            if let tap, s.listensForTaps { return .tap(tap, fingers: r.touching) }
            return .fingers(r.touching)
        }

        switch outcome {
        case .nothing:
            return
        case .giveUp:
            AppRingInputTap.setFingers(0)
            appendAppLog("radial.log", "three fingers: frames do not look like MultitouchSupport's — stopped")
            DispatchQueue.main.async { AppRingTouchWatcher.shared.stopDevices() }
        case .fingers(let n):
            AppRingInputTap.setFingers(n)
        case .tap(let length, let n):
            AppRingInputTap.setFingers(n)
            let lastPress = [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown]
                .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }
                .min() ?? .infinity
            guard AppRingTouch.tapStands(length: length, lastButtonPress: lastPress) else {
                // A click with three fingers, or three-finger drag pressing
                // the button: whoever pressed it has it.
                appendAppLog("radial.log", "three-finger tap dropped: a button went down during it")
                return
            }
            let at = CGEvent(source: nil)?.location ?? .zero
            AppRingInbox.post(.press(.trackpadTap, at: at, t: ProcessInfo.processInfo.systemUptime))
        }
    }

    // MARK: Sleep, plugs and users (the main queue)

    private func installObservers() {
        lock.lock()
        let already = !observers.isEmpty
        lock.unlock()
        guard !already else { return }

        let center = NSWorkspace.shared.notificationCenter
        var added: [NSObjectProtocol] = []
        added.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil,
                                        queue: .main) { _ in
            AppRingTouchWatcher.shared.stopDevices()
        })
        added.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                        queue: .main) { _ in
            // The devices come back in their own time; a second try catches
            // a trackpad that was not ready for the first.
            AppRingTouchWatcher.shared.restart(after: 2)
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                AppRingTouchWatcher.shared.restart(after: 0)
            }
        })
        added.append(center.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil,
                                        queue: .main) { _ in
            AppRingTouchWatcher.shared.stopDevices()
        })
        added.append(center.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil,
                                        queue: .main) { _ in
            AppRingTouchWatcher.shared.restart(after: 0.5)
        })

        var iterators: [io_iterator_t] = []
        let port = IONotificationPortCreate(kIOMainPortDefault)
        if let port {
            CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(),
                               .defaultMode)
            for kind in [kIOFirstMatchNotification, kIOTerminatedNotification] {
                var iterator: io_iterator_t = 0
                let status = IOServiceAddMatchingNotification(port, kind, IOServiceMatching("AppleMultitouchDevice"),
                                                              appRingTouchDevicesChanged, nil, &iterator)
                if status == KERN_SUCCESS {
                    // Draining arms the notification; what is there now is
                    // what the first start already found.
                    Self.drain(iterator)
                    iterators.append(iterator)
                }
            }
        }

        lock.lock()
        observers = added
        notifyPort = port
        plugIterators = iterators
        lock.unlock()
    }

    private func removeObservers() {
        lock.lock()
        let old = observers
        let port = notifyPort
        let iterators = plugIterators
        observers = []
        notifyPort = nil
        plugIterators = []
        lock.unlock()
        old.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        iterators.forEach { IOObjectRelease($0) }
        if let port { IONotificationPortDestroy(port) }
    }

    fileprivate static func drain(_ iterator: io_iterator_t) {
        while case let object = IOIteratorNext(iterator), object != 0 {
            IOObjectRelease(object)
        }
    }
}

/// macOS's own three-finger gestures, which share the fingers with the ring.
enum AppRingSystemTrackpad {
    /// The built-in trackpad's domain and the Magic Trackpad's. Either one
    /// having a gesture on is enough to be in the way.
    private static let domains = ["com.apple.AppleMultitouchTrackpad",
                                  "com.apple.driver.AppleBluetoothMultitouch.trackpad"]

    /// Accessibility › Pointer Control › Trackpad Options › Dragging style.
    static var threeFingerDrag: Bool { domains.contains { int("TrackpadThreeFingerDrag", in: $0) == 1 } }

    /// Trackpad › Point & Click › Look up: 2 is "Tap with three fingers".
    static var lookUpOnTap: Bool { domains.contains { int("TrackpadThreeFingerTapGesture", in: $0) == 2 } }

    private static func int(_ key: String, in domain: String) -> Int? {
        CFPreferencesAppSynchronize(domain as CFString)
        return (CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? NSNumber)?.intValue
    }

    static func openTrackpadSettings() {
        open("x-apple.systempreferences:com.apple.Trackpad-Settings.extension")
    }

    static func openPointerControlSettings() {
        open("x-apple.systempreferences:com.apple.preference.universalaccess?Mouse")
    }

    private static func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}
#endif
