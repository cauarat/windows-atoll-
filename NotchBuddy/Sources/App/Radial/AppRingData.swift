import AppKit
import Foundation

/// What the ring is made of, read cheaply at each opening.
///
/// The Dock's lists come from its preferences and are read again only when
/// the plist's modification date changed — one `stat()` per opening. Running
/// apps and the most-recently-used order come from NSWorkspace notifications
/// Notchy receives anyway. Nothing here runs while the ring is closed.
@MainActor
final class AppRingData {
    static let shared = AppRingData()

    /// Regular apps, in the order they were launched: the order the free
    /// slots fill in, so an app keeps its slot for as long as it runs.
    private(set) var launchOrder: [String] = []
    /// Most recent first: "previous app" is the second.
    private(set) var recent: [String] = []

    private var dockStamp: Date?
    private var dockRead = false
    private var dock: (apps: [DockApp], folders: [DockFolder]) = ([], [])
    private var icons: [String: NSImage] = [:]
    private var observers: [NSObjectProtocol] = []
    private let ownID = Bundle.main.bundleIdentifier ?? ""

    private init() {}

    func start() {
        guard observers.isEmpty else { return }
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .sorted { ($0.launchDate ?? .distantPast) < ($1.launchDate ?? .distantPast) }
        launchOrder = apps.compactMap(\.bundleIdentifier).filter { $0 != ownID }
        if let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, front != ownID {
            recent = [front]
        }

        let nc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification,
                                        object: nil, queue: .main) { [weak self] note in
            let id = Self.bundleID(note)
            MainActor.assumeIsolated { self?.launched(id) }
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                                        object: nil, queue: .main) { [weak self] note in
            let id = Self.bundleID(note)
            MainActor.assumeIsolated { self?.terminated(id) }
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                        object: nil, queue: .main) { [weak self] note in
            let id = Self.bundleID(note)
            MainActor.assumeIsolated { self?.activated(id) }
        })
    }

    nonisolated private static func bundleID(_ note: Notification) -> String? {
        (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
    }

    private func launched(_ id: String?) {
        guard let id, id != ownID, !launchOrder.contains(id) else { return }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains(where: { $0.activationPolicy == .regular }) else { return }
        launchOrder.append(id)
        AppRingCoordinator.shared.runningAppsChanged()
    }

    private func terminated(_ id: String?) {
        guard let id else { return }
        // Still running under another process (a second instance): keep it.
        if !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty { return }
        launchOrder.removeAll { $0 == id }
        recent.removeAll { $0 == id }
        AppRingCoordinator.shared.runningAppsChanged()
    }

    private func activated(_ id: String?) {
        guard let id, id != ownID else { return }
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        if recent.count > 16 { recent.removeLast(recent.count - 16) }
        if !launchOrder.contains(id) { launched(id) }
    }

    // MARK: The ring

    func compose() -> AppRingComposition {
        refreshDockIfChanged()
        let prefs = AppRingPreferences.shared
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        var running: [RunningAppInfo] = []
        for id in launchOrder {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .first(where: { $0.activationPolicy == .regular }) else { continue }
            running.append(RunningAppInfo(bundleID: id, path: app.bundleURL?.path,
                                          title: app.localizedName ?? id,
                                          isActive: id == front, isHidden: app.isHidden))
        }
        var titles = AppRingItems.Titles()
        titles.trash = FileManager.default.displayName(atPath: NSHomeDirectory() + "/.Trash")
        titles.clipboard = L("Clipboard")
        return AppRingItems.compose(dock: dock.apps, folders: dock.folders, running: running,
                                    pins: prefs.pins, hidden: Set(prefs.hidden),
                                    options: prefs.options, titles: titles,
                                    mascots: AppRingMascotFans.slots())
    }

    /// Reads the Dock's lists again when its plist changed since last time.
    private func refreshDockIfChanged() {
        #if !APPSTORE
        let path = NSHomeDirectory() + "/Library/Preferences/com.apple.dock.plist"
        let stamp = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        if dockRead && stamp == dockStamp { return }
        dockRead = true
        dockStamp = stamp
        let domain = "com.apple.dock" as CFString
        CFPreferencesAppSynchronize(domain)
        let apps = CFPreferencesCopyAppValue("persistent-apps" as CFString, domain)
        let others = CFPreferencesCopyAppValue("persistent-others" as CFString, domain)
        dock = AppRingDockPlist.parse(apps: apps as Any?, others: others as Any?)
        #endif
    }

    /// The bundle ids of `ids` that are running, as process ids, for the tap's
    /// pass-through check.
    func pids(for ids: [String]) -> Set<pid_t> {
        var out = Set<pid_t>()
        for id in ids {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: id) {
                out.insert(app.processIdentifier)
            }
        }
        return out
    }

    /// The app that was in front before the current one, still running.
    func previousApp() -> NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        for id in recent where id != front {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
                return app
            }
        }
        return nil
    }

    // MARK: Icons

    /// The icon for an item, made once per path. `NSWorkspace` icons carry
    /// every size, so drawing them magnified stays sharp.
    func icon(for item: AppRingItem) -> NSImage? {
        switch item.kind {
        case .app, .folder:
            guard let path = item.path ?? item.bundleID.flatMap({
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path
            }) else { return nil }
            if let cached = icons[path] { return cached }
            let image = NSWorkspace.shared.icon(forFile: path)
            icons[path] = image
            return image
        case .trash:
            // Read each time: it fills and empties between openings. Without
            // Full Disk Access the folder cannot be listed, and it reads empty.
            let full = (try? FileManager.default.contentsOfDirectory(atPath: NSHomeDirectory() + "/.Trash"))
                .map { !$0.filter { !$0.hasPrefix(".") }.isEmpty } ?? false
            return NSImage(named: full ? "NSTrashFull" : "NSTrashEmpty")
        case .notchy:
            return NSApp.applicationIconImage
        case .clipboard, .mascot, .more:
            // Drawn on a tile of their own (`AppRingSymbolTile`,
            // `AppRingMascotTile`): neither has an icon to read.
            return nil
        }
    }

    func forgetIcons() { icons.removeAll() }
}
