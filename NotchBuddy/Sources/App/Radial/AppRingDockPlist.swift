import Foundation

/// An app the Dock keeps.
struct DockApp: Equatable, Sendable {
    let bundleID: String?
    let path: String
    let label: String
}

/// A folder (or stack) the Dock keeps on its right-hand side.
struct DockFolder: Equatable, Sendable {
    let path: String
    let label: String
}

/// Reads the Dock's own lists out of its preferences: `persistent-apps` (the
/// apps, in Dock order) and `persistent-others` (the folders beside the Trash).
///
/// Pure: it takes the values `CFPreferencesCopyAppValue` returns, so the tests
/// can feed it a recorded plist. Spacers, URLs and anything else that is not
/// an app or a folder are skipped — websites arrive with the later PR.
enum AppRingDockPlist {

    static func parse(apps: Any?, others: Any?) -> (apps: [DockApp], folders: [DockFolder]) {
        let a = (apps as? [Any] ?? []).compactMap(app(from:))
        let f = (others as? [Any] ?? []).compactMap(folder(from:))
        return (a, f)
    }

    static func app(from tile: Any) -> DockApp? {
        guard let t = tile as? [String: Any],
              (t["tile-type"] as? String ?? "file-tile") == "file-tile",
              let data = t["tile-data"] as? [String: Any],
              let raw = path(from: data) else { return nil }
        let p = normalized(raw)
        guard p.hasSuffix(".app") else { return nil }
        let fallback = ((p as NSString).lastPathComponent as NSString).deletingPathExtension
        let label = (data["file-label"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        let bundleID = (data["bundle-identifier"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return DockApp(bundleID: bundleID, path: p, label: label)
    }

    static func folder(from tile: Any) -> DockFolder? {
        guard let t = tile as? [String: Any],
              (t["tile-type"] as? String) == "directory-tile",
              let data = t["tile-data"] as? [String: Any],
              let raw = path(from: data) else { return nil }
        let p = normalized(raw)
        let label = (data["file-label"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (p as NSString).lastPathComponent
        return DockFolder(path: p, label: label)
    }

    /// `_CFURLString` is a file URL (`_CFURLStringType` 15, the usual case) or
    /// a plain POSIX path (type 0).
    static func path(from data: [String: Any]) -> String? {
        guard let fileData = data["file-data"] as? [String: Any],
              let s = fileData["_CFURLString"] as? String, !s.isEmpty else { return nil }
        let type = (fileData["_CFURLStringType"] as? NSNumber)?.intValue ?? 15
        if type == 0 { return s }
        guard let url = URL(string: s), url.isFileURL else { return nil }
        return url.path
    }

    static func normalized(_ p: String) -> String {
        p.count > 1 && p.hasSuffix("/") ? String(p.dropLast()) : p
    }
}
