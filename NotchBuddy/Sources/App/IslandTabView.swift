import SwiftUI

/// What a docked tab holds under Mochi: the cue, the other characters, the
/// pinned buttons and the "+", one 34 pt slot each down the midline
/// (`IslandTabLayout`).
///
/// Draws only. The controller owns the clicks, as it does Mochi's — a slot is
/// where `tabClick` says it is — so nothing here takes a hit, and nothing
/// here opens on hover: a docked tab is a dock.
struct IslandTabContent: View {
    @ObservedObject var state: AppState
    @ObservedObject var hydration: HydrationStore
    /// Read so the cue is redrawn the moment the timer starts or stops.
    @ObservedObject private var timer = FocusTimer.shared
    /// A resting copy on another display: no pointer, so no hover.
    var passive = false

    /// The others sliding into line under a button on the move.
    private static let stepAside = Animation.spring(response: 0.25, dampingFraction: 0.8)

    var body: some View {
        let slots = state.tabSlots
        let disc = IslandTabLayout.disc
        let drag = state.tabDrag
        ZStack(alignment: .topLeading) {
            // Keyed by the slot, not its place: while a button is dragged the
            // others step aside, and once it is let go the column is the new
            // order — each view keeps its button, so only the one in hand
            // travels, and only to where it was dropped.
            ForEach(Array(slots.enumerated()), id: \.element.key) { i, slot in
                let lifted = drag?.from == i
                let c = IslandTabLayout.slotCenter(drag.map { IslandTabLayout.drawnIndex(i, drag: $0) } ?? i)
                slotView(slot, index: i)
                    .frame(width: disc, height: disc)
                    // The one in hand rides a little large, as a hovered disc
                    // does, over the others.
                    .scaleEffect(lifted ? IslandTabLayout.hoverScale : 1)
                    .zIndex(lifted ? 1 : 0)
                    .position(x: c.x, y: lifted ? (drag?.y ?? c.y) : c.y)
                    .animation(lifted ? nil : Self.stepAside, value: drag?.to)
            }
        }
        .frame(width: IslandTabLayout.width, height: IslandTabLayout.height(slots: slots.count),
               alignment: .topLeading)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func slotView(_ slot: IslandTabLayout.Slot, index i: Int) -> some View {
        let hovering = !passive && state.tabDrag == nil && state.tabHoverSlot == i
        let canvas = IslandTabLayout.disc / 0.6
        switch slot {
        case .mochi:
            // `BotPlacement` draws the focused character here, eyes and all. A
            // character chosen for the tab is another pill's, drawn the way the
            // bar's mini grid draws one, and Mochi fades out behind it.
            if state.tabCharacter != AppState.tabCharacterAutomatic {
                MiniBotCanvasView(task: state.tabTask(for: state.tabCharacter), eyeTrim: IslandTabLayout.eyeTrim)
                    .frame(width: canvas, height: canvas)
            }
        case .cue:
            // The timer, or the glass of water waiting for an answer: the
            // compact bar's own, in the slot under Mochi.
            if timer.isEngaged {
                CompactTimerBadge(narrow: true)
                    .frame(maxWidth: IslandTabLayout.width - 4)
            } else {
                CompactHydrationCue(level: hydration.level)
            }
        case .character(let id):
            MiniBotCanvasView(task: state.tabTask(for: id), eyeTrim: IslandTabLayout.eyeTrim)
                .frame(width: canvas, height: canvas)
        case .pinned(let action):
            pinnedView(action, hovering: hovering, canvas: canvas)
        case .add:
            ZStack {
                Circle().fill(Color.white.opacity(hovering ? 0.07 : 0))
                Image(systemName: "plus")
                    .font(.system(size: IslandTabLayout.plusGlyph, weight: .light))
                    .foregroundColor(Color(hex: "#8E939C"))
            }
            .animation(.easeInOut(duration: 0.15), value: hovering)
        }
    }

    /// A pinned button's disc — or Jarvis himself, who is somebody and stands
    /// in line with the other characters, with no disc round him.
    @ViewBuilder
    private func pinnedView(_ action: String, hovering: Bool, canvas: CGFloat) -> some View {
        #if !APPSTORE
        if action == IslandEdgeAction.jarvis.rawValue {
            JarvisTabMascot(size: canvas, eyeTrim: IslandTabLayout.eyeTrim)
                .frame(width: canvas, height: canvas)
                .scaleEffect(hovering ? IslandTabLayout.hoverScale : 1)
                .overlay(alignment: .bottom) { JarvisDots().offset(y: -3) }
        } else {
            pinnedDisc(action, hovering: hovering)
        }
        #else
        pinnedDisc(action, hovering: hovering)
        #endif
    }

    private func pinnedDisc(_ action: String, hovering: Bool) -> some View {
        let mascot = pinnedMascot(action)
        return IslandEdgeDisc(action: action, hovering: hovering, character: mascot?.task, water: mascot?.water)
    }

    /// The mascot a pinned button wears, when Settings says so for it: the
    /// pill's own Mochi in its colour, the timer's or the site's, or — with
    /// today's level — the water's glass.
    private func pinnedMascot(_ action: String) -> (task: AgentTask, water: Double?)? {
        guard state.tabMascots.contains(action), AppState.tabHasMascot(action) else { return nil }
        let water = action == IslandEdgeAction.hydration.rawValue ? hydration.level : nil
        return (state.tabTask(for: action), water)
    }
}

/// The card the "+" opens: everything the tab can hold, a row each, with a
/// tick for what is on it. Island-styled and drawn here rather than an
/// `NSMenu`, so the Windows and Linux tab can draw the same card.
///
/// Three groups, in the order the column is built: what the tab is made of —
/// Mochi, the cue, the other characters — then the built-ins, then the pills.
/// Untick a row and the slot goes, which is what a right-click on it does;
/// tick it and it comes back where the order left it.
struct IslandTabPickerView: View {
    @ObservedObject var state: AppState
    /// Read only to redraw: the Agenda's row comes and goes with this switch,
    /// and `isAvailable` reads it from Defaults, which publishes nothing.
    @AppStorage(AgendaSettings.enabledKey) private var agendaEnabled = false
    @State private var hoveringRow: String? = nil

    /// The rows, in the order the ring's "Add a button" menu offers them.
    static var builtIns: [IslandEdgeAction] { IslandEdgeAction.allCases.filter { $0.isAvailable && $0.pinsToTab } }
    static var pills: [PillDefinition] { PillCatalog.available.filter { AppState.tabCanPin($0.id) } }

    /// What the tab is made of, by slot key: Mochi, the cue, and every other
    /// character the column can hold — the slots a right-click takes off and
    /// this card puts back. The "+" is not one of them: it is the way back.
    static func ownRows(_ state: AppState) -> [IslandTabLayout.Slot] {
        var rows: [IslandTabLayout.Slot] = [.mochi, .cue]
        rows += state.tabCharacterIDs.prefix(IslandTabLayout.maxCharacters)
            .map(IslandTabLayout.Slot.character)
        return rows
    }

    /// How big the card is for the rows it has today: what the layout places
    /// and the controller's click-through reads.
    static func size(_ state: AppState) -> CGSize {
        IslandTabLayout.pickerSize(rows: ownRows(state).count + builtIns.count + pills.count, dividers: 2)
    }

    var body: some View {
        let _ = agendaEnabled
        VStack(alignment: .leading, spacing: 0) {
            Text("On the tab")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color(hex: "#F5F6F8").opacity(0.55))
                .frame(height: IslandTabLayout.pickerHeader)
                .padding(.horizontal, 8)
            ForEach(Self.ownRows(state), id: \.key) { slot in ownRow(slot) }
            divider
            ForEach(Self.builtIns) { a in row(a.rawValue) }
            divider
            ForEach(Self.pills, id: \.id) { def in row(def.id) }
        }
        .padding(IslandTabLayout.pickerInset)
        .frame(width: IslandTabLayout.pickerWidth, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: "#141518")))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.035), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 20, y: 8)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.06))
            .frame(height: 1)
            .padding(.vertical, (IslandTabLayout.pickerDivider - 1) / 2)
            .padding(.horizontal, 8)
    }

    /// What the tab is made of: a character draws his own face, the cue the
    /// clock it shares with the glass.
    private func ownRow(_ slot: IslandTabLayout.Slot) -> some View {
        let key = slot.key
        return shell(key: key, on: !state.tabHidden.contains(key),
                     title: Self.ownTitle(slot, state: state)) {
            Group {
                switch slot {
                case .cue:
                    Image(systemName: IslandEdgeAction.timer.icon)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Color(hex: IslandEdgeAction.timer.colorHex))
                default:
                    MiniBotCanvasView(task: state.tabTask(for: Self.ownCharacterID(slot, state: state)))
                        .frame(width: 16 / 0.6, height: 16 / 0.6)
                }
            }
            // The canvas is wider than the body it draws — the engine fills
            // 60 % of it — so it is cut back to the row's 16, as the disc
            // cuts a worn character back to its own.
            .frame(width: 16, height: 16)
            .clipped()
        } tap: {
            if state.tabHidden.contains(key) { state.showTabSlot(key: key) } else { state.hideTabSlot(slot) }
        }
    }

    /// What a row of the first group is called: Mochi by the character he is
    /// wearing, the cue by what takes its slot.
    static func ownTitle(_ slot: IslandTabLayout.Slot, state: AppState) -> String {
        switch slot {
        case .cue: return "Timer and water"
        case .character(let id): return state.tabTask(for: id).name
        default:
            return state.tabCharacter == AppState.tabCharacterAutomatic
                ? "Mochi" : state.tabTask(for: state.tabCharacter).name
        }
    }

    /// Whose face a row of the first group draws.
    private static func ownCharacterID(_ slot: IslandTabLayout.Slot, state: AppState) -> String {
        if case .character(let id) = slot { return id }
        return state.tabCharacter == AppState.tabCharacterAutomatic
            ? (state.focusTask?.id ?? PillCatalog.claudeCodeID) : state.tabCharacter
    }

    private func row(_ action: String) -> some View {
        shell(key: action, on: state.tabPinned.contains(action),
              title: IslandEdgeDisc.title(for: action)) {
            // The ring's disc, in miniature: the same mark the tab will show.
            // Jarvis is himself there, so he is here.
            pinnedMark(action)
                .frame(width: 16, height: 16)
        } tap: {
            toggle(action)
        }
    }

    @ViewBuilder
    private func pinnedMark(_ action: String) -> some View {
        #if !APPSTORE
        if action == IslandEdgeAction.jarvis.rawValue {
            JarvisTabMascot(size: 16 / 0.6)
        } else {
            IslandEdgeDisc(action: action).scaleEffect(16 / IslandEdgeLayout.diameter)
        }
        #else
        IslandEdgeDisc(action: action).scaleEffect(16 / IslandEdgeLayout.diameter)
        #endif
    }

    /// One row: its mark, its name, and the tick that says it is on the tab.
    private func shell<Mark: View>(key: String, on: Bool, title: String,
                                   @ViewBuilder mark: () -> Mark,
                                   tap: @escaping () -> Void) -> some View {
        let hovering = hoveringRow == key
        return Button(action: tap) {
            HStack(spacing: 10) {
                mark()
                Text(loc: title)
                    .font(.system(size: 12.5))
                    .foregroundColor(Color(hex: "#F5F6F8").opacity(0.85))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color(hex: "#F5F6F8"))
                    .opacity(on ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .frame(height: IslandTabLayout.pickerRow)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(hovering ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in
            if h { hoveringRow = key } else if hoveringRow == key { hoveringRow = nil }
        }
    }

    /// Pinned at the end, in the order of pinning; unpinned wherever it was.
    private func toggle(_ action: String) {
        if let i = state.tabPinned.firstIndex(of: action) {
            state.tabPinned.remove(at: i)
        } else {
            state.tabPinned.append(action)
        }
    }
}
