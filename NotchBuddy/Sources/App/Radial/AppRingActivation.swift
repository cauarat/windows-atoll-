import AppKit
import ApplicationServices

/// What choosing an item on the ring does.
@MainActor
enum AppRingActivation {

    static func open(_ item: AppRingItem) {
        switch item.kind {
        case .app:
            activateApp(item)
        case .folder:
            if let p = item.path { NSWorkspace.shared.open(URL(fileURLWithPath: p)) }
        case .trash:
            NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash"))
        case .notchy:
            RadialAction.openIsland.perform()
        case .mascot:
            if let pill = AppRingMascots.pillID(ofItem: item.id) { AppRingMascotFans.openCard(pill) }
        case .more:
            break
        }
    }

    /// The Dock click: raise through Accessibility when it is there (it works
    /// from an app that is not active, which plain activation no longer
    /// reliably does since macOS 14), then the unhide-activate-reopen that
    /// `activate(bundleID:)` already does for the pills.
    static func activateApp(_ item: AppRingItem) {
        if let id = item.bundleID, NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil
            || !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty {
            raise(bundleID: id)
            activate(bundleID: id)
        } else if let p = item.path {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: p), configuration: config,
                                               completionHandler: nil)
        }
    }

    static func previousApp() {
        guard let app = AppRingData.shared.previousApp(), let id = app.bundleIdentifier else {
            NSSound.beep()
            return
        }
        raise(bundleID: id)
        activate(bundleID: id)
    }

    static func running(_ item: AppRingItem) -> NSRunningApplication? {
        guard let id = item.bundleID else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id).first
    }

    static func hide(_ item: AppRingItem) { running(item)?.hide() }

    static func quit(_ item: AppRingItem) { running(item)?.terminate() }

    static func showInFinder(_ item: AppRingItem) {
        guard let p = item.path else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
    }

    /// Accessibility's "frontmost", with a short timeout: a hung app must not
    /// hold the ring's main thread for the default six seconds.
    private static func raise(bundleID: String) {
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.25)
        AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }
}
