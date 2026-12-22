import AppKit

/// The island's right-click menu: the displays it can be on, there and then,
/// without opening Settings.
@MainActor
enum IslandDisplayMenu {
    /// While it is open nothing about the island moves: no hover opens it and
    /// no pointer over another display takes it there.
    private(set) static var isOpen = false

    /// Opens at the pointer, for the island on `screen`.
    static func show(for screen: NSScreen) {
        let menu = menu(for: screen)
        isOpen = true
        defer { isOpen = false }
        _ = menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private static func menu(for screen: NSScreen) -> NSMenu {
        let state = AppState.shared
        let attached = IslandDisplays.attached()
        let keys = attached.map(\.key)
        let here = IslandDisplays.key(for: screen)
        let labels = IslandDisplays.labels(for: attached.map { IslandDisplays.info(for: $0.screen) })
        let ticked = IslandDisplays.shown(keys: keys, mode: state.islandDisplayMode, selection: state.displaySelection)

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(.sectionHeader(title: L("Show Notchy on")))
        for (i, key) in keys.enumerated() {
            let item = AppRingMenuItem(title: labels[i]) {
                state.chooseDisplays(IslandDisplays.toggling(
                    key, mode: state.islandDisplayMode, selection: state.displaySelection, keys: keys))
            }
            item.state = ticked.contains(key) ? .on : .off
            // The last one stays: Mochi always has somewhere to be.
            item.isEnabled = !(ticked.contains(key) && ticked.count == 1)
            if key == here, keys.count > 1 { item.badge = NSMenuItemBadge(string: L("this display")) }
            menu.addItem(item)
        }
        menu.addItem(.separator())
        if keys.count > 1 {
            if let here {
                let only = AppRingMenuItem(title: L("Only on this display")) {
                    state.chooseDisplays((.custom, [here]))
                }
                only.state = ticked == [here] ? .on : .off
                menu.addItem(only)
            }
            let all = AppRingMenuItem(title: L("On every display")) {
                state.chooseDisplays((.all, state.displaySelection))
            }
            all.state = state.islandDisplayMode == .all ? .on : .off
            menu.addItem(all)
            let follow = AppRingMenuItem(title: L("Follow the pointer")) {
                state.chooseDisplays((.cursor, state.displaySelection))
            }
            follow.state = state.islandDisplayMode == .cursor ? .on : .off
            follow.badge = NSMenuItemBadge(string: L("1 Notchy"))
            menu.addItem(follow)
        } else {
            let alone = NSMenuItem(title: L("Connect another display to choose"), action: nil, keyEquivalent: "")
            alone.isEnabled = false
            menu.addItem(alone)
        }
        menu.addItem(.separator())
        menu.addItem(AppRingMenuItem(title: L("More display options…")) {
            UserDefaults.standard.set("behavior", forKey: "islandTab")
            NotificationCenter.default.post(name: .openFullSettings, object: "island")
        })
        return menu
    }
}
