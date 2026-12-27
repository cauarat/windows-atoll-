import SwiftUI

/// Which of a reply card's two fields has the cursor. Either one holds the
/// island open: looking for an emoji is still writing the reply.
enum ReplyFocus: Hashable {
    case reply, search
}

/// The emoji under a reply bar.
///
/// Ten of them are always there, one click each. The chevron opens the rest —
/// every emoji there is, by category, with a search — and the card grows for
/// them (`IslandView.emojiTrayOpenHeight`), so nothing is ever drawn over the
/// message being answered.
///
/// It stands on the two axes of the row above it (`EmojiColumns`): the first
/// emoji under the paperclip, the chevron under the button that sends, and the
/// open list's columns in between, on the ten's.
struct EmojiTray: View {
    let open: Bool
    var focused: FocusState<ReplyFocus?>.Binding
    let insert: (String) -> Void
    let toggle: () -> Void

    @ObservedObject private var library = EmojiLibrary.shared
    @State private var query = ""
    /// What the query found, or nil while there is none: everything, by category.
    @State private var hits: [Emoji]?
    @State private var chevronHovered = false

    private enum Size {
        static let row: CGFloat = 36
        static let line: CGFloat = 32
        static let list: CGFloat = 147
        /// The least the list is squeezed to, while the card is still growing
        /// for it.
        static let shortest: CGFloat = 60
        static let inset: CGFloat = 6
    }

    var body: some View {
        VStack(spacing: 0) {
            quickRow
            if open {
                VStack(spacing: 0) {
                    Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)
                    searchField
                    list
                }
                .transition(.opacity)
            }
        }
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .onChange(of: query) { _, words in
            hits = words.trimmed.isEmpty ? nil : library.catalog?.find(words) ?? []
        }
        .onChange(of: open) { _, isOpen in
            if !isOpen { query = "" }
        }
    }

    // MARK: The ten

    private var quickRow: some View {
        EmojiColumns {
            ForEach(EmojiCatalog.quick, id: \.self) { character in
                EmojiCell(character: character, name: library.catalog?.name(of: character),
                          height: Size.row, insert: insert)
            }
            Button(action: toggle) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(Color(hex: "#D5D7DC"))
                    .rotationEffect(.degrees(open ? 180 : 0))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.white.opacity(chevronHovered ? 0.22 : 0.12)))
                    .frame(width: Size.row, height: Size.row)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { chevronHovered = $0 }
            .animation(.easeOut(duration: 0.16), value: chevronHovered)
            .help(open ? L("Collapse") : L("See all emoji"))
            .accessibilityLabel(Text(verbatim: open ? L("Collapse") : L("See all emoji")))
        }
        .frame(height: Size.row)
    }

    // MARK: All of them

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundColor(Color(hex: "#8E939C"))
            TextField("Search emoji", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused(focused, equals: .search)
                .onSubmit(takeFirst)
                .onExitCommand(perform: escape)
            if !query.isEmpty {
                Button { query = ""; focused.wrappedValue = .search } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: "#8E939C"))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("Clear search"))
                .accessibilityLabel(Text(verbatim: L("Clear search")))
            }
        }
        .padding(.leading, 7).padding(.trailing, 5)
        .frame(height: 28)
        .background(Capsule().fill(Color.white.opacity(focused.wrappedValue == .search ? 0.14 : 0.08)))
        .contentShape(Capsule())
        .simultaneousGesture(TapGesture().onEnded {
            NotificationCenter.default.post(name: .islandWantsKeyboard, object: nil)
            focused.wrappedValue = .search
        })
        .padding(EdgeInsets(top: 8, leading: Size.inset, bottom: 6, trailing: Size.inset))
    }

    private var list: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let hits {
                    if hits.isEmpty {
                        Text(verbatim: L("No emoji for “\(query.trimmed)”. Try another word."))
                            .font(.system(size: 12))
                            .foregroundColor(Color(hex: "#9398A1"))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 44)
                    } else {
                        heading(hits.count == 1 ? L("1 result") : L("\(hits.count) results"))
                        ForEach(EmojiCatalog.rows(hits)) { row($0) }
                    }
                } else {
                    ForEach(library.rows) { row($0) }
                }
            }
            .padding(.bottom, 22)
        }
        // Drawn at the edge it would push the columns off their axis; the
        // lines fading out at the bottom are what say there is more.
        .scrollIndicators(.never)
        // A new search starts at its first line.
        .id(query)
        .frame(minHeight: Size.shortest, maxHeight: Size.list)
        .mask {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 26)
            }
        }
    }

    @ViewBuilder
    private func row(_ row: EmojiCatalog.Row) -> some View {
        switch row {
        case .title(let title):
            heading(L(key: title))
        case .emojis(let emojis):
            EmojiColumns {
                ForEach(emojis, id: \.character) { emoji in
                    EmojiCell(character: emoji.character, name: emoji.name, height: Size.line, insert: insert)
                }
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(verbatim: title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(Color(hex: "#9398A1"))
            .lineLimit(1)
            .frame(height: 16)
            .padding(EdgeInsets(top: 6, leading: 6, bottom: 1, trailing: 6))
    }

    // MARK: Keys

    /// Return takes the best match and gets out of the way of the next one.
    private func takeFirst() {
        guard let first = hits?.first else { return }
        insert(first.character)
        query = ""
        focused.wrappedValue = .search
    }

    /// Escape clears the search first, then closes the tray.
    private func escape() {
        if query.isEmpty { toggle() } else { query = "" }
    }
}

/// A line of the tray: its columns evenly apart, the first centred under the
/// bar's paperclip and the last under the send button. A line that is not full
/// keeps its columns.
private struct EmojiColumns: Layout {
    /// `AttachButton`'s 28 behind the bar's 5.
    private static let first: CGFloat = 19
    /// Half the send button's 36.
    private static let last: CGFloat = 18

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.replacingUnspecifiedDimensions().width,
               height: subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let apart = (bounds.width - Self.first - Self.last) / CGFloat(EmojiCatalog.columns - 1)
        for (column, cell) in subviews.enumerated() {
            cell.place(at: CGPoint(x: bounds.minX + Self.first + apart * CGFloat(column), y: bounds.midY),
                       anchor: .center, proposal: ProposedViewSize(width: apart, height: bounds.height))
        }
    }
}

/// One emoji: a click puts it in the reply.
private struct EmojiCell: View {
    let character: String
    /// Nil until the catalogue has been read.
    let name: String?
    let height: CGFloat
    let insert: (String) -> Void

    @State private var hovering = false

    var body: some View {
        Button { insert(character) } label: {
            Text(verbatim: character)
                .font(.system(size: 20))
                .fixedSize()
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(EmojiPress(hovering: hovering))
        .onHover { hovering = $0 }
        .help(name ?? character)
        .accessibilityLabel(Text(verbatim: L("Insert \(name ?? character)")))
    }
}

private struct EmojiPress: ButtonStyle {
    let hovering: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : hovering ? 1.22 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: hovering)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
