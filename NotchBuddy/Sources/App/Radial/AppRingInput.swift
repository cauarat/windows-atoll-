import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Synchronization

// Everything in this file runs off the main actor: the tap's callback on its
// own thread, the Carbon handler wherever Carbon calls it. Nothing here is
// `@MainActor`, and the one way back to the main actor is `AppRingInbox.post`,
// which hops with `DispatchQueue.main` + `MainActor.assumeIsolated`. A closure
// written inside a `@MainActor` type and run on this thread would be a SIGTRAP
// (see CLAUDE.md), which is why the pieces are free functions and plain types.

/// Whether the ring is up, as the tap thread sees it.
private let appRingIsOpen = Atomic<Bool>(false)
/// Fingers on a trackpad right now. The trackpad watcher sets it.
private let appRingFingers = Atomic<Int>(0)
/// When it last did, in uptime nanoseconds: a count the watcher stopped
/// updating must not keep turning clicks into the ring.
private let appRingFingersAt = Atomic<UInt64>(0)
/// Events from the tap and the hot key, in the order they happened.
private let appRingInbox = Mutex<[AppRingTapEvent]>([])

/// What the input layer tells the coordinator.
enum AppRingTapEvent: Sendable {
    case press(AppRingTriggerSource, at: CGPoint, t: TimeInterval)
    case release(AppRingTriggerSource, at: CGPoint, t: TimeInterval)
    /// The tap is running: Accessibility is there and working.
    case started
    /// The tap could not be created: Accessibility is missing or stale.
    case failed
    /// macOS turned the tap off for being slow and it was turned back on.
    /// Whatever it held has been let go, so a held ring cannot stay held.
    case reset
}

/// The way from the input threads to the main actor. Ordered, and one hop per
/// burst rather than one `Task` per event.
enum AppRingInbox {
    static func post(_ event: AppRingTapEvent) {
        let first = appRingInbox.withLock { q -> Bool in
            q.append(event)
            return q.count == 1
        }
        guard first else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { AppRingCoordinator.shared.drainInput() }
        }
    }

    static func take() -> [AppRingTapEvent] {
        appRingInbox.withLock { q in
            let out = q
            q.removeAll()
            return out
        }
    }
}

/// What the tap listens for. Built on the main actor from the settings.
struct AppRingInputConfig: Equatable, Sendable {
    var middle = false
    /// 3 or 4, when a side button opens the ring too.
    var sideButton: Int64?
    /// The shortcut, when it is one only the tap can see (⌥ or ⌥⇧ alone).
    var keyCode: UInt16?
    /// Its modifiers, as `CGEventFlags` raw bits.
    var keyFlags: UInt64 = 0
    var threeFingerClick = false
    /// Processes whose windows keep their middle click.
    var passThroughPIDs: Set<pid_t> = []

    var mask: CGEventMask {
        var m: CGEventMask = 0
        func add(_ t: CGEventType) { m |= CGEventMask(1) << CGEventMask(t.rawValue) }
        if middle || sideButton != nil {
            add(.otherMouseDown); add(.otherMouseUp); add(.otherMouseDragged)
        }
        if keyCode != nil {
            add(.keyDown); add(.keyUp)
        }
        if threeFingerClick {
            add(.leftMouseDown); add(.leftMouseUp); add(.leftMouseDragged)
        }
        return m
    }

    var isEmpty: Bool { mask == 0 }

    static let modifierBits: UInt64 = CGEventFlags.maskCommand.rawValue | CGEventFlags.maskControl.rawValue
        | CGEventFlags.maskAlternate.rawValue | CGEventFlags.maskShift.rawValue

    /// `NSEvent.ModifierFlags` raw bits, as Settings records them, in CGEventFlags' terms.
    static func cgFlags(fromNSFlags flags: UInt) -> UInt64 {
        let mods = NSEvent.ModifierFlags(rawValue: flags)
        var out: UInt64 = 0
        if mods.contains(.command) { out |= CGEventFlags.maskCommand.rawValue }
        if mods.contains(.control) { out |= CGEventFlags.maskControl.rawValue }
        if mods.contains(.option)  { out |= CGEventFlags.maskAlternate.rawValue }
        if mods.contains(.shift)   { out |= CGEventFlags.maskShift.rawValue }
        return out
    }
}

/// The ring's event tap: one, at the session level, listening only for what
/// the settings ask for. No trigger turned on means no tap and no thread.
///
/// A filtering tap rather than a global monitor because a monitor cannot
/// swallow: the middle click would open the ring *and* open a link in a new
/// tab underneath. Swallowing needs Accessibility.
///
/// Annotated, so each press says which process it was going to: that is how
/// the pass-through list lets a browser keep its middle click.
final class AppRingInputTap: @unchecked Sendable {
    static let shared = AppRingInputTap()

    private let lock = NSLock()
    private var session: AppRingTapSession?

    static func setRingOpen(_ open: Bool) { appRingIsOpen.store(open, ordering: .relaxed) }
    static func setFingers(_ count: Int) {
        appRingFingers.store(count, ordering: .relaxed)
        appRingFingersAt.store(DispatchTime.now().uptimeNanoseconds, ordering: .relaxed)
    }

    /// Starts, reconfigures or stops the tap. A change that keeps the same
    /// events only swaps the rules; one that changes them builds a new tap.
    func apply(_ config: AppRingInputConfig) {
        lock.lock()
        defer { lock.unlock() }
        if let s = session {
            // Same events: swap the rules. A tap that failed stays failed
            // until `restart()` — trying again on every settings change only
            // fills the log; trust coming back is what retries.
            if s.mask == config.mask {
                s.update(config)
                return
            }
            s.stop()
            session = nil
        }
        guard !config.isEmpty else { return }
        let s = AppRingTapSession(config: config)
        session = s
        s.start()
    }

    /// Builds the tap again with the same settings: after Accessibility came
    /// back, or after the system refused it once.
    func restart() {
        lock.lock()
        let config = session?.config
        session?.stop()
        session = nil
        lock.unlock()
        if let config { apply(config) }
    }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return session?.isRunning ?? false
    }
}

/// One tap, on its own thread with its own run loop. A new configuration that
/// changes the events gets a new session, so two taps never share state.
final class AppRingTapSession: @unchecked Sendable {

    /// What the callback reads on every event: the settings and the gate.
    private struct Rules: Sendable {
        var config: AppRingInputConfig
        var gate = AppRingButtonGate()
    }

    let mask: CGEventMask
    private let state: Mutex<Rules>

    // The tap's own plumbing, guarded by `lock`. Kept out of the mutex
    // because CF types are not Sendable.
    private let lock = NSLock()
    private var port: CFMachPort?
    private var loop: CFRunLoop?
    private var stopped = false
    private var running = false
    private var failed = false

    init(config: AppRingInputConfig) {
        mask = config.mask
        state = Mutex(Rules(config: config))
    }

    var config: AppRingInputConfig { state.withLock { $0.config } }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    var isAlive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !stopped && !failed
    }

    func update(_ config: AppRingInputConfig) {
        state.withLock { $0.config = config }
    }

    func start() {
        let thread = Thread { [self] in self.run() }
        thread.name = "fr.notchy.ring.input"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() {
        lock.lock()
        stopped = true
        let port = self.port
        let loop = self.loop
        lock.unlock()
        if let port { CGEvent.tapEnable(tap: port, enable: false) }
        if let loop { CFRunLoopStop(loop) }
    }

    private func run() {
        guard let port = CGEvent.tapCreate(
            tap: .cgAnnotatedSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask,
            callback: appRingTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            // Authoritative, whatever `AXIsProcessTrusted` claims: the two
            // disagree for a while after the permission is revoked, and for
            // good after an update voids a grant System Settings still shows.
            lock.lock()
            failed = true
            lock.unlock()
            appendAppLog("radial.log", "tapCreate returned nil — not trusted")
            AppRingInbox.post(.failed)
            return
        }
        let loop = CFRunLoopGetCurrent()
        lock.lock()
        let alreadyStopped = stopped
        if !alreadyStopped {
            self.port = port
            self.loop = loop
            running = true
        }
        lock.unlock()
        guard !alreadyStopped else {
            CFMachPortInvalidate(port)
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(loop, source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        appendAppLog("radial.log", "tap running (mask \(String(mask, radix: 16)))")
        AppRingInbox.post(.started)

        CFRunLoopRun()

        CFRunLoopRemoveSource(loop, source, .commonModes)
        CFMachPortInvalidate(port)
        lock.lock()
        running = false
        self.port = nil
        self.loop = nil
        lock.unlock()
        appendAppLog("radial.log", "tap stopped")
    }

    /// The callback. Constant time: a lock, the gate, maybe one append.
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            state.withLock { $0.gate.reset() }
            lock.lock()
            let port = self.port
            lock.unlock()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            appendAppLog("radial.log", "tap re-enabled after \(type.rawValue)")
            AppRingInbox.post(.reset)
            return nil
        }

        let open = appRingIsOpen.load(ordering: .relaxed)
        let now = ProcessInfo.processInfo.systemUptime

        switch type {
        case .otherMouseDown, .otherMouseUp, .otherMouseDragged:
            let button = event.getIntegerValueField(.mouseEventButtonNumber)
            let pid = pid_t(truncatingIfNeeded: event.getIntegerValueField(.eventTargetUnixProcessID))
            let location = event.location
            let (source, decision) = state.withLock { s -> (AppRingTriggerSource?, AppRingButtonGate.Decision) in
                let source: AppRingTriggerSource?
                if button == 2 && s.config.middle {
                    source = .middle
                } else if let side = s.config.sideButton, button == side {
                    source = .side
                } else {
                    source = nil
                }
                guard source != nil || s.gate.owns(button) else { return (nil, .pass) }
                switch type {
                case .otherMouseDown:
                    return (source, s.gate.triggerDown(button, ringOpen: open,
                                                       passThrough: s.config.passThroughPIDs.contains(pid)))
                case .otherMouseUp:
                    return (source, s.gate.up(button))
                default:
                    return (source, s.gate.dragged(button))
                }
            }
            guard case .swallow(let report) = decision else { return pass }
            if report, let source {
                if type == .otherMouseDown {
                    AppRingInbox.post(.press(source, at: location, t: now))
                } else if type == .otherMouseUp {
                    AppRingInbox.post(.release(source, at: location, t: now))
                }
            }
            return nil

        case .keyDown, .keyUp:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags.rawValue & AppRingInputConfig.modifierBits
            let location = event.location
            let decision = state.withLock { s -> AppRingButtonGate.Decision in
                guard let key = s.config.keyCode, code == Int64(key) else { return .pass }
                let id = 1_000 + code
                if type == .keyDown {
                    // The key with exactly its modifiers opens the ring; a
                    // repeat of a key already held is swallowed quietly.
                    if s.gate.owns(id) { return .swallow(report: false) }
                    guard flags == s.config.keyFlags else { return .pass }
                    return s.gate.triggerDown(id, ringOpen: open, passThrough: false)
                }
                return s.gate.up(id)
            }
            guard case .swallow(let report) = decision else { return pass }
            if report {
                AppRingInbox.post(type == .keyDown ? .press(.shortcut, at: location, t: now)
                                                   : .release(.shortcut, at: location, t: now))
            }
            return nil

        case .leftMouseDown, .leftMouseUp, .leftMouseDragged:
            let fingers = appRingFingers.load(ordering: .relaxed)
            let countedAt = appRingFingersAt.load(ordering: .relaxed)
            let age = Double(DispatchTime.now().uptimeNanoseconds &- countedAt) / 1_000_000_000
            let location = event.location
            let decision = state.withLock { s -> AppRingButtonGate.Decision in
                switch type {
                case .leftMouseDown:
                    guard s.config.threeFingerClick,
                          AppRingTouch.isThreeFingerClick(fingers: fingers, age: age) else { return .pass }
                    return s.gate.triggerDown(0, ringOpen: open, passThrough: false)
                case .leftMouseUp:
                    return s.gate.up(0)
                default:
                    return s.gate.dragged(0)
                }
            }
            guard case .swallow(let report) = decision else { return pass }
            if report {
                if type == .leftMouseDown {
                    AppRingInbox.post(.press(.trackpadClick, at: location, t: now))
                } else if type == .leftMouseUp {
                    AppRingInbox.post(.release(.trackpadClick, at: location, t: now))
                }
            }
            return nil

        default:
            return pass
        }
    }
}

/// A plain function: a C callback is no place for an isolated closure.
private func appRingTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let session = Unmanaged<AppRingTapSession>.fromOpaque(refcon).takeUnretainedValue()
    return session.handle(type: type, event: event)
}

// MARK: - The shortcut, when Carbon can take it

/// The ring's shortcut, registered with Carbon when it holds ⌘ or ⌃ — the
/// shortcuts macOS still lets a hot key take, and which then need no
/// Accessibility and keep working in password fields. ⌥ or ⌥⇧ alone go
/// through the tap instead (`AppRingInputConfig.keyCode`): macOS 15 never
/// fires a hot key like that.
@MainActor
final class AppRingHotKey {
    static let shared = AppRingHotKey()

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    private init() {}

    /// False when the system refused it: another app holds the same keys.
    @discardableResult
    func update(enabled: Bool, flags: UInt, code: UInt16) -> Bool {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
        guard enabled else { return true }
        guard installHandler() else { return false }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: appRingHotKeySignature, id: 1)
        let status = RegisterEventHotKey(UInt32(code), CloseHotKey.carbonModifiers(from: flags), id,
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        hotKeyRef = ref
        return true
    }

    private func installHandler() -> Bool {
        if handlerRef != nil { return true }
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let status = InstallEventHandler(GetApplicationEventTarget(), appRingHotKeyHandler,
                                         specs.count, &specs, nil, &handlerRef)
        return status == noErr
    }
}

/// 'NBRG'.
private let appRingHotKeySignature: OSType = 0x4E42_5247

private func appRingHotKeyHandler(_ next: EventHandlerCallRef?, _ event: EventRef?,
                                  _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    var id = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                   EventParamType(typeEventHotKeyID), nil,
                                   MemoryLayout<EventHotKeyID>.size, nil, &id)
    guard status == noErr, id.signature == appRingHotKeySignature else {
        return OSStatus(eventNotHandledErr)
    }
    let at = CGEvent(source: nil)?.location ?? .zero
    let now = ProcessInfo.processInfo.systemUptime
    if GetEventKind(event) == UInt32(kEventHotKeyPressed) {
        AppRingInbox.post(.press(.shortcut, at: at, t: now))
    } else {
        AppRingInbox.post(.release(.shortcut, at: at, t: now))
    }
    return noErr
}
