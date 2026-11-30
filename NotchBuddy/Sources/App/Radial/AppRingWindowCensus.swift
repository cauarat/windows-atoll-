import AppKit
import ApplicationServices

#if !APPSTORE
/// The window server's number for an Accessibility window. Private, and the
/// only way from one to the other: what lets a window's preview be captured
/// and its browser tabs be told apart. Every window switcher on the Mac uses it.
@_silgen_name("_AXUIElementGetWindow")
private func axWindowNumber(_ element: AXUIElement, _ number: UnsafeMutablePointer<CGWindowID>) -> AXError
#endif

/// Counts the windows of the apps on the ring, each time it opens.
///
/// Off the main thread and on nobody's actor: Accessibility answers at the
/// pace of the app asked, and a busy app must cost the ring nothing but its
/// own number arriving late. Each app is asked once, concurrently, with a
/// short timeout; what it says goes to the ring as soon as it is known, and
/// a browser's tabs follow when its script answers. Nothing here runs while
/// the ring is closed.
///
/// Accessibility only lists the windows of the current Space (and the
/// minimised ones): a window on another Space is not counted, unless a
/// browser's script lists it as a window full of tabs.
final class AppRingWindowCensus: @unchecked Sendable {
    static let shared = AppRingWindowCensus()

    struct App: Sendable {
        /// The ring item's id.
        let id: String
        let bundleID: String
        let pids: [pid_t]
    }

    /// The windows found at the last opening, by `AppRingWindow.id`, so the
    /// one chosen can be raised after the ring is gone.
    private struct Found {
        let element: AXUIElement
        let pid: pid_t
    }

    private let lock = NSLock()
    private var generation = 0
    private var found: [String: Found] = [:]
    private let axQueue = DispatchQueue(label: "com.cauarati.Notchy.ring.windows", qos: .userInitiated,
                                        attributes: .concurrent)

    private init() {}

    /// Asks every app in `apps` for its windows. `tabs`: browsers that may be
    /// scripted list their tabs instead.
    func take(_ apps: [App], generation g: Int, tabs: Bool) {
        lock.withLock {
            generation = g
            found.removeAll()
        }
        for app in apps {
            axQueue.async { self.census(app, generation: g, tabs: tabs) }
        }
    }

    private func census(_ app: App, generation g: Int, tabs: Bool) {
        var facts: [AppRingAXWindow] = []
        var elements: [(AXUIElement, pid_t)] = []
        for pid in app.pids {
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root, 0.15)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &value) == .success,
                  let windows = value as? [AXUIElement] else { continue }
            for w in windows {
                AXUIElementSetMessagingTimeout(w, 0.15)
                facts.append(Self.describe(w))
                elements.append((w, pid))
            }
        }
        let list = AppRingWindows.windows(facts, app: app.id)
        var frames: [String: CGRect] = [:]
        lock.withLock {
            guard generation == g else { return }
            // `windows(_:app:)` keeps the order it was given among those that
            // qualify, so each id is found again by walking the same list.
            for (i, f) in facts.enumerated() where AppRingWindows.qualifies(f) {
                let id = "w" + (f.windowNumber.map(String.init) ?? "\(app.id).\(i)")
                found[id] = Found(element: elements[i].0, pid: elements[i].1)
                frames[id] = f.frame
            }
        }
        deliver(app.id, list, generation: g)

        if tabs, let dialect = AppRingWindows.browsers[app.bundleID] {
            let frames = frames
            AppRingBrowserTabs.shared.list(bundleID: app.bundleID, dialect: dialect) { script in
                guard let script else { return }
                let merged = AppRingWindows.tabs(script: script, windows: list, frames: frames,
                                                 numbered: dialect == .safari, app: app.id)
                self.deliver(app.id, merged, generation: g)
            }
        }
    }

    private func deliver(_ id: String, _ windows: [AppRingWindow], generation g: Int) {
        guard lock.withLock({ generation == g }) else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                AppRingController.shared.windowsArrived(id, windows, generation: g)
            }
        }
    }

    /// One round trip per window for everything the rules need.
    private static func describe(_ w: AXUIElement) -> AppRingAXWindow {
        let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXMinimizedAttribute,
                     kAXPositionAttribute, kAXSizeAttribute] as CFArray
        var values: CFArray?
        var out = AppRingAXWindow(role: "", subrole: "")
        guard AXUIElementCopyMultipleAttributeValues(w, names, AXCopyMultipleAttributeOptions(), &values) == .success,
              let list = values as? [AnyObject], list.count == 6 else { return out }
        out.role = list[0] as? String ?? ""
        out.subrole = list[1] as? String ?? ""
        out.title = list[2] as? String ?? ""
        out.minimized = (list[3] as? Bool) ?? false
        var origin = CGPoint.zero
        var size = CGSize.zero
        if CFGetTypeID(list[4]) == AXValueGetTypeID() {
            AXValueGetValue(list[4] as! AXValue, .cgPoint, &origin)   // swiftlint:disable:this force_cast
        }
        if CFGetTypeID(list[5]) == AXValueGetTypeID() {
            AXValueGetValue(list[5] as! AXValue, .cgSize, &size)      // swiftlint:disable:this force_cast
        }
        out.frame = CGRect(origin: origin, size: size)
        #if !APPSTORE
        var number: CGWindowID = 0
        if axWindowNumber(w, &number) == .success, number != 0 { out.windowNumber = number }
        #endif
        return out
    }

    // MARK: The Dock's badges

    /// What each app has waiting, as its Dock icon says it: the Dock's items
    /// carry their badge's text (`AXStatusLabel`) and the app they open
    /// (`AXURL`). Only apps the Dock shows have one — which is every app
    /// that is running, and those kept in the Dock.
    func dockBadges(generation g: Int) {
        lock.withLock {
            if g > generation {
                generation = g
                found.removeAll()
            }
        }
        axQueue.async {
            guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
            else { return }
            let root = AXUIElementCreateApplication(dock.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.15)
            var labels: [String: String] = [:]
            for list in Self.children(root) where Self.string(list, kAXRoleAttribute) == kAXListRole {
                for item in Self.children(list) {
                    guard let label = Self.string(item, "AXStatusLabel"), !label.isEmpty else { continue }
                    var url: CFTypeRef?
                    guard AXUIElementCopyAttributeValue(item, kAXURLAttribute as CFString, &url) == .success,
                          let appURL = url as? URL,
                          let id = Bundle(url: appURL)?.bundleIdentifier else { continue }
                    labels[id] = label
                }
            }
            guard self.lock.withLock({ self.generation == g }) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    AppRingController.shared.notificationsArrived(labels, generation: g)
                }
            }
        }
    }

    private static func children(_ e: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }

    private static func string(_ e: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    // MARK: Raising

    /// Brings one window forward: back from the Dock if it was minimised,
    /// raised over its app's others, made its app's main window. False when
    /// it is not known any more (closed, or found at an older opening).
    @discardableResult
    func raise(windowID: String) -> Bool {
        guard let f = lock.withLock({ found[windowID] }) else { return false }
        let w = f.element
        AXUIElementSetMessagingTimeout(w, 0.25)
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &value) == .success,
           (value as? Bool) == true {
            AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
        let raised = AXUIElementPerformAction(w, kAXRaiseAction as CFString) == .success
        let app = AXUIElementCreateApplication(f.pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        return raised
    }

    /// The process a known window belongs to.
    func pid(windowID: String) -> pid_t? { lock.withLock { found[windowID]?.pid } }
}

/// A browser's tabs, through its own scripting (Apple Events).
///
/// One serial queue: NSAppleScript is safe on one thread at a time, and a
/// browser asked twice at once only answers slower. The permission is never
/// asked for from here — a system prompt under the ring would be a prompt
/// nobody can answer — only from Settings (`ask(bundleID:)`); here a browser
/// that has not been allowed is simply counted by its windows.
final class AppRingBrowserTabs: @unchecked Sendable {
    static let shared = AppRingBrowserTabs()

    enum Permission: Sendable { case granted, denied, notAsked, notRunning }

    private let queue = DispatchQueue(label: "com.cauarati.Notchy.ring.tabs", qos: .userInitiated)
    private var scripts: [String: NSAppleScript] = [:]

    private init() {}

    /// Whether Notchy may script `bundleID`. `ask`: put up the system prompt
    /// if the user has not been asked yet. Blocks: never on the main thread.
    static func permission(_ bundleID: String, ask: Bool) -> Permission {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let desc = target.aeDesc else { return .notRunning }
        switch AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask) {
        case 0: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(procNotFound): return .notRunning
        default: return .notAsked
        }
    }

    /// From Settings: asks, then answers on the main thread.
    func ask(bundleID: String, then done: @escaping @MainActor @Sendable (Permission) -> Void) {
        queue.async {
            let answer = Self.permission(bundleID, ask: true)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(answer) } }
        }
    }

    /// From Settings, without asking.
    func check(_ bundleIDs: [String], then done: @escaping @MainActor @Sendable ([String: Permission]) -> Void) {
        queue.async {
            var out: [String: Permission] = [:]
            for id in bundleIDs { out[id] = Self.permission(id, ask: false) }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(out) } }
        }
    }

    /// The browser's windows and their tabs, or nil when it may not be
    /// scripted or did not answer within a second. `done` runs on this
    /// object's queue.
    func list(bundleID: String, dialect: AppRingWindows.Dialect,
              done: @escaping @Sendable ([AppRingScriptWindow]?) -> Void) {
        queue.async {
            guard Self.permission(bundleID, ask: false) == .granted,
                  let script = self.script(bundleID, dialect) else { return done(nil) }
            var error: NSDictionary?
            let result = script.executeAndReturnError(&error)
            if let error {
                appendAppLog("radial.log", "tabs of \(bundleID): \(error[NSAppleScript.errorNumber] ?? "?")")
                return done(nil)
            }
            done(Self.parse(result))
        }
    }

    /// Shows tab `index` of the browser's window `window` and brings that
    /// window to the front of the browser's own. `done` runs on the main
    /// thread, once the browser has answered, so the window can be raised
    /// and the app activated after it.
    func select(bundleID: String, dialect: AppRingWindows.Dialect, window: String, index: Int,
                done: @escaping @MainActor @Sendable () -> Void) {
        queue.async {
            let tell = "tell application id \"\(Self.quoted(bundleID))\""
            // A number in Safari and Chrome; text in some others, quoted as
            // text: it is the browser's word, not ours.
            let window = Int(window).map(String.init) ?? "\"\(Self.quoted(window))\""
            let body: String
            switch dialect {
            case .safari:
                body = """
                    if miniaturized of window id \(window) then set miniaturized of window id \(window) to false
                    set current tab of window id \(window) to tab \(index) of window id \(window)
                    set index of window id \(window) to 1
                """
            case .chromium:
                body = """
                    if minimized of window id \(window) then set minimized of window id \(window) to false
                    set active tab index of window id \(window) to \(index)
                    set index of window id \(window) to 1
                """
            }
            let source = "with timeout of 2 seconds\n\(tell)\n\(body)\nend tell\nend timeout"
            var error: NSDictionary?
            _ = NSAppleScript(source: source)?.executeAndReturnError(&error)
            if let error {
                appendAppLog("radial.log", "select tab in \(bundleID): \(error[NSAppleScript.errorNumber] ?? "?")")
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { done() } }
        }
    }

    /// An AppleScript string literal's inside.
    static func quoted(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Compiled once per browser: the first compile loads AppleScript itself
    /// and costs a quarter of a second.
    private func script(_ bundleID: String, _ dialect: AppRingWindows.Dialect) -> NSAppleScript? {
        let quoted = Self.quoted
        if let s = scripts[bundleID] { return s }
        let (mini, current, title) = dialect == .safari
            ? ("miniaturized", "index of current tab", "name")
            : ("minimized", "active tab index", "title")
        // Each window on its own `try`, so one that cannot say (a window
        // being closed) costs its tabs and not the rest.
        let source = """
            with timeout of 1 seconds
            tell application id "\(quoted(bundleID))"
                set out to {}
                repeat with w in windows
                    try
                        set end of out to {id of w, \(mini) of w, visible of w, bounds of w, \(current) of w, \(title) of tabs of w, URL of tabs of w}
                    end try
                end repeat
                return out
            end tell
            end timeout
            """
        guard let s = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        guard s.compileAndReturnError(&error) else { return nil }
        scripts[bundleID] = s
        return s
    }

    static func parse(_ d: NSAppleEventDescriptor) -> [AppRingScriptWindow] {
        guard d.numberOfItems > 0 else { return [] }
        var out: [AppRingScriptWindow] = []
        for i in 1...d.numberOfItems {
            guard let w = d.atIndex(i), w.numberOfItems >= 7, let idDesc = w.atIndex(1) else { continue }
            let id = idDesc.descriptorType == typeSInt32 || idDesc.descriptorType == typeSInt64
                ? String(idDesc.int32Value) : (idDesc.stringValue ?? "")
            var window = AppRingScriptWindow(id: id)
            window.minimized = w.atIndex(2)?.booleanValue ?? false
            window.visible = w.atIndex(3)?.booleanValue ?? true
            if let b = w.atIndex(4), b.numberOfItems == 4 {
                let v = (1...4).map { CGFloat(b.atIndex($0)?.int32Value ?? 0) }
                window.bounds = CGRect(x: v[0], y: v[1], width: v[2] - v[0], height: v[3] - v[1])
            }
            window.current = Int(w.atIndex(5)?.int32Value ?? 1)
            let titles = w.atIndex(6)
            let urls = w.atIndex(7)
            let n = titles?.numberOfItems ?? 0
            if n > 0 {
                for k in 1...n {
                    window.tabs.append(.init(title: titles?.atIndex(k)?.stringValue ?? "",
                                             url: urls?.atIndex(k)?.stringValue ?? ""))
                }
            }
            out.append(window)
        }
        return out
    }
}
