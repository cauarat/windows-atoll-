#if !APPSTORE

import AppKit

/// Jarvis's page on this Mac, when he himself runs on another machine.
///
/// Asked for his window (`/api/mostrar`), he puts it in front on the machine he
/// runs on. From a server he does not reach this screen, while the browser he
/// used here is still where his page and the work account are. So the same is
/// done from here, through the debugging port that browser always opens, and
/// that only this machine can speak to.
///
/// It only shows. No other tab is read or touched, and the page is taken to a
/// client by the address it already understands.
struct JarvisWindow: Sendable {
    let base: URL
    var port = 9223
    var folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-chrome")
    /// One folder keeps several people's browsers; this one is the work account's.
    var profile = "Default"

    /// Until the page is where it was sent to.
    private static let patience: TimeInterval = 10
    /// A page still holding the address after this is from before it knew any.
    private static let ignored: TimeInterval = 2.5

    // MARK: - What can be told without a browser

    static func isHere(_ base: URL) -> Bool {
        ["127.0.0.1", "localhost", "::1", "[::1]"].contains(base.host?.lowercased() ?? "")
    }

    struct Tab: Equatable, Sendable { let id: String, socket: URL }

    static func tabs(_ data: Data) -> [[String: Any]]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
    }

    /// His page among the browser's tabs, the one used last first: Chrome lists
    /// them in that order.
    static func page(of base: URL, in tabs: [[String: Any]]) -> Tab? {
        func door(_ u: URL) -> Int { u.port ?? (u.scheme == "https" ? 443 : 80) }
        for t in tabs where t["type"] as? String == "page" {
            guard let u = (t["url"] as? String).flatMap(URL.init(string:)), u.scheme == base.scheme,
                  u.host?.lowercased() == base.host?.lowercased(), door(u) == door(base),
                  ["", "/", "/index.html"].contains(u.path), let tab = Self.tab(t) else { continue }
            return tab
        }
        return nil
    }

    private static func tab(_ t: [String: Any]) -> Tab? {
        guard let id = t["id"] as? String, let socket = (t["webSocketDebuggerUrl"] as? String).flatMap(URL.init(string:)) else { return nil }
        return Tab(id: id, socket: socket)
    }

    static func address(_ base: URL, at place: String) -> URL {
        var a = URLComponents(url: base, resolvingAgainstBaseURL: true)
        if a?.path.isEmpty == true { a?.path = "/" }
        a?.fragment = place.isEmpty ? nil : place
        return a?.url ?? base
    }

    // MARK: - Showing it

    /// In front of everything and at `place`, folded away, closed, or with the
    /// whole browser closed. False: there is no such browser here, or it did
    /// not answer, and the address still has to be opened some other way.
    func show(at place: String) async -> Bool {
        guard FileManager.default.fileExists(atPath: folder.path) else { return false }
        if await tabs() == nil {
            guard await launch() else { return false }
        }
        guard let open = await tabs() else { return false }
        let old = Self.page(of: base, in: open)
        if let old {
            await bringForward(old)
            if await go(old, to: place, sent: false) { return true }
        }
        // None, or one that does not wake: a new one beside it.
        guard let new = await newTab(at: place, window: !open.contains { $0["type"] as? String == "page" }) else { return false }
        await bringForward(new)
        return await go(new, to: place, sent: true)
    }

    private func tabs() async -> [[String: Any]]? { await ask("/json/list").flatMap(Self.tabs) }

    private func ask(_ path: String) async -> Data? {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { return nil }
        let r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
        guard let (data, answer) = try? await URLSession.shared.data(for: r), (answer as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// The browser itself, for what is not about one page.
    private func browser() async -> Wire? {
        guard let data = await ask("/json/version"),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let url = (o["webSocketDebuggerUrl"] as? String).flatMap(URL.init(string:)) else { return nil }
        return Wire(url, for: 5)
    }

    /// Opened as Jarvis opens it, on the work account and with the tabs it had.
    private func launch() async -> Bool {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") else { return false }
        let how = NSWorkspace.OpenConfiguration()
        // His own browser may be open: this is another one, with its own folder.
        how.createsNewApplicationInstance = true
        how.arguments = ["--remote-debugging-port=\(port)", "--user-data-dir=\(folder.path)", "--profile-directory=\(profile)",
                         "--no-first-run", "--no-default-browser-check", "--disable-background-timer-throttling",
                         "--disable-renderer-backgrounding", "--disable-backgrounding-occluded-windows",
                         "--disable-features=CalculateNativeWinOcclusion,IntensiveWakeUpThrottling", "--restore-last-session"]
        guard (try? await NSWorkspace.shared.openApplication(at: app, configuration: how)) != nil else { return false }
        let start = Date()
        var last = -1
        // The tabs of last time come back one by one, his among them.
        while Date().timeIntervalSince(start) < 20 {
            let now = await tabs()?.filter { $0["type"] as? String == "page" }.count ?? -1
            if now > 0, now == last { return true }
            last = now
            try? await Task.sleep(nanoseconds: 700_000_000)
        }
        return last >= 0
    }

    private func newTab(at place: String, window: Bool) async -> Tab? {
        guard let wire = await browser() else { return nil }
        defer { wire.close() }
        let made = try? await wire.ask("Target.createTarget", ["url": Self.address(base, at: place).absoluteString, "newWindow": window])
        guard let id = made?["targetId"] as? String else { return nil }
        return await tabs()?.first { $0["id"] as? String == id }.flatMap(Self.tab)
    }

    /// Its window out of the Dock, its tab in front in it, and that browser in
    /// front of the other apps.
    private func bringForward(_ tab: Tab) async {
        if let wire = await browser() {
            defer { wire.close() }
            if let w = try? await wire.ask("Browser.getWindowForTarget", ["targetId": tab.id]), let id = w["windowId"] as? Int,
               (w["bounds"] as? [String: Any])?["windowState"] as? String == "minimized" {
                _ = try? await wire.ask("Browser.setWindowBounds", ["windowId": id, "bounds": ["windowState": "normal"]])
            }
            _ = try? await wire.ask("Target.activateTarget", ["targetId": tab.id])
            // By its number: his own browser is the same app, with the same name.
            let all = (try? await wire.ask("SystemInfo.getProcessInfo"))?["processInfo"] as? [[String: Any]] ?? []
            if let pid = all.first(where: { $0["type"] as? String == "browser" })?["id"] as? Int { await Self.activate(pid_t(pid)) }
        }
    }

    @MainActor private static func activate(_ pid: pid_t) async {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        if app.isHidden { app.unhide() }
        // The island takes no focus, and macOS lets go of it only for an app
        // that is named by the one in front, or asked for twice.
        for _ in 0..<5 {
            app.activate(options: [.activateAllWindows])
            try? await Task.sleep(nanoseconds: 120_000_000)
            if app.isActive { return }
        }
    }

    /// The page wipes the address as soon as it has read it, and that is how it
    /// is known to be there.
    private func go(_ tab: Tab, to place: String, sent: Bool) async -> Bool {
        guard let wire = Wire(tab.socket, for: Self.patience) else { return false }
        defer { wire.close() }
        var asked: Date? = sent ? Date() : nil, reloaded = false
        let start = Date()
        while Date().timeIntervalSince(start) < Self.patience {
            guard let now = try? await wire.value("[location.href, document.readyState === 'complete', location.hash]") as? [Any],
                  now.count == 3, let href = now[0] as? String else {
                // Between two pages, or the time is up.
                guard wire.isOpen else { return false }
                try? await Task.sleep(nanoseconds: 200_000_000)
                continue
            }
            let ready = now[1] as? Bool ?? false, left = now[2] as? String ?? ""
            if href.hasPrefix("chrome-error:") {
                // He is away. Once more, and then his own page saying so is
                // what there is to see, here or in any other browser.
                if reloaded { return ready }
                _ = try? await wire.ask("Page.navigate", ["url": Self.address(base, at: place).absoluteString])
                asked = Date(); reloaded = true
            } else if ready {
                if place.isEmpty { return true }
                if let asked {
                    if left.isEmpty { return true }
                    if !reloaded, Date().timeIntervalSince(asked) > Self.ignored {
                        _ = try? await wire.ask("Page.reload")
                        reloaded = true
                    }
                } else {
                    _ = try? await wire.value("location.hash = \(Self.quoted(place))")
                    asked = Date()
                }
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return false
    }

    static func quoted(_ s: String) -> String {
        (try? JSONSerialization.data(withJSONObject: s, options: .fragmentsAllowed)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }
}

/// One conversation with that browser: a question, its answer, the next one.
private final class Wire {
    enum Failure: Error { case refused, closed }

    private let task: URLSessionWebSocketTask
    private let limit: Task<Void, Never>
    private var count = 0

    /// Nothing answers for a page that hangs, so the whole of it has an end.
    init?(_ url: URL, for seconds: TimeInterval) {
        guard ["127.0.0.1", "localhost"].contains(url.host ?? "") else { return nil }
        let task = URLSession.shared.webSocketTask(with: url)
        task.maximumMessageSize = 4 << 20
        self.task = task
        limit = Task.detached {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            task.cancel(with: .goingAway, reason: nil)
        }
        task.resume()
    }

    var isOpen: Bool { task.state == .running && task.closeCode == .invalid }

    func close() {
        limit.cancel()
        task.cancel(with: .normalClosure, reason: nil)
    }

    func ask(_ method: String, _ params: [String: Any] = [:]) async throws -> [String: Any] {
        count += 1
        let id = count
        let question = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params])
        try await task.send(.string(String(decoding: question, as: UTF8.self)))
        while true {
            let data: Data
            switch try await task.receive() {
            case .string(let s): data = Data(s.utf8)
            case .data(let d): data = d
            @unknown default: continue
            }
            guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], o["id"] as? Int == id else { continue }
            guard let result = o["result"] as? [String: Any] else { throw Failure.refused }
            return result
        }
    }

    func value(_ script: String) async throws -> Any? {
        let r = try await ask("Runtime.evaluate", ["expression": script, "returnByValue": true])
        return (r["result"] as? [String: Any])?["value"]
    }
}

#endif
