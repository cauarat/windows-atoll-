import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings › Radial menu: how the ring opens, what is on it, how it looks.
struct AppRingSettingsView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var prefs = AppRingPreferences.shared
    @ObservedObject private var trust = AppRingCoordinator.shared.trust
    @ObservedObject private var coordinator = AppRingCoordinator.shared
    /// Screen Recording, as of the last look.
    @State private var previewsAllowed = AppRingThumbnails.allowed
    /// Whether each browser on this Mac lets Notchy read its tabs.
    @State private var tabAccess: [String: AppRingBrowserTabs.Permission] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Use the radial menu", isOn: $prefs.enabled)
                    #if APPSTORE
                    Text("Press the middle mouse button — or ⌥Space — to open your apps in a ring around the pointer. Flick toward one and let go, or click quickly and choose with a second click.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    #else
                    Text("Press the middle mouse button, click or tap with three fingers, or press ⌥Space to open your apps in a ring around the pointer. Flick toward one and let go, or click quickly and choose with a second click.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    #endif
                    if prefs.enabled { permissionRow }
                }
                .padding(6)
            }

            GroupBox("Open it with") {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Middle button", isOn: $prefs.middleButton)
                        if prefs.middleButton { passThroughRow.padding(.leading, 20) }
                    }
                    HStack(spacing: 10) {
                        Text("Side button").frame(width: 130, alignment: .leading)
                        Picker("", selection: $prefs.sideButton) {
                            ForEach(AppRingSideButton.allCases, id: \.self) { Text(loc: $0.title).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    #if !APPSTORE
                    trackpadRow
                    #endif
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Toggle("Keyboard shortcut", isOn: $prefs.shortcutEnabled)
                                .frame(width: 150, alignment: .leading)
                            ShortcutRecorderButton(flags: $prefs.shortcutFlags, code: $prefs.shortcutCode)
                                .disabled(!prefs.shortcutEnabled)
                        }
                        if prefs.shortcutEnabled && !CloseHotKey.isAllowed(flags: prefs.shortcutFlags) {
                            Text("Shortcuts with only ⌥ use Accessibility and do not work while a password field is active.")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if coordinator.shortcutTaken {
                            Text("Another app already uses this shortcut.")
                                .font(.system(size: 11))
                                .foregroundColor(Color(hex: "#F5A524"))
                        }
                    }
                    Toggle("Press twice to go back to the previous app", isOn: $prefs.doublePress)
                }
                .padding(6)
            }

            GroupBox("On the ring") {
                VStack(alignment: .leading, spacing: 12) {
                    LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading),
                                        GridItem(.flexible(), alignment: .leading),
                                        GridItem(.flexible(), alignment: .leading)],
                              alignment: .leading, spacing: 8) {
                        Toggle("Dock apps", isOn: $prefs.showDock)
                        Toggle("Other open apps", isOn: $prefs.showOtherApps)
                        Toggle("Dock folders", isOn: $prefs.showDockFolders)
                        Toggle("Trash", isOn: $prefs.showTrash)
                        Toggle(isOn: $prefs.showNotchy) { Text(verbatim: "Notchy") }
                        Toggle("Clipboard", isOn: $prefs.showClipboard)
                        #if !APPSTORE
                        Toggle("Mascots", isOn: $prefs.showMascots)
                        #endif
                    }
                    pinsSection
                    hiddenSection
                }
                .padding(6)
            }

            GroupBox("Windows") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Show each app's windows", isOn: $prefs.showWindows)
                    note("A number on each open app says how many windows it has. Rest the pointer on an app to see its windows, and choose one to bring it forward.")
                    if prefs.showWindows {
                        previewsRow
                        Toggle("Show browser tabs", isOn: $prefs.browserTabs)
                        if prefs.browserTabs { browsersSection.padding(.leading, 20) }
                        note("Only the windows of the current Space are counted. A browser's tabs are counted wherever its windows are.")
                    }
                }
                .padding(6)
            }

            GroupBox("In the Notchy slot") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("From 1 to 9 actions. One that is unavailable greys out in place, so the same flick keeps meaning the same thing.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(prefs.notchyActions.enumerated()), id: \.offset) { i, action in
                        actionRow(i, action)
                    }
                    if prefs.notchyActions.count < AppRingCatalog.notchyActionsMax {
                        Menu {
                            ForEach(RadialAction.allCases) { a in
                                Button { prefs.notchyActions.append(a) } label: { Text(loc: a.title) }
                            }
                        } label: { Label("Add", systemImage: "plus") }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .padding(.top, 2)
                    }
                }
                .padding(6)
            }

            GroupBox("Look") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Text("Style").frame(width: 130, alignment: .leading)
                        Picker("", selection: $prefs.look) {
                            ForEach(AppRingLook.allCases, id: \.self) { Text(loc: $0.title).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .fixedSize()
                    }
                    HStack(spacing: 10) {
                        Text("Accent colour").frame(width: 130, alignment: .leading)
                        HStack(spacing: 8) {
                            ForEach(AppRingAccent.allCases, id: \.self) { accentSwatch($0) }
                        }
                    }
                    Toggle("Haptic feedback as you aim", isOn: $prefs.haptics)
                }
                .padding(6)
            }

            Button("Show the ring") { AppRingCoordinator.shared.showFromMenu() }
                .disabled(!prefs.enabled)
        }
        .onAppear { trust.settingsVisible = true }
        .onDisappear { trust.settingsVisible = false }
        // Once a second, and only while this pane is on screen: the switch in
        // System Settings has no notification of its own worth trusting, and
        // neither do three-finger drag and Look up.
        .task {
            while !Task.isCancelled {
                trust.recheck()
                coordinator.recheckTrackpad()
                recheckWindowAccess()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        // Asked only when the user turns the ring on — never at launch, where
        // the prompt (shown once per app identity) would be spent on somebody
        // who never wanted the ring. On the stack itself, which is always
        // there: the old wheel hung this off a row that only appeared once the
        // box was ticked, so it never ran.
        .onChange(of: prefs.enabled) { _, on in
            if on && !trust.isTrusted { AccessibilityTrust.requestAndOpenSettings() }
        }
    }

    // MARK: Rows

    @ViewBuilder private var permissionRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(Color(hex: trust.trust == .granted ? "#34D399" : "#F5A524"))
                .frame(width: 8, height: 8)
                .padding(.top, 3)
            Group {
                switch trust.trust {
                case .granted:
                    Text("Accessibility granted.")
                case .missing:
                    Text("Notchy needs Accessibility to keep the middle click from reaching the app under the pointer, and to bring apps forward.")
                case .stale:
                    Text("Accessibility is on, but macOS refuses it after the update. Switch Notchy off and on again in the list.")
                }
            }
            .font(.system(size: 11))
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if trust.trust != .granted {
                Button("Open Settings") { AccessibilityTrust.requestAndOpenSettings() }
                    .font(.system(size: 11))
            }
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Screen Recording: what turns a window's card into its picture.
    private var previewsRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(Color(hex: previewsAllowed ? "#34D399" : "#F5A524"))
                .frame(width: 8, height: 8)
                .padding(.top, 3)
            Group {
                if previewsAllowed {
                    Text("Screen Recording granted: windows show as previews.")
                } else {
                    Text("Previews of the windows need Screen Recording. Without it, each window shows as a card with its title.")
                }
            }
            .font(.system(size: 11))
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if !previewsAllowed {
                Button("Open Settings") { AppRingThumbnails.request() }
                    .font(.system(size: 11))
            }
        }
    }

    /// The browsers on this Mac that can tell their tabs, and whether each
    /// lets Notchy ask. macOS asks once per browser, and only while it runs.
    private var browsersSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            note("Browsers that allow it count and show their tabs instead of their windows. macOS asks once for each browser.")
            ForEach(Self.installedBrowsers, id: \.self) { id in
                HStack(spacing: 8) {
                    appIcon(id: id)
                    Text(verbatim: Self.appName(id)).font(.system(size: 12))
                    Spacer()
                    browserStatus(id)
                }
            }
        }
    }

    @ViewBuilder private func browserStatus(_ id: String) -> some View {
        switch tabAccess[id] {
        case .granted:
            Text("Allowed").font(.system(size: 11)).foregroundColor(Color(hex: "#34D399"))
        case .denied:
            HStack(spacing: 6) {
                Text("Not allowed").font(.system(size: 11)).foregroundColor(.secondary)
                Button("Open Settings") { Self.openAutomationSettings() }.font(.system(size: 11))
            }
        case .notAsked:
            HStack(spacing: 6) {
                Text("Not asked yet").font(.system(size: 11)).foregroundColor(.secondary)
                Button("Allow") {
                    AppRingBrowserTabs.shared.ask(bundleID: id) { answer in tabAccess[id] = answer }
                }
                .font(.system(size: 11))
            }
        case .notRunning, nil:
            Text("Open it to allow its tabs").font(.system(size: 11)).foregroundColor(.secondary)
        }
    }

    private func recheckWindowAccess() {
        previewsAllowed = AppRingThumbnails.allowed
        guard prefs.enabled, prefs.showWindows, prefs.browserTabs else { return }
        AppRingBrowserTabs.shared.check(Self.installedBrowsers) { tabAccess = $0 }
    }

    static var installedBrowsers: [String] {
        AppRingWindows.browsers.keys
            .filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
            .sorted { appName($0).localizedStandardCompare(appName($1)) == .orderedAscending }
    }

    static func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    #if !APPSTORE
    /// Three fingers, and what macOS's own three-finger gestures leave of them.
    private var trackpadRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("Trackpad").frame(width: 130, alignment: .leading)
                Picker("", selection: $prefs.trackpad) {
                    ForEach(AppRingTrackpad.allCases, id: \.self) { Text(loc: $0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            if prefs.enabled && prefs.trackpad != .off {
                trackpadNotes.padding(.leading, 140)
            }
        }
    }

    @ViewBuilder private var trackpadNotes: some View {
        let plan = coordinator.trackpadPlan
        if !plan.hasTrackpad {
            note("No trackpad is connected.")
        }
        if plan.clickYieldsToDrag {
            VStack(alignment: .leading, spacing: 4) {
                if plan.listensForTaps {
                    warning("Three-finger drag is on, so clicking with three fingers drags. A three-finger tap still opens the ring.")
                } else {
                    warning("Three-finger drag is on, so clicking with three fingers drags instead of opening the ring.")
                }
                Button("Open Trackpad Options") { AppRingSystemTrackpad.openPointerControlSettings() }
                    .font(.system(size: 11))
            }
        }
        if plan.tapAlsoLooksUp {
            VStack(alignment: .leading, spacing: 4) {
                warning("Look up is set to a three-finger tap too, so a tap also looks up what is under the pointer.")
                Button("Open Trackpad Settings") { AppRingSystemTrackpad.openTrackpadSettings() }
                    .font(.system(size: 11))
            }
        }
    }


    private func warning(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundColor(Color(hex: "#F5A524"))
            .fixedSize(horizontal: false, vertical: true)
    }
    #endif

    private var passThroughRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("Let the middle click through in:")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                if prefs.passThrough.isEmpty {
                    Text("no app").font(.system(size: 11))
                }
                addAppMenu { id, _, _ in
                    if !prefs.passThrough.contains(id) { prefs.passThrough.append(id) }
                }
            }
            ForEach(prefs.passThrough, id: \.self) { id in
                HStack(spacing: 8) {
                    appIcon(id: id)
                    Text(verbatim: Self.appName(id)).font(.system(size: 12))
                    Button { prefs.passThrough.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Remove"))
                }
            }
        }
    }

    private var pinsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your apps").font(.system(size: 12, weight: .semibold))
            Text("They stay on the ring even when closed, after the Dock's apps.")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            ForEach(Array(prefs.pins.enumerated()), id: \.element.id) { i, pin in
                HStack(spacing: 8) {
                    appIcon(id: pin.id)
                    Text(verbatim: pin.title).font(.system(size: 13))
                    Spacer()
                    Button {
                        guard i > 0 else { return }
                        prefs.pins.swapAt(i, i - 1)
                    } label: { Image(systemName: "chevron.up") }
                        .buttonStyle(.borderless).disabled(i == 0)
                    Button {
                        guard i < prefs.pins.count - 1 else { return }
                        prefs.pins.swapAt(i, i + 1)
                    } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.borderless).disabled(i == prefs.pins.count - 1)
                    Button { prefs.unpin(id: pin.id) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Remove"))
                }
            }
            addAppMenu { id, path, title in prefs.pin(id: id, path: path, title: title) }
        }
    }

    @ViewBuilder private var hiddenSection: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("Hidden from the ring").font(.system(size: 12, weight: .semibold))
            if prefs.hidden.isEmpty {
                Text("None — use Remove from Ring in an item's menu.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
        }
        ForEach(prefs.hidden, id: \.self) { id in
            HStack(spacing: 8) {
                Text(verbatim: Self.displayName(hiddenID: id)).font(.system(size: 12))
                Button("Show again") { prefs.unhide(id: id) }
                    .font(.system(size: 11))
            }
        }
    }

    private func actionRow(_ i: Int, _ action: RadialAction) -> some View {
        HStack(spacing: 8) {
            Image(systemName: action.icon)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .frame(width: 16)
            Picker("", selection: Binding(
                get: { action },
                set: { prefs.notchyActions[i] = $0 }
            )) {
                ForEach(RadialAction.allCases) { Text(loc: $0.title).tag($0) }
            }
            .labelsHidden()
            Spacer()
            Button {
                guard i > 0 else { return }
                prefs.notchyActions.swapAt(i, i - 1)
            } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless).disabled(i == 0)
            Button {
                guard i < prefs.notchyActions.count - 1 else { return }
                prefs.notchyActions.swapAt(i, i + 1)
            } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless).disabled(i == prefs.notchyActions.count - 1)
            Button {
                guard prefs.notchyActions.count > AppRingCatalog.notchyActionsMin else { return }
                prefs.notchyActions.remove(at: i)
            } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
                .disabled(prefs.notchyActions.count <= AppRingCatalog.notchyActionsMin)
                .accessibilityLabel(Text("Remove"))
        }
    }

    private func accentSwatch(_ accent: AppRingAccent) -> some View {
        let on = prefs.accent == accent
        return Button { prefs.accent = accent } label: {
            Circle()
                .fill(accent.hex.map { Color(hex: $0) } ?? Color(nsColor: .controlAccentColor))
                .frame(width: 16, height: 16)
                .overlay(Circle().strokeBorder(Color.primary.opacity(on ? 0.9 : 0), lineWidth: 1.5).padding(-3))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(loc: accent.title))
    }

    /// "Add App…": the apps that are open now, or any app on disk.
    private func addAppMenu(_ add: @escaping (String, String?, String) -> Void) -> some View {
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
        return Menu {
            ForEach(running, id: \.processIdentifier) { app in
                Button {
                    if let id = app.bundleIdentifier {
                        add(id, app.bundleURL?.path, app.localizedName ?? id)
                    }
                } label: { Text(verbatim: app.localizedName ?? app.bundleIdentifier ?? "?") }
            }
            Divider()
            Button("Choose…") {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.application]
                panel.directoryURL = URL(fileURLWithPath: "/Applications")
                panel.canChooseDirectories = false
                guard panel.runModal() == .OK, let url = panel.url,
                      let id = Bundle(url: url)?.bundleIdentifier else { return }
                add(id, url.path, FileManager.default.displayName(atPath: url.path))
            }
        } label: { Label("Add App…", systemImage: "plus") }
            .menuStyle(.borderlessButton)
            .fixedSize()
    }

    private func appIcon(id: String) -> some View {
        let path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.path
        return Image(nsImage: path.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSImage())
            .resizable()
            .frame(width: 16, height: 16)
    }

    static func appName(_ id: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        return FileManager.default.displayName(atPath: url.path)
    }

    static func displayName(hiddenID id: String) -> String {
        if id.hasPrefix("folder:") { return (String(id.dropFirst(7)) as NSString).lastPathComponent }
        if let pill = AppRingMascots.pillID(ofItem: id) {
            return PillCatalog.definition(for: pill).map { L(key: $0.name) } ?? pill
        }
        return appName(id)
    }
}
