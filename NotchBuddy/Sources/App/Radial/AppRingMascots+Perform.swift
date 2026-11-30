import AppKit

/// What a mascot's fan holds right now and what each of its buttons does.
/// Kept apart from the table in `AppRingMascots.swift`, which has to compile
/// without the app around it.
@MainActor
enum AppRingMascotFans {

    /// A line for the ring's centre: a catalogue key to translate, or words
    /// that are already the user's — a track, a level.
    typealias Line = (text: String, translatable: Bool)

    /// The mascots that stand on the ring, in the tab's order, named in the
    /// user's language — what the centre shows and what typing matches.
    static func slots() -> [AppRingMascot] {
        AppRingMascots.slots(catalog: PillCatalog.available.map(\.id),
                             active: AppState.shared.activeIntegrations)
            .compactMap { id in
                PillCatalog.definition(for: id).map { AppRingMascot(pillID: id, title: L(key: $0.name)) }
            }
    }

    /// The service behind a pill, when it is one that can be written to from
    /// the ring.
    static func composeSource(for pillID: String) -> MessageSource? {
        MessageSource.allCases.first { $0.pillID == pillID && MessageComposer.supports($0) }
    }

    /// The recent people a fan would show right now. Read once when a fan
    /// opens and kept for as long as it is: a list that changed under the
    /// pointer would move every button after it.
    static func people(for pillID: String) -> [ComposeRecipient] {
        guard let source = composeSource(for: pillID) else { return [] }
        return Array(MessageComposer.shared.cachedRecents(for: source).prefix(AppRingMascots.peopleOnFan))
    }

    /// Asks for a service's recent people when what is known is old, so they
    /// are there by the time its fan opens. Only for a service that is
    /// connected: a mascot that is asleep is not asked for anything.
    static func warm(_ pillID: String) {
        guard let source = composeSource(for: pillID),
              AppState.shared.presence(of: pillID) == .awake else { return }
        MessageComposer.shared.refreshRecentsIfStale(source)
    }

    static func context(for pillID: String, people: Int? = nil) -> AppRingMascots.Context {
        var c = AppRingMascots.Context(presence: AppState.shared.presence(of: pillID))
        if composeSource(for: pillID) != nil {
            c.composes = true
            c.people = people ?? self.people(for: pillID).count
        }
        if pillID == AppRingMascots.music {
            #if !APPSTORE
            c.hasTrack = AppState.shared.musicHasTrack
            #endif
            c.hasVolume = SystemVolume.level != nil
        }
        if pillID == AppRingMascots.whatsapp {
            c.needsQR = WhatsAppWebController.shared.state == .needsQR
        }
        if pillID == AppRingMascots.notifications {
            c.unread = MessageInbox.shared.unreadCount
        }
        return c
    }

    /// The fan, as the ring draws it. Same ids in the same order every time
    /// it is asked, so a fan rebuilt after a press moves nothing.
    ///
    /// `people` is the list the fan was opened with.
    static func items(for pillID: String, people: [ComposeRecipient] = []) -> [AppRingFanItem] {
        AppRingMascots.fan(pillID, context(for: pillID, people: people.count)).compactMap { entry in
            if entry.action == .person {
                guard entry.index < people.count else { return nil }
                let person = people[entry.index]
                return AppRingFanItem(id: "person:\(entry.index)", title: person.name, translatable: false,
                                      symbol: nil, icon: nil, available: entry.available,
                                      action: nil, item: nil, mascot: .person, keepsOpen: false,
                                      person: person, avatar: MessageComposer.shared.avatar(for: person))
            }
            return AppRingFanItem(id: entry.action.rawValue, title: entry.action.title, translatable: true,
                                  symbol: symbol(entry.action), icon: nil, available: entry.available,
                                  action: nil, item: nil, mascot: entry.action, keepsOpen: entry.action.keepsOpen)
        }
    }

    /// The symbol as things stand: what a press of Play / Pause would do, and
    /// how far each skip goes.
    private static func symbol(_ action: AppRingMascotAction) -> String {
        switch action {
        case .playPause:
            #if !APPSTORE
            return AppState.shared.musicPlaying ? "pause.fill" : "play.fill"
            #else
            return action.icon
            #endif
        case .seekBack:
            return AppRingMascots.seekSymbol(seconds: AppState.shared.skipBackSeconds, forward: false)
        case .seekForward:
            return AppRingMascots.seekSymbol(seconds: AppState.shared.skipForwardSeconds, forward: true)
        default:
            return action.icon
        }
    }

    /// What the centre says under a mascot's name: what is playing, or why
    /// the mascot is asleep. Nil when there is nothing to add.
    static func status(for pillID: String) -> Line? {
        if pillID == AppRingMascots.music {
            #if !APPSTORE
            let music = MusicController.shared
            if AppState.shared.musicHasTrack, let title = music.trackTitle, !title.isEmpty {
                if let artist = music.artist, !artist.isEmpty { return ("\(title) — \(artist)", false) }
                return (title, false)
            }
            #endif
            return ("Nothing playing.", true)
        }
        if AppState.shared.presence(of: pillID) == .offline {
            return ("Not connected.", true)
        }
        return nil
    }

    /// The cover of what is loaded, for the centre while Now Playing has it.
    static func artwork(for pillID: String) -> NSImage? {
        #if !APPSTORE
        if pillID == AppRingMascots.music, AppState.shared.musicHasTrack { return MusicController.shared.artwork }
        #endif
        return nil
    }

    /// Runs one button. Returns a line to show in the centre for a moment —
    /// the new volume — or nil.
    @discardableResult
    static func perform(_ action: AppRingMascotAction, pillID: String, person: ComposeRecipient? = nil) -> Line? {
        switch action {
        case .newMessage, .person:
            if let source = composeSource(for: pillID) { compose(source, to: action == .person ? person : nil) }
            return nil
        case .volumeDown, .volumeUp:
            guard let level = SystemVolume.level else { return nil }
            let next = AppRingMascots.volume(Double(level), steps: action == .volumeUp ? 1 : -1)
            SystemVolume.setLevel(Float(next))
            return ("\(L(key: "Volume")) \(Int((next * 100).rounded())) %", false)
        case .previousTrack, .seekBack, .playPause, .seekForward, .nextTrack:
            #if !APPSTORE
            // Through the card's own controller, so Notchy's Christmas music
            // answers when that is what is playing.
            let music = MusicController.shared
            switch action {
            case .previousTrack: music.previousTrack()
            case .seekBack:      music.skip(by: -Double(AppState.shared.skipBackSeconds))
            case .playPause:     music.playPause()
            case .seekForward:   music.skip(by: Double(AppState.shared.skipForwardSeconds))
            case .nextTrack:     music.nextTrack()
            default: break
            }
            #endif
            return nil
        case .openInbox:
            openCard(pillID)
            return nil
        case .reconnect:
            if let source = MessageSource.allCases.first(where: { $0.pillID == pillID }) {
                MessagingCoordinator.shared.reconnect(source)
            }
            return nil
        case .showQR:
            WhatsAppWebController.shared.showLogin()
            return nil
        case .markAllRead:
            MessageInbox.shared.markAllRead()
            return nil
        }
    }

    /// Opens the island on a new message: already addressed to `person`, or
    /// on the list of people to pick from.
    ///
    /// Somebody on Mattermost's or Ato's fan is written to on the direct card,
    /// the incoming message's own shape (`ComposeRules.writesOnCard`); the
    /// list, and WhatsApp's people, are the compose card.
    static func compose(_ source: MessageSource, to person: ComposeRecipient?, draft: String? = nil) {
        guard let island = AppDelegate.shared?.islandController else { return }
        MessageComposer.shared.begin(source, recipient: person, draft: draft)
        AppState.shared.setFocus(source.pillID)
        island.openByRequest(person != nil && ComposeRules.writesOnCard(source) ? .direct : .compose)
    }

    /// Opens the island on a pill's own card: its queue for a message
    /// service, the player for Now Playing — what a click on its mascot in the
    /// side tab does.
    static func openCard(_ pillID: String) {
        guard let island = AppDelegate.shared?.islandController else { return }
        island.openByRequest(nil)
        openPill(pillID)
        // The ring is not the island's edge: there is no second click on the
        // same button here for this to be the first half of.
        forgetPillClick()
    }
}
