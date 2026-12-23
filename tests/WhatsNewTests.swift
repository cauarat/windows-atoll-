import Foundation

// What each version has to show, and when Notchy says so himself. The cases
// are tests/fixtures/whats-new.json, which the TypeScript and Rust ports read
// too. Run by scripts/test-whats-new.sh.

struct Case: Decodable {
    let name: String
    let version: String
    let settled: String?
    let stories: [String]
    let offers: Bool
}
struct Fixture: Decodable {
    let table: [String: [String]]
    let cases: [Case]
}

@main
struct WhatsNewTests {
    static func main() throws {
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print("  \(ok ? "✓" : "✗") \(what)")
            if !ok { failures += 1 }
        }
        let fixture = try JSONDecoder().decode(
            Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: "tests/fixtures/whats-new.json")))
        for c in fixture.cases {
            let stories = WhatsNewRules.stories(of: c.version, in: fixture.table).map(\.rawValue)
            let offers = WhatsNewRules.offers(c.version, settled: c.settled, in: fixture.table)
            check(stories == c.stories && offers == c.offers, c.name)
        }
        // The one that ships.
        let shipped = WhatsNewRules.table(try Data(contentsOf: URL(fileURLWithPath: "shared/whats-new.json")))
        check(!shipped.isEmpty, "shared/whats-new.json is read")
        for (version, stories) in shipped {
            // Windows tells more of them: what the Mac has not learned to tell
            // yet is left out here, never offered and not opened.
            let told = WhatsNewRules.stories(of: version, in: shipped)
            check(told == [.drag] && stories.last == "drag", "\(version): the Mac tells the one it knows")
            let kept = WhatsNewRules.settled(version, told)
            check(!WhatsNewRules.offers(version, settled: kept, in: shipped), "\(version): answered, it is not offered again")
        }
        check(WhatsNewRules.table(nil).isEmpty && WhatsNewRules.table(Data("not json".utf8)).isEmpty,
              "a table that is missing or broken shows nothing")
        exit(failures == 0 ? 0 : 1)
    }
}
