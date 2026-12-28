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
    /// A short name of up to two words, given on purpose: what the ring's fan
    /// shows for it. Nil when none was given, and in files from before it.
    var nickname: String? = nil

    /// What the ring's fan shows: the nickname, or the phrase's initials.
    var badge: String { nickname.flatMap(ClipboardMemory.cleanedNickname) ?? ClipboardMemory.initials(of: text) }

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
            || (nickname?.localizedCaseInsensitiveContains(query) ?? false)
    }
}

enum ClipboardMemory {

    /// Enough for a phrasebook; a longer text is a document, not a phrase.
    static let maxLength = 20_000
    /// So the list stays a list.
    static let maxPhrases = 200
    /// A nickname is a word or two, short enough for a pill on the ring.
    static let nicknameWords = 2
    static let nicknameMaxLength = 20

    /// What is kept of a typed nickname: its first two words, spaces made
    /// single, at most `nicknameMaxLength` characters. Nil when empty.
    static func cleanedNickname(_ typed: String) -> String? {
        let words = typed.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).prefix(nicknameWords)
        // "Boa tarde," is "Boa tarde": a comma left from the phrase is noise.
        let joined = String(words.joined(separator: " ").prefix(nicknameMaxLength))
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",.;:-–—")))
        return joined.isEmpty ? nil : joined
    }

    /// Small words skipped by the initials, so "Segue o link" is "SL".
    static let initialsSkip: Set<String> = [
        "a", "o", "as", "os", "e", "de", "da", "do", "das", "dos", "em", "na", "no",
        "the", "of", "to", "and", "an",
    ]

    /// The initials of a phrase with no nickname: the first letters of its
    /// first two words that start with a letter, small words skipped. One
    /// such word gives its first two letters ("Valeu" → "Va").
    static func initials(of text: String) -> String {
        let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { $0.first?.isLetter == true }
        let kept = words.filter { !initialsSkip.contains($0.lowercased()) }
        let use = kept.isEmpty ? words : kept
        if use.count >= 2 { return use.prefix(2).map { $0.prefix(1).uppercased() }.joined() }
        guard let word = use.first else { return "\u{201C}" }
        return word.prefix(1).uppercased() + word.dropFirst().prefix(1).lowercased()
    }

    /// What is kept of what was typed: blank lines around it go, the lines
    /// inside stay as written. Nil when nothing is left, or too much.
    static func cleaned(_ typed: String) -> String? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= maxLength else { return nil }
        return text
    }

    /// A new phrase goes on top. Writing one that is already kept moves that
    /// one up instead of keeping it twice.
    static func adding(_ typed: String, nickname: String = "", to list: [MemoryPhrase], id: UUID = UUID(),
                       now: Date = Date()) -> [MemoryPhrase]? {
        guard let text = cleaned(typed) else { return nil }
        var out = list.filter { $0.text != text }
        let kept = list.first { $0.text == text }
        out.insert(MemoryPhrase(id: kept?.id ?? id, text: text, savedAt: now,
                                nickname: cleanedNickname(nickname)), at: 0)
        return Array(out.prefix(maxPhrases))
    }

    /// The phrase dragged to another place: `to` is where it ends up in the
    /// list without it. Nil when it is gone or already there.
    static func moving(_ id: UUID, to index: Int, in list: [MemoryPhrase]) -> [MemoryPhrase]? {
        guard let from = list.firstIndex(where: { $0.id == id }) else { return nil }
        var out = list
        let phrase = out.remove(at: from)
        let at = min(max(index, 0), out.count)
        guard at != from else { return nil }
        out.insert(phrase, at: at)
        return out
    }

    /// Where a row dragged `offset` from its place lands, in the list without
    /// it. It takes the next row's place a little past half of it, and gives
    /// it back a little past half the other way: held right between the two,
    /// a hand's tremble does not send that row back and forth. `now` is where
    /// it would have landed a moment ago.
    static func landing(from: Int, by offset: Double, height: Double, count: Int, now: Int) -> Int {
        let place = Double(from) + offset / height
        let to = abs(place - Double(now)) <= 0.5 + landingSlack ? now : Int(place.rounded())
        return min(max(to, 0), count - 1)
    }
    /// Of a row's height.
    static let landingSlack = 0.1

    /// How far the row itself goes: with the pointer all along the list, and
    /// past its ends less and less, never as far as `endGive`.
    static func carried(from: Int, by offset: Double, height: Double, count: Int) -> Double {
        let inside = min(max(offset, -Double(from) * height), Double(count - 1 - from) * height)
        let past = offset - inside
        return inside + endGive * past / (abs(past) + endGive)
    }
    static let endGive = 12.0

    /// An edit keeps the phrase's place; emptied, the phrase is left as it was.
    static func editing(_ id: UUID, to typed: String, nickname: String = "", in list: [MemoryPhrase],
                        now: Date = Date()) -> [MemoryPhrase]? {
        guard let text = cleaned(typed), let at = list.firstIndex(where: { $0.id == id }) else { return nil }
        var out = list.filter { $0.id == id || $0.text != text }
        let idx = out.firstIndex { $0.id == id } ?? at
        out[idx].text = text
        out[idx].nickname = cleanedNickname(nickname)
        out[idx].savedAt = now
        return out
    }
}
