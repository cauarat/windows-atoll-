import AppKit
import CoreGraphics

/// `IslandDisplays` over the screens that are really attached.
///
/// Kept apart from the rules so `IslandDisplays.swift` needs nothing but
/// CoreGraphics, and its tests and its `--dump` run with no display at all.
extension IslandDisplays {

    // MARK: – Identity

    /// The display's ColorSync UUID: the physical display, so it survives
    /// unplugging, which `NSScreenNumber` does not — macOS hands that out afresh
    /// on every reconnect and reboot.
    ///
    /// The `CFUUID` is turned into a `String` here and never stored: it is an
    /// unmanaged CoreFoundation object, which has no place in a preference or
    /// anywhere the strict-concurrency build has to reason about it.
    static func identifier(for screen: NSScreen) -> String? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let number = screen.deviceDescription[key] as? NSNumber else { return nil }
        let displayID = CGDirectDisplayID(number.uint32Value)
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID) else { return nil }
        return CFUUIDCreateString(nil, uuid.takeRetainedValue()) as String
    }

    /// Tells one attached display from another, right now.
    ///
    /// `CGDirectDisplayID` is unique among attached displays, which is exactly
    /// what runtime decisions need — the two Samsungs share a UUID but never an
    /// id. macOS reassigns it on reconnect, so it is never written down: `key`
    /// is what preferences store.
    static func runtimeID(for screen: NSScreen) -> CGDirectDisplayID? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let number = screen.deviceDescription[key] as? NSNumber else { return nil }
        return CGDirectDisplayID(number.uint32Value)
    }

    /// What to call this display in the settings window.
    static func localizedName(for screen: NSScreen) -> String {
        let name = screen.localizedName
        return name.isEmpty ? "Display" : name
    }

    static func info(for screen: NSScreen) -> DisplayInfo {
        DisplayInfo(id: identifier(for: screen), frame: screen.frame, name: screen.localizedName)
    }

    /// The attached screens, main display first, with their keys.
    static func attached() -> [(screen: NSScreen, key: String)] {
        let screens = NSScreen.screens
        return Array(zip(screens, keys(for: screens.map(info(for:)))))
    }

    /// This screen's key among the screens attached right now.
    static func key(for screen: NSScreen) -> String? {
        let id = runtimeID(for: screen)
        return attached().first { runtimeID(for: $0.screen) == id }?.key
    }

    // MARK: – The preference, applied

    /// The screens the island may be on, under the current preference.
    @MainActor
    static func allowedScreens() -> [NSScreen] {
        let all = attached()
        let state = AppState.shared
        return allowed(keys: all.map(\.key), mode: state.islandDisplayMode,
                       selection: state.displaySelection)
            .map { all[$0].screen }
    }

    /// The screen under the pointer among the allowed ones, or the first allowed
    /// — so a panel that opens beside the island always has one answer.
    @MainActor
    static func activeScreen(cursor: CGPoint = NSEvent.mouseLocation) -> NSScreen? {
        let screens = allowedScreens()
        return screens.first { pointer(cursor, isOn: $0.frame) } ?? screens.first
    }
}
