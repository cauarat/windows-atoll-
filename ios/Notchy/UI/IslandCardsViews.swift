import SwiftUI
import UIKit

// MARK: - The island's other cards, on the phone
//
// The player, the message Home shows, a service at rest, the message lists with their reply box, and today's
// Agenda, drawn with the values of the Mac's own views: NowPlayingCardView.swift, HomeMessageView.swift,
// IntegrationCardView, MessagesListView and MessageRow (IslandViewContent.swift) and AgendaRow (AgendaView.swift).
// Beside each service sits its own Mochi, the one the island draws: in the character and colour its pill wears on
// the computer, asleep with it, and Ato as Ato (PillInfo, IslandCards.swift). What the phone cannot have (the
// playing app's icon, the volume, attachments) is left out, not imitated.

// MARK: Player

/// NowPlayingCardView's content: the cover with Mochi listening along, the title rows, the scrubber
/// and the transport. The phone's buttons press the island's.
struct PlayerCard: View {
    @ObservedObject private var store = PhoneStore.shared
    /// Where the finger holds the scrubber. Nil again by itself when it lifts, or when the list takes the touch away
    /// to scroll, which then seeks nowhere.
    @GestureState private var scrubbing: Double?

    var body: some View {
        if let n = store.nowPlaying {
            // Twice a second while it plays and not at all while it does not, as on the Mac.
            TimelineView(.animation(minimumInterval: 0.5, paused: !n.playing || !store.isConnected)) { context in
                HStack(spacing: 14) {
                    artwork(n)
                    VStack(alignment: .leading, spacing: 0) {
                        titleRows(n)
                        Spacer(minLength: 6)
                        scrubber(n, now: n.playing ? context.date : Date())
                        Spacer(minLength: 8)
                        transport(n)
                    }
                }
            }
            .frame(height: 108)
            // The buttons press the computer's: with nobody at the other end they are off, and look it.
            .disabled(!store.isConnected)
            .opacity(store.isConnected ? 1 : 0.5)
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
            // The player's own Mochi, on the record: a body of 23, as on the Mac.
            ZStack {
                Circle().fill(Color(hex: "#0B0C0E")).frame(width: 28, height: 28)
                MiniMochi(store.playerPill, size: 23 / 0.6, dancing: n.playing)
                    .frame(width: 23, height: 23)
            }
            .offset(x: 6, y: 6)
        }
        .accessibilityHidden(true)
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
                        .updating($scrubbing) { g, held, _ in held = min(max(g.location.x / geo.size.width, 0), 1) * total }
                        .onEnded { g in store.media("seek", time: min(max(g.location.x / geo.size.width, 0), 1) * total) }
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

    /// The Mac's five buttons, 18 apart where there is room and closer together where there is not: the card is
    /// never wider than the phone.
    private func transport(_ n: NowPlayingInfo) -> some View {
        HStack(spacing: 0) {
            skipButton(seconds: n.skipBack, forward: false)
            Spacer(minLength: 2)
            button("backward.fill", "Previous", size: 13) { store.media("previous") }
            Spacer(minLength: 2)
            button(n.playing ? "pause.fill" : "play.fill", "Play / Pause", size: 17) { store.media("toggle") }
            Spacer(minLength: 2)
            button("forward.fill", "Next", size: 13) { store.media("next") }
            Spacer(minLength: 2)
            skipButton(seconds: n.skipForward, forward: true)
        }
        .frame(maxWidth: 5 * 26 + 4 * 18)
        .frame(maxWidth: .infinity)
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
            .modifier(TransportKey())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(forward ? Text("Skip forward") : Text("Skip back"))
    }

    private func button(_ symbol: String, _ label: LocalizedStringKey, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .modifier(TransportKey())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    /// Drawn at the Mac's size, touched at a finger's.
    private struct TransportKey: ViewModifier {
        func body(content: Content) -> some View {
            content
                .foregroundColor(Color(hex: "#F1F2F4"))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle().inset(by: -8))
        }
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

/// InboxMessage.timeAgo: "now" under a minute, then the abbreviated relative time, kept true while it is on screen.
struct TimeAgo: View {
    var date: Date

    var body: some View {
        TimelineView(.periodic(from: date, by: 60)) { context in
            Text(verbatim: Self.text(date, now: max(context.date, Date())))
        }
    }

    static func text(_ date: Date, now: Date) -> String {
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
            // What came with the words, unless they already begin by saying it ("📷 Photo", "🎤 Voice message").
            if item.audio, !item.text.hasPrefix("🎤") { Image(systemName: "waveform").font(.system(size: 10)) }
            if item.photo, !item.text.hasPrefix("📷") { Image(systemName: "photo").font(.system(size: 10)) }
            if item.files > 0, !item.photo, !item.audio, !item.text.hasPrefix("📎") { Image(systemName: "paperclip").font(.system(size: 10)) }
            Text(verbatim: item.text.isEmpty ? " " : item.truncated ? item.text + "…" : item.text)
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
    var onAnswering: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WhoRow(item: item)
            MessageText(item: item)
                .contentShape(Rectangle())
                .onTapGesture(perform: onOpen)
            ReplyBox(item: item, onAnswering: onAnswering)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WhoRow: View {
    var item: InboxItem

    var body: some View {
        HStack(spacing: 6) {
            SourceMark(source: item.source)
            Text(verbatim: item.senderName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color(hex: "#F5F6F8"))
                .lineLimit(1)
                .layoutPriority(1)
            Text(verbatim: item.origin)
                .font(.system(size: 12))
                .foregroundColor(Color(hex: "#8E939C"))
                .lineLimit(1)
            Spacer(minLength: 6)
            TimeAgo(date: item.at)
                .font(.system(size: 11))
                .foregroundColor(Color(hex: "#6B7079"))
                .fixedSize()
        }
    }
}

extension InboxItem {
    /// Who it is from: the service itself when it did not say.
    var senderName: String { sender.isEmpty ? source.displayName : sender }
}

/// IntegrationCardView at rest: a service with nothing to show, and how it is doing.
struct ServiceCard: View {
    var pill: PillInfo
    @ObservedObject private var store = PhoneStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(Color(hex: pill.color)).frame(width: 7, height: 7)
                Text(verbatim: pill.label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Color(hex: "#F5F6F8"))
                if !pill.isPlayer {
                    Text("Messages")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#8E939C"))
                }
            }
            if pill.isPlayer {
                Text("Nothing playing.")
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "#8E939C"))
            } else {
                HStack(spacing: 5) {
                    Circle().fill(Color(hex: pill.connectionProblem == nil ? "#22C55E" : "#F4505E")).frame(width: 5, height: 5)
                    status
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#6B7079"))
                }
            }
        }
    }

    private var status: Text {
        if let problem = pill.connectionProblem { return Text(problem) }
        let waiting = store.inbox.waiting(from: pill.source)
        return waiting > 0 ? Text("\(waiting) waiting") : pill.link == nil ? Text("Nothing waiting.") : Text("Connected")
    }
}

extension PillInfo {
    /// Why nothing arrives, when the reason is the connection and not a quiet morning (MessageSource.connectionProblem).
    var connectionProblem: LocalizedStringKey? {
        switch link {
        case .down: return "Not connected."
        // Still trying after it dropped is not connected either, and its Mochi is drawn that way.
        case .connecting: return presence == .offline ? "Not connected." : "Connecting…"
        case .connected, nil: return nil
        }
    }
}

// MARK: The reply box

/// The island's reply row: a field, and the white arrow that sends it. Only where the computer lets the phone
/// answer, and only for a message that has somewhere to go. The words belong to the message and not to the box
/// (ReplyDrafts): the island's box and the sheet's show the same ones, and the arrow sends those.
struct ReplyBox: View {
    var item: InboxItem
    /// Told when this box must stay where it is, and when it need not any more.
    var onAnswering: (Bool) -> Void = { _ in }
    @ObservedObject private var store = PhoneStore.shared

    var body: some View {
        if store.canReply && item.canReply {
            ReplyField(item: item, onAnswering: onAnswering).id(item.key)
        }
    }
}

private struct ReplyField: View {
    let item: InboxItem
    let onAnswering: (Bool) -> Void
    @ObservedObject private var store = PhoneStore.shared
    @ObservedObject private var drafts = PhoneStore.shared.drafts
    /// Send was tapped and the keyboard is on its way out.
    @State private var leaving = false
    @FocusState private var focused: Bool

    var body: some View {
        let sending = store.replyInFlight != nil
        let empty = drafts[item].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        HStack(spacing: 8) {
            TextField(String(localized: "Reply to \(item.senderName)…"),
                      text: Binding(get: { drafts[item] }, set: { drafts[item] = $0 }), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(Color(hex: "#F5F6F8"))
                .lineLimit(1...4)
                .focused($focused)
                .disabled(sending)
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color(hex: "#0B0C0E"))
                    .frame(width: 28, height: 28)
                    .background(Color(hex: "#F5F6F8"))
                    .clipShape(Circle())
                    .contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(PressStyle())
            .disabled(empty || sending || leaving || !store.isConnected)
            .opacity(sending || !store.isConnected ? 0.4 : 1)
            .accessibilityLabel(Text("Send"))
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Color.white.opacity(focused ? 0.12 : 0.07))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        // From the start: a box that comes back while its words are still on their way has to say so again.
        .onChange(of: answering, initial: true) { _, now in onAnswering(now) }
        .onDisappear { onAnswering(false) }
    }

    /// It has the keyboard, or its words are on their way and the computer has not answered yet.
    private var answering: Bool { focused || leaving || store.replyingTo?.key == item.key }

    /// The keyboard goes first: that is when iOS settles an autocorrection or a word still being composed, and only
    /// then is what the field shows what would be sent. Then the store sends what it holds for this message, once.
    private func send() {
        guard !leaving else { return }
        leaving = true
        focused = false
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            store.reply(to: item)
            leaving = false
        }
    }
}

// MARK: The services

/// A service's row: its own Mochi, how many wait, and the newest message — the island's pill and its queue in one.
struct ServiceRow: View {
    var pill: PillInfo
    @ObservedObject private var store = PhoneStore.shared

    var body: some View {
        let last = store.inbox.last(from: pill.source)
        let waiting = store.inbox.waiting(from: pill.source)
        HStack(spacing: 12) {
            MiniMochi(pill, size: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: pill.label)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(IslandPalette.text)
                        .lineLimit(1)
                    if let problem = pill.connectionProblem {
                        Text(problem)
                            .font(.system(size: 12))
                            .foregroundColor(Color(hex: "#FF8D97"))
                            .lineLimit(1)
                    } else if waiting > 0 {
                        Text("\(waiting) waiting")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color(hex: "#C5C8CD"))
                            .lineLimit(1)
                    }
                }
                Group {
                    if let last {
                        Text(verbatim: "\(last.senderName): \(last.oneLine)")
                    } else {
                        Text("Nothing waiting.")
                    }
                }
                .font(.system(size: 12))
                .foregroundColor(last == nil ? IslandPalette.tertiary : IslandPalette.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let last {
                TimeAgo(date: last.at)
                    .font(.system(size: 11))
                    .foregroundColor(IslandPalette.tertiary)
                    .fixedSize()
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(IslandPalette.faint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        // The wash its queue has on the island, while there is one.
        .background(CardBackground(wash: waiting > 0 ? .indigo : nil))
        .contentShape(Rectangle())
    }
}

extension InboxItem {
    /// Its text for a row of one line.
    var oneLine: String { text.replacingOccurrences(of: "\n", with: " ") }
}

/// The message services on the island, each with its Mochi, in the island's order.
struct MessagesSection: View {
    @ObservedObject private var store = PhoneStore.shared
    var open: (PillInfo) -> Void

    var body: some View {
        let pills = store.pills.filter { !$0.isPlayer }
        if !pills.isEmpty {
            VStack(spacing: 10) {
                SectionHeader(title: String(localized: "Messages"))
                ForEach(pills) { pill in
                    Button { open(pill) } label: { ServiceRow(pill: pill) }
                        .buttonStyle(PressStyle())
                }
            }
        }
    }
}

/// The player in the list: the card, or its Mochi asleep beside "Nothing playing." when nothing is loaded.
struct NowPlayingSection: View {
    @ObservedObject private var store = PhoneStore.shared

    var body: some View {
        if store.cutOff {
            EmptyView()
        } else if store.nowPlaying != nil {
            SectionHeader(title: String(localized: "Now Playing"))
            PlayerCard()
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(CardBackground(wash: nil))
        } else if let pill = store.pills.first(where: \.isPlayer) {
            SectionHeader(title: String(localized: "Now Playing"))
            HStack(spacing: 12) {
                MiniMochi(pill, size: 34)
                    .accessibilityHidden(true)
                Text("Nothing playing.")
                    .font(.system(size: 12))
                    .foregroundColor(IslandPalette.tertiary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(CardBackground(wash: nil))
        }
    }
}

/// A service's messages, newest first (MessagesListView and MessageRow), each opening with its reply box. The
/// Notifications pill's list holds every service's. Its Mochi sits beside the name, as in the island's list.
struct MessageListSheet: View {
    var pill: PillInfo
    @ObservedObject private var store = PhoneStore.shared
    @State private var opened: InboxItem?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let now = store.pills.first { $0.id == pill.id } ?? pill
        let list = store.inbox.messages(from: pill.source)
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if let problem = now.connectionProblem {
                            Text(problem)
                                .font(.system(size: 13))
                                .foregroundColor(Color(hex: "#FF8D97"))
                                .padding(.horizontal, 10)
                        } else if list.isEmpty {
                            Text("Nothing waiting.")
                                .font(.system(size: 13))
                                .foregroundColor(IslandPalette.secondary)
                                .padding(.horizontal, 10)
                        }
                        ForEach(list, id: \.key) { item in
                            Button { opened = item } label: { MessageRowView(item: item) }
                                .buttonStyle(PressStyle())
                        }
                    }
                    .padding(14)
                }
            }
            .navigationTitle(Text(verbatim: now.label))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        MiniMochi(now, size: 26 / 0.6)
                            .frame(width: 26, height: 26)
                            .accessibilityHidden(true)
                        Text(verbatim: now.label)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(IslandPalette.text)
                    }
                }
            }
            .toolbarBackground(.black, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .navigationDestination(item: $opened) { item in
                MessageDetailView(item: item)
            }
        }
        .overlay(alignment: .bottom) {
            // The sheet can cover the island and the line beside it, wherever the island sits: a reply that did not go
            // is said here, and only here while the sheet is up.
            if let toast = store.toast {
                Toast(text: toast)
                    .padding(.bottom, 24)
                    .transition(.opacity)
            }
        }
        // The messages were switched off on the computer: what was open of them closes.
        .onChange(of: store.offered.contains(PhoneLinkServices.capInbox)) { _, on in if !on { dismiss() } }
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
                Text(verbatim: item.senderName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color(hex: item.read ? "#8E939C" : "#C5C8CD"))
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(verbatim: item.origin)
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(hex: "#6B7079"))
                    .lineLimit(1)
                Spacer(minLength: 4)
                TimeAgo(date: item.at)
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(hex: "#6B7079"))
                    .fixedSize()
            }
            Text(verbatim: item.oneLine)
                .font(.system(size: 12.5))
                .foregroundColor(Color(hex: "#9398A1"))
                .lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: item.source.accentHex).opacity(item.read ? 0.04 : 0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }
}

/// One message, whole, its service's Mochi beside it as on the card it arrives on, with its reply box. Opening it
/// reads it, on the computer too.
struct MessageDetailView: View {
    var item: InboxItem
    @ObservedObject private var store = PhoneStore.shared

    var body: some View {
        let item = current
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        MiniMochi(store.pill(for: item.source), size: 40 / 0.6)
                            .frame(width: 44, height: 44)
                            .accessibilityHidden(true)
                        WhoRow(item: item)
                    }
                    MessageText(item: item, lines: nil)
                        .textSelection(.enabled)
                    if item.truncated {
                        Text("The rest of this message is on your computer.")
                            .font(.system(size: 11))
                            .foregroundColor(IslandPalette.tertiary)
                    }
                    ReplyBox(item: item)
                }
                .padding(16)
                .background(CardBackground(wash: nil))
                .padding(14)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle(Text(verbatim: item.senderName))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { store.markRead(item) }
    }

    /// The message as the store has it now: it gets read, and a voice message gets its transcript.
    private var current: InboxItem {
        store.inbox.messages.first { $0.key == item.key } ?? item
    }
}

// MARK: Agenda

/// AgendaView's list: today's meetings, the one on now or next first in view.
struct AgendaSection: View {
    @ObservedObject private var store = PhoneStore.shared

    /// Today's by this phone's clock: a list from yesterday under "today" would be somebody's missed meeting.
    private func today(_ now: Date) -> [MeetingInfo] {
        store.agenda.meetings.filter { Calendar.current.isDate($0.start, inSameDayAs: now) }
    }

    var body: some View {
        if store.agenda.status != "off" {
            VStack(spacing: 8) {
                SectionHeader(title: String(localized: "Agenda · today"),
                              trailing: store.agenda.updatedAt.map { String(localized: "Updated \(Self.clock.string(from: $0))") })
                TimelineView(.periodic(from: .now, by: 20)) { context in
                    let meetings = today(context.date)
                    VStack(spacing: 4) {
                        if meetings.isEmpty {
                            Text(verbatim: emptyText)
                                .font(.system(size: 12))
                                .foregroundColor(IslandPalette.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                        }
                        ForEach(meetings) { m in
                            let focus = AgendaRules.focus(meetings.map(\.meeting), now: context.date)?.attemptID == m.id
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
