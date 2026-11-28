import SwiftUI
import UIKit

// MARK: - The island's other cards, on the phone
//
// The player, the message Home shows, the message lists with their reply box, and today's Agenda,
// drawn with the values of the Mac's own views: NowPlayingCardView.swift, HomeMessageView.swift,
// MessagesListView/MessageRow (IslandViewContent.swift) and AgendaRow (AgendaView.swift). What the
// phone cannot have (the playing app's icon, the volume, attachments) is left out, not imitated.

// MARK: Player

/// NowPlayingCardView's content: the cover with Mochi listening along, the title rows, the scrubber
/// and the transport. The phone's buttons press the island's.
struct PlayerCard: View {
    @ObservedObject private var store = PhoneStore.shared
    @State private var scrubbing: Double?

    var body: some View {
        if let n = store.nowPlaying {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                HStack(spacing: 14) {
                    artwork(n)
                    VStack(alignment: .leading, spacing: 0) {
                        titleRows(n)
                        Spacer(minLength: 6)
                        scrubber(n, now: context.date)
                        Spacer(minLength: 8)
                        transport(n)
                    }
                }
            }
            .frame(height: 108)
        } else {
            Text("Nothing playing.")
                .font(.system(size: 12))
                .foregroundColor(Color(hex: "#8E939C"))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func artwork(_ n: NowPlayingInfo) -> some View {
        Group {
            if let art = store.artwork {
                Image(uiImage: art).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color(hex: "#0E0F11")
                    Image(systemName: "music.note")
                        .font(.system(size: 20))
                        .foregroundColor(Color(hex: "#5F646D"))
                }
            }
        }
        .frame(width: 108, height: 108)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
        .overlay(alignment: .bottomLeading) {
            ZStack {
                Circle().fill(Color(hex: "#0B0C0E")).frame(width: 22, height: 22)
                Image(systemName: "music.note")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(Color(hex: "#8E939C"))
            }
            .offset(x: -6, y: 6)
        }
        .overlay(alignment: .bottomTrailing) {
            ZStack {
                Circle().fill(Color(hex: "#0B0C0E")).frame(width: 28, height: 28)
                MiniMochi(state: .idle, color: "#FA2D48", character: MochiCharacter(), size: 23, dancing: n.playing)
            }
            .offset(x: 6, y: 6)
        }
    }

    private func titleRows(_ n: NowPlayingInfo) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: n.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color(hex: "#F5F6F8"))
                .lineLimit(1).truncationMode(.tail)
            HStack(spacing: 5) {
                if !n.artist.isEmpty {
                    Text(verbatim: n.artist)
                        .font(.system(size: 11.5))
                        .foregroundColor(Color(hex: "#8E939C"))
                        .lineLimit(1).truncationMode(.tail)
                }
                if !n.appName.isEmpty {
                    Text(verbatim: "·").foregroundColor(Color(hex: "#4E535B"))
                    Text(verbatim: n.appName)
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#6E737C"))
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func scrubber(_ n: NowPlayingInfo, now: Date) -> some View {
        let total = max(n.duration, 0.01)
        let elapsed = scrubbing ?? n.elapsed(at: now)
        return VStack(spacing: 5) {
            GeometryReader { geo in
                let fraction = min(max(elapsed / total, 0), 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(Color(hex: "#F5F6F8")).frame(width: geo.size.width * fraction)
                }
                .contentShape(Rectangle().inset(by: -10))
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in scrubbing = min(max(g.location.x / geo.size.width, 0), 1) * total }
                        .onEnded { g in
                            store.media("seek", time: min(max(g.location.x / geo.size.width, 0), 1) * total)
                            scrubbing = nil
                        }
                )
            }
            .frame(height: 4)
            HStack {
                Text(verbatim: Self.clock(elapsed))
                Spacer()
                Text(verbatim: Self.clock(n.duration))
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundColor(Color(hex: "#6B7079"))
        }
    }

    private func transport(_ n: NowPlayingInfo) -> some View {
        HStack(spacing: 18) {
            Spacer()
            skipButton(seconds: n.skipBack, forward: false)
            button("backward.fill", size: 13) { store.media("previous") }
            button(n.playing ? "pause.fill" : "play.fill", size: 17) { store.media("toggle") }
            button("forward.fill", size: 13) { store.media("next") }
            skipButton(seconds: n.skipForward, forward: true)
            Spacer()
        }
    }

    /// NowPlayingCardView's dial: SF Symbols has a numbered one for these, anything else carries its number.
    private static let dialSeconds: Set<Int> = [5, 10, 15, 30, 45, 60, 75, 90]

    private func skipButton(seconds: Int, forward: Bool) -> some View {
        let exact = Self.dialSeconds.contains(seconds)
        let name = exact ? (forward ? "goforward.\(seconds)" : "gobackward.\(seconds)") : (forward ? "goforward" : "gobackward")
        return Button {
            store.media("skip", time: forward ? Double(seconds) : -Double(seconds))
        } label: {
            ZStack {
                Image(systemName: name).font(.system(size: 14))
                if !exact {
                    Text(verbatim: "\(seconds)")
                        .font(.system(size: 7, weight: .semibold).monospacedDigit())
                        .offset(y: 1)
                }
            }
            .foregroundColor(Color(hex: "#F1F2F4"))
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func button(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .foregroundColor(Color(hex: "#F1F2F4"))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// `m:ss`, or `h:mm:ss` for anything long enough to need it.
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let (h, m, s) = (total / 3600, (total % 3600) / 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

// MARK: Messages

extension MessageSource {
    /// The colour of the source's pill and its Mochi on the island.
    var pillColor: String { accentHex }
}

/// The mark a source wears on the island: Ato's own mascot, still, where the others have a dot (HomeMessageView).
struct SourceMark: View {
    var source: MessageSource
    var side: CGFloat = 10

    var body: some View {
        if source == .ato {
            AtoLogo(side: side)
        } else {
            Circle().fill(Color(hex: source.accentHex)).frame(width: side * 0.8, height: side * 0.8)
                .frame(width: side, height: side)
        }
    }
}

enum InboxTime {
    /// InboxMessage.timeAgo: "now" under a minute, then the abbreviated relative time.
    static func ago(_ date: Date, now: Date = Date()) -> String {
        guard now.timeIntervalSince(date) >= 60 else { return String(localized: "now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

/// The text of a message as the island's MessageBody gives it: a voice message is its transcript, a photo says so.
struct MessageText: View {
    var item: InboxItem
    var lines: Int? = 2

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if item.audio { Image(systemName: "waveform").font(.system(size: 10)) }
            if item.photo { Image(systemName: "photo").font(.system(size: 10)) }
            if item.files > 0 { Image(systemName: "paperclip").font(.system(size: 10)) }
            Text(verbatim: item.text.isEmpty ? " " : item.text)
                .font(.system(size: 12))
                .lineLimit(lines)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundColor(Color(hex: "#9398A1"))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// HomeMessageView: who, where, when, what, and the reply box.
struct HomeMessageCard: View {
    var item: InboxItem
    var onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WhoRow(item: item)
            MessageText(item: item)
                .contentShape(Rectangle())
                .onTapGesture(perform: onOpen)
            ReplyBox(item: item)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WhoRow: View {
    var item: InboxItem

    var body: some View {
        HStack(spacing: 6) {
            SourceMark(source: item.source)
            Text(verbatim: item.sender.isEmpty ? item.source.displayName : item.sender)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color(hex: "#F5F6F8"))
                .lineLimit(1)
            Text(verbatim: item.origin)
                .font(.system(size: 12))
                .foregroundColor(Color(hex: "#8E939C"))
                .lineLimit(1)
            Spacer(minLength: 6)
            Text(verbatim: InboxTime.ago(item.at))
                .font(.system(size: 11))
                .foregroundColor(Color(hex: "#6B7079"))
                .fixedSize()
        }
    }
}

/// The island's reply row: a field, and the white arrow that sends it. Only where the computer lets the phone
/// answer, and only for a message that has somewhere to go.
struct ReplyBox: View {
    var item: InboxItem
    @ObservedObject private var store = PhoneStore.shared
    @State private var text = ""
    @State private var pending: String?
    @FocusState private var focused: Bool

    var body: some View {
        if store.canReply && item.canReply {
            let sending = store.replyInFlight != nil
            HStack(spacing: 8) {
                TextField(String(localized: "Reply to \(item.sender.isEmpty ? item.source.displayName : item.sender)…"),
                          text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(1...4)
                    .focused($focused)
                    .disabled(sending)
                    .submitLabel(.send)
                    .onSubmit(send)
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color(hex: "#0B0C0E"))
                        .frame(width: 28, height: 28)
                        .background(Color(hex: "#F5F6F8"))
                        .clipShape(Circle())
                }
                .buttonStyle(PressStyle())
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
                .opacity(sending ? 0.4 : 1)
                .accessibilityLabel(Text("Send"))
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color.white.opacity(focused ? 0.12 : 0.07))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .onChange(of: store.lastReplySent) { _, sent in
                // Gone through: the field empties, as the island's does.
                if let sent, sent == pending { text = ""; pending = nil }
            }
        }
    }

    private func send() {
        guard store.reply(to: item, text: text) else { return }
        pending = store.replyInFlight
        focused = false
    }
}

/// One line per service, as the island's message pills: its mark, how many wait, and the newest message.
struct MessagesSection: View {
    @ObservedObject private var store = PhoneStore.shared
    var open: (MessageSource) -> Void

    var body: some View {
        let sources = store.inbox.shownSources
        if store.hasInbox && !sources.isEmpty {
            VStack(spacing: 8) {
                SectionHeader(title: String(localized: "Messages"))
                ForEach(sources, id: \.self) { source in
                    Button { open(source) } label: { row(source) }
                        .buttonStyle(PressStyle())
                }
            }
        }
    }

    private func row(_ source: MessageSource) -> some View {
        let last = store.inbox.last(from: source)
        let waiting = store.inbox.unread[source] ?? 0
        return HStack(spacing: 12) {
            ZStack {
                if source == .ato {
                    MiniMochi(state: waiting > 0 ? .question : .idle, color: nil, character: MochiCharacter(), size: 34, ato: true)
                } else {
                    MiniMochi(state: waiting > 0 ? .question : .idle, color: source.pillColor, character: MochiCharacter(), size: 34)
                }
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: source.displayName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(IslandPalette.text)
                    if waiting > 0 {
                        Text("\(waiting) waiting")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Color(hex: source.accentHex == "#1B2FEB" ? "#8B9BFF" : source.accentHex))
                    }
                }
                if let last {
                    Text(verbatim: (last.sender.isEmpty ? "" : last.sender + ": ") + last.text.replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: 12))
                        .foregroundColor(IslandPalette.secondary)
                        .lineLimit(1)
                } else {
                    Text("Nothing waiting.")
                        .font(.system(size: 12))
                        .foregroundColor(IslandPalette.tertiary)
                }
            }
            Spacer(minLength: 0)
            if let last {
                Text(verbatim: InboxTime.ago(last.at))
                    .font(.system(size: 11))
                    .foregroundColor(IslandPalette.tertiary)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(IslandPalette.faint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(CardBackground(wash: waiting > 0 ? .indigo : nil))
    }
}

/// A service's messages, newest first (MessagesListView and MessageRow), each opening with its reply box.
struct MessageListSheet: View {
    var source: MessageSource
    @ObservedObject private var store = PhoneStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var opened: InboxItem?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        let list = store.inbox.messages(from: source)
                        if list.isEmpty {
                            Text("Nothing waiting.")
                                .font(.system(size: 13))
                                .foregroundColor(IslandPalette.secondary)
                                .padding(.top, 20)
                        }
                        ForEach(list) { item in
                            Button { opened = item } label: { MessageRowView(item: item) }
                                .buttonStyle(PressStyle())
                        }
                    }
                    .padding(14)
                }
            }
            .navigationTitle(Text(verbatim: source.displayName))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.black, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .navigationDestination(item: $opened) { item in
                MessageDetailView(item: item)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(.black)
    }
}

/// MessageRow: the accent dot, who and where, when, and the first line.
struct MessageRowView: View {
    var item: InboxItem

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle().fill(Color(hex: item.source.accentHex)).frame(width: 5, height: 5)
                    .opacity(item.read ? 0.35 : 1)
                Text(verbatim: item.sender.isEmpty ? item.source.displayName : item.sender)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color(hex: item.read ? "#8E939C" : "#C5C8CD"))
                    .lineLimit(1)
                Text(verbatim: item.origin)
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(hex: "#6B7079"))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(verbatim: InboxTime.ago(item.at))
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(hex: "#6B7079"))
            }
            Text(verbatim: item.text.replacingOccurrences(of: "\n", with: " "))
                .font(.system(size: 12.5))
                .foregroundColor(Color(hex: "#9398A1"))
                .lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: item.source.accentHex).opacity(item.read ? 0.04 : 0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// One message, whole, with its reply box. Opening it reads it, on the computer too.
struct MessageDetailView: View {
    var item: InboxItem
    @ObservedObject private var store = PhoneStore.shared

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    WhoRow(item: item)
                    MessageText(item: item, lines: nil)
                        .textSelection(.enabled)
                    ReplyBox(item: current)
                }
                .padding(16)
                .background(CardBackground(wash: nil))
                .padding(14)
            }
        }
        .navigationTitle(Text(verbatim: item.sender.isEmpty ? item.source.displayName : item.sender))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { store.markRead(item) }
    }

    /// The message as the store has it now (its read state moves).
    private var current: InboxItem {
        store.inbox.messages.first { $0.id == item.id && $0.source == item.source } ?? item
    }
}

// MARK: Agenda

/// AgendaView's list: today's meetings, the one on now or next first in view.
struct AgendaSection: View {
    @ObservedObject private var store = PhoneStore.shared

    var body: some View {
        if store.hasAgenda && store.agenda.status != "off" {
            VStack(spacing: 8) {
                SectionHeader(title: String(localized: "Agenda · today"),
                              trailing: store.agenda.updatedAt.map { String(localized: "Updated \(Self.clock.string(from: $0))") })
                TimelineView(.periodic(from: .now, by: 20)) { context in
                    VStack(spacing: 4) {
                        if store.agenda.meetings.isEmpty {
                            Text(verbatim: emptyText)
                                .font(.system(size: 12))
                                .foregroundColor(IslandPalette.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                        }
                        ForEach(store.agenda.meetings) { m in
                            let focus = AgendaRules.focus(store.agenda.meetings.map(\.meeting), now: context.date)?.attemptID == m.id
                            AgendaRowView(meeting: m.meeting, now: context.date, isFocus: focus)
                        }
                    }
                    .padding(10)
                    .background(CardBackground(wash: nil))
                }
            }
        }
    }

    private var emptyText: String {
        switch store.agenda.status {
        case "loading": return String(localized: "Loading…")
        case "signedOut": return String(localized: "Sign in to the commercial panel on your computer.")
        case "noPanelAccess": return String(localized: "This account has no access to the commercial panel.")
        case "failed": return String(localized: "Your computer could not read the Agenda.")
        default: return String(localized: "No meetings today.")
        }
    }

    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}

/// AgendaRow, value for value: times, the department's bar, the customer and case code, the panel's words, the phase.
struct AgendaRowView: View {
    let meeting: AgendaMeeting
    let now: Date
    let isFocus: Bool

    private var phase: AgendaPhase { AgendaRules.phase(of: meeting, now: now) }

    private var isPast: Bool {
        switch phase {
        case .ended, .done: return true
        default: return false
        }
    }

    private var accent: Color { Color(hex: meeting.department == .onboarding ? "#A78BFA" : "#22D3EE") }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: AgendaSection.clock.string(from: meeting.start))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundColor(Color(hex: isPast ? "#6B7079" : "#F5F6F8"))
                Text(verbatim: AgendaSection.clock.string(from: meeting.end))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundColor(Color(hex: "#6B7079"))
            }
            .frame(width: 38, alignment: .leading)

            RoundedRectangle(cornerRadius: 1)
                .fill(accent.opacity(isPast ? 0.35 : 1))
                .frame(width: 2, height: 26)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Group {
                        if meeting.title.isEmpty { Text("Unnamed customer") } else { Text(verbatim: meeting.title) }
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(Color(hex: isPast ? "#8E939C" : "#E6E8EB"))
                    .lineLimit(1).truncationMode(.tail)
                    .layoutPriority(1)
                    if let code = meeting.publicID {
                        Text(verbatim: code)
                            .font(.system(size: 9, weight: .bold).monospaced())
                            .foregroundColor(Color(hex: "#C5C8CD"))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.25), lineWidth: 0.5))
                            .fixedSize()
                    }
                }
                Text(verbatim: subtitle)
                    .font(.system(size: 10))
                    .foregroundColor(Color(hex: "#7D828B"))
                    .lineLimit(1).truncationMode(.tail)
            }

            Spacer(minLength: 4)

            Text(verbatim: phaseText)
                .font(.system(size: 10.5, weight: phase == .now ? .semibold : .regular))
                .foregroundColor(Color(hex: phaseHex))
                .fixedSize()
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent.opacity(isFocus ? 0.12 : 0.05))
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }

    /// "Onboarding · 1ª conexão · Confirmada · 2ª tent." — the panel's own words.
    private var subtitle: String {
        var parts = [Self.loc(meeting.department.title), Self.loc(AgendaRules.stageLabel(meeting.stageKey))]
        if let state = AgendaRules.attemptStateLabel(meeting.attemptState) { parts.append(Self.loc(state)) }
        if meeting.attemptSequence > 1 { parts.append(String(localized: "attempt \(meeting.attemptSequence)")) }
        return parts.joined(separator: " · ")
    }

    private var phaseText: String {
        switch phase {
        case .upcoming(let minutes) where minutes >= 60:
            let hours = minutes / 60, rest = minutes % 60
            return rest == 0 ? String(localized: "in \(hours) h") : String(localized: "in \(hours) h \(rest) min")
        case .upcoming(let minutes): return String(localized: "in \(minutes) min")
        case .now: return String(localized: "now")
        case .ended: return String(localized: "ended")
        case .done: return String(localized: "held")
        }
    }

    private var phaseHex: String {
        switch phase {
        case .now: return "#34D399"
        case .upcoming(let minutes) where minutes <= 15: return "#FBBF24"
        case .upcoming: return "#C5C8CD"
        case .ended, .done: return "#6B7079"
        }
    }

    /// A catalogue key held in a variable (the Mac's `L(key:)`).
    private static func loc(_ key: String) -> String {
        String(localized: String.LocalizationValue(key))
    }
}

// MARK: Shared

/// The "Agents" header's shape, for every section of the list.
struct SectionHeader: View {
    var title: String
    var trailing: String? = nil

    var body: some View {
        HStack {
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(IslandPalette.secondary)
            Spacer()
            if let trailing {
                Text(verbatim: trailing)
                    .font(.system(size: 11))
                    .foregroundColor(IslandPalette.tertiary)
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
    }
}
