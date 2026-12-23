#if !APPSTORE

import SwiftUI

/// What the Jarvis button opens: his notices panel, in its four colours. All
/// four together first, two lines of each, and one of them whole on a click.
///
/// Drawn to `MessagesListView`'s own measures, so it reads as one more of the
/// app's lists.
struct JarvisInboxView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var store = JarvisStore.shared
    @State private var hoveringRead = false

    fileprivate static let row: CGFloat = 36, gap: CGFloat = 3
    private static let each = 2

    /// One height for the four together and for each of them: nothing jumps on
    /// the way in and out.
    static func height(_ n: Int) -> CGFloat { n == 0 ? 160 : 340 }

    private var isDown: Bool { store.link == .down }

    var body: some View {
        ZStack {
            CardBackground(wash: .indigo)
            VStack(alignment: .leading, spacing: 4) {
                header
                if store.board.isEmpty {
                    Text(verbatim: empty)
                        .font(.system(size: 13))
                        .foregroundColor(Color(hex: isDown ? "#FF8D97" : "#8E939C"))
                        .lineLimit(2)
                        .padding(.top, 2)
                } else if let color = store.color {
                    chips(on: color)
                    list(color)
                } else {
                    overview
                }
                Spacer(minLength: 0)
                footer
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .contentShape(Rectangle())   // taps must not fall through to the desktop
    }

    private var empty: String {
        switch store.link {
        case .down: return L("Jarvis did not answer. The notices come back by themselves.")
        case .up:   return L("No notices waiting.")
        default:    return L("One moment.")
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button {
                if store.color != nil, !store.board.isEmpty { store.show(nil); return }
                store.leaveList()
                state.view = .overview
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color(hex: "#6B7079"))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Back"))

            if !state.hideCharacters {
                Color.clear.frame(width: 34, height: 1).overlay {
                    JarvisMascotView(mood: isDown ? .sleeping : .idle, size: 40, paused: state.view != .jarvis, mini: true)
                        .background {
                            // He is dark gray on black: a little light behind him.
                            Circle()
                                .fill(RadialGradient(colors: [.white, .clear], center: .center, startRadius: 0, endRadius: 26))
                                .frame(width: 53, height: 53).blur(radius: 6).opacity(0.15)
                        }
                        .allowsHitTesting(false)
                }
            }

            Circle().fill(Color(hex: isDown ? "#6B7079" : "#49B47F")).frame(width: 7, height: 7)
            Text(verbatim: "Jarvis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color(hex: "#F5F6F8"))
            Spacer(minLength: 6)
            if !store.board.isEmpty {
                Text("\(store.board.count) waiting")
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#6B7079"))
                    .fixedSize()
            }
        }
    }

    // MARK: The four together

    private var overview: some View {
        Grid(horizontalSpacing: 12, verticalSpacing: 9) {
            GridRow { box(.standby); box(.arrived) }
            GridRow { box(.fault); box(.todo) }
        }
        .padding(.top, 2)
    }

    private func box(_ color: JarvisColor) -> some View {
        let items = store.items(color)
        return VStack(alignment: .leading, spacing: Self.gap) {
            JarvisHeading(color: color, count: items.count) { store.show(color) }
            ForEach(items.prefix(Self.each)) { item in
                JarvisRow(item: item, onTap: { store.open(item) })
            }
            if items.isEmpty { JarvisNothing() }
            Spacer(minLength: 0)
        }
        // As tall with one line, or none, as with two.
        .frame(height: 18 + CGFloat(Self.each) * (Self.row + Self.gap))
        .frame(maxWidth: .infinity)
    }

    // MARK: One colour

    private func chips(on: JarvisColor) -> some View {
        HStack(spacing: 6) {
            ForEach(JarvisColor.allCases, id: \.self) { color in
                JarvisChip(color: color, count: store.items(color).count, on: color == on) { store.show(color) }
            }
        }
        .padding(.vertical, 2)
    }

    private func list(_ color: JarvisColor) -> some View {
        let items = store.items(color)
        return ScrollViewReader { page in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: Self.gap) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                        if i == 0 || items[i - 1].group != item.group {
                            Text(verbatim: item.heading)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(Color(hex: "#6B7079"))
                                .padding(.horizontal, 8).frame(height: 16).padding(.top, i == 0 ? 0 : 5)
                                .accessibilityAddTraits(.isHeader)
                        }
                        JarvisRow(item: item, onTap: { store.open(item) }, onClear: item.clears ? { store.dismiss(item) } : nil)
                            .id(item.id)
                    }
                    if items.isEmpty { JarvisNothing() }
                }
            }
            // Back from a card, the list is where he left it. A line that left
            // meanwhile would leave the page half a row down.
            .onAppear {
                if let last = store.lastOpened, items.contains(where: { $0.id == last }) { page.scrollTo(last, anchor: .center) }
            }
        }
        .id(color)
    }

    private var footer: some View {
        HStack {
            // The summary is made of the last reading: without one there is none.
            if store.link != .up {
                SecondaryButton(L("Open Jarvis")) { store.openJarvis() }
            } else {
                SecondaryButton(L("See the day's summary")) { store.openSummary() }
            }
            Spacer()
            if let color = store.color, store.items(color).contains(where: \.canBeRead) {
                Button { store.markAllRead(color) } label: {
                    Text("Mark all as read")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: hoveringRead ? "#F5F6F8" : "#6B7079"))
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveringRead = $0 }
                .help("Takes these off the island. Masks stay until you approve or discard them, and nothing changes in Jarvis.")
            }
        }
        .padding(.top, 4)
    }
}

/// One colour's name and how many it has: a click opens the whole of it.
private struct JarvisHeading: View {
    let color: JarvisColor
    let count: Int
    let onTap: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 5) {
                Text(verbatim: color.name).font(.system(size: 11, weight: .semibold)).foregroundColor(Color(hex: color.hex))
                Text(verbatim: "\(count)").font(.system(size: 11)).monospacedDigit().foregroundColor(Color(hex: color.hex).opacity(0.7))
                Spacer(minLength: 4)
                HStack(spacing: 3) {
                    Text("See all").font(.system(size: 10))
                    Image(systemName: "chevron.right").font(.system(size: 7, weight: .semibold))
                }
                .foregroundColor(Color(hex: hovering ? "#F5F6F8" : "#6B7079"))
            }
            .padding(.horizontal, 8).frame(height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct JarvisChip: View {
    let color: JarvisColor
    let count: Int
    let on: Bool
    let onTap: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 5) {
                Circle().fill(Color(hex: color.hex)).frame(width: 5, height: 5)
                Text(verbatim: color.name).font(.system(size: 11, weight: .semibold)).foregroundColor(Color(hex: on ? "#F5F6F8" : "#9398A1"))
                Text(verbatim: "\(count)").font(.system(size: 11)).monospacedDigit().foregroundColor(Color(hex: on ? "#C5C8CD" : "#6B7079"))
            }
            .padding(.horizontal, 10).frame(height: 24)
            .background(Capsule().fill(on ? Color(hex: color.hex).opacity(0.22) : Color.white.opacity(hovering ? 0.10 : 0.05)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct JarvisNothing: View {
    var body: some View {
        Text("Nothing waiting")
            .font(.system(size: 10.5)).foregroundColor(Color(hex: "#6B7079"))
            .padding(.horizontal, 8).frame(height: 20)
    }
}

/// `MessageRow`, with a line of the panel in it.
private struct JarvisRow: View {
    let item: JarvisItem
    let onTap: () -> Void
    var onClear: (() -> Void)?

    @State private var hovering = false
    @State private var hoveringClear = false

    private var accent: Color { Color(hex: item.hex) }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Circle().fill(accent).frame(width: 5, height: 5)
                Text(verbatim: item.name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color(hex: "#C5C8CD"))
                    .lineLimit(1).truncationMode(.tail)
                    .layoutPriority(1)
                Text(verbatim: item.trouble == nil ? item.matter : L("went wrong"))
                    .font(.system(size: 10, weight: item.trouble == nil ? .regular : .semibold))
                    .foregroundColor(item.trouble == nil ? Color(hex: "#6B7079") : accent)
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                Text(verbatim: item.when)
                    .font(.system(size: 10))
                    .foregroundColor(Color(hex: "#6B7079"))
                    .fixedSize()
                if let onClear {
                    Button(action: onClear) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(Color(hex: hoveringClear ? "#F5F6F8" : "#6B7079"))
                            .frame(width: 16, height: 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringClear = $0 }
                    .help("Take off the list")
                    .accessibilityLabel(Text("Take off the list"))
                }
            }
            Text(verbatim: item.line)
                .font(.system(size: 10.5))
                .foregroundColor(Color(hex: "#9398A1"))
                .lineLimit(1).truncationMode(.tail)
                .padding(.leading, 10)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: JarvisInboxView.row, maxHeight: JarvisInboxView.row, alignment: .leading)
        .background(accent.opacity(hovering ? 0.16 : 0.08))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onHover { hovering = $0 }
        .accessibilityAction(.default, onTap)
    }
}

/// On his button in the tab: a dot for each colour with something waiting.
struct JarvisDots: View {
    @ObservedObject private var store = JarvisStore.shared

    var body: some View {
        HStack(spacing: 3) {
            ForEach(JarvisColor.allCases, id: \.self) { color in
                if store.board.contains(where: { $0.color == color }) {
                    Circle().fill(Color(hex: color.hex)).frame(width: 4, height: 4)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Back to the list, from a notice or from the summary opened out of it.
struct JarvisBackLink: View {
    @State private var hovering = false

    var body: some View {
        Button { JarvisStore.shared.backToList() } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                Text("Notices")
            }
            .font(.system(size: 11))
            .foregroundColor(Color(hex: hovering ? "#F5F6F8" : "#6B7079"))
            .padding(.vertical, 4).padding(.leading, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering = $0 }
    }
}

// MARK: - The words

extension JarvisColor {
    @MainActor var name: String {
        switch self {
        case .standby: return JarvisStage.standby
        case .arrived: return L("New arrivals")
        case .fault:   return L("Errors")
        case .todo:    return L("To Do")
        }
    }
}

@MainActor
extension JarvisItem {
    /// The heading its line is under.
    var heading: String {
        switch group {
        case .late:             return L("Overdue returns")
        case .soon:             return L("Upcoming returns")
        case .stage(let stage): return stage
        case .masks:            return L("Mask waiting for approval")
        case .comments:         return L("Comments waiting for the panel")
        case .tracking:         return L("Tracking stuck")
        case .others:           return L("Other notices")
        case .day(let day):
            let ago = Self.days(to: day)
            return ago == 0 || ago == -1 ? Self.relative(days: ago).capitalizedFirst : Self.written(day)
        }
    }

    /// Beside the name, in small.
    var matter: String {
        switch source {
        case .standby:
            guard let at else { return "" }
            return group == .late ? L("was due \(Self.written(at))") : L("due \(Self.written(at))")
        case .arrival:       return L("new client")
        case .fault(let f):  return JarvisCard.task(f.tool)
        case .mask:          return L("mask")
        case .comment:       return L("comment")
        case .track:         return L("tracking")
        case .notice(let n): return n.matter
        }
    }

    /// What happened, in one line. The card repeats it.
    var line: String {
        switch source {
        case .standby: return group == .late ? L("Past the return date.") : L("Return booked, still within the time.")
        case .arrival(let a):
            switch trouble {
            case .audit: return L("Entered the stage, but the audit failed.")
            case .error: return L("Entered the stage, but there was an error.")
            case nil:    return L("Entered \(a.stage).")
            }
        case .fault(let f): return f.message.isEmpty ? f.code : f.message
        case .mask:
            return trouble == nil ? L("Ready for you to read and approve.") : L("Ready to read, but there was an error with this client.")
        case .comment:       return L("The comment did not reach the panel.")
        case .track(let t):  return Self.tracking(t)
        case .notice(let n): return n.line
        }
    }

    /// Beside the name on its card.
    var note: String {
        switch source {
        case .standby(let c):
            guard group == .late else { return L("Standby, on time") }
            guard let since = c.standbySince else { return JarvisStage.standby }
            return L("Standby, entered \(Self.relative(days: Self.days(to: since)))")
        case .arrival(let a): return L("New in \(a.stage)")
        case .fault(let f):
            let what = JarvisCard.task(f.tool)
            return f.times == 1 ? L("Error in “\(what)”, happened once") : L("Error in “\(what)”, \(f.times) times")
        case .mask:          return L("Mask waiting for approval")
        case .comment:       return L("Comment waiting for the panel")
        case .track:         return L("Tracking stuck")
        case .notice(let n): return n.about
        }
    }

    /// The line, and for what stopped, Jarvis's own reason.
    var story: String {
        switch source {
        case .comment(let c) where !c.reason.isEmpty: return "\(line) \(c.reason)"
        case .track(let t) where !t.sources.isEmpty:
            return "\(line) \(t.sources.map { "\($0.name): \($0.says)" }.joined(separator: " · "))"
        default: return line
        }
    }

    var mood: BotState {
        if trouble != nil { return .error }
        switch color {
        case .standby: return .idle
        case .arrived: return .finished
        case .fault:   return .error
        case .todo:    return .approval
        }
    }

    /// "35 min ago", "yesterday", "in 3 days".
    var when: String {
        guard let at else { return "" }
        let now = Date(), days = Self.days(to: at)
        if color == .standby {
            guard days == 0, at > now else { return Self.relative(days: days) }
            let f = Self.formatter(.numeric)
            return f.localizedString(for: at, relativeTo: now)
        }
        return days == 0 || now.timeIntervalSince(at) < 86_400 ? InboxMessage.ago(at) : Self.relative(days: days)
    }

    /// What goes to whoever looks after Jarvis.
    var details: String? {
        guard case .fault(let f) = source else { return nil }
        let at = Date(timeIntervalSince1970: f.last)
            .formatted(.dateTime.day(.twoDigits).month(.twoDigits).year().hour().minute().locale(AppLanguage.current.locale))
        let rows: [(String, String)] = [
            (L("Tool"), f.tool), (L("Code"), f.code), (L("Phase"), f.phase),
            (L("Clients"), (f.clients.isEmpty ? [f.client] : f.clients).filter { !$0.isEmpty }.joined(separator: ", ")),
            (L("When"), f.times == 1 ? at : "\(at) (\(f.times)×)"), (L("Message"), f.message), (L("Arguments"), f.arguments),
        ]
        return rows.filter { !$0.1.isEmpty }.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
    }

    private static func tracking(_ t: JarvisTrack) -> String {
        switch t.state {
        case "divergente":        return L("The invoice and the comment name different products.")
        case "nota_a_conferir":   return L("The invoice is attached, waiting for your check.")
        case "nota_inconsistente": return L("The invoice is marked as inconsistent.")
        case "sem_numero":        return L("The carrier is known, but the invoice has no number.")
        case "transportadora_desconhecida":
            return t.carrier.isEmpty ? L("The carrier was not recognized.") : L("“\(t.carrier)” is not in Jarvis's list of carriers.")
        default: return L("Tracking stopped and did not move on.")
        }
    }

    // MARK: Days

    private static func days(to date: Date) -> Int {
        let c = Calendar.current
        return c.dateComponents([.day], from: c.startOfDay(for: Date()), to: c.startOfDay(for: date)).day ?? 0
    }

    /// In the island's language: a Mac in English would write 12/22 in Portuguese.
    private static func written(_ date: Date) -> String {
        date.formatted(.dateTime.day(.twoDigits).month(.twoDigits).locale(AppLanguage.current.locale))
    }

    /// "yesterday" and "tomorrow" have a name; "the day before yesterday" is
    /// longer than its number.
    private static func relative(days: Int) -> String {
        formatter(abs(days) <= 1 ? .named : .numeric).localizedString(from: DateComponents(day: days))
    }

    private static func formatter(_ style: RelativeDateTimeFormatter.DateTimeStyle) -> RelativeDateTimeFormatter {
        let f = RelativeDateTimeFormatter()
        f.locale = AppLanguage.current.locale
        f.unitsStyle = .abbreviated
        f.dateTimeStyle = style
        return f
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// The notices his panel has no tab for: they keep the words they were told in.
@MainActor
private extension JarvisNotice {
    var matter: String {
        switch kind {
        case .audit:     return L("audit")
        case .stage:     return L("stage")
        case .minutes:   return L("minutes")
        case .recording: return L("recording")
        case .tracking:  return L("tracking")
        default:         return ""
        }
    }

    var line: String {
        switch kind {
        case .audit where good: return L("Passed, nothing pending.")
        case .audit:     return reasons.isEmpty ? L("Audit failed") : L("Failed: \(reasons.joined(separator: " · "))")
        case .stage:     return L("Left \(detail), now in \(about).")
        case .minutes:   return L("The meeting's minutes are in Drive.")
        case .recording: return L("The recording and the minutes are ready.")
        case .tracking where good: return L("Invoice and carrier found.")
        case .tracking:
            return detail == "transportadora_desconhecida" ? L("The carrier was not recognized.") : L("Something is missing from the Toletus profile.")
        default:         return about
        }
    }
}

#endif
