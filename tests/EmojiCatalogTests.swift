import Foundation

/// The tray's emoji and its search. `--dump` prints what each query finds, for
/// tests/emoji-parity.ts to hold the TypeScript twin against.
@main
enum EmojiCatalogTests {
    static let languages = ["en", "es", "pt-BR"]
    static let queries: [String: [String]] = [
        "en": ["party", "heart", "red heart", "thumbs", "cof", "lol", "brazil", "ok", "zzz", "RED  heart ", "qqqq", "fire", "a", "face with tears of joy"],
        "es": ["fiesta", "corazón", "corazon", "corazón rojo", "pulgar", "cafe", "risa", "brasil", "ok", "fuego", "año", "qqqq"],
        "pt-BR": ["festa", "coração", "coracao", "coração vermelho", "joinha", "café", "cafe", "kkk", "brasil", "ok", "fogo", "CORA", "ola", "qqqq", "polegar para cima"],
    ]

    static var failures = 0
    static func check(_ ok: Bool, _ what: String) {
        print("  \(ok ? "✓" : "✗") \(what)")
        if !ok { failures += 1 }
    }

    static func load(_ language: String, canDraw: (String) -> Bool = { _ in true }) -> EmojiCatalog {
        let data = try! Data(contentsOf: URL(fileURLWithPath: "shared/emojis/\(language).json"))
        return EmojiCatalog(json: data, canDraw: canDraw)!
    }

    static func main() {
        let catalogs = Dictionary(uniqueKeysWithValues: languages.map { ($0, load($0)) })
        if CommandLine.arguments.contains("--dump") {
            for language in languages {
                for query in queries[language]! {
                    let found = catalogs[language]!.find(query).map(\.character).joined(separator: " ")
                    print("\(language)\t\(query)\t\(found)")
                }
            }
            return
        }

        let en = catalogs["en"]!, pt = catalogs["pt-BR"]!, es = catalogs["es"]!
        print("the catalogue")
        check(en.all.count > 1_800, "holds every emoji (\(en.all.count))")
        check(en.all.map(\.character) == es.all.map(\.character) && en.all.map(\.character) == pt.all.map(\.character),
              "is the same list in every language")
        check(Set(en.all.map(\.character)).count == en.all.count, "has none twice")
        check(languages.allSatisfy { catalogs[$0]!.all.allSatisfy { !$0.name.isEmpty } }, "names every one")
        check(en.groups.map(\.id) == ["smileys", "people", "nature", "food", "travel", "activities", "objects", "symbols", "flags"],
              "keeps the groups in order")
        check(en.groups.allSatisfy { $0.title != $0.id }, "titles every group")
        check(EmojiCatalog.quick.count == EmojiCatalog.columns - 1, "leaves the chevron the last column of the quick row")
        check(EmojiCatalog.quick.allSatisfy { en.name(of: $0) != nil }, "has the whole quick row in it")
        check(EmojiCatalog(json: Data("[]".utf8)) == nil && EmojiCatalog(json: Data("nope".utf8)) == nil,
              "refuses a file with nothing in it")

        print("what the system cannot draw")
        var asked: [String] = []
        let older = load("en") { asked.append($0); return false }
        check(!asked.isEmpty && asked.count < en.all.count / 4, "is asked only of the newest (\(asked.count))")
        check(older.all.count == en.all.count - asked.count, "is left out")
        check(older.all.map(\.id) == Array(0..<older.all.count), "without leaving a hole in the order")

        print("searching")
        func first(_ c: EmojiCatalog, _ q: String) -> String { c.find(q).first?.character ?? "-" }
        check(first(pt, "fogo") == "🔥", "finds an emoji by its name")
        check(pt.find("festa").contains { $0.character == "🎉" }, "finds one by a keyword")
        check(pt.find("coração").map(\.id) == pt.find("CORACAO").map(\.id), "ignores accents and capitals")
        check(first(pt, "coração vermelho") == "❤️", "narrows down with a second word")
        check(first(en, "thumbs up") == "👍" && en.find("thum").contains { $0.character == "👍" }, "matches the start of a word")
        check(first(pt, "festa") == "🎉", "the quick row wins a tie")
        check(first(pt, "joinha") == "👍" && pt.find("obrigado").contains { $0.character == "🙏" }, "knows the words people here use")
        check(!en.find("ears").contains { $0.character == "🐻" }, "does not match the middle of one")
        check(pt.find("").isEmpty && pt.find("   ").isEmpty, "finds nothing for nothing")
        check(pt.find("qqqq").isEmpty, "finds nothing for a word that is not there")
        check(Set(pt.find("a").map(\.id)).count == pt.find("a").count, "lists none twice")

        print("the open tray")
        let rows = pt.rows
        check(Set(rows.map(\.id)).count == rows.count, "every line can be told apart")
        let laid = rows.flatMap { row -> [Emoji] in if case .emojis(let e) = row { return e } else { return [] } }
        check(laid == pt.all, "lays out every emoji, in order")
        check(EmojiCatalog.rows(Array(pt.all.prefix(23))).count == 3, "wraps after eleven")

        let started = Date()
        for _ in 0..<20 { _ = pt.find("co") }
        let ms = Date().timeIntervalSince(started) * 1000 / 20
        check(ms < 60, "answers as fast as typing (\(String(format: "%.1f", ms)) ms)")

        if failures > 0 { print("\n\(failures) failed"); exit(1) }
        print("\nAll passed")
    }
}
