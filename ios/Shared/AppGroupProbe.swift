import Foundation

// MARK: - PiP spike: does an App Group work in this build? (throwaway branch, never merged)
//
// The widgets of step 6 need the app and its extension to share a folder. Two things can break that
// outside the App Store: a free Apple ID may not be allowed the capability, and SideStore or AltStore
// re-sign the app under the user's own team, which registers the group again with the team id appended
// (`group.x` becomes `group.x.TEAMID`) and lists what it set in the app's Info.plist as `ALTAppGroups`.
// So the group is looked for in that key first, then in the provisioning profile Xcode or SideStore
// embedded, then as the project asks for it; the first one the system gives a container for wins.
// Compiled into the app and the widget extension: nothing here may touch UIApplication.

enum AppGroupProbe {
    static let requested = "group.com.cauarati.NotchyPhone"

    struct Found: Sendable {
        var id: String
        var source: String
        var url: URL
    }

    struct Profile: Sendable {
        var name: String
        var team: String
        var expires: Date?
        var groups: [String]
        var getTaskAllow: Bool
    }

    /// Every group this bundle might be entitled to, with where the name came from.
    static func candidates() -> [(id: String, source: String)] {
        var out: [(String, String)] = []
        for (bundle, label) in bundles() {
            for id in (bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String]) ?? [] {
                out.append((id, "ALTAppGroups (\(label))"))
            }
        }
        for id in profile()?.groups ?? [] { out.append((id, "provisioning profile")) }
        out.append((requested, "project.yml"))
        var seen = Set<String>()
        return out.filter { seen.insert($0.0).inserted }
    }

    static func resolve() -> Found? {
        for c in candidates() {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: c.id) {
                return Found(id: c.id, source: c.source, url: url)
            }
        }
        return nil
    }

    /// One line on what this bundle can do, for the log and the panel.
    static func summary() -> String {
        let list = candidates().map { "\($0.id) [\($0.source)]" }.joined(separator: ", ")
        guard let found = resolve() else { return "NO CONTAINER · tried \(list)" }
        return "container OK · \(found.id) via \(found.source)"
    }

    /// Writes `<name>.json` into the group: who wrote it, when, from which bundle. Returns a short report.
    static func write(_ name: String, extra: [String: String] = [:]) -> String {
        guard let found = resolve() else { return "write \(name): no container" }
        var object: [String: String] = [
            "at": ISO8601DateFormatter().string(from: Date()),
            "bundle": Bundle.main.bundleIdentifier ?? "?",
            "group": found.id,
            "via": found.source,
        ]
        if let p = profile() { object["team"] = p.team }
        extra.forEach { object[$0.key] = $0.value }
        let url = found.url.appendingPathComponent("\(name).json")
        do {
            let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            try data.write(to: url, options: .atomic)
            // The suite's defaults too: what a widget timeline would read most simply.
            UserDefaults(suiteName: found.id)?.set(object["at"], forKey: "spike.\(name).at")
            return "wrote \(name).json to \(found.id)"
        } catch {
            return "write \(name) failed: \(error.localizedDescription)"
        }
    }

    static func read(_ name: String) -> [String: String]? {
        guard let found = resolve() else { return nil }
        let url = found.url.appendingPathComponent("\(name).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: String]
    }

    // MARK: The embedded provisioning profile

    /// The XML plist inside embedded.mobileprovision (a CMS envelope around plain XML). Absent from App
    /// Store builds; present in Xcode, ad-hoc and SideStore ones.
    static func profile() -> Profile? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) else { return nil }
        let xml = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = (try? PropertyListSerialization.propertyList(from: xml, format: nil)) as? [String: Any] else { return nil }
        let entitlements = plist["Entitlements"] as? [String: Any] ?? [:]
        return Profile(name: plist["Name"] as? String ?? "?",
                       team: (plist["TeamIdentifier"] as? [String])?.first ?? "?",
                       expires: plist["ExpirationDate"] as? Date,
                       groups: entitlements["com.apple.security.application-groups"] as? [String] ?? [],
                       getTaskAllow: entitlements["get-task-allow"] as? Bool ?? false)
    }

    /// This bundle, and for an extension the app that contains it (…/Notchy.app/PlugIns/X.appex).
    private static func bundles() -> [(Bundle, String)] {
        var out: [(Bundle, String)] = [(Bundle.main, "own Info.plist")]
        let url = Bundle.main.bundleURL
        if url.pathExtension == "appex",
           let app = Bundle(url: url.deletingLastPathComponent().deletingLastPathComponent()) {
            out.append((app, "app's Info.plist"))
        }
        return out
    }
}
