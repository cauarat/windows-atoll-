#if !APPSTORE

import SwiftUI

/// What a Jarvis card says and offers, in order. One description, read twice:
/// by the view that draws it and by the island that has to be tall enough.
@MainActor
struct JarvisCard {
    struct Action: Identifiable {
        enum Look { case primary, secondary, hot }
        let title: String
        var look = Look.secondary
        let run: @MainActor () -> Void
        var id: String { title }
    }

    var hex = JarvisStage.gray
    var who = ""
    var about = ""
    var body: String?
    var bodyLines = 2
    var reasons: [String] = []
    /// What went wrong is red; what is only left to do is not.
    var dot = "#F4505E"
    var text: String?
    var link: Action?
    var rows: [[Action]] = []
    var pinned = false
    var mood = BotState.idle
    var height: CGFloat = 160

    init(_ n: JarvisNotice, _ store: JarvisStore) {
        hex = n.hex
        who = n.name
        about = n.about
        let openJarvis = Action(title: L("Open Jarvis")) { store.openJarvis() }
        let profile = Action(title: L("Open profile")) { store.openProfile() }
        var tracking: [Action] {
            [Action(title: L("Prepare message"), look: .primary) { store.prepareTracking() },
             Action(title: L("Open Toletus profile")) { store.openProfile() },
             Action(title: L("See invoice")) { store.openInvoice() }]
        }

        switch n.kind {
        case .arrival:
            body = L("New client in this stage."); mood = .finished
            rows = [[Action(title: L("Audit"), look: .primary) { store.audit() }, profile]]
        case .audit where n.good:
            about = L("Audit passed"); body = L("Nothing pending."); mood = .finished
            rows = [[Action(title: L("Send 1st message"), look: .primary) { store.sendFirstMessage() }, profile]]
        case .audit:
            about = n.about.isEmpty ? L("Audit failed") : L("Audit failed, \(n.about)")
            mood = .error
            reasons = n.reasons
            rows = [[Action(title: L("Ask Sales"), look: .primary) { store.openJarvis() },
                     Action(title: L("Audit again")) { store.audit() },
                     Action(title: L("Open in Jarvis")) { store.openJarvis() }]]
        case .stage:
            body = L("Left \(n.detail)."); mood = .idle
            rows = [[Action(title: L("Open profile"), look: .primary) { store.openProfile() },
                     Action(title: L("Silence stage")) { store.silenceStage() }]]
        case .minutes:
            body = L("The meeting's minutes are in Drive."); mood = .finished
            rows = [[Action(title: L("Create mask"), look: .primary) { store.openJarvis() },
                     Action(title: L("Read minutes")) { store.openMinutes() }]]
        case .recording:
            body = L("The recording and the minutes are ready."); mood = .finished
            rows = [[Action(title: L("Create mask"), look: .primary) { store.openJarvis() },
                     Action(title: L("See recording")) { store.openRecording() },
                     Action(title: L("Read minutes")) { store.openMinutes() }]]
        case .mask:
            about = L("Mask waiting for approval"); body = L("The draft is ready."); mood = .approval; height = 206
            link = Action(title: L("Read the text")) { store.readMask() }
            rows = Self.mask(store, armed: nil)
        case .standby:
            who = JarvisStage.standby; about = L("Today's summary"); mood = .approval
            body = n.count == 1 ? L("1 client is past the return date.") : L("\(n.count) clients are past the return date.")
            rows = [[Action(title: L("Prepare follow-up for late clients"), look: .primary) { store.openJarvis() },
                     Action(title: L("See list")) { store.openJarvis() },
                     Action(title: L("Tomorrow")) { store.tomorrow() }]]
        case .session:
            who = "Jarvis"; about = n.about.isEmpty ? L("Session") : L("\(n.about) sign-in"); mood = .error
            body = L("The session expired. Audits will fail.")
            rows = [[Action(title: L("Restore"), look: .primary) { store.restoreSession() }]]
        case .task:
            if who.isEmpty { who = "Jarvis" }
            about = Self.task(n.about); body = n.detail; mood = .error
            // Only what reads is repeated from here; what writes or sends asks
            // for his yes in Jarvis.
            let again = JarvisRules.readOnlyTools.contains(n.about)
                ? Action(title: L("Try again"), look: .primary) { store.retryTask() }
                : Action(title: L("Open Jarvis"), look: .primary) { store.openJarvis() }
            rows = [[again]]
            if let tab = JarvisRules.tab(in: n.detail, tool: "") {
                rows[0].append(Action(title: L("Open tab")) { store.openTab(tab) })
            }
        case .tracking where n.good:
            about = L("Tracking ready"); body = L("Invoice and carrier found."); mood = .finished
            rows = [tracking]
        case .tracking:
            about = L("Tracking stuck"); mood = .error
            body = n.detail == "transportadora_desconhecida" ? L("The carrier was not recognized.") : L("Something is missing from the Toletus profile.")
            rows = [[Action(title: L("Open Toletus profile"), look: .primary) { store.openProfile() }, openJarvis]]
        case .ato:
            break
        }

        if let item = store.item { dress(item, store) }
        pinned = store.pinned

        switch store.phase {
        case .offer:
            break
        case .working(let label, let step):
            about = label; mood = .working; reasons = []; link = nil; rows = []; height = 160
            body = !step.isEmpty ? step.prefix(1).uppercased() + step.dropFirst()
                : [.mask, .session, .task, .standby].contains(n.kind) ? L("One moment.") : L("Reading only, nothing is changed.")
        case .reading(let words):
            body = nil; text = words; height = 330
            rows = Self.mask(store, armed: nil)
            link = Action(title: L("Collapse")) { store.back() }
        case .draft(let words):
            about = L("Message ready"); mood = .finished; body = nil; text = words; height = 300; link = nil
            rows = [[Action(title: store.copied ? L("Copied") : L("Copy text"), look: .primary) { store.copyDraft() },
                     Action(title: L("Open Toletus profile")) { store.openProfile() }, openJarvis]]
        case .confirm(let action):
            switch action {
            case .approve: body = L("This approves it, records the meeting in the panel and closes the Backoffice contact. Confirm?")
            case .redo:    body = L("This uses the paid API, and what you edited is lost. Confirm?")
            case .discard: body = L("The draft will be thrown away. Confirm?")
            }
            link = Action(title: L("Back")) { store.back() }
            rows = Self.mask(store, armed: action); height = 206
        case .confirmComment:
            guard case .comment(let c) = store.item?.source else { break }
            let words = c.text.isEmpty ? c.client : c.text
            body = L("Jarvis will write “\(words.count > 90 ? words.prefix(90) + "…" : words)” in the panel. Confirm?")
            link = Action(title: L("Back")) { store.back() }
            rows = [[Action(title: L("Confirm"), look: .hot) { store.confirmComment() }]]
            height = 206
        case .sending(let step, let stops):
            about = n.system.isEmpty ? L("Sending the 1st message") : L("Sending the 1st message, \(n.system)")
            body = step.isEmpty ? L("One moment.") : step.prefix(1).uppercased() + step.dropFirst()
            mood = .working
            rows = stops ? [[Action(title: L("Cancel")) { store.stopMessage() }]] : []
        case .again(let question):
            body = question; mood = .approval
            link = Action(title: L("Back")) { store.back() }
            rows = [[Action(title: L("Send another"), look: .hot) { store.sendFirstMessage(again: true) }]]
        case .stopped(let words):
            body = words; mood = .idle
        case .opened:
            mood = .idle
            body = n.kind == .tracking && n.good ? L("Profile open in the browser. Checked it? Prepare the message.")
                                                 : L("Profile open in the browser.")
            reasons = n.reasons
        case .panel(let end):
            panel(end, store)
        case .said(let words, let good):
            body = words; mood = good ? .finished : .error; reasons = []; link = nil; height = 160
            hex = good ? "#49B47F" : "#F4505E"
            rows = [[Action(title: L("Open Jarvis"), look: .primary) { store.openJarvis() }]]
            if n.kind != .standby || store.item != nil, n.kind != .session, !good { rows[0].append(Action(title: L("Back")) { store.back() }) }
            // His whole sentence: what to check is often at its end.
            let lines = Self.lines(words)
            bodyLines = lines; height += CGFloat(lines - 2) * Self.reasonLine
        }

        if !reasons.isEmpty {
            let more = bodyLines > 2 ? CGFloat(bodyLines - 1) * Self.reasonLine : 0
            height = max(height, Self.height(reasons: reasons, hasBody: body != nil) + more)
        }
    }

    /// Where the mask he approved is, in Jarvis's words, and what can be done
    /// about it from here.
    private mutating func panel(_ end: JarvisPanel, _ store: JarvisStore) {
        link = nil; reasons = []; height = 160
        body = end.words.isEmpty ? L("Jarvis could not do this.") : end.words
        let openJarvis = Action(title: L("Open Jarvis")) { store.openJarvis() }
        func one(_ title: String, _ look: Action.Look) -> Action {
            Action(title: title, look: look) { if let step = end.step { store.panel(step) } }
        }
        switch end.state {
        case .posted:
            about = L("Mask posted"); mood = .finished; hex = "#49B47F"
            rows = [[Action(title: L("Open Jarvis"), look: .primary) { store.openJarvis() }]]
        case .unread:
            about = L("Mask not confirmed"); mood = .approval; hex = "#F5A524"
            rows = [[one(L("Check again"), .primary), openJarvis]]
        case .review:
            about = L("Mask waiting in the panel"); mood = .approval; hex = "#F5A524"
            rows = [[Action(title: L("Show the panel"), look: .primary) { store.showPanel() },
                     one(L("Check if it went in"), .secondary), openJarvis]]
        case .doubt:
            about = L("Mask not posted"); mood = .approval; hex = "#F5A524"
            rows = [[one(L("Post this one anyway"), .hot), openJarvis]]
        case .elsewhere:
            about = L("Mask missing from the profile"); mood = .error; hex = "#F4505E"
            rows = [[one(L("Post to this profile too"), .hot), openJarvis]]
        case .partly:
            about = L("Mask missing from the profile"); mood = .error; hex = "#F4505E"
            rows = [[one(L("Try again"), .primary), openJarvis]]
        case .failed, .lost, .going:
            about = end.state == .failed ? L("Mask not posted") : L("Mask not confirmed"); mood = .error; hex = "#F4505E"
            rows = [[one(L("Try again"), .primary), openJarvis]]
        }
        dot = "#F5A524"
        reasons = end.left.count <= 3 ? end.left : Array(end.left.prefix(2)) + [L("and \(end.left.count - 2) more")]
        bodyLines = Self.lines(body ?? "")
        height += CGFloat(bodyLines - 2) * Self.reasonLine
    }

    private static func lines(_ words: String) -> Int {
        min(5, max(2, Int((box(words, width: 640 - 20 - 116 - 16) / reasonLine).rounded())))
    }

    /// A line of his panel: what it says there, and what can be done from here.
    private mutating func dress(_ item: JarvisItem, _ store: JarvisStore) {
        hex = item.hex; who = item.name; about = item.note; body = item.story; mood = item.mood
        reasons = []; link = nil; height = 160
        // He has no address for one client's sheet: the map opens whole.
        func map(_ look: Action.Look = .secondary) -> Action { Action(title: L("See on the map"), look: look) { store.openJarvis() } }
        switch item.source {
        case .standby:
            rows = [[Action(title: L("Ask for what's pending"), look: .primary) { store.followUp() }, map()]]
        case .fault:
            rows = [[Action(title: store.copied ? L("Copied") : L("Copy details"), look: .primary) { store.copy(item.details ?? "") }, map()]]
        case .mask:
            rows = [[Action(title: L("Read and approve"), look: .primary) { store.readMask() },
                     Action(title: L("Discard")) { store.ask(.discard) }]]
        case .comment:
            rows = [[Action(title: L("Try again"), look: .primary) { store.askComment() }]]
        case .arrival, .track, .notice:
            rows = [[map(.primary)]]
        }
    }

    /// The four things a draft can become. Three of them ask twice.
    private static func mask(_ store: JarvisStore, armed: JarvisStore.MaskAction?) -> [[Action]] {
        func one(_ action: JarvisStore.MaskAction, _ title: String) -> Action {
            armed == action ? Action(title: L("Confirm"), look: .hot) { store.confirmMask() }
                : Action(title: title, look: action == .approve && armed == nil ? .primary : .secondary) { store.ask(action) }
        }
        return [[one(.approve, L("Approve and take to the panel")), one(.redo, L("Redo through the API"))],
                [Action(title: L("Build in web Gem")) { store.openJarvis() }, one(.discard, L("Discard"))]]
    }

    /// Jarvis's name for a tool, readable: "copiar_mascara" → "Copiar máscara".
    static func task(_ tool: String) -> String {
        let known = ["criar_gem": L("Create mask"), "enviar_whatsapp": L("Send WhatsApp"), "preparar_registros": L("Fill in the panel"),
                     "auditoria_comercial": L("Audit"), "copiar_mascara": L("Copy mask"), "preparar_rastreio": L("Prepare tracking"),
                     "preparar_whatsapp": L("Prepare WhatsApp"), "preparar_email": L("Prepare email"), "rastreio_cliente": L("Read tracking"),
                     "abrir_abas": L("Open tabs"), "reunioes_descricao": L("Read meetings"), "comentar_tag": L("Comment with a tag")]
        if tool.isEmpty { return "Jarvis" }
        if let name = known[tool] { return name }
        let words = tool.split(separator: "_").map { accents[String($0)] ?? String($0) }.joined(separator: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// His tools are named in Portuguese without its accents.
    private static let accents = [
        "mascara": "máscara", "mascaras": "máscaras", "descricao": "descrição", "sessao": "sessão", "sessoes": "sessões",
        "conexao": "conexão", "pendencia": "pendência", "pendencias": "pendências", "comentario": "comentário",
        "comentarios": "comentários", "reuniao": "reunião", "reunioes": "reuniões", "gravacao": "gravação",
        "historico": "histórico", "implantacao": "implantação", "aprovacao": "aprovação",
    ]

    static let reasonFont = NSFont.systemFont(ofSize: 13)
    static let reasonLines = 5
    private static let reasonLine = ceil(reasonFont.ascender - reasonFont.descender + reasonFont.leading)

    private static func box(_ words: String, width: CGFloat) -> CGFloat {
        ceil((words as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                              options: [.usesLineFragmentOrigin], attributes: [.font: reasonFont]).height)
    }

    /// The island a list of reasons needs. One reason fits the usual card.
    static func height(reasons: [String], hasBody: Bool) -> CGFloat {
        let lists = reasons.reduce(CGFloat(0)) { sum, r in
            sum + min(box(r, width: 640 - 20 - 116 - 16 - 12), reasonLine * CGFloat(reasonLines)) + 6
        }
        // Header row, buttons and the paddings around them.
        let natural = 62 + 8 + 15 + lists + 6 + 29 + (hasBody ? 22 : 0)
        return natural <= 152 ? 160 : min(natural + 20, 620)
    }

    static let dayHeight: CGFloat = 400
}

extension JarvisStore {
    /// How much taller than the usual 160 this card is: what
    /// `AppState.messageBodyOverflow` answers while it is on screen.
    var extraHeight: CGFloat {
        if day != nil { return JarvisCard.dayHeight - 160 }
        guard let current else { return JarvisInboxView.height(board.count) - 160 }
        return JarvisCard(current, self).height - 160
    }
}

// MARK: - The view

struct JarvisNoticeView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var store = JarvisStore.shared

    private static let ink = Color(hex: "#F5F6F8"), dim = Color(hex: "#8E939C")

    var body: some View {
        if let day = store.day {
            JarvisDayView(day: day, state: state)
        } else if let n = store.current {
            card(JarvisCard(n, store))
        } else {
            JarvisInboxView(state: state)
        }
    }

    private func card(_ c: JarvisCard) -> some View {
        // The light the Mattermost and Ato cards have.
        CardBackground(wash: .indigo) {
            VStack(alignment: .leading, spacing: 6) {
                header(c)
                if let body = c.body {
                    Text(verbatim: body).font(.system(size: 13)).foregroundColor(Color(hex: "#9398A1")).lineLimit(c.bodyLines)
                        .help(body)
                }
                ForEach(Array(c.reasons.enumerated()), id: \.offset) { _, reason in
                    HStack(alignment: .top, spacing: 8) {
                        Circle().fill(Color(hex: c.dot)).frame(width: 4, height: 4).padding(.top, 6)
                        Text(verbatim: reason).font(.system(size: 13)).foregroundColor(Color(hex: "#D5D8DE"))
                            .lineLimit(JarvisCard.reasonLines)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(reason)
                    }
                }
                if let text = c.text {
                    ScrollView {
                        Text(verbatim: text).font(.system(size: 12.5)).foregroundColor(Color(hex: "#D5D8DE"))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(10)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color(hex: "#101114")))
                }
                if let link = c.link {
                    Button(action: link.run) {
                        Text(verbatim: link.title).font(.system(size: 12.5)).foregroundColor(Color(hex: "#8AB8FF"))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                ForEach(Array(c.rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 8) { ForEach(row) { JarvisActionButton(action: $0) } }.fixedSize()
                }
            }
            .padding(.leading, IslandConst.lead(116, flush: 16, hidden: state.hideCharacters))
            .padding(.trailing, 16)
            .padding(.vertical, c.text == nil ? 4 : 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                if !state.hideCharacters {
                    // Mochi's own seat: 62 across the island, 10 of it the inset.
                    JarvisMascotView(mood: c.mood, size: Self.mascot, paused: state.view != .jarvis)
                        .padding(.leading, 52 - Self.mascot / 2)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    /// The canvas around a 56 pt body.
    static let mascot: CGFloat = 94

    private func header(_ c: JarvisCard) -> some View {
        HStack(spacing: 7) {
            Circle().fill(Color(hex: c.hex)).frame(width: 8, height: 8)
            Text(verbatim: c.who).font(.system(size: 12, weight: .semibold)).foregroundColor(Self.ink)
                .lineLimit(1).help(c.who)
            Text(verbatim: c.about).font(.system(size: 12)).foregroundColor(Self.dim).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 6)
            if store.fromInbox, !store.isBusy { JarvisBackLink() }
            else if c.pinned { Text("Stays until you close it").font(.system(size: 12)).foregroundColor(Self.dim).fixedSize() }
        }
    }
}

private struct JarvisActionButton: View {
    let action: JarvisCard.Action

    var body: some View {
        switch action.look {
        case .primary:   PrimaryButton(action.title, action: action.run)
        case .secondary: SecondaryButton(action.title, action: action.run)
        case .hot:
            Button(action: action.run) {
                Text(verbatim: action.title).font(.system(size: 12.5, weight: .medium))
                    .padding(.horizontal, 13).padding(.vertical, 7)
                    .background(Color(hex: "#F5A524")).foregroundColor(Color(hex: "#1A1200")).clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }
}

/// The morning's and the evening's summary.
private struct JarvisDayView: View {
    let day: JarvisDay
    @ObservedObject var state: AppState
    @ObservedObject private var store = JarvisStore.shared

    private let ink = Color(hex: "#F5F6F8"), dim = Color(hex: "#8E939C")

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if !state.hideCharacters {
                    JarvisMascotView(mood: .idle, size: 50, paused: state.view != .jarvis).frame(width: 42, height: 40).allowsHitTesting(false)
                }
                Text(day.asked ? "Summary of the day" : day.evening ? "End of day summary" : "Morning summary")
                    .font(.system(size: 13, weight: .semibold)).foregroundColor(ink)
                Text("Today, \(day.clock)").font(.system(size: 12)).foregroundColor(dim)
                Spacer()
                if store.fromInbox { JarvisBackLink() }
                else if store.pinned { Text("Stays until you close it").font(.system(size: 12)).foregroundColor(dim) }
            }
            .frame(height: 40)

            HStack(spacing: 8) {
                ForEach(Array(day.numbers.enumerated()), id: \.offset) { _, n in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: "\(n.value)").font(.system(size: 20, weight: .semibold)).foregroundColor(ink)
                        Text(verbatim: n.label).font(.system(size: 11)).foregroundColor(dim).lineLimit(1).minimumScaleFactor(0.85)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: "#101114")))
                }
            }
            .padding(.top, 4).padding(.bottom, 10)

            Grid(alignment: .topLeading, horizontalSpacing: 22, verticalSpacing: 10) {
                ForEach(0..<2, id: \.self) { r in
                    GridRow { ForEach(0..<2, id: \.self) { c in column(day.columns[r * 2 + c]) } }
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                PrimaryButton(L("See what's pending")) { JarvisStore.shared.openJarvis(at: "aba=todo") }
                SecondaryButton(L("Who is missing")) { JarvisStore.shared.openJarvis(at: "aba=standby") }
            }
        }
        .padding(.horizontal, 14).padding(.bottom, 4)
    }

    private func column(_ c: JarvisDay.Column) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: c.title).font(.system(size: 11.5, weight: .semibold)).foregroundColor(dim)
            ForEach(Array(c.rows.enumerated()), id: \.offset) { _, r in
                if r.caseID.isEmpty { row(r) } else {
                    Button { JarvisStore.shared.openProfile(of: r.caseID) } label: { row(r).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .help(L("Open profile"))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func row(_ r: JarvisDay.Row) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: r.text).foregroundColor(ink).lineLimit(1)
            Spacer(minLength: 0)
            Text(verbatim: r.side).foregroundColor(dim).lineLimit(1).fixedSize()
        }
        .font(.system(size: 12))
    }
}

/// The client's stage beside the name, on the native Ato card.
struct JarvisStageChip: View {
    let name: String
    let hex: String

    var body: some View {
        Text(verbatim: name).font(.system(size: 11, weight: .semibold)).foregroundColor(Color(hex: hex))
            .lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(Color(hex: hex).opacity(0.15)))
            .fixedSize()
    }
}

#endif
