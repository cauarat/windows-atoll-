import SwiftUI

/// Home, when it is holding a message.
///
/// The difference from `MessageView` is which message, and that is the whole
/// point. `MessageView` shows `inbox.active` — the newest **unread** — so it
/// empties the moment you answer. This shows the newest from a source whether
/// or not it has been read, so the notification is still here when you come
/// back to Home after it has folded away.
struct HomeMessageView: View {
    @ObservedObject var state: AppState
    let content: HomeContent

    @ObservedObject private var inbox = MessageInbox.shared
    @ObservedObject private var copier = MessageCopier.shared
    @ObservedObject private var glow = SendGlow.shared

    @State private var text: String = ""
    @State private var sending = false
    @State private var failure: String?
    @State private var shownID: String?
    @FocusState private var focused: ReplyFocus?

    private var message: InboxMessage? { inbox.homeMessage }
    private var showing: Bool { state.mode == .expanded && state.view == .overview }

    var body: some View {
        ZStack {
            CardBackground(wash: nil)
            if let message {
                VStack(alignment: .leading, spacing: 6) {
                    whoRow(message).modifier(SendGlowInk())
                    // What went wrong is said as the red goes out, not under it.
                    let problem = glow.covering(message.id) == nil
                        ? failure ?? copier.failure(for: message.id) : nil
                    MessageBody(text: problem ?? message.body,
                                isFailure: problem != nil,
                                full: state.messageFullBody,
                                audio: message.audio,
                                onRetryTranscript: { VoiceTranscripts.shared.retry(message) },
                                source: message.source,
                                photo: message.photo,
                                files: message.files,
                                caption: message.text,
                                hideCharacters: state.hideCharacters,
                                onCopy: copier.clickToCopy(message, unless: problem),
                                copyStatus: problem == nil ? copier.status(for: message.id) : nil,
                                animates: state.mode == .expanded && state.view == .overview)
                        .modifier(SendGlowInk())
                    if ReplyAttachmentsRow.isNeeded(state) {
                        ReplyAttachmentsRow(state: state)
                    }
                    MessageReplySection(state: state, message: message, text: $text, sending: sending,
                                        showing: showing,
                                        focused: $focused) { send(message) }
                }
                .padding(.leading, IslandConst.lead(116, flush: 16, hidden: state.hideCharacters))
                .padding(.trailing, 16)
                .padding(.vertical, IslandView.replyCardMargin(canReply: message.conversationID != nil))
                .onAppear { resetIfNew(message) }
                // Only once it is on screen: what is staged and what is being
                // recorded belong to the card that is.
                .onChange(of: showing ? message.id : nil) { _, id in
                    if id != nil { resetIfNew(message) }
                }
            } else {
                Text(loc: emptyLine)
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "#8E939C"))
                    .padding(.leading, IslandConst.lead(116, flush: 16, hidden: state.hideCharacters))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onDisappear { release() }
    }

    private var emptyLine: String {
        switch content {
        case .ato:        return "Nothing from Ato yet."
        case .mattermost: return "Nothing from Mattermost yet."
        case .whatsapp:   return "Nothing from WhatsApp yet."
        default:          return "No messages yet."
        }
    }

    // MARK: – Rows

    private func whoRow(_ message: InboxMessage) -> some View {
        HStack(spacing: 7) {
            MessageOriginButton(message: message, logo: true) { MessageConversation.open(message) }
            Spacer(minLength: 6)
            Text(message.timeAgo())
                .font(.system(size: 11))
                .foregroundColor(Color(hex: "#6B7079"))
                .fixedSize()
        }
    }

    // MARK: – Behaviour

    private func resetIfNew(_ message: InboxMessage) {
        guard shownID != message.id else { return }
        shownID = message.id
        text = ""
        failure = nil
        sending = false
        // Files staged for the last sender must not ride along to the next,
        // and neither must half a sentence spoken at them.
        VoiceRecorder.shared.cancel()
        ReplyAttachmentStore.clear(state: state)
        state.replyEmojisOpen = false
    }

    private func release() {
        focused = nil
        state.isReplying = false
        state.isPinned = false
        VoiceRecorder.shared.cancel()
        AttachmentPlayer.shared.stop()
        ReplyAttachmentStore.clear(state: state)
        state.replyEmojisOpen = false
    }

    /// Sends, and stays put. Unlike the notification card this never collapses
    /// the island afterwards — you opened Home yourself, so nothing should take
    /// it away.
    private func send(_ message: InboxMessage) {
        let body = text.trimmed
        let attachments = state.replyAttachments
        guard !body.isEmpty || !attachments.isEmpty,
              !sending, let conversation = message.conversationID else { return }
        let who = message.senderName
        let wasFocused = focused != nil
        sending = true
        failure = nil
        glow.begin(message.id, closes: false)
        _ = conversation
        Task {
            do {
                try await MessageInbox.shared.reply(to: message, text: body,
                                                    attachments: attachments)
                await MainActor.run {
                    sending = false
                    glow.sent(message.id, to: who, closes: false)
                    text = ""
                    ReplyAttachmentStore.clear(state: state)
                    SoundEngine.shared.play("send")
                }
            } catch {
                await MainActor.run {
                    sending = false
                    failure = error.localizedDescription
                    glow.failed(message.id, to: who)
                    // Back in the field it gave up while sending, so Return
                    // tries again.
                    if wasFocused, state.mode == .expanded, state.view == .overview {
                        DispatchQueue.main.async { focused = .reply }
                    }
                }
            }
        }
    }
}
