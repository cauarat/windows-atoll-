import SwiftUI
import UIKit

// MARK: - The phone's island
//
// The top of the screen is the island, hanging from the Dynamic Island the way it hangs from the
// notch on the Mac: black, rounded below, Mochi on the left, the island's own cards on the right —
// the session in focus with its ticker, a permission request with Deny and Allow, Claude's question,
// and what Home holds on the computer: the player, a message, a service (IslandCardsViews.swift).
// The agents and the services are listed under it, one card per pill, each with its own Mochi, as the
// island's pills are. The header has the island's tabs: Home and Chat, then Settings and sound on the right.
//
// Or the bottom of the screen (IslandPlace.swift): the same island the other way up, flat along the
// bottom edge and rounded on top, growing upward as the Mac's bottom places do. Its header stays on
// top, as theirs does, and the agents stand on it instead of hanging from it. The header's empty
// middle carries it from one to the other.

enum PhoneTab { case home, chat }

struct MainView: View {
    @EnvironmentObject private var store: PhoneStore
    @State private var tab: PhoneTab = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["NOTCHY_DEMO"] == "chat" { return .chat }
        #endif
        return .home
    }()
    @State private var showSettings = false
    @State private var sheetSession: SessionInfo?
    /// The service whose messages are open in their sheet.
    @State private var messages: PillInfo? = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["NOTCHY_DEMO"] == "messages" { return PillInfo(.mattermost) }
        #endif
        return nil
    }()
    /// The message being answered on the island: it stays there while the keyboard is up and until the computer has the
    /// reply, whatever arrives meanwhile.
    @State private var answering: InboxItem?
    /// Mochi has greeted on this island. He is away while the player fills it, and does not greet again coming back.
    @State private var greeted = false
    @AppStorage("phoneSounds") private var sounds = true
    @AppStorage(PhoneIslandPlace.key) private var place: PhoneIslandPlace = .top
    /// How tall the island's header and card came out, measured, so the list starts right next to it
    /// whatever card it holds; the header and an empty card until then. The strip the island covers at
    /// its edge, the status bar or the home indicator, is not in it: the safe area keeps the list clear
    /// of that already.
    @State private var measured: CGFloat = 162
    /// The island in the hand, from the hold on its header until it is let go; nil at rest. A touch the
    /// system takes away puts it back where it was, by itself.
    @GestureState(resetTransaction: Transaction(animation: PhoneIslandPlace.landing))
    private var carry: IslandCarry? = nil
    /// Counted for their haptics: the island taken up, and the island put down on a place.
    @State private var lifts = 0
    @State private var landings = 0
    /// While the keyboard is up, an island at the bottom sits on it, not on the home indicator.
    @State private var keyboardUp = false

    var body: some View {
        GeometryReader { geo in
            let places = islandPlaces(geo)
            ZStack(alignment: place == .top ? .top : .bottom) {
                Color(hex: "#0E0F11").ignoresSafeArea()

                ScrollView {
                    list(geo)
                }
                .scrollDisabled(tab == .chat)
                .scrollDismissesKeyboard(.interactively)
                .refreshable { store.retry() }

                if carry != nil {
                    IslandDropZonesView(places: places, hot: hotPlace(places))
                        .transition(.opacity)
                }

                island(geo, places)

                // The messages' sheet says it itself, over whatever part of the island it covers.
                if let toast = store.toast, messages == nil {
                    toastView(toast, geo)
                }
            }
        }
        .sheet(isPresented: $showSettings) { SettingsSheet().environmentObject(store) }
        .sheet(item: $sheetSession) { s in SessionSheet(pillId: s.pillId).environmentObject(store) }
        .sheet(item: $messages) { pill in MessageListSheet(pill: pill) }
        .sheet(isPresented: Binding(get: { store.diff != nil }, set: { if !$0 { store.closeDiff() } })) {
            DiffSheet().environmentObject(store)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardUp = false
        }
        // Taken up, as on the Mac: `peek`, and Mochi is pleased (the haptic is the phone's own).
        .onChange(of: carry != nil) { _, lifted in
            guard lifted else { return }
            lifts += 1
            SoundEngine.shared.play("peek")
        }
        .sensoryFeedback(.impact(weight: .light), trigger: lifts)
        .sensoryFeedback(.impact(flexibility: .rigid), trigger: landings)
    }

    // MARK: The island

    private func island(_ geo: GeometryProxy, _ places: IslandPlaces) -> some View {
        // The strip it covers at the edge it is pinned to: the status bar and the Dynamic Island at
        // the top, the home indicator at the bottom.
        let top = place == .top ? places.topStrip : 0
        let bottom = place == .bottom ? places.bottomStrip : 0
        let carried = carry != nil
        // Square only against the edge it sits on, as on the Mac; carried, out in the open, rounded all round.
        let shape = carried ? IslandShape(cornerRadius: 34, topRadius: 34)
            : place == .top ? IslandShape(cornerRadius: 34, topRadius: 0)
            : IslandShape(cornerRadius: 0, topRadius: 34)
        // Carried, it lets go of that strip and is only its header and card, which stay under the finger.
        let letGo = EdgeInsets(top: carried ? top : 0, leading: 0, bottom: carried ? bottom : 0, trailing: 0)
        let height = measured + top + bottom
        return VStack(spacing: 0) {
            Color.clear.frame(height: top)
            VStack(spacing: 0) {
                header(places)
                    .frame(height: IslandPlaces.header)
                switch tab {
                case .home:
                    // As tall as its card, like the island on the Mac.
                    islandBody
                        .frame(minHeight: 122)
                        .fixedSize(horizontal: false, vertical: true)
                        .allowsHitTesting(!carried)
                case .chat:
                    ChatPanel()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
            .background(GeometryReader { g in Color.clear.preference(key: IslandHeightKey.self, value: g.size.height) })
            Color.clear.frame(height: bottom)
        }
        .frame(width: geo.size.width - 8)
        // Chat grows it to the far end of the screen, out of the edge it is pinned to.
        .frame(height: tab == .chat ? geo.size.height + top + bottom - 12 : nil, alignment: .top)
        .background(
            ZStack {
                shape.fill(Color.black)
                // The card's wash, rising from below: amber while a command waits, cyan for a question.
                RadialGradient(gradient: Gradient(stops: [
                    .init(color: CardBackground(wash: islandWash).washColor, location: 0),
                    .init(color: .clear, location: 0.7),
                ]), center: UnitPoint(x: 0.5, y: 1.3), startRadius: 0, endRadius: 320)
                .clipShape(shape)
                .animation(.easeInOut(duration: 0.3), value: islandWash)
            }
            .padding(letGo)
        )
        .mask { shape.padding(letGo) }
        .onPreferenceChange(IslandHeightKey.self) { h in if h > 0 { measured = h } }
        .shadow(color: .black.opacity(carried ? 0.6 : 0.5), radius: carried ? 24 : 16,
                y: carried ? 12 : place == .top ? 6 : -6)
        .scaleEffect(carried ? 0.96 : 1,
                     anchor: UnitPoint(x: 0.5, y: height > 0 ? (top + IslandPlaces.header / 2) / height : 0.5))
        .offset(y: carry?.dy(headerMid: places.headerMid(place)) ?? 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: place == .top ? .top : .bottom)
        .ignoresSafeArea(.container, edges: .vertical)
        .animation(.spring(response: 0.5, dampingFraction: 0.78), value: tab)
        .animation(.spring(response: 0.5, dampingFraction: 0.78), value: store.approval)
        .animation(.spring(response: 0.5, dampingFraction: 0.78), value: store.question)
        .animation(PhoneIslandPlace.landing, value: place)
    }

    /// The two places on this screen, with the island as tall as it came out.
    private func islandPlaces(_ geo: GeometryProxy) -> IslandPlaces {
        let insets = geo.safeAreaInsets
        return IslandPlaces(
            screen: CGSize(width: geo.size.width + insets.leading + insets.trailing,
                           height: geo.size.height + insets.top + insets.bottom),
            islandWidth: geo.size.width - 8,
            core: measured,
            topStrip: insets.top,
            bottomStrip: keyboardUp ? 0 : insets.bottom)
    }

    /// The place under the finger mid-carry. Until it first moves, the finger is still on the island,
    /// so in the island's own place.
    private func hotPlace(_ places: IslandPlaces) -> PhoneIslandPlace? {
        guard let carry else { return nil }
        guard let finger = carry.finger else { return place }
        return places.place(at: finger)
    }

    /// Hold the header's empty middle for 0.3 s, then drag: the island follows the finger up and down,
    /// the two places light up, and letting go on one lands it there. Let go between them and it goes
    /// back. A tap there does what it did before, which is nothing.
    ///
    /// The island is held by the middle of its header, offset by where in the header the finger is. That
    /// offset is read from where the drag starts, which is the first move after the hold rather than where
    /// the finger came down: the same spot on a phone, but not when the hold is only noticed late, as with
    /// the Simulator's injected touches. So it is never more than half the header.
    private func carryGesture(_ places: IslandPlaces) -> some Gesture {
        let headerMid = places.headerMid(place)
        let half = IslandPlaces.header / 2
        return LongPressGesture(minimumDuration: 0.3)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .updating($carry) { value, carry, transaction in
                guard case .second(true, let drag) = value else { return }
                if carry == nil {
                    // Taken up: it lets go of its edge and the zones come in, on the landing's spring.
                    carry = IslandCarry()
                    transaction.animation = PhoneIslandPlace.landing
                }
                guard let drag else { return }
                if carry?.finger == nil {
                    carry?.grab = min(max(drag.startLocation.y - headerMid, -half), half)
                }
                carry?.finger = drag.location
            }
            .onEnded { value in
                guard case .second(true, let drag?) = value, let target = places.place(at: drag.location) else { return }
                withAnimation(PhoneIslandPlace.landing) { place = target }
                landings += 1
                SoundEngine.shared.play("approve")
            }
    }

    /// A line from the store, just off the island's free edge. In chat, where an island at the bottom
    /// reaches up to the status bar, it rides over the header's empty middle instead.
    private func toastView(_ toast: String, _ geo: GeometryProxy) -> some View {
        let gap = measured + 12
        return Toast(text: toast)
            .padding(place == .top ? .top : .bottom, place == .top ? gap : min(gap, max(0, geo.size.height - 52)))
            .transition(.move(edge: place == .top ? .top : .bottom).combined(with: .opacity))
    }

    private var islandWash: CardBackground.Wash? {
        guard tab == .home else { return nil }
        if store.approval != nil { return .amber }
        if store.question != nil { return .cyan }
        switch hero {
        // The wash a message arrives with on the Mac, until it has been read; Home there has none.
        case .message(let item): return item.read ? nil : .indigo
        case .player, .service: return nil
        case .session: break
        }
        switch store.sessions.first(where: { $0.pillId == store.focusedPillId })?.state {
        case .finished: return .green
        case .error: return .red
        default: return nil
        }
    }

    private func header(_ places: IslandPlaces) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 2) {
                TabButton(mark: Image(systemName: "house.fill"), isOn: tab == .home) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { tab = .home }
                }
                TabButton(mark: ChatSparkleIcon(), isOn: tab == .chat) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { tab = .chat }
                }
            }
            .padding(.leading, 10)
            // The empty middle is what carries the island, as the middle of the Mac's header does. Not
            // in chat, where the island reaches from one end of the screen to the other.
            Color.clear
                .frame(minWidth: 8, maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(tab == .home ? carryGesture(places) : nil)
            ConnectionDot()
            HStack(spacing: 4) {
                iconButton(sounds ? "speaker.wave.2" : "speaker.slash") { sounds.toggle() }
                iconButton("gearshape") { showSettings = true }
            }
            .padding(.trailing, 12)
        }
    }

    private func iconButton(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 14))
                .foregroundColor(IslandPalette.secondary)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// What the island's Home holds on the computer, when nothing waits for an answer: the player, a message, a
    /// service at rest, or an agent's session. The computer decides (`home`); the phone draws the same card.
    private enum Hero: Equatable {
        case player
        case message(InboxItem)
        case service(PillInfo)
        case session
    }

    private var hero: Hero {
        guard store.approval == nil, store.question == nil else { return .session }
        if let answering { return .message(store.inbox.messages.first { $0.key == answering.key } ?? answering) }
        guard store.isConnected else { return .session }
        if store.home.showsPlayer, store.nowPlaying != nil { return .player }
        if let source = store.home.source, let item = store.inbox.last(from: source) { return .message(item) }
        // A service with nothing to show gives way to an agent that is doing something.
        if let pill = store.focusedService, store.sessions.allSatisfy({ $0.state == .idle }) { return .service(pill) }
        return .session
    }

    @ViewBuilder private var islandBody: some View {
        let hero = hero
        let focus = store.sessions.first { $0.pillId == store.focusedPillId }
        Group {
            if hero == .player {
                // As on the island: the player fills Home, and its Mochi listens along on the cover.
                PlayerCard()
                    .padding(.horizontal, 14)
                    .padding(.top, 2)
                    .transition(.opacity)
            } else {
                HStack(alignment: .center, spacing: 0) {
                    mochi(hero, focus: focus)
                        .frame(width: 104)
                        .onAppear { Task { greeted = true } }
                    card(hero, focus: focus)
                        .padding(.trailing, 14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .transition(.opacity)
                }
            }
        }
        .padding(.vertical, 6)
        .padding(.bottom, 8)
        .animation(.easeInOut(duration: 0.2), value: store.approval)
        .animation(.easeInOut(duration: 0.2), value: store.question)
        .animation(.easeInOut(duration: 0.2), value: hero)
    }

    /// The big Mochi, as whoever the card is about: the service in its pill's own look, Ato as Ato, or the agent. One
    /// view whoever it is, so he goes on from one to the next as the island's does, and greets only once.
    private func mochi(_ hero: Hero, focus: SessionInfo?) -> SizedMochi {
        switch hero {
        case .message(let item):
            return SizedMochi(store.pill(for: item.source), diameter: 62, cheer: lifts, greets: !greeted)
        case .service(let pill):
            return SizedMochi(pill, diameter: 62, cheer: lifts, greets: !greeted)
        case .player, .session:
            let state: BotState = store.approval != nil ? .approval : store.question != nil ? .question
                : store.isConnected ? (focus?.state ?? .idle) : .sleeping
            return SizedMochi(state: state, color: botColor(focus), character: focus?.character ?? MochiCharacter(), diameter: 62,
                              cheer: lifts, greets: !greeted)
        }
    }

    @ViewBuilder private func card(_ hero: Hero, focus: SessionInfo?) -> some View {
        if let approval = store.approval {
            ApprovalCard(request: approval)
        } else if let question = store.question {
            QuestionCard(request: question)
        } else if case .message(let item) = hero {
            HomeMessageCard(item: item, onOpen: { messages = store.pill(for: item.source) },
                            onAnswering: { answering = $0 ? item : nil })
        } else if !store.isConnected {
            ConnectingCard()
        } else if case .service(let pill) = hero {
            ServiceCard(pill: pill)
        } else if let focus {
            FocusCard(session: focus) { sheetSession = focus }
        } else {
            EmptyCard()
        }
    }

    /// Claude Code wears the state's colours; a pill with a brand colour of its own wears that.
    private func botColor(_ s: SessionInfo?) -> String? {
        guard let s, let c = s.color, s.pillId != "integration_claude", c.uppercased() != "#F5F6F8" else { return nil }
        return c
    }

    // MARK: The agents and the services

    /// The agents, the player, the message services and the Agenda, next to the island: hanging from it at
    /// the top, standing on it at the bottom until there are more than the screen holds, and then read from
    /// the top as at the top. The island's height goes in as a gap on its side.
    private func list(_ geo: GeometryProxy) -> some View {
        VStack(spacing: 10) {
            if place == .top { islandGap }
            if tab == .home {
                agents
                if hero != .player { NowPlayingSection() }
                MessagesSection { messages = $0 }
                if !store.cutOff { AgendaSection() }
            }
            if place == .bottom { islandGap }
        }
        .padding(.horizontal, 12)
        .padding(.top, place == .bottom ? 10 : 0)
        .padding(.bottom, place == .top ? 24 : 0)
        .frame(minHeight: place == .bottom ? geo.size.height : 0, alignment: .bottom)
    }

    private var islandGap: some View {
        Color.clear.frame(height: max(0, measured + 6))
    }

    @ViewBuilder private var agents: some View {
        if !store.sessions.isEmpty {
            HStack {
                Text("Agents")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(IslandPalette.secondary)
                Spacer()
                if !store.computerName.isEmpty {
                    Text(verbatim: store.computerName)
                        .font(.system(size: 11))
                        .foregroundColor(IslandPalette.tertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 4)
            ForEach(store.sessions) { s in
                AgentRow(session: s, focused: s.pillId == store.focusedPillId)
                    .onTapGesture {
                        withAnimation(.spring(response: 0.5, dampingFraction: 0.72)) { store.focusedPillId = s.pillId }
                        sheetSession = s
                    }
            }
        } else if store.isConnected, store.pills.isEmpty {
            Text("No agent sessions on your computer yet. Start Claude Code there and it shows up here.")
                .font(.system(size: 12.5))
                .foregroundColor(IslandPalette.tertiary)
                .multilineTextAlignment(.center)
                .padding(place == .top ? .top : .bottom, 30)
                .padding(.horizontal, 30)
        }
    }
}

// MARK: - Island cards

private struct ApprovalCard: View {
    @EnvironmentObject private var store: PhoneStore
    let request: ApprovalRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            AgentWho(name: store.agentName(request.pillId), color: color, label: String(localized: "needs permission"))
            ScrollView(.vertical, showsIndicators: false) {
                CodeBlock(text: request.command.isEmpty ? request.tool : request.command)
            }
            .frame(maxHeight: 64)
            .fixedSize(horizontal: false, vertical: true)
            if request.truncated {
                Text("Command is longer than shown. Allow it on your computer.")
                    .font(.system(size: 10.5))
                    .foregroundColor(Color(hex: "#F5A524"))
            }
            HStack(spacing: 8) {
                SecondaryButton("Deny") { Task { await store.decide(allow: false) } }
                if !request.truncated {
                    PrimaryButton("Allow", systemImage: "faceid") { Task { await store.decide(allow: true) } }
                }
            }
        }
    }

    private var color: String? { store.sessions.first { $0.pillId == request.pillId }?.color }
}

private struct QuestionCard: View {
    @EnvironmentObject private var store: PhoneStore
    let request: QuestionRequest
    @State private var index = 0
    @State private var picks: [[String]] = []

    var body: some View {
        let qi = min(index, request.questions.count - 1)
        let item = request.questions[qi]
        let isLast = qi == request.questions.count - 1
        let current = qi < picks.count ? picks[qi] : []
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                AgentWho(name: nil, label: String(localized: "\(store.agentName(request.pillId)) is asking"))
                Spacer(minLength: 4)
                if request.questions.count > 1 {
                    Text(verbatim: "\(qi + 1)/\(request.questions.count)")
                        .font(.system(size: 10))
                        .foregroundColor(IslandPalette.tertiary)
                }
            }
            Text(verbatim: item.question)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(IslandPalette.text)
                .lineLimit(2)
            ChipFlowLayout(spacing: 6) {
                    ForEach(Array(item.options.enumerated()), id: \.offset) { _, opt in
                        let selected = current.contains(opt.label)
                        if item.multiSelect {
                            Button {
                                toggle(qi, opt.label)
                            } label: {
                                Text(verbatim: opt.label)
                                    .font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(selected ? Color(hex: "#22D3EE").opacity(0.22) : Color.white.opacity(0.07))
                                    .foregroundColor(selected ? Color(hex: "#67E8F9") : Color(hex: "#C5C8CD"))
                                    .clipShape(RoundedRectangle(cornerRadius: 7))
                                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(selected ? Color(hex: "#22D3EE").opacity(0.55) : Color.white.opacity(0.1), lineWidth: 1))
                                    .padding(.vertical, 4)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PressStyle())
                        } else {
                            SecondaryButton(verbatim: opt.label) { pick(qi, opt.label, isLast: isLast) }
                        }
                    }
            }
            if item.multiSelect {
                PrimaryButton(isLast ? "Send" : "Next") { proceed(qi, isLast: isLast) }
                    .disabled(current.isEmpty)
                    .opacity(current.isEmpty ? 0.4 : 1)
            }
        }
        .onAppear { reset() }
        .onChange(of: request.fingerprint) { _, _ in reset() }
    }

    private func reset() {
        index = 0
        picks = Array(repeating: [], count: request.questions.count)
    }

    private func toggle(_ qi: Int, _ label: String) {
        guard qi < picks.count else { return }
        if let i = picks[qi].firstIndex(of: label) { picks[qi].remove(at: i) } else { picks[qi].append(label) }
    }

    private func pick(_ qi: Int, _ label: String, isLast: Bool) {
        guard qi < picks.count else { return }
        picks[qi] = [label]
        proceed(qi, isLast: isLast)
    }

    private func proceed(_ qi: Int, isLast: Bool) {
        if isLast {
            let answer = picks
            Task { await store.answer(answer) }
        } else {
            withAnimation { index = qi + 1 }
        }
    }
}

private struct FocusCard: View {
    let session: SessionInfo
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(Color(hex: session.color ?? "#C0C4CC")).frame(width: 7, height: 7)
                Text(verbatim: session.project ?? session.agent)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(IslandPalette.text)
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(verbatim: session.project == nil ? "" : session.agent)
                    .font(.system(size: 11))
                    .foregroundColor(IslandPalette.secondary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if session.stepCount > 1 {
                    Text(verbatim: "\(min(session.stepIndex + 1, session.stepCount))/\(session.stepCount)")
                        .font(.system(size: 11))
                        .foregroundColor(IslandPalette.tertiary)
                        .fixedSize()
                }
                Button(action: open) {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(Color(hex: "#5F646D"))
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.07))
                        .clipShape(Circle())
                        .padding(6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(tickerLines.enumerated()), id: \.offset) { i, line in
                    TickerRow(text: line, current: i == tickerLines.count - 1 && session.state.isBusy)
                }
            }
            .padding(.top, 2)
            if session.state == .finished, let last = session.finalLine {
                Text(verbatim: last)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(IslandPalette.text)
                    .lineLimit(2)
                    .padding(.top, 4)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }

    /// The last two steps, as the island's ticker shows them, or what the pill is doing.
    private var tickerLines: [String] {
        let steps = session.steps.isEmpty ? (session.statusText.isEmpty ? [] : [session.statusText]) : session.steps
        if steps.isEmpty { return [String(localized: "Waiting for the next prompt")] }
        return Array(steps.suffix(session.state == .finished ? 1 : 2))
    }
}

private struct EmptyCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Nothing running right now.")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(IslandPalette.text)
            Text("Start Claude Code on your computer and Mochi follows it from here.")
                .font(.system(size: 13))
                .foregroundColor(Color(hex: "#9398A1"))
        }
    }
}

private struct ConnectingCard: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(IslandPalette.text)
            Text(detail)
                .font(.system(size: 12.5))
                .foregroundColor(Color(hex: "#9398A1"))
                .fixedSize(horizontal: false, vertical: true)
            if store.status == .unauthorized {
                SecondaryButton("Pair again") { store.unpair() }
            } else {
                SecondaryButton("Try again") { store.retry() }
            }
        }
    }

    private var title: String {
        switch store.status {
        case .unauthorized: return String(localized: "Not paired any more")
        case .connecting: return String(localized: "Connecting to \(store.computerName)…")
        default: return String(localized: "Looking for \(store.computerName)…")
        }
    }

    private var detail: String {
        switch store.status {
        case .unauthorized:
            return String(localized: "Your computer made a new pairing code. Scan it again from Settings → General → Phone.")
        default:
            return String(localized: "Same Wi-Fi as your computer? Notchy must be running there, with the phone link on.")
        }
    }
}

private struct ConnectionDot: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        Circle()
            .fill(store.isConnected ? IslandPalette.added : (store.status == .unauthorized ? IslandPalette.removed : Color(hex: "#F5A524")))
            .frame(width: 6, height: 6)
            .padding(.trailing, 6)
            .accessibilityLabel(Text(store.isConnected ? "Connected" : "Not connected"))
    }
}

// MARK: - A pill

struct AgentRow: View {
    let session: SessionInfo
    var focused: Bool

    var body: some View {
        HStack(spacing: 12) {
            MiniMochi(state: session.state, color: session.color, character: session.character, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: session.project ?? session.agent)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(IslandPalette.text)
                        .lineLimit(1)
                    if session.project != nil {
                        Text(verbatim: session.agent)
                            .font(.system(size: 12))
                            .foregroundColor(IslandPalette.secondary)
                            .lineLimit(1)
                    }
                }
                HStack(spacing: 5) {
                    Text(session.state.phoneLabel)
                        .font(.system(size: 12))
                        .foregroundColor(stateColor)
                    if !session.statusText.isEmpty && session.state.isBusy {
                        Text(verbatim: "· " + session.statusText)
                            .font(.system(size: 12))
                            .foregroundColor(IslandPalette.tertiary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 4)
            if !session.files.isEmpty {
                let added = session.files.reduce(0) { $0 + $1.added }
                let removed = session.files.reduce(0) { $0 + $1.removed }
                LineCounts(added: added, removed: removed, size: 10)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(IslandPalette.faint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(CardBackground(wash: wash))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white.opacity(focused ? 0.12 : 0), lineWidth: 1))
        .contentShape(Rectangle())
    }

    private var wash: CardBackground.Wash? {
        switch session.state {
        case .approval: return .amber
        case .question: return .cyan
        case .error: return .red
        case .finished: return .green
        default: return nil
        }
    }

    private var stateColor: Color {
        switch session.state {
        case .working: return Color(hex: "#7CC0FF")
        case .thinking: return Color(hex: "#C4B5FD")
        case .searching: return Color(hex: "#A5B4FC")
        case .approval: return Color(hex: "#F5A524")
        case .question: return Color(hex: "#67E8F9")
        case .error: return Color(hex: "#FF8D97")
        case .finished: return Color(hex: "#6EE7B7")
        default: return IslandPalette.tertiary
        }
    }
}

extension BotState {
    var isBusy: Bool { [.working, .thinking, .searching].contains(self) }
}

/// The island's measured height. Every view that does not set it hands in the default, in tree order, so
/// keeping the last value kept whatever sat after the measured view — the default, every time, and the
/// list was placed from a constant whatever card the island held. The largest is the one measured.
private struct IslandHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
