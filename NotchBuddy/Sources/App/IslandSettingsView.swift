import SwiftUI

/// Everything about the island itself, in one place.
///
/// Four tabs rather than four sidebar rows: they are all the same object seen
/// from different angles, and the sidebar is already six rows long. The tab is
/// remembered, so coming back lands where you left.
struct IslandSettingsView: View {
    @ObservedObject var state: AppState
    @AppStorage("islandTab") private var tab: String = Tab.layout.rawValue

    enum Tab: String, CaseIterable, Identifiable {
        case layout, content, activity, behavior
        var id: String { rawValue }
        var title: String {
            switch self {
            case .layout:   return "Layout"
            case .content:  return "Content"
            case .activity: return "Activity"
            case .behavior: return "Behavior"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { Text(loc: $0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch Tab(rawValue: tab) ?? .layout {
            case .layout:   layoutTab
            case .content:  contentTab
            case .activity: activityTab
            case .behavior: behaviorTab
            }
        }
    }

    // MARK: – Layout

    @ViewBuilder private var layoutTab: some View {
        GroupBox("Buttons around the island") {
            VStack(alignment: .leading, spacing: 10) {
                Text(loc: "Anything here sits on the island's border, so one click opens it "
                     + "without opening the island first.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                IslandRingEditor(state: state)
            }
            .padding(6)
        }

        GroupBox("Big screen") {
            VStack(alignment: .leading, spacing: 10) {
                Text(loc: "How large the island gets for views that are a screen rather than a "
                     + "card — an agenda, say. Views that are cards keep the size they "
                     + "were designed against.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                sizeRow("Width", $state.largeIslandWidth,
                        AppState.largeWidthRange, IslandConst.defaultLargeSize.width)
                sizeRow("Height", $state.largeIslandHeight,
                        AppState.largeHeightRange, IslandConst.defaultLargeSize.height)
            }
            .padding(6)
        }

        GroupBox("Message light") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Light up when a message arrives", isOn: $state.messageLight)

                Text(loc: "A blue light runs around the island and along the whole edge of the "
                     + "screen it is on when a Mattermost or Ato message opens it, and turns "
                     + "green once you answer. Closed without an answer, it blinks twice and "
                     + "goes out. It also blinks while you hold the island to move it. It "
                     + "works on its own or together with the Christmas snow.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                #if DEBUG
                HStack(spacing: 8) {
                    Button { MessageLightRehearsal.arrive(.ato) } label: { Text(verbatim: "TESTE: receber do Ato") }
                    Button { MessageLightRehearsal.arrive(.mattermost) } label: {
                        Text(verbatim: "TESTE: receber do Mattermost")
                    }
                }
                .controlSize(.small)
                #endif
            }
            .padding(6)
        }

        if NewYearRules.seasonOpen(Date()) {
            GroupBox("New Year") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Countdown and fireworks at the turn of the year", isOn: $state.newYearShow)
                    #if DEBUG
                    Button { NewYear.shared.rehearse() } label: { Text(verbatim: "TESTE: ver a virada") }
                        .controlSize(.small)
                    #endif
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }
        }

        // Only while it is on offer: a switch for something that is not
        // there in March is a switch that appears to do nothing.
        if IslandSnowLayer.seasonOpen() {
            GroupBox("Christmas") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Snow on the island", isOn: $state.islandSnow)

                    Text(loc: "A little snow falls faintly behind what the island shows and "
                         + "settles along its bottom edge until January 6. It gets deeper "
                         + "while the island is open, and the pointer sweeps it aside. It "
                         + "never takes a click.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Toggle("Christmas music when Notchy starts", isOn: $state.christmasMusic)

                    Text(loc: "Notchy plays its Christmas music as it says hello, until "
                         + "January 6. The Christmas album on the left of the player plays "
                         + "it again after anything else, whichever way this is set.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(6)
            }
        }
    }

    /// Off takes the designed size; on reveals a slider. The shape the rest of
    /// Settings already uses for a measured-or-chosen number.
    @ViewBuilder
    private func sizeRow(_ title: String, _ value: Binding<CGFloat?>,
                         _ range: ClosedRange<CGFloat>, _ fallback: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Toggle(LocalizedStringKey(title), isOn: Binding(
                    get: { value.wrappedValue != nil },
                    set: { value.wrappedValue = $0 ? fallback : nil }
                ))
                Spacer()
                Text(value.wrappedValue.map { "\(Int($0)) pt" } ?? "\(Int(fallback)) pt")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }
            if let v = value.wrappedValue {
                Slider(value: Binding(get: { v }, set: { value.wrappedValue = $0 }),
                       in: range, step: 10)
            }
        }
    }

    // MARK: – Content

    @ViewBuilder private var contentTab: some View {
        GroupBox("What the island carries") {
            VStack(alignment: .leading, spacing: 8) {
                Text(loc: "Which pills are on. A pill does not have to be on to have a button — "
                     + "a button opens its app or its dashboard either way — but only the ones "
                     + "that are on report what they are doing.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Set these under Active pills.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .padding(6)
        }

        #if !APPSTORE
        GroupBox("Now Playing") {
            VStack(alignment: .leading, spacing: 8) {
                Text(loc: "How far the player's two round buttons jump. They are set apart "
                     + "because they are usually wanted apart — a longer jump forward "
                     + "clears an ad, a shorter one back catches what you missed.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                skipRow("Skip back", $state.skipBackSeconds)
                skipRow("Skip forward", $state.skipForwardSeconds)
                Text(loc: "The number is drawn on the button. 5, 10, 15, 30, 45, 60, 75 and 90 "
                     + "get the system's own numbered dial; any other value is written onto "
                     + "a plain one.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        }
        #endif
    }

    @ViewBuilder
    private func skipRow(_ title: String, _ value: Binding<Int>) -> some View {
        Stepper(value: value, in: AppState.skipSecondsRange) {
            HStack {
                Text(loc: title)
                Spacer()
                Text("\(value.wrappedValue) s")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }
        }
    }

    // MARK: – Activity

    @ViewBuilder private var activityTab: some View {
        GroupBox("What it shows by itself") {
            VStack(alignment: .leading, spacing: 8) {
                Text(loc: "Home, auto-close and how long it waits before it decides you have gone — "
                     + "these still live under General for now.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        }
    }

    // MARK: – Behavior

    @ViewBuilder private var behaviorTab: some View {
        GroupBox("Where Notchy sits") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("", selection: displayMode) {
                    Text("Follow the pointer").tag(IslandDisplays.Mode.cursor)
                    Text("Every display").tag(IslandDisplays.Mode.all)
                    Text("Main display").tag(IslandDisplays.Mode.main)
                    Text("Custom").tag(IslandDisplays.Mode.custom)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(loc: Self.hint(for: state.islandDisplayMode))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                IslandDisplayMapView(state: state)

                if state.islandDisplayMode == .custom && remembered > 0 {
                    Text(remembered == 1
                         ? "1 selected display is not connected right now — the choice is kept for when it is back."
                         : "\(remembered) selected displays are not connected right now — the choice is kept for when it is back.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(loc: "Drag the open island by the middle of its top edge — the notch, on a MacBook — "
                     + "and put it anywhere. Let go on a lit spot to snap there, against a side to dock "
                     + "it there as a tab, or anywhere else to leave it there. Each display keeps its own spot.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Spacer()
                    Button("Reset positions") { state.resetPositions() }
                        .disabled(state.islandPositions.isEmpty)
                }
            }
            .padding(6)
        }

        GroupBox("Side tab") {
            VStack(alignment: .leading, spacing: 10) {
                Text(loc: "Docked to a side of the screen, Notchy rests as a tab: Mochi on top, "
                     + "then what is pinned here, then a + that pins more. Resting the pointer "
                     + "on it opens nothing — click Mochi for the card, a button for its view.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("Show every character on the tab", isOn: $state.tabShowsAllCharacters)

                HStack {
                    Text("Character on the tab")
                    Spacer()
                    Picker("", selection: $state.tabCharacter) {
                        Text("Automatic").tag(AppState.tabCharacterAutomatic)
                        ForEach(PillCatalog.available, id: \.id) { def in
                            Text(loc: def.name).tag(def.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                IslandTabPinnedEditor(state: state)
            }
            .padding(6)
        }

        GroupBox("Opening") {
            VStack(alignment: .leading, spacing: 8) {
                Text(loc: "How tall it rests and the shortcut that calls it still live under General for now.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        }
    }

    /// The mode, through a binding that starts Custom from the display the
    /// island is on: Custom with nothing ticked would be the main display
    /// alone, which is not what anyone choosing "Custom" just asked for.
    private var displayMode: Binding<IslandDisplays.Mode> {
        Binding(
            get: { state.islandDisplayMode },
            set: { mode in
                if mode == .custom, state.displaySelection.isEmpty,
                   let key = AppDelegate.shared?.islandController?.currentScreenKey
                        ?? IslandDisplays.attached().first?.key {
                    state.displaySelection = [key]
                }
                state.islandDisplayMode = mode
            })
    }

    /// Ticked displays that are not plugged in right now. Their keys are kept,
    /// so unplugging a monitor and plugging it back in does not lose the choice.
    private var remembered: Int {
        let keys = IslandDisplays.attached().map(\.key)
        return state.displaySelection.filter { entry in
            !keys.contains { IslandDisplays.matches(entry: entry, key: $0) }
        }.count
    }

    /// One line on what each mode does.
    static func hint(for mode: IslandDisplays.Mode) -> String {
        switch mode {
        case .cursor:
            return "Notchy is on the display your pointer is on, at the spot that display keeps."
        case .all:
            return "Notchy rests on every display, and opens on the one your pointer is on."
        case .main:
            return "Notchy stays on the main display, whichever one your pointer is on."
        case .custom:
            return "Notchy rests on each display ticked on the map. Click a display to tick it."
        }
    }
}

/// Arranging the ring.
///
/// A list rather than a drag-and-drop miniature: it is keyboard-reachable, it
/// is the thing a drag would have to fall back to anyway, and it makes the
/// feature usable without a gesture to get wrong.
struct IslandRingEditor: View {
    @ObservedObject var state: AppState

    private var buttons: [IslandEdgeButton] { state.edgeButtons.filter { !IslandEdgeAction.isMissing($0.action) } }

    private var unusedActions: [IslandEdgeAction] {
        let taken = Set(buttons.map(\.action))
        return IslandEdgeAction.allCases.filter { $0.isOffered && !taken.contains($0.rawValue) }
    }

    private var unused: [PillDefinition] {
        let taken = Set(buttons.map(\.action))
        return PillCatalog.available.filter { !taken.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if buttons.isEmpty {
                Text("No buttons yet.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            ForEach(buttons) { button in
                row(button)
            }

            if !unused.isEmpty || !unusedActions.isEmpty {
                Menu {
                    ForEach(unusedActions) { a in
                        Button(a.title) { add(a.rawValue) }
                    }
                    if !unused.isEmpty && !unusedActions.isEmpty { Divider() }
                    ForEach(unused, id: \.id) { def in
                        Button(L(key: def.name)) { add(def.id) }
                    }
                } label: {
                    Label("Add a button", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .padding(.top, 2)
            }
        }
    }

    private func row(_ button: IslandEdgeButton) -> some View {
        let def = PillCatalog.definition(for: button.action)
        let act = IslandEdgeAction(rawValue: button.action)
        return HStack(spacing: 8) {
            Circle()
                .fill(Color(hex: def?.color ?? act?.colorHex ?? "#8E939C"))
                .frame(width: 10, height: 10)
            if let logo = def?.logo {
                // The one row in this list that is not a grey glyph: `.secondary`
                // is the convention here and a drawn mark cannot take it, so
                // this one carries its own colours — which the dot to its left
                // already does. Simplified for the reason it is on the island:
                // at 13 pt, only the plainest form of a mark still reads.
                logo.view(side: 13, detail: .simplified)
                    .frame(width: 16)
            } else {
                IslandButtonRowIcon(symbol: def?.icon ?? act?.icon ?? "circle.fill", action: act)
            }
            Text(loc: def?.name ?? act?.title ?? button.action)
                .font(.system(size: 12))
            Spacer()
            Picker("", selection: sideBinding(button)) {
                ForEach(IslandEdgeSide.allCases, id: \.self) { side in
                    Text(loc: side.rawValue.capitalized).tag(side)
                }
            }
            .labelsHidden()
            .frame(width: 92)
            Button {
                move(button, by: -1)
            } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless)
            Button {
                move(button, by: 1)
            } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless)
            Button {
                write(buttons.filter { $0.id != button.id })
            } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
        }
    }

    private func sideBinding(_ button: IslandEdgeButton) -> Binding<IslandEdgeSide> {
        Binding(
            get: { button.side },
            set: { side in
                write(buttons.map { $0.id == button.id ? IslandEdgeButton($0.action, side) : $0 })
            }
        )
    }

    private func add(_ id: String) {
        // Whichever side has fewer, so a ring fills out evenly without asking.
        let left = IslandEdgeLayout.buttons(buttons, on: .left).count
        let right = IslandEdgeLayout.buttons(buttons, on: .right).count
        write(buttons + [IslandEdgeButton(id, left <= right ? .left : .right)])
    }

    /// Moves a button within its own side. Order inside a side is the order in
    /// the list, so this is a swap with the neighbour that shares its side.
    private func move(_ button: IslandEdgeButton, by delta: Int) {
        var list = buttons
        guard let i = list.firstIndex(where: { $0.id == button.id }) else { return }
        let neighbours = list.indices.filter { list[$0].side == button.side }
        guard let at = neighbours.firstIndex(of: i) else { return }
        let to = at + delta
        guard to >= 0, to < neighbours.count else { return }
        list.swapAt(i, neighbours[to])
        write(list)
    }

    private func write(_ list: [IslandEdgeButton]) {
        state.islandEdgeButtons = list + state.edgeButtons.filter { IslandEdgeAction.isMissing($0.action) }
    }
}

/// The grey glyph of a row, or Jarvis's radar: like the logos, it keeps its colours.
private struct IslandButtonRowIcon: View {
    let symbol: String
    let action: IslandEdgeAction?

    var body: some View {
        #if !APPSTORE
        if action == .jarvis {
            JarvisMark(side: 14).frame(width: 16)
        } else {
            glyph
        }
        #else
        glyph
        #endif
    }

    private var glyph: some View {
        Image(systemName: symbol)
            .font(.system(size: 11))
            .foregroundColor(.secondary)
            .frame(width: 16)
    }
}

/// Arranging what is pinned to the docked tab: the ring editor's list, without
/// a side to choose — a tab has one column. The "+" on the tab pins the same
/// things; this is where they are put in order, or taken off from a distance.
struct IslandTabPinnedEditor: View {
    @ObservedObject var state: AppState

    private var pinned: [String] { state.tabPinned.filter { !IslandEdgeAction.isMissing($0) } }

    private var unusedActions: [IslandEdgeAction] {
        let taken = Set(pinned)
        return IslandEdgeAction.allCases.filter { $0.isOffered && $0.pinsToTab && !taken.contains($0.rawValue) }
    }

    private var unused: [PillDefinition] {
        let taken = Set(pinned)
        return PillCatalog.available.filter { AppState.tabCanPin($0.id) && !taken.contains($0.id) }
    }

    /// Whether this button wears its mascot rather than its icon.
    private func mascot(_ action: String) -> Binding<Bool> {
        Binding(
            get: { state.tabMascots.contains(action) },
            set: { on in
                if on {
                    if !state.tabMascots.contains(action) { state.tabMascots.append(action) }
                } else {
                    state.tabMascots.removeAll { $0 == action }
                }
            })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if pinned.isEmpty {
                Text("Nothing pinned yet.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            ForEach(pinned, id: \.self) { action in
                row(action)
            }

            if !unused.isEmpty || !unusedActions.isEmpty {
                Menu {
                    ForEach(unusedActions) { a in
                        Button(a.title) { state.tabPinned.append(a.rawValue) }
                    }
                    if !unused.isEmpty && !unusedActions.isEmpty { Divider() }
                    ForEach(unused, id: \.id) { def in
                        Button(L(key: def.name)) { state.tabPinned.append(def.id) }
                    }
                } label: {
                    Label("Add a button", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .padding(.top, 2)
            }
        }
    }

    private func row(_ action: String) -> some View {
        let def = PillCatalog.definition(for: action)
        let act = IslandEdgeAction(rawValue: action)
        return HStack(spacing: 8) {
            Circle()
                .fill(Color(hex: def?.color ?? act?.colorHex ?? "#8E939C"))
                .frame(width: 10, height: 10)
            if let logo = def?.logo {
                logo.view(side: 13, detail: .simplified)
                    .frame(width: 16)
            } else {
                IslandButtonRowIcon(symbol: def?.icon ?? act?.icon ?? "circle.fill", action: act)
            }
            Text(loc: def?.name ?? act?.title ?? action)
                .font(.system(size: 12))
            Spacer()
            // Its icon, or its mascot: the pill's own Mochi, the timer's or
            // the site's in their colours, the water's glass. Settings, the
            // Agenda and the Clipboard have no mascot and no choice.
            if AppState.tabHasMascot(action) {
                Picker("", selection: mascot(action)) {
                    Text("Icon").tag(false)
                    Text("Mascot").tag(true)
                }
                .labelsHidden()
                .fixedSize()
            }
            Button {
                move(action, by: -1)
            } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless)
            Button {
                move(action, by: 1)
            } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless)
            Button {
                state.tabPinned.removeAll { $0 == action }
            } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
        }
    }

    private func move(_ action: String, by delta: Int) {
        var list = pinned
        guard let i = list.firstIndex(of: action) else { return }
        let to = i + delta
        guard to >= 0, to < list.count else { return }
        list.swapAt(i, to)
        state.tabPinned = list + state.tabPinned.filter { IslandEdgeAction.isMissing($0) }
    }
}
