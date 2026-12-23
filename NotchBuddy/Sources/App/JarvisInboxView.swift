#if !APPSTORE

import SwiftUI

/// What the Jarvis button opens: every notice still waiting, newest first.
///
/// Drawn to `MessagesListView`'s own measures, so it reads as one more of the
/// app's lists. Only the summary and "Clear all" under it are his.
struct JarvisInboxView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var store = JarvisStore.shared
    @State private var hoveringClear = false

    private static let row: CGFloat = 36, gap: CGFloat = 3, most = 5

    /// The other lists' 240, and more only when five of his need it.
    static func height(_ n: Int) -> CGFloat {
        n == 0 ? 160 : max(240, 136 + CGFloat(min(n, most)) * (row + gap))
    }

    private var isDown: Bool { store.link == .down }

    var body: some View {
        ZStack {
            CardBackground(wash: .indigo)
            VStack(alignment: .leading, spacing: 4) {
                header
                if store.inbox.isEmpty {
                    Text(verbatim: isDown ? L("Jarvis did not answer. The notices come back by themselves.") : L("No notices waiting."))
                        .font(.system(size: 13))
                        .foregroundColor(Color(hex: isDown ? "#FF8D97" : "#8E939C"))
                        .lineLimit(2)
                        .padding(.top, 2)
                    Spacer(minLength: 0)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: Self.gap) {
                            ForEach(store.inbox) { n in
                                JarvisRow(notice: n, onTap: { store.open(n) }, onClear: { store.dismiss(n) })
                            }
                        }
                    }
                }
                footer
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .contentShape(Rectangle())   // taps must not fall through to the desktop
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button {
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
            if !store.inbox.isEmpty {
                Text("\(store.inbox.count) waiting")
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#6B7079"))
                    .fixedSize()
            }
        }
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
            if !store.inbox.isEmpty {
                Button { store.dismissAll() } label: {
                    Text("Clear all")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: hoveringClear ? "#F5F6F8" : "#6B7079"))
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveringClear = $0 }
                .help("Takes every notice off this list. Nothing changes in Jarvis.")
            }
        }
        .padding(.top, 4)
    }
}

/// `MessageRow`, with a notice in it.
private struct JarvisRow: View {
    let notice: JarvisNotice
    let onTap: () -> Void
    let onClear: () -> Void

    @State private var hovering = false
    @State private var hoveringClear = false

    private var accent: Color { Color(hex: notice.hex) }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Circle().fill(accent).frame(width: 5, height: 5)
                Text(verbatim: notice.who)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color(hex: "#C5C8CD"))
                    .lineLimit(1).truncationMode(.tail)
                    .layoutPriority(1)
                Text(verbatim: "Jarvis · \(notice.matter)")
                    .font(.system(size: 10))
                    .foregroundColor(Color(hex: "#6B7079"))
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                if let at = notice.at {
                    Text(verbatim: InboxMessage.ago(at))
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: "#6B7079"))
                        .fixedSize()
                }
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
            Text(verbatim: notice.line)
                .font(.system(size: 10.5))
                .foregroundColor(Color(hex: "#9398A1"))
                .lineLimit(1).truncationMode(.tail)
                .padding(.leading, 10)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent.opacity(hovering ? 0.16 : 0.08))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onHover { hovering = $0 }
        .accessibilityAction(.default, onTap)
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

// MARK: - One line for each notice

@MainActor
private extension JarvisNotice {
    var who: String {
        switch kind {
        case .standby: return JarvisStage.standby
        case .session where !about.isEmpty: return about
        default: return name.isEmpty ? "Jarvis" : name
        }
    }

    var matter: String {
        switch kind {
        case .arrival:   return L("new client")
        case .audit:     return L("audit")
        case .stage:     return L("stage")
        case .minutes:   return L("minutes")
        case .mask:      return L("mask")
        case .standby:   return L("overdue")
        case .recording: return L("recording")
        case .session:   return L("sign-in")
        case .task:      return L("task")
        case .tracking:  return L("tracking")
        case .ato:       return "Ato"
        }
    }

    var line: String {
        switch kind {
        case .arrival:   return L("Entered \(about).")
        case .audit where good: return L("Passed, nothing pending.")
        case .audit:     return reasons.isEmpty ? L("Audit failed") : L("Failed: \(reasons.joined(separator: " · "))")
        case .stage:     return L("Left \(detail), now in \(about).")
        case .minutes:   return L("The meeting's minutes are in Drive.")
        case .mask:      return L("The draft is ready, waiting for your approval.")
        case .standby:   return count == 1 ? L("1 client is past the return date.") : L("\(count) clients are past the return date.")
        case .recording: return L("The recording and the minutes are ready.")
        case .session:   return L("The session expired. Audits will fail.")
        case .task:
            let what = JarvisCard.task(about)
            return detail.isEmpty ? what : "\(what): \(detail)"
        case .tracking where good: return L("Invoice and carrier found.")
        case .tracking:
            return detail == "transportadora_desconhecida" ? L("The carrier was not recognized.") : L("Something is missing from the Toletus profile.")
        case .ato:       return about
        }
    }
}

#endif
