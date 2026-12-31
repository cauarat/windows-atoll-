import AppKit
import SwiftUI

/// The answering half of a message card: the bar, the button that sends it, and
/// the emoji underneath. The notification card and Home draw the same one.
///
/// The bar holds what goes into the message — a file, words, a voice — and the
/// paper plane beside it is the only thing on the row that ends it. Copying is
/// a click on what was sent, and the conversation itself is a click on whose it
/// is (`MessageOriginButton`), so neither needs a button here.
///
/// What was typed and what sending means stay with the card: one of them closes
/// afterwards and the other does not.
struct MessageReplySection: View {
    @ObservedObject var state: AppState
    let message: InboxMessage
    @Binding var text: String
    let sending: Bool
    /// Whether this is the card the island is showing. Both live in the tree at
    /// once, and only the one on screen has an open tray.
    let showing: Bool
    var focused: FocusState<ReplyFocus?>.Binding
    let send: () -> Void

    @ObservedObject private var recorder = VoiceRecorder.shared
    @ObservedObject private var glow = SendGlow.shared
    /// Where the cursor was, for an emoji picked while it is somewhere else.
    @State private var caret: Int?

    private var canReply: Bool { message.conversationID != nil }
    private var open: Bool { showing && canReply && state.replyEmojisOpen }
    /// The message, while an answer to it is being put together here.
    private var answering: String? {
        let started = focused.wrappedValue != nil || sending || !text.isEmpty
            || !state.replyAttachments.isEmpty || state.isPickingFile || recorder.isRecording
        return showing && started ? message.id : nil
    }

    var body: some View {
        MessageBar(state: state, key: message.id, sending: sending, canSend: canSend,
                   canAttach: canAttach, hasEmojis: canReply, open: open,
                   lit: focused.wrappedValue == .reply, focused: focused,
                   send: submit, write: write, insert: insert, toggle: toggle) {
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused(focused, equals: .reply)
                .disabled(sending || !canReply)
                .onSubmit(submit)
                .onExitCommand { if open { toggle() } }
        }
        // The island closes on its own timer, which knows nothing about a
        // half-written sentence. The cursor being in a field is what holds it.
        .onChange(of: focused.wrappedValue) { _, field in
            state.isReplying = field != nil
            state.isPinned = field != nil
        }
        .onChange(of: answering) { last, id in
            MessageInbox.shared.answering(id, after: last)
        }
        .onChange(of: text) { _, words in
            glow.typed(message.id, words)
            noteCaret()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification)) { _ in
            noteCaret()
        }
        .onAppear { if showing { EmojiLibrary.shared.load() } }
        .onChange(of: showing) { _, isShowing in
            if isShowing { EmojiLibrary.shared.load() } else { state.replyEmojisOpen = false }
        }
        // Put away already when another card took its place, which may have the
        // emoji open for itself by now.
        .onDisappear { if showing { state.replyEmojisOpen = false } }
    }

    // MARK: The bar

    /// Focus is by click, never automatic: taking it on arrival would pull the
    /// cursor out of whatever someone is typing in, for a message they did not
    /// ask for. Asking for the keyboard first, in the same turn, is what makes
    /// the click actually land.
    private func write() {
        NotificationCenter.default.post(name: .islandWantsKeyboard, object: nil)
        focused.wrappedValue = .reply
    }

    private var placeholder: String {
        if !canReply { return L("No reply channel") }
        if sending { return L("Sending…") }
        return L("Reply to \(message.senderName)…")
    }

    /// Whether this message's source can carry files at all.
    private var canAttach: Bool { canReply && message.source.supportsAttachments }

    /// A reply needs words or files, not necessarily both — sending a
    /// screenshot with nothing to say is a perfectly ordinary thing to do.
    private var canSend: Bool {
        !text.trimmed.isEmpty || !state.replyAttachments.isEmpty
    }

    private func submit() {
        guard canSend, !sending else { return }
        withAnimation(IslandMotion.open) { state.replyEmojisOpen = false }
        send()
    }

    // MARK: Emoji

    /// The search takes the cursor when the tray opens, and the reply gets it
    /// back, where it was, when it closes.
    private func toggle() {
        let opening = !state.replyEmojisOpen
        withAnimation(IslandMotion.open) { state.replyEmojisOpen = opening }
        NotificationCenter.default.post(name: .islandWantsKeyboard, object: nil)
        if opening {
            // The field is only in the card from the next pass on.
            DispatchQueue.main.async { focused.wrappedValue = .search }
        } else {
            returnToReply()
        }
    }

    /// Puts one in the reply where the cursor is, or was.
    private func insert(_ emoji: String) {
        guard canReply, !sending else { return }
        if focused.wrappedValue == .reply, let editor = Self.editor {
            // Through the editor, the way a keystroke arrives: it takes the
            // place of a selection, and ⌘Z takes it back.
            editor.insertText(emoji, replacementRange: editor.selectedRange())
            return
        }
        let words = text as NSString
        let place = min(caret ?? words.length, words.length)
        text = words.replacingCharacters(in: NSRange(location: place, length: 0), with: emoji)
        caret = place + (emoji as NSString).length
        // Picked from a search, the next one may be too.
        if focused.wrappedValue != .search { returnToReply() }
    }

    private func returnToReply() {
        guard !recorder.isRecording else { return }
        let place = caret
        NotificationCenter.default.post(name: .islandWantsKeyboard, object: nil)
        focused.wrappedValue = .reply
        // A field given the cursor by code comes with everything in it
        // selected, and the next letter would replace the lot.
        DispatchQueue.main.async {
            guard let editor = Self.editor else { return }
            let length = (editor.string as NSString).length
            editor.setSelectedRange(NSRange(location: min(place ?? length, length), length: 0))
        }
    }

    private func noteCaret() {
        // The window's one editor serves the search as well: only what it says
        // while it holds the reply is about the reply.
        guard showing, focused.wrappedValue == .reply, let editor = Self.editor, editor.string == text else { return }
        let range = editor.selectedRange()
        caret = range.location + range.length
    }

    /// The text view typing goes through while one of the fields has the cursor.
    private static var editor: NSTextView? {
        guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isFieldEditor else { return nil }
        return editor
    }
}

/// What a message is written with, on every card that writes one: the bar with
/// a file, the words and a voice in it, the paper plane beside it, and the
/// emoji underneath.
///
/// One view for all of them on purpose. The card for writing to somebody had a
/// bar of its own, and when the one under a received message was drawn again it
/// stayed as it was, so the same person looked like two different apps. What
/// differs is only what stands in the middle of the bar: a reply is typed there,
/// and on the other card, whose words are written above it, it says how they are
/// sent (`DirectMessageView`).
struct MessageBar<Middle: View>: View {
    @ObservedObject var state: AppState
    /// Who the light that says it went answers for: the message being replied
    /// to, or the person being written to.
    let key: String
    let sending: Bool
    let canSend: Bool
    let canAttach: Bool
    /// A card nobody can answer has no field for an emoji to go in.
    let hasEmojis: Bool
    let open: Bool
    /// Whether the words have the cursor, wherever they are.
    let lit: Bool
    var focused: FocusState<ReplyFocus?>.Binding
    let send: () -> Void
    /// A click on the bar is a click toward writing.
    let write: () -> Void
    let insert: (String) -> Void
    let toggle: () -> Void
    @ViewBuilder let middle: () -> Middle

    @ObservedObject private var recorder = VoiceRecorder.shared

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                bar
                SendArrowButton(key: key, sending: sending, canSend: canSend, look: .plane, action: send)
            }
            if hasEmojis {
                EmojiTray(open: open, focused: focused, insert: insert, toggle: toggle)
                    .disabled(sending)
            }
        }
        // Before the message: shown whole, that one takes any height there is,
        // and an open tray sharing it evenly was left with one line of emoji.
        .layoutPriority(1)
    }

    private var bar: some View {
        HStack(spacing: 0) {
            // Nothing for a source that cannot carry a file: a button that
            // always fails is worse than no button.
            if canAttach {
                AttachButton(state: state, round: true)
            }

            // While recording, the field is what steps aside: nothing is
            // staged yet, so there is no row to grow into.
            if recorder.isRecording {
                RecordingStrip(state: state, round: true)
                    .padding(.leading, 5)
            } else {
                middle().padding(.horizontal, canAttach ? 5 : 9)
            }

            // Gone for a source that could not carry the clip anyway.
            if canAttach {
                VoiceRecordButton(state: state, round: true)
            }
        }
        .modifier(SendGlowField(key: key, size: 13, inset: 11))
        .padding(.horizontal, 5)
        .frame(height: 36)
        .background(Capsule().fill(Color.white.opacity(lit ? 0.14 : 0.09)))
        // A file hovering over an open reply says so here, rather than by
        // morphing the character into a bin and taking the card away.
        .overlay(
            Capsule().strokeBorder(Color(hex: "#22C55E"), lineWidth: state.replyDragOver ? 1.5 : 0)
        )
        .contentShape(Capsule())
        .simultaneousGesture(TapGesture().onEnded { write() })
    }
}

extension InboxMessage {
    /// Who a card says it is from: the service itself when nobody is named.
    var senderName: String { sender.isEmpty ? source.displayName : sender }
}
