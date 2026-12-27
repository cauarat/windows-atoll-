import Foundation

/// The defaults and limits the Settings window shares with the Windows and
/// Linux app, out of AppState so that a test can compile them on their own.
///
/// tests/fixtures/settings-defaults.json writes the same numbers down once, and
/// three checks hold a platform each to that file: this one
/// (scripts/test-settings-defaults.sh), `DEFAULT_SETTINGS` in
/// windows/src/core/state.ts, and `Settings::default()` in settings.rs. Change a
/// value here and the fixture fails until it changes too, and then Windows
/// fails until it follows. Without that, Windows quietly starts somewhere else.
///
/// Values, and the one rule that goes with an address below. What reads them,
/// and when, is where it always was.
enum SettingsDefaults {
    // MARK: Sound

    static let soundEnabled = true
    static let soundVolume: Double = 0.12
    /// The Volume slider's range. Its top is also 100 % in the readout beside it.
    static let soundVolumeRange: ClosedRange<Double> = 0...0.2

    // MARK: Behavior

    /// Seconds a notification stays open ("Close after").
    static let autoClose: TimeInterval = 5
    /// What "Close after" accepts — `AppState.autoCloseRange` says why.
    static let autoCloseRange: ClosedRange<TimeInterval> = 2...120
    /// Seconds the compact island waits, with nothing happening, before it
    /// folds back into the notch ("Hide after").
    static let absence: TimeInterval = 3 * 60
    /// What "Hide after" accepts.
    static let absenceRange: ClosedRange<TimeInterval> = 5...3600
    /// "Never" — the island never folds away. Off on a Mac, where the fold is
    /// into a notch that is already black; Windows starts with it on, having no
    /// notch to fold into (the fixture lists it under "platformForced").
    static let alwaysVisible = false

    // MARK: Hotkey

    /// "Close island with shortcut". Off until asked for: a registered shortcut
    /// takes its keys away from every other app.
    static let closeShortcutEnabled = false

    // MARK: Now Playing

    /// How far each of the player's round buttons jumps, in seconds.
    static let skipSeconds = 10
    static let skipSecondsRange = 1...120

    // MARK: Christmas

    /// Snow on the island and Christmas music at start, in season. On: it is
    /// a season, and nobody should have to go looking for it.
    static let islandSnow = true
    static let christmasMusic = true

    // MARK: The docked tab

    /// What is pinned to a tab docked against a side of the screen: nothing,
    /// so it rests as Mochi and the "+". Pill ids and `IslandEdgeAction` raw
    /// values, the ring's vocabulary.
    static let tabPinned: [String] = []
    /// Every character on the tab, one slot each, or Mochi alone.
    static let tabShowsAllCharacters = false
    /// Which character the tab wears: the focused task's, as the bar does.
    static let tabCharacter = "automatic"
    /// The pinned buttons wearing their mascot in place of their icon, by
    /// id: none to begin with, every button its icon.
    static let tabMascots: [String] = []
    /// The column as it was last dragged into shape, by slot key: empty, so a
    /// fresh tab stands in the order it is built in — Mochi, the cue, the
    /// characters, what is pinned.
    static let tabOrder: [String] = []
    /// What was right-clicked off the tab, by slot key: nothing to begin
    /// with, so the column holds everything it has.
    static let tabHidden: [String] = []

    // MARK: Mattermost

    /// The server Notchy signs in to until another address is typed: Actuar's,
    /// so a new install asks for a username and a password and nothing else.
    static let mattermostServerURL = "https://team.actuar.group/"

    /// The address in force: the one kept, or the default when none is.
    static func mattermostServerURL(kept: String?) -> String {
        let kept = (kept ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return kept.isEmpty ? mattermostServerURL : kept
    }

    /// What to keep of a typed address: nothing when it is empty or the
    /// default itself, so that only somebody with a server of their own is
    /// tied to what they typed.
    static func mattermostServerURLToKeep(_ typed: String) -> String? {
        func bare(_ address: String) -> String {
            var address = address.trimmingCharacters(in: .whitespacesAndNewlines)
            while address.hasSuffix("/") { address.removeLast() }
            return address
        }
        let kept = bare(typed)
        return kept.isEmpty || kept == bare(mattermostServerURL)
            ? nil : typed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: The Settings window

    static let settingsWindowSize = CGSize(width: 720, height: 560)
    static let settingsWindowMinSize = CGSize(width: 640, height: 420)
}
