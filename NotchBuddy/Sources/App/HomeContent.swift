import Foundation

/// What the Home tab shows.
///
/// Home used to be whichever pill was in focus, which in practice meant the
/// VS Code card, always. This makes it a choice — and the default is that the
/// two messaging integrations take turns, so Home holds the last thing either
/// of them said and the notification is still there when you go back to it.
///
/// More than a pill id, because the timer is not a pill.
enum HomeContent: String, CaseIterable, Codable {
    /// Both message services as one queue, and the default. Listed first
    /// because the order here is the order of the picker.
    ///
    /// The newest message from either, same as `automatic` — what sets it
    /// apart is that nothing takes Home away from it. A song starting does
    /// not, and that is the point of choosing it: somebody who wants messages
    /// in front of them wants them there while music plays too.
    case notifications
    /// The message services, whichever spoke most recently.
    case automatic
    case ato
    case mattermost
    case whatsapp
    case timer
    /// The pill in focus — what Home did before this existed. The raw value
    /// is from when that pill was always Claude Code's; it is stored, so it
    /// stays.
    case claudeCode

    /// What a fresh install shows, and what `AppState.homeContent` starts as.
    /// Here rather than there so the parity test can read it without an app:
    /// windows/src/core/state.ts and settings.rs start from the same choice.
    static let defaultChoice: HomeContent = .notifications

    var label: String {
        switch self {
        case .notifications: return "Notifications"
        case .automatic:  return "Last message"
        case .ato:        return "Ato"
        case .mattermost: return "Mattermost"
        case .whatsapp:   return "WhatsApp"
        case .timer:      return "Timer"
        case .claudeCode: return "Pill in focus"
        }
    }

    /// Which source Home should draw, or nil when this choice is not a message.
    ///
    /// The whole of "they take turns" is here, over two plain values, so it can
    /// be tested without an app. Looking the message up afterwards is a
    /// dictionary read and needs no rule.
    func source(lastSource: MessageSource?) -> MessageSource? {
        switch self {
        case .notifications, .automatic: return lastSource
        case .ato:        return .ato
        case .mattermost: return .mattermost
        case .whatsapp:   return .whatsapp
        case .timer, .claudeCode: return nil
        }
    }

    /// Whether Home should hand itself over to whatever is playing.
    ///
    /// Only while Home is on automatic. Automatic already means "whatever is
    /// most alive right now", and something actually playing is more alive than
    /// a message from an hour ago — but somebody who picked Ato on
    /// purpose asked for Ato, and a song starting is not a reason to
    /// take it away from them.
    ///
    /// Loaded rather than playing, because Home now holds the player itself
    /// rather than a glance at it: pressing pause on a card must not make the
    /// card it is on disappear.
    func showsMusic(hasTrack: Bool) -> Bool {
        switch self {
        case .automatic: return hasTrack
        default:         return false
        }
    }

    /// Whether the player takes Home, by either route.
    ///
    /// The one question behind two decisions that have to agree: what Home
    /// draws, and the geometry it draws it at. They were asked separately
    /// once — the card from `showsMusic`, the 190 pt and Mochi's gutter from
    /// `AppState.homeShowsPlayer` — and the moment the second grew a route the
    /// first did not have, Home took the player's height and lost its
    /// character while still drawing the pinned content. The Tauri port has
    /// said so all along: "the two cannot disagree".
    ///
    /// Loaded, not playing: pausing must not make the card disappear under
    /// the finger that paused it.
    func playerTakesHome(hasTrack: Bool, focusedPillID: String?) -> Bool {
        guard hasTrack else { return false }
        // Automatic means "whatever is most alive", and a song is. A pinned
        // Home was chosen on purpose and keeps what it was pinned to.
        if showsMusic(hasTrack: true) { return true }
        // The other way in, which a pinned Home does not close: asking for the
        // player by clicking its pill. The id spelled out because this file is
        // compiled on its own by scripts/test-home-content.sh and PillCatalog
        // drags the whole character model in behind it; pill ids are stable
        // contract values either way.
        return focusedPillID == "integration_music"
    }

    /// A stored choice, as it reads today. ClickMassa was replaced by Ato, so
    /// a Home pinned to it stays pinned to the inbox that took its place.
    static func migratedRawValue(_ stored: String) -> String {
        stored == "clickMassa" ? HomeContent.ato.rawValue : stored
    }

    /// What the settings row says underneath, so the choice explains itself.
    var hint: String {
        switch self {
        case .notifications:
            return "Every message service as one queue — Home keeps the last thing any "
                 + "of them said, and keeps it while something is playing."
        case .automatic:
            return "Your message services take turns — Home keeps whichever spoke last, "
                 + "and hands over to whatever is playing while something is."
        case .ato:        return "Home keeps the last Ato message."
        case .mattermost: return "Home keeps the last Mattermost message."
        case .whatsapp:   return "Home keeps the last WhatsApp message."
        case .timer:      return "Home is the focus timer."
        case .claudeCode: return "Home is the integration you have in focus."
        }
    }
}
