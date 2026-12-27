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

    /// An answer, as it is kept: the version, and what it had to show by then.
    static func settled(_ version: String, _ stories: [Story]) -> String {
        "\(version) \(stories.map(\.rawValue).joined(separator: ","))"
    }

    /// What was already answered for `version`. Before the list was kept with
    /// it, the version alone was, and `drag` was all there was to answer.
    static func answered(_ version: String, settled: String?) -> [String] {
        let parts = (settled ?? "").split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.first == version else { return [] }
        return parts.count < 2 ? [Story.drag.rawValue] : parts[1].split(separator: ",").map(String.init)
    }

    /// Whether Notchy brings the card himself on this launch: once for each
    /// version with something to show, and again if that version has come to
    /// show more. `settled` is the last answer, or what a first launch met,
    /// when all of it is new anyway.
    static func offers(_ version: String, settled: String?, in table: [String: [String]]) -> Bool {
        let known = answered(version, settled: settled)
        return stories(of: version, in: table).contains { !known.contains($0.rawValue) }
    }
}
