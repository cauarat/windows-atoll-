// The Clipboard Manager's Memory: phrases written down to be copied again.
//
// Against tests/fixtures/clipboard-memory.json, which the Windows and Linux
// twin (windows/src-tauri/src/clipboard.rs) reads too.
//
// Run with scripts/test-clipboard-memory.sh.

import Foundation

@main
enum ClipboardMemoryTests {

    nonisolated(unsafe) static var failures = 0

    static func check(_ condition: Bool, _ what: String) {
        print("  \(condition ? "\u{2713}" : "\u{2717}") \(what)")
        if !condition { failures += 1 }
    }

    static func phrases(_ texts: [String]) -> [MemoryPhrase] {
        texts.map { MemoryPhrase(id: UUID(), text: $0, savedAt: Date(timeIntervalSince1970: 0)) }
    }

    static func main() {
        guard let data = FileManager.default.contents(atPath: "tests/fixtures/clipboard-memory.json"),
              let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            print("cannot read tests/fixtures/clipboard-memory.json")
            exit(2)
        }
        func cases(_ key: String) -> [[String: Any]] { file[key] as? [[String: Any]] ?? [] }

        print("What is kept of what was typed")
        for c in cases("cleaned") {
            let typed = c["typed"] as? String ?? ""
            let want = c["expect"] as? String
            check(ClipboardMemory.cleaned(typed) == want, "\(typed.debugDescription) → \(want.debugDescription)")
        }
        let long = String(repeating: "a", count: ClipboardMemory.maxLength)
        check(ClipboardMemory.cleaned(long) == long, "a phrase as long as allowed is kept")
        check(ClipboardMemory.cleaned(long + "a") == nil, "one character longer is a document, not a phrase")

        print("\nA new phrase")
        for c in cases("adding") {
            let list = phrases(c["list"] as? [String] ?? [])
            let typed = c["typed"] as? String ?? ""
            let got = ClipboardMemory.adding(typed, to: list)?.map(\.text)
            check(got == c["expect"] as? [String], "\(list.map(\.text)) + \(typed.debugDescription) → \(String(describing: c["expect"]))")
        }
        let ab = phrases(["a", "b"])
        let again = ClipboardMemory.adding("b", to: ab)
        check(again?.first?.id == ab[1].id, "writing a kept phrase again moves that one up, the same phrase")
        let many = phrases((0..<ClipboardMemory.maxPhrases).map { "p\($0)" })
        let full = ClipboardMemory.adding("new", to: many)
        check(full?.count == ClipboardMemory.maxPhrases && full?.first?.text == "new" && full?.last?.text == "p198",
              "past \(ClipboardMemory.maxPhrases), the oldest goes")

        print("\nAn edited phrase")
        for c in cases("editing") {
            let list = phrases(c["list"] as? [String] ?? [])
            let at = c["at"] as? Int ?? 0
            let typed = c["typed"] as? String ?? ""
            let got = ClipboardMemory.editing(list[at].id, to: typed, in: list)
            check(got?.map(\.text) == c["expect"] as? [String],
                  "\(list.map(\.text)), #\(at) → \(typed.debugDescription) → \(String(describing: c["expect"]))")
            if let got, let kept = got.first(where: { $0.text == ClipboardMemory.cleaned(typed) }) {
                check(kept.id == list[at].id, "the edited phrase keeps its identity")
            }
        }
        check(ClipboardMemory.editing(UUID(), to: "x", in: ab) == nil, "a phrase that is gone is not edited")

        print("\nWhat a row says")
        for c in cases("rows") {
            let p = phrases([c["text"] as? String ?? ""])[0]
            check(p.title == c["title"] as? String && p.lineCount == c["lines"] as? Int,
                  "\((c["text"] as? String ?? "").debugDescription): \(p.title.debugDescription), \(p.lineCount) lines")
        }
        let hello = phrases(["Olá!\nSeu acesso à Catraca está liberado."])[0]
        check(hello.matches("catraca") && hello.matches("") && !hello.matches("boleto"),
              "search reads the whole phrase, whatever the case")

        print("\nA nickname, and the initials without one")
        for c in cases("nicknames") {
            let typed = c["typed"] as? String ?? ""
            let want = c["expect"] as? String
            check(ClipboardMemory.cleanedNickname(typed) == want, "\(typed.debugDescription) → \(want.debugDescription)")
        }
        for c in cases("initials") {
            let text = c["text"] as? String ?? ""
            let want = c["expect"] as? String
            check(ClipboardMemory.initials(of: text) == want, "\(text.debugDescription) → \(want.debugDescription)")
        }
        let named = ClipboardMemory.adding("Bom dia, saúde e paz!", nickname: " Bom  dia ", to: [])?.first
        check(named?.nickname == "Bom dia" && named?.badge == "Bom dia", "a nickname is kept, and is what the fan shows")
        check(named.map { ClipboardMemory.editing($0.id, to: $0.text, in: [$0])?.first?.nickname } == .some(nil),
              "an edit with the nickname emptied lets it go")
        check(phrases(["Segue o link"])[0].badge == "SL", "with no nickname, the fan shows the initials")
        check(named?.matches("bom dia") == true, "search reads the nickname too")

        print("\nA phrase dragged to another place")
        for c in cases("moving") {
            let list = phrases(c["list"] as? [String] ?? [])
            let at = c["at"] as? Int ?? 0
            let to = c["to"] as? Int ?? 0
            let got = ClipboardMemory.moving(list[at].id, to: to, in: list)?.map(\.text)
            check(got == c["expect"] as? [String], "\(list.map(\.text)), #\(at) → \(to) → \(String(describing: c["expect"]))")
        }
        for c in cases("dragging") {
            let from = c["from"] as? Int ?? 0, count = c["count"] as? Int ?? 0, now = c["now"] as? Int ?? 0
            let by = c["by"] as? Double ?? 0
            let to = ClipboardMemory.landing(from: from, by: by, height: 46, count: count, now: now)
            let carried = ClipboardMemory.carried(from: from, by: by, height: 46, count: count)
            check(to == c["to"] as? Int && carried == c["carried"] as? Double,
                  "#\(from) of \(count) dragged \(by), about to land at \(now) → \(to), carried \(carried)")
        }
        check(ClipboardMemory.moving(UUID(), to: 0, in: ab) == nil, "a phrase that is gone is not moved")
        let stored = MemoryPhrase(id: UUID(), text: "Boa tarde, saúde", savedAt: Date(), nickname: "Boa tarde,")
        check(stored.badge == "Boa tarde", "a nickname kept with a comma shows without it")

        print("\nOn disk")
        let saved = phrases(["Bom dia!", "Até logo."])
        let decoded = (try? JSONEncoder().encode(saved)).flatMap { try? JSONDecoder().decode([MemoryPhrase].self, from: $0) }
        check(decoded == saved, "the memory reads back as it was written")
        let old = #"[{"id":"7C9E6679-7425-40DE-944B-E07FC1F90AE7","text":"Oi","savedAt":0}]"#
        let fromBefore = try? JSONDecoder().decode([MemoryPhrase].self, from: Data(old.utf8))
        check(fromBefore?.first?.nickname == nil && fromBefore?.first?.text == "Oi",
              "a memory from before nicknames still reads")

        print("")
        if failures == 0 {
            print("All clipboard memory tests passed.")
        } else {
            print("\(failures) failed.")
            exit(1)
        }
    }
}
