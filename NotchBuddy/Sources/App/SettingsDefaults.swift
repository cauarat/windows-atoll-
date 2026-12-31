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
/// Values only. What reads them, and when, is where it always was.
enum SettingsDefaults {
    // MARK: Sound

    static let soundEnabled = true
    static let soundVolume: Double = 0.12
    /// The Volume slider's range. Its top is also 100 % in the readout beside it.
    static let soundVolumeRange: ClosedRange<Double> = 0...0.2
    /// The timer's alarm: which one (`AlarmSound`), how loud, and whether it
    /// starts softly. A volume of its own, because an alarm is there to be
    /// heard from the next room and the other sounds are not.
    static let alarmSound = "arcade"
    static let alarmVolume: Double = 0.6
    static let alarmVolumeRange: ClosedRange<Double> = 0...1
    static let alarmSoftStart = true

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

    // MARK: Lights

    /// The light round the island for a message: off, somebody turns it on.
    static let messageLight = false

    // MARK: Christmas

    /// Snow on the island and Christmas music at start, in season. On: it is
    /// a season, and nobody should have to go looking for it.
    static let islandSnow = true
    static let christmasMusic = true

    /// The turn of the year, on for the same reason.
    static let newYearShow = true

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

    // MARK: The Settings window

    static let settingsWindowSize = CGSize(width: 720, height: 560)
    static let settingsWindowMinSize = CGSize(width: 640, height: 420)
}
