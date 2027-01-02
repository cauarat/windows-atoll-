import SwiftUI

/// A new message to somebody: pick who, then write.
///
/// The one card that starts a conversation rather than answering one. It is
/// reached from a service's mascot on the app ring — "New message…" opens it
/// on the list, and a recent person on WhatsApp's fan opens it already
/// addressed — and it takes the keyboard when it appears, because being asked
/// for is the only way it ever does. Mattermost and Ato people, from the fan
/// or picked here, are written to on `DirectMessageView` instead.
///
/// The list's geometry (`.messages`): rows run the full width and Mochi rides
/// the header. Built from the reply box's own pieces, so writing here looks
/// like answering there; the reply cards themselves are untouched.
struct MessageComposeView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var composer = MessageComposer.shared
    @ObservedObject private var glow = SendGlow.shared

    @State private var text = ""
    /// Who a message just went to: the card folds with them still on it.
    @State private var leaving: ComposeRecipient?
    @FocusState private var focus: Field?

    private enum Field { case search, message }

    /// The island builds every view at once: this one is only "open" while it
    /// is the view on screen.
    private var isOpen: Bool { state.mode == .expanded && state.view == .compose }

    private var accent: Color { Color(hex: composer.source.accentHex) }

    var body: some View {
        ZStack {
            CardBackground(wash: .indigo)

            VStack(alignment: .leading, spacing: 6) {
                header
                if let person = composer.recipient ?? leaving {
                    writing(to: person)
                } else {
                    picking
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .contentShape(Rectangle())   // taps must not fall through to the desktop
        // `initial`: the island's cards are only in the tree while it is open,
        // and they come in already on the view asked for — so a card opened
        // from a closed island never sees `isOpen` change, only appear true.
        // Closing is only for a card that was open: every other view appears
        // with this one, and must not let go of a hold that is not its own.
        .onChange(of: isOpen, initial: true) { was, open in
            if open {
                leaving = nil
                takeKeyboard()
                draftChanged()
            } else if was {
                closed()
            }
        }
        // Addressed to somebody else, or back to the list, while already up.
        .onChange(of: composer.opened) { _, _ in
            guard isOpen else { return }
            takeKeyboard()
            draftChanged()
        }
        // Who has the cursor, for whatever asks before interrupting. What holds
        // the card is below: the words, in whichever field they are.
        .onChange(of: focus) { _, field in
            guard isOpen else { return }
            state.isReplying = field != nil
        }
        .onChange(of: text) { _, words in
            draftChanged()
            if let id = composer.recipient?.id { glow.typed(id, words) }
        }
        .onChange(of: composer.query) { _, _ in draftChanged() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 6) {
            Button(action: back) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color(hex: "#6B7079"))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Mochi's seat, as in the message list: he is drawn over this
            // view, not inside it.
            if !state.hideCharacters {
                Color.clear.frame(width: 26, height: 1)
            }

            Circle().fill(accent).frame(width: 7, height: 7)
            Text("New message")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color(hex: "#F5F6F8"))
                .lineLimit(1)
            Text(verbatim: composer.source.displayName)
                .font(.system(size: 12))
                .foregroundColor(Color(hex: "#8E939C"))
                .lineLimit(1)
            Spacer(minLength: 6)
            if composer.isLoading {
                ProgressView().controlSize(.small).scaleEffect(0.7)
            }
        }
    }

    // MARK: Who

    private var picking: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color(hex: "#8E939C"))
                TextField("Search by name…", text: $composer.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($focus, equals: .search)
                    .onSubmit { if let first = composer.people.first(where: \.canWrite) { choose(first) } }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.white.opacity(focus == .search ? 0.12 : 0.07))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .simultaneousGesture(TapGesture().onEnded {
                NotificationCenter.default.post(name: .islandWantsKeyboard, object: nil)
                focus = .search
            })

            if composer.people.isEmpty {
                Text(loc: emptyLine)
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: composer.listProblem == nil ? "#8E939C" : "#FF8D97"))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2).padding(.leading, 2)
                Spacer(minLength: 0)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(composer.people) { person in
                            ComposePersonRow(person: person, avatar: composer.avatar(for: person),
                                             accent: accent) { choose(person) }
                        }
                    }
                }
            }
        }
    }

    /// Somebody picked from the list. Mattermost and Ato are written to on
    /// the direct card, the incoming message's shape; WhatsApp stays here.
    private func choose(_ person: ComposeRecipient) {
        composer.pick(person)
        guard person.canWrite else { return }
        if ComposeRules.writesOnCard(person.source) { state.view = .direct }
        // Picked here as on the ring: the card stays until it has been written
        // on, or come to and left. The direct card is shorter than the list, so
        // without this it opened with the pointer below it and folded.
        NotificationCenter.default.post(name: .islandAwaitsPointer, object: nil)
    }

    /// Why the list is empty, in a catalogue key or the client's own words.
    private var emptyLine: String {
        if let problem = composer.listProblem { return problem }
        if let problem = composer.source.connectionProblem { return problem }
        if composer.isLoading { return "Searching…" }
        if composer.query.trimmingCharacters(in: .whitespaces).isEmpty {
            return "Nobody recent yet. Search by name."
        }
        return "No one found."
    }

    // MARK: What

    private func writing(to person: ComposeRecipient) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Text("To")
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#8E939C"))
                ComposeAvatar(person: person, image: composer.avatar(for: person), accent: accent, size: 22)
                Text(verbatim: person.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Color(hex: "#F5F6F8"))
                    .lineLimit(1)
                if !person.detail.isEmpty {
                    Text(verbatim: person.detail)
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#6B7079"))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
            .modifier(SendGlowInk())

            if let problem = composer.sendProblem {
                // What went wrong, where the eye already is. The sentence
                // that was typed stays in the field.
                Text(verbatim: problem)
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "#FF8D97"))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(SendGlowReason(key: person.id))
            }

            Spacer(minLength: 0)

            if ReplyAttachmentsRow.isNeeded(state) {
                ReplyAttachmentsRow(state: state)
            }

            HStack(alignment: .bottom, spacing: 8) {
                if composer.source.supportsAttachments {
                    AttachButton(state: state).padding(.bottom, 3)
                }
                TextField(composer.isSending ? "Sending…" : "Message \(person.name)…", text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .lineLimit(1...5)
                    .focused($focus, equals: .message)
                    .disabled(composer.isSending || glow.isClosing(person.id))
                    .onSubmit(send)
                    .modifier(SendGlowField(key: person.id))
                SendArrowButton(key: person.id, sending: composer.isSending, canSend: canSend, action: send)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color.white.opacity(focus == .message ? 0.12 : 0.07))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color(hex: "#22C55E"), lineWidth: state.replyDragOver ? 1.5 : 0)
            )
            .simultaneousGesture(TapGesture().onEnded {
                NotificationCenter.default.post(name: .islandWantsKeyboard, object: nil)
                focus = .message
            })
        }
    }

    // MARK: Behaviour

    private var canSend: Bool {
        !text.trimmed.isEmpty || !state.replyAttachments.isEmpty
    }

    /// The card is here because it was asked for, so it takes the keyboard —
    /// the panel first, then the field, on the next turn of the run loop so
    /// the field exists to be focused.
    private func takeKeyboard() {
        NotificationCenter.default.post(name: .islandWantsKeyboard, object: nil)
        let field: Field = composer.recipient == nil ? .search : .message
        DispatchQueue.main.async { focus = field }
    }

    private func send() {
        let body = text.trimmed
        let attachments = state.replyAttachments
        guard !body.isEmpty || !attachments.isEmpty, !composer.isSending,
              let person = composer.recipient, !glow.isClosing(person.id) else { return }
        glow.begin(person.id, closes: true)
        Task { @MainActor in
            guard await composer.send(text: body, attachments: attachments.map(\.url)) else {
                glow.failed(person.id, to: person.name)
                // Back in the field, so Return tries again.
                if isOpen { DispatchQueue.main.async { focus = .message } }
                return
            }
            glow.sent(person.id, to: person.name, closes: true)
            SoundEngine.shared.play("finish")
            // The words stay on the card until it has gone, with the card.
            guard await glow.held(person.id), state.view == .compose else { return }
            leaving = person
            ReplyAttachmentStore.clear(state: state)
            leave()
            glow.release()
            NotificationCenter.default.post(name: .islandCollapse, object: nil)
        }
    }

    /// One step back: the list, when there was one, otherwise out to the
    /// service's own queue.
    private func back() {
        if composer.back() { return }
        leave()
        openPill(composer.source.pillID)
        forgetPillClick()
    }

    private func leave() {
        focus = nil
        state.isReplying = false
        state.isPinned = false
        state.composeHasDraft = false
    }

    /// Words hold the card, whoever has the cursor: what is typed in the search
    /// while somebody is being looked for, then what is written to them.
    private func draftChanged() {
        guard isOpen else { return }
        state.noteDraft(composer.recipient == nil ? composer.query : text)
    }

    /// The card went away, by its X, Escape, the timer or another view.
    private func closed() {
        leave()
        // Folding on a message that went: its words shrink with the card, and
        // the card is gone by the time it could be opened on them again.
        if leaving == nil { text = "" }
        composer.cancel()
        ReplyAttachmentStore.clear(state: state)
    }
}

/// One person in the list: their face, their name, their handle.
struct ComposePersonRow: View {
    let person: ComposeRecipient
    let avatar: NSImage?
    let accent: Color
    let onTap: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 7) {
            ComposeAvatar(person: person, image: avatar, accent: accent, size: 20)
            Text(verbatim: person.name)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Color(hex: "#C5C8CD"))
                .lineLimit(1).truncationMode(.tail)
                .layoutPriority(1)
            if !person.detail.isEmpty {
                Text(verbatim: person.detail)
                    .font(.system(size: 10))
                    .foregroundColor(Color(hex: "#6B7079"))
                    .lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if !person.canWrite {
                // Found, but not somebody a message can be written to from
                // here: the row opens the service's own page instead.
                HStack(spacing: 3) {
                    Text(verbatim: L("Open in %@").replacingOccurrences(of: "%@", with: person.source.displayName))
                    Image(systemName: "arrow.up.right")
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(Color(hex: hovering ? "#C5C8CD" : "#8E939C"))
                .fixedSize()
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(person.canWrite ? 1 : 0.78)
        .background(accent.opacity(hovering ? 0.16 : 0.08))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onHover { hovering = $0 }
    }
}

/// A person's picture, or their initials on their service's colour.
struct ComposeAvatar: View {
    let person: ComposeRecipient
    let image: NSImage?
    let accent: Color
    let size: CGFloat

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                Circle().fill(accent.opacity(0.85))
                Text(verbatim: ComposeRules.initials(person.name))
                    .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

// MARK: - Writing to one person, on the incoming card's shape

/// Writing to one person, on the shape of the card a message arrives on.
///
/// Where somebody on the ring's Mattermost or Ato fan leads, and the list's
/// pick for those two (`ComposeRules.writesOnCard`). The rows are
/// `MessageView`'s, and the same views: who at the top, whose name opens the
/// conversation (`MessageOriginButton`), the body, the bar with its paper plane
/// and emoji (`MessageBar`), Mochi in the gutter — so a message going out reads
/// as the same card as one coming in, for every service that has it. The
/// difference is the body: here it is
/// the words being written, in an editor that grows the card a line at a time
/// the way a long message does (`AppState.draftOverflow`), up to the same cap,
/// and scrolls past it with a bar that stays on screen.
///
/// No back chevron and no Copy, which the incoming card does not have either:
/// Escape or the header's X closes it, and the draft goes with it.
struct DirectMessageView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var composer = MessageComposer.shared
    @ObservedObject private var glow = SendGlow.shared

    @State private var text = ""
    /// Whether the editor has the cursor.
    @State private var focused = false
    /// The emoji's search, when that has it instead.
    @FocusState private var field: ReplyFocus?
    @State private var pen = DraftPen()
    /// Counts up each time the cursor should go into the editor.
    @State private var focusToken = 0
    /// Who the draft was started for, so somebody else picked on the ring
    /// while the card is up gets a clean one.
    @State private var draftFor: String?
    /// Who a message just went to: the card folds with them still on it.
    @State private var leaving: ComposeRecipient?

    /// The island builds every view at once: this one is only "open" while it
    /// is the view on screen.
    private var isOpen: Bool { state.mode == .expanded && state.view == .direct }

    /// The person, when this card is the one writing to them. Built only
    /// while it is the view, so a second microphone and a second editor are
    /// not listening behind whatever else is on screen.
    private var person: ComposeRecipient? {
        guard state.view == .direct, let person = composer.recipient ?? leaving,
              ComposeRules.writesOnCard(person.source) else { return nil }
        return person
    }

    var body: some View {
        ZStack {
            CardBackground(wash: .indigo)

            if let person {
                VStack(alignment: .leading, spacing: 6) {
                    whoRow(person).modifier(SendGlowInk())
                    editor(person)
                    // Only present once something is staged, as on the card a
                    // reply is written on.
                    if ReplyAttachmentsRow.isNeeded(state) {
                        ReplyAttachmentsRow(state: state)
                    }
                    bar(person)
                }
                .padding(.leading, IslandConst.lead(116, flush: 16, hidden: state.hideCharacters))
                .padding(.trailing, 16)
                .padding(.vertical, IslandView.replyCardMargin(canReply: true))
            }
        }
        .contentShape(Rectangle())   // taps must not fall through to the desktop
        // `initial`, as on the compose card: opened from a closed island, this
        // card comes into the tree already open, and without it `opened()` —
        // the hold, the keyboard — never ran, so the 0.12 s leave folded the
        // card the moment the pointer crossed it. Closing only what was open.
        .onChange(of: isOpen, initial: true) { was, open in
            if open { opened() } else if was { closed() }
        }
        // Somebody else picked on the ring while the card is already up.
        .onChange(of: composer.opened) { _, _ in
            if isOpen { opened() }
        }
        .onChange(of: text) { _, words in
            if isOpen { state.noteDraft(words, choosing: state.replyEmojisOpen) }
            if let id = composer.recipient?.id { glow.typed(id, words) }
        }
        .onChange(of: field) { _, _ in noteCursor() }
    }

    // MARK: Rows

    private func whoRow(_ person: ComposeRecipient) -> some View {
        HStack(spacing: 7) {
            MessageOriginButton(person: person) { openConversation(person) }
            Spacer(minLength: 6)
            // Where the incoming card says when: here, who they are on the
            // service — or, after a send that did not go, why. What was typed
            // stays in the editor either way.
            if let problem = composer.sendProblem {
                Text(verbatim: problem)
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#FF8D97"))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(problem)
                    .modifier(SendGlowReason(key: person.id))
            } else if !person.detail.isEmpty {
                Text(verbatim: person.detail)
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#6B7079"))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    /// The body's place, holding what is being written. Exactly as tall as
    /// the card was grown for it: two lines, plus whatever `messageHeight`
    /// granted the overflow before its cap — past which the editor scrolls.
    private func editor(_ person: ComposeRecipient) -> some View {
        DraftEditor(text: $text,
                    pen: pen,
                    isEditable: !composer.isSending && !glow.isClosing(person.id),
                    isActive: isOpen,
                    focusToken: focusToken,
                    onSubmit: send,
                    onEscape: escape,
                    onFocus: focusChanged,
                    onHeight: heightChanged)
            .frame(height: MessageBodyMetrics.twoLines + grown)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Message \(person.name)…")
                        .font(.system(size: 12))
                        .foregroundColor(Color.white.opacity(0.28))
                        .lineLimit(1)
                        .allowsHitTesting(false)
                }
            }
            // The height left over goes under the words, as it does on the
            // card a message arrives on, so the bar is in the same place.
            .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    /// The bar every card has. The field moved up into the body, so in its
    /// place the bar says how the body is sent, in the field's own size.
    private func bar(_ person: ComposeRecipient) -> some View {
        MessageBar(state: state, key: person.id, sending: composer.isSending, canSend: canSend,
                   // Nothing for a source that cannot carry a file: a button
                   // that always fails is worse than no button.
                   canAttach: person.source.supportsAttachments, hasEmojis: true,
                   open: isOpen && state.replyEmojisOpen, lit: focused, focused: $field,
                   send: send, write: takeKeyboard, insert: insert, toggle: toggleEmojis) {
            Text(verbatim: composer.isSending ? L("Sending…") : L("Return sends · Shift-Return adds a line"))
                .font(.system(size: 13))
                .foregroundColor(Color(hex: "#7B808A"))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Behaviour

    /// How far the card was grown past its two lines for the draft.
    private var grown: CGFloat {
        IslandView.writingRoom(draft: state.draftOverflow, emojisOpen: state.replyEmojisOpen,
                               attachmentCount: state.replyAttachments.count, notice: state.replyNotice != nil)
    }

    private var canSend: Bool {
        !text.trimmed.isEmpty || !state.replyAttachments.isEmpty
    }

    /// The card is here because somebody was picked, so it takes the keyboard.
    ///
    /// What keeps it up is not here. Opened, it waits for the pointer to come
    /// to it and go (`IslandWindowController.openByRequest`); written on, it is
    /// held by its words (`AppState.noteDraft`). The cursor used to do both, and
    /// the card folded whenever another field took it, and never otherwise.
    private func opened() {
        leaving = nil
        let id = composer.recipient?.id
        var words = text
        if draftFor != id {
            draftFor = id
            words = ""
            state.draftOverflow = 0
            state.replyEmojisOpen = false
            // Files and half a sentence meant for the last person must not
            // ride along to this one.
            VoiceRecorder.shared.cancel()
            ReplyAttachmentStore.clear(state: state)
        }
        if let seeded = composer.takeDraft() { words = seeded }
        text = words
        EmojiLibrary.shared.load()
        takeKeyboard()
        // Said now rather than when the cursor lands, a few turns from here: a
        // message arriving in between must not take the card.
        state.isReplying = true
        state.noteDraft(words, choosing: state.replyEmojisOpen)
    }

    /// The panel first, then the editor: `islandWantsKeyboard` is delivered
    /// synchronously, and the editor puts the cursor in on the next turn.
    private func takeKeyboard() {
        NotificationCenter.default.post(name: .islandWantsKeyboard, object: nil)
        focusToken += 1
    }

    private func focusChanged(_ isFocused: Bool) {
        focused = isFocused
        noteCursor()
    }

    /// Who has the cursor, for whatever asks before interrupting. It does not
    /// hold the card: `noteDraft` does. Looking for an emoji is still writing.
    private func noteCursor() {
        guard isOpen else { return }
        state.isReplying = focused || field != nil
    }

    // MARK: Emoji

    /// The search takes the cursor when the list opens, and the words get it
    /// back, where it was, when it closes.
    private func toggleEmojis() {
        let opening = !state.replyEmojisOpen
        withAnimation(IslandMotion.open) { state.replyEmojisOpen = opening }
        state.noteDraft(text, choosing: opening)
        if opening {
            NotificationCenter.default.post(name: .islandWantsKeyboard, object: nil)
            // The field is only in the card from the next pass on.
            DispatchQueue.main.async { field = .search }
        } else {
            takeKeyboard()
        }
    }

    /// Puts one in the words where the cursor is, or was.
    private func insert(_ emoji: String) {
        guard !composer.isSending else { return }
        pen.insert(emoji)
        // Picked from a search, the next one may be too.
        if field != .search { takeKeyboard() }
    }

    private func heightChanged(_ height: CGFloat) {
        guard isOpen else { return }
        let overflow = max(0, height - MessageBodyMetrics.twoLines)
        if state.draftOverflow != overflow { state.draftOverflow = overflow }
    }

    private func send() {
        let body = text.trimmed
        let attachments = state.replyAttachments
        guard !body.isEmpty || !attachments.isEmpty, !composer.isSending,
              let person = composer.recipient, !glow.isClosing(person.id) else { return }
        withAnimation(IslandMotion.open) { state.replyEmojisOpen = false }
        state.noteDraft(text)
        glow.begin(person.id, closes: true)
        Task { @MainActor in
            guard await composer.send(text: body, attachments: attachments.map(\.url)) else {
                glow.failed(person.id, to: person.name)
                // Back in the field, so Return tries again.
                if isOpen { takeKeyboard() }
                return
            }
            glow.sent(person.id, to: person.name, closes: true)
            Recap.shared.answered(person.source.pillID)
            SoundEngine.shared.play("finish")
            // The words stay on the card until it has gone, with the card.
            guard await glow.held(person.id), state.view == .direct else { return }
            leaving = person
            ReplyAttachmentStore.clear(state: state)
            leave()
            glow.release()
            NotificationCenter.default.post(name: .islandCollapse, object: nil)
        }
    }

    /// Their conversation, in the app it is in — and the card goes, as the
    /// incoming one does once its message is taken where it is answered.
    private func openConversation(_ person: ComposeRecipient) {
        guard let url = person.externalURL else { return }
        MessageConversation.open(url, in: person.source)
        leave()
        NotificationCenter.default.post(name: .islandCollapse, object: nil)
    }

    /// Escape in the editor is the header's X: the card goes, now. One thing at
    /// a time, though: the emoji first, then the card.
    private func escape() {
        guard !state.replyEmojisOpen else { return toggleEmojis() }
        leave()
        NotificationCenter.default.post(name: .islandDismiss, object: nil)
    }

    private func leave() {
        focused = false
        field = nil
        state.isReplying = false
        state.isPinned = false
        state.composeHasDraft = false
    }

    /// The card went away, by its X, Escape, the timer or another view.
    /// Nothing keeps recording, playing or growing for a card nobody sees.
    private func closed() {
        leave()
        draftFor = nil
        state.replyEmojisOpen = false
        if leaving == nil {
            text = ""
            state.draftOverflow = 0
        } else {
            // Folding on a message that went: its words shrink with the card,
            // at the height they had, and are let go of once it has folded.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(IslandMotion.tabMorphDuration))
                if !state.isComposing { state.draftOverflow = 0 }
            }
        }
        composer.cancel()
        VoiceRecorder.shared.cancel()
        AttachmentPlayer.shared.stop()
        ReplyAttachmentStore.clear(state: state)
    }
}

/// The words being written on the direct card.
///
/// AppKit underneath, because the card needs three things a SwiftUI field does
/// not hand over: the height of what was typed as TextKit lays it out (the
/// island grows by it), Return to send with Shift-Return for a new line — as
/// in Mattermost — and a scroll bar that stays on screen once the words are
/// past the island's cap, where the system's hides while the pointer is still.
struct DraftEditor: NSViewRepresentable {
    @Binding var text: String
    /// What puts an emoji in it, from outside.
    let pen: DraftPen
    var isEditable: Bool
    /// Whether the card is the one on screen: a hidden card lets go of the keyboard.
    var isActive: Bool
    /// Counts up each time the cursor should be put in the editor.
    var focusToken: Int
    var onSubmit: () -> Void
    var onEscape: () -> Void
    var onFocus: (Bool) -> Void
    /// The laid-out height, in whole lines, each time it changes.
    var onHeight: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1, built by hand: the height comes from its layout manager,
        // and asking a TextKit 2 view for one would switch it over anyway.
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        // No padding and no inset, so a line here sits where `MessageBody`'s
        // does and wraps at the width it would.
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)

        let textView = DraftTextView(frame: .zero, textContainer: container)
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.font = MessageBodyMetrics.font
        textView.textColor = .labelColor
        textView.insertionPointColor = .white
        textView.typingAttributes = [.font: MessageBodyMetrics.font, .foregroundColor: NSColor.labelColor]
        // What is typed is what is sent: no curly quotes or long dashes the
        // person did not write.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.string = text
        textView.postsFrameChangedNotifications = true
        let coordinator = context.coordinator
        textView.onFocus = { [weak coordinator] isFocused in coordinator?.focusChanged(isFocused) }
        coordinator.textView = textView
        pen.textView = textView

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = true
        // Always there, so the text never re-wraps when the words reach the
        // cap; it only draws once there is something to scroll.
        scroll.autohidesScrollers = false
        scroll.verticalScroller = DraftScroller()
        scroll.documentView = textView
        // The card is dark whatever the system is: the label colour and the
        // cursor follow it.
        scroll.appearance = NSAppearance(named: .darkAqua)

        // A new width re-wraps what is there, and a new height — the card
        // growing — changes what the bar has to show. Measured on the next
        // turn: both frames change inside SwiftUI's own layout pass.
        scroll.postsFrameChangedNotifications = true
        coordinator.frameObservers = [textView, scroll].map { view in
            NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: view, queue: .main
            ) { [weak coordinator] _ in
                MainActor.assumeIsolated { coordinator?.scheduleMeasure() }
            }
        }
        // Scrolling moves the knob, which is drawn from where the words are.
        scroll.contentView.postsBoundsChangedNotifications = true
        coordinator.frameObservers.append(NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
        ) { [weak scroll] _ in
            MainActor.assumeIsolated { scroll?.verticalScroller?.needsDisplay = true }
        })
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let textView = scroll.documentView as? DraftTextView else { return }
        // Cleared after a send, or handed a draft: only when it really differs,
        // and never in the middle of an accent being composed.
        if textView.string != text, !textView.hasMarkedText() {
            textView.string = text
            coordinator.scheduleMeasure()
        }
        if textView.isEditable != isEditable { textView.isEditable = isEditable }
        if focusToken != coordinator.focusToken {
            coordinator.focusToken = focusToken
            DispatchQueue.main.async { [weak textView] in
                guard let textView, let window = textView.window else { return }
                window.makeFirstResponder(textView)
                textView.scrollRangeToVisible(textView.selectedRange())
            }
        }
        if !isActive, let window = textView.window, window.firstResponder === textView {
            DispatchQueue.main.async { [weak textView] in
                guard let textView, let window = textView.window,
                      window.firstResponder === textView else { return }
                window.makeFirstResponder(nil)
            }
        }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.frameObservers.forEach(NotificationCenter.default.removeObserver)
        coordinator.frameObservers = []
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: DraftEditor
        weak var textView: DraftTextView?
        var focusToken = 0
        var frameObservers: [NSObjectProtocol] = []
        private var lastHeight: CGFloat = -1
        private var measureQueued = false

        init(_ parent: DraftEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            parent.text = textView.string
            scheduleMeasure()
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // Return while an accent is being composed belongs to the input method.
            guard !textView.hasMarkedText() else { return false }
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                let flags = NSApp.currentEvent?.modifierFlags ?? []
                if flags.contains(.shift) || flags.contains(.option) {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                } else {
                    parent.onSubmit()
                }
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onEscape()
                return true
            default:
                return false
            }
        }

        /// Told on the next turn: focus moves inside SwiftUI updates too.
        func focusChanged(_ isFocused: Bool) {
            DispatchQueue.main.async { [weak self] in self?.parent.onFocus(isFocused) }
        }

        /// One measurement per turn of the run loop, however many keystrokes
        /// and frame changes asked for it.
        func scheduleMeasure() {
            guard !measureQueued else { return }
            measureQueued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.measureQueued = false
                self.measure()
            }
        }

        private func measure() {
            guard let textView, textView.bounds.width > 0,
                  let layout = textView.layoutManager, let container = textView.textContainer else { return }
            layout.ensureLayout(for: container)
            // AppKit leaves the bar as it was when SwiftUI resizes the scroll
            // view, so a card that grew to fit kept the knob it had while the
            // words did not fit yet. Told again on every measurement.
            if let scroll = textView.enclosingScrollView {
                scroll.reflectScrolledClipView(scroll.contentView)
                scroll.verticalScroller?.needsDisplay = true
            }
            let used = layout.usedRect(for: container).height
            let line = MessageBodyMetrics.lineHeight
            // Whole lines, as `MessageBodyMetrics.height` counts them; the
            // hair taken off keeps 30.0001 from reading as three.
            let lines = max(1, ((used - 0.5) / line).rounded(.up))
            let height = lines * line
            guard height != lastHeight else { return }
            lastHeight = height
            parent.onHeight(height)
        }
    }
}

/// Writes into the direct card's editor what was not typed: an emoji off the
/// tray. It keeps its own selection, so one goes in where the cursor is even
/// while the search has it.
@MainActor
final class DraftPen {
    weak var textView: DraftTextView?

    /// The way a keystroke arrives: it takes the place of a selection, and ⌘Z
    /// takes it back.
    func insert(_ characters: String) {
        guard let textView, textView.isEditable else { return }
        textView.insertText(characters, replacementRange: textView.selectedRange())
        textView.scrollRangeToVisible(textView.selectedRange())
    }
}

/// The direct card's text view: says when it gains and loses the cursor, and
/// asks for the keyboard before a click lands — the island's panel is not key
/// until something in it is asked for.
final class DraftTextView: NSTextView {
    var onFocus: (@MainActor (Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus?(true) }
        return took
    }

    override func resignFirstResponder() -> Bool {
        let gave = super.resignFirstResponder()
        if gave { onFocus?(false) }
        return gave
    }

    override func mouseDown(with event: NSEvent) {
        NotificationCenter.default.post(name: .islandWantsKeyboard, object: nil)
        super.mouseDown(with: event)
    }
}

/// A slim scroll bar that stays drawn: a knob and no track, only while there
/// is something to scroll. Drawing its own parts is what makes AppKit treat it
/// as a legacy scroller — always on screen, its width kept from the start —
/// instead of an overlay one that fades out while the pointer is still.
///
/// The knob is worked out from the scroll view itself rather than from
/// `knobProportion` and `rect(for:)`: those are AppKit's idea of a full-width
/// legacy scroller (the knob came back 11 pt wide at x −6, off this one's 8
/// pt), and they lag a frame behind SwiftUI resizing the scroll view.
final class DraftScroller: NSScroller {
    static let width: CGFloat = 8

    override class var isCompatibleWithOverlayScrollers: Bool { false }

    override class func scrollerWidth(for controlSize: NSControl.ControlSize,
                                      scrollerStyle: NSScroller.Style) -> CGFloat {
        width
    }

    /// Where the knob is, or nil when everything written is in view.
    var knob: NSRect? {
        // The scroller is the scroll view's own subview, not inside its clip
        // view, so `enclosingScrollView` does not find it.
        guard let scroll = superview as? NSScrollView, let document = scroll.documentView else { return nil }
        let visible = scroll.contentView.bounds.height
        let total = document.frame.height
        guard total > visible + 0.5, bounds.height > 0 else { return nil }
        let track = bounds.insetBy(dx: 2, dy: 2)
        let height = max(18, track.height * visible / total)
        let progress = min(1, max(0, scroll.contentView.bounds.minY / (total - visible)))
        let top = track.minY + (track.height - height) * progress
        let y = isFlipped ? top : track.maxY - (top - track.minY) - height
        return NSRect(x: track.minX, y: y, width: track.width, height: height)
    }

    /// The same knob for dragging as for drawing, so it moves under the hand.
    override func rect(for part: NSScroller.Part) -> NSRect {
        switch part {
        case .knob:     return knob ?? .zero
        case .knobSlot: return bounds.insetBy(dx: 2, dy: 2)
        default:        return super.rect(for: part)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let knob else { return }
        NSColor.white.withAlphaComponent(0.3).setFill()
        NSBezierPath(roundedRect: knob, xRadius: knob.width / 2, yRadius: knob.width / 2).fill()
    }
}
