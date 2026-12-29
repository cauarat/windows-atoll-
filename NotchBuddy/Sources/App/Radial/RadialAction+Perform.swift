import AppKit

/// What each action in the Notchy slot does. Kept apart from the table in
/// `RadialAction.swift`, which has to compile without the app around it.
extension RadialAction {

    /// Whether this is worth offering right now.
    ///
    /// An unavailable action greys out rather than disappearing: dropping it
    /// would move every action after it, and the ring is only quick because
    /// the same flick always means the same thing.
    @MainActor
    var isAvailable: Bool {
        switch self {
        case .playPause, .nextTrack, .previousTrack:
            #if APPSTORE
            return false
            #else
            return AppState.shared.activeIntegrations.contains("integration_music")
            #endif
        case .agents:
            #if APPSTORE
            return false
            #else
            return AppState.shared.showAgentsPanel
            #endif
        default:
            return true
        }
    }

    @MainActor
    func perform() {
        switch self {
        case .openIsland:
            AppDelegate.shared?.islandController?.expand(to: .overview)
        case .clipboard:
            // From the ring the manager opens on its Memory, whatever tab it
            // was left on: the ring is the quick way to a kept phrase.
            ClipboardPanelController.shared.open(on: .memory)
        case .timer:
            FocusTimer.shared.isEngaged ? FocusTimer.shared.stop() : FocusTimer.shared.startFromPicker()
        case .muteSounds:
            AppState.shared.soundEnabled.toggle()
        case .settings:
            NotificationCenter.default.post(name: .openFullSettings, object: "island")
        case .agents:
            #if !APPSTORE
            AgentsPanelController.shared.toggle()
            #endif
        case .playPause, .nextTrack, .previousTrack:
            #if !APPSTORE
            // Through the card's own controller rather than the system's
            // player directly: Notchy's Christmas music is a player too, and
            // these used to reach past it to whatever else was loaded.
            switch self {
            case .playPause:     MusicController.shared.playPause()
            case .nextTrack:     MusicController.shared.nextTrack()
            case .previousTrack: MusicController.shared.previousTrack()
            default: break
            }
            #endif
        }
    }
}
