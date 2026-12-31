import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The live delegate.
    ///
    /// `NSApp.delegate as? AppDelegate` does **not** work in this app and never
    /// did: `@NSApplicationDelegateAdaptor` installs SwiftUI's own shim as the
    /// application delegate and forwards to ours, so `NSApp.delegate` is some
    /// `NSApplicationDelegate` that is not this class, and every such cast
    /// silently returns nil. That is why the settings window could not reach the
    /// island — and why the master switch there never did anything either.
    static private(set) weak var shared: AppDelegate?

    var statusItem: NSStatusItem?
    private(set) var islandController: IslandWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        // Ignore SIGPIPE — prevents crash when nb-hook closes socket before we write response
        signal(SIGPIPE, SIG_IGN)
        // Warm up Keychain cache on main thread BEFORE any poller or view touches it
        _ = KeychainStore.shared
        NSApp.setActivationPolicy(.accessory)
        setupMenuBarItem()
        DragTour.recover()
        setupIsland()
        // After the island, which shows the ring's Accessibility card.
        AppRingCoordinator.shared.start()
        #if !APPSTORE
        // Started here, after the island is listening for `.updateOffered`.
        // It used to be created on first use — Settings, or the menu's Check
        // for Updates — so a copy nobody opened Settings on never ran its
        // schedule at all, and never learnt a new version existed.
        _ = Updater.shared
        #endif
    }

    // MARK: - Menu bar

    private func setupMenuBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem?.button else { return }
        button.image = NSImage(named: "MenuBarIcon") ?? NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "Notchy")
        button.image?.size = NSSize(width: 24, height: 18)
        button.image?.accessibilityDescription = "Notchy"
        button.image?.isTemplate = true

        let menu = NSMenu()
        // AppKit would re-enable "Open Coucou" from target/action validation,
        // undoing the greying that says it cannot do anything while off.
        menu.autoenablesItems = false
        openItem = menu.addItem(withTitle: "", action: #selector(openIsland), keyEquivalent: "")
        newsItem = menu.addItem(withTitle: "", action: #selector(showWhatsNew), keyEquivalent: "")
        menu.addItem(.separator())
        settingsItem = menu.addItem(withTitle: "", action: #selector(openSettings), keyEquivalent: ",")
        #if !APPSTORE
        // Permanent rather than appearing only when something is waiting, which
        // is the Mac convention and the one place people look for it. Sparkle
        // answers either way: it says you are up to date as readily as it
        // offers a new version.
        updatesItem = menu.addItem(withTitle: "", action: #selector(checkForUpdates), keyEquivalent: "")
        #endif
        toggleItem = menu.addItem(withTitle: "", action: #selector(toggleEnabled), keyEquivalent: "")
        menu.addItem(.separator())
        quitItem = menu.addItem(withTitle: "", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        statusItem?.menu = menu

        // Every title above is set by refreshMenuBarState, in the chosen
        // language. SwiftUI rebuilds itself from the environment when the
        // language changes; a menu is AppKit and has to be told.
        NotificationCenter.default.addObserver(
            forName: .languageChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshMenuBarState() }
        }
        refreshMenuBarState()
    }

    // MARK: - Master switch

    private var openItem: NSMenuItem?
    private var newsItem: NSMenuItem?
    private var toggleItem: NSMenuItem?
    private var settingsItem: NSMenuItem?
    private var updatesItem: NSMenuItem?
    private var quitItem: NSMenuItem?

    @objc private func toggleEnabled() {
        applyEnabled(!AppState.shared.isEnabled)
    }

    /// The one way the switch moves, whichever control was used.
    func applyEnabled(_ on: Bool) {
        AppState.shared.isEnabled = on      // didSet persists it and feeds the gate
        islandController?.setRunning(on)
        islandIsRunning = on && !welcome.isShowing
        refreshIslands()
        // Off means off everywhere: a banner left in Notification Center would
        // still be sitting there with a Reply box an hour later.
        #if !APPSTORE
        if !on { MessageNotifier.shared.withdrawAll() }
        #endif
        refreshMenuBarState()
    }

    private func refreshMenuBarState() {
        let on = AppState.shared.isEnabled
        openItem?.title = L("Open Notchy")
        newsItem?.title = L("See what's new")
        settingsItem?.title = L("Settings…")
        updatesItem?.title = L("Check for Updates…")
        quitItem?.title = L("Quit")
        toggleItem?.title = on ? L("Turn Notchy off") : L("Turn Notchy on")
        settingsWindow?.title = L("Settings — Notchy")
        openItem?.isEnabled = on
        newsItem?.isEnabled = on
        newsItem?.isHidden = !WhatsNew.shared.has
        // With the island gone the menu bar icon is all that is left on screen;
        // dimming it is what answers "is it even running?" without a click.
        statusItem?.button?.alphaValue = on ? 1.0 : 0.4
        statusItem?.button?.toolTip = on ? "Notchy" : L("Notchy — off")
    }

    // MARK: - Actions

    #if !APPSTORE
    @objc private func checkForUpdates() {
        Updater.shared.check()
    }
    #endif

    @objc private func openIsland() {
        // While the welcome is up the island waits for it, so the welcome is
        // what "Open Notchy" — or clicking the app's icon again — brings back.
        if welcome.isShowing { welcome.bringToFront(); return }
        islandController?.expand(to: .overview)
    }

    // MARK: - Welcome

    /// The first-run welcome, and Settings' "Show the welcome again…".
    private let welcome = OnboardingWindowController()

    /// `NOTCHY_ONBOARDING=<screen>` opens the welcome on that screen
    /// (`welcome`, `name`, `language`, `look`, `tools`, `connect`, `startup`, `ready`)
    /// whatever has been seen, and never marks it done — for screenshots, since
    /// nothing here can press Continue.
    private var welcomePreviewStep: OnboardingStep? {
        guard let raw = ProcessInfo.processInfo.environment["NOTCHY_ONBOARDING"] else { return nil }
        return OnboardingStep(rawValue: raw) ?? .welcome
    }

    /// Settings' "Show the welcome again…". The island is running, so it only
    /// folds out of the way, as it does for Settings, and replays its greeting
    /// once the welcome is over — with whatever name was just given.
    func showOnboarding() {
        if AppState.shared.viewHoldsIslandOpen { islandController?.closeScreen() }
        if AppState.shared.mode == .expanded { islandController?.collapse() }
        welcome.show(place: placeBelowIsland) { [weak self] in
            guard AppState.shared.isEnabled else { return }
            self?.islandController?.fsm.launch()
        }
    }

    /// The card about what this version brought, again: from the menu bar and
    /// from Settings.
    @objc func showWhatsNew() {
        guard WhatsNew.shared.has, AppState.shared.isEnabled,
              let controller = islandController, controller.tour == nil else { return }
        if AppState.shared.viewHoldsIslandOpen { controller.closeScreen() }
        SoundEngine.shared.play("proud")
        controller.notify(.news)
    }

    /// Its first button. The card folds first, so the walkthrough begins with
    /// the island at rest, as it would be under a hand.
    func startDragTour() {
        WhatsNew.shared.settle()
        guard let controller = islandController else { return }
        controller.collapse()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            MainActor.assumeIsolated { _ = DragTour.start(on: controller) }
        }
    }

    /// Once, on the first launch of a version that has it. Not while something is being
    /// looked at on purpose, which one card more would cover.
    private func offerWhatsNew() {
        let env = ProcessInfo.processInfo.environment
        let looking = env.keys.contains {
            ["NOTCHY_SEED_", "NOTCHY_OPEN_", "NOTCHY_SIMULATE_", "NOTCHY_SETTINGS_"].contains(where: $0.hasPrefix)
        }
        guard !looking || env["NOTCHY_SEED_NEWS"] != nil, WhatsNew.shared.offer() || env["NOTCHY_SEED_NEWS"] != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, AppState.shared.isEnabled else { return }
                // Behind the greeting, which `notify` lets play to its end.
                self.islandController?.notify(.news)
            }
        }
        // `NOTCHY_SEED_NEWS=tour` goes straight on to the walkthrough, for
        // looking at it on a machine with nobody to click.
        guard env["NOTCHY_SEED_NEWS"] == "tour" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            MainActor.assumeIsolated { self?.startDragTour() }
        }
    }

    /// The first-run welcome is over: what it held back starts now.
    private func startAfterWelcome() {
        #if !APPSTORE
        MessageInbox.shared.isQuiet = false
        MessagingCoordinator.shared.start()
        #endif
        // Switched off from the menu bar while the welcome was up: stays off.
        guard AppState.shared.isEnabled else { return }
        islandController?.startAfterWelcome()
        islandIsRunning = true
        refreshIslands()
    }

    /// Clicking the app icon in Finder, Launchpad, Spotlight or the Dock while
    /// Coucou is already running.
    ///
    /// Without this the app looks broken from the outside: an LSUIElement app
    /// has no window to bring forward, so a second launch does nothing at all
    /// and the icon you just clicked appears dead. Opening is the one thing
    /// somebody clicking it can mean.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if AppState.shared.isEnabled {
            openIsland()
        } else {
            // Nothing to expand while it is off, and silently switching it back
            // on would undo a deliberate choice. Show the window with the
            // switch in it instead.
            openSettings()
        }
        return true
    }

    private var settingsWindow: NSWindow?

    @objc private func openSettingsFromNotification(_ notification: Notification) {
        if let section = notification.object as? String {
            UserDefaults.standard.set(section, forKey: "settingsSection")
        }
        openSettings()
    }

    @objc private func openSettings() {
        // The island floats above every window; fold it away so it can't cover
        // Settings. A screen refuses `collapse()` — it is held open on purpose —
        // so it gets the call that is allowed to put it away.
        if AppState.shared.viewHoldsIslandOpen { islandController?.closeScreen() }
        if AppState.shared.mode == .expanded { islandController?.collapse() }

        if let w = settingsWindow, w.isVisible {
            placeBelowIsland(w)
            w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return
        }
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsDefaults.settingsWindowSize),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        win.title = L("Settings — Notchy")
        let host = NSHostingView(rootView: Localizing { SettingsView() })
        host.sizingOptions = [.minSize]
        win.contentView = host
        win.contentMinSize = SettingsDefaults.settingsWindowMinSize
        win.isReleasedWhenClosed = false
        placeBelowIsland(win)
        settingsWindow = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Centres the window horizontally and keeps its title bar clear of the room
    /// the island reserves at the top of the screen, shrinking it to fit if needed.
    private func placeBelowIsland(_ win: NSWindow) {
        let screen = IslandDisplays.activeScreen() ?? NSScreen.main ?? win.screen
        guard let screen else { win.center(); return }
        let visible = screen.visibleFrame
        // Under the island itself when it is at the top of the screen. The
        // reservation there is still the answer for an island in the notch, and
        // the fallback for before the panel exists. An island at the bottom or
        // against a side leaves the top of the screen to the window.
        let island = islandController?.islandScreenFrame()
        let islandBottom: CGFloat
        if let island, island.midY < screen.frame.midY {
            islandBottom = visible.maxY
        } else {
            islandBottom = island.map { $0.minY - 12 }
                ?? (screen.frame.maxY - IslandConst.topReservation - 12)
        }
        let top = min(visible.maxY, islandBottom)
        var frame = win.frame
        frame.size.height = min(frame.height, max(top - visible.minY - 12, win.minSize.height))
        frame.origin.x = visible.midX - frame.width / 2
        frame.origin.y = max(visible.minY + 12, top - frame.height)
        win.setFrame(frame, display: true)
    }

    // MARK: - Island setup

    /// Puts the one island on the display the cursor is on, among those Mochi is
    /// allowed on.
    ///
    /// There is deliberately only ever one. The other displays used to get a
    /// decorative copy that took no mouse and could not expand, which is exactly
    /// what "it appears but never opens" was: a thing shaped like the island
    /// that was never able to answer.
    ///
    /// Called on launch, whenever displays are plugged in, unplugged or
    /// rearranged, when the preference changes, and when the cursor crosses to
    /// another allowed display.
    func refreshIslands(rebuild: Bool = false) {
        guard let controller = islandController else { return }
        guard !refreshIsHeld else { return }
        let attached = IslandDisplays.attached()
        let state = AppState.shared
        let liveOn = attached.firstIndex { controller.isOn($0.screen) }
        let plan = IslandDisplays.plan(
            displays: attached.map { IslandDisplays.info(for: $0.screen) },
            keys: attached.map(\.key), mode: state.islandDisplayMode,
            selection: state.displaySelection, cursor: controller.pointer,
            liveOn: liveOn, liveLocked: controller.isLocked)
        guard let live = plan.live else { return }
        // `rebuild` re-measures even when the screen has not changed, for when
        // the thing that moved is a chosen height rather than the display.
        if rebuild || !controller.isOn(attached[live].screen) {
            controller.move(to: attached[live].screen)
        }
        var resting = plan.resting.map { attached[$0].screen }
        // The half that went home while the other is in the hand.
        if let half = controller.splitHome, !resting.contains(half) { resting.append(half) }
        replicas.sync(resting: resting, running: state.isEnabled && islandIsRunning)
        NewYear.shared.restage()
        controller.displayChip.validate()
    }

    private var refreshIsHeld = false

    /// Runs `changes` — several settings that only mean something together —
    /// and places the islands once, for all of them.
    func asOneRefresh(_ changes: () -> Void) {
        refreshIsHeld = true
        changes()
        refreshIsHeld = false
        refreshIslands()
    }

    /// Mochi at rest on the displays the live island is not on, in the modes
    /// that put one on every display.
    let replicas = IslandReplicas()

    /// A resting copy was clicked: the live island comes to that display and
    /// opens there. A card being written in stays where it is — `collapse()`
    /// refuses it, and then so does this.
    func summonIsland(to screen: NSScreen) {
        guard let controller = islandController, AppState.shared.isEnabled, !controller.isTouring,
              !NewYear.shared.holdsIslands else { return }
        if AppState.shared.viewHoldsIslandOpen { controller.closeScreen() }
        if AppState.shared.mode == .expanded { controller.collapse() }
        guard AppState.shared.mode != .expanded else { return }
        controller.move(to: screen)
        refreshIslands()
        controller.fsm.click()
    }

    /// Whether the island is up — not parked behind the welcome, not switched off.
    private(set) var islandIsRunning = false

    private func setupIsland() {
        let attached = IslandDisplays.attached()
        let state = AppState.shared
        let plan = IslandDisplays.plan(
            displays: attached.map { IslandDisplays.info(for: $0.screen) },
            keys: attached.map(\.key), mode: state.islandDisplayMode,
            selection: state.displaySelection, cursor: NSEvent.mouseLocation,
            liveOn: nil, liveLocked: false)
        let start = plan.live.map { attached[$0].screen }
            ?? IslandWindowController.notchScreen() ?? NSScreen.main!
        islandController = IslandWindowController(screen: start)

        // Displays coming and going. Nothing watched for this before, which is
        // why unplugging a monitor used to strand the island on it.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.islandController?.displaysChanged()
                self?.refreshIslands(rebuild: true)
            }
        }
        // The mode, or the displays ticked for it.
        NotificationCenter.default.addObserver(
            forName: .islandDisplaysChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIslands() }
        }
        // A display's position, from Settings: the resting islands move too.
        NotificationCenter.default.addObserver(
            forName: .islandPositionChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.replicas.relayout()
                NewYear.shared.restage()
            }
        }
        // The menu bar and the Dock hide in a full-screen space, which moves the
        // work area a docked or dropped island is placed in.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIslands(rebuild: true) }
        }

        refreshIslands()
        let preview = welcomePreviewStep
        let welcomeFirst = AppState.shared.isEnabled
            && (preview != nil
                || OnboardingGate.shouldShow(seen: AppState.shared.onboardingVersion, enabled: true))
        if welcomeFirst {
            // The welcome comes before Notchy opens. The island waits parked, as
            // it does when launched off: no polling, so no hover opening it and
            // no sounds behind the welcome, and no panel taking the keyboard
            // from the name field. Its end starts the island on the greeting.
            islandController?.setRunning(false)
            // Everything is new to somebody new.
            if preview == nil { WhatsNew.shared.settle() }
            #if !APPSTORE
            MessageInbox.shared.isQuiet = true
            #endif
            welcome.show(from: preview ?? .welcome, persist: preview == nil,
                         place: placeBelowIsland) { [weak self] in
                self?.startAfterWelcome()
            }
        } else if AppState.shared.isEnabled {
            islandController?.showWindow(nil)
            islandController?.fsm.launch()
            islandIsRunning = true
            refreshIslands()
            offerWhatsNew()
        } else {
            // Launched into a switched-off state: no island, no greeting. The
            // menu bar icon is the way back on.
            islandController?.setRunning(false)
        }
        // The hook server starts either way. handleClient answers immediately
        // while off, which is faster for Claude Code than nothing listening.
        HookServer.shared.start()
        #if !APPSTORE
        // Off unless the user turned it on in Settings → General → Phone; then it listens on the
        // local network only, for Notchy on their iPhone or Android phone.
        PhoneLinkService.shared.startIfEnabled()
        #endif
        NotificationCenter.default.addObserver(self, selector: #selector(openSettingsFromNotification(_:)),
                                               name: .openFullSettings, object: nil)
        // `NOTCHY_SIMULATE_DRAG="x,y;x,y;…"` carries the island along those
        // points once the greeting is over, for looking at the drop zones and a
        // landing; see `simulateCarry`.
        if let spec = ProcessInfo.processInfo.environment["NOTCHY_SIMULATE_DRAG"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak self] in
                MainActor.assumeIsolated { self?.islandController?.simulateCarry(spec) }
            }
        }
        #if DEBUG
        // `NOTCHY_SIMULATE_POINTER="x,y,ms;x,y,ms;…"` takes a pretend pointer
        // along those points, from one display's island to another's; see
        // `simulatePointer`.
        if let spec = ProcessInfo.processInfo.environment["NOTCHY_SIMULATE_POINTER"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                MainActor.assumeIsolated { self?.islandController?.simulatePointer(spec) }
            }
        }
        #endif
        // `NOTCHY_SEED_HYDRATION=mid|goal|empty|limit` fills today's glass for
        // looking at the hydration cards without living a day first, and
        // `NOTCHY_OPEN_HYDRATION=hydration|sip` opens the island on one of them
        // — nothing here can click a tab. Seeded state is never saved.
        let env = ProcessInfo.processInfo.environment
        if let scene = env["NOTCHY_SEED_HYDRATION"] {
            HydrationStore.shared.seedForPreview(scene)
            let screens: [String: HydrationRoute.Screen] = [
                "settings": .main, "questions": .questions, "estimate": .estimate, "manual": .manual, "sources": .sources,
            ]
            if let open = env["NOTCHY_OPEN_HYDRATION"], let screen = screens[open] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { HydrationRoute.shared.open(screen) }
            } else if let open = env["NOTCHY_OPEN_HYDRATION"] {
                if open == "sip" { HydrationStore.shared.previewPrompt(env["NOTCHY_SIP_PROMPT"] == "goal" ? .goal : .reminder) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    NotificationCenter.default.post(name: .hydrationReminderDue, object: open)
                }
            }
        } else {
            HydrationStore.shared.start()
        }
        #if !APPSTORE
        // `NOTCHY_SEED_UPDATE=ready|available|restarting|click` puts the update card
        // up with a made-up version, for screenshots (`click` presses Update
        // now for you, for the confetti). Nothing is downloaded, and its
        // Update now only changes what the card says.
        if let kind = env["NOTCHY_SEED_UPDATE"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { Updater.shared.preview(kind) }
        }
        // `NOTCHY_SEED_JARVIS=<scene>` puts a made-up Jarvis notice up (see
        // `JarvisSamples`), and reads nothing from the real one.
        if let scene = env["NOTCHY_SEED_JARVIS"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { JarvisStore.shared.seedForPreview(scene) }
        } else {
            JarvisStore.shared.start()
        }
        _ = MusicController.shared
        // Not under the welcome: a fresh install's message pills would put the
        // notification-permission prompt on top of it. It starts as it ends.
        if !welcomeFirst { MessagingCoordinator.shared.start() }
        // `NOTCHY_SEED_AGENDA=1` fills the Agenda with four meetings around
        // now, the next one a minute from its heads-up, for looking at the tab
        // without an Actuar account.
        if ProcessInfo.processInfo.environment["NOTCHY_SEED_AGENDA"] == "1" {
            AgendaClient.shared.seedForPreview()
        } else {
            AgendaClient.shared.start()
        }
        #endif
        // `NOTCHY_OPEN_CLIPBOARD=1` opens the Clipboard Manager on its Memory at
        // launch, for looking at it without reaching for the island.
        if ProcessInfo.processInfo.environment["NOTCHY_OPEN_CLIPBOARD"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                MainActor.assumeIsolated { ClipboardPanelController.shared.open(on: .memory) }
            }
        }
        Recap.shared.start()
        // Asleep until ten seconds before the turn of the year.
        NewYear.shared.start()
        // Who is asleep: Now Playing with nothing playing, a message service
        // that cannot be reached. After the player and the clients exist, so
        // it starts from what they already say.
        PillPresenceWatcher.shared.start()
        #if DEBUG
        applyReferenceCaptureOverrides(env)
        // `NOTCHY_SEED_SEND=message|home|direct|compose` puts a card up to answer
        // that goes nowhere; add `-fail` for one that cannot be sent.
        if let scene = env["NOTCHY_SEED_SEND"] { SendGlowRehearsal.start(scene, on: islandController) }
        MessageLightRehearsal.listen()
        // `NOTCHY_SEED_PHOTO=/path/to/image` (and `NOTCHY_SEED_PHOTO_CAPTION`)
        // lands a Mattermost photo on the card once the greeting has folded —
        // the only way to look at one without a server sending it.
        if let path = env["NOTCHY_SEED_PHOTO"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
                InboxPhotoStore.shared.seedForPreview(path: path, caption: env["NOTCHY_SEED_PHOTO_CAPTION"])
            }
        }
        #endif
    }

    #if DEBUG
    /// Debug builds only, for `scripts/capture-mac-reference.sh`, which takes the
    /// Mac references the Windows port is compared against (`docs/parity/`).
    /// Nothing here can click a sidebar row or flip the system appearance, so the
    /// script asks through the environment:
    /// - `NOTCHY_APPEARANCE=light|dark` sets this app's appearance only; the
    ///   system setting is never touched.
    /// - `NOTCHY_ISLAND_TAB=layout|content|activity|behavior` picks the Dynamic
    ///   Island tab.
    /// - `NOTCHY_SETTINGS_SECTION=<sidebar id>` opens Settings on that pane once
    ///   the island has settled.
    private func applyReferenceCaptureOverrides(_ env: [String: String]) {
        switch env["NOTCHY_APPEARANCE"] {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        if let tab = env["NOTCHY_ISLAND_TAB"] {
            UserDefaults.standard.set(tab, forKey: "islandTab")
        }
        if let section = env["NOTCHY_SETTINGS_SECTION"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                NotificationCenter.default.post(name: .openFullSettings, object: section)
            }
        }
    }
    #endif
}
