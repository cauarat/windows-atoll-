import Foundation

/// A phrase kept in the Clipboard Manager's Memory: written on purpose, not
/// copied, so it is there to be copied again whenever it is needed.
///
/// The rules alone — no AppKit — so `scripts/test-clipboard-memory.sh` can hold
/// them, and the Windows twin (`windows/src-tauri/src/clipboard.rs`) answers
/// the same way.
struct MemoryPhrase: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var text: String
    var savedAt: Date

    /// What the row says: the first line that has something on it.
    var title: String {
        text.split(separator: "\n", omittingEmptySubsequences: true)
            .lazy.map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
    }

    /// How many lines it has, blank ones between paragraphs included.
    var lineCount: Int { text.split(separator: "\n", omittingEmptySubsequences: false).count }

    /// The whole text is searched, not the one-line title.
    func matches(_ query: String) -> Bool {
        query.isEmpty || text.localizedCaseInsensitiveContains(query)
    }
}

enum ClipboardMemory {

    /// Enough for a phrasebook; a longer text is a document, not a phrase.
    static let maxLength = 20_000
    /// So the list stays a list.
    static let maxPhrases = 200

    /// What is kept of what was typed: blank lines around it go, the lines
    /// inside stay as written. Nil when nothing is left, or too much.
    static func cleaned(_ typed: String) -> String? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= maxLength else { return nil }
        return text
    }

    /// A new phrase goes on top. Writing one that is already kept moves that
    /// one up instead of keeping it twice.
    static func adding(_ typed: String, to list: [MemoryPhrase], id: UUID = UUID(),
                       now: Date = Date()) -> [MemoryPhrase]? {
        guard let text = cleaned(typed) else { return nil }
        var out = list.filter { $0.text != text }
        let kept = list.first { $0.text == text }
        out.insert(MemoryPhrase(id: kept?.id ?? id, text: text, savedAt: now), at: 0)
        return Array(out.prefix(maxPhrases))
    }

    /// An edit keeps the phrase's place; emptied, the phrase is left as it was.
    static func editing(_ id: UUID, to typed: String, in list: [MemoryPhrase],
                        now: Date = Date()) -> [MemoryPhrase]? {
        guard let text = cleaned(typed), let at = list.firstIndex(where: { $0.id == id }) else { return nil }
        var out = list.filter { $0.id == id || $0.text != text }
        let idx = out.firstIndex { $0.id == id } ?? at
        out[idx].text = text
        out[idx].savedAt = now
        return out
    }
}
