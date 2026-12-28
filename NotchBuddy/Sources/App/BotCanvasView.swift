import SwiftUI

/// SwiftUI wrapper: TimelineView drives a Canvas that calls BotEngine.draw().
/// Uses a shared engine per-task; the main bot uses AppState's shared engine.
struct BotCanvasView: View {
    @ObservedObject var state: AppState
    var particleOverhang: CGFloat = 0

    /// Stop the ticker, not just the drawing. Set when the characters are
    /// hidden: the view stays mounted so the spring still has somewhere to
    /// fire from, but it must not cost a frame while it is invisible.
    var asleep: Bool = false

    /// A resting copy of Mochi on another display. It hears none of the
    /// island's cues — a slap, a greeting, an emote — because those play sounds
    /// and every copy would play them again, and it looks straight ahead: the
    /// pointer is on another display, measured against another island.
    var passive: Bool = false

    /// Where this Mochi stands. The island's own hands his engine to his twin
    /// on the carry's still windows (`IslandCarryTwin`), so the two are one
    /// Mochi drawn twice and not two that blink out of step.
    enum Seat { case elsewhere, island, twin }
    var seat: Seat = .elsewhere

    // One engine per view instance (main bot)
    @StateObject private var engine: BotEngine
    /// Ato's orb, for while Ato owns the island. Kept beside the engine rather
    /// than swapped in for it, so Mochi's tweens and springs carry on and
    /// whoever comes next picks up where they left off.
    @StateObject private var ato = AtoBotDriver(lively: true)

    init(state: AppState, particleOverhang: CGFloat = 0, asleep: Bool = false,
         passive: Bool = false, seat: Seat = .elsewhere) {
        self.state = state
        self.particleOverhang = particleOverhang
        self.asleep = asleep
        self.passive = passive
        self.seat = seat
        _engine = StateObject(wrappedValue: seat == .twin ? BotEngine.onIsland ?? BotEngine() : BotEngine())
    }

    /// Whether this view tells Mochi what happened. His twin does not: the cue
    /// has reached the engine they share.
    private var hears: Bool { !passive && seat != .twin }

    /// Ato's state while Ato owns the island, or nil while Mochi does. Not
    /// mid-gulp: the mailbox a file drops into is Mochi's, whoever is speaking.
    private var atoState: AtoState? {
        guard state.characterOwnerID == MessageSource.ato.pillID,
              state.view != .upload, state.view != .uploading, engine.morph < 0.05 else { return nil }
        let pill: BotState = state.tasks.first { $0.id == MessageSource.ato.pillID }?.state ?? .idle
        return AtoState.current(state.stateOverride ?? pill, presence: state.wornPresence)
    }

    var body: some View {
        TimelineView(.animation(paused: state.mode == .hidden || asleep)) { timeline in
            Canvas { context, size in
                let now = timeline.date.timeIntervalSinceReferenceDate
                let dtRaw = min(0.05, now - engine.lastTime)
                let dt = dtRaw
                engine.lookX = lookX(state: state, size: size)
                engine.lookY = lookY(state: state, size: size)
                engine.particleOverhang = particleOverhang
                // Widen slot when file is hovering over the mailbox (morph > 0.5)
                // Open mouth (hover=0.20R) when file dragged over box; close when not
                if engine.morph > 0.3 {
                    engine.slotHTarget = state.fileDragOver ? 0.20 : 0
                } else {
                    engine.slotHTarget = 0
                    if engine.morph < 0.05 { engine.slotH = 0; engine.slotHVel = 0 }
                }
                // Integration pills have a fixed brand color → use it as bodyColor.
                // Claude Code tasks use state-based gradient (working=blue, thinking=purple, etc.).
                // Spelled out rather than `.map(cgColorFromHex)`: a function
                // reference through Optional.map inside this closure is enough
                // to tip the type checker over its own time limit.
                // Faded while that pill's service cannot be reached.
                if let hex: String = state.displayOwnerColor {
                    engine.bodyColor = cgColorFromHex(hex)
                } else {
                    engine.bodyColor = nil
                }

                // Pushed every frame, like bodyColor above: the user can change
                // characters in Settings while the island is open, and a value
                // read once would go stale.
                //
                // The owner of the *view*, not whoever holds focus — and the
                // same source as bodyColor one line up, or the body is one
                // pill's and the face another's. Focus alone used to decide
                // both, which is how Now Playing's red heart and sprout came
                // to sit inside Mattermost's list: the click moved the focus
                // and left the view where it was. `IslandOwner` is the rule.
                engine.character = state.character(for: state.characterOwnerID)

                // On the hydration cards Mochi is made of glass and fills up
                // with the glass beside him. Nil everywhere else, and then
                // every line of the engine draws as it always has.
                engine.waterLevel = HydrationStore.shared.mascotLevel(view: state.view, mode: state.mode)

                // The timer ran out: pleased about it, and dancing to its alarm
                // for as long as that rings.
                let ringing = FocusTimer.shared.alarm?.fresh == true
                if ringing {
                    engine.setState(.finished)
                } else if engine.state == .finished, state.displayState != .finished {
                    engine.setState(state.displayState)
                }

                // Compute shouldDance per-frame (no observer lag)
                let dancing: Bool = {
                    if ringing { return !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
                    #if !APPSTORE
                    guard AppState.shared.musicPlaying else { return false }
                    guard AppState.shared.activeIntegrations.contains("integration_music") else { return false }
                    let allowed: Set<BotState> = [.idle, .working, .thinking, .searching, .finished]
                    guard allowed.contains(state.displayState) else { return false }
                    if state.mode == .compact { return true }
                    return state.mode == .expanded && state.view == .overview && state.focusId == "integration_music"
                    #else
                    return false
                    #endif
                }()
                engine.setDancing(dancing)

                // The twin only moves him on when the island's own has stopped.
                if seat != .twin || CACurrentMediaTime() - engine.lastTime > 0.03 { engine.update(dt: dt) }
                if let atoState {
                    // Ato in Mochi's place, reacting as Mochi would: the engine
                    // above has run every hover, slap, emote and dance already.
                    var ctx = context
                    engine.applyDance(&ctx, size: size)
                    let frame = ato.frame(now: now, state: atoState, reaction: AtoReaction.from(engine))
                    AtoBotView.draw(frame, in: ctx, size: size, overhang: particleOverhang,
                                    festive: engine.character.festive, time: now)
                    engine.drawParticlesOnly(context: ctx, size: size)
                    return
                }
                var ctx = context
                engine.applyDance(&ctx, size: size)
                engine.drawHandsBehind(context: ctx, size: size)
                engine.draw(context: ctx, size: size)
                engine.drawHandsAndExtras(context: ctx, size: size)
            }
        }
        // What is drawn, not the pill's own state: asleep when the pill he is
        // wearing is not in use (`AppState.displayState`).
        .onChange(of: state.displayState) { _, newState in
            engine.setState(newState)
        }
        .onChange(of: state.view) { _, newView in
            // Morph up when upload view is active
            if state.mode == .expanded && newView == .upload {
                engine.anim("morph", keys: [TweenKey(target: 1, duration: 550, ease: Ease.inOut)])
            } else if newView != .upload && newView != .uploading && engine.morph > 0.01 {
                // Any other view (not mid-gulp): morph back
                engine.anim("morph", keys: [TweenKey(target: 0, duration: 550, ease: Ease.inOut)])
            }
        }
        .onChange(of: state.mode) { _, newMode in
            // Hard-reset morph when island collapses
            if newMode != .expanded {
                engine.tweens.removeValue(forKey: "morph")
                engine.locks.remove("morph")
                engine.morph = 0
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .triggerEmote)) { notif in
            guard hears else { return }
            if let emote = notif.object as? BotEmote {
                engine.triggerEmote(emote)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .triggerSlap)) { _ in
            guard hears else { return }
            engine.slap()
        }
        .onReceive(NotificationCenter.default.publisher(for: .botBlink)) { _ in
            guard hears else { return }
            engine.blink()
        }
        .onReceive(NotificationCenter.default.publisher(for: .botSetTgEs)) { notif in
            guard hears else { return }
            if let v = notif.object as? CGFloat {
                engine.tgEs = v
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .botGulp)) { _ in
            guard hears else { return }
            engine.gulp()
        }
        .onReceive(NotificationCenter.default.publisher(for: .botMorphTo)) { notif in
            guard hears else { return }
            if let target = notif.object as? CGFloat {
                let dur: CGFloat = target > 0.5 ? 550 : 650
                engine.anim("morph", keys: [TweenKey(target: target, duration: dur, ease: Ease.inOut)])
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .botSent)) { notif in
            guard hears, let sent = notif.object as? Bool else { return }
            engine.react(sent: sent, still: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
        .onReceive(NotificationCenter.default.publisher(for: .botGreet)) { _ in
            guard hears else { return }
            engine.greet()
        }
        .onAppear {
            guard seat != .twin else { return }
            if seat == .island { BotEngine.onIsland = engine }
            engine.setState(state.displayState, force: true)
        }
    }

    private func lookX(state: AppState, size: CGSize) -> CGFloat {
        if passive { return 0 }
        let (islandW, islandH) = islandSize(mode: state.mode, view: state.view,
                                             progress: state.uploadProgress,
                                             nw: state.notchWidth, nh: state.notchHeight,
                                             home: state.homeContent,
                                                                    large: state.largeIslandSize,
                                             bodyOverflow: state.messageBodyOverflow,
                                             form: state.islandPlacement.form,
                                             tabSlots: state.tabSlots.count)
        let (botCx, _, _, _) = botPosition(mode: state.mode, view: state.view,
                                            islandW: islandW, islandH: islandH,
                                            uploadProgress: state.uploadProgress,
                                            home: state.homeContent,
                                            tabMochiSlot: state.tabMochiSlot)
        // Bot is at botCx within island coords, and the island is wherever the
        // controller last put it — centred at the top for one of the six names,
        // anywhere at all once it has been dragged.
        let botScreenX = state.islandScreenMinX + botCx
        return tanh((state.mousePosition.x - botScreenX) / 260)
    }

    private func lookY(state: AppState, size: CGSize) -> CGFloat {
        if passive { return 0 }
        let (islandW, islandH) = islandSize(mode: state.mode, view: state.view,
                                             progress: state.uploadProgress,
                                             nw: state.notchWidth, nh: state.notchHeight,
                                             home: state.homeContent,
                                                                    large: state.largeIslandSize,
                                             bodyOverflow: state.messageBodyOverflow,
                                             form: state.islandPlacement.form,
                                             tabSlots: state.tabSlots.count)
        let actualH: CGFloat = (state.mode == .expanded && state.view == .prompt)
            ? min(300, 240 + CGFloat(state.chatHistory.count) * 40)
            : islandH
        let (_, botCy, _, _) = botPosition(mode: state.mode, view: state.view,
                                             islandW: islandW, islandH: actualH,
                                             uploadProgress: state.uploadProgress,
                                             home: state.homeContent,
                                             tabMochiSlot: state.tabMochiSlot)
        // The island's top edge on its screen — zero in the notch — plus how
        // far down the island Mochi is.
        return -tanh((state.mousePosition.y - (state.islandScreenMinY + botCy)) / 200)
    }
}

/// Mini bot canvas (for agent pills/column)
struct MiniBotCanvasView: View {
    let task: AgentTask
    var isDancing: Bool = false
    /// A level 0…1 turns him to a glass of water at that height — the tab's
    /// water button, the one mini bot with a level. Nil for everyone else.
    var waterLevel: Double? = nil
    /// Stops the ticker, for a mascot that is mounted but not on screen.
    var paused: Bool = false
    /// How much of a mini's big eyes he keeps (`BotEngine.eyeTrim`).
    var eyeTrim: CGFloat = 1
    @StateObject private var engine: BotEngine

    /// What the mascot was last dressed for, so its colour is mixed when its
    /// pill falls asleep or wakes rather than sixty times a second. A class,
    /// written from inside the canvas without asking SwiftUI to draw again.
    private final class Worn {
        var presence: PillPresence?
        var color = ""
    }
    @State private var worn = Worn()

    init(task: AgentTask, isDancing: Bool = false, waterLevel: Double? = nil, paused: Bool = false,
         eyeTrim: CGFloat = 1) {
        self.task = task
        self.isDancing = isDancing
        self.waterLevel = waterLevel
        self.paused = paused
        self.eyeTrim = eyeTrim
        _engine = StateObject(wrappedValue: {
            let e = BotEngine()
            e.isMini = true
            e.eyeTrim = eyeTrim
            e.bodyColor = cgColorFromHex(task.color)
            return e
        }())
    }

    /// Ato's orb, drawn in this engine's place but moved by it.
    @StateObject private var ato = AtoBotDriver(lively: false)

    var body: some View {
        TimelineView(.animation(paused: paused)) { timeline in
            Canvas { context, size in
                let now = timeline.date.timeIntervalSinceReferenceDate
                let dt = min(0.05, now - engine.lastTime)
                engine.setDancing(isDancing)
                // Asleep when the pill is not in use and has nothing to say,
                // faded when its service cannot be reached (`PillPresence`).
                // Asked every frame, like the character below — a no-op until
                // it changes — so every place a mini mascot is drawn sleeps
                // together: the tab, the bar's grid, the edge discs, the ring.
                let presence = AppState.shared.presence(of: task.id)
                engine.setState(task.state.shown(presence))
                if worn.presence != presence || worn.color != task.color {
                    worn.presence = presence
                    worn.color = task.color
                    engine.bodyColor = cgColorFromHex(PillPresenceRules.bodyHex(task.color, presence))
                }
                // Every frame, not in `init` where `bodyColor` is set: a mini
                // bot's canvas is only rebuilt when the pill list changes, so a
                // character chosen in Settings would otherwise not show up until
                // something else forced one.
                engine.character = AppState.shared.character(for: task.id)
                engine.waterLevel = waterLevel.map { CGFloat($0) }
                engine.update(dt: dt)
                var ctx = context
                engine.applyDance(&ctx, size: size)
                // Ato wears its own mascot, not a Mochi in Ato's colour — but
                // looks around, blinks and reacts as this engine does.
                if task.id == MessageSource.ato.pillID {
                    let frame = ato.frame(now: now, state: AtoState.current(task.state, presence: presence),
                                          reaction: AtoReaction.from(engine))
                    AtoBotView.draw(frame, in: ctx, size: size,
                                    festive: engine.character.festive, time: now)
                    // The engine's own "z"s over Ato's body, as on the big one.
                    engine.drawParticlesOnly(context: ctx, size: size)
                    return
                }
                engine.draw(context: ctx, size: size)
            }
        }
        .onAppear {
            engine.setState(task.state.shown(AppState.shared.presence(of: task.id)), force: true)
            if let emote = task.emote {
                engine.setPermanentEmote(emote)
            }
            // Direct eye override takes priority (e.g. .wide eyes for Research)
            if let eye = task.miniEye {
                engine.permanentEye = eye
                engine.eyeOverride = eye
                engine.eyeOverrideUntil = .greatestFiniteMagnitude
            }
        }
    }
}

// MARK: - CGColor from hex string

func cgColorFromHex(_ hex: String) -> CGColor? {
    let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard let val = UInt64(h, radix: 16) else { return nil }
    let r = CGFloat((val >> 16) & 0xFF) / 255
    let g = CGFloat((val >> 8)  & 0xFF) / 255
    let b = CGFloat( val        & 0xFF) / 255
    return CGColor(red: r, green: g, blue: b, alpha: 1)
}

extension CGColor {
    static func from(_ hex: String) -> CGColor {
        cgColorFromHex(hex) ?? CGColor(gray: 0.5, alpha: 1)
    }
}
