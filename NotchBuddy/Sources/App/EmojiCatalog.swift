//
//  EmojiCatalog.swift
//  Notchy
//
//  Every emoji the reply tray offers, and how typing a word finds one. The
//  names and keywords come from shared/emojis, one file per language, which
//  scripts/generate-emojis.mjs writes and the Windows and Linux app reads too
//  (windows/src/core/emoji.ts is this file's twin).
//
//  Foundation only and its own file, so scripts/test-emoji.sh can compile it
//  on its own and hold the two searches against each other.
//

import Foundation

struct Emoji: Identifiable, Equatable, Sendable {
    /// Its place in the catalogue, which is what ties are broken by.
    let id: Int
    let character: String
    let name: String
    /// The name with a space before it, folded, so "starts a word" is one search.
    fileprivate let named: [UInt8]
    /// The keywords, folded, each between line breaks: `\nparty\nhappy hour\n`.
    fileprivate let keyed: [UInt8]

    fileprivate init(id: Int, character: String, name: String, keywords: String) {
        self.id = id
        self.character = character
        self.name = name
        named = Array((" " + EmojiCatalog.fold(name)).utf8)
        keyed = Array(("\n" + EmojiCatalog.fold(keywords).replacingOccurrences(of: "|", with: "\n") + "\n").utf8)
    }
}

struct EmojiGroup: Identifiable, Equatable, Sendable {
    /// The file's name for it: `smileys`, `food`.
    let id: String
    let emojis: [Emoji]

    /// What the tray calls it, before it is translated.
    var title: String {
        switch id {
        case "smileys":    return "Smileys and emotion"
        case "people":     return "People and gestures"
        case "nature":     return "Animals and nature"
        case "food":       return "Food and drink"
        case "travel":     return "Travel and places"
        case "activities": return "Activities"
        case "objects":    return "Objects"
        case "symbols":    return "Symbols"
        case "flags":      return "Flags"
        default:           return id
        }
    }
}

struct EmojiCatalog: Sendable {
    /// The row that is always there: what a quick answer is most often made
    /// of. Ten, so each is an easy target, and the chevron takes the eleventh
    /// place.
    static let quick = ["👍", "❤️", "😂", "🙏", "😊", "🎉", "👏", "🔥", "👀", "✅"]

    let groups: [EmojiGroup]
    let all: [Emoji]
    private let byCharacter: [String: Int]

    /// `canDraw` is asked only about emoji new enough that a system may not
    /// have them, so nobody is offered an empty box.
    init?(json: Data, canDraw: (String) -> Bool = { _ in true }) {
        guard let raw = try? JSONSerialization.jsonObject(with: json) as? [[Any]] else { return nil }
        var groups: [EmojiGroup] = []
        var all: [Emoji] = []
        for entry in raw {
            guard entry.count == 2, let id = entry[0] as? String, let rows = entry[1] as? [[Any]] else { return nil }
            var list: [Emoji] = []
            for row in rows {
                guard row.count >= 3, let character = row[0] as? String,
                      let name = row[1] as? String, let keywords = row[2] as? String else { return nil }
                if row.count > 3, !canDraw(character) { continue }
                let emoji = Emoji(id: all.count, character: character, name: name, keywords: keywords)
                list.append(emoji)
                all.append(emoji)
            }
            groups.append(EmojiGroup(id: id, emojis: list))
        }
        guard !all.isEmpty else { return nil }
        self.groups = groups
        self.all = all
        byCharacter = Dictionary(all.map { ($0.character, $0.id) }, uniquingKeysWith: { first, _ in first })
    }

    func name(of character: String) -> String? { byCharacter[character].map { all[$0].name } }

    // MARK: - Searching

    /// The emoji a search means, best first.
    ///
    /// Every word has to start a word of the name or of a keyword, so two
    /// words narrow it down and "cora" already finds the hearts. Accents and
    /// capitals never matter. Being the name comes before being a keyword,
    /// which comes before starting either; the quick row wins a tie, then the
    /// catalogue's own order.
    func find(_ query: String) -> [Emoji] {
        let words = Self.fold(query).split(whereSeparator: \.isWhitespace).map { Array($0.utf8) }
        guard !words.isEmpty else { return [] }
        let quick = Set(Self.quick)
        let line: [UInt8] = [0x0A], space: [UInt8] = [0x20]
        let needles = words.map { word in
            (named: space + word, key: line + word + line, starts: line + word, inside: space + word)
        }
        var found: [(score: Int, emoji: Emoji)] = []
        for emoji in all {
            var score = 0
            var matches = true
            for needle in needles {
                if emoji.named == needle.named { continue }
                if Self.has(emoji.keyed, needle.key) { score += 2 }
                else if Self.has(emoji.named, needle.named) { score += 4 }
                else if Self.has(emoji.keyed, needle.starts) || Self.has(emoji.keyed, needle.inside) { score += 6 }
                else { matches = false; break }
            }
            guard matches else { continue }
            found.append((quick.contains(emoji.character) ? score - 1 : score, emoji))
        }
        return found.sorted { ($0.score, $0.emoji.id) < ($1.score, $1.emoji.id) }.map(\.emoji)
    }

    /// Without accents or capitals. The marks are dropped by hand rather than
    /// with `folding`, which also folds letters the twin's `normalize` leaves.
    static func fold(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.decomposedStringWithCanonicalMapping.unicodeScalars
        where !(0x300...0x36F).contains(scalar.value) { out.append(scalar) }
        return String(out).lowercased()
    }

    private static func has(_ text: [UInt8], _ needle: [UInt8]) -> Bool {
        text.withUnsafeBytes { hay in
            needle.withUnsafeBytes { memmem(hay.baseAddress!, hay.count, $0.baseAddress!, $0.count) != nil }
        }
    }

    // MARK: - Laying it out

    /// A line of the open tray: a heading, or eleven emoji.
    enum Row: Identifiable, Equatable, Sendable {
        case title(String)
        case emojis([Emoji])

        var id: String {
            switch self {
            case .title(let title):  return title
            case .emojis(let list):  return "e\(list.first?.id ?? -1)"
            }
        }
    }

    /// The quick row's ten columns and the chevron's, which is what lines the
    /// open tray up with it.
    static let columns = 11

    static func rows(_ emojis: [Emoji]) -> [Row] {
        stride(from: 0, to: emojis.count, by: columns).map {
            .emojis(Array(emojis[$0..<min($0 + columns, emojis.count)]))
        }
    }

    var rows: [Row] { groups.flatMap { [.title($0.title)] + Self.rows($0.emojis) } }
}
