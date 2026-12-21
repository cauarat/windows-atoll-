import Foundation
import SwiftUI

/// Every setting of the app ring, saved the moment it changes.
///
/// One `changed()` per run-loop turn tells the coordinator, so a load that
/// sets twenty keys starts the input once, with the final settings.
@MainActor
final class AppRingPreferences: ObservableObject {
    static let shared = AppRingPreferences()

    private let ud = UserDefaults.standard
    private var loading = false
    private var changePending = false

    @Published var enabled = AppRingCatalog.Defaults.enabled {
        didSet { store(enabled, "appRingEnabled") }
    }
    @Published var middleButton = AppRingCatalog.Defaults.middleButton {
        didSet { store(middleButton, "appRingMiddleButton") }
    }
    /// Bundle ids of the apps that keep their middle click.
    @Published var passThrough: [String] = [] {
        didSet { store(passThrough, "appRingPassThrough") }
    }
    @Published var sideButton = AppRingCatalog.Defaults.sideButton {
        didSet { store(sideButton.rawValue, "appRingSideButton") }
    }
    @Published var shortcutEnabled = AppRingCatalog.Defaults.shortcutEnabled {
        didSet { store(shortcutEnabled, "appRingShortcutEnabled") }
    }
    @Published var shortcutFlags: UInt = AppRingCatalog.Defaults.shortcutFlags {
        didSet { store(Int(shortcutFlags), "appRingShortcutFlags") }
    }
    @Published var shortcutCode: UInt16 = AppRingCatalog.Defaults.shortcutCode {
        didSet { store(Int(shortcutCode), "appRingShortcutCode") }
    }
    @Published var doublePress = AppRingCatalog.Defaults.doublePress {
        didSet { store(doublePress, "appRingDoublePress") }
    }
    @Published var trackpad = AppRingCatalog.Defaults.trackpad {
        didSet { store(trackpad.rawValue, "appRingTrackpad") }
    }
    @Published var showDock = AppRingCatalog.Defaults.showDock {
        didSet { store(showDock, "appRingShowDock") }
    }
    @Published var showOtherApps = AppRingCatalog.Defaults.showOtherApps {
        didSet { store(showOtherApps, "appRingShowOtherApps") }
    }
    @Published var showDockFolders = AppRingCatalog.Defaults.showDockFolders {
        didSet { store(showDockFolders, "appRingShowDockFolders") }
    }
    @Published var showTrash = AppRingCatalog.Defaults.showTrash {
        didSet { store(showTrash, "appRingShowTrash") }
    }
    @Published var showNotchy = AppRingCatalog.Defaults.showNotchy {
        didSet { store(showNotchy, "appRingShowNotchy") }
    }
    /// The Clipboard Manager as a slot of its own, beside Notchy: one flick
    /// instead of Notchy's fan and then its button.
    @Published var showClipboard = AppRingCatalog.Defaults.showClipboard {
        didSet { store(showClipboard, "appRingShowClipboard") }
    }
    @Published var showMascots = AppRingCatalog.Defaults.showMascots {
        didSet { store(showMascots, "appRingShowMascots") }
    }
    /// Each open app's window count on its icon, and its windows fanned out
    /// when the pointer rests on it.
    @Published var showWindows = AppRingCatalog.Defaults.showWindows {
        didSet { store(showWindows, "appRingShowWindows") }
    }
    /// Browsers that can be scripted show their tabs instead of their windows.
    @Published var browserTabs = AppRingCatalog.Defaults.browserTabs {
        didSet { store(browserTabs, "appRingBrowserTabs") }
    }
    @Published var pins: [AppRingPin] = [] {
        didSet {
            guard !loading, let d = try? JSONEncoder().encode(pins) else { return }
            ud.set(d, forKey: "appRingPinned")
            changed()
        }
    }
    /// Ids of what the user removed from the ring.
    @Published var hidden: [String] = [] {
        didSet { store(hidden, "appRingHidden") }
    }
    @Published var notchyActions: [RadialAction] = RadialAction.defaults {
        didSet { store(notchyActions.map(\.rawValue), "appRingNotchyActions") }
    }
    @Published var look = AppRingCatalog.Defaults.look {
        didSet { store(look.rawValue, "appRingStyle") }
    }
    @Published var accent = AppRingCatalog.Defaults.accent {
        didSet { store(accent.rawValue, "appRingAccent") }
    }
    @Published var haptics = AppRingCatalog.Defaults.haptics {
        didSet { store(haptics, "appRingHaptics") }
    }

    /// The version the Accessibility card was last shown for: once per version.
    var accessCardVersion: String? {
        get { ud.string(forKey: "appRingAccessCardVersion") }
        set { ud.set(newValue, forKey: "appRingAccessCardVersion") }
    }

    var options: AppRingItems.Options {
        AppRingItems.Options(showDock: showDock, showOtherApps: showOtherApps,
                             showDockFolders: showDockFolders, showTrash: showTrash,
                             showNotchy: showNotchy, showClipboard: showClipboard,
                             showMascots: showMascots)
    }

    private init() { load() }

    /// Reads every key, carrying the old wheel's settings over once.
    func load() {
        loading = true
        if ud.object(forKey: "appRingMigrated") == nil {
            // The wheel's switch, for whoever had turned it on, and its slots
            // as the Notchy slot's actions. The old keys stay, so a downgrade
            // finds them where it left them.
            if ud.object(forKey: "radialEnabled") != nil, ud.object(forKey: "appRingEnabled") == nil {
                ud.set(ud.bool(forKey: "radialEnabled"), forKey: "appRingEnabled")
            }
            if let d = ud.data(forKey: "radialSlots"),
               let slots = try? JSONDecoder().decode([String].self, from: d) {
                ud.set(RadialAction.sanitized(slots).map(\.rawValue), forKey: "appRingNotchyActions")
            }
            ud.set(1, forKey: "appRingMigrated")
        }

        middleButton = bool("appRingMiddleButton", AppRingCatalog.Defaults.middleButton)
        passThrough = ud.stringArray(forKey: "appRingPassThrough") ?? []
        sideButton = AppRingSideButton(rawValue: ud.string(forKey: "appRingSideButton") ?? "")
            ?? AppRingCatalog.Defaults.sideButton
        shortcutEnabled = bool("appRingShortcutEnabled", AppRingCatalog.Defaults.shortcutEnabled)
        if let f = ud.object(forKey: "appRingShortcutFlags") as? Int, f >= 0 { shortcutFlags = UInt(f) }
        if let c = ud.object(forKey: "appRingShortcutCode") as? Int, (0...0xFFFF).contains(c) {
            shortcutCode = UInt16(c)
        }
        doublePress = bool("appRingDoublePress", AppRingCatalog.Defaults.doublePress)
        trackpad = AppRingTrackpad(rawValue: ud.string(forKey: "appRingTrackpad") ?? "")
            ?? AppRingCatalog.Defaults.trackpad
        showDock = bool("appRingShowDock", AppRingCatalog.Defaults.showDock)
        showOtherApps = bool("appRingShowOtherApps", AppRingCatalog.Defaults.showOtherApps)
        showDockFolders = bool("appRingShowDockFolders", AppRingCatalog.Defaults.showDockFolders)
        showTrash = bool("appRingShowTrash", AppRingCatalog.Defaults.showTrash)
        showNotchy = bool("appRingShowNotchy", AppRingCatalog.Defaults.showNotchy)
        showClipboard = bool("appRingShowClipboard", AppRingCatalog.Defaults.showClipboard)
        showMascots = bool("appRingShowMascots", AppRingCatalog.Defaults.showMascots)
        showWindows = bool("appRingShowWindows", AppRingCatalog.Defaults.showWindows)
        browserTabs = bool("appRingBrowserTabs", AppRingCatalog.Defaults.browserTabs)
        if let d = ud.data(forKey: "appRingPinned"),
           let p = try? JSONDecoder().decode([AppRingPin].self, from: d) { pins = p }
        hidden = ud.stringArray(forKey: "appRingHidden") ?? []
        notchyActions = RadialAction.sanitized(ud.stringArray(forKey: "appRingNotchyActions"))
        look = AppRingLook(rawValue: ud.string(forKey: "appRingStyle") ?? "") ?? AppRingCatalog.Defaults.look
        accent = AppRingAccent(rawValue: ud.string(forKey: "appRingAccent") ?? "") ?? AppRingCatalog.Defaults.accent
        haptics = bool("appRingHaptics", AppRingCatalog.Defaults.haptics)
        // Last, so the coordinator starts input once, with everything above.
        enabled = bool("appRingEnabled", AppRingCatalog.Defaults.enabled)
        loading = false
        changed()
    }

    // MARK: Editing helpers used by Settings and the context menu

    func pin(id: String, path: String?, title: String) {
        hidden.removeAll { $0 == id }
        guard !pins.contains(where: { $0.id == id }) else { return }
        pins.append(AppRingPin(id: id, path: path, title: title))
    }

    func unpin(id: String) { pins.removeAll { $0.id == id } }

    func hide(id: String) {
        guard id != AppRingItems.finderID else { return }
        unpin(id: id)
        if !hidden.contains(id) { hidden.append(id) }
    }

    func unhide(id: String) { hidden.removeAll { $0 == id } }

    // MARK: Storage

    private func bool(_ key: String, _ fallback: Bool) -> Bool {
        ud.object(forKey: key) == nil ? fallback : ud.bool(forKey: key)
    }

    private func store(_ value: Any, _ key: String) {
        guard !loading else { return }
        ud.set(value, forKey: key)
        changed()
    }

    private func changed() {
        guard !loading, !changePending else { return }
        changePending = true
        DispatchQueue.main.async {
            self.changePending = false
            AppRingCoordinator.shared.preferencesChanged()
        }
    }
}
