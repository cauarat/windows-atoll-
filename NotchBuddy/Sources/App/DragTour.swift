import AppKit
import Combine
import SwiftUI

/// "Take me anywhere", shown on the user's own displays with the real island.
///
/// A made-up pointer picks the island up and carries it through what
/// `DragTourScript` says, by the same calls a hand makes: the zones, the tab a
/// side turns the island into and the landings are the ones the user gets, not
/// a film of them. A step is shown whole: a press on the island in the middle of
/// one is left unanswered, and only the buttons under the words cut it short.
/// Once all of it has been shown the island is the user's to try, and the last
/// step is their own from the start.
///
/// It moves things that are the user's: where the island sits, and on which
/// displays. Those are borrowed: written down before the first step and put
/// back at the end, or at the next launch if the app never got there. The one
/// thing kept is a place the user put the island themselves.
@MainActor
final class DragTour: NSObject, ObservableObject {
    static private(set) var current: DragTour?

    enum Phase: Equatable {
        /// The island is on its way to where the step begins.
        case placing
        case playing
        /// All of the step has been shown: it waits for "Next".
        case shown
        /// The last step: waiting for the user to do it.
        case waiting
        case done
        /// On its way home, with the words already gone.
        case closing
    }

    /// It ended with somebody there: finished, or skipped.
    private var isAnswered = false
    @Published private(set) var phase: Phase = .placing {
        didSet { calledSince = takes ? calledSince ?? Date() : nil }
    }
    @Published private(set) var step: DragTourStep
    @Published private(set) var isPaused = false
    /// The step's second line is up.
    @Published private(set) var says = false
    let steps: [DragTourStep]
    let progress = DragTourProgress()

    /// The controller asks before every pointer and every card: while this is
    /// true the island is the walkthrough's and answers to nothing else.
    private(set) var holdsIsland = true

    private unowned let controller: IslandWindowController
    private let home: String
    private var state: AppState { AppState.shared }
    private let caption = DragTourCaption()
    private let ghost = DragTourGhost()
    private var light: DragTourLight { .shared }
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0

    // The step being played
    private var beats: [DragTourScript.Beat] = []
    private var beat = 0
    private var begun = false
    private var elapsed = 0.0
    private var duration = 0.0
    private var pointer = CGPoint.zero
    private var from = CGPoint.zero
    private var target = CGPoint.zero
    private var pressing = false
    /// Whether this step has asked for the island to be put where it begins.
    private var placed = false
    /// How long the island has been still, and how long nobody has done anything.
    private var stillFor = 0.0
    private var idleFor = 0.0
    /// How long it has been shown, or done.
    private var since = 0.0
    private var progressWait = 0.0

    /// The island answers a hand: nothing is being shown on it.
    var takes: Bool { phase == .shown || phase == .waiting || phase == .done }
    /// Since when the button to go on has been asking to be pressed.
    private(set) var calledSince: Date?

    /// The displays as they were: another set of them is another walkthrough.
    private let desk: [String: CGRect]

    // MARK: – Beginning and ending

    /// Begins on the display the island is on. Does nothing while a card has
    /// something half-written on it, or the island is switched off.
    @discardableResult
    static func start(on controller: IslandWindowController) -> Bool {
        guard current == nil, controller.tourMayStart, let home = controller.currentScreenKey,
              IslandDisplays.attached().contains(where: { $0.key == home }) else { return false }
        let tour = DragTour(controller: controller, home: home)
        current = tour
        controller.tour = tour
        tour.begin()
        return true
    }

    private init(controller: IslandWindowController, home: String) {
        self.controller = controller
        self.home = home
        let attached = IslandDisplays.attached()
        steps = DragTourScript.steps(displays: attached.count)
        step = .side
        desk = Self.desk(attached)
        super.init()
    }

    private static func desk(_ displays: [(screen: NSScreen, key: String)]) -> [String: CGRect] {
        Dictionary(displays.map { ($0.key, $0.screen.frame) }, uniquingKeysWith: { a, _ in a })
    }

    private var homeScreen: NSScreen? { IslandDisplays.attached().first { $0.key == home }?.screen }

    private func begin() {
        guard let screen = homeScreen, let stage = stage() else { return abort() }
        borrow()
        ghost.open(over: IslandDisplays.attached().map(\.screen))
        caption.open(tour: self, on: screen, top: stage.captionTop)
        pointer = DragTourScript.point(.rest, island: .zero, isTab: false, stage: stage)
        let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        appendAppLog("island.log", "walkthrough begun on \(home)")
        go(to: steps[0])
    }

    /// Finish, Skip all, or nobody there any more: the island goes back to
    /// where it was, unless the user has put it somewhere since.
    func end(nobody: Bool = false) {
        guard phase != .closing else { return }
        isAnswered = !nobody
        appendAppLog("island.log", "walkthrough ended at step \(step.rawValue + 1), \(phase)")
        caption.close()
        ghost.fade()
        light.set(false)
        phase = .closing
        isPaused = false
        placed = false
        stillFor = 0
        guard holdsIsland else { return close() }
        // In the user's own hand it is theirs to put down first.
        if kept != nil, !controller.tourIsCarrying { close() }
    }

    /// The island was switched off, or the displays are not the ones this
    /// began on: everything back at once, with no flight.
    func abort() {
        appendAppLog("island.log", "walkthrough given up")
        controller.tourLetGo()
        close()
    }

    private func close() {
        phase = .closing
        link?.invalidate()
        link = nil
        caption.close()
        ghost.close()
        light.set(false)
        giveBack()
        if Self.current === self { Self.current = nil }
        controller.tourEnded(answered: isAnswered)
    }

    func displaysChanged() {
        guard Self.desk(IslandDisplays.attached()) != desk else { return }
        abort()
    }

    // MARK: – What is borrowed

    private struct Borrowed: Codable {
        var mode: String
        var selection: [String]
        var positions: [String: String]
    }

    private static let borrowedKey = "dragTourBorrowed"
    private var borrowed: Borrowed?
    /// Where the user put the island with their own hand, if nothing has moved
    /// it since.
    private struct Kept {
        /// Where it is now, and every place they gave it on the way.
        var key: String
        var places: [String: String]
        /// They held ⌥ and made two of it: both stay.
        var copied: Bool
    }
    private var kept: Kept?

    /// There are two of it, one on each display: the demonstration's doing, or
    /// the user's.
    private var isTwinned: Bool { holdsIsland && desk.count > 1 && state.islandDisplayMode != .cursor }

    private func borrow() {
        guard borrowed == nil else { return }
        let mine = Borrowed(mode: state.islandDisplayMode.rawValue, selection: Array(state.displaySelection),
                            positions: state.islandPositions)
        borrowed = mine
        kept = nil
        if let data = try? JSONEncoder().encode(mine) { UserDefaults.standard.set(data, forKey: Self.borrowedKey) }
        holdsIsland = true
        // One Notchy for as long as it lasts: with a copy resting on every
        // display, one carried across would arrive where there is one already.
        if desk.count > 1 { state.chooseDisplays((.cursor, state.displaySelection)) }
    }

    private func giveBack() {
        guard let mine = borrowed else { return }
        borrowed = nil
        holdsIsland = false
        var positions = mine.positions
        let mode = IslandDisplays.Mode(rawValue: mine.mode) ?? .cursor
        var choice = (mode: mode, selection: Set(mine.selection))
        if let kept {
            positions.merge(kept.places) { $1 }
            let keys = IslandDisplays.attached().map(\.key)
            choice = kept.copied
                ? IslandDisplays.with(
                    IslandDisplays.shown(keys: keys, mode: state.islandDisplayMode, selection: state.displaySelection),
                    mode: mode, selection: choice.selection, keys: keys)
                : IslandDisplays.afterDrop(
                    mode: mode, selection: choice.selection, keys: keys, origin: home, target: kept.key)
        }
        kept = nil
        if state.islandPositions != positions { state.islandPositions = positions }
        UserDefaults.standard.removeObject(forKey: Self.borrowedKey)
        state.chooseDisplays(choice)
    }

    /// Before the island is made: a walkthrough the app did not live to finish
    /// left the user's own settings written down.
    static func recover() {
        let ud = UserDefaults.standard
        guard let data = ud.data(forKey: borrowedKey) else { return }
        ud.removeObject(forKey: borrowedKey)
        guard let mine = try? JSONDecoder().decode(Borrowed.self, from: data),
              let mode = IslandDisplays.Mode(rawValue: mine.mode) else { return }
        let state = AppState.shared
        state.displaySelection = Set(mine.selection)
        state.islandDisplayMode = mode
        state.islandPositions = mine.positions
        appendAppLog("island.log", "walkthrough settings put back")
    }

    // MARK: – The buttons

    var isFirst: Bool { step == steps.first }
    var isLast: Bool { step == steps.last }

    func next() {
        guard let i = steps.firstIndex(of: step) else { return }
        isLast ? end() : go(to: steps[i + 1])
    }

    func back() {
        guard let i = steps.firstIndex(of: step), i > 0 else { return }
        go(to: steps[i - 1])
    }

    /// Pause and carry on, or the same step again once it has been shown. From
    /// the end it is the whole of it again.
    func hold() {
        idleFor = 0
        switch phase {
        case .playing, .placing: isPaused.toggle()
        case .shown:             go(to: step)
        case .done:              go(to: steps[0])
        case .waiting, .closing: break
        }
    }

    private func go(to next: DragTourStep) {
        guard phase != .closing else { return }
        borrow()
        step = next
        phase = .placing
        isPaused = false
        says = false
        beats = DragTourScript.beats(of: next)
        beat = 0
        begun = false
        elapsed = 0
        pressing = false
        placed = false
        stillFor = 0
        idleFor = 0
        since = 0
        progress.fraction = 0
        ghost.key(nil)
        light.set(false)
        ghost.pointer(visible: next != .yours)
    }

    // MARK: – What the controller says

    /// A real press landed on the island, with nothing being shown on it.
    func handTook() {
        idleFor = 0
        light.set(false)
    }

    /// The press went nowhere, or was given up on: still theirs to do.
    func returned() {
        guard phase == .waiting else { return }
        light.set(true)
    }

    /// Where Mochi looks: at the pointer coming for him, or at the real one.
    var lookedAt: CGPoint? { phase == .playing || phase == .placing ? pointer : nil }

    /// The panel that catches a press on the island while it is being shown
    /// around: the island is drawn by windows that let the mouse through.
    var hand: NSWindow? { ghost.hand }

    func dropped(on key: String, at position: String, byHand: Bool, copied: Bool = false) {
        guard holdsIsland, byHand else { return }
        var now = kept ?? Kept(key: key, places: [:], copied: false)
        now.key = key
        now.places[key] = position
        now.copied = now.copied || copied
        kept = now
        idleFor = 0
        guard phase == .waiting else { return }
        // One more of it on another display is more than was asked for.
        if IslandAnchor.isDock(position) || copied {
            phase = .done
            since = 0
            progress.fraction = 1
        } else {
            says = IslandAnchor.isFree(position)
            light.set(true)
        }
    }

    // MARK: – Every frame

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastTick == 0 ? 0 : min(max(now - lastTick, 0), 0.05)
        lastTick = now
        step(by: dt)
    }

    private func step(by dt: Double) {
        stillFor = controller.tourIsStill ? stillFor + dt : 0
        switch phase {
        case .placing where !isPaused: place()
        case .playing where !isPaused: play(dt)
        case .closing:
            goHome()
        case .done:
            finish(dt)
        case .placing, .playing, .shown, .waiting:
            idleFor = controller.tourIsCarrying && !pressing ? 0 : idleFor + dt
            // Walked away from: not left standing over the screen all day.
            if idleFor > (isPaused || phase == .shown ? 180 : 90) { return end(nobody: true) }
            if phase == .shown, !DragTourScript.waitsForNext {
                since += dt
                if since > 1.2, !controller.tourIsCarrying { next() }
            }
        }
        // Over, in the middle of this one.
        guard link != nil else { return }
        ghost.move(to: pointer, pressed: pressing)
        ghost.follow(hand: controller.tourSimulates ? controller.tourBody : nil, isTab: controller.tourIsTab)
        ghost.step(by: dt)
        light.beat()
    }

    /// Puts the island where the step begins, and waits for it to be there.
    private func place() {
        guard let screen = homeScreen, let stage = stage() else { return abort() }
        if !placed {
            guard !controller.tourIsFlying else { return }
            stillFor = 0
            kept = nil
            guard !isTwinned else { return controller.tourJoin(on: home) }
            placed = true
            // A pointer left on the other display begins again at rest.
            if step != .display, !stage.home.frame.contains(pointer) {
                pointer = DragTourScript.point(.rest, island: .zero, isTab: false, stage: stage)
            }
            controller.tourPlace(on: home, at: position(of: DragTourScript.start(of: step), on: screen, stage: stage))
            return
        }
        guard stillFor > 0.25 else { return }
        if step == .yours {
            phase = .waiting
            light.set(true)
        } else {
            phase = .playing
        }
    }

    private func position(of start: DragTourScript.Start, on screen: NSScreen, stage: DragTourScript.Stage) -> String {
        guard start == .right else { return IslandAnchor.defaultPosition }
        let now = state.position(for: home)
        if IslandAnchor.parseDock(now)?.side == .right { return now }
        let p = DragTourScript.point(.rightEnd, island: .zero, isTab: true, stage: stage)
        let (size, work) = IslandWindowController.layout(of: screen)
        let local = CGPoint(x: p.x - screen.frame.minX, y: screen.frame.maxY - p.y)
        return IslandAnchor.dropPosition(
            pointer: local, centre: local, screen: size, work: work,
            metrics: IslandWindowController.metrics(for: IslandWindowController.screenGeometry(for: screen)), rules: .mac)
    }

    private func play(_ dt: Double) {
        idleFor = 0
        guard beats.indices.contains(beat) else { return shown() }
        let b = beats[beat]
        if !begun {
            // Nothing is reached for before it has come to rest.
            if b.press, !pressing, stillFor < 0.12 { return }
            guard start(b) else { return }
        }
        elapsed += dt
        let t = duration > 0 ? min(1, elapsed / duration) : 1
        pointer = DragTourScript.path(from: from, to: target, arc: b.arc, at: t)
        if pressing { controller.tourMove(to: pointer) }

        progressWait -= dt
        if progressWait <= 0 {
            progressWait = 1 / 30
            let before = beats[..<beat].reduce(0) { $0 + $1.seconds }
            progress.fraction = min(1, (before + b.seconds * t) / DragTourScript.length(of: step))
        }
        if t >= 1 {
            beat += 1
            begun = false
        }
    }

    /// Nothing of the step is left to show.
    private func shown() {
        pressing = false
        since = 0
        progress.fraction = 1
        ghost.pointer(visible: false)
        ghost.key(nil)
        phase = .shown
    }

    private func start(_ b: DragTourScript.Beat) -> Bool {
        guard let stage = stage() else { abort(); return false }
        begun = true
        elapsed = 0
        from = pointer
        target = b.to.map {
            DragTourScript.point($0, island: controller.islandScreenFrame() ?? .zero,
                                 isTab: controller.tourIsTab, stage: stage)
        } ?? pointer
        duration = DragTourScript.seconds(b, distance: hypot(target.x - from.x, target.y - from.y))
        if b.says { says = true }
        if let key = b.key { ghost.key(key, on: step == .twin ? .option : .escape) }
        if b.cancels {
            pressing = false
            controller.tourEscape()
        } else if b.press, !pressing {
            pressing = true
            kept = nil
            controller.tourPress(at: pointer)
        } else if !b.press, pressing {
            pressing = false
            controller.tourRelease()
        }
        // After the press, which begins with nothing else held.
        controller.tourOption(b.option)
        return true
    }

    /// The island is where the user put it. The rest of their settings come
    /// back as it settles, with the words still up; the words go on their own.
    private func finish(_ dt: Double) {
        let before = since
        since += dt
        if before < 0.18, since >= 0.18, let island = controller.islandScreenFrame() {
            SoundEngine.shared.play("proud")
            ghost.confetti(from: CGPoint(x: island.midX, y: island.midY))
        }
        if holdsIsland, since > 0.7, controller.tourIsStill {
            giveBack()
            controller.tourGaveBack()
        }
        if since > (NewYear.shared.followsTour ? NewYearRules.lastWords : 10) { end() }
    }

    private func goHome() {
        if controller.tourIsCarrying, !controller.tourSimulates {
            // The user has it: their drop decides.
            placed = false
            return
        }
        if kept != nil {
            if controller.tourIsStill { close() }
            return
        }
        if !placed {
            guard !controller.tourIsFlying else { return }
            stillFor = 0
            guard !isTwinned else { return controller.tourJoin(on: home) }
            placed = true
            controller.tourPlace(on: home, at: borrowed?.positions[home] ?? state.islandPosition)
            return
        }
        if stillFor > 0.1 { close() }
    }

    // MARK: – The desk

    private func stage() -> DragTourScript.Stage? {
        let attached = IslandDisplays.attached()
        guard let here = attached.first(where: { $0.key == home })?.screen else { return nil }
        func display(_ s: NSScreen) -> DragTourScript.Stage.Display { .init(frame: s.frame, work: s.visibleFrame) }
        let rest = IslandWindowController.metrics(for: IslandWindowController.screenGeometry(for: here)).rest
        // Above the place to land at the bottom of the display.
        let bottom = here.visibleFrame.minY + rest.height + IslandAnchor.magnet + 14
        return .init(home: display(here), others: attached.filter { $0.key != home }.map { display($0.screen) },
                     captionTop: bottom + DragTourCaption.size.height)
    }
}

/// How far into the step it is. Its own object: it changes thirty times a
/// second, and only the thin bar over the words draws it.
@MainActor
final class DragTourProgress: ObservableObject {
    @Published var fraction = 0.0
}
