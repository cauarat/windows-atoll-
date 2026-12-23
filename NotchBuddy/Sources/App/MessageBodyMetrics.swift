import AppKit

/// How tall the message card's body actually is, once it has wrapped.
///
/// Its own file, away from `IslandTypes`, for two reasons. `IslandTypes` only
/// imports Foundation and is compiled by `scripts/test-island-owner.sh` against
/// a closed list of sources, so an AppKit dependency there breaks a test that
/// has nothing to do with messages. And the arithmetic that turns this into a
/// height stays where it already lives — `IslandView.messageHeight` takes the
/// one number this produces and nothing else changes hands.
///
/// Measured ahead of layout rather than reported back by the view: the island
/// builds every view at once, so a SwiftUI preference key travelling up from
/// the card would fire for cards nobody is looking at.
enum MessageBodyMetrics {
    /// What `MessageView.bodyRow` draws with — `.font(.system(size: 12))`.
    ///
    /// Made fresh each time rather than held: `NSFont` is not `Sendable`, and
    /// a stored one here would be a shared mutable global in Swift 6.
    static var font: NSFont { .systemFont(ofSize: 12) }

    /// One wrapped line, as the layout actually spaces them.
    ///
    /// `NSLayoutManager`'s number, not `ascender - descender + leading`: that
    /// sum is 14.13 at this size and TextKit lays the lines out 15 apart, and
    /// measuring one against the other turns every two-line message into a
    /// three-line card.
    static let lineHeight: CGFloat = NSLayoutManager()
        .defaultLineHeight(for: NSFont.systemFont(ofSize: 12))

    /// The two lines the card has always kept for the body, and the floor
    /// everything here is measured against.
    static let twoLines: CGFloat = lineHeight * 2

    /// The width the body wraps in: the island, less the Mochi gutter — or the
    /// card's own inset when there is no character to leave room for — and the
    /// 16 the card keeps on the right.
    static func contentWidth(hideCharacters: Bool) -> CGFloat {
        IslandConst.expandedWidth
            - IslandConst.lead(116, flush: 16, hidden: hideCharacters)
            - 16
    }

    /// The column a photo and its caption are laid out in — the one the card
    /// really has.
    ///
    /// `contentWidth` takes the gutters off the island's width, but the card
    /// itself sits `cardInset` in from each side of the island, so the column
    /// inside it is narrower by both. A photo frame as wide as `contentWidth`
    /// is wider than the column, and the card centres the overflow — every
    /// row shifted half of it to the left, out of line with every other
    /// message.
    static func photoWidth(hideCharacters: Bool) -> CGFloat {
        contentWidth(hideCharacters: hideCharacters) - 2 * cardInset
    }

    /// Between the island's edge and the card: `IslandContentView`'s
    /// horizontal padding.
    static let cardInset: CGFloat = 10

    /// How tall `body` is at `width`, rounded up to whole lines.
    ///
    /// Whole lines on purpose: `boundingRect` comes back a fraction under what
    /// the layout takes, and a card one point short clips its last row.
    static func height(_ body: String, width: CGFloat) -> CGFloat {
        guard !body.isEmpty, width > 0 else { return lineHeight }
        let measured = NSAttributedString(string: body, attributes: [.font: font])
            .boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin, .usesFontLeading])
            .height
        return max(1, (measured / lineHeight).rounded(.up)) * lineHeight
    }

    /// How much taller than the two lines it already keeps the card has to be.
    ///
    /// Zero whenever the preference is off, which is what leaves the geometry
    /// exactly as it shipped rather than relying on every caller to ask first.
    ///
    /// A voice message is the exception: its player sits above the words, and
    /// the words are the message — nobody wrote it to be skimmed — so the
    /// card always grows to hold all of them, whatever the preference says.
    /// Never less than two lines: the line saying they are coming, or that
    /// there are none, keeps the card the height it will be read at. Past
    /// the cap the words scroll under the player.
    ///
    /// A photo is the other: it is drawn whatever the preference says — it is
    /// the message — so the card always grows to hold it. What was written
    /// with it goes under it, at most two lines at rest and all of it when
    /// the preference allows.
    ///
    /// Files are the last: their row replaces the two lines, and what was
    /// written with them goes under it — two lines at rest, all of it when
    /// the preference allows. `files` is false whenever a voice message or a
    /// photo is drawn instead, which `MessageMedia` decides.
    static func overflow(_ body: String?, voiceNote: Bool = false, photo: InboxPhoto? = nil,
                         files: Bool = false, caption: String? = nil,
                         expanded: Bool, hideCharacters: Bool) -> CGFloat {
        if let photo, !voiceNote {
            let width = photoWidth(hideCharacters: hideCharacters)
            var caption: CGFloat = 0
            if let text = photo.caption, !text.isEmpty {
                let tall = height(text, width: width)
                caption = expanded ? tall : min(tall, twoLines)
            }
            return photo.bodyHeight(maxWidth: width, captionHeight: caption) - twoLines
        }
        if voiceNote {
            // The column the card really has, less what the transcript keeps
            // clear of its scroller: measured any wider, a long one comes out
            // a line short and scrolls for no reason.
            let width = photoWidth(hideCharacters: hideCharacters) - transcriptInset
            let words = max(twoLines, body.map { height($0, width: width) } ?? 0)
            return voicePlayerHeight + voiceGap + words - twoLines
        }
        if files {
            var words: CGFloat = 0
            if let caption, !caption.isEmpty {
                let tall = height(caption, width: photoWidth(hideCharacters: hideCharacters))
                words = voiceGap + (expanded ? tall : min(tall, twoLines))
            }
            return fileRowHeight + words - twoLines
        }
        guard expanded, let body, !body.isEmpty else { return 0 }
        let tall = height(body, width: contentWidth(hideCharacters: hideCharacters))
        return max(0, tall - twoLines)
    }

    /// The voice message player: a 28 pt play button, and the bar with its
    /// times under it.
    static let voicePlayerHeight: CGFloat = 34
    /// Between the player and the transcript.
    static let voiceGap: CGFloat = 6
    /// What a transcript keeps clear on its right, where its scroller draws.
    static let transcriptInset: CGFloat = 12
    /// The files row: a 28 pt icon, and the name over the type and size.
    static let fileRowHeight: CGFloat = 34
}
