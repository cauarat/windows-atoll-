import AppKit
import Combine
import SwiftUI

@MainActor
final class IslandWindowController: NSWindowController {
    /// Views that can take a keystroke. The panel is non-activating, so it never
    /// becomes key on its own and a TextField in one of these would sit there
    /// looking focused while swallowing everything typed into it.
    /// Views whose field may hold the keyboard once the user has clicked into it.
    /// Not "views that take the keyboard when they appear" — see `wireFSM`.
    /// Views whose field may hold the keyboard once the user has clicked into it.
    /// Not "views that take the keyboard when they appear" — see `wireFSM`.
    /// Home is here because it can hold a message with a reply box.
    #if APPSTORE
    static let viewsWithTextFields: Set<IslandView> = [.prompt, .message, .overview, .web]
    #else
    static let viewsWithTextFields: Set<IslandView> = [.prompt, .message, .overview, .web, .webchat]
    #endif

    /// Whether a drag arriving now should land on a reply rather than in the
    /// bin. Asked on the way in and again on drop, because a drag can begin
    /// before the card is showing and finish after it is.
    ///
    /// Only a card that is open: a folded island goes on saying which view it
    /// was on, and a file dropped on it was staged on a card nobody could see.
    @MainActor
    static var replyIsCatching: Bool {
        AppState.shared.mode == .expanded
            && MessageInbox.shared.replyAcceptsFiles(for: AppState.shared.view)
    }


    private var islandPanel: IslandPanel!
    private var state: AppState { AppState.shared }

    // State machine (replaces all hover/absence/auto-close timers)
    let fsm = IslandStateMachine()

    /// Mouse is over the island or the buttons on its edge. Drives the FSM,
    /// so reaching for a button does not start the island's collapse countdown.
    private var wasHovering = false
    /// Mouse is over the island itself. Guards the click monitor, so a click
    /// on an edge button is that button's alone and does not also expand the
    /// island to its default view.
    private var wasInIsland = false

    /// A card that arrived while the greeting was still playing.
    ///
    /// The greeting owns the island until it has run its course, so `notify(_:)`
    /// parks the view here instead of expanding onto it; the `.coucou` → `.petit`
    /// arm of `onTransition` hands it on once the canvas has folded.
    private var pendingNotifyView: IslandView?

    /// The view `openByRequest(_:)` was asked for, for the length of the click
    /// that opens the island: the `.home` arm of `onTransition` lands there
    /// instead of on `defaultView()`.
    private var requestedLanding: IslandView?

    /// Slack around the island that still counts as reaching it.
    private static let enterMargin: CGFloat = 6
    /// How long a bar put down out in the open waits under the pointer before
    /// it opens: long enough for a press to pick it up first.
    private static let freeHoverDelay: TimeInterval = 0.18

    /// How many slots the docked tab was last drawn with, so a tab that grows
    /// or shrinks moves the panel and the resting copies once.
    private var lastTabSlots = 0
    /// The voice message whose words the open card was waiting for, as of the
    /// last frame.
    private var awaitedWords: String?
    /// The press that closed the picker landed on the "+" itself: its release
    /// must not open the picker straight back up.
    private var pickerClosedByPress = false
    /// A press on one of a resting tab's pinned buttons. Dragged, it moves
    /// the button along the column rather than carrying the tab — the handle,
    /// Mochi and the "+" carry. The slot, and where the press was (screen
    /// coordinates, as `grab` keeps them).
    private var tabPress: (slot: Int, at: CGPoint)? = nil
    /// Slack around an open island that still counts as being on it.
    private static let stayMargin: CGFloat = 20
    private var frameTimer: Timer?
    private var keyMonitor: Any?
    /// Separate from `keyMonitor` because this one is local: it can consume the
    /// event, which is the only way a pasted screenshot reaches the reply.
    private var pasteMonitor: Any?
    private var viewSubscription: AnyCancellable?
    private var alarmSubscription: AnyCancellable?
    private var modeSubscription: AnyCancellable?
    private var closeHotkeySubscription: AnyCancellable?

    // Confused recovery timer (set by handleDizzy)
    private var confusedRecoveryTimer: DispatchWorkItem?

    // Suppress peek sound on next reveal (e.g. musicReveal)
    var silentNextReveal = false

    // Finished-pin timer
    private var finishedPinTimer: DispatchWorkItem?

    // Bot-head hover (love emote — mirrors prototype botHover())
    private var hoverTimer: DispatchWorkItem?
    private var botHoverTimer: DispatchWorkItem?
    private var botHovering: Bool = false
    private var lastLoveTime: Double = 0
    private var botHoverStartPos: CGPoint = .zero

    // Carrying the island somewhere else
    /// A press that may become a carry, and the carry itself. See `IslandGrab`.
    private var grab = IslandGrab.Gesture()
    /// Shuts the island under the hand that just put it down, until that hand
    /// has left it once.
    private var hoverGate = IslandGrab.HoverGate()
    /// Where the pointer was inside the panel (AppKit, y-up) when it lifted the
    /// island. The panel follows the pointer by keeping it on this point.
    private var carryPoint: CGPoint = .zero
    /// The display the island was picked up on: what `afterDrop` swaps out.
    private var carriedFrom: String?
    /// The zones a carry lights up, on the display under the pointer.
    private let dropZones = IslandDropZonesController()
    /// Where `simulateCarry` says the pointer is. Nil — the real pointer — but
    /// for that.
    private var simulatedMouse: NSPoint?
    /// Whether it says ⌥ is held.
    private var simulatedOption = false
    #if DEBUG
    /// Where `simulatePointer` says the pointer is, carrying nothing.
    private var simulatedPointer: NSPoint?
    var pointer: NSPoint { simulatedPointer ?? NSEvent.mouseLocation }
    #else
    var pointer: NSPoint { NSEvent.mouseLocation }
    #endif
    /// ⌥ during a carry makes a second island. See `IslandMitosis`.
    private let mitosis = IslandMitosis()
    /// What draws the island while it is carried, with more than one display.
    private let twin = IslandCarryTwin()
    /// The map of the displays that comes up beside an island just put down.
    let displayChip = IslandDisplayChip()
    /// The walkthrough of all this, while one is up. See `DragTour`.
    weak var tour: DragTour? {
        didSet { mitosis.quiet = tour != nil }
    }
    /// The walkthrough has the island: no hover, click, card or timer does.
    var isTouring: Bool { tour?.holdsIsland == true }
    /// The display the other half is on, while a carry is split.
    var splitHome: NSScreen? { mitosis.splitHome }

    // Window attach drag (M8)
    private var attachDragStart: NSPoint? = nil
    private var pendingIslandClick = false   // any island click → expand on mouseUp
    private var inAttachDrag = false
    private var dropView: FileDropNSView?
    /// The trip out to Finder for a file, with a card waiting. See `FileFetch`.
    private var fileFetch = FileFetch()
    private var dragGhostPanel: NSPanel? = nil
    private var dragGhostSize: CGFloat = 0
    private var ghostCurrentOrigin: NSPoint = .zero
    private var highlightPanel: NSPanel? = nil
    private var highlightWindowPid: pid_t = 0

    // Notch real dimensions (set on init)
    private var notchW: CGFloat = IslandConst.notchWidth
    private var notchH: CGFloat = IslandConst.notchHeight
    private var hasNotch = true

    /// The panel's size. The island is drawn inside it.
    ///
    /// Large enough for the biggest island plus the buttons hung off its edges.
    /// Costs nothing to oversize: `ignoresMouseEvents` starts true and is only
    /// cleared while the pointer is inside the chrome rect, so the panel's own
    /// size has never decided what it swallows.
    static let panelWidth: CGFloat = 1200
    static let panelHeight: CGFloat = 820

    /// Consecutive ticks the panel has accepted the mouse while the pointer was
    /// nowhere near it. See the watchdog in `pollFrame`.
    private var clickThroughStuckTicks = 0

    /// The island's shape follows its view, so a view change is a resize. These
    /// remember the last one, and where the pointer was when it happened, so
    /// the chrome sliding out from under a still cursor is not read as the
    /// user leaving — see the hover computation in `pollFrame`.
    private var lastPolledView: IslandView?
    private var reshapedAt: Date?
    private var pointerWhenReshaped: CGPoint?

    /// The screen the panel is on, so a move that changes nothing costs nothing.
    /// The runtime id, not the stored one — see `IslandDisplays.runtimeID`.
    private var currentScreenID: CGDirectDisplayID?
    /// The same screen's key, which is what positions and choices are stored by.
    private(set) var currentScreenKey: String?

    convenience init(screen: NSScreen) {
        let panel = IslandPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: Self.panelHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        self.init(window: panel)
        self.islandPanel = panel
        move(to: screen)
        setupPanel(screen: screen)
    }

    /// Puts the island on `screen`, measuring that screen's own notch, at the
    /// position that screen keeps.
    ///
    /// The frame used to be set once, in `init`, and never again — so plugging a
    /// display in left Mochi where she was, and closing the lid in clamshell
    /// stranded her on a screen that no longer existed. `constrainFrameRect`
    /// returns the rect untouched, so AppKit never pulled her back either.
    func move(to screen: NSScreen) {
        guard let panel = window as? IslandPanel else { return }
        // In the hand, the panel goes where the pointer goes. A display plugged
        // in or a Space switched mid-carry would otherwise put it back at its
        // spot while the hand goes on carrying an island no longer under it.
        // The carry reads the displays afresh every frame, and `land` measures
        // and places it on whichever one it is let go over.
        guard !grab.isCarrying else { return }
        let id = IslandDisplays.runtimeID(for: screen)
        let key = IslandDisplays.key(for: screen)
        // Arriving on another display, the island takes the place of the
        // resting copy that stood there, which is the resting island drawn
        // still: it goes straight to that, size, shape and Mochi, rather than
        // springing out of the bar or tab it was on the last display. A fold
        // still running from a card closed over there is over too.
        let hop = currentScreenID != nil && id != currentScreenID && state.mode != .expanded
        let geometry = measure(screen)

        let position = state.position(for: key)
        let frame = Self.panelFrame(on: screen, position: position, geometry: geometry)
        if hop { state.placementSnap = true }
        publish(Self.placement(on: screen, position: position, geometry: geometry, panelFrame: frame),
                geometry: geometry, still: hop)
        // Drawn in the new place before the window gets there, so the two
        // arrive in the same frame rather than one after the other.
        panel.contentView?.layoutSubtreeIfNeeded()
        if hop {
            snapGeneration += 1
            let generation = snapGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, generation == self.snapGeneration else { return }
                    self.state.islandSettles &+= 1
                    self.window?.contentView?.layoutSubtreeIfNeeded()
                    self.state.placementSnap = false
                }
            }
        }
        panel.setFrame(frame, display: true)
        if hop {
            // A spring that has just been stopped (`IslandMotion.still`) is
            // drawn once more where it was, and only then where it ends; one
            // that had only just started, twice. Those drawings are these, not
            // the next frames on the new display.
            for _ in 0..<2 {
                panel.contentView?.subviews.forEach { $0.needsLayout = true }
                CATransaction.flush()
            }
        }
        twinFollows()
        currentScreenID = id
        currentScreenKey = key

        // Moving a window between displays does not reliably leave it above the
        // menu bar on the new one.
        if panel.isVisible { panel.orderFrontRegardless() }

        // Which display the island thinks it is on, and at what size. Two rounds
        // of this went on guesswork about behaviour that cannot be seen from a
        // build machine; one line in ~/Library/Logs/Notchy/island.log is cheaper.
        //
        // Once per place, not once per call: macOS announces new screen
        // parameters many times a second while a display's brightness moves,
        // and a thousand copies of this line a minute pushed everything else
        // out of the log.
        let line = "→ \(IslandDisplays.localizedName(for: screen)) "
            + "[\(id.map(String.init) ?? "?")] \(key ?? "?") "
            + "\(Int(geometry.width))×\(Int(geometry.height)) "
            + "notch=\(geometry.hasNotch) at \(position)"
        if line != lastPlaced {
            lastPlaced = line
            appendAppLog("island.log", line)
        }
    }

    /// The last placement written to the log.
    private var lastPlaced = ""
    /// Which hop `placementSnap` belongs to, so an older one's reset cannot
    /// end a newer one's early.
    private var snapGeneration = 0

    /// Measures `screen`'s notch, for the clicks and the panel. The views get
    /// it with the island's place there (`publish`), never ahead of it.
    private func measure(_ screen: NSScreen) -> IslandScreenGeometry {
        let geometry = Self.screenGeometry(for: screen)
        notchW = geometry.width
        notchH = geometry.height
        hasNotch = geometry.hasNotch
        islandPanel.notchWidth = notchW
        islandPanel.notchHeight = notchH
        return geometry
    }

    /// Publishes only a change: every view reads this, and `@Published` fires
    /// on every set whether or not anything differs.
    ///
    /// The display's measurements go with it, in the same change, and it is
    /// committed on the spot: see `AppState.islandSpot`. `still` puts the
    /// island there with nothing springing, and ends a fold still running.
    private func publish(_ placement: IslandPlacement, geometry: IslandScreenGeometry? = nil,
                         still: Bool = false) {
        var spot = state.islandSpot
        spot.placement = placement
        if let geometry { spot.geometry = geometry }
        if still { spot.arrivals &+= 1 }
        guard state.islandSpot != spot else { return }
        IslandMotion.commit(still ? IslandMotion.still : Transaction(), to: state) {
            if still, state.foldingCard { state.cardFolded() }
            state.islandSpot = spot
        }
    }

    /// The island's resting footprint and the panel's size, for `IslandAnchor`.
    ///
    /// The resting footprint is the compact bar — what a hand is actually
    /// holding when it carries the island — which on a Mac is the notch plus its
    /// tail, measured per display. Docked, the same bar stands up as a tab.
    ///
    /// The tab is as tall as what it holds, so it is the one being drawn —
    /// which everything placed from these metrics (the dock's clamp, the side
    /// strips a drop aims at, a resting copy's panel) then agrees with.
    static func metrics(for geometry: IslandScreenGeometry,
                        tabSlots: Int = AppState.shared.tabSlots.count) -> IslandAnchor.Metrics {
        IslandAnchor.Metrics(
            rest: CGSize(width: geometry.width + 160, height: geometry.height),
            panel: CGSize(width: panelWidth, height: panelHeight),
            tab: IslandTabLayout.size(slots: tabSlots))
    }

    /// The display's size and its work area inside it, y-down from its own
    /// top-left: the space `IslandAnchor` works in.
    ///
    /// `visibleFrame` is the Mac's work area: a dropped or docked island keeps
    /// clear of the Dock and the menu bar, where one in the notch deliberately
    /// does not.
    static func layout(of screen: NSScreen) -> (size: CGSize, work: CGRect) {
        let f = screen.frame, vf = screen.visibleFrame
        return (f.size, CGRect(x: vf.minX - f.minX, y: f.maxY - vf.maxY,
                               width: vf.width, height: vf.height))
    }

    /// Where the panel goes on `screen` for a stored position, in AppKit's
    /// own coordinates — the one y flip between `IslandAnchor`, which counts
    /// down from the top like the web port it has to agree with, and AppKit.
    ///
    /// Only the notch sits over the menu bar (`IslandAnchor.Rules.mac`): top
    /// left or top right there would cover the Apple menu or the status items.
    static func panelFrame(on screen: NSScreen, position: String,
                           geometry: IslandScreenGeometry) -> NSRect {
        let (size, work) = layout(of: screen)
        let o = IslandAnchor.panelOrigin(position, screen: size, work: work,
                                         metrics: metrics(for: geometry), rules: .mac)
        return NSRect(x: screen.frame.minX + o.x, y: screen.frame.maxY - o.y - panelHeight,
                      width: panelWidth, height: panelHeight)
    }

    /// What the views and the hit test read, for a panel at `panelFrame`.
    static func placement(on screen: NSScreen, position: String,
                          geometry: IslandScreenGeometry, panelFrame: NSRect) -> IslandPlacement {
        let (_, work) = layout(of: screen)
        let metrics = metrics(for: geometry)
        let anchor = IslandAnchor.resolve(position, areaW: work.width, areaH: work.height, metrics: metrics)
        let panelLeft = panelFrame.minX - screen.frame.minX
        let panelTop = screen.frame.maxY - panelFrame.maxY
        let home = anchor.dock == nil && anchor.free == nil
            && anchor.edge == .top && anchor.align == .centre
        return IslandPlacement(
            anchor: anchor, metrics: metrics,
            workInPanel: work.offsetBy(dx: -panelLeft, dy: -panelTop),
            isNotchHome: geometry.hasNotch && home)
    }

    /// The island's own rectangle in screen coordinates, or nil while there is
    /// no panel. What anything that has to sit beside the island reads.
    func islandScreenFrame() -> CGRect? {
        guard let panel = window as? IslandPanel else { return nil }
        let r = panel.currentIslandFrame(nw: notchW, nh: notchH)
        return r.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
    }

    /// Places the panel again after a position changed — in Settings, or on
    /// the map there.
    func reposition() {
        guard let screen = window?.screen ?? NSScreen.main else { return }
        move(to: screen)
    }

    /// Whether the island is already on this screen.
    func isOn(_ screen: NSScreen) -> Bool {
        guard let id = IslandDisplays.runtimeID(for: screen) else { return false }
        return id == currentScreenID
    }

    // MARK: - The docked tab's clicks
    //
    // A docked tab is a dock: resting the pointer on it opens nothing, and each
    // slot answers a click — Mochi with the card, a pinned button with its
    // view, the "+" with the picker. The press is AppKit's, through the same
    // monitors that opened the resting island on a click, so a slot takes
    // exactly the click the island always took.

    /// A click on the resting tab, panel coordinates.
    private func tabClick(at local: CGPoint) {
        guard let panel = window as? IslandPanel else { return }
        if let picker = pickerRectInPanel(), picker.contains(local) { return }
        let island = panel.currentIslandFrame(nw: notchW, nh: notchH)
        // Island-local, y-down, like `IslandTabLayout`.
        let p = CGPoint(x: local.x - island.minX, y: island.maxY - local.y)
        let slots = state.tabSlots
        guard let i = IslandTabLayout.slot(at: p, slots: slots.count) else { return }
        switch slots[i] {
        case .mochi:
            openByRequest(.overview)
        case .cue:
            if FocusTimer.shared.isEngaged {
                openByRequest(.timer)
            } else {
                openByRequest(nil)
                IslandEdgeAction.hydration.perform()
            }
        case .character(let id):
            openByRequest(nil)
            openPill(id)
        case .pinned(let action):
            if let builtIn = IslandEdgeAction(rawValue: action) {
                // Hydration, the Agenda and Jarvis only set the view, so the
                // island has to be up first; the rest open panels of their own.
                if builtIn == .hydration || builtIn == .agenda || builtIn == .jarvis { openByRequest(nil) }
                builtIn.perform()
            } else {
                // `openPill` sets the view and assumes an open island: the
                // ring, where it was written, only exists while one is.
                openByRequest(nil)
                openPill(action)
            }
        case .add:
            if pickerClosedByPress { return }
            state.tabPickerOpen.toggle()
        }
    }

    /// Opens the island because something outside it was clicked — a slot of
    /// its tab, a mascot on the app ring — as a click on the resting bar does:
    /// by hand, so leaving folds it back. Then shows `view` if one is asked.
    ///
    /// The card is centred on the tab, so a slot near either end of a tall
    /// tab is outside it, and the pointer that clicked is not on the card it
    /// opened. `HoverGate` holds the card until the pointer has been on it;
    /// without that the next poll read a leave and folded it at once.
    ///
    /// A card for writing to somebody waits for more than that: it stays until
    /// the pointer has come to it and gone with nothing written, however long
    /// that takes, and words on it hold it past then (`ComposeRules.holdsCard`).
    func openByRequest(_ view: IslandView?) {
        guard state.isEnabled, !grab.isCarrying, !isTouring else { return }
        state.tabPickerOpen = false
        // The island opens on the view asked for, not on Home and then over
        // to it: the cards the opening inserts start from the first view they
        // see, and Home would fade out of a card that was never Home.
        requestedLanding = view
        fsm.requested()
        requestedLanding = nil
        // Whatever was counting down was the card this one replaces.
        state.holdingUntil = nil
        if let view { expand(to: view) }
        // `fsm.requested()` expands synchronously, through `onTransition`.
        if state.mode == .expanded { hoverGate.afterClickOpen(untilVisited: state.isComposing) }
    }

    /// The card being written on starts waiting for the pointer again: it was
    /// just addressed to somebody picked on it, or its words were taken back.
    /// Either one can shrink the card out from under a pointer that has not
    /// gone anywhere, and neither is the user leaving.
    private func waitForPointerAgain() {
        guard state.isComposing else { return }
        fsm.requested()
        hoverGate.afterClickOpen(untilVisited: true)
    }

    /// The open picker's rectangle in panel coordinates, AppKit y-up — where
    /// `IslandRootView` draws it, from the same layout.
    private func pickerRectInPanel() -> CGRect? {
        guard state.tabPickerOpen, let panel = window as? IslandPanel,
              let side = state.islandPlacement.anchor.dock?.side,
              let slot = state.tabSlots.firstIndex(of: .add) else { return nil }
        let island = panel.currentIslandFrame(nw: notchW, nh: notchH)
        let size = IslandTabPickerView.size(state)
        // The work area, island-local and y-down, as the layout wants it.
        let within = state.islandPlacement.workInPanel
            .offsetBy(dx: -island.minX, dy: -(panel.frame.height - island.maxY))
        let o = IslandTabLayout.pickerOrigin(forSlot: slot, size: size,
                                             mirrored: side == .right, within: within)
        return CGRect(x: island.minX + o.x, y: island.maxY - o.y - size.height,
                      width: size.width, height: size.height)
    }

    // MARK: - Moving a button along the tab
    //
    // A dock's buttons are arranged on the dock: press one, drag it up or
    // down, let go. Every slot but the "+" answers, Mochi and the cue
    // included, so the tab is carried by its handle, its shoulders or the "+"
    // instead. `IslandTabLayout` says where a button lands and who steps
    // aside; `IslandTabContent` draws it; this wires the press.

    /// The slot under a press on a resting tab, when the tab has two or more
    /// to arrange; nil anywhere else, where the press is a carry. Every slot
    /// but the "+" answers — Mochi, the cue, a character, a pinned button —
    /// so the whole column can be put in order by hand.
    private func movableSlot(at local: CGPoint) -> Int? {
        guard let i = tabSlot(at: local) else { return nil }
        let slots = state.tabSlots
        guard slots[i] != .add, IslandTabLayout.movableRange(in: slots) != nil else { return nil }
        return i
    }

    /// Which slot of a resting tab a press in panel coordinates is on, with
    /// the open picker — a card of its own, over the screen — taken out.
    private func tabSlot(at local: CGPoint) -> Int? {
        guard state.isEnabled, state.islandPlacement.form == .tab, state.mode == .compact,
              !state.islandPlacement.isCarried, let panel = window as? IslandPanel else { return nil }
        if let picker = pickerRectInPanel(), picker.contains(local) { return nil }
        let island = panel.currentIslandFrame(nw: notchW, nh: notchH)
        let p = CGPoint(x: local.x - island.minX, y: island.maxY - local.y)
        return IslandTabLayout.slot(at: p, slots: state.tabSlots.count)
    }

    /// A right-click on a slot takes it off the tab, there and then: the
    /// column closes up and the "+" card holds the tick it comes back by.
    /// The "+" itself is that way back, so it keeps its own clicks.
    private func tabRightClick(at local: CGPoint) -> Bool {
        guard let i = tabSlot(at: local) else { return false }
        let slots = state.tabSlots
        guard IslandTabLayout.removable(slots[i]) else { return false }
        cancelTabDrag()
        state.hideTabSlot(slots[i])
        SoundEngine.shared.play("pop")
        return true
    }

    /// A right-click anywhere the island can be picked up by, a tab's own slots
    /// aside, offers the displays it can be on.
    private func rightClick(at local: CGPoint) -> Bool {
        guard !isTouring else { return false }
        if tabRightClick(at: local) { return true }
        guard !grab.isActive, canGrab(at: local), let screen = window?.screen else { return false }
        hoverTimer?.cancel()
        botHoverTimer?.cancel()
        displayChip.hide()
        IslandDisplayMenu.show(for: screen)
        return true
    }

    /// Every drag event of such a press: past the threshold the button lifts
    /// and follows the pointer along the column, the others stepping aside.
    private func tabDragMoved(_ press: (slot: Int, at: CGPoint)) {
        guard let panel = window as? IslandPanel,
              let run = IslandTabLayout.movableRange(in: state.tabSlots) else { return }
        let mouse = simulatedMouse ?? NSEvent.mouseLocation
        let island = panel.currentIslandFrame(nw: notchW, nh: notchH)
        // Island-local, y-down, like `IslandTabLayout`.
        let y = island.maxY - (mouse.y - panel.frame.minY)
        if state.tabDrag == nil {
            guard hypot(mouse.x - press.at.x, mouse.y - press.at.y) > IslandGrab.threshold else { return }
            // The press that would have opened the button's view is spent,
            // and the tab stays up for as long as the hand is on it.
            pendingIslandClick = false
            state.tabPickerOpen = false
            hoverTimer?.cancel()
            fsm.cancelTimers()
        }
        let next = IslandTabLayout.Drag(from: press.slot,
                                        y: IslandTabLayout.dragY(y, run: run),
                                        to: IslandTabLayout.dropIndex(y: y, run: run))
        if state.tabDrag != next { state.tabDrag = next }
    }

    /// The release of such a press. True when it had become a drag, which the
    /// drop ends; a press that went nowhere is the click it always was, left
    /// to the caller.
    @discardableResult
    private func finishTabDrag() -> Bool {
        guard tabPress != nil else { return false }
        tabPress = nil
        guard let drag = state.tabDrag else { return false }
        state.tabDrag = nil
        state.moveTabSlot(from: drag.from, to: drag.to)
        return true
    }

    /// Whatever the hand was doing to the tab is over: the island changed
    /// mode, was lifted, or the column changed under it.
    private func cancelTabDrag() {
        tabPress = nil
        if state.tabDrag != nil { state.tabDrag = nil }
    }

    // MARK: - Carrying the island
    //
    // Press the middle of an open card's header — the notch, on a MacBook — or
    // anywhere on the resting island, or a docked tab's handle, and move: the
    // island folds into its resting bar under the hand and goes with it, across
    // displays and all. Zones light up where it can land exactly; anywhere else
    // it stays where it is let go. See `IslandGrab` for the rules on their own.

    /// Whether a press at `local` — panel coordinates, AppKit y-up — can pick
    /// the island up.
    private func canGrab(at local: CGPoint) -> Bool {
        guard state.isEnabled, fsm.state != .coucou, !inAttachDrag, !mitosis.isGoingHome else { return false }
        guard let panel = window as? IslandPanel else { return false }
        let island = panel.currentIslandFrame(nw: notchW, nh: notchH)
        // Island-local, y-down, like `IslandGrab`.
        let p = CGPoint(x: local.x - island.minX, y: island.maxY - local.y)
        switch state.mode {
        case .expanded:
            // A half-written reply is never folded out from under its writer,
            // and a screen or the drop is not a card with a header to hold.
            guard fsm.isHeldOpen?() != true, !state.view.isScreen,
                  ![.greeting, .upload, .uploading, .choose].contains(state.view) else { return false }
            return IslandGrab.headerZone(islandWidth: island.width, notchWidth: notchW).contains(p)
        case .compact, .hidden:
            if CGRect(origin: .zero, size: island.size).insetBy(dx: -Self.enterMargin, dy: -Self.enterMargin)
                .contains(p) { return true }
            return state.islandPlacement.form == .tab
                && IslandGrab.handleZone(tab: island.size).contains(p)
        }
    }

    /// A press the island can be carried by.
    private func pressed(at p: NSPoint) {
        grab.press(at: p)
        guard let panel = window else { return }
        let island = islandScreenFrame() ?? panel.frame
        twin.ready(over: panel, island: island)
        dropZones.ready(island: island.size)
    }

    /// The press went far enough: the island comes off the screen's edge and
    /// into the hand.
    private func lift() {
        guard let panel = window as? IslandPanel else { return }
        twin.take(over: panel, island: islandScreenFrame() ?? panel.frame,
                  delay: state.mode == .expanded ? IslandMotion.contentFadeOut + 0.06 : 0)
        // The press that would have opened the island on mouse-up is spent:
        // it turned into this instead.
        pendingIslandClick = false
        attachDragStart = nil
        state.tabPickerOpen = false
        cancelTabDrag()
        hoverTimer?.cancel()
        botHoverTimer?.cancel()
        botHovering = false
        state.holdingUntil = nil
        carriedFrom = currentScreenKey
        state.islandCarried = true
        displayChip.hide()
        mitosis.lifted(from: carriedFrom)

        let mouse = simulatedMouse ?? NSEvent.mouseLocation
        carryPoint = CGPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY)
        let underHand = CGPoint(x: carryPoint.x, y: panel.frame.height - carryPoint.y)
        // A card shrinks into the bar under the hand. A resting island is
        // carried by wherever it was held, so it does not jump.
        let resting = panel.currentIslandFrame(nw: notchW, nh: notchH)
        restedAt = resting.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
        let wasTab = state.islandPlacement.form == .tab && state.mode != .expanded
        let centre = state.mode == .expanded || wasTab
            ? underHand
            : CGPoint(x: resting.midX, y: panel.frame.height - resting.midY)
        let wasHidden = state.mode == .hidden

        // The panel is moved so the island sits in the middle of it, looking
        // exactly where it was. Held where the resting spot put it, a tab
        // docked on the left had the panel's own left edge 20 pt from the
        // hand, and the bar it turned into hung half outside the window for
        // the whole carry: cut off down one side. The top and bottom spots cut
        // the tab it stands up as over a side strip the same way.
        let mid = CGPoint(x: panel.frame.width / 2, y: panel.frame.height / 2)
        let shift = CGPoint(x: mid.x - centre.x, y: mid.y - centre.y)
        if abs(shift.x) > 0.5 || abs(shift.y) > 0.5 {
            var still = state.islandPlacement
            still.carriedCentre = CGPoint(x: resting.midX + shift.x,
                                          y: panel.frame.height - resting.midY + shift.y)
            still.carriedForm = wasTab ? .tab : nil
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { state.islandPlacement = still }
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.setFrameOrigin(NSPoint(x: panel.frame.minX - shift.x, y: panel.frame.minY + shift.y))
            twin.layout()
            twinFollows()
            carryPoint = CGPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY)
        }

        withAnimation(IslandMotion.carryMorph) {
            var p = state.islandPlacement
            p.carriedCentre = mid
            // A tab stays one: it is still over the strip it was docked on.
            p.carriedForm = wasTab ? .tab : nil
            state.islandPlacement = p
            if state.mode == .expanded {
                collapse()
            } else if state.mode == .hidden {
                fsm.reveal()
            }
        }
        // Whatever the machine thought the pointer was doing, it is now
        // carrying the island: no hover opens it, and no timer folds it away
        // until it has been put down.
        wasHovering = false
        wasInIsland = false
        fsm.mouseLeft()
        fsm.cancelTimers()

        aim(mouse)
        withAnimation(IslandMotion.carryMorph) { loosen() }
        // Out of hiding, the reveal has peeked already — or stayed quiet, as
        // `silentNextReveal` asked, and spent the flag doing it.
        if !wasHidden && !silentNextReveal { SoundEngine.shared.play("peek") }
        NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.happy)
    }

    /// Every frame of a carry: the panel follows the pointer, and the zone
    /// under it lights up.
    private func carry(_ mouse: NSPoint) {
        guard let panel = window as? IslandPanel else { return }
        // Escape gives up on it, as it does on any drag. Asked rather than
        // listened for: the app being dragged over has the keyboard.
        if simulatedMouse == nil, CGEventSource.keyState(.combinedSessionState, key: 53) {
            grab.cancel()
            appendAppLog("island.log", "carry given up")
            goHome()
            tour?.returned()
            return
        }
        panel.setFrameOrigin(NSPoint(x: mouse.x - carryPoint.x, y: mouse.y - carryPoint.y))
        twinFollows()
        aim(mouse)
        loosen()

        // Over a display that cannot take it, a copy is a little see-through.
        let alpha: CGFloat = mitosis.isStray ? 0.7 : 1
        if abs(twinAlpha - alpha) > 0.01 {
            twinAlpha += (alpha - twinAlpha) * 0.25
        }

        // Mochi's eyes, which pollFrame would have kept current. Only on a
        // real change: each write redraws the island.
        if let c = state.islandPlacement.carriedCentre, let screen = panel.screen {
            let x = panel.frame.minX + c.x - screen.frame.minX
            let y = screen.frame.maxY - (panel.frame.maxY - c.y)
            if abs(x - state.islandScreenMinX) > 1 { state.islandScreenMinX = x }
            if abs(y - state.islandScreenMinY) > 1 { state.islandScreenMinY = y }
        }
    }

    /// How see-through the carried island is, on the windows that draw it.
    private var twinAlpha: CGFloat {
        get { twin.isDrawing ? twin.alpha : window?.alphaValue ?? 1 }
        set { if twin.isDrawing { twin.alpha = newValue } else { window?.alphaValue = newValue } }
    }

    private func twinFollows() {
        guard let panel = window else { return }
        twin.follow(panel.frame, island: islandScreenFrame() ?? panel.frame)
    }

    /// What is under the pointer: the zones of a display the island can be put
    /// down on, and what ⌥ does there.
    private func aim(_ mouse: NSPoint) {
        guard let screen = screenUnder(mouse) else { return }
        let option = simulatedMouse != nil ? simulatedOption : NSEvent.modifierFlags.contains(.option)
        if mitosis.carrying(over: screen, option: option) {
            showZones(on: screen, mouse: mouse)
        } else {
            dropZones.hide()
            carry(as: nil)
        }
    }

    /// Where the island was, on the screen, when it was picked up.
    private var restedAt: CGRect = .zero

    /// Lets go of the bezel by as much as the island has left it. Once it is
    /// off, it is off until it is put down: brushing past the edge again does
    /// not grow the ears back.
    private func loosen() {
        var p = state.islandPlacement
        guard p.isCarried, p.gap < IslandPlacement.loose, let now = islandScreenFrame() else { return }
        let off: CGFloat
        switch p.bezel {
        case .top?:    off = restedAt.maxY - now.maxY
        case .bottom?: off = now.minY - restedAt.minY
        case .left?:   off = now.minX - restedAt.minX
        case .right?:  off = restedAt.maxX - now.maxX
        case nil:      off = IslandPlacement.loose
        }
        let gap = min(IslandPlacement.loose, abs(off))
        guard gap > p.gap else { return }
        p.gap = gap
        state.islandPlacement = p
    }

    /// The carried island as it is drawn: a tab in the hand is its body alone,
    /// without the room its shoulders take once it is docked.
    private func carriedBody() -> CGRect? {
        let tab = state.islandPlacement.isCarried && state.islandPlacement.form == .tab && state.mode == .compact
        return islandScreenFrame()?.insetBy(dx: 0, dy: tab ? IslandTabLayout.earRadius : 0)
    }

    /// The screen the pointer is on, top row included — where the notch is.
    private func screenUnder(_ mouse: NSPoint) -> NSScreen? {
        NSScreen.screens.first { IslandDisplays.pointer(mouse, isOn: $0.frame) }
    }

    /// Lights up the zones on `screen`, and stands the carried island up as a
    /// tab while it is over a side.
    private func showZones(on screen: NSScreen, mouse: NSPoint) {
        let (size, work) = Self.layout(of: screen)
        let metrics = Self.metrics(for: Self.screenGeometry(for: screen))
        let zones = IslandAnchor.zones(screen: size, work: work, metrics: metrics, rules: .mac)
        let pointer = CGPoint(x: mouse.x - screen.frame.minX, y: screen.frame.maxY - mouse.y)
        let hot = IslandAnchor.zone(at: pointer, in: zones)

        var side: IslandAnchor.Side? = nil
        if case .dock(let s)? = hot?.kind { side = s }
        // Already a tab, it stays one until the pointer is clearly off the
        // strip: on its very edge a hand that shook a point either way set
        // the bar and the tab morphing into each other over and over.
        if side == nil, state.islandPlacement.carriedForm == .tab {
            for zone in zones {
                if case .dock(let s) = zone.kind, zone.rect.insetBy(dx: -24, dy: -24).contains(pointer) { side = s }
            }
        }
        carry(as: side == nil ? nil : .tab, on: side.map { $0 == .left ? .left : .right })

        guard let island = islandScreenFrame() else { return }
        let came = dropZones.show(
            on: screen, zones: zones, hot: hot, pointer: pointer, metrics: metrics, work: work,
            island: CGRect(x: island.minX - screen.frame.minX, y: screen.frame.maxY - island.maxY,
                           width: island.width, height: island.height))
        if came { mitosis.raise() }
    }

    /// Stands the carried island up as the tab it would be on `bezel`, or lays
    /// it back down.
    private func carry(as form: IslandAnchor.Form?, on bezel: IslandAnchor.Bezel? = nil) {
        var p = state.islandPlacement
        let turns = p.carriedForm != form, moves = bezel != nil && bezel != p.bezel
        guard turns || moves else { return }
        p.carriedForm = form
        if moves {
            p.carriedBezel = bezel
            p.gap = IslandPlacement.loose
        }
        // Stood up it is held by its middle, as a tab is when it is picked up.
        // Held where the bar was, a hand's breadth from its end, the tab stood
        // off to one side of the pointer, and against the edge of the screen it
        // was past it: on the next display, or nowhere.
        if turns, form == .tab, let panel = window {
            p.carriedCentre = CGPoint(x: carryPoint.x, y: panel.frame.height - carryPoint.y)
        }
        IslandMotion.commit(Transaction(animation: turns ? IslandMotion.carryMorph : nil), to: state) {
            state.islandPlacement = p
        }
        if turns { twinFollows() }
    }

    /// Let go: works out where it landed, keeps it for that display, and puts
    /// it there.
    private func drop() {
        guard let panel = window as? IslandPanel else { return }
        let mouse = simulatedMouse ?? NSEvent.mouseLocation
        guard let screen = screenUnder(mouse) ?? panel.screen ?? NSScreen.main,
              let key = IslandDisplays.key(for: screen) else {
            dropZones.hide()
            mitosis.ended()
            twin.close()
            panel.alphaValue = 1
            state.islandCarried = false
            reposition()
            return
        }
        let release = mitosis.release(over: screen)
        guard release != .goHome else {
            goHome()
            return
        }
        dropZones.land()
        twinAlpha = 1
        let f = screen.frame
        let geometry = Self.screenGeometry(for: screen)
        let (size, work) = Self.layout(of: screen)
        let carried = state.islandPlacement.carriedCentre
            ?? CGPoint(x: panel.frame.width / 2, y: panel.frame.height / 2)
        // Where the carried island's centre is on the screen right now.
        let now = CGPoint(x: panel.frame.minX + carried.x, y: panel.frame.maxY - carried.y)
        let position = IslandAnchor.dropPosition(
            pointer: CGPoint(x: mouse.x - f.minX, y: f.maxY - mouse.y),
            centre: CGPoint(x: now.x - f.minX, y: f.maxY - now.y),
            screen: size, work: work, metrics: Self.metrics(for: geometry), rules: .mac)

        // Written without the notification: placing it is this, right here.
        // The observer would place it on `window.screen`, which mid-carry can
        // be the display it came from.
        state.islandPositions[key] = position
        land(on: screen, position: position, from: now)

        // Dropped on a display outside the choice: the drop wins. A copy adds
        // its display to the ones that had an island already.
        let keys = IslandDisplays.attached().map(\.key)
        state.chooseDisplays(release == .duplicate
            ? IslandDisplays.duplicating(
                onto: key, origin: carriedFrom, mode: state.islandDisplayMode,
                selection: state.displaySelection, keys: keys)
            : IslandDisplays.afterDrop(
                mode: state.islandDisplayMode, selection: state.displaySelection,
                keys: keys, origin: carriedFrom, target: key))
        carriedFrom = nil
        mitosis.ended()
        if release == .duplicate {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
                MainActor.assumeIsolated { self?.kick() }
            }
        }
        // Once it has settled, which displays it is on — one click each.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.tour == nil, !self.grab.isActive, self.state.isEnabled, self.state.mode != .expanded,
                      let screen = IslandDisplays.attached().first(where: { $0.key == key })?.screen else { return }
                self.displayChip.show(on: screen)
            }
        }

        hoverGate.afterDrop()
        SoundEngine.shared.play("approve")
        appendAppLog("island.log", "\(release == .duplicate ? "duplicated" : "dropped") on \(key) at \(position)")
        tour?.dropped(on: key, at: position, byHand: simulatedMouse == nil, copied: release == .duplicate)
    }

    /// Let go where a copy cannot land, or given up on: the island flies back
    /// to where it was picked up. The live one is moved there out of sight and
    /// takes over from the flight as it arrives.
    private func goHome() {
        guard let panel = window as? IslandPanel else { return }
        dropZones.hide()
        guard let from = carriedBody(),
              let home = IslandDisplays.attached().first(where: { $0.key == carriedFrom })?.screen else {
            putBack()
            return
        }
        carriedFrom = nil
        panel.ignoresMouseEvents = true
        let settle: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            var p = self.state.islandPlacement
            p.putDown()
            self.publish(p)
            self.state.islandCarried = false
            self.move(to: home)
        }
        let arrived: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            panel.alphaValue = 1
            self.twin.close()
            AppDelegate.shared?.refreshIslands()
            self.hoverGate.afterDrop()
            if !self.fsm.alwaysVisible { self.fsm.mouseLeft() }
            self.kick()
            self.deliverPending()
        }
        guard !mitosis.reduceMotion else {
            settle()
            mitosis.goHome(from: from, to: home, then: arrived)
            return
        }
        mitosis.goHome(from: from, to: home, then: arrived)
        // A turn later, so the flight is drawn before what it replaces is gone.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.mitosis.isGoingHome else { return }
                panel.alphaValue = 0
                self.twin.close()
                settle()
            }
        }
    }

    /// A card that arrived mid-carry waited for the island to be put down.
    private func deliverPending() {
        guard !isTouring, let view = pendingNotifyView else { return }
        pendingNotifyView = nil
        if view == .approval {
            // Answered in the terminal, or timed out, while its card waited.
            guard state.pendingApproval != nil else { return }
            state.isPinned = true
        }
        notify(view)
    }

    /// The jolt of the neck snapping, or of the two becoming one: wider, then
    /// taller, then still.
    private func kick() {
        guard !mitosis.reduceMotion, let panel = window as? IslandPanel,
              let view = panel.contentView, let layer = view.layer else { return }
        let island = panel.currentIslandFrame(nw: notchW, nh: notchH)
        // Around the island, which is only ever a corner of the panel.
        let dx = island.midX - layer.bounds.width * layer.anchorPoint.x
        let dy = island.midY - layer.bounds.height * layer.anchorPoint.y
        func about(_ sx: CGFloat, _ sy: CGFloat) -> NSValue {
            let t = CATransform3DMakeTranslation(dx, dy, 0)
            return NSValue(caTransform3D: CATransform3DTranslate(CATransform3DScale(t, sx, sy, 1), -dx, -dy, 0))
        }
        let a = CAKeyframeAnimation(keyPath: "transform")
        a.values = [about(1, 1), about(1.07, 0.92), about(0.95, 1.08), about(1.02, 0.98), about(1, 1)]
        a.keyTimes = [0, 0.3, 0.44, 0.66, 1]
        a.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 4)
        a.duration = 0.6
        layer.add(a, forKey: "kick")
        for l in twin.layers { l.add(a, forKey: "kick") }
    }

    /// Puts a carried island down at `position` on `screen`, gliding it from
    /// `from` — where it is on the screen, AppKit coordinates — into its spot.
    ///
    /// The panel jumps to where it belongs while the island is drawn exactly
    /// where it already was inside it; the next turn lets go of that, and the
    /// island springs into the zone it was dropped on.
    private func land(on screen: NSScreen, position: String, from now: CGPoint) {
        guard let panel = window as? IslandPanel else { return }
        let geometry = measure(screen)
        let frame = Self.panelFrame(on: screen, position: position, geometry: geometry)
        var placement = Self.placement(on: screen, position: position,
                                       geometry: geometry, panelFrame: frame)
        placement.carriedCentre = CGPoint(x: now.x - frame.minX, y: frame.maxY - now.y)
        let held = state.islandPlacement
        placement.carriedForm = held.carriedForm
        // Its ears and shoulders grow as it closes on the edge. Hardly lifted
        // off the one it goes back to, it still has most of them.
        placement.gap = placement.bezel == held.bezel ? held.gap : IslandPlacement.loose
        if placement.bezel == nil { placement.carriedBezel = held.bezel }
        publish(placement, geometry: geometry)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.setFrame(frame, display: true)
        twin.layout()
        twinFollows()
        // Once it has settled where it landed.
        twin.handBack(after: 0.5)
        currentScreenID = IslandDisplays.runtimeID(for: screen)
        currentScreenKey = IslandDisplays.key(for: screen)
        if panel.isVisible { panel.orderFrontRegardless() }

        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Committed: the pointer may be on the next display already,
                // and the island hop after it in this very turn.
                IslandMotion.animate(IslandMotion.carryMorph, committing: self.state) {
                    var p = self.state.islandPlacement
                    p.putDown()
                    self.state.islandPlacement = p
                }
                self.state.islandCarried = false
                // Nothing touched the hide countdown while it was carried.
                if !self.fsm.alwaysVisible { self.fsm.mouseLeft() }
                self.deliverPending()
            }
        }
    }

    /// Carries the island along `spec` — "x,y;x,y;…" in global AppKit points —
    /// and lets go at the last point, from `NOTCHY_SIMULATE_DRAG`. "x,y,a" has
    /// ⌥ held at that point.
    ///
    /// Nothing on a build machine can move the mouse, and the zones, the tab a
    /// side turns the island into and the landing are only there mid-carry. Each
    /// point is held 0.8 s, the last 4 s, so a screenshot can catch it.
    func simulateCarry(_ spec: String) {
        let steps: [(at: NSPoint, option: Bool)] = spec.split(separator: ";").compactMap { step in
            let parts = step.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let xy = parts.prefix(2).compactMap(Double.init)
            return xy.count == 2 ? (NSPoint(x: xy[0], y: xy[1]), parts.last == "a") : nil
        }
        guard let first = steps.first?.at else { return }
        simulatedMouse = first
        simulatedOption = steps[0].option
        pressed(at: first)
        guard grab.move(to: NSPoint(x: first.x + IslandGrab.threshold + 1, y: first.y)) == .lift else { return }
        lift()
        for (i, step) in steps.dropFirst().enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8 * Double(i + 1)) { [weak self] in
                MainActor.assumeIsolated {
                    self?.simulatedMouse = step.at
                    self?.simulatedOption = step.option
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8 * Double(steps.count - 1) + 4) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.grab.release() == .drop else { return }
                self.drop()
                self.simulatedMouse = nil
            }
        }
    }

    /// A carry that cannot finish — the island switched off under it: it goes
    /// back where it was. A display change does not end one (`move(to:)`).
    private func abandonCarry() {
        displayChip.hide()
        guard grab.isCarrying || mitosis.isGoingHome else { return }
        grab.cancel()
        putBack()
    }

    private func putBack() {
        mitosis.ended()
        twin.close()
        window?.alphaValue = 1
        dropZones.hide()
        var p = state.islandPlacement
        p.putDown()
        publish(p)
        state.islandCarried = false
        carriedFrom = nil
        reposition()
    }

    /// Displays came, went or moved.
    func displaysChanged() {
        mitosis.displaysChanged()
        tour?.displaysChanged()
    }

    // MARK: - The walkthrough
    //
    // `DragTour` carries the island by the calls a hand makes, with
    // `simulatedMouse` for the pointer. A real press is answered only between
    // one demonstration and the next.

    var tourMayStart: Bool { mayStart(held: fsm.isHeldOpen?() == true) }

    private func mayStart(held: Bool) -> Bool {
        state.isEnabled && fsm.state != .coucou && !held && !state.viewHoldsIslandOpen
            && !grab.isActive && !mitosis.isGoingHome && !inAttachDrag
    }

    /// Somebody is in the middle of something on the card that is up.
    private var isInUse: Bool {
        let writing = ComposeRules.holdsCard(composing: state.isComposing,
                                             hasDraft: state.composeHasDraft,
                                             replyFocused: state.isReplying)
        // Recording belongs in this list for the picker's reason exactly:
        // the mic is a click, not a focus, so nothing else is holding the
        // card while someone talks into it.
        return writing || state.viewHoldsIslandOpen
            || state.isPickingFile || !state.replyAttachments.isEmpty
            || VoiceRecorder.shared.isRecording
            // Listening to a voice message, for the same reason: a click,
            // not a focus, and the card folding would cut it off.
            || AttachmentPlayer.shared.isPlaying
            // A message on its way, and the moment it is seen to have gone
            // or not: the field gives the cursor up while it sends.
            || SendGlow.shared.holdsCard
            // An alarm, for the minute it rings: its Stop has to be there
            // for whoever comes to press it.
            || (state.showsTimer && FocusTimer.shared.alarm?.fresh == true)
            // Files on their way to it, in the user's hand.
            || (fileFetch.dragging && Self.replyIsCatching)
    }

    /// What the island is doing, for a card that waits its turn (`NewYear`).
    var newYearIsland: NewYearRules.Island {
        let open = state.mode == .expanded
        // A Jarvis card that stays until he closes it can be up all evening,
        // and `JarvisStore` puts it back once this one has gone.
        var rests = false
        #if !APPSTORE
        rests = open && state.view == .jarvis && JarvisStore.shared.rests
        #endif
        return .init(
            held: !mayStart(held: rests ? isInUse : fsm.isHeldOpen?() == true) || isTouring || state.islandCarried || state.isWriting || state.chatHoldsIsland
                || window?.isVisible != true
                || open && [.upload, .uploading, .choose].contains(state.view),
            asks: state.pendingApproval != nil || state.pendingQuestion != nil || FocusTimer.shared.isRinging
                || open && [.approval, .question].contains(state.view),
            card: open && !(rests && !fsm.pointerInside) || pendingNotifyView != nil,
            news: open && state.view == .news || pendingNotifyView == .news)
    }

    /// Where the island's window is on its display, from the top left.
    var newYearStage: NewYear.Stage? {
        guard let window, let screen = NSScreen.screens.first(where: { isOn($0) }) ?? window.screen else { return nil }
        return Self.newYearStage(on: screen, window: window.frame, placement: state.islandPlacement)
    }

    /// The same for a display it is not on, as if it were.
    static func newYearStage(on screen: NSScreen) -> NewYear.Stage {
        let geometry = screenGeometry(for: screen)
        let position = AppState.shared.position(for: IslandDisplays.key(for: screen))
        let frame = panelFrame(on: screen, position: position, geometry: geometry)
        return newYearStage(on: screen, window: frame,
                            placement: placement(on: screen, position: position, geometry: geometry, panelFrame: frame))
    }

    private static func newYearStage(on screen: NSScreen, window w: NSRect, placement: IslandPlacement) -> NewYear.Stage {
        let f = screen.frame
        return .init(screen: f, window: CGRect(x: w.minX - f.minX, y: f.maxY - w.maxY, width: w.width, height: w.height),
                     placement: placement)
    }

    /// What `notify` held back for it. A moment later, so that the card is seen
    /// to close first and an island the pointer is not with is where it is.
    func deliverAfterNewYear() {
        guard pendingNotifyView != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.deliverPending() }
    }

    /// Resting where it belongs, with nothing under way.
    var tourIsStill: Bool {
        !grab.isActive && !mitosis.isGoingHome && !state.islandCarried && state.mode == .compact
    }
    var tourIsFlying: Bool { mitosis.isGoingHome }
    var tourIsCarrying: Bool { grab.isCarrying }
    /// It is in the walkthrough's hand rather than the user's.
    var tourSimulates: Bool { grab.isCarrying && simulatedMouse != nil }
    var tourBody: CGRect? { carriedBody() }
    var tourIsTab: Bool { state.islandPlacement.form == .tab }
    func tourPress(at p: NSPoint) {
        simulatedMouse = p
        simulatedOption = false
        pressed(at: p)
    }

    func tourMove(to p: NSPoint) {
        guard simulatedMouse != nil else { return }
        simulatedMouse = p
        if grab.isCarrying {
            carry(p)
        } else if grab.move(to: p) == .lift {
            lift()
        }
    }

    /// ⌥, held or not, in the walkthrough's other hand.
    func tourOption(_ held: Bool) { simulatedOption = held }

    func tourRelease() {
        if grab.release() == .drop { drop() }
        simulatedMouse = nil
    }

    func tourEscape() {
        let carried = grab.isCarrying
        grab.cancel()
        if carried { goHome() }
        simulatedMouse = nil
    }

    /// Flies the island to `position` on the display with this key, from
    /// wherever it is, in the walkthrough's hand or at rest.
    func tourPlace(on key: String, at position: String) {
        let carried = grab.isCarrying
        let there = currentScreenKey == key && state.position(for: key) == position
        grab.cancel()
        simulatedMouse = nil
        if state.islandPositions[key] != position { state.islandPositions[key] = position }
        guard carried || !there else { return }
        if !carried { mitosis.lifted(from: key) }
        carriedFrom = key
        goHome()
    }

    /// Two of them, and the next step is for one: they become one again on the
    /// display with this key, as a copy that lands nowhere does.
    func tourJoin(on key: String) {
        guard let home = IslandDisplays.attached().first(where: { $0.key == key })?.screen else { return }
        let carried = grab.isCarrying
        grab.cancel()
        simulatedMouse = nil
        let apart = carried || currentScreenKey != key
        if apart {
            if !carried { mitosis.lifted(from: key) }
            // Before the choice of displays, which would take away the one
            // standing at home.
            mitosis.meet(on: home)
        }
        state.chooseDisplays((.cursor, state.displaySelection))
        guard apart else { return }
        carriedFrom = key
        goHome()
    }

    /// Whatever it had in the air is put down, at once.
    func tourLetGo() {
        guard simulatedMouse != nil else { return }
        simulatedMouse = nil
        if grab.isCarrying || mitosis.isGoingHome { abandonCarry() } else { grab.cancel() }
    }

    /// The displays and places are the user's own again, with the words still
    /// up: the island is let be under the hand that just put it down.
    func tourGaveBack() {
        hoverGate.afterDrop()
        if !fsm.alwaysVisible { fsm.mouseLeft() }
    }

    /// `answered`: the user finished it or skipped it, rather than it being
    /// given up on.
    func tourEnded(answered: Bool) {
        tour = nil
        guard state.isEnabled else { return }
        if !grab.isActive, !mitosis.isGoingHome, state.mode != .expanded { reposition() }
        AppDelegate.shared?.refreshIslands()
        tourGaveBack()
        deliverPending()
        if answered { NewYear.shared.tourOver() }
    }

    /// A real press on the island during the walkthrough. True while something
    /// is being shown on it: the press is spent, and the step goes on.
    private func tourTakes(_ window: NSWindow?) -> Bool {
        guard isTouring, let tour, let window, window === self.window || window === tour.hand else { return false }
        guard tour.takes else { return true }
        tour.handTook()
        return false
    }

    /// What is left of `pollFrame` during the walkthrough: the island stays a
    /// resting bar or tab that a press can pick up, whatever the pointer or a
    /// timer would have made of it.
    private func pollTouring(_ panel: IslandPanel, mouse: NSPoint) {
        if state.mode == .hidden, fsm.state == .petit { fsm.hiddenExternally() }
        fsm.cancelTimers()
        if state.mode == .hidden {
            silentNextReveal = true
            fsm.reveal()
            silentNextReveal = false
        } else if state.mode == .expanded {
            collapse()
        }
        wasHovering = false
        wasInIsland = false

        let island = panel.currentIslandFrame(nw: notchW, nh: notchH)
        let local = CGPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY)
        var reach = island.insetBy(dx: -Self.enterMargin, dy: -Self.enterMargin)
        if state.islandPlacement.form == .tab {
            let handle = IslandGrab.handleZone(tab: island.size)
            reach = reach.union(CGRect(x: island.minX + handle.minX, y: island.maxY - handle.maxY,
                                       width: handle.width, height: handle.height))
        }
        let accepts = reach.contains(local) || (grab.isActive && simulatedMouse == nil) || tabPress != nil
        if panel.ignoresMouseEvents == accepts { panel.ignoresMouseEvents = !accepts }

        // Mochi watches the pointer that is on its way to him.
        guard let screen = panel.screen else { return }
        let looked = tour?.lookedAt ?? mouse
        let eye = CGPoint(x: looked.x - screen.frame.minX, y: screen.frame.maxY - looked.y)
        if abs(eye.x - state.mousePosition.x) > 1 || abs(eye.y - state.mousePosition.y) > 1 { state.mousePosition = eye }
        let x = panel.frame.minX + island.minX - screen.frame.minX
        let y = screen.frame.maxY - (panel.frame.minY + island.maxY)
        if abs(x - state.islandScreenMinX) > 1 { state.islandScreenMinX = x }
        if abs(y - state.islandScreenMinY) > 1 { state.islandScreenMinY = y }
    }

    private func setupPanel(screen: NSScreen) {
        guard let panel = window as? IslandPanel else { return }
        mitosis.hand = { [weak self] in self?.carriedBody() ?? .zero }
        mitosis.kick = { [weak self] in self?.kick() }
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.ignoresMouseEvents = true

        let contentSize = panel.contentRect(forFrameRect: panel.frame).size

        // Apple-recommended pattern: put NSHostingView and drag destination as siblings
        // inside a common superview, rather than embedding one inside the other.
        let container = NSView(frame: NSRect(origin: .zero, size: contentSize))
        container.autoresizingMask = [.width, .height]
        container.wantsLayer = true

        let hosting = NSHostingView(rootView: Localizing { IslandRootView().environmentObject(AppState.shared) })
        hosting.frame = NSRect(origin: .zero, size: contentSize)
        hosting.autoresizingMask = [.width, .height]

        // FileDropNSView sits below the hosting view (hitTest returns nil → no mouse interference).
        // AppKit routes NSDraggingDestination events to registered views independently of hitTest.
        let dropView = FileDropNSView(frame: NSRect(origin: .zero, size: contentSize))
        // Only over the island itself, never the panel's empty acres.
        dropView.dropRegion = { [weak panel] in
            guard let panel else { return .zero }
            return panel.currentIslandFrame(nw: panel.notchWidth, nh: panel.notchHeight)
                .insetBy(dx: -24, dy: -24)
        }
        self.dropView = dropView
        dropView.autoresizingMask = [.width, .height]
        dropView.onDragEntered = { [weak self] loc in
            Task { @MainActor in
                // A reply box that can take the file catches it instead: no bin
                // morph, no view switch, because the card the user is writing in
                // must stay exactly where it is.
                guard !Self.replyIsCatching else {
                    AppState.shared.replyDragOver = true
                    return
                }
                let iLoc = self?.windowToIsland(loc) ?? CGPoint(x: 320, y: 88)
                AppState.shared.fileDragOver = true
                // enterZone sets isActive=true BEFORE hookExpand triggers re-render,
                // so IslandContainer sees isActive=true when state.view becomes .upload.
                UploadSequenceEngine.shared.enterZone(x: iLoc.x, y: iLoc.y)
                NotificationCenter.default.post(name: .hookExpand, object: IslandView.upload)
                NotificationCenter.default.post(name: .botMorphTo, object: CGFloat(1))
            }
        }
        dropView.onDragUpdated = { [weak self] loc in
            Task { @MainActor in
                guard !AppState.shared.replyDragOver else { return }
                let iLoc = self?.windowToIsland(loc) ?? CGPoint(x: 320, y: 88)
                UploadSequenceEngine.shared.updateCursor(x: iLoc.x, y: iLoc.y)
            }
        }
        dropView.onDragExited = {
            Task { @MainActor in
                guard !AppState.shared.replyDragOver else {
                    AppState.shared.replyDragOver = false
                    return
                }
                AppState.shared.fileDragOver = false
                // Do NOT collapse — drag session still active; island stays open.
                NotificationCenter.default.post(name: .botMorphTo, object: CGFloat(0))
                UploadSequenceEngine.shared.exitZone()
            }
        }
        dropView.onFilesDropped = { urls in
            Task { @MainActor in
                if AppState.shared.replyDragOver || Self.replyIsCatching {
                    AppState.shared.replyDragOver = false
                    ReplyAttachmentStore.attach(urls: urls, state: AppState.shared)
                    return
                }
                await FileDropHandler.handle(urls: urls, state: AppState.shared)
            }
        }

        container.addSubview(hosting)    // z-bottom: SwiftUI + mouse events
        container.addSubview(dropView)   // z-top: drag only (hitTest→nil, transparent to mouse)
        panel.contentView = container

        startPolling()
        startKeyMonitor()
        wireFSM()

        modeSubscription = state.$mode
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newMode in
                guard let self else { return }
                #if !APPSTORE
                // The view sink alone never fires on a collapse and re-expand that stays
                // on the same view.
                if newMode != .expanded {
                    WebChatController.shared.deactivate()
                } else if self.state.view == .webchat {
                    self.islandPanel.makeKey()
                }
                #endif
            }

        // The chat is opened by clicking the chat tab, so taking the keyboard
        // when it appears is answering a request. Nothing else may.
        //
        // This used to fire for every view with a text field, which included the
        // message card — and that card appears because somebody else sent you
        // something. The island took the keyboard mid-sentence, and the next
        // keystrokes went to a panel instead of to whatever was being typed in.
        // That is the freeze: not the Mac stalling, the keys going elsewhere.
        viewSubscription = state.$view
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newView in
                guard let self else { return }
                #if !APPSTORE
                if newView != .webchat { WebChatController.shared.deactivate() }
                // With the website on screen a dropped file means "attach it to ChatGPT".
                // Coucou's drop view sits in front of everything, so it has to stand down
                // for the page to ever see the file.
                self.dropView?.setDropEnabled(newView != .webchat)
                // A new message is opened by picking somebody on the ring: a
                // request, like the chat tab, and not something that arrived.
                guard newView == .prompt || newView == .webchat || newView == .compose
                        || newView == .direct else { return }
                #else
                guard newView == .prompt || newView == .compose || newView == .direct else { return }
                #endif
                self.islandPanel.makeKey()
            }

        // An alarm was answered, or has rung for its minute: its card stops
        // being held, and whatever waited behind it comes up. A moment later,
        // so a card closed by its X is seen to close first.
        alarmSubscription = FocusTimer.shared.$alarm
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] alarm in
                guard let self, alarm?.fresh != true else { return }
                if self.state.showsTimer, self.fsm.state == .home, !self.fsm.pointerInside { self.fsm.mouseLeft() }
                guard self.pendingNotifyView != nil else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.deliverPending() }
            }

        // Clicking into the reply field is a request, and the panel has to be key
        // before the field can take a keystroke. Posted from the field itself and
        // delivered synchronously, so the window is key by the time SwiftUI makes
        // it first responder.
        NotificationCenter.default.addObserver(
            forName: .islandWantsKeyboard, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.islandPanel.makeKey() }
        }

        // Delivered synchronously like the one above, before the card it was
        // posted from has changed shape under the pointer.
        NotificationCenter.default.addObserver(
            forName: .islandAwaitsPointer, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.waitForPointerAgain() }
        }

        // The close shortcut, registered again whenever Settings changes it.
        // Whether the system took it is handed back for Settings to show.
        closeHotkeySubscription = Publishers.CombineLatest3(
            state.$closeHotkeyEnabled, state.$closeHotkeyFlags, state.$closeHotkeyCode
        )
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled, flags, code in
                guard let self else { return }
                let registered = CloseHotKey.shared.update(enabled: enabled, flags: flags, code: code)
                self.state.closeHotkeyFailed = !registered
            }
    }

    // MARK: - FSM wiring

    /// Why an open island folded, and what it was holding when it did. One line
    /// a fold, read back from `~/Library/Logs/Notchy/island.log` when a card
    /// "closed by itself".
    private func logFold() {
        appendAppLog("island.log",
                     "folded from \(state.view.rawValue): \(fsm.foldedBy) — "
                     + "draft=\(state.composeHasDraft) cursor=\(state.isReplying) "
                     + "waiting=\(hoverGate.awaitingPointer) on it=\(wasInIsland)")
    }

    /// What a fold leaves behind: whether files dragged from now on bring the
    /// card back (`FileFetch`), and no word about a file it could not take.
    /// Asked before the fold takes the words and the person off the card.
    private func noteFold() {
        let unwritten = fsm.foldedBy == IslandStateMachine.pointerLeftWord
            && (state.view == .direct || state.view == .compose)
            && !state.composeHasDraft
            && MessageInbox.shared.replyAcceptsFiles(for: state.view)
        fileFetch.folded(unwritten: unwritten, at: .now)
        ReplyAttachmentStore.forgetLoneNotice(state: state)
    }

    /// Carries the two fold preferences into the machine.
    ///
    /// Called once from `wireFSM` and again from `AppState` whenever either
    /// changes, so Settings lands without a restart. A push rather than the pull
    /// `notify(_:)` uses for auto-close, because turning "always visible" on has
    /// to settle the island that is already on screen rather than wait for the
    /// next card.
    func applyFoldPreferences() {
        fsm.petitToHiddenDelay = state.absenceInterval
        fsm.alwaysVisible = state.alwaysVisible
    }

    private func wireFSM() {
        // How long a notification holds the island open is the user's setting,
        // and nothing used to carry it across: the machine kept its own literal
        // and every Mac held cards for five seconds whatever the field said.
        // `notify(_:)` refreshes this before each card, so a change in Settings
        // applies to the very next one without anything to observe or tear down.
        fsm.notificationHoldDelay = state.autoCloseInterval
        applyFoldPreferences()

        fsm.onTransition = { [weak self] from, to in
            guard let self else { return }
            if from == .home, to != .home { self.logFold(); self.noteFold() }
            switch to {
            case .hidden:
                self.setMode(.hidden)

            case .petit:
                if from == .coucou {
                    // The greeting has played out; this is what starts the
                    // canvas folding, and it goes first so that collapse is
                    // under way before the mode change resizes the window.
                    NotificationCenter.default.post(name: .greetingInterrupt, object: nil)
                } else if from == .hidden {
                    if self.silentNextReveal {
                        self.silentNextReveal = false
                    } else {
                        SoundEngine.shared.play("peek")
                    }
                }
                // setMode BEFORE changing view: onChange(of: state.view) guards on .expanded,
                // so setting view while already compact won't trigger a spurious open animation.
                self.setMode(.compact)
                if from == .coucou { self.state.view = self.defaultView() }
                // A notification that folded away leaves `view` on `.message`,
                // so the next peek showed a card nobody asked for again. Home is
                // where it belongs, and Home is now what holds the last message.
                if from == .home && (self.state.view == .message || self.state.view == .newYear) {
                    self.state.view = .overview
                }
                // Start the 60 s hide timer if the pointer is not on the island.
                //
                // `fsm.pointerInside`, never `wasInIsland`: this runs
                // synchronously inside the transition, and `wasInIsland` is only
                // updated at the end of the poll tick — so during a hover-open it
                // still reads false and this would schedule a collapse under a
                // pointer that never moved.
                if !self.fsm.pointerInside { self.fsm.mouseLeft() }

                // A card that waited for the greeting. It goes out after the
                // canvas has folded — delivered any sooner it would be fighting
                // the collapse animation for the same island.
                if from == .coucou, let pending = self.pendingNotifyView {
                    self.pendingNotifyView = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) { [weak self] in
                        self?.notify(pending)
                    }
                }

            case .home:
                // No leave-collapse here. An island opened with nobody on it
                // folds away on the hold `openedExternally()` armed, which is the
                // whole point of the hold; scheduling the grace as well closed it
                // instantly.
                //
                // An island already open keeps the view it is open on. The FSM
                // can reach `.home` from `.petit` while the panel is expanded —
                // anything that expanded it without going through the machine
                // leaves exactly that — and `defaultView()` there threw away
                // whatever the user had opened the moment the pointer arrived.
                // A request (`openByRequest`) lands on the view it asked for.
                let landing = self.state.mode == .expanded ? self.state.view
                                                           : self.requestedLanding ?? self.landingView()
                self.expand(to: landing)

            case .coucou:
                // In season, the Christmas music starts with the hello — with
                // or without a character to say it. Once per run, and only
                // with its setting on; the player checks both.
                #if !APPSTORE
                ChristmasMusicPlayer.shared.startWithGreeting()
                #endif
                // The greeting is nothing but Mochi saying hello, so with the
                // characters off there is no hello to play. Report it finished
                // instead of expanding onto an empty island: the machine then
                // folds to `.petit` on its own timer, exactly as it would have
                // once the animation ended.
                if self.state.hideCharacters {
                    self.fsm.greetComplete()
                } else {
                    self.expand(to: .greeting)
                }
            }
        }

        // FSM observes greetComplete notification
        NotificationCenter.default.addObserver(
            forName: .greetComplete, object: nil, queue: .main
        ) { [weak self] _ in
            self?.fsm.greetComplete()
        }

        // A reply being typed holds the island open exactly as a pending
        // approval does: both are the user mid-answer, and closing on a timer
        // would throw the answer away.
        // Deliberately not `pendingApproval`: an alert waiting for an answer now
        // folds away with everything else when its hold runs out, and Claude
        // Code falls back to asking in the terminal. A half-written reply is the
        // one thing a timer must never take away mid-word.
        // Staged files and an open file picker hold the card for the same
        // reason a half-written sentence does. The picker is the sharper case:
        // it takes the keyboard, so `isReplying` goes false the instant it
        // opens, and without this the card would fold away behind it.
        // A screen — the site, the ChatGPT page — is held on the same terms: it
        // is somewhere the user went, and the pointer wandering off is not them
        // asking to leave. `viewHoldsIslandOpen` is what both now go through.
        // Writing to somebody is held by the words, not by the cursor, which is
        // in that card from the start: see `ComposeRules.holdsCard`.
        fsm.isHeldOpen = { [weak self] () -> Bool in
            #if !APPSTORE
            // A Jarvis card he pinned, or one still waiting for its answer.
            if AppState.shared.view == .jarvis, JarvisStore.shared.holdsIsland { return true }
            #endif
            return self?.isInUse == true
        }

        // The built-in chat, while something is typed in it or an answer is on
        // its way. Blocks only the pointer-leave timer, never an explicit
        // collapse — which is the whole reason this hook is separate from
        // `isHeldOpen`: Escape and the tabs have to keep working on a card.
        //
        // And a card waiting for the file somebody went to Finder for, on the
        // same terms: its X and Escape still put it away. One that got its file
        // in the grace after the pointer left is asked here too — by then the
        // fold was already counting.
        fsm.holdsHomeOpen = { [weak self] in
            let state = AppState.shared
            return state.chatHoldsIsland || SendGlow.shared.holdsHome || NewYear.shared.holdsCard
                || !state.replyAttachments.isEmpty
                || self?.waitsForFile == true
        }

        // A voice message still being written down has nothing to read yet, and
        // its card does not fold on that. See `wordsCame`.
        fsm.awaitsWords = { Self.messageAwaitingWords() != nil }
    }

    /// Whether the open card is kept for a file being fetched. See `FileFetch`.
    private var waitsForFile: Bool {
        fileFetch.holds(
            catching: Self.replyIsCatching, composing: state.isComposing,
            finderInFront: NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder",
            now: .now)
    }

    /// Looks for files being dragged while a card could use them: one open on a
    /// message, or one that folded a moment ago with nothing written on it.
    private func watchForFiles() {
        let now = Date.now
        let open = state.mode == .expanded
        let watching = open ? state.isComposing || state.view == .message : fileFetch.callsBack(now: now)
        guard watching || fileFetch.dragging else {
            _ = fileFetch.frame(watching: false, buttonDown: false, changeCount: 0) { false }
            return
        }
        let board = NSPasteboard(name: .drag)
        switch fileFetch.frame(watching: watching, buttonDown: NSEvent.pressedMouseButtons & 1 != 0,
                               changeCount: board.changeCount,
                               holdsFiles: { board.types?.contains(.fileURL) == true }) {
        case .began: if !open { bringCardBack() }
        case .ended: filesLetGo()
        case nil: break
        }
    }

    /// Files are being dragged and the card they were for has folded: up it
    /// comes again, addressed to the same person.
    private func bringCardBack() {
        let composer = MessageComposer.shared
        guard state.isEnabled, fsm.state != .coucou, !grab.isActive, !isTouring,
              let person = composer.recipient else { return }
        composer.begin(composer.source, recipient: person)
        openByRequest(ComposeRules.writesOnCard(composer.source) ? .direct : .compose)
        guard state.isComposing else { return }
        fileFetch.cameBack()
        appendAppLog("island.log", "brought the card back for the files being dragged")
    }

    /// The files were let go of. Looked at a moment later, once a drop on the
    /// card has had time to land on it.
    private func filesLetGo() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.state.mode == .expanded, !self.fileFetch.dragging else { return }
            let holdsSomething = !self.state.replyAttachments.isEmpty || self.state.composeHasDraft
                || self.state.replyNotice != nil
            if self.fileFetch.settles(visited: !self.hoverGate.awaitingPointer, holdsSomething: holdsSomething) {
                self.fsm.collapse()
                // Let go of too soon: the next drag brings it back as well.
                self.fileFetch.folded(unwritten: true, at: .now)
            } else if !self.wasHovering {
                // The drag was what held it. Nothing else counts it down.
                self.fsm.mouseLeft()
            }
        }
    }

    /// The message on the open card whose words are still being written, if
    /// that is what the card shows. `messageAwaitingWords` in island.ts.
    private static func messageAwaitingWords() -> String? {
        let state = AppState.shared
        guard state.mode == .expanded, state.view == .message,
              let message = MessageInbox.shared.active,
              message.audio?.transcript.line == .writing else { return nil }
        return message.id
    }

    /// The words of the voice message on the card arrived, or it turned out
    /// there are none: the card's time to be read starts here.
    private func watchForWords() {
        let awaited = Self.messageAwaitingWords()
        defer { awaitedWords = awaited }
        guard let before = awaitedWords, awaited == nil,
              state.mode == .expanded, state.view == .message,
              MessageInbox.shared.active?.id == before, fsm.wordsCame() else { return }
        state.holdingUntil = Date.now + fsm.holdDuration
    }

    // MARK: - 60 Hz polling loop

    private func startPolling() {
        // setRunning(true) can call this again; without the guard the old timer
        // is leaked and two of them drive the island at once.
        guard frameTimer == nil else { return }
        frameTimer = Timer.scheduledTimer(withTimeInterval: 1.0/60.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.pollFrame() }
        }
        RunLoop.main.add(frameTimer!, forMode: .common)
    }

    /// Frames polled so far, and what it was when the mode last changed.
    private var frameCount = 0
    private var modeSetAt = -2

    private func pollFrame() {
        guard let panel = window as? IslandPanel else { return }
        frameCount &+= 1

        watchForWords()
        watchForFiles()

        let mouse = pointer

        // A carried island is under the pointer in every frame. Letting the
        // rest of this run would be the island telling itself it is being
        // hovered all the way across the screen, which is how a carry would end
        // with a card open under the hand that was moving it.
        if grab.isCarrying {
            carry(simulatedMouse ?? mouse)
            return
        }
        // Up for a press that ended as a click.
        if !grab.isActive { twin.unready() }
        // Opened before the still windows were done with the landing: a card is
        // the island's own window's to draw.
        if state.mode == .expanded, twin.isDrawing { twin.handBack() }
        // On its way home, or with its menu open, it answers to no pointer.
        if mitosis.isGoingHome || IslandDisplayMenu.isOpen { return }

        // The tab grew or shrank — something pinned, a cue come or gone: the
        // panel is placed again for its new height, and so are the copies on
        // the other displays. Not while a card is open, which would move it
        // out from under the pointer; the fold brings the panel back in step.
        let tabSlots = state.tabSlots.count
        if tabSlots != lastTabSlots {
            lastTabSlots = tabSlots
            // A column that changed under a drag — the timer's cue arriving —
            // has new slot numbers; the drag's are stale, so it is over.
            cancelTabDrag()
            if state.islandPlacement.form == .tab {
                if state.mode != .expanded, let screen = panel.screen { move(to: screen) }
                AppDelegate.shared?.replicas.relayout()
            }
        }

        if isTouring {
            pollTouring(panel, mouse: mouse)
            return
        }

        // Convert mouse to panel-local coords (macOS: origin bottom-left)
        let pf = panel.frame
        let local = CGPoint(x: mouse.x - pf.minX, y: mouse.y - pf.minY)

        // Island rect in panel coords
        let islandRect = panel.currentIslandFrame(nw: notchW, nh: notchH)

        // The snow on the island's floor parts for the pointer. It gets the
        // position from here rather than reading the mouse a second time.
        IslandSnowInput.shared.track(x: local.x - islandRect.minX,
                                     above: local.y - islandRect.minY,
                                     width: islandRect.width,
                                     height: islandRect.height)

        // Two rects, because hovering and clicking want opposite things.
        //
        // Hovering wants to be easy: on a screen without a notch the resting bar
        // is a small target with nothing to aim at, and it used to be given no
        // slack at all — which is what made Mochi feel unreachable there.
        //
        // Taking clicks wants to be exact: the window swallowing the mouse just
        // under the menu bar would steal clicks from whatever is behind it. So
        // the generous rect drives the state machine only, and the tight one
        // decides when the panel stops being click-through. Hover detection does
        // not need the window's events — it reads NSEvent.mouseLocation — so the
        // two can disagree safely.
        //
        // Asymmetric on purpose: opening asks the pointer to arrive somewhere
        // specific, closing asks it to clearly leave. Without the gap a cursor
        // resting on the boundary crosses it several times a second and the
        // island chatters.
        let slack: CGFloat = state.mode == .expanded ? Self.stayMargin : Self.enterMargin
        let chromeRect = panel.currentChromeFrame(nw: notchW, nh: notchH)

        // Which rect holds the island open is not the same question as which
        // one opens it. Reaching for a button must not *open* a closed island —
        // the point of the ring is getting at a pill without opening anything —
        // but once it is open, moving onto a button must not close it either,
        // or the island folds away under a pointer on its way to the thing it
        // is aiming at. So: the island opens it, the chrome keeps it.
        let stayBase = state.mode == .expanded ? chromeRect : islandRect
        let hoverRect = stayBase.insetBy(dx: -slack, dy: -slack)
        let inIsland = hoverRect.contains(local)

        // The island moved; the pointer did not.
        //
        // A view that makes the island *shorter* pulls the chrome up from
        // under a cursor that never went anywhere, and this poll reads that
        // as the user leaving. The bottom edge buttons are where it bites:
        // the whole height change lands there, so clicking Now Playing with
        // the message list open (240 pt → 190) leaves the pointer 33 pt below
        // the new chrome, and the island folds in the same breath as it opens.
        //
        // So a leave only counts once the pointer has actually moved since
        // the island last changed shape. Movement, or the window passing,
        // ends the grace — it cannot wedge the island open.
        if state.view != lastPolledView {
            lastPolledView = state.view
            reshapedAt = Date()
            pointerWhenReshaped = local
        }
        let pointerStill = pointerWhenReshaped.map {
            abs($0.x - local.x) < 2 && abs($0.y - local.y) < 2
        } ?? false
        let justReshaped = reshapedAt.map { Date().timeIntervalSince($0) < 0.5 } ?? false

        // Just put down, it stays shut under the hand that put it there until
        // that hand has left it once.
        // A button being dragged along the tab keeps the hand on it however
        // far the pointer strays; letting go is what can end the hover.
        //
        // The grace above is for a card the pointer was on. It does not stand
        // for the pointer arriving at one that is still waiting for it.
        let hovering = hoverGate.hovering(
            inside: inIsland || state.tabDrag != nil,
            reshaped: state.mode == .expanded && justReshaped && pointerStill)

        // Click-through covers the buttons in every mode, open or not.
        var clickRect = !state.drawsInNotch && state.mode != .expanded
            ? islandRect.union(chromeRect)
            : hoverRect.union(chromeRect)
        // A docked tab's handle hangs under it, outside the island: it takes the
        // press that pulls the tab along its edge, and opens nothing by hovering.
        let tabResting = state.islandPlacement.form == .tab && state.mode == .compact
        if tabResting {
            let handle = IslandGrab.handleZone(tab: islandRect.size)
            clickRect = clickRect.union(CGRect(x: islandRect.minX + handle.minX,
                                               y: islandRect.maxY - handle.maxY,
                                               width: handle.width, height: handle.height))
        }
        // The "+" card hangs beside the tab, outside the island, like the ring.
        if let picker = pickerRectInPanel() {
            clickRect = clickRect.union(picker)
        }
        var shouldAcceptMouse = clickRect.contains(local)
            || inAttachDrag || attachDragStart != nil || grab.isActive
        #if !APPSTORE
        // A drag or momentum scroll that leaves the island would otherwise lose its mouseUp
        // to the 60 Hz flip, stranding WebKit mid-gesture. The watchdog below is unaffected:
        // while the hold is on, shouldAcceptMouse is true and its counter stays at zero.
        shouldAcceptMouse = shouldAcceptMouse || WebChatController.shared.holdsMouse
        #endif

        // A panel this size that got stuck accepting the mouse would eat clicks
        // across most of the display, and the pointer would never come back to
        // clear it. Cheap to check, and it turns a hang into a log line.
        if !shouldAcceptMouse && !panel.ignoresMouseEvents {
            clickThroughStuckTicks += 1
            if clickThroughStuckTicks > 30 {
                panel.ignoresMouseEvents = true
                clickThroughStuckTicks = 0
                appendAppLog("island.log", "click-through watchdog fired")
            }
        } else {
            clickThroughStuckTicks = 0
        }
        if panel.ignoresMouseEvents == shouldAcceptMouse {
            panel.ignoresMouseEvents = !shouldAcceptMouse
            if shouldAcceptMouse, let cv = panel.contentView {
                panel.invalidateCursorRects(for: cv)
            }
        }

        // Mouse in screen coords (Y flipped, origin top-left) for Bot look-at
        // From the screen's top edge rather than its height: the same thing on
        // the main display, and right on one arranged above or below it.
        let screenTop = panel.screen?.frame.maxY ?? NSScreen.main!.frame.maxY
        let newPos = CGPoint(x: mouse.x - (panel.screen?.frame.minX ?? 0), y: screenTop - mouse.y)
        let cur = AppState.shared.mousePosition
        if abs(newPos.x - cur.x) > 1 || abs(newPos.y - cur.y) > 1 {
            AppState.shared.mousePosition = newPos
        }

        // Where the island really is, for Mochi's eyes. Screen-local, like
        // `mousePosition` just above, so the two can be subtracted.
        let minX = panel.frame.minX + islandRect.minX - (panel.screen?.frame.minX ?? 0)
        if abs(minX - AppState.shared.islandScreenMinX) > 1 {
            AppState.shared.islandScreenMinX = minX
        }
        // And its top edge, y-down, the way `mousePosition` counts: zero in the
        // notch, which is all it ever was before the island could move.
        let minY = (panel.screen?.frame.maxY ?? panel.frame.maxY) - (panel.frame.minY + islandRect.maxY)
        if abs(minY - AppState.shared.islandScreenMinY) > 1 {
            AppState.shared.islandScreenMinY = minY
        }

        // AppState can hide the island by itself (last task ended): keep the FSM in step.
        if state.mode == .hidden && fsm.state == .petit { fsm.hiddenExternally() }

        // The island went, so the click that opened it is spent. The ring only
        // exists while the island is open, which is what makes this the end of
        // the pair: without it the memory of a pill click would sit there for
        // as long as the app ran, and the next first click on that pill would
        // read as a second one.
        if state.mode != .expanded { forgetPillClick() }

        // Follow the cursor between displays. Not while a card is open — that
        // would teleport it out from under the pointer — but the compact bar
        // follows too, or a single work event left the island stuck on whatever
        // display it happened to be on.
        //
        // Everything above was measured against where the island was when this
        // frame began. A hop moves it in the middle of the frame, so the hover
        // just worked out belongs to the old spot and the shape test below to
        // the new one: a tab docked on the border between two displays reached
        // across it, the hop turned it into the other display's bar, and that
        // bar opened and folded again a frame later. A hop ends the frame, and
        // the island only answers a pointer that has been off it once.
        if state.mode != .expanded {
            let before = currentScreenID
            followCursorAcrossDisplays(mouse)
            if currentScreenID != before {
                wasHovering = false
                wasInIsland = false
                hoverTimer?.cancel()
                hoverGate.afterDrop()
                return
            }
        }

        // Feed FSM hover enter/leave
        if hovering && !wasHovering {
            fileFetch.pointerCame()
            guard !inAttachDrag else { wasHovering = hovering; wasInIsland = inIsland; return }
            // Whatever was counting down is off: the island stays until the
            // pointer leaves.
            state.holdingUntil = nil
            if state.islandPlacement.form == .tab && state.mode != .expanded {
                // A docked tab is a dock: resting the pointer on it opens
                // nothing, and every slot answers a click instead (`tabClick`).
                // The strip it hides into still wakes to the tab, and the tab
                // then stays up under the pointer; leaving re-arms the fold.
                if state.mode == .hidden { fsm.reveal() }
                fsm.cancelTimers()
            } else if state.islandPlacement.anchor.free != nil && state.mode != .expanded {
                // A bar put down out in the open is something the hand reaches
                // for to carry it again. Opening the instant the pointer
                // arrived meant the press that picked it up landed on a card
                // still growing, which the lift then folded: a flash of the card
                // at the start of every carry. A short wait lets the press come
                // first; resting on it still opens it.
                scheduleHover(after: Self.freeHoverDelay) { [weak self] in
                    guard let self, self.wasHovering, !self.grab.isActive else { return }
                    self.fsm.mouseEntered()
                }
            } else {
                fsm.mouseEntered()
            }
        }
        if !hovering && wasHovering {
            hoverTimer?.cancel()
            // Leaving no longer starts a countdown worth drawing — the island is
            // on its way out within the grace period. The chrome is inside the
            // stay rect once open, so a pointer on its way to a button does not
            // start the countdown either.
            state.holdingUntil = nil
            fileFetch.pointerLeft(at: .now)
            fsm.mouseLeft()
        }
        wasHovering  = hovering
        wasInIsland  = inIsland

        // Which slot of a resting tab the pointer is on, for its hover.
        let hoverSlot: Int? = tabResting && inIsland && state.tabDrag == nil
            ? IslandTabLayout.slot(at: CGPoint(x: local.x - islandRect.minX, y: islandRect.maxY - local.y),
                                   slots: tabSlots)
            : nil
        if state.tabHoverSlot != hoverSlot { state.tabHoverSlot = hoverSlot }

        // Bot-head hover (love emote)
        let overBot = state.mode == .expanded && state.stateOverride == nil && isBotHit(local)
        if overBot && !botHovering { botHoverIn(mousePos: NSEvent.mouseLocation) }
        if !overBot && botHovering { botHoverOut() }
        botHovering = overBot
        if botHovering {
            let m = NSEvent.mouseLocation
            let dist = hypot(m.x - botHoverStartPos.x, m.y - botHoverStartPos.y)
            if dist > 40 {
                botHoverStartPos = m
                botHoverTimer?.cancel()
                scheduleLoveTimer()
            }
        }

        // Ghost Mochi follows cursor + window highlight during drag (60 Hz, no throttle)
        if inAttachDrag {
            updateDragGhost()
            updateWindowHighlight()
        }
    }

    private var lastMouse: CGPoint = .zero

    // MARK: - Bot-head hover (love emote — mirrors prototype botHover())

    private func botHoverIn(mousePos: CGPoint) {
        guard state.mode == .expanded, state.stateOverride == nil else { return }
        guard CACurrentMediaTime() - lastLoveTime > 6 else { return }
        botHoverStartPos = mousePos
        NotificationCenter.default.post(name: .botBlink, object: nil)
        NotificationCenter.default.post(name: .botSetTgEs, object: CGFloat(1.08))
        SoundEngine.shared.play("hover")
        scheduleLoveTimer()
    }

    private func botHoverOut() {
        botHoverTimer?.cancel()
        NotificationCenter.default.post(name: .botSetTgEs, object: CGFloat(1))
    }

    /// Hands the island to whichever chosen display the cursor is on.
    ///
    /// Throttled to the screen *changing*, not to every tick: `NSScreen.screens`
    /// and the ColorSync UUID lookup are cheap but not free at 60 Hz.
    private func followCursorAcrossDisplays(_ mouse: NSPoint) {
        // The main display alone never follows the pointer.
        guard state.islandDisplayMode != .main else { return }
        // Nor does it leave in the middle of the turn of the year, which is on
        // every display it rests on.
        guard !NewYear.shared.holdsIslands else { return }
        // A card that folds because the pointer left it for the other display
        // starts to fold here first. A spring that has not drawn a frame yet
        // cannot be stopped, and the hop would show the open card's shape at
        // the other display's spot for one.
        guard frameCount > modeSetAt + 1 else { return }
        let here = NSScreen.screens.first { IslandDisplays.runtimeID(for: $0) == currentScreenID }
        if let here, IslandDisplays.pointer(mouse, isOn: here.frame) { return }
        // The cursor being elsewhere is not enough: parked on a display Mochi is
        // not allowed on, the island has nowhere to go, and asking every tick
        // would run the screen scan at 60 Hz for nothing.
        guard IslandDisplays.allowedScreens()
            .contains(where: { IslandDisplays.pointer(mouse, isOn: $0.frame) }) else { return }
        AppDelegate.shared?.refreshIslands()
    }

    /// Whether the island may not move between displays right now: a card is
    /// open, it is in the hand, there are two of it, or it is midnight.
    var isLocked: Bool {
        state.mode == .expanded || grab.isActive || mitosis.holdsIsland || isTouring || NewYear.shared.holdsIslands
    }

    private func scheduleLoveTimer() {
        botHoverTimer?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.botHovering, self.state.stateOverride == nil else { return }
            guard CACurrentMediaTime() - self.lastLoveTime > 6 else { return }
            self.lastLoveTime = CACurrentMediaTime()
            NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.love)
            SoundEngine.shared.play("love")
        }
        botHoverTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.9, execute: item)
    }

    private func scheduleHover(after delay: TimeInterval, action: @escaping () -> Void) {
        hoverTimer?.cancel()
        let item = DispatchWorkItem(block: action)
        hoverTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    // MARK: - Mode transitions

    private func modeLevel(_ m: IslandMode) -> Int {
        switch m { case .hidden: return 0; case .compact: return 1; case .expanded: return 2 }
    }

    func setMode(_ mode: IslandMode) {
        // Off, the only mode anything may ask for is hidden. Every path that
        // could put the island on screen -- a hook, music, the hotkey, a dizzy
        // bot, the mouse monitors -- ends up in here or in expand(to:).
        guard state.isEnabled || mode == .hidden else { return }
        let prev = state.mode
        guard mode != prev else { return }
        // The picker is the resting tab's; it goes with the tab.
        if mode != .compact {
            state.tabPickerOpen = false
            cancelTabDrag()
        }
        let shrinking = modeLevel(mode) < modeLevel(prev)
        // A closing card keeps its contents a moment longer, to fade them
        // rather than drop them (`IslandContainer`). Not a screen: the site
        // and the ChatGPT page are folded away on their own just below.
        state.foldingPage = prev == .expanded && shrinking && !state.view.isScreen ? state.view : nil
        // Committed on the spot: callers go on changing `AppState` in the same
        // turn — `openByRequest` sets the view it was asked for — and a plain
        // `withAnimation` left the cards this opening inserts built from the
        // values before that change (`IslandMotion.animate`).
        // In the hand the card shrinks on the carry's own spring: on the fold's
        // the island's size and its centre under the pointer moved on two
        // curves at once, and it drifted off the hand and caught up again.
        let motion = state.islandPlacement.isCarried
            ? IslandMotion.carryMorph
            : IslandMotion.modeChange(shrinking: shrinking, travel: 0,
                                      onTab: state.islandPlacement.form == .tab)
        IslandMotion.animate(motion, committing: state) { state.mode = mode }
        modeSetAt = frameCount
        // Nothing keeps a web view alive behind a folded island. After the
        // mode change, not before: `onChange(of: state.view)` guards on
        // `.expanded`, so this way the island shrinks once instead of twice.
        //
        // Faded rather than dropped. Unanimated, the page went out in a single
        // frame and left an empty island to fold on its own, which read as two
        // events where there was one. Short on purpose: the view is sized to
        // the island, so every frame it survives is another WKWebView resize,
        // and it is gone long before the island finishes closing.
        //
        // Every screen, not only the site: a folded island that still said
        // `.webchat` went on holding itself open through `viewHoldsIslandOpen`
        // while showing nothing at all.
        if shrinking && state.view.isScreen {
            IslandMotion.animate(.easeOut(duration: 0.12), committing: state) { state.view = defaultView() }
        }
        // A heads-up's mark is for the opening it caused; the next time the
        // Agenda is opened by hand it leads with whatever is next. It goes with
        // the card, not before: cleared as the fold began, it jumped to another
        // row while it was still being read.
        if shrinking, !state.foldingCard { state.agendaHighlight = nil }
        if mode == .expanded, state.view != .newYear { SoundEngine.shared.play("open") }
        #if DEBUG
        if mode == .expanded {
            IslandFrameProbe.shared.begin("open from \(prev) view=\(state.view)",
                                          on: window?.contentView)
        }
        #endif
        if prev == .expanded {
            SoundEngine.shared.play("close")
            // The words go with the card they were on, and so does its cursor.
            if state.view == .direct || state.view == .compose { state.isReplying = false }
            state.composeHasDraft = false
            MessageInbox.shared.letAnswerGo()
            if fsm.isHeldOpen?() != true { state.isPinned = false }
            giveKeyboardBack()
            // A card that folded before the pointer reached it is not waiting
            // for it any more: the resting tab's own hover takes over.
            hoverGate.folded()
        }
    }

    /// A folded island keeps no keyboard. The panel takes it without Notchy
    /// becoming the active app, so the app the user was in goes on looking like
    /// the one that has it: left with a card that has gone, what they typed next
    /// went nowhere. `collapse()` always gave it back; a card folding because
    /// the pointer left it did not, and one that has the cursor can, now that
    /// the cursor is no reason to stay.
    private func giveKeyboardBack() {
        guard islandPanel.isKeyWindow else { return }
        islandPanel.makeFirstResponder(nil)
        islandPanel.resignKey()
    }

    /// Folds the screen on the island away — the site, the ChatGPT page.
    /// `collapse()` cannot do it: a screen holds the island open, which is
    /// exactly what that guard refuses to override.
    ///
    /// Back to `.compact`, the resting bar, rather than straight to `.hidden`.
    /// Hiding outright had nothing to travel to: the island left the screen
    /// instead of folding, and the way out stopped resembling the way in.
    /// From the bar it then hides on the same terms as any other view, which
    /// is the point — closing a screen is not its own kind of event.
    ///
    /// Unless something is waiting to be answered. An approval that arrived
    /// while the page had the island was deliberately not shown then; folding
    /// the island now would bury it instead of handing it over, so the card
    /// takes the screen's place and the island stays open on it.
    func closeScreen() {
        guard state.view.isScreen else { return }
        if state.pendingApproval != nil { expand(to: .approval); return }
        if state.pendingQuestion != nil { expand(to: .question); return }
        if FocusTimer.shared.isRinging { expand(to: .timer); return }
        fsm.collapse()
        setMode(.compact)          // resets state.view through the guard above
    }

    /// Brings an island that sat parked through the first-run welcome onto the
    /// screen, straight into the launch greeting.
    ///
    /// Not `setRunning(true)`, which peeks the compact bar first, and not
    /// `showWindow`, which makes the panel key: the greeting is the first thing
    /// the island should do, and it has no business taking the keyboard.
    func startAfterWelcome() {
        islandPanel.ignoresMouseEvents = true
        islandPanel.orderFrontRegardless()
        startPolling()
        fsm.launch()
    }

    /// The master switch, applied to the window and the 60 Hz loop.
    ///
    /// Note it leaves the panel click-through: the next poll tick clears that
    /// if the pointer is actually on the island. Turning it on here would make
    /// the whole panel live for up to a frame, which was harmless when the
    /// panel was a strip at the top of the screen and is not now that it is
    /// most of one.
    ///
    /// `orderOut` is what makes this an off switch: the panel is not merely
    /// driven to its hidden mode, it leaves the screen, so nothing on it can be
    /// hovered or clicked back into life.
    func setRunning(_ on: Bool) {
        if on {
            // Click-through until the poll says otherwise. See the note above.
            islandPanel.ignoresMouseEvents = true
            islandPanel.orderFrontRegardless()
            startPolling()
            fsm.reveal()
        } else {
            abandonCarry()
            tour?.abort()
            fsm.cancelTimers()
            fsm.hiddenExternally()
            state.isPinned = false
            state.isReplying = false
            state.composeHasDraft = false
            setMode(.hidden)
            frameTimer?.invalidate()
            frameTimer = nil
            islandPanel.ignoresMouseEvents = true
            islandPanel.orderOut(nil)
            // Nothing on screen could stop it.
            FocusTimer.shared.mute()
            #if !APPSTORE
            // "Off" has to mean nothing of ours is running, and a live WebContent process
            // holding a chatgpt.com socket would contradict that loudest of all.
            WebChatController.shared.goCold(reason: "master off")
            #endif
        }
    }

    /// A notification arrived: open on this view and start its hold, so it folds
    /// itself away instead of staying up until somebody touches it.
    ///
    /// Safe to call again while one is already up — `openedExternally()` replaces
    /// the running hold rather than adding a second one, so a burst of
    /// notifications leaves exactly one timer.
    ///
    /// Never over a screen. A card arriving there replaced the page the user
    /// was working in and then folded the island away on its own hold a second
    /// later, which is what "it closes by itself while I am talking to it"
    /// was. Nothing is lost by waiting: the pill carries the alert, and a
    /// pending approval is what `closeScreen()` hands over on the way out.
    func notify(_ view: IslandView) {
        guard !state.viewHoldsIslandOpen else { return }
        // In the hand, the island waits to be put down; the card is delivered
        // when it lands.
        if grab.isCarrying || mitosis.isGoingHome || isTouring {
            pendingNotifyView = view
            return
        }
        // An alarm is ringing and its Stop is on screen: nothing takes its
        // place until it has been answered, or its minute is over.
        // Then an approval goes first.
        if FocusTimer.shared.alarm?.fresh == true {
            if view == .timer, state.pendingApproval != nil { pendingNotifyView = .approval }
            if view != .timer, state.showsTimer {
                if pendingNotifyView != .approval { pendingNotifyView = view }
                return
            }
        }
        // The turn of the year is over in twenty seconds, and what only tells
        // something waits for it. What asks something does not.
        if view != .newYear, NewYear.shared.holdsCard, ![.approval, .question, .timer].contains(view) {
            pendingNotifyView = view
            return
        }
        // The greeting plays to the end. A card arriving mid-animation used to
        // replace it on the spot — `expand(to:)` below swaps the island's view
        // out from under it — so it waits for the island to settle instead. The
        // `.petit` arm of `onTransition` delivers it.
        if fsm.state == .coucou {
            pendingNotifyView = view
            return
        }
        // The user's setting, read fresh: a card is held for as long as the
        // field in Settings says, not for the machine's own default.
        fsm.notificationHoldDelay = state.autoCloseInterval
        #if !APPSTORE
        // Jarvis's notices have a hold of their own, in their own tab.
        if view == .jarvis { fsm.notificationHoldDelay = JarvisStore.shared.holdSeconds }
        #endif
        // Offered once: long enough to be read by somebody who was not looking.
        if view == .news { fsm.notificationHoldDelay = max(state.autoCloseInterval, 15) }
        if view == .newYear { fsm.notificationHoldDelay = max(1, NewYear.shared.left - fsm.openAnimationDelay) }
        fsm.openedExternally()
        expand(to: view)
        if view == .message { MessageLight.shared.arrived() }
        #if !APPSTORE
        // Only a heads-up comes this way: the tab is opened by `expand`.
        if view == .agenda {
            MessageLight.shared.meetingDue(AgendaClient.shared.meetings.first { $0.id == state.agendaHighlight }?.start)
        }
        #endif
        // The FSM skips the hold when the pointer is already on the island or a
        // reply is half-written; the hairline has to agree with it. An alarm's
        // card outstays the hold, for as long as it rings.
        let held = view == .timer && fsm.isHeldOpen?() == true || view == .newYear
        state.holdingUntil = fsm.holdRunning && !held ? Date.now + fsm.holdDuration : nil
    }

    func expand(to view: IslandView) {
        guard state.isEnabled else { return }
        // Nothing opens out of the hand that is carrying it.
        if grab.isCarrying || mitosis.isGoingHome || isTouring {
            pendingNotifyView = view
            return
        }
        // Anything but the card forgets who asked, so the request cannot
        // outlive the view it was for.
        state.view = view
        if state.mode == .expanded {
            // Already expanded — just switch view
        } else {
            setMode(.expanded)
        }
        state.lastActivity = .now
    }

    func collapse() {
        guard fsm.isHeldOpen?() != true else { return }
        state.holdingUntil = nil
        // Whatever list was open is finished with. Without this, the next
        // message to arrive would be answered back into a stale one.
        MessageInbox.shared.closeList()
        state.isPinned = false
        finishedPinTimer?.cancel()
        // Keep the FSM in step with what is on screen (home/coucou → petit now).
        fsm.collapse()
        setMode(.compact)
        window?.resignKey()
    }

    /// The header's X and the close shortcut: the user asked for the island to
    /// go, now.
    ///
    /// `collapse()` stands aside for a reply being written, a recording or
    /// staged files, so the auto-close timer cannot take them mid-sentence. An
    /// explicit close is not a timer, so this one lets go of them first and
    /// then folds. A screen is put away the way its own X puts it away.
    ///
    /// The message stays unread, as it does when Escape or the banner's close
    /// puts it away: closing a card is not reading it. A pending approval is
    /// only hidden, and comes back on the next hover — nothing is answered.
    func dismiss() {
        // A file picker is a choice still being made, and `collapse()` would
        // refuse past it anyway — so nothing is thrown away while it is up.
        guard state.mode == .expanded, !state.isPickingFile else { return }
        if state.viewHoldsIslandOpen {
            closeScreen()
            return
        }
        if VoiceRecorder.shared.isRecording { VoiceRecorder.shared.cancel() }
        ReplyAttachmentStore.clear(state: state)
        SendGlow.shared.release()
        state.isReplying = false
        state.composeHasDraft = false
        state.isPinned = false
        islandPanel.makeFirstResponder(nil)
        answerAlarm()
        #if !APPSTORE
        // The X is the one way out of a pinned Jarvis card.
        if state.view == .jarvis { JarvisStore.shared.close() }
        #endif
        collapse()
    }

    /// Putting the alarm's card away is an answer to it, the same as its Stop:
    /// a sound that went on behind a closed island would have nothing on
    /// screen to end it.
    private func answerAlarm() {
        guard state.showsTimer, FocusTimer.shared.isRinging else { return }
        FocusTimer.shared.stop()
    }

    // MARK: - Keyboard (Escape closes)

    private func startKeyMonitor() {
        #if !APPSTORE
        // The monitor below is global, and a global monitor by definition never sees events
        // delivered to our own app. Once the panel is key for .webchat, Escape would reach
        // the page and the island would have no keyboard exit at all. In a borderless panel
        // Escape has to keep working, so this one swallows it.
        //
        // `closeScreen()`, not `collapse()`: the page now holds the island open, and
        // collapse is the one call that refuses to override that hold.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53,
                  self.state.mode == .expanded, self.state.view == .webchat else { return event }
            self.islandPanel.makeFirstResponder(nil)
            self.islandPanel.resignKey()
            self.closeScreen()
            return nil
        }
        #endif

        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            Task { @MainActor in
                guard let self = self else { return }
                if event.keyCode == 53 { // Escape
                    if self.state.tabPickerOpen {
                        self.state.tabPickerOpen = false
                    } else if self.state.viewHoldsIslandOpen {
                        self.closeScreen()
                    } else if self.state.mode == .expanded && !self.state.isPinned {
                        #if !APPSTORE
                        // Out of a card to its list, and out of that to the four.
                        if self.state.view == .jarvis, JarvisStore.shared.stepBack() { return }
                        #endif
                        self.answerAlarm()
                        self.collapse()
                    }
                }
            }
        }

        // A screen makes the panel key, so its Escape arrives locally and the
        // global monitor above never sees it.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53 else { return event }
            var handled = false
            MainActor.assumeIsolated {
                // The timer's wheels take the keyboard when they are clicked,
                // so its Escape comes this way too.
                if self.state.showsTimer {
                    self.dismiss()
                    handled = true
                    return
                }
                guard self.state.viewHoldsIslandOpen else { return }
                self.closeScreen()
                handled = true
            }
            return handled ? nil : event
        }

        // ⌘V into an open reply box, when the pasteboard holds something a
        // reply can carry.
        //
        // Local, not global, because this one has to be able to swallow the
        // event: a screenshot pasted into a text field would otherwise do
        // nothing at all and look broken. A pasteboard holding plain text is
        // let through untouched, so ordinary pasting still reaches the field.
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let isPaste = event.modifierFlags.contains(.command)
                && event.charactersIgnoringModifiers?.lowercased() == "v"
            guard isPaste else { return event }

            // Only a Bool crosses the isolation boundary: NSEvent is not
            // Sendable, so the event itself stays out here.
            let handled = MainActor.assumeIsolated { () -> Bool in
                let state = AppState.shared
                guard state.isWriting,
                      MessageInbox.shared.replyAcceptsFiles(for: state.view),
                      ReplyAttachmentStore.pasteboardHasFiles()
                else { return false }

                ReplyAttachmentStore.attachPasteboard(state: state)
                return true
            }
            return handled ? nil : event
        }

        // Hook server expand requests (alerts only)
        NotificationCenter.default.addObserver(forName: .hookExpand, object: nil, queue: .main) { [weak self] note in
            guard let self, let view = note.object as? IslandView else { return }
            self.notify(view)
        }

        // Hook server compact reveal (non-alert work events: session start, tool use, etc.)
        NotificationCenter.default.addObserver(forName: .hookReveal, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.fsm.reveal()
        }

        // Music started playing: reveal silently (no peek sound)
        NotificationCenter.default.addObserver(forName: .musicReveal, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.silentNextReveal = true
            self.fsm.reveal()
            self.silentNextReveal = false
        }

        // A focus or break ran out: open on the timer so the end is visible, not
        // just audible. `notify` gives it the same hold every notification gets.
        NotificationCenter.default.addObserver(
            forName: .focusTimerFinished, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.notify(.timer) }
        }

        // Time for a glass of water. A soft blip, not the approval chime: this
        // is an invitation, and nothing is waiting on it.
        NotificationCenter.default.addObserver(
            forName: .hydrationReminderDue, object: nil, queue: .main
        ) { [weak self] note in
            // The preview seeder names the card it wants to look at; a real
            // reminder names none and gets the reminder card and its sound.
            let preview = (note.object as? String).flatMap(IslandView.init(rawValue:))
            MainActor.assumeIsolated {
                if preview == nil { SoundEngine.shared.play("blip") }
                self?.notify(preview ?? .sip)
            }
        }

        #if !APPSTORE
        // A meeting is about to start: open on the Agenda with it marked. The
        // sound plays even where `notify` will not open — over a screen — so
        // the heads-up is never silent.
        NotificationCenter.default.addObserver(
            forName: .agendaMeetingDue, object: nil, queue: .main
        ) { [weak self] note in
            let attemptID = note.object as? String
            MainActor.assumeIsolated {
                guard let self else { return }
                self.state.agendaHighlight = attemptID
                SoundEngine.shared.play("approval")
                self.notify(.agenda)
            }
        }

        // A new version is downloaded and verified (or found, where Sparkle
        // could not fetch it alone): open on the card that offers it.
        NotificationCenter.default.addObserver(
            forName: .updateOffered, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                SoundEngine.shared.play("proud")
                self?.notify(.update)
            }
        }

        // Something in Jarvis asks for attention. The sound is the store's: it
        // is off unless he turns it on.
        NotificationCenter.default.addObserver(
            forName: .jarvisNoticeDue, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.notify(.jarvis) }
        }
        #endif

        // The radial menu is on and macOS forgot its Accessibility grant:
        // say so once, rather than letting the ring go quietly dead.
        NotificationCenter.default.addObserver(
            forName: .appRingAccessibilityLost, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                SoundEngine.shared.play("approval")
                self?.notify(.accessibility)
            }
        }

        // Collapse requests from views (OK button, etc.)
        NotificationCenter.default.addObserver(forName: .islandCollapse, object: nil, queue: .main) { [weak self] _ in
            self?.collapse()
        }

        // The header's X, and the close shortcut.
        for name in [Notification.Name.islandDismiss, .closeHotKeyPressed] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss() }
            }
        }

        // The close button on a screen — the site's, the ChatGPT page's.
        NotificationCenter.default.addObserver(forName: .closeNotchSite, object: nil, queue: .main) { [weak self] _ in
            self?.closeScreen()
        }

        // The island was put somewhere else: dragged there, or picked from the
        // list in Settings. Either way the panel has to be placed again.
        NotificationCenter.default.addObserver(
            forName: .islandPositionChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }

        // A Mattermost or Ato message arrived: show the card.
        //
        // Not while someone is already typing a reply — the new one is still
        // taken in, counted and badged by the inbox, and comes up when they are
        // done with the card in front of them.
        // Nor over a screen, nor over a chat with something typed in it: the
        // inbox counts it and badges the pill either way, and the card comes up
        // once the island is free.
        NotificationCenter.default.addObserver(forName: .inboxMessageArrived, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.state.isWriting, !self.state.chatHoldsIsland,
                      MessageInbox.shared.answeringID == nil,
                      !SendGlow.shared.holdsCard, !SendGlow.shared.holdsHome else { return }
                SoundEngine.shared.play("question")
                // A card still folding on the last answer is not this one.
                MessageInbox.shared.letCardGo()
                // What just arrived outranks whatever was asked for earlier.
                self.notify(.message)
            }
        }

        // Asked for from a pill's button. `expand` rather than `notify`: the
        // island is already open -- the button only exists while it is -- and
        // nobody wants the card they just asked for to time out and leave.
        NotificationCenter.default.addObserver(forName: .showMessageCard, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                // The list when a pill opened one, the single card when a
                // particular message is what was asked for.
                //
                // `listShowsAll` counts as an open list: the Notifications
                // pill leaves `listSource` nil on purpose, so that answering
                // walks through every service instead of stopping at the end
                // of one. Testing the source alone sent the pill that stands
                // for the whole queue to a single card.
                if !SendGlow.shared.holdsCard { MessageInbox.shared.letCardGo() }
                let open = MessageInbox.shared.listSource != nil
                    || MessageInbox.shared.listShowsAll
                self?.expand(to: open ? .messages : .message)
            }
        }

        // .botDizzy — posted by BotEngine.slap() on 3rd hit; show confused view + recover after 3.3s
        NotificationCenter.default.addObserver(forName: .botDizzy, object: nil, queue: .main) { [weak self] _ in
            self?.handleDizzy()
        }

        // Window attach drag.
        // Uses MainActor.assumeIsolated (synchronous) to avoid race with pollFrame().
        // Global mouseUp is the reliable fallback when cursor is outside our panel frame.
        #if !APPSTORE
        // Scrolling the page with momentum, or dragging a selection, routinely carries the
        // cursor past the island edge. Without a hold the 60 Hz poll makes the panel
        // click-through mid-gesture and WebKit never sees the end of it.
        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated {
                if WebChatController.shared.isLive { WebChatController.shared.holdMouseBriefly() }
            }
            return event
        }
        #endif

        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self else { return event }
            // Control-click is a right-click on a trackpad, and AppKit
            // delivers it as this event rather than a `.rightMouseDown`: on a
            // tab's slot it takes the slot off, and the press is spent.
            let spent = MainActor.assumeIsolated { () -> Bool in
                self.tourTakes(event.window)
                    || event.modifierFlags.contains(.control) && event.window === self.window
                    && self.rightClick(at: event.locationInWindow)
            }
            if spent { return nil }
            MainActor.assumeIsolated {
                // A press anywhere but on the open picker closes it, as it
                // would a menu. On the "+" itself the release must not open
                // it straight back up.
                if self.state.tabPickerOpen,
                   !(event.window === self.window
                     && (self.pickerRectInPanel()?.contains(event.locationInWindow) ?? false)) {
                    self.state.tabPickerOpen = false
                    self.pickerClosedByPress = event.window === self.window
                }
                // The second click of a pair, wherever it landed. A pill's own
                // button answers its own clicks, but opening a view resizes
                // the island and the ring moves with it, so the disc can be
                // gone by the time the second click arrives. Asked before the
                // rect guard below, because a view that makes the island
                // *smaller* can leave the pointer outside it as well as off
                // the button — and this is still a click our own panel was
                // handed, not one we are taking from anyone else.
                pillClickLandedOnIsland(at: NSEvent.mouseLocation)
                // A press the island can be carried by. Whether it is a carry or
                // the click it always was is only known once it moves or comes
                // back up. The monitor sees every window of the app, Settings
                // included, so it has to be ours.
                self.tabPress = nil
                if event.window === self.window, let slot = self.movableSlot(at: event.locationInWindow) {
                    self.tabPress = (slot, NSEvent.mouseLocation)
                } else if event.window === self.window, self.canGrab(at: event.locationInWindow) {
                    self.pressed(at: NSEvent.mouseLocation)
                }
                guard self.wasInIsland else { return }
                self.pendingIslandClick = true
                self.hoverTimer?.cancel()
                self.botHoverTimer?.cancel()
                self.botHovering = false
                // Mochi's own drag — onto a window, to ask about it — and the
                // slap start only from an open card, on his head. At rest the
                // whole island is what a press carries.
                guard self.state.mode == .expanded, !self.grab.isActive,
                      self.isBotHit(event.locationInWindow) else { return }
                self.attachDragStart = NSEvent.mouseLocation
                NotificationCenter.default.post(name: .triggerSlap, object: nil)
            }
            return event
        }
        // A right-click on a docked tab takes the slot under it off: the
        // dock's own way of saying "not this one". Swallowed when it lands on
        // a slot, so nothing else reads it as a press on the island; anywhere
        // else it is passed on untouched.
        NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            guard let self else { return event }
            // The answer comes back as a Bool and the event is swallowed out
            // here: `assumeIsolated` hands back only what is Sendable, and an
            // `NSEvent?` is not.
            let taken = MainActor.assumeIsolated { () -> Bool in
                event.window === self.window && self.rightClick(at: event.locationInWindow)
            }
            return taken ? nil : event
        }
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDragged) { [weak self] event in
            guard let self else { return event }
            MainActor.assumeIsolated {
                // Not the hand that has the island: a press on the
                // walkthrough's own buttons, or in Settings.
                guard self.simulatedMouse == nil else { return }
                if let press = self.tabPress {
                    self.tabDragMoved(press)
                    return
                }
                if self.grab.move(to: NSEvent.mouseLocation) == .lift {
                    self.lift()
                    return
                }
                // In the hand the island follows every drag event the pointer
                // sends, not only the frame timer: at 60 Hz, a hop behind,
                // against 75 and 120 Hz displays, it lagged and stuttered.
                if self.grab.isCarrying {
                    self.carry(self.simulatedMouse ?? NSEvent.mouseLocation)
                    return
                }
                guard let start = self.attachDragStart, !self.inAttachDrag else { return }
                let m = NSEvent.mouseLocation
                guard hypot(m.x - start.x, m.y - start.y) > 3 else { return }
                self.inAttachDrag = true
                NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.love)
                self.showDragGhost()
            }
            return event
        }

        // mouseUp — local (cursor still in panel) + global (cursor moved outside panel frame)
        let finishDrag: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in
                guard let self, self.inAttachDrag else { return }
                let mouse = NSEvent.mouseLocation
                self.inAttachDrag = false
                self.attachDragStart = nil
                self.state.stateOverride = nil
                self.hideDragGhost()
                #if !APPSTORE
                if let ctx = self.windowContextAtPoint(mouse) {
                    self.state.promptContext = ctx
                    SoundEngine.shared.play("approve")
                    NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.happy)
                    self.expand(to: .prompt)
                }
                #endif
            }
        }
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            guard let self else { return event }
            MainActor.assumeIsolated {
                #if !APPSTORE
                WebChatController.shared.holdsMouse = false
                #endif
                let hadPendingClick = self.pendingIslandClick
                let wasDragging     = self.inAttachDrag
                self.pendingIslandClick = false
                if self.finishTabDrag() { return }
                // As below: a simulated carry is not this button's to end.
                guard self.simulatedMouse == nil else { return }
                if self.grab.release() == .drop {
                    self.drop()
                    return
                }
                self.tour?.returned()
                if wasDragging {
                    finishDrag()
                } else {
                    self.attachDragStart = nil
                    if hadPendingClick && self.state.mode != .expanded {
                        if self.state.islandPlacement.form == .tab && self.state.mode == .compact {
                            // A dock: the slot under the press answers it.
                            self.tabClick(at: event.locationInWindow)
                        } else if self.fsm.state == .home {
                            // FSM already thinks it's open (e.g. the view folded it): just reopen.
                            self.expand(to: self.landingView())
                        } else {
                            self.fsm.click()   // FSM petit/hidden→home; onTransition calls expand(to:)
                        }
                    }
                    self.pickerClosedByPress = false
                }
            }
            return event
        }
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.finishTabDrag() { return }
                // A simulated carry is not the real mouse's to let go of.
                guard self.simulatedMouse == nil else { return }
                if self.grab.release() == .drop { self.drop() } else { self.tour?.returned() }
            }
            finishDrag()
        }
        // A press anywhere else on the screen closes the picker, as it would
        // a menu. Global: the panel is click-through there, so the local
        // monitor above never sees such a press.
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state.tabPickerOpen else { return }
                self.state.tabPickerOpen = false
            }
        }

        // Global hotkey to show island
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            Task { @MainActor in
                guard let self, self.state.hotkeyEnabled else { return }
                let pressed = event.modifierFlags.intersection([.command, .control, .option, .shift]).rawValue
                guard pressed == self.state.hotkeyFlags, event.keyCode == self.state.hotkeyCode,
                      !self.isTouring else { return }
                if self.state.mode == .hidden || self.state.mode == .compact {
                    self.expand(to: .overview)
                }
            }
        }

        // Track last external app for window context capture
        let ourBundle = Bundle.main.bundleIdentifier ?? ""
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            guard let self else { return }
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               app.bundleIdentifier != ourBundle {
                self.state.lastExternalApp = app
            }
        }
    }

    // MARK: - Drag ghost window (Mochi follows cursor during drag)

    private func showDragGhost() {
        guard dragGhostPanel == nil else { return }
        // Same size as compact bot: diameter=20 → canvasSize≈33, scale 2× for grab comfort
        let canvasSize: CGFloat = 40 / 0.6      // ~67
        dragGhostSize = canvasSize

        let mouse = NSEvent.mouseLocation
        let s = dragGhostSize
        ghostCurrentOrigin = NSPoint(x: mouse.x - s/2, y: mouse.y - s/2)

        let panel = NSPanel(
            contentRect: NSRect(x: ghostCurrentOrigin.x, y: ghostCurrentOrigin.y, width: s, height: s),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 4)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true

        let hosting = NSHostingView(
            rootView: GhostBotView(canvasSize: canvasSize)
        )
        hosting.frame = NSRect(x: 0, y: 0, width: s, height: s)
        panel.contentView = hosting
        panel.alphaValue = 0
        panel.orderFront(nil)
        dragGhostPanel = panel
        AppState.shared.isDraggingBot = true

        // Fade + scale-in handled by GhostBotView SwiftUI animation;
        // also fade in the window itself for extra smoothness
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    private func hideDragGhost() {
        dragGhostPanel?.close()
        dragGhostPanel = nil
        highlightPanel?.close()
        highlightPanel = nil
        highlightWindowPid = 0
        AppState.shared.isDraggingBot = false
    }

    private func updateDragGhost() {
        guard let panel = dragGhostPanel else { return }
        let s = dragGhostSize
        let mouse = NSEvent.mouseLocation
        // Direct follow — bot is "held", no trailing lag
        ghostCurrentOrigin = NSPoint(x: mouse.x - s/2, y: mouse.y - s/2)
        panel.setFrameOrigin(ghostCurrentOrigin)
    }

    // MARK: - Window highlight overlay (white border on target window during drag)

    private func updateWindowHighlight() {
        let mouse = NSEvent.mouseLocation
        guard let (appKitBounds, pid) = windowBoundsAtScreenPoint(mouse) else {
            // Fade out + close if no window under cursor
            if let old = highlightPanel {
                let captured = old
                highlightPanel = nil
                highlightWindowPid = 0
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.12
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                    captured.animator().alphaValue = 0
                }, completionHandler: { captured.close() })
            }
            return
        }

        if pid == highlightWindowPid, let existing = highlightPanel {
            // Same window — just track position (windows rarely move, instant is fine)
            existing.setFrame(appKitBounds, display: false)
        } else {
            // New window — close old immediately, fade-in new
            highlightPanel?.close()
            highlightPanel = nil
            highlightWindowPid = pid

            let panel = NSPanel(
                contentRect: appKitBounds,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false
            )
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            panel.ignoresMouseEvents = true

            let hosting = NSHostingView(rootView:
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.white.opacity(0.75), lineWidth: 3)
                    .shadow(color: Color.white.opacity(0.5), radius: 16)
                    .padding(2)
                    .ignoresSafeArea()
            )
            hosting.frame = CGRect(origin: .zero, size: appKitBounds.size)
            hosting.autoresizingMask = [.width, .height]
            panel.contentView = hosting
            panel.alphaValue = 0
            panel.orderFront(nil)
            highlightPanel = panel

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
    }

    private func windowBoundsAtScreenPoint(_ screenPoint: NSPoint) -> (CGRect, pid_t)? {
        guard let screen = window?.screen ?? NSScreen.main else { return nil }
        let screenMaxY = screen.frame.maxY
        let cgPoint = CGPoint(x: screenPoint.x, y: screenMaxY - screenPoint.y)

        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return nil }

        let ourBundle = Bundle.main.bundleIdentifier ?? ""
        for info in list {
            guard let b = info[kCGWindowBounds as String] as? [String: Any],
                  let x = b["X"] as? CGFloat, let y = b["Y"] as? CGFloat,
                  let w = b["Width"] as? CGFloat, let h = b["Height"] as? CGFloat else { continue }
            guard CGRect(x: x, y: y, width: w, height: h).contains(cgPoint) else { continue }
            let pid = info[kCGWindowOwnerPID as String] as? pid_t ?? 0
            guard let app = NSRunningApplication(processIdentifier: pid),
                  app.bundleIdentifier != ourBundle,
                  app.activationPolicy == .regular else { continue }
            // CG → AppKit: flip Y
            return (CGRect(x: x, y: screenMaxY - y - h, width: w, height: h), pid)
        }
        return nil
    }

    // MARK: - Window context at screen point (for drag-attach)

    private func windowContextAtPoint(_ screenPoint: NSPoint) -> PromptContext? {
        let screen = window?.screen ?? NSScreen.main
        // CGWindowList uses top-left origin; NSEvent.mouseLocation uses bottom-left
        let screenMaxY = screen?.frame.maxY ?? NSScreen.main!.frame.maxY
        let cgPoint = CGPoint(x: screenPoint.x, y: screenMaxY - screenPoint.y)

        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return nil }

        let ourBundle = Bundle.main.bundleIdentifier ?? ""

        for info in windowList {
            guard let b = info[kCGWindowBounds as String] as? [String: Any],
                  let x = b["X"] as? CGFloat, let y = b["Y"] as? CGFloat,
                  let w = b["Width"] as? CGFloat, let h = b["Height"] as? CGFloat else { continue }
            guard CGRect(x: x, y: y, width: w, height: h).contains(cgPoint) else { continue }

            let pid = info[kCGWindowOwnerPID as String] as? pid_t ?? 0
            guard let app = NSRunningApplication(processIdentifier: pid),
                  app.bundleIdentifier != ourBundle,
                  app.activationPolicy == .regular else { continue }

            return WindowContextCapture.captureActive(from: app)
        }
        return nil
    }

    // MARK: - Coordinate conversion: window (AppKit, y-up) → island coords (y-down, 0,0 = island top-left)

    func windowToIsland(_ loc: CGPoint) -> CGPoint {
        let panelH = window?.frame.height ?? Self.panelHeight
        guard let panel = window as? IslandPanel else {
            return CGPoint(x: loc.x - (Self.panelWidth - IslandConst.expandedWidth) / 2,
                           y: panelH - loc.y)
        }
        // Measured off the island itself rather than the middle of the panel's
        // top edge: once the island can be dropped anywhere, those stopped
        // being the same place. For one of the six names they still are, so
        // this is the same answer it has always given.
        let island = panel.currentIslandFrame(nw: panel.notchWidth, nh: panel.notchHeight)
        return CGPoint(x: loc.x - island.minX, y: island.maxY - loc.y)
    }

    // MARK: - Helpers

    func defaultView() -> IslandView {
        if state.pendingApproval != nil { return .approval }
        // An alarm nobody has answered.
        if FocusTimer.shared.isRinging { return .timer }
        // A reminder nobody answered is still a question: opening the island
        // by hand finds it where the notification left it.
        if HydrationStore.shared.enabled, HydrationStore.shared.awaiting { return .sip }
        #if !APPSTORE
        // So is a new version nobody has said Later to.
        if Updater.shared.awaitsAnswer { return .update }
        if JarvisStore.shared.awaits { return .jarvis }
        #endif
        // And so is a trick nobody has said yes or no to.
        if WhatsNew.shared.awaiting { return .news }
        return state.tasks.isEmpty ? .empty : .overview
    }

    /// Where the closed island opens. On the countdown, the timer: pointing at
    /// the time left is asking about it. Anywhere else, where it always has.
    private func landingView() -> IslandView {
        let usual = defaultView()
        guard state.pendingApproval == nil, FocusTimer.shared.isEngaged, pointerOnCountdown else { return usual }
        return .timer
    }

    /// Over the right-hand end of the closed bar, where the time left is.
    private var pointerOnCountdown: Bool {
        guard state.mode == .compact, state.islandPlacement.form == .bar,
              let panel = window as? IslandPanel else { return false }
        let mouse = simulatedMouse ?? NSEvent.mouseLocation
        let island = panel.currentIslandFrame(nw: notchW, nh: notchH)
        let x: CGFloat = mouse.x - panel.frame.minX
        return x > island.maxX - CompactTimerBadge.reach && x < island.maxX + Self.enterMargin
    }

    func baseMode() -> IslandMode {
        guard state.isPresent else { return .hidden }
        return state.tasks.isEmpty ? .hidden : .compact
    }

    // MARK: - Activity reset (call on any user interaction in island)

    func resetActivity() {
        state.lastActivity = .now
    }

    // MARK: - Finished task pin (5.2s)

    func pinForFinished(taskId: String) {
        state.isPinned = true
        finishedPinTimer?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.state.removeTask(id: taskId)
            self.state.isPinned = false
            self.collapse()
        }
        finishedPinTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.2, execute: item)
    }

    // MARK: - Dizzy recovery (triggered by BotEngine.slap via .botDizzy)

    private func handleDizzy() {
        let prevView = state.view
        state.stateOverride = .dizzy
        expand(to: .confused)
        confusedRecoveryTimer?.cancel()
        let recovery = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.state.stateOverride = nil
            if self.state.view == .confused {
                let fallback = self.state.tasks.isEmpty ? IslandView.empty : .overview
                self.state.view = (prevView == .confused) ? fallback : prevView
            }
            NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.happy)
        }
        confusedRecoveryTimer = recovery
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.3, execute: recovery)
    }

    // MARK: - Bot hit test (for slap trigger)

    private func isBotHit(_ windowPoint: CGPoint) -> Bool {
        let s = AppState.shared
        // Nothing to slap, hover or pick up where nothing is drawn. The drop
        // keeps its Mochi, and so keeps answering here; so does the compact
        // bar, which this never reaches anyway — a slap wants expanded.
        if s.hideCharacters && s.mode == .expanded
            && s.view != .upload && s.view != .uploading && s.view != .choose {
            return false
        }
        let panelH = window?.frame.height ?? Self.panelHeight
        let panelW = window?.frame.width  ?? Self.panelWidth
        let (islandW, fixedH) = islandSize(mode: s.mode, view: s.view,
                                            progress: s.uploadProgress, nw: notchW, nh: notchH,
                                            home: s.homeContent, player: s.homeShowsPlayer,
                                                                   large: s.largeIslandSize,
                                                                   attachments: s.replyAttachments.count,
                                                                   notice: s.replyNotice != nil,
                                bodyOverflow: s.messageBodyOverflow,
                                form: s.islandPlacement.form, tabSlots: s.tabSlots.count)
        // Chat view resizes dynamically — must match IslandContainer.chatPromptHeight
        let islandH: CGFloat
        if s.mode == .expanded && s.view == .prompt {
            let base: CGFloat = 240
            let perMsg: CGFloat = 40
            islandH = min(300, base + CGFloat(s.chatHistory.count) * perMsg)
        } else {
            islandH = fixedH
        }
        // Where the island actually is, which for one of the six names is still
        // the middle of the panel's top edge and for a dropped one is not.
        let island = (window as? IslandPanel)?.islandFrame(w: islandW, h: islandH)
            ?? CGRect(x: (panelW - islandW) / 2, y: panelH - islandH,
                      width: islandW, height: islandH)
        let (cx, cy, diameter, _) = botPosition(mode: s.mode, view: s.view,
                                                  islandW: islandW, islandH: islandH,
                                                  uploadProgress: s.uploadProgress, hasNotch: s.drawsInNotch,
                                                  home: s.homeContent, player: s.homeShowsPlayer,
                                                  tabMochiSlot: s.tabMochiSlot)
        let radius = (diameter / 0.6) / 2
        // botPosition cy is from the island's TOP; AppKit counts up from the
        // bottom, so the island's own top edge is what cy is measured off.
        let botX = island.minX + cx
        let botY = island.maxY - cy
        let dx = windowPoint.x - botX
        let dy = windowPoint.y - botY
        return dx*dx + dy*dy <= radius * radius
    }

    // MARK: - Notch detection (static)

    static func notchScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 }
    }

    static func screenGeometry(for screen: NSScreen) -> IslandScreenGeometry {
        let visibleMenuBarHeight = screen.frame.maxY - screen.visibleFrame.maxY
        // visibleFrame includes the menu bar only while it is visible. Keep a
        // small resting bar when menus auto-hide or the app is in full screen.
        let menuBarHeight = visibleMenuBarHeight > 0
            ? visibleMenuBarHeight : NSStatusBar.system.thickness
        return IslandScreenGeometry(
            screenWidth: screen.frame.width, safeAreaTop: screen.safeAreaInsets.top,
            auxiliaryLeftWidth: screen.auxiliaryTopLeftArea?.width,
            auxiliaryRightWidth: screen.auxiliaryTopRightArea?.width,
            menuBarHeight: menuBarHeight,
            notchHeightOverride: AppState.shared.notchDisplayHeight,
            plainHeightOverride: AppState.shared.plainDisplayHeight
        )
    }

    nonisolated func cleanup() {
        // Called explicitly before release if needed
    }
}

// MARK: - IslandPanel

final class IslandPanel: NSPanel {
    var notchWidth:  CGFloat = IslandConst.notchWidth
    var notchHeight: CGFloat = IslandConst.notchHeight


    override var canBecomeKey:  Bool { true }
    override var canBecomeMain: Bool { false }

    /// Allow panel to sit in the menu bar / notch area — don't let macOS push it down.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }

    func currentIslandFrame(nw: CGFloat, nh: CGFloat) -> CGRect {
        let s = AppState.shared
        let (w, fixedH) = islandSize(mode: s.mode, view: s.view,
                                      progress: s.uploadProgress, nw: nw, nh: nh,
                                      home: s.homeContent, player: s.homeShowsPlayer,
                                                             large: s.largeIslandSize,
                                                             attachments: s.replyAttachments.count,
                                                             notice: s.replyNotice != nil,
                                bodyOverflow: s.messageBodyOverflow,
                                form: s.islandPlacement.form, tabSlots: s.tabSlots.count)
        let h: CGFloat
        if s.mode == .expanded && s.view == .prompt {
            let base: CGFloat = 240
            let perMsg: CGFloat = 40
            h = min(300, base + CGFloat(s.chatHistory.count) * perMsg)
        } else {
            h = fixedH
        }
        return islandFrame(w: w, h: h)
    }

    /// An island of this size, placed by the anchor, in AppKit panel coordinates.
    ///
    /// `IslandAnchor` counts y down from the panel's top, because it is the same
    /// arithmetic the web port runs; AppKit counts up from the bottom. The one
    /// flip lives here rather than in three ports of the rules.
    func islandFrame(w: CGFloat, h: CGFloat) -> CGRect {
        // The same placement the drawing reads, so what is drawn is what is hit.
        let o = AppState.shared.islandPlacement.origin(w: w, h: h)
        return CGRect(x: o.x, y: frame.height - o.y - h, width: w, height: h)
    }

    /// The island plus whatever is hung off its edges — what the pointer can hit.
    ///
    /// Only click-through uses this. Hover stays on the island rect, so the
    /// pointer resting on a button does not open the island: being able to
    /// reach a pill without opening anything is the whole point of the ring.
    func currentChromeFrame(nw: CGFloat, nh: CGFloat) -> CGRect {
        let s = AppState.shared
        let island = currentIslandFrame(nw: nw, nh: nh)
        let visible = IslandEdgeLayout.visible(s.drawnEdgeButtons, expanded: s.mode == .expanded)
        return IslandEdgeLayout.chromeFrame(
            islandFrame: island,
            placed: s.islandPlacement.placed(visible, islandSize: island.size))
    }
}

// MARK: - Ghost bot view (animated scale-in on appear)

struct GhostBotView: View {
    let canvasSize: CGFloat
    @State private var scale: CGFloat = 0.35

    var body: some View {
        BotCanvasView(state: AppState.shared)
            .frame(width: canvasSize, height: canvasSize)
            .scaleEffect(scale)
            .onAppear {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.55)) {
                    scale = 1.0
                }
            }
    }
}

// MARK: - Notification names

extension Notification.Name {
    /// Puts the screen on the island away — the site, the ChatGPT page: its
    /// close button, or Escape. Named for the site because that is what posted
    /// it first, and the id is what already ships.
    static let closeNotchSite = Notification.Name("notchBuddy.closeNotchSite")

    /// Somebody put the cursor in a field inside the island. Posted before the
    /// focus is requested, so the panel is key in time to receive the keys.
    static let islandWantsKeyboard = Notification.Name("islandWantsKeyboard")
    /// The card being written on waits for the pointer again, as it did when it
    /// opened: somebody was picked on it, or its words were all taken back.
    static let islandAwaitsPointer = Notification.Name("notchBuddy.islandAwaitsPointer")

    static let triggerEmote     = Notification.Name("notchBuddy.triggerEmote")
    /// The island was put somewhere else — dragged there, or picked from the
    /// list in Settings. The controller places the panel again.
    static let islandPositionChanged = Notification.Name("notchBuddy.islandPositionChanged")
    /// Which displays the island may be on changed — the mode, or the displays
    /// ticked for it. The app delegate puts the islands where they now belong.
    static let islandDisplaysChanged = Notification.Name("notchBuddy.islandDisplaysChanged")

    static let triggerSlap      = Notification.Name("notchBuddy.triggerSlap")
    static let botDizzy         = Notification.Name("notchBuddy.botDizzy")
    static let botGreet         = Notification.Name("notchBuddy.botGreet")
    static let botBlink         = Notification.Name("notchBuddy.botBlink")
    static let botSetTgEs       = Notification.Name("notchBuddy.botSetTgEs")
    static let botGulp          = Notification.Name("notchBuddy.botGulp")
    static let botMorphTo       = Notification.Name("notchBuddy.botMorphTo")
    static let islandAction     = Notification.Name("notchBuddy.islandAction")
    static let islandCollapse   = Notification.Name("notchBuddy.islandCollapse")
    /// The header's X: close now, past a reply in progress. See `dismiss()`.
    static let islandDismiss    = Notification.Name("notchBuddy.islandDismiss")
    static let openFullSettings = Notification.Name("notchBuddy.openFullSettings")
    static let hookReveal       = Notification.Name("notchBuddy.hookReveal")
    static let musicReveal      = Notification.Name("notchBuddy.musicReveal")
    // Greeting ↔ IslandWindowController
    static let greetComplete    = Notification.Name("notchBuddy.greetComplete")
    static let greetingInterrupt = Notification.Name("notchBuddy.greetingInterrupt")
}

// MARK: - islandSize (takes real notch dimensions)

func islandSize(mode: IslandMode, view: IslandView,
                progress: Double = 0,
                nw: CGFloat = IslandConst.notchWidth,
                nh: CGFloat = IslandConst.notchHeight,
                home: HomeContent = .automatic,
                player: Bool = false,
                large: CGSize = IslandConst.defaultLargeSize,
                attachments: Int = 0,
                notice: Bool = false,
                bodyOverflow: CGFloat = 0,
                form: IslandAnchor.Form = .bar,
                tabSlots: Int = IslandTabLayout.defaultSlots) -> (CGFloat, CGFloat) {
    switch mode {
    // Docked against a side, the resting island stands up as a tab as tall as
    // what it holds, and hides as a strip along the edge — OpenBot's dock, and
    // the notch's own idea of folding into the bezel turned on its side.
    case .hidden where form == .tab:
        return (4, IslandTabLayout.height(slots: tabSlots))
    case .compact where form == .tab:
        let tab = IslandTabLayout.size(slots: tabSlots)
        return (tab.width, tab.height)
    case .hidden:   return (nw, nh)
    case .compact:  return (nw + 160, nh)
    case .expanded:
        let twin = view.layoutTwin(home: home, player: player)
        let layout = IslandConst.viewLayouts[twin]!
        // A reply card with files on it, or with a message too long for its two
        // lines, is the one non-chat view that is not its table height. Asked
        // here so every caller of islandSize gets the same answer without
        // knowing why. Home counts: it holds the same card, and `bodyOverflow`
        // is already zero unless it is actually showing a message.
        // Writing to one person is the same card going the other way, grown
        // by what is typed rather than by what arrived.
        if twin.isJarvis || twin == .newYear { return (layout.width, layout.height + bodyOverflow) }
        if twin == .message || twin == .direct
            || (twin == .overview && (attachments > 0 || bodyOverflow > 0)) {
            return (layout.width,
                    IslandView.messageHeight(attachmentCount: attachments, notice: notice,
                                             bodyOverflow: bodyOverflow))
        }
        switch layout.sizeClass {
        case .standard: return (layout.width, layout.height)
        case .large:    return (max(layout.width, large.width),
                                max(layout.height, large.height))
        }
    }
}

#if DEBUG
/// How smooth an opening is, measured: every frame of the first 0.7 s after
/// the island starts to grow, from the panel's own display link, into
/// `island-frames.log`. A frame that took more than one and a half refresh
/// intervals is a stutter the eye sees.
@MainActor
final class IslandFrameProbe: NSObject {
    static let shared = IslandFrameProbe()
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var started: CFTimeInterval = 0
    private var gaps: [Double] = []
    private var label = ""

    func begin(_ label: String, on view: NSView?) {
        guard let view else { return }
        link?.invalidate()
        self.label = label
        gaps = []; last = 0; started = CACurrentMediaTime()
        let l = view.displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        if last > 0 { gaps.append((now - last) * 1000) }
        last = now
        guard CACurrentMediaTime() - started > 0.7 else { return }
        l.invalidate(); link = nil
        let refresh = (l.targetTimestamp - l.timestamp) * 1000
        let slow = gaps.filter { $0 > refresh * 1.5 }
        let worst = gaps.max() ?? 0
        appendAppLog("island-frames.log", String(format: "%@ frames=%d refresh=%.1fms dropped=%d worst=%.1fms gaps=%@",
            label, gaps.count, refresh, slow.count, worst,
            gaps.map { String(format: "%.0f", $0) }.joined(separator: ",")))
    }
}

extension IslandWindowController {
    /// `island=open` in the ring preview: what a click on the closed island does.
    func debugClickOpen() {
        if fsm.state == .home { expand(to: landingView()) } else { fsm.click() }
    }

    /// Walks a pretend pointer along `spec` — "x,y,ms;x,y,ms;…" in global
    /// AppKit points, each held that long — from `NOTCHY_SIMULATE_POINTER`.
    /// "x,y,ms,c" clicks the island once it is there, and "x,y,ms,s" the
    /// resting copy on that display, if that is what is there.
    ///
    /// The live island goes to the display the pointer is on, so what it looks
    /// like on the way can only be seen with a pointer going back and forth
    /// between two displays, faster than a hand can be told to.
    func simulatePointer(_ spec: String) {
        var at = 0.0
        for step in spec.split(separator: ";") {
            let parts = step.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let n = parts.prefix(3).compactMap(Double.init)
            guard n.count == 3 else { continue }
            let clicks = parts.last == "c", summons = parts.last == "s"
            DispatchQueue.main.asyncAfter(deadline: .now() + at) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.simulatedPointer = NSPoint(x: n[0], y: n[1])
                    if clicks { self.debugClickOpen() }
                    if summons, let there = NSScreen.screens.first(where: {
                        IslandDisplays.pointer(self.pointer, isOn: $0.frame) && !self.isOn($0)
                    }) { AppDelegate.shared?.summonIsland(to: there) }
                }
            }
            at += n[2] / 1000
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + at) { [weak self] in
            MainActor.assumeIsolated { self?.simulatedPointer = nil }
        }
    }

    /// `drop=` in the ring preview: files let go of over the island, through
    /// the same two calls a real drag makes.
    func debugDrop(_ urls: [URL]) {
        dropView?.onDragEntered?(.zero)
        dropView?.onFilesDropped?(urls)
    }
}
#endif
