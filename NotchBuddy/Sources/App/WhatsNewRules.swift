import Foundation

/// What each version brought that is worth showing, and when Notchy says so
/// himself.
///
/// The versions are in `shared/whats-new.json`, which the Mac, Windows and
/// Linux all read. It ships inside the app, so it works with no network, and
/// only the entry of the version that is running is ever looked at: nothing
/// from a newer one can be shown. TypeScript twin: `windows/src/core/whatsNewRules.ts`.
enum WhatsNewRules {
    /// The stories this app knows how to tell.
    enum Story: String, CaseIterable {
        /// Taking Notchy to the sides, the top and the other display.
        case drag
    }

    /// What `version` has to show. Empty hides every way in. A story this app
    /// has never heard of is left out rather than offered and not opened.
    static func stories(of version: String, in table: [String: [String]]) -> [Story] {
        (table[version] ?? []).compactMap(Story.init(rawValue:))
    }

    static func table(_ json: Data?) -> [String: [String]] {
        json.flatMap { try? JSONDecoder().decode([String: [String]].self, from: $0) } ?? [:]
    }

    /// Whether Notchy brings the card himself on this launch: once for each
    /// version with something to show. `settled` is the last version answered,
    /// or met on a first launch, when all of it is new anyway.
    static func offers(_ version: String, settled: String?, in table: [String: [String]]) -> Bool {
        settled != version && !stories(of: version, in: table).isEmpty
    }
}
