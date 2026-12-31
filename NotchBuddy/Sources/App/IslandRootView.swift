import SwiftUI

/// Top-level SwiftUI view rendered inside the transparent island panel.
/// The island is drawn where `state.islandPlacement` puts it — at the top
/// centre in the notch, at the bottom, against a side, or anywhere it was
/// dropped; everything else is transparent and click-through.
/// Note: drag-drop is handled at the AppKit level in IslandWindowController (FileDropNSView),
/// not in SwiftUI, to avoid interfering with SwiftUI hit-testing.
struct IslandRootView: View {
    @EnvironmentObject var state: AppState
    /// The island as a carry's still windows draw it (`IslandCarryTwin`): the
    /// resting island alone, with nothing around it and no card in it.
    let twin: Bool

    /// The island's animated size, owned here rather than in `IslandContainer`.
    ///
    /// The edge buttons are drawn outside the island, so they cannot live
    /// inside the container and still be reliably clickable — but they have to
    /// move on exactly the same spring, or they trail the edge they are
    /// attached to. One `@State`, read by both, is what makes them read as one
    /// object rather than two things that happen to animate together.
    @State private var islandBounds: CGSize

    /// `twin` is the size the island has as it is picked up. A twin that began
    /// at the notch's and was corrected as it appeared had its Mochi spring in
    /// from there, half outside the tab.
    init(twin: CGSize? = nil) {
        self.twin = twin != nil
        _islandBounds = State(initialValue: twin ?? CGSize(width: IslandConst.notchWidth,
                                                           height: IslandConst.notchHeight))
    }
    @ObservedObject private var timeLight = TimerLight.shared
    @ObservedObject private var messageLight = MessageLight.shared

    var body: some View {
        // Where the placement puts the island is for the island's own spring to
        // say, at every frame (`IslandSeat`, `islandRide`): an island pinned to
        // the bottom keeps its bottom edge where it is while it grows upward out
        // of it. An offset rather than a different layout on purpose: rebuilding
        // the container would re-run every view's onAppear (they are all built
        // at once) and start Mochi over.
        let placement = state.islandPlacement
        ZStack(alignment: .top) {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            // A timer's light spills out from under the island and stays for as
            // long as it runs, and a message's for as long as its card is up:
            // these stand in front of it, not behind it.
            if !twin {
                IslandEdgeRingView(state: state, islandSize: islandBounds)
                    .islandRide(islandBounds, placement)
                    .zIndex(timeLight.isOn || messageLight.isOn ? 1 : 0)
            }
            IslandDockHandle(state: state, islandSize: islandBounds)
                .islandRide(islandBounds, placement)
                .zIndex(timeLight.isOn || messageLight.isOn ? 1 : 0)
            // It takes the whole panel, and puts what it draws in its place.
            IslandContainer(state: state, islandBounds: $islandBounds, twin: twin)
            // The "+" card, beside the tab: outside the island, like the ring,
            // and placed from the same layout the controller's click-through reads.
            if !twin, state.tabPickerOpen, let slot = state.tabSlots.firstIndex(of: .add),
               let side = placement.anchor.dock?.side {
                let origin = placement.origin(w: islandBounds.width, h: islandBounds.height)
                let size = IslandTabPickerView.size(state)
                let within = placement.workInPanel.offsetBy(dx: -origin.x, dy: -origin.y)
                let o = IslandTabLayout.pickerOrigin(forSlot: slot, size: size,
                                                     mirrored: side == .right, within: within)
                IslandTabPickerView(state: state)
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .offset(x: origin.x + o.x - (IslandWindowController.panelWidth - size.width) / 2,
                            y: origin.y + o.y)
                    .zIndex(2)
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.85), value: state.tabPickerOpen)
        .ignoresSafeArea()
    }
}

/// The handle under a docked tab: a quarter arc from the tab's midline just
/// above its bottom tip, curling toward the bezel and up — the same way as the
/// shoulder above it, like the one OpenBot hangs off its dock. It is how a tab
/// is pulled along its edge, or away from it — the controller hit-tests it, so
/// this only draws. `IslandTabLayout.handle` says where it goes.
struct IslandDockHandle: View {
    @ObservedObject var state: AppState
    let islandSize: CGSize
    @ObservedObject private var messageLight = MessageLight.shared

    var body: some View {
        let placement = state.islandPlacement
        // Not over a message's light: a black stroke across it.
        let shown = placement.form == .tab && !placement.isCarried
            && state.mode == .compact && state.isEnabled && !messageLight.isOn
        // Back from a card it comes in with the tab's column, once the card
        // has nearly folded; going it leaves at once.
        let fade: Animation = shown
            ? .easeOut(duration: IslandMotion.tabContentFadeIn).delay(IslandMotion.tabContentDelay)
            : .easeOut(duration: 0.12)
        Group {
            if let side = placement.anchor.dock?.side {
                IslandHandleArc(size: islandSize, mirrored: side == .right)
                    .stroke(.black, style: StrokeStyle(lineWidth: IslandTabLayout.handleStroke, lineCap: .round))
            }
        }
        .frame(width: islandSize.width, height: islandSize.height, alignment: .topLeading)
        .opacity(shown ? 1 : 0)
        // Put down on another display it is simply there, as the copy was.
        .animation(state.placementSnap ? nil : fade, value: shown)
        .allowsHitTesting(false)
    }
}

/// The handle's arc, off the foot of a tab as tall as it is at this frame, and
/// by its bezel: a card opening out of the right side went off with it.
private struct IslandHandleArc: Shape {
    var size: CGSize
    let mirrored: Bool

    nonisolated var animatableData: CGSize.AnimatableData {
        get { size.animatableData }
        set { size.animatableData = newValue }
    }

    nonisolated func path(in _: CGRect) -> Path {
        let arc = IslandTabLayout.handle(height: size.height, mirrored: mirrored)
        var path = Path()
        path.addArc(center: arc.center, radius: arc.radius,
                    startAngle: .degrees(arc.startDegrees), endAngle: .degrees(arc.endDegrees),
                    clockwise: arc.clockwise)
        return mirrored ? path.offsetBy(dx: size.width - IslandTabLayout.width, dy: 0) : path
    }
}

// MARK: - Island container

struct IslandContainer: View {
    @ObservedObject var state: AppState
    @ObservedObject private var messageLight = MessageLight.shared
    /// For the compact bar: the glass shows there while a reminder waits.
    @ObservedObject private var hydration = HydrationStore.shared
    /// Watched only so the card re-measures when the message on it changes.
    /// `messageBodyOverflow` reads the inbox, and a second message arriving
    /// while the card is already up changes nothing on `AppState` to notice.
    @ObservedObject private var inbox = MessageInbox.shared
    @Binding var islandBounds: CGSize
    var twin = false
    @State private var cornerRadius: CGFloat = IslandConst.roundedCorner
    // topRadius > 0 → convex expanded corners; < 0 → concave ear cutouts
    @State private var islandTopRadius: CGFloat = 0
    /// How far the docked tab's shoulders have grown in: 1 resting as a tab,
    /// 0 everywhere else, so an opening card morphs out of the tab's outline.
    @State private var tabShoulder: CGFloat = 0
    /// The ears of a bar or a card against its bezel, 0 or 1 (`IslandShape.ears`).
    @State private var islandEars: CGFloat = 0
    /// Read so a tab grows a slot the moment a timer starts or stops.
    @ObservedObject private var timer = FocusTimer.shared
    @State private var greetNotif: Bool = false
    /// The size the card's contents keep while they fade out of a closing
    /// island, so they are not laid out again at every size the fold passes
    /// through — the shape cuts them down instead, as a lid closing would.
    @State private var foldSize: CGSize?
    @State private var foldGeneration = 0
    /// The mode the outline was last told of. A card just asked for is made
    /// a pass before it is (`contentSize`).
    @State private var drawnMode: IslandMode?
    /// A card is growing out of a docked tab, its contents scaled with it.
    @State private var tabMorph = false
    @State private var tabMorphGeneration = 0

    private let openSpring = IslandMotion.open

    private var islandWidth:  CGFloat {
        get { islandBounds.width }
        nonmutating set { islandBounds.width = newValue }
    }
    private var islandHeight: CGFloat {
        get { islandBounds.height }
        nonmutating set { islandBounds.height = newValue }
    }

    private var chatPromptHeight: CGFloat {
        let base: CGFloat = 240
        let perMsg: CGFloat = 40
        return min(300, base + CGFloat(state.chatHistory.count) * perMsg)
    }

    /// Springs the card to whatever its contents now need — files staged on
    /// the reply, a message that was let past its two lines, or a Jarvis card
    /// that opened its text.
    ///
    /// Goes through `islandSize` rather than computing a height here, so the
    /// window frame and Mochi's placement cannot disagree with the card — the
    /// drift `.prompt` has four copies of.
    private func resizeForAttachments() {
        guard state.mode == .expanded,
              state.view == .message || state.view == .overview || state.view == .direct
                || state.view.isJarvis || state.view == .newYear else { return }
        let (_, h) = islandSize(mode: .expanded, view: state.view,
                                progress: state.uploadProgress,
                                nw: state.notchWidth, nh: state.notchHeight,
                                home: state.homeContent, player: state.homeShowsPlayer,
                                attachments: state.replyAttachments.count,
                                notice: state.replyNotice != nil,
                                bodyOverflow: state.messageBodyOverflow,
                                form: state.islandPlacement.form,
                                tabSlots: state.tabSlots.count)
        withAnimation(state.view == .newYear ? NewYear.growing : openSpring) { islandHeight = h }
    }

    /// Pixels the content must be pushed down to clear the concave ear transparent area.
    /// = 0 in expanded mode (no ears), = earRadius in compact/notch mode.
    private var earOffset: CGFloat { max(0, -islandTopRadius) }

    var body: some View {
        // Canvas active during drag-over (.upload), post-drop animation (.uploading),
        // AND choose overlay (.choose) — canvas handles the full sequence through user action.
        // Engine deactivates when user clicks a canvas choose button or navigates away.
        let uploadActive = state.mode == .expanded
            && UploadSequenceEngine.shared.isActive
            && (state.view == .upload || state.view == .uploading || state.view == .choose)

        let greetingActive = state.mode == .expanded && state.view == .greeting

        // Square against the bezel it hugs, rounded everywhere else — the top
        // in the notch, the bottom, a side for a docked tab, none out in the open.
        // Picked up, it keeps the bezel it rested on, and lets go of it by as
        // much as it has left it (`IslandPlacement.gap`).
        let square = state.islandPlacement.bezel
        let gap = square == nil ? IslandPlacement.loose : state.islandPlacement.gap
        // A tab's floor is its body's, above the bottom shoulder. A card's is
        // the card's, whatever is left of the shoulders it opened out of.
        let snowRise = state.mode == .compact ? IslandTabLayout.earRadius * tabShoulder : 0

        // The characters are off. Two places keep theirs and so are not
        // counted here: the drop, where Mochi *is* the progress, and the
        // compact bar, where he is the only thing on it.
        let charactersOff = state.hideCharacters
            && state.mode == .expanded
            && state.view != .upload && state.view != .uploading && state.view != .choose

        // A docked tab wearing a character chosen for it: `IslandTabContent`
        // draws that one in Mochi's slot, and Mochi himself steps aside.
        let tabWearsOther = state.mode == .compact && state.islandPlacement.form == .tab
            && state.tabCharacter != AppState.tabCharacterAutomatic
        // …or a tab he has been right-clicked off: no slot of his to draw in,
        // so the canvas is stopped rather than left ticking behind a zero.
        let tabWithoutMochi = state.mode == .compact && state.islandPlacement.form == .tab
            && state.tabMochiSlot == nil

        let outline = IslandShape(width: islandWidth, height: islandHeight,
                                  cornerRadius: cornerRadius, topRadius: islandTopRadius,
                                  square: square, shoulder: tabShoulder, ears: islandEars,
                                  gap: gap)

        return ZStack(alignment: .topLeading) {
            slab(outline)
            ZStack(alignment: .topLeading) {
                // Snow on the floor, in season. Straight after the black and
                // before everything else, so every card, Mochi and the site draw
                // over it — and it takes no clicks.
                // A resting docked tab is the exception: its snow blows in from
                // the bezel and gathers at its foot, the one place it would lie
                // (`IslandSnowFootLayer`), and a card opened out of it has a
                // floor like any other.
                // In the hand a tab lies on no bezel, so nothing blows in from one:
                // it keeps the bar's snow, which narrows with it.
                let snowFoot = state.islandPlacement.form == .tab && state.mode != .expanded
                    && !state.islandPlacement.isCarried
                // Against the bottom bezel the floor runs out onto the ears, so
                // the snow reaches the edge of the screen as the black does: the
                // layer is an ear wider each side, and the clip is the island's
                // own shape, ears included, moved over by that ear.
                let earReach = square == .bottom && !snowFoot
                    ? IslandTabLayout.bezelEar * islandEars * (1 - gap / IslandPlacement.loose) : 0
                IslandSnowLayer(state: state, width: islandWidth + 2 * earReach,
                                reach: earReach, foot: snowFoot, twin: twin)
                    .modifier(IslandSnowFloor(y: islandHeight - snowRise))
                    .clipShape(outline
                                .offset(x: earReach))
                    .offset(x: -earReach)
                    .allowsHitTesting(false)
                // On the bezel's bottom corner, and lowered by as much of the
                // shoulder as the outline has lost, so the foot stays on its
                // floor while the tab opens, folds or is carried off.
                IslandSnowFootLayer(state: state, mirrored: square == .right, shown: snowFoot)
                    .modifier(IslandFootFit(shape: outline, mirrored: square == .right))
                    .allowsHitTesting(false)

                // Content. A card that has just been closed stays a moment longer
                // (`foldingCard`), fading at its own pace while the shape folds
                // over it. Taken out with the mode, as it used to be, the card
                // went blank on the first frame and left an empty black slab to
                // shrink on its own — two events where there should be one.
                let intoTab = state.islandPlacement.form == .tab
                let holdsCard = !twin && (state.mode == .expanded || state.foldingCard)
                if holdsCard {
                    if greetingActive {
                        // Greeting canvas: fixed 640-wide, centered by offset so x=320 aligns with island center
                        GreetingCanvasView(state: state)
                            .frame(width: IslandConst.expandedWidth, height: 150)
                            .offset(x: (islandWidth - IslandConst.expandedWidth) / 2)
                            .clipShape(outline)
                            .transition(.opacity)
                    } else if uploadActive {
                        ZStack(alignment: .topLeading) {
                            UploadCanvasView(state: state)
                                .frame(width: islandWidth, height: islandHeight)
                                .clipShape(outline)
                            // Header overlaid: canvas CARD_Y=42 aligns exactly with header bottom,
                            // matching normal view proportions (8pt top + 34pt header + card + 10pt bottom).
                            IslandHeader(state: state)
                                .frame(width: islandWidth, height: 34)
                                .offset(y: 8)
                        }
                        .transition(.opacity)
                    }
                }

                let open = state.mode == .expanded
                let size = contentSize
                ZStack(alignment: .topLeading) {
                    if holdsCard && !greetingActive && !uploadActive {
                        IslandContentView(state: state)
                            // Words are laid out again as the card makes room for
                            // them, not morphed from how they broke at the size of
                            // the bar: the two lines slid over each other.
                            .contentTransition(.identity)
                            .frame(width: size.width, height: size.height)
                            // Into the notch, which hides the end of the fold,
                            // they fade as they always did.
                            .opacity(open || intoTab ? 1 : 0)
                            .animation(open ? (intoTab ? IslandMotion.tabOpen : IslandMotion.open)
                                            : .easeOut(duration: IslandMotion.contentFadeOut),
                                       value: open)
                            .allowsHitTesting(open)
                            .transition(.opacity)
                    }
                }
                // Outside the card it is for, which comes and goes: one made
                // with the card would start where the outline is going, and
                // stand at its full size round a card still growing.
                //
                // Into a tab the card's contents shrink with it, as a window
                // does into the Dock, and grow with it on the way out. In the
                // notch they keep their size and it closes over the middle of them.
                .modifier(IslandCardFit(shape: outline, top: earOffset,
                                        lead: intoTab || open ? 0 : (islandWidth - size.width) / 2,
                                        full: intoTab && (!open || opening || tabMorph) ? size : nil,
                                        tab: IslandTabLayout.size(slots: state.tabSlots.count)))

                // Snow coming down, in season: over the cards and under Mochi and
                // the site. Faint, blended so it can only lighten, and no clicks.
                IslandSnowfallLayer(state: state, width: islandWidth, height: islandHeight, foot: snowFoot)
                    .clipShape(outline)
                    .allowsHitTesting(false)

                // Single BotPlacement — always alive in the view tree so spring animations
                // fire from the current position (e.g. choose at 60,101) when canvas deactivates.
                // Hidden during upload canvas or greeting (both draw their own Mochi).
                BotPlacement(state: state, islandW: islandWidth, islandH: islandHeight,
                             asleep: charactersOff || tabWearsOther || tabWithoutMochi, twin: twin)
                    // Keep idle animations inside the resting strip. Expanded views
                    // retain the panel's full height for particles and hands.
                    // In the hand a tab is its body alone, so he keeps to that.
                    .mask(alignment: .topLeading) {
                        let over = state.islandPlacement.isCarried ? snowRise : 0
                        Rectangle().frame(width: islandWidth,
                                          height: state.mode == .expanded
                                              ? IslandWindowController.panelHeight : max(0, islandHeight - 2 * over))
                            .offset(y: over)
                    }
                    .opacity(uploadActive || greetingActive || charactersOff || tabWearsOther
                             || tabWithoutMochi ? 0 : 1)
                    .animation(.easeInOut(duration: 0.25),
                               value: uploadActive || greetingActive || charactersOff || tabWearsOther
                                   || tabWithoutMochi)

                // The site draws itself over the island: it is a web view, not a
                // card, and it wants the whole of the space.
                if !twin && state.mode == .expanded && state.view == .web {
                    NotchSiteView(state: state)
                        .frame(width: islandWidth, height: islandHeight)
                        .clipShape(outline)
                        .transition(.opacity)
                }

                if !twin { CountdownBar(state: state, islandW: islandWidth) }

                Group {
                    if state.mode == .compact {
                        // Docked, the bar stands up as a tab with a column of
                        // slots under Mochi — the cue, the characters, what is
                        // pinned, the "+" — and nothing of the bar's right-hand
                        // side applies.
                        IslandCompactContent(state: state, hydration: hydration, timer: timer,
                                             width: islandWidth, height: islandHeight, stand: intoTab ? 1 : 0)
                            // Back from a card, a tab's column waits until the
                            // card is most of the way to being a tab again: in at
                            // once, its buttons sat on a wide black card. And it is
                            // gone as the card starts out of it.
                            .transition(intoTab
                                ? .asymmetric(
                                    insertion: state.foldingCard ? AnyTransition.opacity.animation(
                                        .easeOut(duration: IslandMotion.tabContentFadeIn)
                                            .delay(IslandMotion.tabContentDelay)) : .opacity,
                                    removal: AnyTransition.opacity.animation(.easeOut(duration: 0.1)))
                                : .opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.25), value: state.mode == .compact)
                // A long tab is taller than most cards: what is left of its
                // column as one opens, or already back as it folds, stays on
                // the black. At rest it is not cut: a button in the hand may
                // go past the end of it.
                .frame(width: islandWidth, height: islandHeight, alignment: .topLeading)
                .clipShape(IslandColumnClip(outline: outline, loose: state.mode == .compact && !state.foldingCard))
            }
            .frame(width: islandWidth, height: islandHeight, alignment: .topLeading)
            .coordinateSpace(.named(SendGlowSpace.island))
            .islandRide(islandBounds, state.islandPlacement)
        }
        .onChange(of: state.mode) { oldMode, newMode in
            let shrinking = modeOrder(newMode) < modeOrder(oldMode)
            let (w, h) = islandSize(mode: newMode, view: state.view,
                                    progress: state.uploadProgress,
                                    nw: state.notchWidth, nh: state.notchHeight,
                                    home: state.homeContent, player: state.homeShowsPlayer,
                                                           large: state.largeIslandSize,
                                                           attachments: state.replyAttachments.count,
                                                           notice: state.replyNotice != nil,
                                bodyOverflow: state.messageBodyOverflow,
                                form: state.islandPlacement.form,
                                tabSlots: state.tabSlots.count)
            let cr  = newMode == .expanded ? IslandConst.expandedCorner : IslandConst.roundedCorner
            let tr: CGFloat = 0
            // Opening is left exactly as it was. Only the close is given the
            // distance, so folding a full screen away stops being the same
            // 0.22 s as a card giving back sixteen points.
            // Into a docked tab the fold is its own, slower spring: nothing
            // hides the end of it the way the notch does.
            let onTab = state.islandPlacement.form == .tab
            // Carried, the size follows the carry's spring (`setMode`).
            let anim = state.islandPlacement.isCarried
                ? IslandMotion.carryMorph
                : IslandMotion.modeChange(shrinking: shrinking,
                                          travel: max(abs(w - islandWidth), abs(h - islandHeight)),
                                          onTab: onTab)
            // The closing card's contents keep the size they had while they
            // go, and leave once they have: faded into the notch, shrunk with
            // the card into a tab, which takes the whole spring to finish.
            if !twin && shrinking && state.foldingCard {
                foldSize = CGSize(width: islandWidth, height: max(0, islandHeight - earOffset))
                foldGeneration += 1
                let generation = foldGeneration
                let hold = onTab ? IslandMotion.tabMorphDuration : IslandMotion.contentFadeOut + 0.06
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(hold))
                    guard generation == foldGeneration else { return }
                    foldSize = nil
                    if state.mode != .expanded { state.foldingPage = nil }
                }
            } else if newMode == .expanded {
                foldGeneration += 1
                foldSize = nil
            }
            // Out of a tab the contents grow with the card, the fold played
            // forwards, for as long as the spring runs. Only then: a card
            // that changes size while open lays its contents out afresh.
            if newMode == .expanded && onTab && !state.islandPlacement.isCarried {
                tabMorphGeneration += 1
                let generation = tabMorphGeneration
                tabMorph = true
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(IslandMotion.tabMorphDuration + 0.2))
                    guard generation == tabMorphGeneration else { return }
                    tabMorph = false
                }
            } else {
                tabMorphGeneration += 1
                tabMorph = false
            }
            withAnimation(anim) {
                // With the size, never before it: told apart they are drawn
                // apart, and the contents are laid out at the bar's size after
                // all, to spring from there.
                drawnMode        = newMode
                islandWidth      = w
                islandHeight     = (newMode == .expanded && state.view == .prompt) ? chatPromptHeight : h
                cornerRadius     = cr
                islandTopRadius  = tr
                tabShoulder      = shoulder(mode: newMode)
                islandEars       = ears(mode: newMode)
            }
        }
        // Picked up or put down, it may also have come out of hiding or lain
        // down: one spring for all of it (`IslandMotion.carryMorph`).
        .onChange(of: state.islandPlacement.isCarried) { _, _ in
            withAnimation(IslandMotion.carryMorph) {
                tabShoulder = shoulder(mode: state.mode)
                islandEars  = ears(mode: state.mode)
            }
        }
        // The tab grew or shrank: something pinned or unpinned, a cue come or
        // gone, a character shown or hidden. The controller moves the panel
        // and the copies; the outline springs here, on the same curve.
        .onChange(of: state.tabSlots.count) { _, _ in
            guard state.mode == .compact, state.islandPlacement.form == .tab else { return }
            let (w, h) = islandSize(mode: state.mode, view: state.view,
                                    progress: state.uploadProgress,
                                    nw: state.notchWidth, nh: state.notchHeight,
                                    home: state.homeContent, player: state.homeShowsPlayer,
                                    large: state.largeIslandSize,
                                    bodyOverflow: state.messageBodyOverflow,
                                    form: state.islandPlacement.form,
                                    tabSlots: state.tabSlots.count)
            withAnimation(openSpring) {
                islandWidth  = w
                islandHeight = h
            }
        }
        // The island changed size without changing state: it moved to a display
        // that measures differently, a height preference was dragged, or it was
        // docked, or carried over a side strip, where the resting bar stands up
        // as a tab. One watch for all of it: with one for the display and one
        // for the shape, the first sized a bar for a place that wanted a tab.
        .onChange(of: IslandStand(geometry: state.screenGeometry, form: state.islandPlacement.form,
                                  arrivals: state.islandSpot.arrivals)) { old, new in
            restand(from: old, to: new)
        }
        // On another display and still: whatever was missed on the way there is
        // put right now rather than at the next thing to change.
        .onChange(of: state.islandSettles) { _, _ in settleArrival() }
        .onChange(of: state.view) { _, newView in
            guard state.mode == .expanded else { return }
            // Deactivate engine if user navigates outside the upload flow
            let uploadViews: Set<IslandView> = [.upload, .uploading, .choose]
            if UploadSequenceEngine.shared.isActive && !uploadViews.contains(newView) {
                UploadSequenceEngine.shared.deactivate()
            }
            let (w, h) = islandSize(mode: .expanded, view: newView,
                                    progress: state.uploadProgress,
                                    nw: state.notchWidth, nh: state.notchHeight,
                                    home: state.homeContent, player: state.homeShowsPlayer,
                                                           large: state.largeIslandSize,
                                                           attachments: state.replyAttachments.count,
                                                           notice: state.replyNotice != nil,
                                bodyOverflow: state.messageBodyOverflow,
                                form: state.islandPlacement.form,
                                tabSlots: state.tabSlots.count)
            withAnimation(IslandMotion.grow(travel: max(abs(w - islandWidth), abs(h - islandHeight)))) {
                islandWidth  = w
                islandHeight = newView == .prompt ? chatPromptHeight : h
            }
        }
        .onChange(of: state.chatHistory.count) { _, _ in
            guard state.mode == .expanded, state.view == .prompt else { return }
            withAnimation(openSpring) { islandHeight = chatPromptHeight }
        }
        // Attaching or removing a file, and a message long enough to have been
        // let past its two lines, are what change a reply card's height.
        // Nothing else here watches for either.
        .onChange(of: state.replyAttachments.count) { _, _ in resizeForAttachments() }
        .onChange(of: state.replyNotice) { _, _ in resizeForAttachments() }
        .onChange(of: state.messageBodyOverflow) { _, _ in resizeForAttachments() }
        .onAppear { applyInitialGeometry() }
        .onReceive(NotificationCenter.default.publisher(for: .botGreet)) { _ in
            greetNotif.toggle()
        }
    }

    /// The black, with what lights round it and on it: all of it on the one
    /// spring (`IslandSeat`).
    private func slab(_ outline: IslandShape) -> some View {
        IslandSeat(shape: outline, placement: state.islandPlacement) { outline, origin in
            // What a sent message lights: around the black, then on it, under
            // everything else the island draws (`SendGlow`).
            SendGlowHalo(shape: outline, radius: state.mode == .expanded ? 17 : 8)
            DragTourHalo(shape: outline)

            // What is left of a timer, as a light round the same edge.
            Color.clear
                .frame(width: outline.width, height: outline.height)
                .modifier(TimerLightHalo(shape: outline))
                .modifier(NewYearLightHalo(shape: outline, isLit: !twin && !state.islandPlacement.isCarried))
                .allowsHitTesting(false)
                // One light at a time round the same edge.
                .opacity(messageLight.isOn ? 0 : 1)
                .animation(.easeInOut(duration: MessageLightMotion.rise), value: messageLight.isOn)

            // A message waiting to be answered, and then answered.
            Color.clear
                .frame(width: outline.width, height: outline.height)
                .modifier(MessageLightHalo(shape: outline, origin: origin, panel: state.islandPlacement.metrics.panel))
                .allowsHitTesting(false)

            // Black island shape
            outline.fill(Color.black)

            Group {
                SendGlowWash(width: outline.width, height: outline.height)
                DragTourWash(width: outline.width, height: outline.height)
            }
            // More than once over: a pixel the outline only half covers would
            // keep half its black, a dark rim round a lit island.
            .mask { ZStack { outline.fill(); outline.fill(); outline.fill() } }
        }
    }

    /// What the island's resting size and outline depend on, beside its mode.
    private struct IslandStand: Equatable {
        var geometry: IslandScreenGeometry
        var form: IslandAnchor.Form
        var arrivals: Int
    }

    /// A card has been asked for and the outline has not been told yet.
    private var opening: Bool { state.mode == .expanded && drawnMode != .expanded }

    /// The size the card's contents are laid out at: from their very first pass
    /// the one the card is going to, or they would spring there from the bar's
    /// while the card grew; and the one they had, while it closes on them.
    private var contentSize: CGSize {
        if state.mode != .expanded, let foldSize { return foldSize }
        // At rest in a tab, the one a card opened now would have: there is
        // nothing to see, and the first one has no way to come from.
        let atRest = state.mode != .expanded && state.islandPlacement.form == .tab
        let size = opening || atRest ? standingSize(.expanded) : islandBounds
        return CGSize(width: size.width, height: max(0, size.height - earOffset))
    }

    /// The size the island has here: as it is now, or as a card.
    private func standingSize(_ mode: IslandMode? = nil) -> CGSize {
        let mode = mode ?? state.mode
        let (w, h) = islandSize(mode: mode, view: state.view,
                                progress: state.uploadProgress,
                                nw: state.notchWidth, nh: state.notchHeight,
                                home: state.homeContent, player: state.homeShowsPlayer,
                                large: state.largeIslandSize,
                                attachments: state.replyAttachments.count,
                                notice: state.replyNotice != nil,
                                bodyOverflow: state.messageBodyOverflow,
                                form: state.islandPlacement.form,
                                tabSlots: state.tabSlots.count)
        let isPrompt: Bool = mode == .expanded && state.view == .prompt
        return CGSize(width: w, height: isPrompt ? chatPromptHeight : h)
    }

    /// Another display, or another shape: straight to it when the island was
    /// put down there (`AppState.placementSnap`), on a spring otherwise. Bar to
    /// tab is one thing turning, so its size and its shoulders share one.
    private func restand(from old: IslandStand, to new: IslandStand) {
        let resting: Bool = state.mode != .expanded
        if resting && state.placementSnap {
            standStill(arriving: true)
            return
        }
        let turned: Bool = resting && old.form != new.form
        // An open card is the same card whatever it folds into.
        guard turned || old.geometry != new.geometry else { return }
        let size = standingSize()
        withAnimation(turned || state.islandPlacement.isCarried ? IslandMotion.carryMorph : openSpring) {
            islandWidth  = size.width
            islandHeight = size.height
            if turned {
                tabShoulder = shoulder(mode: state.mode)
                islandEars  = ears(mode: state.mode)
            }
        }
    }

    /// The hop is over. A resting island that is not drawn as what it is where
    /// it stands goes straight to that: a bar's width against the side is never
    /// left there.
    private func settleArrival() {
        guard state.mode != .expanded, !state.islandPlacement.isCarried else { return }
        let size = standingSize()
        guard islandBounds != size || tabShoulder != shoulder(mode: state.mode)
                || islandEars != ears(mode: state.mode) else { return }
        if !twin, abs(islandWidth - size.width) > 0.5 || abs(islandHeight - size.height) > 0.5 {
            appendAppLog("island.log", "drawn \(Int(islandWidth))×\(Int(islandHeight)) where it is "
                         + "\(Int(size.width))×\(Int(size.height)): put right")
        }
        standStill(arriving: false)
    }

    /// The resting island as it is here, at once, with a fold or a grow still
    /// running ended: it was put down on another display, where it is that and
    /// nothing else (`AppState.placementSnap`).
    ///
    /// `arriving` leaves everything a hair off, which `settleArrival` takes
    /// back. Between two displays that hold the same tab nothing else changes,
    /// and what does not change stays on its spring (`IslandMotion.still`).
    private func standStill(arriving: Bool) {
        foldGeneration += 1
        foldSize = nil
        tabMorphGeneration += 1
        tabMorph = false
        let size = standingSize()
        let hair: CGFloat = arriving ? 0.001 : 0
        withTransaction(IslandMotion.still) {
            islandBounds    = CGSize(width: size.width + hair, height: size.height + hair)
            cornerRadius    = IslandConst.roundedCorner + hair
            islandTopRadius = 0
            tabShoulder     = abs(shoulder(mode: state.mode) - hair)
            islandEars      = abs(ears(mode: state.mode) - hair)
        }
    }

    /// The first frame's size and corners. A method, not the `onAppear`
    /// closure's body: Swift types a multi-statement closure as one expression,
    /// and Xcode 26's compiler gave up on this one in Release ("unable to
    /// type-check this expression in reasonable time") once the shoulder line
    /// joined it. Statements in a method are checked one at a time.
    private func applyInitialGeometry() {
        let (w, h) = islandSize(mode: state.mode, view: state.view,
                                progress: state.uploadProgress,
                                nw: state.notchWidth, nh: state.notchHeight,
                                home: state.homeContent, player: state.homeShowsPlayer,
                                large: state.largeIslandSize,
                                attachments: state.replyAttachments.count,
                                notice: state.replyNotice != nil,
                                bodyOverflow: state.messageBodyOverflow,
                                form: state.islandPlacement.form,
                                tabSlots: state.tabSlots.count)
        let isPrompt: Bool = state.view == .prompt
        let isExpanded: Bool = state.mode == .expanded
        drawnMode        = state.mode
        islandWidth      = w
        islandHeight     = isPrompt ? chatPromptHeight : h
        cornerRadius     = isExpanded ? IslandConst.expandedCorner : IslandConst.roundedCorner
        islandTopRadius  = 0
        tabShoulder      = shoulder(mode: state.mode)
        islandEars       = ears(mode: state.mode)
    }

    private func modeOrder(_ m: IslandMode) -> Int {
        switch m { case .hidden: return 0; case .compact: return 1; case .expanded: return 2 }
    }

    /// The shoulders are the tab's alone: the strip and the card are what they
    /// were. In the hand it keeps their room, so that its body is the size it
    /// will be once it is docked, and shows none of them (`IslandShape.gap`).
    private func shoulder(mode: IslandMode) -> CGFloat {
        mode == .compact && state.islandPlacement.form == .tab ? 1 : 0
    }

    /// The ears are a bar's or a card's whenever it rests against a bezel —
    /// the top, the bottom, a side, the notch itself — and not hidden, where
    /// the strip has no room for them. The tab has its shoulders instead. Out
    /// in the open there is no bezel to draw them on, and in the hand they go
    /// as the island leaves it (`IslandShape.gap`).
    private func ears(mode: IslandMode) -> CGFloat {
        mode != .hidden && shoulder(mode: mode) == 0 ? 1 : 0
    }
}

// MARK: - What the resting island holds

/// The bar's right-hand side, or the docked tab's column under Mochi, laid out
/// from the island as it is at this very frame.
///
/// They used to be laid out from the size the island was going to have, and to
/// cross-fade: over a side strip the column stood at full height across a bar
/// that had not stood up yet, and the bar's characters hung in the air where its
/// end had been. The bar's go before it is a third of the way up, and the
/// column comes once there is a tab to hold it.
private struct IslandCompactContent: View, Animatable {
    @ObservedObject var state: AppState
    @ObservedObject var hydration: HydrationStore
    @ObservedObject var timer: FocusTimer
    var width: CGFloat
    var height: CGFloat
    /// 0 lying down as the bar, 1 stood up as the tab.
    var stand: CGFloat

    nonisolated var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { .init(.init(width, height), stand) }
        set {
            width  = newValue.first.first
            height = newValue.first.second
            stand  = newValue.second
        }
    }

    var body: some View {
        let bar = 1 - IslandMotion.smooth(0, 0.3, stand)
        let column = IslandMotion.smooth(0.72, 1, stand)
        ZStack(alignment: .topLeading) {
            Color.clear
            if bar > 0 {
                barSide(shift: 10 * (1 - bar), scale: 0.6 + 0.4 * bar)
                    .opacity(bar)
                    .transition(.identity)
            }
            if column > 0 {
                let size = IslandTabLayout.size(slots: state.tabSlots.count)
                // In the middle of what is becoming the tab, and exactly the
                // tab's own place once it is one.
                IslandTabContent(state: state, hydration: hydration)
                    .scaleEffect(0.6 + 0.4 * column)
                    .opacity(column)
                    .position(x: size.width / 2 + (width - size.width) / 2 * (1 - column),
                              y: size.height / 2 + (height - size.height) / 2 * (1 - column))
                    .transition(.identity)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    @ViewBuilder
    private func barSide(shift: CGFloat, scale: CGFloat) -> some View {
        let resting = IslandRestingLayout(width: width, height: height)
        // A running timer takes the right-hand slot from the mini
        // grid. Both sides of the compact bar are spoken for —
        // Mochi on the left, this on the right — and the middle is
        // the physical notch, where nothing can be drawn.
        if timer.isEngaged {
            CompactTimerBadge()
                .frame(maxWidth: CompactTimerBadge.reach)
                .scaleEffect(scale)
                .position(x: width - CompactTimerBadge.reach / 2 + shift, y: height / 2)
                .transition(.opacity)
        } else if hydration.enabled && hydration.awaiting {
            // A reminder nobody has answered yet: the glass waits
            // here until they do. Only then — the rest of the time
            // this side of the bar is the mini grid's, as before.
            CompactHydrationCue(level: hydration.level)
                .scaleEffect(scale)
                .position(x: width - 40 + shift, y: height / 2)
                .transition(.opacity)
        } else if !state.hideCharacters {
            // Four little faces and nothing else, so with the
            // characters off this side of the bar simply goes
            // quiet. Mochi keeps the left.
            CompactMiniGrid(state: state)
                .scaleEffect(resting.miniGridScale * scale)
                .position(x: width - 40 + shift, y: height / 2)
                .transition(.opacity)
        }
    }
}

// MARK: - Island shape
//
// topRadius > 0  → convex rounded top corners (expanded mode)
// topRadius < 0  → concave ear cutouts, |topRadius| = ear radius (compact/notch mode)
// topRadius = 0  → sharp top corners (transient during animation)

struct IslandShape: Shape {
    var width: CGFloat
    var height: CGFloat
    var cornerRadius: CGFloat   // bottom corners
    var topRadius: CGFloat      // see above
    /// The bezel the island is pressed against, whose two corners stay square.
    /// `.top` — the notch — is the shape it has always had, drawn exactly as
    /// before. The bottom and the sides square theirs and round the other
    /// three; nil, out in the open, rounds all four.
    var square: IslandAnchor.Bezel? = .top
    /// How far a docked tab's shoulders have grown in, 0…1. At 1 a tab against
    /// a side is `IslandTabLayout`'s outline — concave ears into the bezel,
    /// convex corners into the inner side; at 0 it is the rectangle below,
    /// square against the bezel, so the two spring into each other.
    var shoulder: CGFloat = 0
    /// How far a bar's or a card's ears have grown, 0…1. At 1 the island
    /// keeps its whole rectangle and two concave fillets outside it, at its
    /// corners on the bezel, flow the black into the edge
    /// (`IslandTabLayout.earsPath`, the prototype's own ears).
    var ears: CGFloat = 0
    /// How far the island is off that bezel. The ears and the shoulders draw
    /// in as it leaves the edge and its corners there round, all of it over the
    /// first `IslandPlacement.loose`: they exist only where they touch it.
    var gap: CGFloat = 0

    var animatableData: AnimatablePair<AnimatablePair<AnimatablePair<AnimatablePair<AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat>, CGFloat>, CGFloat>, CGFloat>, CGFloat> {
        get { .init(.init(.init(.init(.init(.init(width, height), cornerRadius), topRadius), shoulder), ears), gap) }
        set {
            width        = newValue.first.first.first.first.first.first
            height       = newValue.first.first.first.first.first.second
            cornerRadius = newValue.first.first.first.first.second
            topRadius    = newValue.first.first.first.second
            shoulder     = newValue.first.first.second
            ears         = newValue.first.second
            gap          = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let s = min(1, max(0, shoulder))
        // A tab's corners are its own.
        let cr = max(0, cornerRadius + (IslandTabLayout.cornerRadius - cornerRadius) * s)
        var p  = Path()

        // Leaving its bezel, the ears draw in first and then the corners round.
        let touch = 1 - IslandMotion.smooth(0, IslandPlacement.loose, abs(gap))
        let flare = max(0, 2 * touch - 1), round = 1 - min(1, 2 * touch)
        // What a tab's shoulders leave of its height, above and below its body.
        let inset = IslandTabLayout.earRadius * s

        // The docked tab, OpenBot's dock: shoulders part-way grown are the
        // ear scaled and the corner between the rectangle's and the tab's.
        if s * flare > 0.001, let side = square, side == .left || side == .right {
            let ear = inset * flare
            return Path(IslandTabLayout.outlinePath(
                width: width, height: height - 2 * (inset - ear), mirrored: side == .right,
                ear: ear, corner: cr)).offsetBy(dx: 0, dy: inset - ear)
        }

        // Against any other bezel the island keeps its whole rectangle, drawn
        // below as it always was, and grows two ears outside it where its
        // corners meet the edge.
        if ears * flare > 0.001, let bezel = square {
            p.addPath(Path(IslandTabLayout.earsPath(width: width, height: height, bezel: bezel,
                                                    ear: IslandTabLayout.bezelEar * min(1, ears) * flare)))
        }

        if square != .top || round > 0.001 || s > 0.001 {
            // Every corner rounded but the two on the bezel, which round too
            // as the island is lifted off it. A tab off its bezel is the body
            // between its shoulders.
            let height = max(0, self.height - 2 * inset)
            let r = min(cr, width / 2, height / 2)
            let b = r * round
            let tl: CGFloat = square == .bottom || square == .right ? r : b
            let tr: CGFloat = square == .bottom || square == .left ? r : b
            let br: CGFloat = square == .top || square == .left ? r : b
            let bl: CGFloat = square == .top || square == .right ? r : b
            let c: (CGFloat, CGFloat, CGFloat, CGFloat) = square == nil ? (r, r, r, r) : (tl, tr, br, bl)
            p.move(to: CGPoint(x: c.0, y: 0))
            p.addLine(to: CGPoint(x: width - c.1, y: 0))
            p.addArc(center: CGPoint(x: width - c.1, y: c.1), radius: c.1,
                     startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
            p.addLine(to: CGPoint(x: width, y: height - c.2))
            p.addArc(center: CGPoint(x: width - c.2, y: height - c.2), radius: c.2,
                     startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
            p.addLine(to: CGPoint(x: c.3, y: height))
            p.addArc(center: CGPoint(x: c.3, y: height - c.3), radius: c.3,
                     startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
            p.addLine(to: CGPoint(x: 0, y: c.0))
            p.addArc(center: CGPoint(x: c.0, y: c.0), radius: c.0,
                     startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
            p.closeSubpath()
            return inset > 0 ? p.offsetBy(dx: 0, dy: inset) : p
        }

        if topRadius >= 0 {
            // ── Convex rounded top corners (expanded) ──────────────────────────
            let tr = min(topRadius, min(width / 2, height / 2))
            p.move(to: CGPoint(x: tr, y: 0))
            p.addLine(to: CGPoint(x: width - tr, y: 0))
            // Top-right convex corner
            p.addArc(center: CGPoint(x: width - tr, y: tr), radius: tr,
                     startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
            // Right edge
            p.addLine(to: CGPoint(x: width, y: height - cr))
            // Bottom-right corner
            p.addArc(center: CGPoint(x: width - cr, y: height - cr), radius: cr,
                     startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
            // Bottom edge
            p.addLine(to: CGPoint(x: cr, y: height))
            // Bottom-left corner
            p.addArc(center: CGPoint(x: cr, y: height - cr), radius: cr,
                     startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
            // Left edge
            p.addLine(to: CGPoint(x: 0, y: tr))
            // Top-left convex corner
            p.addArc(center: CGPoint(x: tr, y: tr), radius: tr,
                     startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        } else {
            // ── Concave ear cutouts (compact / notch) ─────────────────────────
            let er = -topRadius   // positive ear radius
            p.move(to: CGPoint(x: 0, y: 0))
            // Top-left ear
            p.addArc(center: CGPoint(x: 0, y: er), radius: er,
                     startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
            // Top edge
            p.addLine(to: CGPoint(x: width - er, y: er))
            // Top-right ear
            p.addArc(center: CGPoint(x: width, y: er), radius: er,
                     startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
            // Right edge
            p.addLine(to: CGPoint(x: width, y: height - cr))
            // Bottom-right corner
            p.addArc(center: CGPoint(x: width - cr, y: height - cr), radius: cr,
                     startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
            // Bottom edge
            p.addLine(to: CGPoint(x: cr, y: height))
            // Bottom-left corner
            p.addArc(center: CGPoint(x: cr, y: height - cr), radius: cr,
                     startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
            // Left edge back to top-left corner
            p.addLine(to: CGPoint(x: 0, y: 0))
        }

        p.closeSubpath()
        return p
    }
}

// MARK: - Bot placement helper

struct BotPlacement: View {
    @ObservedObject var state: AppState
    let islandW: CGFloat
    let islandH: CGFloat

    /// Faded out *and* stopped. A canvas behind an opacity of zero still
    /// costs a frame every 16 ms, and the island promises not to.
    var asleep: Bool = false
    var twin: Bool = false

    /// In the hand, or put down so lately that it is still settling.
    @State private var inHand = false
    @State private var handGeneration = 0

    var body: some View {
        let (cx, slotCy, diameter, opacity) = botPosition(mode: state.mode, view: state.view, islandW: islandW, islandH: islandH, uploadProgress: state.uploadProgress, hasNotch: state.drawsInNotch, home: state.homeContent, player: state.homeShowsPlayer, tabMochiSlot: state.tabMochiSlot)
        // Dragged down a docked tab he rides under the pointer, like any
        // other button in hand; everywhere else his slot's centre is it.
        let cy = state.tabMochiDragY ?? slotCy
        // …and he rides it without a spring, which at 0.5 s would leave him
        // half a column behind the hand.
        // On a docked tab he goes with the card on its spring, out and back,
        // rather than bouncing in on his own after it.
        // In the hand, and as it is put down, he goes with the island: on a
        // spring of his own he was outside the shape for half of every change.
        let settling: Animation? = state.tabDrag == nil && !state.placementSnap
            ? (inHand || state.islandPlacement.isCarried ? IslandMotion.carryMorph
               : state.islandPlacement.form == .tab ? IslandMotion.tabClose
               : .spring(response: 0.5, dampingFraction: 0.72)) : nil
        let canvasSize = diameter / 0.6
        let overhang: CGFloat = 40
        let isUploading = state.view == .uploading

        Group {
            // No glow in uploading mode — the tiny dot doesn't need it.
            // On a resting island it is there unseen, rather than taken out:
            // a view on its way out fades where it last was, and an island
            // that hopped to another display mid-fold left the card's glow
            // hanging in the air over there.
            if !isUploading {
                Circle()
                    .fill(RadialGradient(
                        gradient: Gradient(stops: [
                            .init(color: botGlowColor(state.displayState), location: 0),
                            .init(color: .clear, location: 0.62)
                        ]),
                        center: .center,
                        startRadius: 0,
                        endRadius: diameter * 1.1
                    ))
                    .frame(width: diameter * 2.2, height: diameter * 2.2)
                    .blur(radius: 6)
                    .opacity(state.mode == .expanded ? botGlowOpacity(state.displayState) : 0)
                    .position(x: cx, y: cy)
                    .animation(.easeInOut(duration: 0.4), value: state.displayState)
            }

            // Uploading: no particle overhang (no hearts during upload), positioned directly at cy.
            // BotEngine cy = H/2 + 0 + oy*R + R*0.06 ≈ H/2 (body centered in canvas).
            // With .position(x:y:) placing the frame center at (uploadCx, cy), bot is at cy ✓.
            //
            // Normal: extra 40pt canvas at top for heart particles; position offset up by 20pt;
            // BotEngine compensates with cy = H/2 + particleOverhang/2 + oy*R + R*0.06.
            if isUploading {
                TimelineView(.animation) { tl in
                    let elapsed: Double = {
                        guard let start = state.uploadStartTime else { return 0 }
                        return tl.date.timeIntervalSince(start)
                    }()
                    let t = min(1.0, max(0, elapsed / state.uploadDuration))
                    // cx = 36 + 526*t: bot center at fill right edge (bar left=36, width=526)
                    let uploadCx = 36 + CGFloat(t * (2 - t)) * 526
                    BotCanvasView(state: state, particleOverhang: 0)
                        .frame(width: canvasSize, height: canvasSize)
                        .opacity(state.isDraggingBot ? 0 : opacity)
                        .position(x: uploadCx, y: cy)
                }
                .transition(.scale(scale: 0.01, anchor: .center).combined(with: .opacity))
            } else {
                BotCanvasView(state: state, particleOverhang: overhang, asleep: asleep, seat: twin ? .twin : .island)
                    .frame(width: canvasSize, height: canvasSize + overhang)
                    .opacity(state.isDraggingBot ? 0 : opacity)
                    .position(x: cx, y: cy - overhang / 2)
                    .animation(settling, value: cx)
                    .animation(settling, value: cy)
                    .animation(settling, value: canvasSize)
                    .transition(.scale(scale: 0.01, anchor: .center).combined(with: .opacity))
            }
        }
        // Branch switch (uploading ↔ normal) animates with a fast spring: uploading dot
        // scales out at bar-end while normal bot scales in at choose position.
        .animation(.spring(response: 0.36, dampingFraction: 0.72), value: isUploading)
        .onChange(of: state.islandPlacement.isCarried, initial: true) { _, carried in
            handGeneration += 1
            guard !carried else {
                inHand = true
                return
            }
            guard inHand else { return }
            let generation = handGeneration
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(IslandMotion.tabMorphDuration))
                if generation == handGeneration { inHand = false }
            }
        }
        // Slap, drag, and hover are handled by the AppKit NSEvent monitor in
        // IslandWindowController — not SwiftUI gestures — so this is safe.
        .allowsHitTesting(false)
    }

    private func botGlowColor(_ s: BotState) -> Color {
        switch s {
        case .working:   return Color(hex: "#3B9EFF")
        case .thinking:  return Color(hex: "#A78BFA")
        case .searching: return Color(hex: "#6366F1")
        case .approval:  return Color(hex: "#F5A524")
        case .error:     return Color(hex: "#F4505E")
        case .finished:  return Color(hex: "#34D399")
        case .ratelimit: return Color(hex: "#F59E0B")
        default:         return Color.white
        }
    }

    private func botGlowOpacity(_ s: BotState) -> Double {
        switch s {
        case .idle, .sleeping: return 0.15
        case .dizzy:           return 0.0
        default:               return 0.65
        }
    }
}

/// `tabMochiSlot` is which slot of a docked tab Mochi stands in — he can be
/// dragged down the column like any other button — or nil when he has been
/// right-clicked off it, where there is nothing of him to draw.
func botPosition(mode: IslandMode, view rawView: IslandView, islandW: CGFloat, islandH: CGFloat, uploadProgress: Double, hasNotch: Bool = true, home: HomeContent = .automatic, player: Bool = false, tabMochiSlot: Int? = 0) -> (CGFloat, CGFloat, CGFloat, Double) {
    let view = rawView.layoutTwin(home: home, player: player)
    let resting = IslandRestingLayout(width: islandW, height: islandH)
    switch mode {
    // A docked island hidden as a strip on the edge has no room for him.
    case .hidden where resting.isVertical:
        return (islandW / 2, islandH / 2, 0, 0)
    case .hidden:
        return hasNotch ? (46, 16, 6, 0)
            : (islandW / 2, resting.botCenterY, resting.botDiameter, 1)
    // Stood up as a docked tab: his slot of the column, a disc wide — and
    // nowhere at all once he has been taken off it.
    case .compact where resting.isVertical:
        guard let slot = tabMochiSlot else { return (islandW / 2, islandH / 2, 0, 0) }
        let c = IslandTabLayout.slotCenter(slot)
        return (c.x, c.y, IslandTabLayout.disc, 1)
    case .compact:
        return (resting.botCenter.x, resting.botCenter.y, resting.botDiameter, 1)
    case .expanded:
        let layout = IslandConst.viewLayouts[view]!
        let diameter = layout.botDiameter
        // Uploading: Mochi dot rides the leading edge of the progress fill.
        // Bar in island coords: left=36, width=526. cx = 36 + progress*526 (dot center at fill right edge).
        // cy comes from ViewLayout.botY (bar center in island coords).
        if view == .uploading {
            let cx = 36 + CGFloat(uploadProgress) * 526
            return (cx, layout.botY ?? 103, diameter, 1)
        }
        let cx = layout.botX
        let cy: CGFloat
        if let fixedY = layout.botY {
            cy = fixedY
        } else {
            // Center of the fixed 84pt card (VStack top=8, header=34 → content starts at y=42)
            let headerBottom: CGFloat = 42
            let cardH: CGFloat = 84
            // A message card that grew to hold its text grows downwards, and
            // Mochi follows it half way.
            //
            // Not all the way: centring him in the whole 650 puts him level
            // with the middle of a paragraph, a long way under the name he
            // belongs to. Not at all either, which is where he was — pinned at
            // the top of a card three times his height, looking like he had
            // been left behind by it. Half of the growth reads as him sitting
            // with the message rather than above it, and still keeps him nearer
            // the top than the bottom.
            //
            // `botPosition` in windows/src/core/layout.ts holds the same
            // arithmetic, and the two have to agree.
            let grown = max(0, islandH - layout.height)
            let centreIn = min(islandH, layout.height + grown / 2)
            cy = headerBottom + (centreIn - headerBottom - cardH) / 2 + cardH / 2
        }
        return (cx, cy, diameter, 1)
    }
}

// MARK: - Countdown bar

struct CountdownBar: View {
    @ObservedObject var state: AppState
    let islandW: CGFloat
    @State private var barWidth: CGFloat = 0
    @State private var timer: Timer? = nil

    var body: some View {
        GeometryReader { _ in
            Rectangle()
                .fill(Color.white.opacity(0.35))
                .frame(width: barWidth, height: 2)
                .cornerRadius(2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .onAppear { startTimer() }
        .onDisappear { timer?.invalidate() }
    }

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            updateBar()
        }
    }

    /// The hairline that drains while a notification is holding itself open.
    ///
    /// Driven by `holdingUntil`, which the controller sets when a notification
    /// opens and clears the moment the pointer arrives — so the bar is on screen
    /// exactly when a timer is really running, and never while someone is
    /// reading the card with the cursor on it.
    private func updateBar() {
        let width = currentWidth()
        barWidth = width
        // The snow lies on the same edge, and a white hairline on white snow
        // is no hairline: it steps aside for as long as this is showing.
        IslandSnowInput.shared.setCounting(width > 0)
    }

    private func currentWidth() -> CGFloat {
        guard state.mode == .expanded, !state.isWriting, !state.viewHoldsIslandOpen,
              let until = state.holdingUntil else {
            return 0
        }
        var hold = state.autoCloseInterval
        #if !APPSTORE
        if state.view == .jarvis { hold = JarvisStore.shared.holdSeconds }
        #endif
        let total = hold + IslandMotion.openResponse
        let window = min(10.0, total * 0.6)
        let remaining = until.timeIntervalSince(.now)
        if remaining <= 0 {
            return 0
        } else if remaining < window {
            return max(0, CGFloat(remaining / window) * 160)
        } else {
            return 0
        }
    }
}

// MARK: - Island content (header + views, only in expanded mode)

struct IslandContentView: View {
    @ObservedObject var state: AppState

    /// The cards this opening has shown, and so the ones kept built.
    ///
    /// It used to be every `IslandView` at once, hidden with `opacity(0)`. All
    /// of them were made the moment the island opened, inside the frame that
    /// starts the spring, and laid out again on every frame of it: the player,
    /// the agenda, the composer, behind a hydration card nobody could see. On a
    /// hover that was most of the opening's frames dropped. Now a card is made
    /// when it is first asked for, and stays for the rest of the opening, so
    /// going back to one keeps what it held and fades the way it always did.
    /// Closing removes this view, and the set with it.
    @State private var built: Set<IslandView> = []

    /// What `ForEach` draws: the set, the card on screen (in the same pass it
    /// is asked for, rather than a frame later), and the question while one
    /// waits, whose `onDisappear` hands it back to the terminal on close.
    private var shown: [IslandView] {
        IslandView.allCases.filter {
            $0 == state.page || built.contains($0)
                || ($0 == .question && state.pendingQuestion != nil)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // `.confused` hides this row; the site replaces it. `NotchSiteView`
            // brings a bar of its own, and two of them in one 34 pt band is
            // what made the top read as two applications at once.
            //
            // Hiding is not enough for the site: invisible, these buttons would
            // still take the clicks meant for its own. Kept in the tree rather
            // than removed so the stack below keeps the height it was laid out
            // against.
            let headerHidden = state.page == .confused || state.page == .web || state.page == .newYear
            IslandHeader(state: state)
                .frame(height: 34)
                .opacity(headerHidden ? 0 : 1)
                .allowsHitTesting(!headerHidden)
                .animation(.easeInOut(duration: 0.2), value: headerHidden)

            ZStack {
                ForEach(shown, id: \.self) { v in
                    let active = state.page == v
                    // Views that fill available height instead of the fixed 98pt content frame:
                    // chat (prompt) is always flexible; mail is flexible only when active so
                    // it doesn't push the ZStack taller when inactive.
                    // A reply card with files on it, or the reason one was
                    // turned away, needs the room the 98 pt
                    // content frame does not have; with none it is the card it
                    // has always been, so this is conditional rather than a
                    // new permanent member of the set.
                    let replyHasFiles = ReplyAttachmentsRow.isNeeded(state)
                        && (v == .message || v == .overview || v == .direct)
                    // And a message let out to its whole height needs it for the
                    // same reason. `islandSize` already grows the panel for this
                    // — `messageHeight` adds the overflow and stops at the cap —
                    // but the card inside it was never told, so it stayed at 98
                    // while the black around it went to 650. That gap is what
                    // showed as an empty band under the reply bar, with the body
                    // pushing out through the clipped frame instead of scrolling.
                    let bodyIsTall = IslandView
                        .messageBodyFillsIsland(bodyOverflow: state.messageBodyOverflow)
                        && (v == .message || v == .overview || v == .direct)
                    // A screen fills its island the way the tall cards do; the
                    // hand-written list below stays for the ones that are tall
                    // for their own reasons.
                    let isTall = IslandConst.viewLayouts[v]?.sizeClass == .large
                        || v == .prompt || v == .timer || v == .newYear
                        || ((v == .mail || v == .messages || v == .compose || v == .hydration) && active)
                        || (v.isAgenda && active)
                        || (v.isJarvis && active && state.messageBodyOverflow > 0)
                        || (v == .overview && state.homeContent == .timer)
                        || (v == .overview && state.homeShowsPlayer)
                        || replyHasFiles
                        || bodyIsTall
                    let anim: Animation = active
                        ? .spring(response: 0.4, dampingFraction: 0.8).delay(0.16)
                        : .easeIn(duration: 0.16)
                    IslandViewContent(view: v, state: state)
                        .frame(maxWidth: .infinity)
                        .frame(height: isTall ? nil : 98)
                        .frame(minHeight: (isTall && !active) ? 0 : nil, maxHeight: isTall ? .infinity : nil)
                        .opacity(active ? 1 : 0)
                        .scaleEffect(active ? 1 : 0.97)
                        .allowsHitTesting(active)
                        .animation(anim, value: state.page)
                        // A card made for the first time arrives already
                        // active, so the modifiers above have nothing to
                        // animate from. This is the same entrance, on insertion.
                        .transition(.asymmetric(
                            insertion: AnyTransition.opacity
                                .combined(with: .scale(scale: 0.97))
                                .animation(.spring(response: 0.4, dampingFraction: 0.8).delay(0.16)),
                            removal: .identity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 10)
        }
        .onChange(of: state.page, initial: true) { _, v in built.insert(v) }
        .padding(.top, 8)
        .padding(.bottom, 10)
        .foregroundColor(Color(hex: "#F5F6F8"))
    }
}

// MARK: - Island header (tabs + icons)

struct IslandHeader: View {
    @ObservedObject var state: AppState

    var body: some View {
        HStack(spacing: 0) {
            // Split either side of the notch rather than piled on the left: the
            // three you reach for to do something, then the rest. No fourth one
            // for `.upload` — dragging a file over the island is what opens the
            // bin, so a tab onto an empty mailbox was a second door to the same
            // room.
            HStack(spacing: 5) {
                TabButton(icon: "house.fill", view: .overview, state: state)
                TabButton(mark: ChatSparkleIcon(), view: state.chatTabView, state: state, preAction: {
                    #if !APPSTORE
                    // Only the built-in chat can consume a window context, and reading the
                    // frontmost window title is an accessibility call worth skipping when
                    // the user asked for a website.
                    if state.chatTabView == .prompt, state.promptContext == nil {
                        state.promptContext = WindowContextCapture.captureActive(from: state.lastExternalApp)
                    }
                    #endif
                })
                // Not a TabButton: the clipboard is a window of its own, so this
                // opens it rather than changing which view the island shows.
                ClipboardTabButton()
            }
            .padding(.leading, 14)

            Spacer()

            // Water and the calendar used to sit here too. They hang under the
            // island now, on the ring (`IslandEdgeAction.hydration`, `.agenda`).
            HStack(spacing: 5) {
                TabButton(icon: "timer", view: .timer, state: state)
            }
            .padding(.trailing, 6)

            // Right: action icons. The plan usage lives on the AI dashboard,
            // where there is room to read it; the header pill only ever had
            // room for a percentage.
            HStack(spacing: 14) {
                // The real Settings window, not the cut-down card the island
                // used to show. Same notification the integration card's
                // "Settings…" already posts, so there is one way in.
                Button(action: {
                    NotificationCenter.default.post(name: .openFullSettings, object: nil)
                }) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14))
                        .foregroundColor(Color(hex: "#8E939C"))
                }
                .buttonStyle(.plain)

                Button(action: { state.soundEnabled.toggle() }) {
                    Image(systemName: state.soundEnabled ? "speaker.wave.2" : "speaker.slash")
                        .font(.system(size: 14))
                        .foregroundColor(Color(hex: "#8E939C"))
                }
                .buttonStyle(.plain)

                // Closes the island now, whatever brought it up — a message
                // that arrived mid-sentence should not take the whole hold to
                // leave. The message stays unread, as it does when Escape or
                // the banner's close puts it away. The site's X, so the two
                // headers close the same way.
                IslandHeaderIconButton(icon: "xmark") {
                    NotificationCenter.default.post(name: .islandDismiss, object: nil)
                }
                .help(L("Close"))
            }
            .padding(.trailing, 16)
        }
        .frame(maxHeight: .infinity)
    }
}

/// Opens the Clipboard Manager window. Shaped like a `TabButton` so the row
/// reads as one set of controls, but it toggles a window rather than a view.
struct ClipboardTabButton: View {
    @State private var isHovered = false
    @State private var isOpen = ClipboardPanelController.shared.isOpen

    var body: some View {
        Button(action: {
            ClipboardPanelController.shared.toggle()
            isOpen = ClipboardPanelController.shared.isOpen
        }) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 13))
                .foregroundColor(isOpen ? Color(hex: "#F5F6F8")
                                 : (isHovered ? Color(hex: "#B0B5BE") : Color(hex: "#8E939C")))
                .frame(width: 30, height: 22)
                .background(
                    isOpen ? Color(hex: "#1D1F23") :
                    isHovered ? Color.white.opacity(0.07) : Color.clear
                )
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        // The window can be dismissed from elsewhere — Escape, a click outside —
        // so the lit state is re-read rather than remembered.
        .onAppear { isOpen = ClipboardPanelController.shared.isOpen }
    }
}

/// One tab in the island header.
///
/// Generic over its mark because the chat's is drawn rather than named: every
/// other tab is an SF Symbol, and `TabButton(icon:)` is still how those are
/// written.
struct TabButton<Mark: View>: View {
    let mark: Mark
    let view: IslandView
    @ObservedObject var state: AppState
    var preAction: (() -> Void)? = nil
    @State private var isHovered = false

    private var isOn: Bool {
        if view == .overview { return state.page == .overview || state.page == .empty }
        #if !APPSTORE
        if view == .webchat || view == .prompt {
            return state.page == .webchat || state.page == .prompt
        }
        #endif
        return state.page == view
    }

    var body: some View {
        Button(action: {
            preAction?()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                state.view = view
            }
        }) {
            mark
                // The symbols take their size from this; a drawn mark brings
                // its own frame and ignores it.
                .font(.system(size: 13))
                .foregroundColor(isOn ? Color(hex: "#F5F6F8") : (isHovered ? Color(hex: "#B0B5BE") : Color(hex: "#8E939C")))
                .frame(width: 30, height: 22)
                .background(
                    isOn ? Color(hex: "#1D1F23") :
                    isHovered ? Color.white.opacity(0.07) : Color.clear
                )
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

extension TabButton where Mark == Image {
    init(icon: String, view: IslandView, state: AppState, preAction: (() -> Void)? = nil) {
        self.init(mark: Image(systemName: icon), view: view, state: state, preAction: preAction)
    }
}

// MARK: - Compact mini mochi grid (2×2 to the right of the notch)

struct CompactMiniGrid: View {
    @ObservedObject var state: AppState

    private var others: [AgentTask] {
        Array(state.tasks.filter { $0.id != state.focusId }.prefix(4))
    }

    var body: some View {
        let cols = [GridItem(.fixed(12), spacing: 4), GridItem(.fixed(12), spacing: 4)]
        LazyVGrid(columns: cols, spacing: 4) {
            ForEach(others) { task in
                MiniBotCanvasView(task: task)
                    .frame(width: 12 / 0.6, height: 12 / 0.6)
                    .frame(width: 12, height: 12, alignment: .center)
            }
        }
        .frame(width: 28, height: 28)
    }
}

// MARK: - Color helper

extension Color {
    init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let val = UInt64(h, radix: 16) ?? 0
        let r = Double((val >> 16) & 0xFF) / 255
        let g = Double((val >> 8)  & 0xFF) / 255
        let b = Double( val        & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }
}
