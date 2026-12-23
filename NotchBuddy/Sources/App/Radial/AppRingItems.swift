import Foundation

/// One thing on the app ring.
struct AppRingItem: Equatable, Sendable, Identifiable {
    enum Kind: String, Sendable { case app, folder, trash, notchy, clipboard, mascot, more }
    /// Where on the ring it lives. `start` fills clockwise from 12 o'clock,
    /// `end` counter-clockwise from it, `middle` takes what is left between —
    /// so an app opening or quitting moves nothing else.
    enum Group: String, Sendable { case start, middle, end }

    let id: String
    let kind: Kind
    let title: String
    let path: String?
    let bundleID: String?
    let group: Group
    var isRunning = false
    var isFrontmost = false
    var isHidden = false
    /// For "+n": how many items it stands for.
    var count = 0
}

/// A running, regular app, as the data source saw it.
struct RunningAppInfo: Equatable, Sendable {
    let bundleID: String
    let path: String?
    let title: String
    var isActive = false
    var isHidden = false
}

/// A pill's mascot, as the ring is told of it: which pill, and its name in
/// the user's language (what the centre shows and typing matches).
struct AppRingMascot: Equatable, Sendable {
    let pillID: String
    let title: String
}

/// An app the user kept on the ring with "Keep in ring", Dock or not. `kind`
/// leaves room for the websites, files and collections of the later PR.
struct AppRingPin: Codable, Equatable, Sendable {
    var kind = "app"
    var id: String
    var path: String?
    var title: String
}

/// The ring, slot by slot.
struct AppRingComposition: Equatable, Sendable {
    let tier: Int
    let slots: [AppRingItem?]
    /// What "+n" stands for.
    let overflow: [AppRingItem]
    let endCount: Int

    var items: [AppRingItem] { slots.compactMap { $0 } }
    var occupied: [Bool] { slots.map { $0 != nil } }

    func slot(ofID id: String) -> Int? { slots.firstIndex { $0?.id == id } }

    static let empty = AppRingComposition(tier: AppRingCatalog.tiers[0],
                                          slots: Array(repeating: nil, count: AppRingCatalog.tiers[0]),
                                          overflow: [], endCount: 0)
}

/// Puts the ring together: what is on it, in which order, in which slot.
///
/// Pure, so the order — the thing muscle memory depends on — is tested, and
/// the Windows twin can be held to the same answers.
enum AppRingItems {

    static let finderID = "com.apple.finder"
    static let finderPath = "/System/Library/CoreServices/Finder.app"
    static let trashID = "trash"
    static let notchyID = "notchy"
    static let clipboardID = "clipboard"
    static let moreID = "more"

    struct Options: Equatable, Sendable {
        var showDock = AppRingCatalog.Defaults.showDock
        var showOtherApps = AppRingCatalog.Defaults.showOtherApps
        var showDockFolders = AppRingCatalog.Defaults.showDockFolders
        var showTrash = AppRingCatalog.Defaults.showTrash
        var showNotchy = AppRingCatalog.Defaults.showNotchy
        var showClipboard = AppRingCatalog.Defaults.showClipboard
        var showMascots = AppRingCatalog.Defaults.showMascots
    }

    struct Titles: Equatable, Sendable {
        var finder = "Finder"
        var trash = "Trash"
        var notchy = "Notchy"
        var clipboard = "Clipboard"
    }

    static func folderID(_ path: String) -> String { "folder:" + path }

    /// Clockwise from 12 o'clock: Finder, the Dock's apps in Dock order
    /// (running or not), then the user's pins. Counter-clockwise from 12
    /// o'clock: Trash, Notchy, the Clipboard, the pills' mascots in the tab's order, then
    /// the Dock's folders — so Trash sits just left of Finder, as it sits at
    /// the Dock's end, and Notchy's own stand beside it. Running apps the Dock
    /// does not keep fill the slots in between, in the order they were
    /// launched. Past `maxSlots`, the last free slot becomes "+n".
    static func compose(dock: [DockApp], folders: [DockFolder], running: [RunningAppInfo],
                        pins: [AppRingPin], hidden: Set<String>, options: Options,
                        titles: Titles = Titles(), mascots: [AppRingMascot] = []) -> AppRingComposition {
        var byID: [String: RunningAppInfo] = [:]
        for r in running where byID[r.bundleID] == nil { byID[r.bundleID] = r }
        var seen = Set<String>()

        func app(_ id: String, path: String?, title: String, group: AppRingItem.Group) -> AppRingItem {
            let r = byID[id]
            return AppRingItem(id: id, kind: .app, title: title, path: path ?? r?.path,
                               bundleID: id, group: group,
                               isRunning: r != nil, isFrontmost: r?.isActive ?? false,
                               isHidden: r?.isHidden ?? false)
        }

        var start: [AppRingItem] = []
        // Finder is the one fixed point: always there, always at 12 o'clock.
        start.append(app(finderID, path: finderPath, title: byID[finderID]?.title ?? titles.finder, group: .start))
        seen.insert(finderID)
        if options.showDock {
            for d in dock {
                let id = d.bundleID ?? d.path
                guard !seen.contains(id), !hidden.contains(id) else { continue }
                start.append(app(id, path: d.path, title: d.label, group: .start))
                seen.insert(id)
            }
        }
        for p in pins where p.kind == "app" {
            guard !seen.contains(p.id), !hidden.contains(p.id) else { continue }
            start.append(app(p.id, path: p.path, title: p.title, group: .start))
            seen.insert(p.id)
        }

        var middle: [AppRingItem] = []
        if options.showOtherApps {
            for r in running {
                guard !seen.contains(r.bundleID), !hidden.contains(r.bundleID) else { continue }
                middle.append(app(r.bundleID, path: r.path, title: r.title, group: .middle))
                seen.insert(r.bundleID)
            }
        }

        var end: [AppRingItem] = []
        if options.showDockFolders {
            for f in folders where !hidden.contains(folderID(f.path)) {
                end.append(AppRingItem(id: folderID(f.path), kind: .folder, title: f.label,
                                       path: f.path, bundleID: nil, group: .end))
            }
        }
        if options.showMascots {
            // Reversed: the end group fills towards 12 o'clock, and the first
            // mascot belongs next to Notchy, the rest walking away from it.
            // Trash and Notchy keep their slots whatever is switched on.
            for m in mascots.reversed() where !hidden.contains(AppRingMascots.itemID(m.pillID)) {
                end.append(AppRingItem(id: AppRingMascots.itemID(m.pillID), kind: .mascot, title: m.title,
                                       path: nil, bundleID: nil, group: .end))
            }
        }
        // Next to Notchy, on the mascots' side: one of Notchy's own, and
        // Trash and Notchy keep the slots a flick has learned.
        if options.showClipboard && !hidden.contains(clipboardID) {
            end.append(AppRingItem(id: clipboardID, kind: .clipboard, title: titles.clipboard,
                                   path: nil, bundleID: nil, group: .end))
        }
        if options.showNotchy {
            end.append(AppRingItem(id: notchyID, kind: .notchy, title: titles.notchy,
                                   path: nil, bundleID: nil, group: .end))
        }
        if options.showTrash {
            end.append(AppRingItem(id: trashID, kind: .trash, title: titles.trash,
                                   path: nil, bundleID: nil, group: .end))
        }

        // Too many: "+n" takes the last free slot and stands for the rest.
        var overflow: [AppRingItem] = []
        if start.count + middle.count + end.count > AppRingCatalog.maxSlots {
            let cap = AppRingCatalog.maxSlots - 1
            if end.count > cap { end = Array(end.suffix(cap)) }
            let room = cap - end.count
            if start.count > room {
                overflow = Array(start[room...]) + middle
                start = Array(start[..<room])
                middle = []
            } else {
                let fit = room - start.count
                overflow = Array(middle[fit...])
                middle = Array(middle[..<fit])
            }
            middle.append(AppRingItem(id: moreID, kind: .more, title: "+\(overflow.count)",
                                      path: nil, bundleID: nil, group: .middle, count: overflow.count))
        }

        let total = start.count + middle.count + end.count
        let tier = AppRingGeometry.tier(for: total)
        var slots = [AppRingItem?](repeating: nil, count: tier)
        for (k, it) in start.enumerated() { slots[k] = it }
        for (k, it) in end.enumerated() { slots[tier - end.count + k] = it }
        var m = start.count
        for it in middle {
            while m < tier, slots[m] != nil { m += 1 }
            guard m < tier else { break }
            slots[m] = it
            m += 1
        }
        return AppRingComposition(tier: tier, slots: slots, overflow: overflow, endCount: end.count)
    }
}
