import Foundation
import SwiftUI
import Combine
import Synchronization

/// The master switch, as the background work sees it.
///
/// The seven pollers and `HookServer.handleClient` all run off the main actor.
/// Hopping to it just to ask whether to run would be wasteful everywhere and,
/// in the hook's case, would introduce exactly the delay the hook exists to
/// avoid. `AppState.isEnabled` is the source of truth; this follows it.
private let masterEnabledGate = Atomic<Bool>(true)


@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    /// The master switch. Off: no island, no pollers, no sound, and Claude Code
    /// is answered at once so a session is never left waiting.
    @Published var isEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "coucouEnabled")
            masterEnabledGate.store(isEnabled, ordering: .relaxed)
        }
    }

    /// Readable from any thread, for the work that runs off the main actor.
    nonisolated static var isEnabledNow: Bool {
        masterEnabledGate.load(ordering: .relaxed)
    }

    // Island state
    @Published var mode: IslandMode = .hidden
    @Published var view: IslandView = .overview
    /// What a card that has just been closed was showing, whose contents are
    /// still fading out while the island folds. Set by `setMode` in the same
    /// turn as the mode, so the card is never taken out of the tree for a frame
    /// and put back; the container clears it once the fade is over. See
    /// `IslandContainer`.
    ///
    /// The page itself, because `view` is by then what the island opens on
    /// next: a message's card folded away with Home coming up in it, and a
    /// second message arriving on the way opened on the music.
    @Published var foldingPage: IslandView?
    var foldingCard: Bool { foldingPage != nil }
    /// The closed card has gone, and a heads-up's mark with it.
    func cardFolded() {
        foldingPage = nil
        if agendaHighlight != nil { agendaHighlight = nil }
    }
    /// What is on the card there is, open or folding.
    var page: IslandView { foldingPage ?? view }
    /// The island is being put down on another display. What is drawn there
    /// is the resting island exactly as the copy that stood in for it, so the
    /// size, shape and Mochi go straight to it: on their springs the tab grew
    /// out of the other display's bar. Not published, read by whatever
    /// animates a placement change. Set and cleared by `move(to:)`.
    var placementSnap = false

    /// The meeting a heads-up opened the Agenda for, by attempt id: the row
    /// the tab marks and scrolls to. Cleared when the island closes.
    @Published var agendaHighlight: String? = nil

    // Tasks
    @Published var tasks: [AgentTask] = []
    @Published var focusId: String? = nil

    // Bot state override
    @Published var stateOverride: BotState? = nil

    /// Display UUIDs Mochi may appear on. Empty means every display.
    ///
    /// Keyed by `IslandDisplays.identifier(for:)`, which is the ColorSync UUID
    /// rather than the `CGDirectDisplayID`: the latter is handed out afresh on
    /// every reconnect, so a preference written with it would stop matching the
    /// moment the monitor was unplugged.
    @Published var displaySelection: Set<String> = [] {
        didSet {
            if let data = try? JSONEncoder().encode(Array(displaySelection)) {
                UserDefaults.standard.set(data, forKey: "displaySelection")
            }
            guard displaySelection != oldValue else { return }
            NotificationCenter.default.post(name: .islandDisplaysChanged, object: nil)
        }
    }

    /// Where the island may be: following the pointer, on every display, on the
    /// main one, or on the displays ticked on the map in Settings.
    ///
    /// Before there were modes there was only `displaySelection`, where empty
    /// meant every display; `IslandDisplays.migratedMode` reads an old preference
    /// that way. The selection is still written, so an older build keeps working.
    @Published var islandDisplayMode: IslandDisplays.Mode = .cursor {
        didSet {
            guard islandDisplayMode != oldValue else { return }
            UserDefaults.standard.set(islandDisplayMode.rawValue, forKey: "islandDisplayMode")
            NotificationCenter.default.post(name: .islandDisplaysChanged, object: nil)
        }
    }

    /// Resting height on a display with a notch, in points. `nil` measures the
    /// cutout, which is what it has always done.
    @Published var notchDisplayHeight: CGFloat? = nil {
        didSet { Self.store(notchDisplayHeight, forKey: "notchDisplayHeight") }
    }

    /// Resting height on a display without a notch. The measured bar is 24 pt
    /// tall and 80 wide, which is a small thing to find with a pointer.
    @Published var plainDisplayHeight: CGFloat? = nil {
        didSet { Self.store(plainDisplayHeight, forKey: "plainDisplayHeight") }
    }

    /// Whether the AI Agents panel is offered.
    ///
    /// Off by default, and that is not timidity. Turning it on reads a file in
    /// the home directory and puts an account name on screen; in an app that
    /// promises no telemetry that should never happen without somebody asking
    /// for it. Off, nothing is read and no watcher is scheduled.
    @Published var showAgentsPanel: Bool = false {
        didSet { UserDefaults.standard.set(showAgentsPanel, forKey: "showAgentsPanel") }
    }


    /// How big a `.large` view gets. `nil` takes the designed size.
    @Published var largeIslandWidth: CGFloat? = nil {
        didSet { Self.store(largeIslandWidth, forKey: "largeIslandWidth") }
    }
    @Published var largeIslandHeight: CGFloat? = nil {
        didSet { Self.store(largeIslandHeight, forKey: "largeIslandHeight") }
    }

    /// What a `.large` view actually gets.
    var largeIslandSize: CGSize {
        CGSize(width:  largeIslandWidth  ?? IslandConst.defaultLargeSize.width,
               height: largeIslandHeight ?? IslandConst.defaultLargeSize.height)
    }

    static let largeWidthRange:  ClosedRange<CGFloat> = 360...600
    static let largeHeightRange: ClosedRange<CGFloat> = 240...800

    /// Range the sliders offer, and what the toggles start from.
    static let notchHeightRange: ClosedRange<CGFloat> = 32...60
    static let plainHeightRange: ClosedRange<CGFloat> = 22...60
    static let defaultCustomNotchHeight: CGFloat = 40
    static let defaultCustomPlainHeight: CGFloat = 32

    /// `nil` has to round-trip, so the key is removed rather than written as 0.
    private static func store(_ value: CGFloat?, forKey key: String) {
        if let value { UserDefaults.standard.set(Double(value), forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
    }

    /// The island's measurements for the display it is currently on.
    ///
    /// Published, and that matters: these used to be three plain stored
    /// properties, which was fine while they were written once before the first
    /// frame. They now change whenever the island moves to another display or a
    /// height preference moves, and a plain property on an ObservableObject
    /// redraws nothing — so the sliders did nothing and, after a move, the
    /// island was still drawn with the previous screen's size while the hit test
    /// already used the new one. Drawn in one place, clickable in another.
    ///
    /// Read-only here: they change with the island's place, in one go
    /// (`islandSpot`).
    var screenGeometry: IslandScreenGeometry { islandSpot.geometry }

    // Real notch dimensions, read from the geometry above so the call sites that
    // already use them keep working.
    var notchWidth:  CGFloat { screenGeometry.width }
    var notchHeight: CGFloat { screenGeometry.height }
    var hasNotch: Bool { screenGeometry.hasNotch }
    /// Resting inside a physical notch: on a display that has one, at top
    /// centre. Everywhere else the resting island has to be drawn to be seen —
    /// at the bottom of that same display, a hidden island that drew nothing
    /// would be an empty black pill.
    var drawsInNotch: Bool { hasNotch && islandPlacement.isNotchHome }

    /// Island size for the site view — as much of the screen as it can have.
    /// Measured by IslandWindowController, which also grows the panel to match.

    // Last app active before NotchBuddy (for window context capture)
    var lastExternalApp: NSRunningApplication? = nil

    // Bot drag-attach state (hides original bot while ghost follows cursor)
    @Published var isDraggingBot: Bool = false

    /// The island's left edge in screen coordinates, as the controller last
    /// placed it.
    ///
    /// Mochi's eyes follow the pointer, which means working out how far away it
    /// is — and that stopped being "the middle of the screen" the moment the
    /// island could be dropped anywhere.
    var islandScreenMinX: CGFloat = 0

    /// The island's top edge, y-down from the top of its screen — the same
    /// space as `mousePosition`. Zero in the notch; anything else once the
    /// island can sit at the bottom, against a side, or anywhere at all.
    var islandScreenMinY: CGFloat = 0

    // Mouse tracking
    var mousePosition: CGPoint = .zero
    var lastMouseMove: Date = .now
    var lastActivity: Date = .now
    var isPresent: Bool = true

    // Pinned (alerts that stay open, never auto-close)
    var isPinned: Bool = false

    /// Seconds a notification stays open, by default.
    static let defaultAutoClose: TimeInterval = SettingsDefaults.autoClose
    /// Values this preference defaulted to before it meant "how long a
    /// notification stays up". Migrated on load; see `autoCloseInterval`.
    static let supersededAutoClose: Set<TimeInterval> = [15, 60]
    /// What the field will accept, matching the Tauri side's own clamp.
    /// Below two seconds a card cannot be read; above two minutes it is not
    /// folding away at all, which is what the switch is for.
    static let autoCloseRange: ClosedRange<TimeInterval> = SettingsDefaults.autoCloseRange

    /// When the island will fold a notification away, or nil if nothing is
    /// counting down. Mirrors the FSM's hold timer so the countdown hairline can
    /// draw it; the controller clears it the moment the pointer arrives.
    var holdingUntil: Date?

    /// Someone has the cursor in the message card's reply field.
    ///
    /// Separate from `isPinned`, which any view may set and the controller
    /// clears on its own: this one feeds `fsm.isHeldOpen`, so the auto-close
    /// timer cannot take a half-written sentence away mid-word.
    var isReplying: Bool = false {
        didSet { if isReplying != oldValue { MessageLight.shared.writing(isReplying) } }
    }

    /// Words are on the card that writes to somebody, typed and not sent.
    ///
    /// Its own flag, set by that card alone. `isReplying` says some reply field
    /// has the cursor, and every reply field the island keeps built behind the
    /// card on screen writes it: the card a message is written on used to be
    /// held by it, and let go of by a field nobody could see.
    var composeHasDraft: Bool = false

    /// A message is half-written in the built-in chat, or its answer is still
    /// coming.
    ///
    /// The chat's own field, unlike the reply box, never set `isReplying` — so
    /// the pointer leaving the island folded the card 0.12 s later and took the
    /// sentence with it. Fed to `fsm.holdsHomeOpen` rather than `isHeldOpen`:
    /// the chat stays while it is being used, and Escape and the tabs still
    /// close it.
    var chatInProgress: Bool = false

    /// A file picker is up for the reply box.
    ///
    /// `NSOpenPanel` takes the keyboard, which drops `isReplying`, which would
    /// let the auto-close timer fold the card away while the user is still
    /// choosing — and take the draft and the other attachments with it. Held
    /// alongside `isReplying` in `fsm.isHeldOpen` for exactly that reason.
    @Published var isPickingFile: Bool = false

    /// Files staged on the reply being written, in the order they arrived.
    ///
    /// Deliberately not `droppedFile`: that one belongs to the upload → choose
    /// flow and survives it, while these live only until the reply is sent or
    /// the card is dismissed.
    @Published var replyAttachments: [ReplyAttachment] = []

    /// A file is hovering over an open reply box, rather than over the notch
    /// with nothing to catch it. Drives the chip row's highlight; the bin morph
    /// deliberately does not run for this one.
    @Published var replyDragOver: Bool = false

    /// Why the last file was turned away, or nil. One line, shown under the
    /// chips and cleared as soon as the staged set changes.
    @Published var replyNotice: String? = nil

    /// Whether the emoji tray under the reply bar is open on all of them, with
    /// its search, rather than on the ten that are always there.
    ///
    /// Here rather than in the card because the island is grown for it, and so
    /// is everything measured from the island (`messageBodyOverflow`).
    @Published var replyEmojisOpen: Bool = false

    /// What the last overflow was measured for, so the card does not re-wrap a
    /// paragraph on every frame of its own spring.
    private var bodyOverflowMemo: (key: String, value: CGFloat)?

    /// How much taller than its two lines the message being written on the
    /// direct card is, as its own editor laid it out. Set by that editor only
    /// when the number changes — a new line, not a new letter — and read back
    /// through `messageBodyOverflow`, so the window, the card and Mochi are
    /// all grown by the one figure a long incoming message grows them by.
    @Published var draftOverflow: CGFloat = 0

    /// How much the turn of the year's card has grown for the recap.
    @Published var newYearGrowth: CGFloat = 0

    /// How much taller than its three rows the message on screen needs the
    /// card to be: the body past its two reserved lines, and the emoji tray
    /// under the reply bar.
    ///
    /// The body's half is zero with `messageFullBody` off, except for a voice
    /// message, whose player and words are always shown whole, and a photo. Read by every caller of `islandSize`
    /// the way `replyAttachments` and `replyNotice` already are: the window
    /// frame and Mochi's placement are computed from it separately, and they
    /// have to be given the same number or he floats outside the card.
    var messageBodyOverflow: CGFloat {
        if view == .newYear { return newYearGrowth }
        // The direct card's body is what is being typed, measured as it is
        // typed rather than from a message that arrived.
        if view == .direct {
            return IslandView.writingOverflow(draft: draftOverflow, emojisOpen: replyEmojisOpen)
        }
        #if !APPSTORE
        if view == .jarvis { return JarvisStore.shared.extraHeight }
        #endif
        let message = MessageInbox.shared.replyTarget(for: view)
        return bodyOverflow(of: message)
            + IslandView.emojiTrayHeight(canReply: message?.conversationID != nil, open: replyEmojisOpen)
    }

    private func bodyOverflow(of message: InboxMessage?) -> CGFloat {
        // The body is in the key because a voice message keeps its id while
        // its transcript arrives and grows it.
        // And the photo, because one can be put on a message after it arrived,
        // and measured only once it is here.
        // And the files, which a server that left them out of the post adds later.
        let media = message.map { MessageMedia.of(audio: $0.audio, photo: $0.photo, files: $0.files) }
        let key = "\(message?.id ?? "-")|\(message?.body.hashValue ?? 0)|\(message?.audio != nil)"
            + "|\(message?.photo?.fileID ?? "")|\(message?.photo?.pixelWidth ?? 0)×\(message?.photo?.pixelHeight ?? 0)|\(media?.rawValue ?? "")|\(messageFullBody)|\(hideCharacters)"
        if let memo = bodyOverflowMemo, memo.key == key { return memo.value }
        let value = MessageBodyMetrics.overflow(message?.body,
                                                voiceNote: message?.audio != nil,
                                                photo: message?.photo,
                                                files: media == .files,
                                                caption: message?.text,
                                                expanded: messageFullBody,
                                                hideCharacters: hideCharacters)
        bodyOverflowMemo = (key, value)
        return value
    }

    // Upload progress (0-1) — set to 1.0 only at completion; animation is time-based
    @Published var uploadProgress: Double = 0

    // Upload animation timing (non-published — TimelineViews read these directly)
    var uploadStartTime: Date?
    var uploadDuration: Double = 2.4

    // File drag-over state (mailbox morph glow + mouth spring)
    @Published var fileDragOver: Bool = false

    // Sound enabled — persisted
    @Published var soundEnabled: Bool = SettingsDefaults.soundEnabled {
        didSet {
            UserDefaults.standard.set(soundEnabled, forKey: "soundEnabled")
            // The speaker in the header is in reach while an alarm rings, and
            // pressing it means this one too.
            if !soundEnabled {
                FocusTimer.shared.mute()
                NewYearSound.shared.stop(over: 0.1)
            }
        }
    }

    /// Whether an arriving Mattermost or Ato message also gets a macOS
    /// notification banner — persisted.
    ///
    /// On by default: the notch card is easy to miss behind a full-screen
    /// window or on another display, and a message nobody saw is the one case
    /// where staying out of the way is the wrong answer.
    @Published var messageBanners: Bool = true {
        didSet { UserDefaults.standard.set(messageBanners, forKey: "messageBanners") }
    }

    /// Whether the message card grows to hold what was actually written —
    /// persisted.
    ///
    /// Off by default: two lines and an ellipsis is the card that ships, and a
    /// notification that takes half the screen because somebody pasted a stack
    /// trace is not an improvement nobody asked for. On, the card grows to the
    /// height the ChatGPT view takes and the body scrolls past that.
    @Published var messageFullBody: Bool = false {
        didSet { UserDefaults.standard.set(messageFullBody, forKey: "messageFullBody") }
    }

    /// How far the player's two skip buttons jump, in seconds — persisted.
    ///
    /// Apart, because they are not one setting: thirty seconds forward skips
    /// an ad, and ten back is catching the sentence you missed. Ten each is
    /// what the video players everyone already uses default to.
    ///
    /// `NowPlayingCardView` writes the number onto the button, so these are
    /// also a label. SF Symbols draws the numbered dial for 5, 10, 15, 30, 45,
    /// 60, 75 and 90; anything else gets the plain dial with the number
    /// written on, which is why `skipSecondsRange` is wider than that list.
    @Published var skipBackSeconds: Int = SettingsDefaults.skipSeconds {
        didSet { UserDefaults.standard.set(skipBackSeconds, forKey: "skipBackSeconds") }
    }
    @Published var skipForwardSeconds: Int = SettingsDefaults.skipSeconds {
        didSet { UserDefaults.standard.set(skipForwardSeconds, forKey: "skipForwardSeconds") }
    }
    /// A skip longer than two minutes is a scrub, and the bar is better at it.
    static let skipSecondsRange = SettingsDefaults.skipSecondsRange

    static func clampSkip(_ seconds: Int) -> Int {
        min(max(seconds, skipSecondsRange.lowerBound), skipSecondsRange.upperBound)
    }

    // Claude model used by the chat and the search — persisted
    static let defaultClaudeModel = "claude-sonnet-4-6"
    @Published var claudeModel: String = AppState.defaultClaudeModel {
        didSet { UserDefaults.standard.set(claudeModel, forKey: "claudeModel") }
    }

    // In-chat provider + model — picked via the model selector in the prompt view
    /// Where the island sits: one of the six names, or `free:fx,fy` for an
    /// island that was held and dragged somewhere of its own.
    ///
    /// A string rather than an enum, and one field rather than two, because the
    /// Windows and Linux preference is the same string — see IslandAnchor.swift
    /// and windows/src/core/anchor.ts. Anything unrecognised resolves to the
    /// default, so a value written by a newer build leaves the island somewhere
    /// reachable instead of nowhere.
    @Published var islandPosition: String = IslandAnchor.defaultPosition {
        didSet {
            UserDefaults.standard.set(islandPosition, forKey: "islandPosition")
            NotificationCenter.default.post(name: .islandPositionChanged, object: nil)
        }
    }

    /// Each display's own position, by `IslandDisplays` key: the notch on the
    /// laptop, the right edge on the monitor beside it. A display with none
    /// uses `islandPosition`, which is the default every display starts from.
    ///
    /// Only persisted here. Whoever changes it says so with
    /// `.islandPositionChanged` — Settings does, through `setPosition` — and a
    /// drop does not, because the window controller is already placing the
    /// island it just put down, on the display it put it down on.
    @Published var islandPositions: [String: String] = [:] {
        didSet { UserDefaults.standard.set(islandPositions, forKey: "islandPositions") }
    }

    /// `NOTCHY_PREVIEW_POSITION=right:0.4` puts the island there on every
    /// display, for looking at a position without carrying it there — nothing
    /// on a build machine can move the mouse. Never saved.
    static let previewPosition: String? = ProcessInfo.processInfo.environment["NOTCHY_PREVIEW_POSITION"]

    /// The position the island takes on the display with this key.
    func position(for key: String?) -> String {
        if let preview = Self.previewPosition { return preview }
        guard let key else { return islandPosition }
        return IslandDisplays.position(for: key, positions: islandPositions, fallback: islandPosition)
    }

    /// Gives one display a position of its own, or takes it away (`nil`), and
    /// has the island placed again.
    func setPosition(_ position: String?, for key: String) {
        islandPositions[key] = position
        NotificationCenter.default.post(name: .islandPositionChanged, object: nil)
    }

    /// Every display back on the default position.
    func resetPositions() {
        islandPositions = [:]
        NotificationCenter.default.post(name: .islandPositionChanged, object: nil)
    }

    /// Where the island is drawn inside its panel, for the display it is on.
    ///
    /// One value read by the drawing and by the hit test, set by the window
    /// controller. While they read two — the panel's anchor for clicks, and
    /// nothing at all for the drawing — every position but the notch was drawn
    /// in one place and clickable in another.
    var islandPlacement: IslandPlacement {
        get { islandSpot.placement }
        set { islandSpot.placement = newValue }
    }

    /// The display the island is on, as it measures, and the island's place
    /// there: one value, so nothing ever draws one display's bar or tab at the
    /// other's spot. Published one after the other, every hop from a display
    /// with a bar to one with a docked tab went through a full-width bar
    /// against the side, and some of them stayed there
    /// (`IslandMotion.commit`).
    @Published var islandSpot = IslandSpot(
        geometry: IslandScreenGeometry(
            screenWidth: 0, safeAreaTop: IslandConst.notchHeight,
            auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil,
            menuBarHeight: IslandConst.notchHeight),
        placement: .notch)

    struct IslandSpot: Equatable {
        var geometry: IslandScreenGeometry
        var placement: IslandPlacement
        /// Counts the times it was put down on another display. Two of them
        /// can measure the same and hold the same tab, and the container has
        /// to know all the same: a fold still running ends there.
        var arrivals = 0
    }

    /// Counts the arrivals that are over: the container then checks that it is
    /// drawn as what it is there.
    @Published var islandSettles = 0

    /// The island is in the hand. Nothing changes its mode until it is put down:
    /// a task finishing mid-carry would otherwise fold it out of the hand.
    var islandCarried = false

    @Published var chatProvider: ChatProvider = .anthropic {
        didSet { UserDefaults.standard.set(chatProvider.rawValue, forKey: "chatProvider") }
    }
    @Published var googleChatModel: String = ChatProvider.google.defaultModel {
        didSet { UserDefaults.standard.set(googleChatModel, forKey: "googleChatModel") }
    }
    @Published var openAIChatModel: String = ChatProvider.openai.defaultModel {
        didSet { UserDefaults.standard.set(openAIChatModel, forKey: "openAIChatModel") }
    }
    @Published var ollamaChatModel: String = ChatProvider.ollama.defaultModel {
        didSet { UserDefaults.standard.set(ollamaChatModel, forKey: "ollamaChatModel") }
    }
    @Published var lmstudioChatModel: String = ChatProvider.lmstudio.defaultModel {
        didSet { UserDefaults.standard.set(lmstudioChatModel, forKey: "lmstudioChatModel") }
    }
    @Published var ollamaServerURL: String = "" {
        didSet { UserDefaults.standard.set(ollamaServerURL, forKey: "ollamaServerURL") }
    }
    @Published var lmstudioServerURL: String = "" {
        didSet { UserDefaults.standard.set(lmstudioServerURL, forKey: "lmstudioServerURL") }
    }

    /// What the Home tab shows. Defaults to every message service as one
    /// queue — see `HomeContent`.
    @Published var homeContent: HomeContent = .defaultChoice {
        didSet { UserDefaults.standard.set(homeContent.rawValue, forKey: "homeContent") }
    }

    /// The language every string is shown in. `.system` follows macOS.
    ///
    /// The same key and the same spellings as the Windows and Linux preference
    /// -- see windows/src-tauri/src/settings.rs. The notification is for the
    /// menu bar, which AppKit owns and SwiftUI never rebuilds.
    @Published var language: AppLanguage = .system {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: "language")
            NotificationCenter.default.post(name: .languageChanged, object: nil)
        }
    }

    /// The name Mochi calls the user by, as typed — in the welcome or in Settings.
    ///
    /// Kept exactly as typed and cleaned where it is read (`cleanedUserName`), so
    /// the field never eats the space before a second word still being typed.
    /// Empty means "use the account's first name". Same key as Windows.
    @Published var userName: String = "" {
        didSet { UserDefaults.standard.set(userName, forKey: "userName") }
    }

    /// Which welcome this Mac has been through — `OnboardingGate.version` once it
    /// has, 0 before. Same key as Windows.
    var onboardingVersion: Int = 0 {
        didSet { UserDefaults.standard.set(onboardingVersion, forKey: "onboardingVersion") }
    }

    // The always-on workspace pill (default: VS Code). Persisted.

    // Dynamically fetched model lists for the in-chat picker (keyed by provider)
    @Published var fetchedProviderModels: [ChatProvider: [(id: String, label: String)]] = [:]
    @Published var providerModelFetchError: [ChatProvider: String] = [:]
    @Published var loadingProviderModels: Set<ChatProvider> = []

    /// Fetches models for `provider` if not already loaded or loading.
    /// Sets `providerModelFetchError` if the key is absent or the request fails.
    func fetchModelsIfNeeded(for provider: ChatProvider) {
        guard !loadingProviderModels.contains(provider),
              fetchedProviderModels[provider] == nil else { return }
        // Local providers: fetch from server URL (no API key needed)
        if provider.isLocal {
            let baseURL = provider == .ollama ? ollamaServerURL : lmstudioServerURL
            let normalised = LocalChat.normaliseURL(baseURL)
            guard !normalised.isEmpty else {
                providerModelFetchError[provider] = provider == .ollama
                    ? "Connect Ollama in Settings → Chat first."
                    : "Connect LM Studio in Settings → Chat first."
                return
            }
            loadingProviderModels.insert(provider)
            providerModelFetchError.removeValue(forKey: provider)
            Task {
                let result = await LocalChat.fetchModelsResult(baseURL: normalised)
                loadingProviderModels.remove(provider)
                switch result {
                case .success(let models) where models.isEmpty:
                    providerModelFetchError[provider] = provider == .ollama
                        ? "No models yet. Download one in Ollama first."
                        : "No models yet. Download one in LM Studio first."
                case .success(let models):
                    fetchedProviderModels[provider] = models
                    let current = provider == .ollama ? ollamaChatModel : lmstudioChatModel
                    if !models.contains(where: { $0.id == current }) {
                        let first = models.first!.id
                        if provider == .ollama { ollamaChatModel = first }
                        else                   { lmstudioChatModel = first }
                    }
                case .failure:
                    providerModelFetchError[provider] = "Cannot reach \(normalised). Is the server running?"
                }
            }
            return
        }
        // Remote providers: require API key
        guard let apiKey = KeychainStore.shared.get(provider.keychainKey), !apiKey.isEmpty else {
            providerModelFetchError[provider] = "No API key — add it in Settings."
            return
        }
        loadingProviderModels.insert(provider)
        providerModelFetchError.removeValue(forKey: provider)
        Task {
            let models: [(id: String, label: String)]
            switch provider {
            case .anthropic: models = await ClaudeService.fetchModels(apiKey: apiKey)
            case .google:    models = await ClaudeService.fetchGoogleModels(apiKey: apiKey)
            case .openai:    models = await ClaudeService.fetchOpenAIModels(apiKey: apiKey)
            case .ollama, .lmstudio: models = []  // handled above
            }
            loadingProviderModels.remove(provider)
            if models.isEmpty {
                providerModelFetchError[provider] = "Failed to load models. Check your API key."
            } else {
                fetchedProviderModels[provider] = models
                switch provider {
                case .anthropic:
                    if !models.contains(where: { $0.id == claudeModel }) {
                        claudeModel = models.first(where: { $0.id.contains("sonnet") })?.id ?? models.first!.id
                    }
                case .google:
                    if !models.contains(where: { $0.id == googleChatModel }) {
                        googleChatModel = models.first(where: { $0.id.contains("flash") })?.id ?? models.first!.id
                    }
                case .openai:
                    if !models.contains(where: { $0.id == openAIChatModel }) {
                        openAIChatModel = models.first(where: { $0.id.contains("mini") })?.id ?? models.first!.id
                    }
                case .ollama, .lmstudio: break
                }
            }
        }
    }

    /// The model currently active for chat (provider-aware).
    var activeChatModel: String {
        switch chatProvider {
        case .anthropic: return claudeModel
        case .google:    return googleChatModel
        case .openai:    return openAIChatModel
        case .ollama:    return ollamaChatModel
        case .lmstudio:  return lmstudioChatModel
        }
    }

    // Sound volume (0–0.2) — persisted, synced to SoundEngine
    @Published var soundVolume: Double = SettingsDefaults.soundVolume {
        didSet {
            UserDefaults.standard.set(soundVolume, forKey: "soundVolume")
            SoundEngine.shared.volume = Float(soundVolume)
            NewYearSound.shared.setVolume(NewYearSoundRules.volume(soundVolume))
        }
    }

    // The timer's alarm: an `AlarmSound` id, a volume of its own (0–1) and
    // whether it starts softly — persisted, the volume synced to AlarmPlayer
    @Published var alarmSound: String = SettingsDefaults.alarmSound {
        didSet { UserDefaults.standard.set(alarmSound, forKey: "alarmSound") }
    }
    @Published var alarmVolume: Double = SettingsDefaults.alarmVolume {
        didSet {
            UserDefaults.standard.set(alarmVolume, forKey: "alarmVolume")
            AlarmPlayer.shared.volume = Float(alarmVolume)
        }
    }
    @Published var alarmSoftStart: Bool = SettingsDefaults.alarmSoftStart {
        didSet { UserDefaults.standard.set(alarmSoftStart, forKey: "alarmSoftStart") }
    }

    // Context for prompt (window attach / file)
    @Published var promptContext: PromptContext? = nil

    // Dropped file (set during upload flow)
    @Published var droppedFile: DroppedFile? = nil

    /// Everything that came in on the same drop, `droppedFile` included.
    ///
    /// The flow still asks its question about the first one — a prompt or a
    /// mail is about a file, singular — but the label and the inbox copy
    /// account for all of them, which is what the spec's "3 fichiers" means.
    @Published var droppedFiles: [DroppedFile] = []

    /// What the upload views call what was dropped.
    var droppedLabel: String {
        droppedFiles.count > 1
            ? "\(droppedFiles.count) files"
            : (droppedFile?.name ?? "file")
    }

    // Short note message (shown in NoteView)
    @Published var noteMessage: String? = nil

    // Auto-close delay — persisted
    /// Seconds a notification holds the island open before folding away.
    /// Counted from the end of the open animation, so it is readable throughout.
    @Published var autoCloseInterval: TimeInterval = AppState.defaultAutoClose {
        didSet {
            // The Settings field is a bare `TextField`, so this is where a typo
            // stops being a number the island would have to honour.
            let clamped = min(max(autoCloseInterval, AppState.autoCloseRange.lowerBound),
                              AppState.autoCloseRange.upperBound)
            if clamped != autoCloseInterval { autoCloseInterval = clamped; return }
            UserDefaults.standard.set(autoCloseInterval, forKey: "autoCloseInterval")
        }
    }

    /// Seconds the compact island waits, with nothing happening, before it folds
    /// back into the notch — the "Hide after" field in Settings.
    ///
    /// Stored in seconds and shown in seconds. It was shown in minutes while
    /// nothing read it at all: the fold ran on a literal minute inside
    /// `IslandStateMachine`, so the box said three and the island went after one.
    /// `IslandWindowController.wireFSM` is what carries it across now.
    var absenceInterval: TimeInterval = SettingsDefaults.absence {
        didSet {
            UserDefaults.standard.set(absenceInterval, forKey: "absenceInterval")
            AppDelegate.shared?.islandController?.applyFoldPreferences()
        }
    }

    /// The island never folds away: with nothing left to say it stays as the
    /// compact bar under the notch instead of retracting into it.
    ///
    /// Off, which is what the Mac has always done. On a MacBook the fold is
    /// invisible anyway — hidden is the notch's own footprint over a cutout that
    /// is already black — so this is for an external display, or for anyone who
    /// would rather see Mochi than know it is there.
    var alwaysVisible: Bool = SettingsDefaults.alwaysVisible {
        didSet {
            UserDefaults.standard.set(alwaysVisible, forKey: "alwaysVisible")
            AppDelegate.shared?.islandController?.applyFoldPreferences()
        }
    }

    // Greeting threshold — how long hidden before greeting on reappear (default 2 min)
    var greetThresholdSeconds: TimeInterval = 120 {
        didSet { UserDefaults.standard.set(greetThresholdSeconds, forKey: "greetThreshold") }
    }

    // Hotkey to show island (e.g. ⌘⇧N)
    @Published var hotkeyEnabled: Bool = false {
        didSet { UserDefaults.standard.set(hotkeyEnabled, forKey: "hotkeyEnabled") }
    }
    var hotkeyFlags: UInt = NSEvent.ModifierFlags([.command, .shift]).rawValue {
        didSet { UserDefaults.standard.set(Int(hotkeyFlags), forKey: "hotkeyFlags") }
    }
    var hotkeyCode: UInt16 = 45 {  // 'n'
        didSet { UserDefaults.standard.set(Int(hotkeyCode), forKey: "hotkeyCode") }
    }

    // Hotkey to close the island (⌃⌥X). Off until asked for: a registered hot
    // key takes those keys away from every other app. Published, unlike the
    // pair above, because the controller re-registers it as soon as it changes
    // rather than reading it on each keystroke.
    @Published var closeHotkeyEnabled: Bool = SettingsDefaults.closeShortcutEnabled {
        didSet { UserDefaults.standard.set(closeHotkeyEnabled, forKey: "closeHotkeyEnabled") }
    }
    @Published var closeHotkeyFlags: UInt = NSEvent.ModifierFlags([.control, .option]).rawValue {
        didSet { UserDefaults.standard.set(Int(closeHotkeyFlags), forKey: "closeHotkeyFlags") }
    }
    @Published var closeHotkeyCode: UInt16 = 7 {  // 'x'
        didSet { UserDefaults.standard.set(Int(closeHotkeyCode), forKey: "closeHotkeyCode") }
    }
    /// macOS refused the close shortcut — taken by another app, or not one it
    /// allows. Settings says so rather than leaving a shortcut that does nothing.
    @Published var closeHotkeyFailed: Bool = false

    /// Whether the characters are drawn at all.
    ///
    /// Not the master switch. Everything the island does it goes on doing —
    /// the player, the messages, the timer, the pills, a file you drop — and
    /// every card closes the gutter it was leaving for a face. Two places keep
    /// theirs: the compact bar, and the drop, where Mochi *is* the progress.
    @Published var hideCharacters: Bool = false {
        didSet { UserDefaults.standard.set(hideCharacters, forKey: "hideCharacters") }
    }

    // MARK: – The docked tab

    /// What is pinned to the docked tab, in order: pill ids and
    /// `IslandEdgeAction` raw values, the ring's vocabulary.
    @Published var tabPinned: [String] = SettingsDefaults.tabPinned {
        didSet {
            if let data = try? JSONEncoder().encode(tabPinned) {
                UserDefaults.standard.set(data, forKey: "tabPinned")
            }
        }
    }

    /// Every character on the tab, one slot each, rather than Mochi alone.
    @Published var tabShowsAllCharacters: Bool = SettingsDefaults.tabShowsAllCharacters {
        didSet { UserDefaults.standard.set(tabShowsAllCharacters, forKey: "tabShowsAllCharacters") }
    }

    /// Which character the tab wears: `tabCharacterAutomatic` for the focused
    /// task's, as the bar does, or a pill id — a stable contract value, like
    /// the keys of `pillCharacters`.
    @Published var tabCharacter: String = SettingsDefaults.tabCharacter {
        didSet { UserDefaults.standard.set(tabCharacter, forKey: "tabCharacter") }
    }
    static let tabCharacterAutomatic = SettingsDefaults.tabCharacter

    /// The pinned buttons that wear their mascot in place of their icon, by
    /// id — a pill's own character in its colour, Mochi in the timer's or the
    /// site's colour, Mochi as a glass of water for Hydration. Chosen per
    /// button in Settings; the rest show their icon.
    @Published var tabMascots: [String] = SettingsDefaults.tabMascots {
        didSet {
            if let data = try? JSONEncoder().encode(tabMascots) {
                UserDefaults.standard.set(data, forKey: "tabMascots")
            }
        }
    }

    /// What the tab can hold: every pill but Claude Code, every built-in but
    /// the agents panel — the owner's call (2026-11-29). Availability is the
    /// column's own question (`tabSlots`), so a pin to something switched
    /// off is kept, not dropped.
    static func tabCanPin(_ id: String) -> Bool {
        if let a = IslandEdgeAction(rawValue: id) { return a.pinsToTab }
        return id != PillCatalog.claudeCodeID && PillCatalog.definition(for: id) != nil
    }

    /// Whether a pinned button can wear a mascot: every pill, and the
    /// built-ins that say so (`IslandEdgeAction.tabMascot`).
    static func tabHasMascot(_ id: String) -> Bool {
        if let a = IslandEdgeAction(rawValue: id) { return a.tabMascot }
        return PillCatalog.definition(for: id) != nil
    }

    /// The column as the user dragged it into shape, top to bottom, by slot
    /// key (`IslandTabLayout.Slot.key`) — Mochi and the cue and the
    /// characters as well as the pinned buttons, because every one of them
    /// can be taken hold of and moved. The "+" is never in it: it is always
    /// last. A key this does not name is new since the last drag and goes to
    /// the end, where a freshly pinned button has always gone.
    @Published var tabOrder: [String] = SettingsDefaults.tabOrder {
        didSet {
            if let data = try? JSONEncoder().encode(tabOrder) {
                UserDefaults.standard.set(data, forKey: "tabOrder")
            }
        }
    }

    /// What was right-clicked off the tab, by slot key: Mochi, the cue, a
    /// character. A pinned button is taken off by unpinning it instead, so
    /// one tick in the "+" card says whether it is there — never two.
    @Published var tabHidden: [String] = SettingsDefaults.tabHidden {
        didSet {
            if let data = try? JSONEncoder().encode(tabHidden) {
                UserDefaults.standard.set(data, forKey: "tabHidden")
            }
        }
    }

    /// A button being dragged along the tab, while it is. Never stored.
    @Published var tabDrag: IslandTabLayout.Drag? = nil

    /// The card the "+" opens, while it is up. Never stored.
    @Published var tabPickerOpen = false
    /// The slot under the pointer on a resting tab, for its hover.
    @Published var tabHoverSlot: Int? = nil

    /// The tab's column, top to bottom — what `IslandTabContent` draws and
    /// the controller hit-tests, from one list, so the two cannot disagree.
    var tabSlots: [IslandTabLayout.Slot] {
        let known = tabPinned.filter {
            Self.tabCanPin($0) && (IslandEdgeAction(rawValue: $0)?.isAvailable ?? true)
        }
        let cue = FocusTimer.shared.isEngaged
            || (HydrationStore.shared.enabled && HydrationStore.shared.awaiting)
        return IslandTabLayout.slots(pinned: known, characters: tabCharacterIDs, cue: cue,
                                     hidden: tabHidden, order: tabOrder)
    }

    /// The other characters the column can hold, hidden ones included: every
    /// task but the one the tab itself wears. The "+" card lists them too, so
    /// one that was right-clicked away has a tick to come back by.
    var tabCharacterIDs: [String] {
        guard tabShowsAllCharacters, !hideCharacters else { return [] }
        let wearer = tabCharacter == Self.tabCharacterAutomatic ? focusTask?.id : tabCharacter
        return tasks.map(\.id).filter { $0 != wearer }
    }

    /// Which slot Mochi stands in, or nil when he has been taken off the tab:
    /// where `botPosition` draws the island's own character on a docked tab.
    ///
    /// While a button is being dragged this is where he *draws* — stepping
    /// aside with the others — and when he is the one in hand it is the slot
    /// he would land in, `tabMochiDragY` holding his centre until he does.
    var tabMochiSlot: Int? {
        guard let i = tabSlots.firstIndex(of: .mochi) else { return nil }
        guard let drag = tabDrag else { return i }
        return IslandTabLayout.drawnIndex(i, drag: drag)
    }

    /// Mochi's centre while he is the button in hand — island-local, y down,
    /// as `IslandTabLayout` counts. Nil whenever he is not: a slot's own
    /// centre is the answer then.
    var tabMochiDragY: CGFloat? {
        guard let drag = tabDrag, tabSlots.firstIndex(of: .mochi) == drag.from else { return nil }
        return drag.y
    }

    /// A button let go in another slot: the column follows the pointer, and
    /// the order is kept by key, so Mochi and the cue and the characters move
    /// as freely as the pinned buttons do.
    ///
    /// What is not drawn — a built-in switched off, a task that has ended —
    /// keeps its place in the order and comes back to it.
    func moveTabSlot(from: Int, to: Int) {
        let slots = tabSlots
        guard let run = IslandTabLayout.movableRange(in: slots) else { return }
        let shown = slots[run].map(\.key)
        let next = IslandTabLayout.reordered(shown, from: from, to: to, run: run)
        guard next != shown else { return }
        let drawn = Set(next)
        tabOrder = next + tabOrder.filter { !drawn.contains($0) }
        // Settings reads the pinned list top to bottom, so it follows too.
        let pinned = next.compactMap(IslandTabLayout.pinnedID(ofKey:))
        let moved = Set(pinned)
        tabPinned = pinned + tabPinned.filter { !moved.contains($0) }
    }

    /// Right-clicked on the tab: the slot goes, there and then. A pinned
    /// button is unpinned — one tick in the "+" card, not two — and anything
    /// else is put away by key, which the same card ticks back.
    func hideTabSlot(_ slot: IslandTabLayout.Slot) {
        guard IslandTabLayout.removable(slot) else { return }
        if case .pinned(let id) = slot {
            tabPinned.removeAll { $0 == id }
            return
        }
        if !tabHidden.contains(slot.key) { tabHidden.append(slot.key) }
    }

    /// Its row in the "+" card, ticked again: back where the order left it.
    func showTabSlot(key: String) {
        tabHidden.removeAll { $0 == key }
    }

    /// The task a tab slot draws a character for: the loaded one, or a stand-in
    /// built from the catalogue, so a pill that is switched off still has a
    /// face and a colour — or from the built-in, for the timer's, the site's
    /// and the water's mascots, in their colours.
    func tabTask(for pillId: String) -> AgentTask {
        if let task = tasks.first(where: { $0.id == pillId }) { return task }
        if let a = IslandEdgeAction(rawValue: pillId) {
            return AgentTask(id: pillId, name: a.title, color: a.colorHex,
                             state: .idle, steps: [], source: .claudeCode, isIntegration: true)
        }
        let def = PillCatalog.definition(for: pillId)
        return AgentTask(id: pillId, name: def?.name ?? pillId, color: def?.color ?? "#8E939C",
                         state: .idle, steps: [], source: def?.source ?? .claudeCode, isIntegration: true)
    }

    /// Snow on the island's floor, from 15 November to 6 January.
    ///
    /// On unless somebody turns it off: it is a season, and a season nobody has
    /// to go looking for. The dates are `MochiFestive.isInSeason`, the ones the
    /// Christmas wardrobe keeps, and outside them this does nothing at all.
    @Published var islandSnow: Bool = SettingsDefaults.islandSnow {
        didSet { UserDefaults.standard.set(islandSnow, forKey: "islandSnow") }
    }

    /// A light round the island when a Mattermost or an Ato message opens it:
    /// blue until it is answered, green then (`MessageLight`).
    ///
    /// Off until somebody turns it on. Its own switch, all year round, and
    /// nothing to do with the snow: either, both or neither.
    @Published var messageLight: Bool = SettingsDefaults.messageLight {
        didSet { UserDefaults.standard.set(messageLight, forKey: "messageLight") }
    }

    /// The countdown, the wish and the fireworks at the turn of the year
    /// (`NewYear`). On, like the snow, and offered in Settings until 6 January.
    @Published var newYearShow: Bool = SettingsDefaults.newYearShow {
        didSet { UserDefaults.standard.set(newYearShow, forKey: "newYearShow") }
    }

    /// Christmas music when Notchy starts, from 15 November to 6 January.
    ///
    /// On by default, like the snow. Only the start with the greeting hangs on
    /// it: the Christmas album on the player plays the music whenever it is
    /// clicked, because a click is somebody asking for it. Turning this off
    /// stops music that is already playing too — "no Christmas music" means
    /// now, not from the next launch.
    @Published var christmasMusic: Bool = SettingsDefaults.christmasMusic {
        didSet {
            UserDefaults.standard.set(christmasMusic, forKey: "christmasMusic")
            #if !APPSTORE
            if !christmasMusic { ChristmasMusicPlayer.shared.stop() }
            #endif
        }
    }

    // Which character each pill wears, and the one everything else gets.
    //
    // Keyed by pill id, which is a stable contract value, so a stored choice
    // survives renames of everything else. Not a field on AgentTask: those are
    // rebuilt from PillCatalog whenever a pill is toggled, and anything kept
    // there would be thrown away with them.
    @Published var pillCharacters: [String: MochiCharacter] = [:] {
        didSet {
            if let data = try? JSONEncoder().encode(pillCharacters) {
                UserDefaults.standard.set(data, forKey: "pillCharacters")
            }
        }
    }

    @Published var defaultCharacter = MochiCharacter() {
        didSet {
            UserDefaults.standard.set(defaultCharacter.storageString, forKey: "defaultCharacter")
        }
    }

    /// The character a given pill wears, falling back to the default.
    func character(for pillId: String?) -> MochiCharacter {
        guard let pillId else { return defaultCharacter }
        if let own = pillCharacters[pillId] { return own }
        // A pill may ship with a face of its own. Fallback only: a character
        // chosen for it still wins, and a pill without one goes on getting the
        // default exactly as before.
        return PillCatalog.definition(for: pillId)?.character ?? defaultCharacter
    }

    // Active integration pills (main workspace pill excluded). Max 4.
    /// What a fresh install starts with, and what a wiped-out upgrade falls
    /// back to. Named so both uses read the same list.
    static let defaultActiveIntegrations: Set<String> = [
        "integration_notifications", "integration_mattermost",
        "integration_ato", "integration_music",
    ]

    @Published var activeIntegrations: Set<String> = AppState.defaultActiveIntegrations {
        didSet {
            if let data = try? JSONEncoder().encode(Array(activeIntegrations)) {
                UserDefaults.standard.set(data, forKey: "activeIntegrations")
            }
        }
    }

    /// The buttons hung off the island's edges, in the order they sit there.
    ///
    /// Deliberately independent of `activeIntegrations`. That set says which
    /// pills have a task and appear inside the island; this says what the
    /// pointer can reach without opening it, and the two are different
    /// questions — a pill you rarely need can still be worth a button, and
    /// `openPill` makes its task when it is first used. Keeping them apart is
    /// also what lets the ring ignore the cap of four the old pill rail left
    /// behind.
    ///
    /// `nil` means "not chosen yet" and is filled from the active pills on
    /// first use, so an existing install arrives with a sensible ring instead
    /// of an empty one.
    @Published var islandEdgeButtons: [IslandEdgeButton]? = nil {
        didSet {
            if let islandEdgeButtons, let data = try? JSONEncoder().encode(islandEdgeButtons) {
                UserDefaults.standard.set(data, forKey: "islandEdgeButtons")
            } else {
                UserDefaults.standard.removeObject(forKey: "islandEdgeButtons")
            }
        }
    }

    /// What the ring actually shows: the user's choice, or a default dealt from
    /// the pills they already made active.
    var edgeButtons: [IslandEdgeButton] {
        if let islandEdgeButtons { return islandEdgeButtons }
        let ordered = PillCatalog.available
            .map(\.id)
            .filter { activeIntegrations.contains($0) }
        return IslandEdgeLayout.defaults(pills: ordered)
    }

    /// The ring the island draws, and therefore the one the pointer can hit:
    /// `edgeButtons` without the Agenda or Jarvis while they are off. Filtered
    /// here rather than out of the stored list, so switching one off and on
    /// again gives the disc back where the user had put it.
    var drawnEdgeButtons: [IslandEdgeButton] {
        let off = [IslandEdgeAction.agenda, .jarvis].filter { !$0.isAvailable }.map(\.rawValue)
        return edgeButtons.filter { !off.contains($0.action) }
    }

    // Pending API result
    @Published var searchResult: SearchResult? = nil

    // Chat conversation history
    @Published var chatHistory: [ChatMessage] = []

    // Pending approval request from Claude Code hook
    @Published var pendingApproval: ApprovalInfo? = nil

    // Pending AskUserQuestion from Claude Code hook
    @Published var pendingQuestion: AskQuestion? = nil

    // Per-pill flat list of FileDiffs, in order of reception.
    // Not @Published — steps[] changes already trigger redraws.
    var sessionDiffs: [String: [FileDiff]] = [:]
    private var sessionDiffTimers: [String: DispatchWorkItem] = [:]
    // Monotonically increasing — never reset, not even in clearSessionDiffs.
    private var nextDiffId: Int = 0

    @discardableResult
    func appendSessionDiff(_ diff: FileDiff, for pillId: String) -> Int {
        var d = diff
        d.id = nextDiffId
        nextDiffId += 1
        if sessionDiffs[pillId] == nil { sessionDiffs[pillId] = [] }
        sessionDiffs[pillId]!.append(d)
        // Keep at most 50 diffs per pill; drop oldest first
        while sessionDiffs[pillId]!.count > 50 {
            sessionDiffs[pillId]!.removeFirst()
        }
        resetSessionDiffTimer(for: pillId)
        return d.id
    }

    func clearSessionDiffs(for pillId: String) {
        sessionDiffTimers[pillId]?.cancel()
        sessionDiffTimers.removeValue(forKey: pillId)
        sessionDiffs.removeValue(forKey: pillId)
        // nextDiffId intentionally NOT reset — ids remain unique across sessions
    }

    /// Unique touched files for a pill, in first-touch order, with summed totals.
    func touchedFiles(for pillId: String) -> [(path: String, added: Int, removed: Int)] {
        guard let diffs = sessionDiffs[pillId] else { return [] }
        var seen: [String: (added: Int, removed: Int)] = [:]
        var order: [String] = []
        for d in diffs {
            if seen[d.path] == nil { order.append(d.path) }
            let p = seen[d.path] ?? (0, 0)
            seen[d.path] = (p.added + d.added, p.removed + d.removed)
        }
        return order.map { path in let t = seen[path]!; return (path, t.added, t.removed) }
    }

    private func resetSessionDiffTimer(for pillId: String) {
        sessionDiffTimers[pillId]?.cancel()
        // Scheduled on main, like every other DispatchWorkItem in the app.
        // This type is @MainActor, so the item's body is too, and Swift 6
        // checks that where it runs: an hour later, on a global queue, that
        // check would have taken the app down with it.
        let work = DispatchWorkItem { [weak self] in
            self?.clearSessionDiffs(for: pillId)
        }
        sessionDiffTimers[pillId] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3600, execute: work)
    }

    #if !APPSTORE
    @Published var musicPlaying: Bool = false
    /// Something is loaded, playing or paused.
    ///
    /// Mirrored out of `MusicController` because geometry is decided from
    /// `AppState` — `homeShowsPlayer` below is read by the window controller and
    /// by `BotPlacement`, neither of which observes the controller.
    @Published var musicHasTrack: Bool = false
    @Published var musicAutomationDenied: Bool = false
    #endif


    // ChatGPT website in the island. On for a new install (see `load`), off for one that
    // already had its settings: the chat tab is ChatGPT from the first launch. Being on
    // still contacts nobody by itself — `WebChatController.activate` loads chatgpt.com
    // only once the chat tab is open, so the first call to OpenAI is the user's tap.
    @Published var webChatEnabled: Bool = false {
        didSet { UserDefaults.standard.set(webChatEnabled, forKey: "webChatEnabled") }
    }
    /// When on, the chat tab opens the website instead of the built-in chat.
    @Published var useWebChat: Bool = false {
        didSet { UserDefaults.standard.set(useWebChat, forKey: "useWebChat") }
    }

    /// The view the chat tab should open.
    var chatTabView: IslandView {
        #if APPSTORE
        return .prompt
        #else
        return (webChatEnabled && useWebChat) ? .webchat : .prompt
        #endif
    }

    /// True while what is on the island is a screen rather than a card.
    ///
    /// A card is something that happened — it arrives, it is read, it folds
    /// away on its own. A screen is somewhere the user went: the site, the
    /// ChatGPT page. Nothing but the user may take one away, so this blocks
    /// every timer, every hold and every alert that would otherwise replace it
    /// mid-sentence. `closeScreen()` is the way out.
    ///
    /// Read from the layout table rather than listed here, because `.large` is
    /// already the word that table uses for exactly this distinction.
    ///
    /// Only while the island is open: a view left behind by a collapse must not
    /// keep holding a compact island that is no longer showing it.
    var viewHoldsIslandOpen: Bool { mode == .expanded && view.isScreen }

    /// The card on screen is one for writing to somebody: the direct card, or
    /// the "New message" one.
    var isComposing: Bool { mode == .expanded && (view == .direct || view == .compose) }

    /// What is written on the card for writing to somebody, each time it
    /// changes. Words hold the card, and pin it against an Escape meant for
    /// another app; taken back to nothing, it goes back to waiting for the
    /// pointer, as it did when it opened — the card shrinks as they go, and the
    /// pointer that was on its last line would otherwise be read as leaving.
    ///
    /// Looking through the emoji is writing too, before there is a word of it.
    func noteDraft(_ words: String, choosing: Bool = false) {
        let had = composeHasDraft
        composeHasDraft = !words.isEmpty || choosing
        isPinned = composeHasDraft
        if had, !composeHasDraft {
            NotificationCenter.default.post(name: .islandAwaitsPointer, object: nil)
        }
    }

    /// Somebody is writing, or has just asked to. Not a reason for the island
    /// to stay open — `ComposeRules.holdsCard` is — but one for anything that
    /// can wait not to take the card from them.
    var isWriting: Bool { isReplying || isComposing }

    /// The built-in chat is on screen with something in it — see
    /// `chatInProgress`.
    ///
    /// The view has to be asked for as well as the flag: `IslandContentView`
    /// builds every view at once, so the chat is alive behind Home and would
    /// otherwise go on holding the island open from a tab nobody is looking at.
    var chatHoldsIsland: Bool { view == .prompt && chatInProgress }

    // MARK: - Init (loads persisted settings)

    private init() {
        let ud = UserDefaults.standard

        if let v = ud.object(forKey: "coucouEnabled") as? Bool  { isEnabled    = v }
        if let v = ud.object(forKey: "soundEnabled") as? Bool   { soundEnabled = v }
        if let v = ud.object(forKey: "messageBanners") as? Bool { messageBanners = v }
        if let v = ud.object(forKey: "messageFullBody") as? Bool { messageFullBody = v }
        // Clamped on the way in: a number out of range would draw a button
        // that lies about where it lands.
        if let v = ud.object(forKey: "skipBackSeconds") as? Int {
            skipBackSeconds = Self.clampSkip(v)
        }
        if let v = ud.object(forKey: "skipForwardSeconds") as? Int {
            skipForwardSeconds = Self.clampSkip(v)
        }
        if let v = ud.object(forKey: "soundVolume")  as? Double { soundVolume  = v }
        if let v = ud.string(forKey: "alarmSound") { alarmSound = AlarmSound.find(v).id }
        if let v = ud.object(forKey: "alarmVolume") as? Double {
            alarmVolume = min(max(v, SettingsDefaults.alarmVolumeRange.lowerBound),
                              SettingsDefaults.alarmVolumeRange.upperBound)
        }
        if let v = ud.object(forKey: "alarmSoftStart") as? Bool { alarmSoftStart = v }
        if let v = ud.string(forKey: "claudeModel"),
           !v.trimmingCharacters(in: .whitespaces).isEmpty { claudeModel = v }
        if let v = ud.string(forKey: "chatProvider"), let p = ChatProvider(rawValue: v) { chatProvider = p }
        if let v = ud.string(forKey: "islandPosition"), !v.isEmpty { islandPosition = v }
        if let v = ud.string(forKey: "googleChatModel"), !v.isEmpty { googleChatModel = v }
        if let v = ud.string(forKey: "openAIChatModel"), !v.isEmpty { openAIChatModel = v }
        if let v = ud.string(forKey: "ollamaChatModel"), !v.isEmpty { ollamaChatModel = v }
        if let v = ud.string(forKey: "lmstudioChatModel"), !v.isEmpty { lmstudioChatModel = v }
        if let v = ud.string(forKey: "ollamaServerURL"), !v.isEmpty { ollamaServerURL = v }
        if let v = ud.string(forKey: "lmstudioServerURL"), !v.isEmpty { lmstudioServerURL = v }
        // Migrate old 60s default → 15s
        if let v = ud.object(forKey: "autoCloseInterval") as? Double {
            // 60 and 15 were both defaults back when this number also governed
            // how long the island lingered after the mouse left. The island now
            // follows the pointer, so this only has to be long enough to read a
            // notification — and nobody chose either of the old values.
            autoCloseInterval = AppState.supersededAutoClose.contains(v)
                ? AppState.defaultAutoClose : v
        }
        // The Agents tab is gone. Its raw value is still what the Settings
        // window would open on, and the sidebar selection binds to a tag that
        // no longer exists — the detail pane falls back to General while no row
        // is highlighted, which reads as a broken window rather than a removed
        // page. Anyone who was last on it lands on General instead.
        if ud.string(forKey: "settingsSection") == "agents" {
            ud.set("general", forKey: "settingsSection")
        }
        if let v = ud.object(forKey: "absenceInterval")   as? Double { absenceInterval   = v }
        if let v = ud.object(forKey: "alwaysVisible")     as? Bool   { alwaysVisible     = v }
        if let v = ud.object(forKey: "greetThreshold")    as? Double { greetThresholdSeconds = v }
        if let v = ud.object(forKey: "hotkeyEnabled") as? Bool  { hotkeyEnabled = v }
        if let v = ud.object(forKey: "hotkeyFlags")   as? Int   { hotkeyFlags = UInt(v) }
        if let v = ud.object(forKey: "hotkeyCode")    as? Int   { hotkeyCode = UInt16(v) }
        if let v = ud.object(forKey: "closeHotkeyEnabled") as? Bool { closeHotkeyEnabled = v }
        if let v = ud.object(forKey: "closeHotkeyFlags")   as? Int  { closeHotkeyFlags = UInt(v) }
        if let v = ud.object(forKey: "closeHotkeyCode")    as? Int  { closeHotkeyCode = UInt16(v) }
        if let v = ud.object(forKey: "notchDisplayHeight") as? Double { notchDisplayHeight = CGFloat(v) }
        if let v = ud.object(forKey: "plainDisplayHeight") as? Double { plainDisplayHeight = CGFloat(v) }
        if let v = ud.string(forKey: "homeContent"),
           let parsed = HomeContent(rawValue: HomeContent.migratedRawValue(v)) { homeContent = parsed }
        if let v = ud.string(forKey: "language"),
           let parsed = AppLanguage(rawValue: v) { language = parsed }
        if let v = ud.string(forKey: "userName") { userName = v }
        // A Mac that has never been through the welcome is a new install; read before the
        // line below, whose didSet writes the key.
        #if APPSTORE
        // No ChatGPT here: its switch is not in Settings, and the controller's view guard
        // is compiled out, so on would load the site on any expanded view.
        let freshInstall = false
        #else
        let freshInstall = ud.object(forKey: "onboardingVersion") == nil
        #endif
        onboardingVersion = ud.integer(forKey: "onboardingVersion")
        if let d = ud.data(forKey: "displaySelection"),
           let a = try? JSONDecoder().decode([String].self, from: d) { displaySelection = Set(a) }
        // After the selection: with no mode stored yet, the selection decides it.
        islandDisplayMode = IslandDisplays.migratedMode(
            stored: ud.string(forKey: "islandDisplayMode"), selection: displaySelection)
        if let d = ud.dictionary(forKey: "islandPositions") as? [String: String] { islandPositions = d }
        if let d = ud.data(forKey: "activeIntegrations"),
           let a = try? JSONDecoder().decode([String].self, from: d) {
            // ClickMassa is gone and Ato took its conversations: whoever had
            // its pill on gets Ato's in the same slot, rather than a slot
            // that silently empties.
            activeIntegrations = Set(a.map { $0 == "integration_clickmassa" ? "integration_ato" : $0 })
        }
        if let d = ud.data(forKey: "pillCharacters"),
           let m = try? JSONDecoder().decode([String: MochiCharacter].self, from: d) {
            pillCharacters = m
        }
        if let v = ud.string(forKey: "defaultCharacter") {
            defaultCharacter = MochiCharacter(storage: v)
        }
        hideCharacters = ud.bool(forKey: "hideCharacters")
        if let d = ud.data(forKey: "tabPinned"),
           let a = try? JSONDecoder().decode([String].self, from: d) { tabPinned = a }
        if let v = ud.object(forKey: "tabShowsAllCharacters") as? Bool { tabShowsAllCharacters = v }
        if let v = ud.string(forKey: "tabCharacter") { tabCharacter = v }
        if let d = ud.data(forKey: "tabMascots"),
           let a = try? JSONDecoder().decode([String].self, from: d) { tabMascots = a }
        if let d = ud.data(forKey: "tabOrder"),
           let a = try? JSONDecoder().decode([String].self, from: d) { tabOrder = a }
        if let d = ud.data(forKey: "tabHidden"),
           let a = try? JSONDecoder().decode([String].self, from: d) { tabHidden = a }
        if let v = ud.object(forKey: "messageLight") as? Bool { messageLight = v }
        if let v = ud.object(forKey: "islandSnow") as? Bool { islandSnow = v }
        if let v = ud.object(forKey: "newYearShow") as? Bool { newYearShow = v }
        if let v = ud.object(forKey: "christmasMusic") as? Bool { christmasMusic = v }
        showAgentsPanel = ud.bool(forKey: "showAgentsPanel")
        // A size stored under an older build can sit outside the range the
        // slider now offers. Clamp on the way in, so the number in Settings and
        // the size the island actually takes never disagree.
        if ud.object(forKey: "largeIslandWidth") != nil {
            let w = CGFloat(ud.double(forKey: "largeIslandWidth"))
            largeIslandWidth = min(max(w, Self.largeWidthRange.lowerBound),
                                   Self.largeWidthRange.upperBound)
        }
        if ud.object(forKey: "largeIslandHeight") != nil {
            let h = CGFloat(ud.double(forKey: "largeIslandHeight"))
            largeIslandHeight = min(max(h, Self.largeHeightRange.lowerBound),
                                    Self.largeHeightRange.upperBound)
        }
        if let d = ud.data(forKey: "islandEdgeButtons"),
           let b = try? JSONDecoder().decode([IslandEdgeButton].self, from: d) { islandEdgeButtons = b }
        // Hydration and the Agenda left the header for the ring. A ring the
        // user already arranged gets them underneath once, the way a fresh one
        // is dealt them; after that, removing them is the user's to keep.
        if !ud.bool(forKey: "edgeRingHasHydrationAgenda") {
            if let saved = islandEdgeButtons {
                islandEdgeButtons = IslandEdgeLayout.addingMoved(to: saved)
            }
            ud.set(true, forKey: "edgeRingHasHydrationAgenda")
        }
        // A stored choice stands; with none, a new install starts on ChatGPT and an older
        // one keeps the built-in chat it had.
        webChatEnabled = (ud.object(forKey: "webChatEnabled") as? Bool) ?? freshInstall
        useWebChat = (ud.object(forKey: "useWebChat") as? Bool) ?? freshInstall

        // Sync SoundEngine volume on launch
        SoundEngine.shared.volume = Float(soundVolume)
        AlarmPlayer.shared.volume = Float(alarmVolume)

        // Always load integration pills
        loadIntegrationTasks()
    }

    #if !APPSTORE
    #endif

    // MARK: - Computed

    /// The timer is the card on screen: its tab, or Home when Home is it.
    var showsTimer: Bool {
        mode == .expanded && (view == .timer || (view == .overview && homeContent == .timer && !homeShowsPlayer))
    }

    /// Home is holding the player, with something in it.
    ///
    /// Two routes reach the same card: Home on automatic while something plays,
    /// or the Now Playing pill in focus. Both need the taller geometry, and an
    /// empty player needs neither — it is one line of text, which fits the 160
    /// Home has always had and leaves Mochi in the gutter where every other
    /// empty card keeps him.
    var homeShowsPlayer: Bool {
        #if !APPSTORE
        // The rule lives in HomeContent so that the card and the geometry ask
        // one question, and so that it can be tested without an AppState.
        return homeContent.playerTakesHome(hasTrack: musicHasTrack,
                                           focusedPillID: focusTask?.id)
        #else
        return false
        #endif
    }

    var focusTask: AgentTask? {
        tasks.first { $0.id == focusId } ?? tasks.first
    }

    /// The pill whose character and colour the island should be wearing.
    ///
    /// Not `focusTask`: a view that speaks for one service outranks whatever
    /// was clicked last, or clicking Now Playing while Mattermost's list is up
    /// drops Now Playing's face into Mattermost's card. `IslandOwner` holds the
    /// rule, away from here, so it can be tested without opening the island.
    var characterOwnerID: String? {
        let inbox = MessageInbox.shared
        switch IslandOwner.owner(view: view,
                                 listSource: inbox.listSource?.pillID,
                                 listShowsAll: inbox.listShowsAll,
                                 activeMessageSource: inbox.active?.source.pillID,
                                 focusID: focusTask?.id) {
        case .pill(let id):   return id
        case .everyService:   return PillCatalog.notificationsID
        case .none:           return nil
        }
    }

    /// The brand colour that goes with `characterOwnerID`, or nil for a task
    /// pill, whose body is painted from its state instead.
    var characterOwnerColor: String? {
        guard let id: String = characterOwnerID else { return nil }
        let task: AgentTask? = tasks.first { $0.id == id }
        // A Claude Code session is not an integration and keeps its gradient.
        if let task, !task.isIntegration { return nil }
        if let brand: String = PillCatalog.definition(for: id)?.color { return brand }
        return task?.color
    }

    var effectiveState: BotState {
        stateOverride ?? focusTask?.state ?? .idle
    }

    /// Who is awake, pill by pill, as `PillPresenceWatcher` last worked it out.
    /// A pill that is not in here is awake.
    @Published var pillPresence: [String: PillPresence] = [:]

    func presence(of pillID: String?) -> PillPresence {
        guard let pillID else { return .awake }
        return pillPresence[pillID] ?? .awake
    }

    /// Whether the island's own Mochi follows the pill he is wearing to sleep
    /// right now, and whose sleep that is.
    var wornPresence: PillPresence {
        guard stateOverride == nil,
              IslandOwner.wearsPresence(view: view, expanded: mode == .expanded) else { return .awake }
        return presence(of: characterOwnerID)
    }

    /// What the island's own Mochi shows: `effectiveState`, asleep when the
    /// pill he is wearing is not in use and has nothing to say.
    ///
    /// `effectiveState` stays the pill's real state — hit-testing, the hooks
    /// and Home read that. This is only what is drawn.
    var displayState: BotState {
        effectiveState.shown(wornPresence)
    }

    /// The colour that goes with `displayState`: `characterOwnerColor`, faded
    /// while that pill's service cannot be reached.
    var displayOwnerColor: String? {
        guard let brand: String = characterOwnerColor else { return nil }
        return PillPresenceRules.bodyHex(brand, wornPresence)
    }

    // MARK: - Task management

    func addTask(_ task: AgentTask) {
        guard !tasks.contains(where: { $0.id == task.id }) else { return }
        tasks.append(task)
        if focusId == nil { focusId = task.id }
        syncMode()
        syncView()
    }

    func removeTask(id: String) {
        // Declared pills reset to idle rather than vanishing; the always-loaded
        // one counts as declared whether or not it is in `activeIntegrations`.
        let isProtected = id == PillCatalog.alwaysLoadedID
        let isActiveDecl = PillCatalog.definition(for: id) != nil && activeIntegrations.contains(id)
        if isProtected || isActiveDecl {
            if let idx = tasks.firstIndex(where: { $0.id == id }) {
                let catalogName = PillCatalog.definition(for: id)?.name
                tasks[idx].state      = .idle
                tasks[idx].steps      = []
                tasks[idx].stepIndex  = 0
                tasks[idx].pillBadge  = nil
                if let n = catalogName { tasks[idx].name = n }
            }
            return
        }
        // Undeclared or declared-but-not-active: remove
        tasks.removeAll { $0.id == id }
        if focusId == id { focusId = restingFocusID }
        syncMode()
        syncView()
    }

    func updateTask(id: String, state: BotState) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[idx].state = state
    }

    func setFocus(_ id: String) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        focusId = id
        tasks[idx].pillBadge = nil  // clear badge when user brings task to focus
    }

    func syncMode() {
        // Off, nothing arriving may put the island back on screen: a task
        // landing here would otherwise set .compact behind the controller's back.
        guard isEnabled else { mode = .hidden; return }
        // In the hand, it stays the resting island it was picked up as.
        guard !islandCarried else { return }
        // If no tasks and not expanded/peek, go hidden
        if tasks.isEmpty && mode == .compact {
            mode = .hidden
        } else if !tasks.isEmpty && mode == .hidden && isPresent {
            mode = .compact
        }
    }

    func syncView() {
        guard mode == .expanded else { return }
        if view == .empty && !tasks.isEmpty { view = .overview }
        else if view == .overview && tasks.isEmpty { view = .empty }
    }

    /// Load catalog pills into tasks, respecting activeIntegrations. Safe to call multiple times.
    func loadIntegrationTasks() {
        let catalog = PillCatalog.available
        // Sanitize: remove saved IDs not in catalog
        let catalogIds = Set(catalog.map { $0.id })
        let kept = activeIntegrations.filter { catalogIds.contains($0) }
        // Everything the user had chosen may have just been deleted from the
        // catalog. Writing the empty result back would destroy their choices
        // and leave an island with no pills, no tasks and no edge ring — so an
        // empty result means "seed the survivors" rather than "they chose
        // nothing". Someone who really wants none can still switch all four
        // off, because that set is non-empty on the way in.
        activeIntegrations = kept.isEmpty ? Self.defaultActiveIntegrations : kept
        // The same deletion can leave dead ids hung off the island's edges,
        // where nothing filtered them: they drew as grey buttons labelled with
        // the raw id and did nothing when clicked.
        if let saved = islandEdgeButtons {
            let live = saved.filter { catalogIds.contains($0.action)
                                   || IslandEdgeAction(rawValue: $0.action) != nil }
            if live.count != saved.count { islandEdgeButtons = live }
        }
        // And off the docked tab, for the same reason.
        let livePinned = tabPinned.filter {
            (catalogIds.contains($0) || IslandEdgeAction(rawValue: $0) != nil) && Self.tabCanPin($0)
        }
        if livePinned.count != tabPinned.count { tabPinned = livePinned }
        let liveMascots = tabMascots.filter { Self.tabHasMascot($0) && Self.tabCanPin($0) }
        if liveMascots.count != tabMascots.count { tabMascots = liveMascots }
        if tabCharacter != Self.tabCharacterAutomatic && !catalogIds.contains(tabCharacter) {
            tabCharacter = Self.tabCharacterAutomatic
        }
        // The always-loaded pill never sits in `activeIntegrations`: that is
        // what the user switched on, and this one they cannot turn off.
        if let always = PillCatalog.alwaysLoadedID { activeIntegrations.remove(always) }
        for def in catalog {
            let shouldLoad = def.id == PillCatalog.alwaysLoadedID || activeIntegrations.contains(def.id)
            let loaded = tasks.contains(where: { $0.id == def.id })
            if shouldLoad && !loaded {
                let task = AgentTask(id: def.id, name: def.name, color: def.color,
                                     state: .idle, steps: [], source: def.source, isIntegration: true)
                tasks.append(task)
            }
            if !shouldLoad && loaded {
                tasks.removeAll { $0.id == def.id }
            }
        }
        sortTasksByCatalog()
        if focusId == nil { focusId = restingFocusID }
        syncMode()
    }

    /// Who holds focus when nobody was asked for: the pill the resting Mochi
    /// wears. The Notifications pill when it is on — white, the island's own,
    /// and what a fresh Home shows — otherwise the first pill there is.
    var restingFocusID: String? {
        tasks.first { $0.id == PillCatalog.notificationsID }?.id ?? tasks.first?.id
    }

    /// Toggle a catalog pill on/off.
    /// The always-loaded pill is not toggleable: it has no off state.
    /// Any number of the rest, and — where nothing is always loaded — never
    /// fewer than one. (Four at most until 2026-12-23; the owner's call.)
    func toggleIntegration(_ id: String) {
        guard id != PillCatalog.alwaysLoadedID else { return }
        guard PillCatalog.available.contains(where: { $0.id == id }) else { return }
        if activeIntegrations.contains(id) {
            // The last pill stays on where nothing is always loaded: an island
            // with no pill has no Mochi and hides itself, and the way back
            // would be a Settings window nobody thinks to open.
            guard PillCatalog.alwaysLoadedID != nil || activeIntegrations.count > 1 else { return }
            activeIntegrations.remove(id)
            tasks.removeAll { $0.id == id }
            if focusId == id { focusId = restingFocusID }
        } else {
            activeIntegrations.insert(id)
            if let def = PillCatalog.available.first(where: { $0.id == id }),
               !tasks.contains(where: { $0.id == id }) {
                let task = AgentTask(id: def.id, name: def.name, color: def.color,
                                     state: .idle, steps: [], source: def.source, isIntegration: true)
                tasks.append(task)
                sortTasksByCatalog()
            }
        }
        syncMode()
    }

    /// Sort tasks so catalog pills are in catalog order, undeclared pills sit right after
    /// integration_claude (matching HookServer insertion behaviour), and the rest follows.
    private func sortTasksByCatalog() {
        let order = PillCatalog.available.enumerated()
            .reduce(into: [String: Int]()) { $0[$1.element.id] = $1.offset }
        let catalogPills    = tasks.filter { order[$0.id] != nil }
        let undeclaredPills = tasks.filter { order[$0.id] == nil }
        let sortedCatalog   = catalogPills.sorted { (order[$0.id] ?? 0) < (order[$1.id] ?? 0) }
        if let claudeIdx = sortedCatalog.firstIndex(where: { $0.id == PillCatalog.alwaysLoadedID }) {
            var result: [AgentTask] = Array(sortedCatalog[...claudeIdx])
            result.append(contentsOf: undeclaredPills)
            if claudeIdx + 1 < sortedCatalog.count {
                result.append(contentsOf: sortedCatalog[(claudeIdx + 1)...])
            }
            tasks = result
        } else {
            tasks = undeclaredPills + sortedCatalog
        }
    }

}

// MARK: - Supporting types

enum PromptContext {
    case window(appName: String, title: String, url: String?)
    case file(name: String, fileURL: URL?)
}

struct DroppedFile {
    var url: URL
    var name: String
}

struct SearchResult {
    var title: String
    var items: [ResultItem]
    var note: String?
}

struct ResultItem {
    var label: String
    var detail: String
    var url: String?
}

// MARK: - Vercel

enum ChatRole { case user, assistant }

struct ChatMessage: Identifiable, Equatable {
    let id = UUID()
    let role: ChatRole
    var content: String   // var for streaming updates
}
