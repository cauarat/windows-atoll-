import SwiftUI

/// A new message to somebody: pick who, then write.
///
/// The one card that starts a conversation rather than answering one. It is
/// reached from a service's mascot on the app ring — a recent person there
/// opens it already addressed, "New message…" opens it on the list — and it
/// takes the keyboard when it appears, because being asked for is the only
/// way it ever does.
///
/// The list's geometry (`.messages`): rows run the full width and Mochi rides
/// the header. Built from the reply box's own pieces, so writing here looks
/// like answering there; the reply cards themselves are untouched.
struct MessageComposeView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var composer = MessageComposer.shared

    @State private var text = ""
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
                if let person = composer.recipient {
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
        .onChange(of: isOpen) { _, open in
            if open { takeKeyboard() } else { closed() }
        }
        // Addressed to somebody else, or back to the list, while already up.
        .onChange(of: composer.opened) { _, _ in
            if isOpen { takeKeyboard() }
        }
        // The island closes on its own timer, which knows nothing about a
        // half-written sentence. The cursor being in a field is what holds it.
        .onChange(of: focus) { _, field in
            guard isOpen else { return }
            state.isReplying = field != nil
            state.isPinned = field != nil
        }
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
                    .onSubmit { if let first = composer.people.first(where: \.canWrite) { composer.pick(first) } }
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
                                             accent: accent) { composer.pick(person) }
                        }
                    }
                }
            }
        }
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

            if let problem = composer.sendProblem {
                // What went wrong, where the eye already is. The sentence
                // that was typed stays in the field.
                Text(verbatim: problem)
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "#FF8D97"))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            if !state.replyAttachments.isEmpty {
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
                    .disabled(composer.isSending)
                    .onSubmit(send)
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color(hex: "#0B0C0E"))
                }
                .buttonStyle(SendButtonStyle())
                .disabled(!canSend || composer.isSending)
                .opacity(composer.isSending ? 0.4 : 1)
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
        guard !body.isEmpty || !attachments.isEmpty, !composer.isSending else { return }
        Task { @MainActor in
            guard await composer.send(text: body, attachments: attachments.map(\.url)) else { return }
            text = ""
            ReplyAttachmentStore.clear(state: state)
            SoundEngine.shared.play("finish")
            leave()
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
    }

    /// The card went away, by its X, Escape, the timer or another view.
    private func closed() {
        leave()
        text = ""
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
