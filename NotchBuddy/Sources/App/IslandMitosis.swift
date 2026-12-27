import AppKit
import SwiftUI

/// ⌥ held while the island is carried makes a second one, there and then.
///
/// The island in the hand parts in two: one half goes back to where it was
/// picked up, the other stays under the pointer, to be put down on a display
/// that has none. Let ⌥ go and the half at home flies back into the hand.
/// There is never more than one on a display, so a copy let go where there is
/// one already goes home too.
///
/// This owns what is true of a carry on a Mac with several displays — whether
/// it is split, where a copy may land — and what is drawn around it. The window
/// controller owns the island itself and asks.
@MainActor
final class IslandMitosis {
    /// What letting go here does.
    enum Release { case move, duplicate, goHome }

    /// The display whose resting island is the half left behind. The live
    /// island is in the hand, so its own display would otherwise be empty.
    private(set) var splitHome: NSScreen?
    private(set) var isSplit = false
    /// The island is on its way home after a drop that could not land.
    private(set) var isGoingHome = false

    /// The island must not be sent to another display behind a copy's back.
    var holdsIsland: Bool { isSplit || isGoingHome }

    /// The copy is over a display that cannot take it: it is drawn faded.
    private(set) var isStray = false

    /// The walkthrough is up, with words of its own: no note about ⌥.
    var quiet = false

    /// The carried island's own rectangle, AppKit screen coordinates.
    var hand: @MainActor () -> CGRect = { .zero }
    /// Both halves feel the neck snap: the live island's jolt.
    var kick: @MainActor () -> Void = {}

    private let overlay = IslandCarryOverlay()
    private var displays: [(screen: NSScreen, key: String)] = []
    private var frames: [CGRect] = []
    private var origin: (screen: NSScreen, key: String)?
    /// The displays with no Notchy on them.
    private var targets: Set<String> = []
    /// Which flight a completion belongs to: a newer one makes it stale.
    private var generation = 0
    private var landing: (@MainActor () -> Void)?

    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // MARK: – A carry

    func lifted(from key: String?) {
        finish()
        ended()
        displays = IslandDisplays.attached()
        origin = displays.first { $0.key == key }
        guard displays.count > 1, let origin else {
            ended()
            return
        }
        let state = AppState.shared
        let keys = displays.map(\.key)
        targets = Set(keys).subtracting(IslandDisplays.occupied(
            keys: keys, mode: state.islandDisplayMode, selection: state.displaySelection, origin: origin.key))
        frames = displays.map(\.screen.frame)
        overlay.open(over: displays)
    }

    /// Every frame of a carry. Answers whether the island can be put down on
    /// this display, which is whether its drop zones should show.
    func carrying(over screen: NSScreen?, option: Bool) -> Bool {
        guard origin != nil, !displays.isEmpty else { return true }
        if option, !isSplit, !targets.isEmpty { split() }
        if !option, isSplit { fuseIntoHand() }

        let over = key(of: screen)
        let can = over.map(targets.contains) ?? false
        isStray = isSplit && !can && overlay.model.flight == nil
        let hint: IslandCarryOverlayModel.Hint?
        if quiet || overlay.model.flight != nil {
            // Out of the way of the halves, which part right where it is.
            hint = nil
        } else if isSplit {
            hint = can ? .here : .elsewhere
        } else if targets.isEmpty {
            hint = option ? .everywhere : nil
        } else {
            hint = .hold
        }
        overlay.model.update(open: isSplit ? targets : [], hot: isSplit && can ? over : nil,
                             hint: hint, hand: hand())
        return !isSplit || can
    }

    /// The drop zones came back to the front.
    func raise() { overlay.raise() }

    /// Let go over `screen`.
    func release(over screen: NSScreen?) -> Release {
        guard isSplit else { return .move }
        guard let over = key(of: screen), targets.contains(over) else { return .goHome }
        // The half may still be on its way back: it is there now, so the copy
        // is put down beside an island that is already standing.
        finish()
        splitHome = origin?.screen
        AppDelegate.shared?.refreshIslands()
        return .duplicate
    }

    /// The carry is over and the choice of displays says it all.
    func ended() {
        generation += 1
        landing = nil
        isSplit = false
        isStray = false
        isGoingHome = false
        splitHome = nil
        origin = nil
        targets = []
        displays = []
        overlay.close()
    }

    /// There is a second island standing at `home` already, for the one about to
    /// fly there to join: the walkthrough putting away the copy it made.
    func meet(on home: NSScreen) {
        isSplit = true
        splitHome = home
    }

    // MARK: – The motions

    private func split() {
        guard let origin else { return }
        isSplit = true
        SoundEngine.shared.play("pop")
        appendAppLog("island.log", "split off \(origin.key)")
        fly(.split, duration: IslandMitosisMotion.splitDuration, home: origin.screen) { [weak self] in
            guard let self, self.isSplit else { return }
            self.splitHome = self.origin?.screen
            AppDelegate.shared?.refreshIslands()
        }
        let mine = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + IslandMitosisMotion.snapAt) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == mine, self.isSplit else { return }
                self.kick()
            }
        }
    }

    private func fuseIntoHand() {
        guard let origin else { return }
        isSplit = false
        // Drawn by the flight from here on.
        fly(.intoHand, duration: IslandMitosisMotion.intoHandDuration, home: origin.screen) { [weak self] in
            self?.kick()
        }
        splitHome = nil
        AppDelegate.shared?.refreshIslands()
        appendAppLog("island.log", "fused back into the hand")
    }

    /// What was in the hand, at `from`, flies back to where it was picked up.
    /// The caller hides the live island meanwhile, and shows it in `then`.
    func goHome(from: CGRect, to screen: NSScreen, then: @escaping @MainActor () -> Void) {
        let joins = isSplit
        if joins {
            finish()
            splitHome = screen
        }
        isSplit = false
        isStray = false
        isGoingHome = true
        // With one display a carry opens nothing to draw on (`lifted`), and the
        // way back went by unseen: the island was here, and then it was there.
        if displays.isEmpty {
            displays = IslandDisplays.attached()
            overlay.open(over: displays)
        }
        overlay.model.update(open: [], hot: nil, hint: nil, hand: .zero)
        fly(.homeward, duration: IslandMitosisMotion.homewardDuration, home: screen,
            hand: { from }, joins: joins) { [weak self] in
            guard let self else { return }
            self.isGoingHome = false
            self.splitHome = nil
            then()
            // A moment longer under the island that takes over, so there is
            // never a frame with neither.
            let mine = self.generation
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.generation == mine else { return }
                    self.ended()
                }
            }
        }
    }

    /// A display was plugged in, unplugged or moved. Announced many times a
    /// second while a display's brightness changes, so only a real change is
    /// one.
    func displaysChanged() {
        guard let origin, !isGoingHome else { return }
        let now = IslandDisplays.attached()
        guard now.map(\.key) != displays.map(\.key)
                || now.map(\.screen.frame) != frames else { return }
        let wasSplit = isSplit
        lifted(from: origin.key)
        // Still two of them, if the display the other half is on is still here.
        guard wasSplit, let home = self.origin else { return }
        isSplit = true
        splitHome = home.screen
    }

    private func fly(_ kind: IslandCarryOverlayModel.Flight.Kind, duration: Double, home: NSScreen,
                     hand: (@MainActor () -> CGRect)? = nil, joins: Bool = true,
                     then: @escaping @MainActor () -> Void) {
        generation += 1
        let mine = generation
        guard !reduceMotion else {
            overlay.model.flight = nil
            then()
            return
        }
        let (frame, layout) = IslandReplicaController.resting(on: home)
        let resting = IslandReplicaModel(), carried = IslandReplicaModel()
        resting.update(layout)
        // As it is carried, a bar or stood up as a tab: out in the open,
        // against nothing.
        let form = AppState.shared.islandPlacement.form
        let metrics = IslandWindowController.metrics(for: layout.geometry)
        var held = layout
        held.form = form
        held.square = nil
        held.hug = nil
        held.inNotch = false
        held.footprint = form == .tab ? metrics.tab : metrics.rest
        carried.update(held)
        landing = then
        overlay.model.flight = .init(
            kind: kind, start: Date(), duration: duration, hand: hand ?? self.hand, home: frame,
            square: layout.square, joins: joins, carried: carried, resting: resting, isTab: layout.form == .tab,
            turns: form != layout.form)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == mine else { return }
                self.landing = nil
                then()
                // Gone a frame later, under the island that is there by now.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                    MainActor.assumeIsolated {
                        guard self.generation == mine else { return }
                        self.overlay.model.flight = nil
                    }
                }
            }
        }
    }

    /// Whatever is in the air has landed.
    private func finish() {
        generation += 1
        overlay.model.flight = nil
        let then = landing
        landing = nil
        then?()
    }

    private func key(of screen: NSScreen?) -> String? {
        guard let id = screen.flatMap({ IslandDisplays.runtimeID(for: $0) }) else { return nil }
        return displays.first { IslandDisplays.runtimeID(for: $0.screen) == id }?.key
    }
}

// MARK: - Choosing, from the island

extension AppState {
    /// Writes both halves of the choice of displays as one change.
    ///
    /// Each half posts its own notification, and between the two the island
    /// would be sent where neither the old choice nor the new one puts it.
    @MainActor
    func chooseDisplays(_ choice: (mode: IslandDisplays.Mode, selection: Set<String>)) {
        guard let app = AppDelegate.shared else {
            displaySelection = choice.selection
            islandDisplayMode = choice.mode
            return
        }
        app.asOneRefresh {
            if choice.selection != displaySelection { displaySelection = choice.selection }
            if choice.mode != islandDisplayMode { islandDisplayMode = choice.mode }
        }
    }
}
