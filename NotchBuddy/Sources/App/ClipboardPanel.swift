import AppKit
import SwiftUI

/// The Clipboard Manager, in a window of its own.
///
/// Not a tab in the island: a list you search and scroll wants more room than
/// the island's 640 × 240, and it wants the keyboard, which the island's panel
/// refuses by design so it never steals focus from what you are typing in.
///
/// Borderless and rounded, like the reference. It can become key — the search
/// field is the whole point — but the app stays an accessory, so opening it
/// does not pull you out of whatever is in front.
@MainActor
final class ClipboardPanelController {
    static let shared = ClipboardPanelController()

    private var panel: NSPanel?
    /// Dragged by its header somewhere of the owner's choosing: it opens
    /// there again, on whichever display that is, rather than under the island.
    private var keepsItsPlace = false
    private var escapeMonitor: Any?
    private var outsideMonitor: Any?

    private init() {}

    var isOpen: Bool { panel?.isVisible == true }

    func toggle() { isOpen ? close() : open() }

    /// Opens it on `tab`, or brings it forward there when it is open.
    func open(on tab: ClipboardPanelView.Tab) {
        ClipboardPanelPlace.shared.tab = tab
        open()
    }

    func open() {
        // Watching starts when the manager is first opened: having asked to see
        // the clipboard is the clearest statement that you want it kept.
        ClipboardStore.shared.start()

        if let panel {
            place(panel)
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let panel = ClipboardKeyPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 460),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false

        let host = NSHostingView(rootView: Localizing { ClipboardPanelView() })
        host.frame = NSRect(origin: .zero, size: panel.contentRect(forFrameRect: panel.frame).size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host

        self.panel = panel
        place(panel)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        watchForDismissal()
    }

    func close() {
        panel?.orderOut(nil)
        stopWatching()
    }

    /// The header was dragged: from now on it opens where it was left.
    func wasMoved() { keepsItsPlace = true }

    /// Under the island, on the display it is on, so it opens where you were
    /// already looking — until it is dragged somewhere else, where it stays
    /// while that place is still on a display.
    private func place(_ panel: NSPanel) {
        if keepsItsPlace, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(panel.frame) }) {
            return
        }
        keepsItsPlace = false
        guard let screen = IslandDisplays.activeScreen() ?? NSScreen.main else { return }
        let f = screen.frame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(
            x: f.midX - size.width / 2,
            // Clear of the room the island reserves, with a little air.
            y: f.maxY - IslandConst.topReservation - 10 - size.height
        ))
    }

    // MARK: – Dismissal

    private func watchForDismissal() {
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // 53 is Escape. Returning nil swallows it so nothing else reacts.
            guard event.keyCode == 53, self?.isOpen == true else { return event }
            self?.close()
            return nil
        }
        // Clicking anywhere else puts it away, the way a popover behaves.
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    private func stopWatching() {
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) }
        escapeMonitor = nil
        outsideMonitor = nil
    }
}

// MARK: - Typing into it

/// A borderless panel never takes the keyboard unless it says it can, so the
/// Memory's composer and the search field took no typing and no ⌘V. And
/// Notchy has no menu bar of its own to carry ⌘V, ⌘C, ⌘X, ⌘A and ⌘Z to a
/// text field, so the panel hands them to the field itself.
private final class ClipboardKeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == .command || mods == [.command, .shift] {
            let action: Selector? = switch event.charactersIgnoringModifiers?.lowercased() {
            case "v": #selector(NSText.paste(_:))
            case "c": #selector(NSText.copy(_:))
            case "x": #selector(NSText.cut(_:))
            case "a": #selector(NSText.selectAll(_:))
            case "z": mods.contains(.shift) ? Selector(("redo:")) : Selector(("undo:"))
            default: nil
            }
            if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

// MARK: - Moving it

/// Behind the header: a press there drags the panel. A borderless panel has
/// no title bar, and `isMovableByWindowBackground` does nothing here — the
/// SwiftUI view on top takes every press for itself.
private struct ClipboardPanelDragArea: NSViewRepresentable {
    final class Handle: NSView {
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            let before = window.frame.origin
            window.performDrag(with: event)
            if window.frame.origin != before { ClipboardPanelController.shared.wasMoved() }
        }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ nsView: Handle, context: Context) {}
}

// MARK: - The view

/// Which tab the manager shows: kept outside the view so the ring can open it
/// on the Memory.
@MainActor
final class ClipboardPanelPlace: ObservableObject {
    static let shared = ClipboardPanelPlace()
    @Published var tab = ClipboardPanelView.Tab.memory
}

struct ClipboardPanelView: View {
    @ObservedObject private var store = ClipboardStore.shared
    @ObservedObject private var place = ClipboardPanelPlace.shared

    /// Memory first: what you chose to keep comes before what merely passed
    /// through.
    enum Tab { case memory, history, favourites }

    @State private var query = ""
    private var tab: Tab {
        get { place.tab }
        nonmutating set { place.tab = newValue }
    }
    /// The row that was just put back on the clipboard, so it can say so.
    @State private var justCopied: UUID?
    /// The Memory tab's composer: open, and which phrase it edits (nil: a new one).
    @State private var composing = false
    @State private var editing: UUID?
    @State private var draft = ""

    private var showingFavourites: Bool { tab == .favourites }

    private var shown: [ClipEntry] {
        (showingFavourites ? store.favourites : store.entries).filter { $0.matches(query) }
    }

    private var phrases: [MemoryPhrase] { store.memory.filter { $0.matches(query) } }

    var body: some View {
        VStack(spacing: 0) {
            header
            tabs
            search
            Divider().overlay(Color.white.opacity(0.08))
            list
        }
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color(hex: "#1C1C1E"))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    // MARK: – Header

    private var header: some View {
        HStack(spacing: 8) {
            Button(action: { ClipboardPanelController.shared.close() }) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundColor(Color(hex: "#FF5F57"))
            }
            .buttonStyle(.plain)

            Image(systemName: "doc.on.clipboard.fill")
                .font(.system(size: 13))
                .foregroundColor(Color(hex: "#E8E9EC"))

            Text("Clipboard Manager")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Color(hex: "#F5F6F8"))

            Spacer(minLength: 0)

            // Forgets what was copied; the Memory is emptied phrase by phrase.
            if tab != .memory {
            Button(action: { store.clear() }) {
                Image(systemName: "trash.fill")
                    .font(.system(size: 13))
                    .foregroundColor(Color(hex: "#FF453A"))
            }
            .buttonStyle(.plain)
            .help("Forget everything")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 10)
        // The header is the panel's title bar: pressed anywhere but its
        // buttons, it moves the panel, onto another display too.
        .background(ClipboardPanelDragArea())
    }

    private var tabs: some View {
        HStack(spacing: 10) {
            tab("Memory", system: "text.quote", count: nil, on: tab == .memory) {
                tab = .memory
            }
            tab("History", system: "clock", count: store.entries.count, on: tab == .history) {
                tab = .history
            }
            tab("Favorites", system: "heart.fill", count: nil, on: tab == .favourites) {
                tab = .favourites
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    private func tab(_ title: LocalizedStringKey, system: String, count: Int?,
                     on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: system).font(.system(size: 11))
                Text(title).font(.system(size: 13, weight: .medium))
                    .lineLimit(1).fixedSize()
                if let count, count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.black.opacity(on ? 0.25 : 0.0))
                        .clipShape(Capsule())
                }
            }
            .foregroundColor(on ? .white : Color(hex: "#9398A1"))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(on ? Color(hex: "#0A84FF") : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
    }

    private var search: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundColor(Color(hex: "#8E939C"))
            TextField(tab == .memory ? "Search memory…" : "Search clipboard…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(Color(hex: "#F5F6F8"))
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    // MARK: – List

    @ViewBuilder private var list: some View {
        if tab == .memory {
            memoryList
        } else if !store.watching {
            message("Notchy is not watching the clipboard yet.")
        } else if shown.isEmpty {
            message(query.isEmpty
                    ? (showingFavourites ? "Nothing kept yet." : "Copy something and it shows up here.")
                    : "Nothing matches.")
        } else {
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: 0) {
                    ForEach(shown) { entry in
                        ClipPanelRow(entry: entry, justCopied: $justCopied)
                    }
                }
            }
        }
    }

    // MARK: – Memory

    private var memoryList: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 0) {
                if composing {
                    composer
                } else {
                    newPhraseButton
                }
                LazyVStack(spacing: 0) {
                    ForEach(phrases) { phrase in
                        MemoryPhraseRow(phrase: phrase, justCopied: $justCopied) {
                            editing = phrase.id
                            draft = phrase.text
                            composing = true
                        }
                    }
                }
                if !query.isEmpty && phrases.isEmpty {
                    note("Nothing matches.")
                } else if store.memory.isEmpty && !composing {
                    note("Write down a phrase to keep it here, then copy it whenever you need it.")
                } else if !store.memory.isEmpty {
                    note("Click a phrase to copy it and paste it wherever you want. Phrases are kept on this computer.")
                }
            }
        }
    }

    private var newPhraseButton: some View {
        Button(action: {
            editing = nil
            draft = ""
            composing = true
        }) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color(hex: "#0A84FF").opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Color(hex: "#4DA3FF"))
                }
                .frame(width: 26, height: 26)
                Text("New phrase")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color(hex: "#4DA3FF"))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Write the phrase you want to keep")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Color(hex: "#A4A9B2"))
            TextEditor(text: $draft)
                .font(.system(size: 13))
                .foregroundColor(Color(hex: "#F5F6F8"))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 84, maxHeight: 160)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button(action: closeComposer) {
                    Text("Cancel")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(hex: "#C9CDD4"))
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Color.white.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                Button(action: saveDraft) {
                    Text("Save")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Color(hex: "#0A84FF").opacity(ClipboardMemory.cleaned(draft) == nil ? 0.45 : 1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(ClipboardMemory.cleaned(draft) == nil)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.06))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(hex: "#0A84FF").opacity(0.55), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func saveDraft() {
        let saved = editing.map { store.editPhrase($0, to: draft) } ?? store.addPhrase(draft)
        if saved { closeComposer() }
    }

    private func closeComposer() {
        composing = false
        editing = nil
        draft = ""
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundColor(Color(hex: "#8E939C"))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundColor(Color(hex: "#6B7079"))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One row. Clicking it puts the entry back on the clipboard and says so.
private struct ClipPanelRow: View {
    let entry: ClipEntry
    @Binding var justCopied: UUID?
    @State private var isHovered = false

    private var copied: Bool { justCopied == entry.id }

    var body: some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color(hex: copied ? "#34D399" : "#F5F6F8"))
                    .lineLimit(1).truncationMode(.tail)
                Text(copied ? "Copied" : entry.subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: copied ? "#34D399" : "#8E939C"))
            }
            Spacer(minLength: 6)
            if isHovered && !copied {
                actions
            } else {
                Text(copied ? "" : ClipEntry.ago(entry.copiedAt))
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#8E939C"))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .background(
            copied ? Color(hex: "#34D399").opacity(0.14)
                   : (isHovered ? Color.white.opacity(0.06) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { copy() }
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.18), value: copied)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button(action: { ClipboardStore.shared.toggleFavourite(entry) }) {
                Image(systemName: entry.favourite ? "heart.fill" : "heart")
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: entry.favourite ? "#FF375F" : "#9398A1"))
            }
            .buttonStyle(.plain)
            Button(action: { copy() }) {
                Image(systemName: "doc.on.doc.fill")
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "#30D158"))
            }
            .buttonStyle(.plain)
            Button(action: { ClipboardStore.shared.remove(entry) }) {
                Image(systemName: "trash.fill")
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "#FF453A"))
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var icon: some View {
        switch entry.kind {
        case .image(let image, _):
            Image(nsImage: image)
                .resizable().aspectRatio(contentMode: .fill)
                .frame(width: 26, height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        case .text:
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color(hex: "#0A84FF"))
                Image(systemName: entry.subtitle == "Link" ? "link" : "text.alignleft")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white)
            }
            .frame(width: 26, height: 26)
        }
    }

    /// Puts it back, then says so on the row itself for a moment — the feedback
    /// belongs where the eye already is, not in a corner of the window.
    private func copy() {
        ClipboardStore.shared.copy(entry)
        justCopied = entry.id
        let id = entry.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
            if justCopied == id { justCopied = nil }
        }
    }
}

/// One kept phrase. Clicking it puts it on the clipboard and says so, like a
/// history row; on hover it can be edited, copied or let go.
private struct MemoryPhraseRow: View {
    let phrase: MemoryPhrase
    @Binding var justCopied: UUID?
    let edit: () -> Void
    @State private var isHovered = false

    private var copied: Bool { justCopied == phrase.id }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color(hex: "#5E5CE6"))
                Image(systemName: "quote.opening")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: phrase.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color(hex: copied ? "#34D399" : "#F5F6F8"))
                    .lineLimit(1).truncationMode(.tail)
                subtitle
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: copied ? "#34D399" : "#8E939C"))
            }
            Spacer(minLength: 6)
            if isHovered && !copied {
                actions
            } else {
                Text(copied ? "" : ClipEntry.ago(phrase.savedAt))
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#8E939C"))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .background(
            copied ? Color(hex: "#34D399").opacity(0.14)
                   : (isHovered ? Color.white.opacity(0.06) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { copy() }
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.18), value: copied)
    }

    @ViewBuilder private var subtitle: some View {
        if copied {
            Text("Copied")
        } else if phrase.lineCount > 1 {
            Text("Phrase · \(phrase.lineCount) lines")
        } else {
            Text("Phrase")
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button(action: edit) {
                Image(systemName: "pencil")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Color(hex: "#9398A1"))
            }
            .buttonStyle(.plain)
            .help("Edit")
            Button(action: { copy() }) {
                Image(systemName: "doc.on.doc.fill")
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "#30D158"))
            }
            .buttonStyle(.plain)
            .help("Copy")
            Button(action: { ClipboardStore.shared.removePhrase(phrase.id) }) {
                Image(systemName: "trash.fill")
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "#FF453A"))
            }
            .buttonStyle(.plain)
            .help("Delete")
        }
    }

    private func copy() {
        ClipboardStore.shared.copyPhrase(phrase)
        justCopied = phrase.id
        let id = phrase.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
            if justCopied == id { justCopied = nil }
        }
    }
}
