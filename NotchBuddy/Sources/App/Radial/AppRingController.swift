import AppKit
import Combine
import SwiftUI

/// The app ring on screen: opens it where the pointer is, follows the aim,
/// runs what was chosen, and puts everything away again.
///
/// The panel covers the whole display the pointer is on, with an almost
/// transparent shield, so a click anywhere while the ring is open lands here
/// and never in the app underneath — no tap needed for that, and it holds
/// without Accessibility too. Other displays get a shield of their own. The
/// display link that follows the pointer exists only while the ring is open.
@MainActor
final class AppRingController: NSObject {
    static let shared = AppRingController()

    let model = AppRingModel()
    var doublePressEnabled = AppRingCatalog.Defaults.doublePress {
        didSet { machine.doublePressEnabled = doublePressEnabled }
    }

    private var machine = AppRingTriggerMachine()
    private var navigator = AppRingNavigator()
    private var panel: AppRingPanel?
    private var container: AppRingContainerView?
    private var shields: [NSPanel] = []
    private var displayLink: CADisplayLink?
    private var source: AppRingTriggerSource?
    private var panelOriginCG: CGPoint = .zero
    private var centerCG: CGPoint = .zero
    private var lastPointer: CGPoint?
    private var aimedAt: TimeInterval = 0
    /// The last haptic tick, so a fast sweep across the ring is a few
    /// ticks rather than a buzz.
    private var tickedAt: TimeInterval = 0
    private var releaseMisses = 0
    private var restoreKey: NSWindow?
    private var observers: [NSObjectProtocol] = []
    /// What the mascots are watched through, while the ring is open.
    private var watching = Set<AnyCancellable>()
    private var refreshPending = false
    /// A line a button just earned — the volume it set — shown in the centre
    /// until the pointer moves on.
    private var flash: AppRingMascotFans.Line?
    /// The recent people the open fan was built with. Kept until it closes:
    /// a list refreshed meanwhile is for the next time it opens.
    private var fanPeople: [ComposeRecipient] = []
    /// The open Clipboard fan whole: the manager, then every phrase. The model
    /// has those shown, `phraseRows` of them at a time.
    private var clipboardItems: [AppRingFanItem] = []
    private var phraseRows = 0
    private var closeWork: DispatchWorkItem?
    /// The displays as they were when the ring opened.
    fileprivate var screensAtOpen: [CGRect] = []
    /// The part of the ring's display that windows may use, y down: where a
    /// window fan's list has to fit.
    private var visibleCG: CGRect = .zero
    /// Which opening a census or a picture belongs to: one that arrives after
    /// the ring closed, or for an earlier opening, is dropped.
    private var windowGeneration = 0
    /// Windows whose picture has been asked for at this opening.
    private var pictured = Set<UInt32>()
    /// When the list beside the ring last scrolled by itself, and since when
    /// the pointer has been on the row it is on.
    private var columnScrolledAt: TimeInterval = 0
    private var fanTargetSince: TimeInterval = 0
    private var wheel: CGFloat = 0

    var isOpen: Bool { machine.isOpen }

    private override init() {
        super.init()
        machine.doublePressEnabled = doublePressEnabled
    }

    // MARK: Input

    func input(_ input: AppRingInput) {
        if case .press(let s, _, _) = input, !machine.isOpen { source = s }
        if choosesWindow(input) { return }
        perform(machine.step(input))
    }

    /// A window's preview reaches further out than "never mind" begins, and
    /// a list beside the ring much further: letting go of the held trigger
    /// over one, or pressing it again over one in click mode, chooses it,
    /// however far from the ring that is.
    private func choosesWindow(_ input: AppRingInput) -> Bool {
        guard let f = model.fanSlot, model.windowLayout != nil else { return false }
        let at: CGPoint
        switch (machine.phase, input) {
        case (.holding(let held, _, _), .release(let s, let p, _)) where s == held: at = p
        case (.sticky, .press(_, let p, _)): at = p
        default: return false
        }
        guard let k = windowHit(at) else { return false }
        machine.reset()
        runFan(slot: f, index: k)
        return true
    }

    /// The tap was turned off and on again: a held button may have been let
    /// go without the ring hearing it.
    func inputWasReset() {
        if case .holding = machine.phase { close(animated: true, reason: "tap reset") }
    }

    private func perform(_ outputs: [AppRingOutput]) {
        for output in outputs {
            switch output {
            case .open(let at, let sticky): open(at: at, sticky: sticky)
            case .aim(let v): aim(v)
            case .becomeSticky: becomeSticky()
            case .commit(let v): commit(v)
            case .close: close(animated: true, reason: "gesture")
            case .previousApp: AppRingActivation.previousApp()
            }
        }
    }

    // MARK: Opening

    func prewarm() { _ = ensurePanel() }

    private func open(at p: CGPoint, sticky: Bool) {
        closeWork?.cancel()
        closeWork = nil
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let screen = NSScreen.screens.first {
            AppRingGeometry.flipped($0.frame, primaryHeight: primaryHeight).contains(p)
        } ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen, let panel = ensurePanel() else {
            machine.reset()
            return
        }

        let composition = AppRingData.shared.compose()
        let geometry = AppRingGeometry(slotCount: composition.tier)
        let screenCG = AppRingGeometry.flipped(screen.frame, primaryHeight: primaryHeight)
        let visibleCG = AppRingGeometry.flipped(screen.visibleFrame, primaryHeight: primaryHeight)
        // Kept inside the screen with room for a fan beyond the band
        // (`placementRadius`): a ring opened against the left edge used to
        // fan the Notchy slot out off the screen.
        centerCG = AppRingGeometry.clamp(center: p, outer: geometry.placementRadius, in: visibleCG)
        panelOriginCG = screenCG.origin
        machine.placed(center: centerCG, outer: geometry.outer)

        let prefs = AppRingPreferences.shared
        let ws = NSWorkspace.shared
        model.composition = composition
        model.geometry = geometry
        var icons: [String: NSImage] = [:]
        for item in composition.items { icons[item.id] = AppRingData.shared.icon(for: item) }
        model.icons = icons
        model.center = CGPoint(x: centerCG.x - panelOriginCG.x, y: centerCG.y - panelOriginCG.y)
        model.target = nil
        model.fanSlot = nil
        model.fanItems = []
        model.fanTarget = nil
        model.filter = ""
        model.hint = sticky ? "Click to choose" : ""
        model.look = AppRingLook.resolve(prefs.look,
                                         macOSMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                                         reduceTransparency: ws.accessibilityDisplayShouldReduceTransparency,
                                         increaseContrast: ws.accessibilityDisplayShouldIncreaseContrast)
        model.dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        model.accent = prefs.accent.hex.map { Color(hex: $0) } ?? Color(nsColor: .controlAccentColor)
        model.reduceMotion = ws.accessibilityDisplayShouldReduceMotion
        model.shown = false
        model.live = true
        model.presence = AppState.shared.pillPresence
        model.detail = nil
        model.artwork = nil
        model.windows = [:]
        model.thumbnails = [:]
        model.notifications = [:]
        model.windowLayout = nil
        model.columnScroll = 0
        model.fanScroll = 0
        clipboardItems = []
        phraseRows = 0
        self.visibleCG = visibleCG
        flash = nil
        navigator = AppRingNavigator()
        lastPointer = nil
        releaseMisses = 0

        screensAtOpen = NSScreen.screens.map(\.frame)
        panel.setFrame(screen.frame, display: false)
        panel.orderFrontRegardless()
        showShields(except: screen)
        AppRingInputTap.setRingOpen(true)
        if sticky || source == .shortcut { takeKeyboard() }
        startFollowing()
        observeWhileOpen()
        countWindows(composition)
        SoundEngine.shared.play("peek")
        appendAppLog("radial.log", "ring opened by \(source?.rawValue ?? "?")\(sticky ? " for clicking" : ""): "
                     + "\(composition.items.count) items in \(composition.tier) slots")
        DispatchQueue.main.async { self.model.shown = true }
    }

    private func becomeSticky() {
        model.hint = "Click to choose"
        takeKeyboard()
    }

    private func takeKeyboard() {
        guard let panel, !panel.isKeyWindow else { return }
        // Only one of Notchy's own windows is ever given back the keyboard;
        // another app's window keeps it by itself, since Notchy never activates.
        let key = NSApp.keyWindow
        restoreKey = (key !== panel) ? key : nil
        panel.makeKey()
        panel.makeFirstResponder(container)
    }

    // MARK: Following the pointer

    private func startFollowing() {
        guard displayLink == nil, let view = container else { return }
        let link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopFollowing() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard machine.isOpen else { return }
        #if DEBUG
        if frozen { return }
        #endif
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let p = AppRingGeometry.flipped(NSEvent.mouseLocation, primaryHeight: primaryHeight)
        if p != lastPointer {
            lastPointer = p
            perform(machine.step(.move(to: p)))
            followFan(p)
        }
        guard machine.isOpen else { return }
        openFanOnDwell()
        warmPictures()
        scrollColumnAtEdge()
        catchLostRelease(at: p)
    }

    /// A release the tap never reported (it was switched off for being slow,
    /// or the button came up while another app had a grab) would leave the
    /// ring held for ever. The hardware's own state is the tie-breaker.
    private func catchLostRelease(at p: CGPoint) {
        guard case .holding(let held, _, _) = machine.phase else { releaseMisses = 0; return }
        // `pressedMouseButtons` is the hardware's answer, whoever swallowed
        // the events: bit n is button n.
        let buttons = NSEvent.pressedMouseButtons
        let down: Bool
        switch held {
        case .middle: down = buttons & (1 << 2) != 0
        case .side:
            let number = Int(AppRingPreferences.shared.sideButton.buttonNumber ?? 3)
            down = buttons & (1 << number) != 0
        case .trackpadClick: down = buttons & 1 != 0
        case .shortcut:
            down = CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(AppRingPreferences.shared.shortcutCode))
        case .trackpadTap, .button: down = true
        }
        releaseMisses = down ? 0 : releaseMisses + 1
        if releaseMisses >= 2 {
            releaseMisses = 0
            input(.release(held, at: p, t: ProcessInfo.processInfo.systemUptime))
        }
    }

    // MARK: Aiming

    private func aim(_ v: CGVector?) {
        guard let v else {
            if model.fanSlot == nil { setTarget(nil) }
            return
        }
        let slot = model.geometry.nearestSlot(to: AppRingGeometry.angle(of: v), occupied: model.composition.occupied)
        if model.fanSlot != nil, slot != model.fanSlot, let p = lastPointer,
           AppRingGeometry.length(vector(fromCentreTo: p)) < model.geometry.outer {
            // Back inside the ring, pointing somewhere else: the fan folds.
            closeFan()
        }
        if model.fanSlot == nil { setTarget(slot) }
    }

    private func setTarget(_ slot: Int?) {
        guard model.target != slot else { return }
        model.target = slot
        aimedAt = ProcessInfo.processInfo.systemUptime
        navigator.pointerFocused(slot)
        if slot != nil { tick() }
        flash = nil
        refreshStatus()
        // The people a message service's fan shows are asked for as the
        // pointer arrives, so they are there when it opens.
        if let pill = mascotPill(slot) { AppRingMascotFans.warm(pill) }
    }

    /// A light tick on a Force Touch trackpad as the aim lands on something.
    /// Felt only with a finger on the glass — a three-finger click held down —
    /// and only when Settings asks for it.
    private func tick() {
        guard AppRingPreferences.shared.haptics else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - tickedAt >= AppRingCatalog.hapticInterval else { return }
        tickedAt = now
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func vector(fromCentreTo p: CGPoint) -> CGVector {
        CGVector(dx: p.x - centerCG.x, dy: p.y - centerCG.y)
    }

    // MARK: Fans

    private func fanCount(_ slot: Int) -> Int? {
        guard slot < model.composition.slots.count, let item = model.composition.slots[slot] else { return nil }
        switch item.kind {
        case .notchy: return AppRingPreferences.shared.notchyActions.count
        case .clipboard:
            // No phrase kept, no fan: the slot opens the manager at once.
            let phrases = model.fanSlot == slot ? clipboardItems.count - 1 : ClipboardStore.shared.memory.count
            return phrases > 0 ? phrases + 1 : nil
        case .more: return model.composition.overflow.count
        case .app:
            if model.fanSlot == slot { return model.fanItems.isEmpty ? nil : model.fanItems.count }
            let count = model.windowCount(item)
            return count > 0 ? count : nil
        case .mascot:
            guard let pill = AppRingMascots.pillID(ofItem: item.id) else { return nil }
            // An open fan is as long as it was opened.
            if model.fanSlot == slot { return model.fanItems.isEmpty ? nil : model.fanItems.count }
            let count = AppRingMascots.fan(pill, AppRingMascotFans.context(for: pill)).count
            return count > 0 ? count : nil
        default: return nil
        }
    }

    /// The Clipboard's fan: the manager first, always in the same place, then
    /// every phrase of the Memory. Empty when nothing is kept.
    private func clipboardFan(_ phrases: [MemoryPhrase]) -> [AppRingFanItem] {
        guard !phrases.isEmpty else { return [] }
        let manager = AppRingFanItem(id: "clipboard", title: "Clipboard Manager", translatable: true,
                                     symbol: RadialAction.clipboard.icon, icon: nil, available: true,
                                     action: .clipboard, item: nil)
        // One width for every pill, the longest label's, so the arc reads
        // as one row of names rather than a ragged one.
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let widest = phrases.map { ($0.badge as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let pill = CGSize(width: min(max(ceil(widest) + AppRingCatalog.phrasePillPadding,
                                         AppRingCatalog.phrasePillMinWidth),
                                     AppRingCatalog.phrasePillMaxWidth),
                          height: AppRingCatalog.phrasePillHeight)
        return [manager] + phrases.map { p in
            AppRingFanItem(id: "phrase:" + p.id.uuidString, title: p.title, translatable: false,
                           symbol: "quote.opening", icon: nil, available: true, action: nil, item: nil,
                           phrase: p, pill: pill, label: p.badge)
        }
    }

    /// How many of the open Clipboard fan's phrases are past the ones shown.
    private var phrasesHidden: Int { max(clipboardItems.count - 1 - phraseRows, 0) }

    /// The manager, then as many phrases as stand round the ring, from the
    /// one scrolled to.
    private func showPhrases(from scroll: Int) {
        model.fanScroll = min(max(scroll, 0), phrasesHidden)
        model.fanItems = Array(clipboardItems.prefix(1))
            + clipboardItems.dropFirst(1 + model.fanScroll).prefix(phraseRows)
    }

    /// An item of the whole Clipboard fan, brought on if it is not shown, as
    /// its place among those that are.
    private func revealPhrase(_ index: Int) -> Int {
        guard !clipboardItems.isEmpty, index > 0 else { return index }
        showPhrases(from: AppRingWindows.scroll(keeping: index - 1, from: model.fanScroll, rows: phraseRows,
                                                count: clipboardItems.count - 1))
        return index - model.fanScroll
    }

    /// The fan item under `p`, laid out as `AppRingView` draws it.
    private func fanHit(_ p: CGPoint, slot f: Int) -> Int? {
        let anchor = model.geometry.angle(ofSlot: f)
        if model.fanHasPills {
            return model.geometry.fanHover(vector(fromCentreTo: p), anchor: anchor,
                                           sizes: model.fanItems.map(\.fanSize))
        }
        let size = CGSize(width: AppRingCatalog.fanItemSize, height: AppRingCatalog.fanItemSize)
        return model.geometry.fanHover(vector(fromCentreTo: p), anchor: anchor,
                                       count: model.fanItems.count, item: size)
    }

    /// The pill whose mascot stands in `slot`, or nil for anything else.
    private func mascotPill(_ slot: Int?) -> String? {
        guard let slot, slot < model.composition.slots.count,
              let item = model.composition.slots[slot], item.kind == .mascot else { return nil }
        return AppRingMascots.pillID(ofItem: item.id)
    }

    /// The centre's second line and cover, for whatever is aimed at.
    private func refreshStatus() {
        if model.windowLayout != nil {
            model.artwork = nil
            model.detail = model.fanTarget.flatMap { k in
                k < model.fanItems.count ? model.fanItems[k].window : nil
            }.flatMap { w -> AppRingMascotFans.Line? in
                if let host = w.host { return (host, false) }
                return w.minimized ? ("Minimized", true) : nil
            }
            return
        }
        guard let pill = mascotPill(model.fanSlot ?? model.target) else {
            // More phrases than stand round the ring: say how to reach them.
            model.detail = phrasesHidden > 0 ? ("Scroll for more", true) : nil
            model.artwork = nil
            return
        }
        model.detail = flash ?? AppRingMascotFans.status(for: pill)
        model.artwork = AppRingMascotFans.artwork(for: pill)
    }

    /// Something a mascot shows changed while the ring is open — a track, a
    /// connection, the player starting. The fan is rebuilt in place: same
    /// buttons, same slots, each as it stands now.
    private func refreshMascots() {
        model.presence = AppState.shared.pillPresence
        if let pill = mascotPill(model.fanSlot) {
            model.fanItems = AppRingMascotFans.items(for: pill, people: fanPeople)
        }
        refreshStatus()
    }

    /// `@Published` announces a change before it lands, so what changed is
    /// read on the next turn of the run loop — once, however many arrived.
    private func scheduleRefresh() {
        guard !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshPending = false
            if self.machine.isOpen { self.refreshMascots() }
        }
    }

    private func openFanOnDwell() {
        guard model.fanSlot == nil, let t = model.target, fanCount(t) != nil else { return }
        // An app's windows only open for a pointer that rests on it: a flick
        // past the ring onto an app has always meant "open the app", and
        // still does.
        let isApp = model.composition.slots[t]?.kind == .app
        let past = !isApp && (lastPointer.map { AppRingGeometry.length(vector(fromCentreTo: $0)) > model.geometry.outer } ?? false)
        if past || ProcessInfo.processInfo.systemUptime - aimedAt >= AppRingCatalog.fanDwell {
            openFan(t)
        }
    }

    private func openFan(_ slot: Int) {
        guard let item = model.composition.slots[slot] else { return }
        switch item.kind {
        case .notchy:
            model.fanItems = AppRingPreferences.shared.notchyActions.map { a in
                AppRingFanItem(id: a.rawValue, title: a.title, translatable: true, symbol: a.icon,
                               icon: nil, available: a.isAvailable, action: a, item: nil)
            }
        case .clipboard:
            var phrases = ClipboardStore.shared.memory
            #if DEBUG
            phrases = seededPhrases ?? phrases
            #endif
            let items = clipboardFan(phrases)
            guard !items.isEmpty else { return }
            clipboardItems = items
            phraseRows = max(model.geometry.fanCapacity(anchor: model.geometry.angle(ofSlot: slot),
                                                        sizes: items.map(\.fanSize)) - 1, 1)
            showPhrases(from: 0)
        case .more:
            model.fanItems = model.composition.overflow.map { o in
                AppRingFanItem(id: o.id, title: o.title, translatable: false, symbol: nil,
                               icon: AppRingData.shared.icon(for: o), available: true, action: nil, item: o)
            }
        case .app:
            guard openWindowFan(slot, item) else { return }
        case .mascot:
            guard let pill = AppRingMascots.pillID(ofItem: item.id) else { return }
            let people = AppRingMascotFans.people(for: pill)
            let items = AppRingMascotFans.items(for: pill, people: people)
            guard !items.isEmpty else { return }
            fanPeople = people
            model.fanItems = items
        default:
            return
        }
        model.fanTarget = nil
        model.fanSlot = slot
        model.target = slot
        flash = nil
        refreshStatus()
    }

    private func closeFan() {
        model.fanSlot = nil
        model.fanItems = []
        model.fanTarget = nil
        model.windowLayout = nil
        model.columnScroll = 0
        model.fanScroll = 0
        clipboardItems = []
        phraseRows = 0
        wheel = 0
        fanPeople = []
        flash = nil
        refreshStatus()
    }

    private func followFan(_ p: CGPoint) {
        guard let f = model.fanSlot else { return }
        let k: Int?
        if model.windowLayout != nil {
            k = windowHit(p)
        } else {
            k = fanHit(p, slot: f)
        }
        if model.fanTarget != k {
            model.fanTarget = k
            fanTargetSince = ProcessInfo.processInfo.systemUptime
            if k != nil { tick() }
            if model.windowLayout != nil { refreshStatus() }
            // The volume a press just set belongs to that button.
            if flash != nil {
                flash = nil
                refreshStatus()
            }
        }
    }

    // MARK: Choosing

    private func commit(_ v: CGVector) {
        if let f = model.fanSlot {
            if let k = model.fanTarget {
                runFan(slot: f, index: k)
                return
            }
            // An app's windows are something extra on its slot: let go of
            // anything but one of them and it is the ring that is chosen, as
            // if they had never opened.
            guard model.windowLayout != nil else {
                // Let go on the Clipboard itself, its phrases open: the manager.
                if let item = model.composition.slots[f], item.kind == .clipboard,
                   AppRingGeometry.length(v) <= model.geometry.outer,
                   model.geometry.hover(v, occupied: model.composition.occupied) == f {
                    finish { AppRingActivation.open(item) }
                    return
                }
                stayOpen()
                return
            }
            closeFan()
        }
        guard let slot = model.geometry.nearestSlot(to: AppRingGeometry.angle(of: v),
                                                    occupied: model.composition.occupied) else {
            close(animated: true, reason: "nothing aimed")
            return
        }
        commitSlot(slot)
    }

    private func commitSlot(_ slot: Int) {
        guard let item = model.composition.slots[slot] else { close(animated: true, reason: "empty slot"); return }
        // The Clipboard's icon, clicked, is the manager itself: its phrases
        // fan out on hover, and the manager is a click away there too.
        if item.kind != .app, item.kind != .clipboard, fanCount(slot) != nil {
            // Flicked onto the Notchy slot or "+n": what is inside fans out and
            // the ring stays for the next click.
            setTarget(slot)
            openFan(slot)
            stayOpen()
            return
        }
        finish { AppRingActivation.open(item) }
    }

    private func runFan(slot: Int, index: Int) {
        guard index < model.fanItems.count else { return }
        let fan = model.fanItems[index]
        if let button = fan.mascot, let pill = mascotPill(slot) {
            guard fan.available else { refuse(); return }
            if fan.keepsOpen {
                // The player's buttons are pressed in runs: the ring stays,
                // in click mode, with the same buttons under the pointer.
                flash = AppRingMascotFans.perform(button, pillID: pill)
                tick()
                refreshMascots()
                stayOpen()
            } else {
                let person = fan.person
                finish { AppRingMascotFans.perform(button, pillID: pill, person: person) }
            }
        } else if let phrase = fan.phrase {
            finish { ClipboardStore.shared.copyPhrase(phrase, sound: false) }
        } else if let window = fan.window, let app = model.composition.slots[slot] {
            finish { AppRingActivation.openWindow(window, of: app) }
        } else if let action = fan.action {
            guard fan.available else { refuse(); return }
            finish { action.perform() }
        } else if let item = fan.item {
            finish { AppRingActivation.open(item) }
        }
    }

    /// A button that cannot be pressed right now — nothing loaded to skip, a
    /// service that is down. The ring stays, for clicking: a held trigger let
    /// go over one had already ended the gesture, and a ring nobody is
    /// holding and nothing follows would sit on the screen, taking every
    /// click, until the trigger was pressed again.
    private func refuse() {
        NSSound.beep()
        stayOpen()
    }

    /// The machine let go (a commit), but the ring has more to offer: back
    /// into click mode, where it was.
    private func stayOpen() {
        machine.stayOpenForClick(at: centerCG)
        model.hint = "Click to choose"
        takeKeyboard()
    }

    /// Closes, then runs the choice once the panel is gone, so an app coming
    /// forward never races the ring going away.
    private func finish(_ action: @escaping @MainActor () -> Void) {
        SoundEngine.shared.play("blip")
        close(animated: true, reason: "chosen")
        DispatchQueue.main.async { action() }
    }

    // MARK: Closing

    func close(animated: Bool, reason: String = "closed") {
        if machine.isOpen || panel?.isVisible == true {
            appendAppLog("radial.log", "ring closed: \(reason)")
        }
        #if DEBUG
        frozen = false
        #endif
        machine.reset()
        AppRingInputTap.setRingOpen(false)
        stopFollowing()
        stopObserving()
        source = nil
        let wasKey = panel?.isKeyWindow ?? false
        let restore = restoreKey
        restoreKey = nil
        closeWork?.cancel()
        let hide = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.panel?.orderOut(nil)
            self.shields.forEach { $0.orderOut(nil) }
            self.closeFan()
            self.model.target = nil
            // Unmounted, not just hidden: nothing of a closed ring animates.
            self.model.live = false
            // The pictures of other apps' windows live only while the ring is up.
            self.model.thumbnails = [:]
            self.model.windows = [:]
            self.model.detail = nil
            self.model.artwork = nil
            self.closeWork = nil
        }
        closeWork = hide
        if animated && model.shown {
            model.shown = false
            DispatchQueue.main.asyncAfter(deadline: .now() + AppRingCatalog.closeDuration + 0.04, execute: hide)
        } else {
            model.shown = false
            hide.perform()
        }
        if wasKey, let restore, restore.isVisible { restore.makeKey() }
    }

    private func observeWhileOpen() {
        stopObserving()
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppRingController.shared.close(animated: false, reason: "space changed") }
        })
        // Posted for more than a display coming or going (it fires as the
        // ring itself appears), so only an actual change of frames counts.
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let c = AppRingController.shared
                if NSScreen.screens.map(\.frame) != c.screensAtOpen {
                    c.close(animated: false, reason: "displays changed")
                }
            }
        })
        // The mascots are alive while the ring is: a service that connects,
        // a track that changes or the player starting shows on the tile, in
        // the fan and in the centre without closing and opening again.
        let state = AppState.shared
        state.$pillPresence.dropFirst().sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &watching)
        #if !APPSTORE
        state.$musicPlaying.dropFirst().sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &watching)
        state.$musicHasTrack.dropFirst().sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &watching)
        let music = MusicController.shared
        music.$trackTitle.dropFirst().sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &watching)
        music.$artist.dropFirst().sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &watching)
        music.$artwork.dropFirst().sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &watching)
        #endif
    }

    private func stopObserving() {
        for o in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(o)
            NotificationCenter.default.removeObserver(o)
        }
        observers.removeAll()
        watching.removeAll()
    }

    // MARK: Clicks and keys, from the panel

    func mouseDown(_ event: NSEvent, right: Bool) {
        guard machine.isOpen else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let p = AppRingGeometry.flipped(NSEvent.mouseLocation, primaryHeight: primaryHeight)
        if right {
            showMenu(at: p, event: event)
            return
        }
        if let f = model.fanSlot, model.windowLayout != nil {
            if let k = windowHit(p) {
                runFan(slot: f, index: k)
                return
            }
            // Beside the list, but not on a row: nothing, rather than the
            // ring underneath deciding what a click far from it meant.
            if let c = model.windowLayout,
               c.frame.insetBy(dx: -AppRingCatalog.screenMargin, dy: -AppRingCatalog.screenMargin)
                .contains(CGPoint(x: p.x - centerCG.x, y: p.y - centerCG.y)) {
                return
            }
        } else if let f = model.fanSlot {
            if let k = fanHit(p, slot: f) {
                runFan(slot: f, index: k)
                return
            }
            // His fan is what he can do from here; a click on the mascot
            // himself is "take me there" — his card, in the island.
            let v = vector(fromCentreTo: p)
            if AppRingGeometry.length(v) <= model.geometry.outer,
               model.geometry.hover(v, occupied: model.composition.occupied) == f {
                if let pill = mascotPill(f) {
                    finish { AppRingMascotFans.openCard(pill) }
                    return
                }
                // The Clipboard's phrases are open because the pointer rests
                // on it: a click on the icon itself is still the manager.
                if let item = model.composition.slots[f], item.kind == .clipboard {
                    finish { AppRingActivation.open(item) }
                    return
                }
            }
        }
        switch machine.phase {
        case .sticky: perform(machine.step(.click(at: p)))
        case .holding, .idle: break
        }
    }

    /// A click on another display: the ring closes, and the click goes nowhere.
    func shieldClicked() { close(animated: true, reason: "click on another display") }

    func keyDown(_ event: NSEvent) -> Bool {
        guard machine.isOpen else { return false }
        if event.modifierFlags.contains(.command) {
            if event.charactersIgnoringModifiers == "," {
                close(animated: false, reason: "settings")
                NotificationCenter.default.post(name: .openFullSettings, object: "radial")
                return true
            }
            return false
        }
        let key: AppRingNavigator.Key
        switch event.keyCode {
        case 123: key = .left
        case 124: key = .right
        case 126: key = .up
        case 125: key = .down
        case 36, 76: key = .enter
        case 53: key = .escape
        case 48: key = .tab
        case 51: key = .backspace
        default:
            guard let text = event.characters, !text.isEmpty,
                  text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return false }
            key = .text(text)
        }
        // An app's windows are extra: Return on the app opens the app, and on
        // one of its windows (pointed at, or reached with the arrows) that
        // window.
        if key == .enter, model.windowLayout != nil, let f = model.fanSlot {
            if let k = model.fanTarget { runFan(slot: f, index: k) } else { commitSlot(f) }
            return true
        }
        // A list that scrolls under the arrows: Return takes what is lit.
        if key == .enter, phrasesHidden > 0, let f = model.fanSlot, let k = model.fanTarget {
            runFan(slot: f, index: k)
            return true
        }
        if key == .enter, navigator.fanSlot == nil, let f = navigator.focus,
           f < model.composition.slots.count, model.composition.slots[f]?.kind == .app {
            commitSlot(f)
            return true
        }
        var key2 = key
        if model.windowLayout != nil, navigator.fanSlot != nil {
            // A column reads down: ↓ is the next card, Esc the way out.
            if key == .down { key2 = .right }
        }
        let titles = model.composition.slots.map { $0?.title }
        let effect = navigator.handle(key2, titles: titles, fanCount: { [weak self] in self?.fanCount($0) })
        model.filter = navigator.filter
        switch effect {
        case .none: break
        case .focus(let slot):
            if model.fanSlot != nil { closeFan() }
            setTarget(slot)
        case .openFan(let slot):
            setTarget(slot)
            openFan(slot)
            model.fanTarget = 0
            keepRowInView()
        case .focusFan(let index):
            model.fanTarget = revealPhrase(index)
            keepRowInView()
            if model.windowLayout != nil { refreshStatus() }
        case .closeFan: closeFan()
        case .commit(let slot): commitSlot(slot)
        case .commitFan(let slot, let index): runFan(slot: slot, index: index)
        case .close:
            perform(machine.step(.escape))
            if machine.isOpen { close(animated: true, reason: "escape") }
        }
        return true
    }

    // MARK: Windows

    /// Asks every open app on the ring for its windows. Their counts arrive
    /// on their own, a few milliseconds apart, and nothing moves for them.
    private func countWindows(_ composition: AppRingComposition) {
        windowGeneration += 1
        pictured.removeAll()
        let prefs = AppRingPreferences.shared
        guard AXIsProcessTrusted() else { return }
        // The Dock's badges: what each app has waiting, as the Dock shows it.
        AppRingWindowCensus.shared.dockBadges(generation: windowGeneration)
        guard prefs.showWindows else { return }
        let apps = composition.items.compactMap { item -> AppRingWindowCensus.App? in
            guard item.kind == .app, item.isRunning, let id = item.bundleID else { return nil }
            let pids = NSRunningApplication.runningApplications(withBundleIdentifier: id).map(\.processIdentifier)
            return pids.isEmpty ? nil : AppRingWindowCensus.App(id: item.id, bundleID: id, pids: pids)
        }
        AppRingWindowCensus.shared.take(apps, generation: windowGeneration, tabs: prefs.browserTabs)
    }

    /// An app's windows, counted. An open fan of that app's is rebuilt in
    /// place: a browser's tabs replace its windows once its script answers.
    func windowsArrived(_ id: String, _ windows: [AppRingWindow], generation: Int) {
        guard generation == windowGeneration, machine.isOpen else { return }
        model.windows[id] = windows
        if let f = model.fanSlot, model.windowLayout != nil, model.composition.slots[f]?.id == id {
            if let item = model.composition.slots[f], !openWindowFan(f, item) { closeFan() }
        }
    }

    /// The Dock's badges, by bundle id. The ring's apps are known by theirs.
    func notificationsArrived(_ labels: [String: String], generation: Int) {
        guard generation == windowGeneration, machine.isOpen else { return }
        model.notifications = labels
    }

    func thumbnailArrived(_ number: UInt32, _ image: CGImage, generation: Int) {
        guard generation == windowGeneration, machine.isOpen else { return }
        model.thumbnails[number] = NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))
    }

    /// Lays out the fan of `item`'s windows on `slot`. False when it has none.
    @discardableResult
    private func openWindowFan(_ slot: Int, _ item: AppRingItem) -> Bool {
        let windows = model.windows[item.id] ?? []
        guard !windows.isEmpty, AppRingPreferences.shared.showWindows else { return false }
        let previous = model.fanTarget.flatMap { k in k < model.fanItems.count ? model.fanItems[k].id : nil }
        model.fanItems = windows.map { w in
            AppRingFanItem(id: w.id, title: w.title.isEmpty ? item.title : w.title, translatable: false,
                           symbol: nil, icon: nil, available: true, action: nil, item: nil, window: w)
        }
        model.windowLayout = AppRingWindows.column(geometry: model.geometry, slot: slot, count: windows.count,
                                                   center: centerCG, frame: visibleCG)
        if let previous { model.fanTarget = model.fanItems.firstIndex { $0.id == previous } }
        if let t = model.fanTarget, t >= model.fanItems.count { model.fanTarget = nil }
        // Rebuilt in place (a browser's tabs arriving) keeps where the list
        // was scrolled to, as far as the new list goes.
        if model.fanSlot != slot { model.columnScroll = 0 }
        if let c = model.windowLayout {
            model.columnScroll = min(model.columnScroll, max(windows.count - c.rows, 0))
        }
        keepRowInView()
        picture(windows)
        return true
    }

    /// Previews for these windows, each asked for once per opening.
    private func picture(_ windows: [AppRingWindow]) {
        guard AppRingThumbnails.allowed else { return }
        var numbers: [UInt32] = []
        for w in windows {
            // A tab behind another in its window has nothing of its own to show.
            guard w.kind == .window || w.showing, let n = w.windowNumber, !pictured.contains(n) else { continue }
            pictured.insert(n)
            numbers.append(n)
        }
        AppRingThumbnails.capture(numbers, generation: windowGeneration)
    }

    /// The pictures start being taken halfway through the wait for the fan,
    /// so they are there when it opens — and not for every app a flick
    /// sweeps across.
    private func warmPictures() {
        guard model.fanSlot == nil, let t = model.target, t < model.composition.slots.count,
              let item = model.composition.slots[t], item.kind == .app,
              ProcessInfo.processInfo.systemUptime - aimedAt >= AppRingCatalog.fanDwell / 2,
              let windows = model.windows[item.id], !windows.isEmpty else { return }
        picture(windows)
    }

    /// The window fan's item under a point (event tap space).
    private func windowHit(_ p: CGPoint) -> Int? {
        guard let c = model.windowLayout else { return nil }
        return AppRingWindows.row(at: vector(fromCentreTo: p), column: c, scroll: model.columnScroll,
                                  count: model.fanItems.count)
    }

    private func keepRowInView() {
        guard let c = model.windowLayout, let t = model.fanTarget else { return }
        model.columnScroll = AppRingWindows.scroll(keeping: t, from: model.columnScroll, rows: c.rows,
                                                   count: model.fanItems.count)
    }

    /// Resting on the last row shown of a longer list shows the next one, and
    /// on the first, the one before: a list can be read to its end with the
    /// trigger still held.
    private func scrollColumnAtEdge() {
        guard let c = model.windowLayout, let t = model.fanTarget else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // Resting there, not passing through on the way in.
        guard now - columnScrolledAt >= AppRingWindows.columnScrollInterval,
              now - fanTargetSince >= AppRingWindows.columnScrollInterval else { return }
        let count = model.fanItems.count
        if t == model.columnScroll + c.rows - 1, model.columnScroll + c.rows < count {
            model.columnScroll += 1
        } else if t == model.columnScroll, model.columnScroll > 0 {
            model.columnScroll -= 1
        } else {
            return
        }
        columnScrolledAt = now
        if let p = lastPointer { followFan(p) }
    }

    /// The wheel, or two fingers, over the ring: the list beside it scrolls,
    /// or the phrases round it when there are more than fit.
    func scrollWheel(_ event: NSEvent) {
        guard machine.isOpen, model.windowLayout != nil || phrasesHidden > 0 else { return }
        let row = model.windowLayout == nil ? AppRingCatalog.phrasePillHeight : AppRingWindows.card.height
        wheel += event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / row : event.scrollingDeltaY
        let rows = Int(wheel.rounded(.towardZero))
        guard rows != 0 else { return }
        wheel -= CGFloat(rows)
        if let c = model.windowLayout {
            let top = max(model.fanItems.count - c.rows, 0)
            model.columnScroll = min(max(model.columnScroll - rows, 0), top)
        } else {
            showPhrases(from: model.fanScroll - rows)
        }
        if let p = lastPointer { followFan(p) }
    }

    // MARK: The menu

    private func showMenu(at p: CGPoint, event: NSEvent) {
        guard let container else { return }
        let v = vector(fromCentreTo: p)
        guard let slot = model.geometry.hover(v, occupied: model.composition.occupied),
              let item = model.composition.slots[slot] else { return }
        setTarget(slot)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let prefs = AppRingPreferences.shared
        func add(_ title: String, _ handler: @escaping @MainActor () -> Void) {
            let entry = AppRingMenuItem(title: title, handler: handler)
            menu.addItem(entry)
        }
        switch item.kind {
        case .app:
            if let app = AppRingActivation.running(item) {
                add(L("Show")) { [weak self] in self?.finish { AppRingActivation.open(item) } }
                add(app.isHidden ? L("Unhide") : L("Hide")) { [weak self] in
                    self?.finish {
                        if app.isHidden { _ = app.unhide() } else { AppRingActivation.hide(item) }
                    }
                }
                add(L("Quit")) { [weak self] in self?.finish { AppRingActivation.quit(item) } }
            } else {
                add(L("Open")) { [weak self] in self?.finish { AppRingActivation.open(item) } }
            }
            menu.addItem(.separator())
            let pinned = prefs.pins.contains { $0.id == item.id }
            if item.group != .start || pinned {
                let keep = AppRingMenuItem(title: L("Keep in Ring")) {
                    if pinned { prefs.unpin(id: item.id) } else { prefs.pin(id: item.id, path: item.path, title: item.title) }
                }
                keep.state = pinned ? .on : .off
                menu.addItem(keep)
            }
            if item.id != AppRingItems.finderID {
                add(L("Remove from Ring")) { [weak self] in
                    prefs.hide(id: item.id)
                    self?.close(animated: true, reason: "removed from ring")
                }
            }
            menu.addItem(.separator())
            add(L("Show in Finder")) { [weak self] in self?.finish { AppRingActivation.showInFinder(item) } }
        case .folder:
            add(L("Open")) { [weak self] in self?.finish { AppRingActivation.open(item) } }
            add(L("Remove from Ring")) { [weak self] in
                prefs.hide(id: item.id)
                self?.close(animated: true, reason: "removed from ring")
            }
        case .trash:
            add(L("Open")) { [weak self] in self?.finish { AppRingActivation.open(item) } }
        case .clipboard:
            add(L("Open")) { [weak self] in self?.finish { AppRingActivation.open(item) } }
            add(L("Radial menu settings…")) { [weak self] in
                self?.finish { NotificationCenter.default.post(name: .openFullSettings, object: "radial") }
            }
        case .notchy:
            add(L("Radial menu settings…")) { [weak self] in
                self?.finish { NotificationCenter.default.post(name: .openFullSettings, object: "radial") }
            }
        case .mascot:
            guard let pill = AppRingMascots.pillID(ofItem: item.id) else { return }
            add(L("Open")) { [weak self] in self?.finish { AppRingMascotFans.openCard(pill) } }
            add(L("Remove from Ring")) { [weak self] in
                prefs.hide(id: item.id)
                self?.close(animated: true, reason: "removed from ring")
            }
        case .more:
            return
        }
        let local = container.convert(event.locationInWindow, from: nil)
        menu.popUp(positioning: nil, at: local, in: container)
    }

    #if DEBUG
    /// Set by `AppRingPreview`: the pointer is not followed, so a capture shows
    /// the state that was asked for rather than wherever the mouse rests.
    private var frozen = false

    /// `AppRingPreview`: the ring frozen on a known state, opened for clicking.
    private var seededPhrases: [MemoryPhrase]?

    func debugOpen(at p: CGPoint, seed: String, style: AppRingLook?, target: Int?) {
        if machine.isOpen { close(animated: false, reason: "debug reopen") }
        frozen = true
        source = .button
        perform(machine.step(.press(.button, at: p, t: ProcessInfo.processInfo.systemUptime)))
        if let style { model.look = style }
        switch seed {
        case "notchy":
            if let slot = model.composition.slot(ofID: AppRingItems.notchyID) {
                setTarget(slot)
                openFan(slot)
                model.fanTarget = target ?? 1
            }
        case "filter":
            _ = keyDownText("ca")
        case "mascots":
            // Aimed at the first mascot, its fan closed: the tiles as they rest.
            if let slot = model.composition.slots.lastIndex(where: { $0?.kind == .mascot }) { setTarget(slot) }
        case "music", "mattermost", "ato", "whatsapp", "notifications":
            // That pill's fan open, as a pointer resting on its mascot leaves it.
            if let slot = model.composition.slot(ofID: AppRingMascots.itemID("integration_" + seed)) {
                setTarget(slot)
                openFan(slot)
                model.fanTarget = target
            }
        case "windows", "thumbnails", "tabs", "column":
            seedWindows(seed, target: target)
        case "clipboard":
            // The Clipboard's fan open on the Memory's phrases, as kept.
            if let slot = model.composition.slots.firstIndex(where: { $0?.kind == .clipboard }) {
                setTarget(slot)
                openFan(slot)
                model.fanTarget = target
            }
        case "phrases":
            // The same fan with more made-up phrases than stand round the
            // ring, brought on as far as the one in focus.
            seededPhrases = (1...40).map { MemoryPhrase(id: UUID(), text: "Phrase \($0)", savedAt: Date(), nickname: "Phrase \($0)") }
            if let slot = model.composition.slots.firstIndex(where: { $0?.kind == .clipboard }) {
                setTarget(slot)
                openFan(slot)
                model.fanTarget = target.map { revealPhrase(min($0, 40)) }
            }
            seededPhrases = nil
        default:
            if let target, target < model.composition.slots.count { setTarget(target) }
        }
        model.hint = ""
    }

    /// Chooses the nth person on the fan a seed opened, by the road a click
    /// takes: the ring in click mode with the keyboard, then closing, handing
    /// it back, and the card opening once it has gone. Opening the card directly
    /// (`compose=`) skips all of that, and two fixes of a card that "closed by
    /// itself" were checked that way while it went on closing.
    func debugPick(_ n: Int) -> String {
        guard let slot = model.fanSlot else { return "no fan is open" }
        let people = model.fanItems.indices.filter { model.fanItems[$0].mascot == .person }
        guard people.indices.contains(n) else { return "\(people.count) people on the fan" }
        frozen = false
        stayOpen()
        runFan(slot: slot, index: people[n])
        return "picked person \(n + 1) of \(people.count)"
    }

    /// Made-up windows on every open app — a number on each — and one app's
    /// fan open: `windows` as cards, `thumbnails` as pictures, `tabs` as a
    /// browser's tabs, `column` as the list more than six windows make. The
    /// real census of this opening is dropped, so it cannot overwrite them.
    private func seedWindows(_ seed: String, target: Int?) {
        windowGeneration += 1
        let apps = model.composition.slots.enumerated().compactMap { i, s in s?.kind == .app ? (i, s!) : nil }
        for (n, (_, item)) in apps.enumerated() where item.isRunning || n % 3 == 0 {
            model.windows[item.id] = (0..<(n % 4 + 1)).map {
                AppRingWindow(id: "seed\(n).\($0)", kind: .window, title: "\(item.title) \($0 + 1)")
            }
        }
        // Past the first quarter of the ring, so the fan has room on the right.
        guard let (slot, item) = apps.first(where: { $0.0 >= model.composition.tier / 8 }) ?? apps.first else { return }
        let titles = ["Quarterly report — draft", "Inbox (12)", "Design review", "notchy — main.swift",
                      "Flight to Lisbon", "Recipes", "Untitled", "Budget 2027.numbers", "Notes from the call",
                      "Release checklist", "Photos — Summer", "Terminal — zsh", "Invoice #4411", "Calendar"]
        let count = seed == "column" ? 14 : (seed == "tabs" ? 5 : 3)
        var windows: [AppRingWindow] = []
        for k in 0..<count {
            let number = UInt32(990_000 + k)
            if seed == "tabs" {
                windows.append(AppRingWindow(id: "seedtab\(k)", kind: .tab, title: titles[k],
                                             host: ["docs.example.com", "mail.example.com", "figma.com",
                                                    "github.com", "flights.example.org"][k],
                                             minimized: k == 4, windowNumber: k < 3 ? 990_000 : 990_001,
                                             scriptWindow: "1", tabIndex: k + 1, showing: k == 1 || k == 3))
            } else {
                windows.append(AppRingWindow(id: "seed\(k)", kind: .window, title: titles[k],
                                             minimized: k == count - 1, windowNumber: number))
            }
            if seed != "windows" { model.thumbnails[number] = Self.fakeWindow(k) }
        }
        model.windows[item.id] = windows
        // The Dock's red badges, on two other apps.
        for (n, (_, other)) in apps.enumerated() where other.id != item.id && n < 6 && n % 2 == 1 {
            model.notifications[other.id] = n == 1 ? "11" : "•"
        }
        setTarget(slot)
        openFan(slot)
        model.fanTarget = target ?? 1
        keepRowInView()
        refreshStatus()
    }

    /// A window drawn in a few strokes: a title bar and lines of text, in
    /// one of a few colours.
    private static func fakeWindow(_ k: Int) -> NSImage {
        let size = NSSize(width: k % 2 == 0 ? 232 : 200, height: 150)
        let hues: [CGFloat] = [0.58, 0.08, 0.35, 0.78, 0.0, 0.5]
        return NSImage(size: size, flipped: true) { r in
            NSColor(calibratedHue: hues[k % hues.count], saturation: 0.12, brightness: 0.97, alpha: 1).setFill()
            NSBezierPath(rect: r).fill()
            NSColor(white: 0.86, alpha: 1).setFill()
            NSBezierPath(rect: NSRect(x: 0, y: 0, width: r.width, height: 18)).fill()
            for (i, c) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
                c.setFill()
                NSBezierPath(ovalIn: NSRect(x: 7 + CGFloat(i) * 11, y: 5, width: 8, height: 8)).fill()
            }
            NSColor(calibratedHue: hues[k % hues.count], saturation: 0.6, brightness: 0.75, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 12, y: 30, width: r.width * 0.5, height: 12), xRadius: 3, yRadius: 3).fill()
            NSColor(white: 0.55, alpha: 1).setFill()
            for line in 0..<6 {
                let w = r.width * [0.8, 0.66, 0.74, 0.5, 0.7, 0.4][line]
                NSBezierPath(roundedRect: NSRect(x: 12, y: 52 + CGFloat(line) * 14, width: w, height: 6),
                             xRadius: 3, yRadius: 3).fill()
            }
            return true
        }
    }

    private func keyDownText(_ text: String) -> Bool {
        let titles = model.composition.slots.map { $0?.title }
        if case .focus(let slot) = navigator.handle(.text(text), titles: titles, fanCount: { _ in nil }) {
            setTarget(slot)
        }
        model.filter = navigator.filter
        return true
    }
    #endif

    // MARK: Windows

    private func ensurePanel() -> AppRingPanel? {
        if let panel { return panel }
        let p = AppRingPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 400),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = false
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.becomesKeyOnlyIfNeeded = false
        // Above the island (+3): the ring opens over it as readily as over
        // anything else, and the island's own drag ghost (+4) only exists
        // while the island is being dragged.
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 4)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle, .transient]
        let view = AppRingContainerView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        view.autoresizingMask = [.width, .height]
        let host = NSHostingView(rootView: Localizing { AppRingRootView(model: self.model) })
        host.frame = view.bounds
        host.autoresizingMask = [.width, .height]
        view.addSubview(host)
        p.contentView = view
        panel = p
        container = view
        return p
    }

    private func showShields(except screen: NSScreen) {
        shields.forEach { $0.orderOut(nil) }
        let others = NSScreen.screens.filter { $0 != screen }
        while shields.count < others.count {
            let s = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            s.isOpaque = false
            s.backgroundColor = NSColor.black.withAlphaComponent(0.001)
            s.hasShadow = false
            s.ignoresMouseEvents = false
            s.hidesOnDeactivate = false
            s.isReleasedWhenClosed = false
            s.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 4)
            s.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle, .transient]
            s.contentView = AppRingShieldView(frame: .zero)
            shields.append(s)
        }
        for (s, other) in zip(shields, others) {
            s.setFrame(other.frame, display: false)
            s.orderFrontRegardless()
        }
    }
}

/// The ring's window: a panel that takes the keyboard without making Notchy
/// the active app.
final class AppRingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Takes every click and key on the panel itself, so the hosting view never
/// swallows one, and hands them to the controller.
final class AppRingContainerView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) { AppRingController.shared.mouseDown(event, right: false) }
    override func rightMouseDown(with event: NSEvent) { AppRingController.shared.mouseDown(event, right: true) }
    override func otherMouseDown(with event: NSEvent) { AppRingController.shared.mouseDown(event, right: false) }
    override func keyDown(with event: NSEvent) {
        if !AppRingController.shared.keyDown(event) { super.keyDown(with: event) }
    }
    override func scrollWheel(with event: NSEvent) { AppRingController.shared.scrollWheel(event) }
}

/// A display the ring is not on: a click there closes it and goes no further.
final class AppRingShieldView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { AppRingController.shared.shieldClicked() }
    override func rightMouseDown(with event: NSEvent) { AppRingController.shared.shieldClicked() }
    override func otherMouseDown(with event: NSEvent) { AppRingController.shared.shieldClicked() }
}

/// A menu item that runs a closure, so the menu needs no target objects.
/// Menus act on the main thread, which is what `@MainActor` asks.
@MainActor
final class AppRingMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(title: String, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func run() { handler() }
}
