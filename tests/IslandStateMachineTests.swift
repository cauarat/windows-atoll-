import Foundation

/// Covers the island's open/close rules: hover drives the panel directly, and a
/// notification holds it open for a fixed time and then folds itself away.
///
/// The delays are set to a few milliseconds per case so the suite runs in well
/// under a second; what is being checked is the ordering and the bookkeeping,
/// not the wall-clock constants.
///
/// `windows/src/island/fsm.ts` is a direct port of the machine under test. When
/// a rule changes here it changes there too.
@MainActor
@main
enum IslandStateMachineTests {

    static var failures = 0

    static func check(_ label: String, _ got: Any, _ expected: Any) {
        let g = String(describing: got), e = String(describing: expected)
        if g == e {
            print("  ✓ \(label)")
        } else {
            print("  ✗ \(label)")
            print("    got:      \(g)")
            print("    expected: \(e)")
            failures += 1
        }
    }

    static func checkTrue(_ label: String, _ value: Bool) {
        if value { print("  ✓ \(label)") }
        else      { print("  ✗ \(label)"); failures += 1 }
    }

    /// A clock the tests own.
    ///
    /// The machine reaches for `DispatchQueue.main.asyncAfter`; through
    /// `schedule` it reaches for this instead, and nothing fires until a test
    /// says so.
    ///
    /// What this replaces: every wait here used to run the real main loop,
    /// which returns at or after its deadline — on a loaded runner, well
    /// after. An assertion that a transition has *not* happened yet was
    /// therefore a bet on the scheduler, and it lost twice on CI in one day,
    /// on changes that touched no Swift at all. The first answer was to scale
    /// every delay and every wait by six; three days later the flake came
    /// back, because widening a margin does not close a race.
    @MainActor
    final class TestClock {
        private var now: TimeInterval = 0
        private var pending: [(at: TimeInterval, item: DispatchWorkItem)] = []

        /// What the machine's `schedule` becomes.
        func enqueue(_ delay: TimeInterval, _ item: DispatchWorkItem) {
            pending.append((now + delay, item))
        }

        /// Moves time forward, running whatever falls due on the way.
        ///
        /// Earliest first, one at a time, with `now` set to each item's own
        /// deadline before it runs — so a work item that schedules another
        /// lands at the right virtual time rather than at the end of the
        /// window. The home collapse re-arms itself on a 1 s cadence while a
        /// draft is held, and that path depends on it.
        func advance(by seconds: TimeInterval) {
            let end = now + seconds
            while true {
                pending.removeAll { $0.item.isCancelled }
                guard let i = pending.indices
                    .filter({ pending[$0].at <= end })
                    .min(by: { pending[$0].at < pending[$1].at })
                else { break }
                let due = pending.remove(at: i)
                now = due.at
                due.item.perform()
            }
            now = end
        }
    }

    /// One clock behind every machine in this file, the way one main queue was
    /// behind them all before. A timer an earlier case left pending fires
    /// during a later advance and acts on its own machine, which is what
    /// already happened.
    static let clock = TestClock()

    /// Moves test time forward by `seconds`, running whatever comes due.
    static func advance(_ seconds: TimeInterval) { clock.advance(by: seconds) }

    /// A machine wired to that clock, with the delays these cases were written
    /// around. Nothing scales them any more: no wait is real, so there is no
    /// margin left to buy.
    static func makeFSM() -> IslandStateMachine {
        let fsm = IslandStateMachine()
        fsm.leaveGraceDelay = 0.02
        fsm.petitToHiddenDelay = 0.08
        fsm.notificationHoldDelay = 0.05
        fsm.greetAutoCollapseDelay = 0.03
        fsm.openAnimationDelay = 0
        fsm.schedule = { delay, item in clock.enqueue(delay, item) }
        return fsm
    }

    static func main() {
        print("IslandStateMachine — hover")

        // The pointer arriving opens the panel itself, not just a peek.
        let a = makeFSM()
        a.mouseEntered()
        check("hidden + hover → home", a.state, IslandStateMachine.State.home)

        // And it opens just the same from the compact bar a work event left up.
        let b = makeFSM()
        b.reveal()
        check("reveal → petit", b.state, IslandStateMachine.State.petit)
        b.mouseEntered()
        check("petit + hover → home", b.state, IslandStateMachine.State.home)

        // Opened by hovering from nothing, it goes back to nothing: brushing the
        // corner must not park a compact island on screen for a minute.
        let c = makeFSM()
        c.mouseEntered()
        c.mouseLeft()
        check("leave is not instant (grace)", c.state, IslandStateMachine.State.home)
        advance(0.06)
        check("hover-opened → hidden after grace", c.state, IslandStateMachine.State.hidden)

        // Opened from a compact bar, it returns to that bar.
        let d = makeFSM()
        d.reveal()
        d.mouseEntered()
        d.mouseLeft()
        advance(0.06)
        check("petit-opened → petit after grace", d.state, IslandStateMachine.State.petit)

        // Skimming the boundary must not flicker: coming back inside the grace
        // cancels the collapse outright.
        let e = makeFSM()
        e.mouseEntered()
        var eTransitions = 0
        e.onTransition = { _, _ in eTransitions += 1 }
        e.mouseLeft()
        e.mouseEntered()
        e.mouseLeft()
        e.mouseEntered()
        advance(0.06)
        check("in/out/in/out/in stays home", e.state, IslandStateMachine.State.home)
        check("…and never transitions", eTransitions, 0)

        print("IslandStateMachine — notifications")

        // A notification opens the panel and then folds it away on its own.
        let f = makeFSM()
        f.openedExternally()
        check("notification → home", f.state, IslandStateMachine.State.home)
        advance(0.03)
        check("…still open before the hold is up", f.state, IslandStateMachine.State.home)
        advance(0.05)
        check("…folds away after the hold", f.state, IslandStateMachine.State.petit)

        // A burst leaves one timer, not one per notification, and the last one
        // to arrive is the one whose hold counts.
        let g = makeFSM()
        g.openedExternally()
        advance(0.04)
        g.openedExternally()       // re-arms: the hold starts again from here
        advance(0.03)
        check("second notification extends the hold", g.state, IslandStateMachine.State.home)
        advance(0.04)
        check("…and then folds away once", g.state, IslandStateMachine.State.petit)

        // Reading it with the cursor on the island outlasts the hold. The hold
        // is a floor on how long the card is readable, never a ceiling, so the
        // pointer arriving may not cancel it — it may only outlive it.
        let h = makeFSM()
        h.openedExternally()
        h.mouseEntered()
        checkTrue("the pointer does not cancel a running hold", h.holdRunning)
        advance(0.09)
        check("pointer on the island outlasts the hold", h.state, IslandStateMachine.State.home)
        h.mouseLeft()
        advance(0.06)
        check("…and leaving then closes it", h.state, IslandStateMachine.State.petit)

        // Arriving under a cursor that is already on the island. This used to
        // start no hold at all, which left the card with no deadline of its own
        // and at the mercy of the next leave edge.
        let hh = makeFSM()
        hh.mouseEntered()
        hh.openedExternally()
        checkTrue("a hold starts even under a resting pointer", hh.holdRunning)
        advance(0.09)
        check("…and the card stays up while the pointer is on it", hh.state, IslandStateMachine.State.home)
        hh.mouseLeft()
        advance(0.06)
        check("…until the pointer leaves", hh.state, IslandStateMachine.State.petit)

        // The bug this suite exists for: a card set to hold for N seconds was
        // folding away in a tenth of one, because the pointer crossing the
        // island — which expanding can do on its own, under a cursor that never
        // moved — cancelled the hold and left the 0.12 s leave grace in charge.
        let hs = makeFSM()
        hs.openedExternally()
        hs.mouseEntered()
        hs.mouseLeft()
        advance(0.03)
        check("a pointer sweeping past does not shorten the card", hs.state, IslandStateMachine.State.home)
        advance(0.03)
        check("…which still folds on its own hold", hs.state, IslandStateMachine.State.petit)

        // A voice message whose words are still being written. Its hold is the
        // time to read them, so it does not run out before they are there: the
        // card used to fold on "Transcribing…" on a machine that takes a few
        // seconds over it, and the words arrived on a closed island.
        var stillWriting = true
        let w = makeFSM()
        w.awaitsWords = { stillWriting }
        w.openedExternally()
        advance(3)
        check("a card waiting for its words does not fold", w.state, IslandStateMachine.State.home)
        checkTrue("…and is still on its own time", w.holdRunning)
        stillWriting = false
        checkTrue("the words start its time again", w.wordsCame())
        advance(0.03)
        check("…all of it", w.state, IslandStateMachine.State.home)
        advance(0.03)
        check("…and then it folds like any other", w.state, IslandStateMachine.State.petit)
        checkTrue("words for a closed island open nothing", !w.wordsCame())
        check("…and it stays closed", w.state, IslandStateMachine.State.petit)

        // Words that beat the hold: read for the whole of it, not for what was
        // left of the one that was running.
        let we = makeFSM()
        we.openedExternally()
        advance(0.04)
        checkTrue("words that come early start it again too", we.wordsCame())
        advance(0.03)
        check("…so they are not cut short", we.state, IslandStateMachine.State.home)
        advance(0.03)
        check("…and fold on time", we.state, IslandStateMachine.State.petit)

        // Words that never come do not keep the island open for good.
        let wn = makeFSM()
        wn.awaitsWords = { true }
        wn.openedExternally()
        advance(wn.wordsPatience - 1)
        check("patience holds the card", wn.state, IslandStateMachine.State.home)
        advance(2)
        check("…and runs out", wn.state, IslandStateMachine.State.petit)

        // Waiting is the timer's business only: closing it by hand still does.
        let wc = makeFSM()
        wc.awaitsWords = { true }
        wc.openedExternally()
        wc.collapse()
        check("a card waiting for its words can still be closed", wc.state, IslandStateMachine.State.petit)

        // Opened by hand, it was never counting down, and words start nothing.
        let wh = makeFSM()
        wh.requested()
        checkTrue("a card opened by hand is not put on a timer", !wh.wordsCame())
        advance(1)
        check("…and stays", wh.state, IslandStateMachine.State.home)

        // A half-written reply is the one thing a timer may not take away.
        let i = makeFSM()
        var replying = true
        i.isHeldOpen = { replying }
        i.openedExternally()
        advance(0.09)
        check("a reply in progress holds it open", i.state, IslandStateMachine.State.home)
        replying = false
        i.mouseLeft()
        advance(0.06)
        check("…and it closes once the reply is done", i.state, IslandStateMachine.State.petit)

        // A screen — the site, the ChatGPT page — is held on the same terms,
        // and the pointer leaving it is not a request to close it.
        let screen = makeFSM()
        var screenOpen = true
        screen.isHeldOpen = { screenOpen }
        screen.mouseEntered()
        screen.mouseLeft()
        advance(0.06)
        check("the pointer leaving a screen does not fold it", screen.state,
              IslandStateMachine.State.home)
        screenOpen = false
        screen.mouseLeft()
        advance(0.06)
        // Back to nothing rather than to the bar: this one was opened by the
        // pointer arriving, which is what `openedByHover` means.
        check("…and it folds once the screen is closed", screen.state,
              IslandStateMachine.State.hidden)

        // The softer hold: the chat with something typed in it. Blocks the
        // pointer-leave timer and nothing else, and re-arms until it is let go.
        let draft = makeFSM()
        var typing = true
        draft.holdsHomeOpen = { typing }
        draft.mouseEntered()
        draft.mouseLeft()
        advance(0.06)
        check("a draft in the chat survives the pointer leaving", draft.state,
              IslandStateMachine.State.home)
        typing = false
        // The re-armed collapse runs on its own 1 s cadence, which is a constant
        // in the machine and not one of the knobs `makeFSM` turns down.
        advance(1.1)
        check("…and folds on its own once the draft is gone", draft.state,
              IslandStateMachine.State.hidden)

        // But it is only the timer it blocks: an explicit collapse still wins,
        // which is why this hook is not `isHeldOpen`.
        let esc = makeFSM()
        esc.holdsHomeOpen = { true }
        esc.mouseEntered()
        esc.collapse()
        check("…while Escape still closes it", esc.state, IslandStateMachine.State.petit)

        print("IslandStateMachine — greeting")

        // The launch greeting plays to the end. Nothing the pointer does may cut
        // it short: expanding swaps the hover rect out from under a cursor that
        // never moved, so the poll reports a leave on practically every launch,
        // and that leave used to end the animation in well under a second.
        let gr = makeFSM()
        gr.launch()
        check("launch → coucou", gr.state, IslandStateMachine.State.coucou)
        gr.mouseEntered()
        gr.mouseLeft()
        check("the pointer leaving does not end the greeting", gr.state, IslandStateMachine.State.coucou)
        advance(1.0)
        check("…and nothing else ends it either", gr.state, IslandStateMachine.State.coucou)
        gr.greetComplete()
        check("…still up the moment the animation lands", gr.state, IslandStateMachine.State.coucou)
        advance(0.04)
        check("…and only then folds to petit", gr.state, IslandStateMachine.State.petit)

        // A card arriving mid-greeting used to strand the machine: `.coucou` was
        // excepted from the move to `.home`, so the hold's own `state == .home`
        // guard could never pass while its greeting timer had just been
        // cancelled. The island stayed expanded with nothing left to close it.
        let gn = makeFSM()
        gn.launch()
        gn.greetComplete()
        advance(0.04)
        gn.openedExternally()
        check("a card after the greeting opens home", gn.state, IslandStateMachine.State.home)
        checkTrue("…with a hold that can actually fire", gn.holdRunning)
        advance(0.06)
        check("…and it folds away", gn.state, IslandStateMachine.State.petit)

        print("IslandStateMachine — click and collapse")

        let j = makeFSM()
        j.reveal()
        j.click()
        check("click on the compact island → home", j.state, IslandStateMachine.State.home)
        j.mouseLeft()
        advance(0.06)
        check("…clicked open returns to petit, not hidden", j.state, IslandStateMachine.State.petit)

        let k = makeFSM()
        k.openedExternally()
        k.collapse()
        check("explicit collapse → petit", k.state, IslandStateMachine.State.petit)
        advance(0.09)
        check("…and the hold does not fire afterwards", k.state, IslandStateMachine.State.petit)

        print("IslandStateMachine — a card asked for from outside")

        let asked = makeFSM()
        asked.requested()
        check("asked for with the island gone, it opens", asked.state, IslandStateMachine.State.home)
        asked.mouseLeft()
        advance(0.06)
        check("…and leaving puts it back as the bar, like a click", asked.state,
              IslandStateMachine.State.petit)
        check("…for the reason it says", asked.foldedBy, "the pointer left")

        // Somebody picked on the ring while a notification is up: the card that
        // takes its place must not fold on the notification's time.
        let over = makeFSM()
        over.openedExternally()
        advance(0.02)
        over.requested()
        check("asked for over a notification, it stays open", over.state, IslandStateMachine.State.home)
        check("…with nothing counting down any more", over.holdRunning, false)
        advance(0.3)
        check("…however long the notification would have had", over.state, IslandStateMachine.State.home)

        // Or while the pointer's leave is already counting.
        let leaving = makeFSM()
        leaving.mouseEntered()
        leaving.mouseLeft()
        leaving.requested()
        advance(0.06)
        check("asked for as the island was folding, it stays", leaving.state, IslandStateMachine.State.home)

        // The card for writing to somebody, end to end, as the controller drives
        // it: the hover gate answers "on it" until the pointer has come and gone,
        // and words hold it past that.
        let writing = makeFSM()
        var words = false
        writing.isHeldOpen = { words }
        writing.requested()
        writing.mouseEntered()
        advance(2)
        check("nothing written and nobody near it, it stays", writing.state, IslandStateMachine.State.home)
        words = true
        writing.mouseLeft()
        advance(0.06)
        check("words on it, and the pointer leaving does not fold it", writing.state,
              IslandStateMachine.State.home)
        words = false
        writing.mouseEntered()
        writing.mouseLeft()
        advance(0.06)
        check("nothing written, and the pointer came and went: it folds", writing.state,
              IslandStateMachine.State.petit)

        let dismissed = makeFSM()
        dismissed.requested()
        dismissed.collapse()
        check("its X says so in the log", dismissed.foldedBy, "it was asked to")

        // The compact bar still times out on its own after a work event.
        let l = makeFSM()
        l.reveal()
        advance(0.12)
        check("petit → hidden on its own timer", l.state, IslandStateMachine.State.hidden)

        // ── Wired up to a transition handler ────────────────────────────────
        //
        // Everything above drives the machine on its own. The bug that shipped
        // lived in the seam: `onTransition` runs synchronously inside a
        // transition, the controller's handler consulted its own copy of "is the
        // pointer on the island", and that copy is only refreshed at the end of
        // the poll tick. During a hover-open it still read false, so the handler
        // scheduled a collapse under a pointer that had just arrived — the
        // island opened and shut several times a second.
        //
        // These attach a handler shaped like the real one, so the seam is covered
        // too.
        print("IslandStateMachine — wired to a transition handler")

        func wire(_ fsm: IslandStateMachine) {
            fsm.onTransition = { _, to in
                switch to {
                case .petit:
                    // The compact bar still times itself out when nobody is on it.
                    if !fsm.pointerInside { fsm.mouseLeft() }
                case .home, .hidden, .coucou:
                    // Nothing. An island opened with nobody on it folds away on
                    // its hold, not on the leave grace.
                    break
                }
            }
        }

        // The contract the controller leans on, and the one the shipped bug
        // broke: by the time `onTransition` fires, `pointerInside` already tells
        // the truth. The controller used to read its own mirror instead, which
        // the poll only refreshes at the end of the tick — so it saw `false`
        // here and collapsed the island it had just opened.
        //
        // Proved against the mirror, not just asserted: `stale` is updated after
        // the dispatch exactly as `wasInIsland` is, and the two disagree.
        let probe = makeFSM()
        var stale = false
        var seenPointerInside: Bool?
        var seenStale: Bool?
        probe.onTransition = { _, to in
            if to == .home { seenPointerInside = probe.pointerInside; seenStale = stale }
        }
        probe.mouseEntered()
        stale = true                       // what the poll does, a beat too late
        checkTrue("pointerInside is true inside the transition", seenPointerInside == true)
        checkTrue("…while the mirror still reads false", seenStale == false)

        let m = makeFSM(); wire(m)
        m.mouseEntered()
        check("hover opens", m.state, IslandStateMachine.State.home)
        advance(0.15)
        checkTrue("…and nothing scheduled a collapse behind it", m.state == .home)
        advance(0.25)
        check("…still open with the pointer parked on it", m.state, IslandStateMachine.State.home)
        m.mouseLeft()
        advance(0.06)
        check("…and it closes once the pointer goes", m.state, IslandStateMachine.State.hidden)

        // A notification must get its whole hold, not the leave grace.
        let n = makeFSM(); wire(n)
        n.openedExternally()
        advance(0.03)
        check("notification survives the grace", n.state, IslandStateMachine.State.home)
        advance(0.05)
        check("…and folds on its hold", n.state, IslandStateMachine.State.petit)

        // Sweeping across the edge with a handler attached still settles once.
        let o = makeFSM(); wire(o)
        var oStates: [IslandStateMachine.State] = []
        o.mouseEntered()
        o.onTransition = { _, to in oStates.append(to) }
        for _ in 0..<5 { o.mouseLeft(); o.mouseEntered() }
        advance(0.15)
        check("sweeping the edge never transitions", oStates.count, 0)
        check("…and leaves it open", o.state, IslandStateMachine.State.home)

        print("")
        print("IslandStateMachine — folding away")

        // `petitToHiddenDelay` was a literal minute that nothing ever assigned,
        // while `absenceInterval` travelled all the way to the "Hide after" box
        // in Settings and was read by nobody. The box said three minutes and the
        // island went after one. These hold the wiring that joined them.

        // Always visible: the fold never runs, however long you wait.
        let p = makeFSM(); wire(p)
        p.alwaysVisible = true
        p.launch()
        p.greetComplete()
        advance(0.05)
        check("the greeting settles on the compact bar", p.state, IslandStateMachine.State.petit)
        advance(5.0)
        check("and no amount of quiet folds it away", p.state, IslandStateMachine.State.petit)

        // Off, the fold is exactly what it was.
        let q = makeFSM(); wire(q)
        q.launch()
        q.greetComplete()
        advance(0.05)
        check("off, the greeting still settles on the bar", q.state, IslandStateMachine.State.petit)
        advance(0.1)
        check("and the delay folds it into the notch", q.state, IslandStateMachine.State.hidden)

        // The delay is the one it was given, not the one it was born with.
        let r = makeFSM(); wire(r)
        r.petitToHiddenDelay = 1.0
        r.launch()
        r.greetComplete()
        advance(0.05)
        advance(0.5)
        check("half of a one-second fold", r.state, IslandStateMachine.State.petit)
        advance(0.6)
        check("…and the whole of it", r.state, IslandStateMachine.State.hidden)

        // Flipping it settles whatever is on screen, which is why it is a didSet.
        let s = makeFSM(); wire(s)
        s.launch()
        s.greetComplete()
        advance(0.2)
        check("folded away with the preference off", s.state, IslandStateMachine.State.hidden)
        s.alwaysVisible = true
        check("turning it on brings the bar straight back", s.state, IslandStateMachine.State.petit)
        advance(5.0)
        check("and leaves it there", s.state, IslandStateMachine.State.petit)
        s.alwaysVisible = false
        advance(0.2)
        check("turning it off lets the fold run again", s.state, IslandStateMachine.State.hidden)

        // Before launch the machine sits in .hidden because it has not started,
        // not because it folded. Waking it there put a compact bar on screen for
        // the frame before the greeting opened over it.
        let t = makeFSM(); wire(t)
        t.alwaysVisible = true
        check("before launch the preference moves nothing", t.state, IslandStateMachine.State.hidden)
        t.launch()
        check("and launch still opens on the greeting", t.state, IslandStateMachine.State.coucou)

        print("")
        if failures == 0 {
            print("All island state machine tests passed.")
        } else {
            print("\(failures) failure(s).")
            exit(1)
        }
    }
}
