import SwiftUI

/// The buttons around the island's border.
///
/// Drawn as a sibling of the island rather than inside it, because the island
/// clips its own content and these sit outside it. It takes the island's
/// animated size and positions everything from that, so one spring moves the
/// shape and the ring together — which is what makes them read as one object
/// instead of two that happen to agree.
struct IslandEdgeRingView: View {
    @ObservedObject var state: AppState
    let islandSize: CGSize
    /// Read only to redraw: the Agenda's disc comes and goes with this switch,
    /// and `drawnEdgeButtons` reads it from Defaults, which publishes nothing.
    @AppStorage(AgendaSettings.enabledKey) private var agendaEnabled = false

    var body: some View {
        let _ = agendaEnabled
        let buttons = IslandEdgeLayout.visible(state.drawnEdgeButtons,
                                               expanded: state.mode == .expanded)
        // Each on its own side, unless that side faces a bezel — the same
        // placement the controller's click-through reads, so what is drawn is
        // what can be clicked.
        let placed = state.islandPlacement.placed(buttons, islandSize: islandSize)
        let centers = IslandEdgeLayout.centers(placed, islandWidth: islandSize.width,
                                               islandHeight: islandSize.height)
        let items = zip(placed, centers).map { RingItem(id: $0.id, action: $0.button.action, center: $1) }
        ZStack(alignment: .topLeading) {
            ForEach(items) { item in
                IslandEdgeButtonView(action: item.action, state: state)
                    .position(x: item.center.x, y: item.center.y)
                    // Just behind the shape, so the ring unfurls from the
                    // island rather than arriving with it.
                    .transition(.scale(scale: 0.3).combined(with: .opacity))
            }
        }
        .frame(width: islandSize.width, height: islandSize.height, alignment: .topLeading)
        .allowsHitTesting(state.isEnabled)
        // Was the opening spring in both directions, so the buttons left on a
        // different curve from the edge they are hung off.
        .animation(IslandMotion.forGrowing(state.mode == .expanded), value: state.mode)
    }
}

private struct RingItem: Identifiable {
    let id: String
    let action: String
    let center: CGPoint
}

/// One button: the disc, in a button that opens what it stands for.
private struct IslandEdgeButtonView: View {
    let action: String
    @ObservedObject var state: AppState
    @State private var hovering = false

    private var builtIn: IslandEdgeAction? { IslandEdgeAction(rawValue: action) }

    var body: some View {
        Button {
            if let builtIn { builtIn.perform() } else { openPill(action) }
        } label: {
            IslandEdgeDisc(action: action, hovering: hovering)
        }
        .buttonStyle(.plain)
        .help(L(key: IslandEdgeDisc.title(for: action)))
        .onHover { h in
            withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) { hovering = h }
        }
    }
}

/// A pill's colour and its symbol on the island's own black: the disc the
/// ring's buttons are made of, and the docked tab's pinned slots. Draws only;
/// whoever places it decides what a click does.
struct IslandEdgeDisc: View {
    let action: String
    var hovering: Bool = false
    /// A mascot to wear in place of the mark: the pill's own Mochi in its
    /// colour, or the timer's or the site's, when Settings says so for this
    /// button (`AppState.tabMascots`). The ring never passes one.
    var character: AgentTask? = nil
    /// With `character`, a level 0…1 that makes him a glass of water at that
    /// height: the water button's mascot.
    var water: Double? = nil

    private var pill: PillDefinition? { PillCatalog.definition(for: action) }
    private var builtIn: IslandEdgeAction? { IslandEdgeAction(rawValue: action) }

    private var tintHex: String { pill?.color ?? builtIn?.colorHex ?? "#8E939C" }
    private var symbol: String { pill?.icon ?? builtIn?.icon ?? "circle.fill" }
    private var label: String { Self.title(for: action) }

    /// What the button is called: the pill's name, or the action's title.
    static func title(for action: String) -> String {
        PillCatalog.definition(for: action)?.name ?? IslandEdgeAction(rawValue: action)?.title ?? action
    }

    var body: some View {
        let tint = Color(hex: tintHex)
        ZStack {
            Circle().fill(Color(hex: "#0E0F11"))
            Circle().strokeBorder(tint.opacity(hovering ? 0.75 : 0.22), lineWidth: 1)
            glyph(tint)
        }
        .frame(width: IslandEdgeLayout.diameter, height: IslandEdgeLayout.diameter)
        .scaleEffect(hovering ? 1.08 : 1)
        .shadow(color: .black.opacity(0.45), radius: 5, y: 2)
    }

    private var initial: String { String(label.prefix(1)).uppercased() }

    /// How large a drawn mark sits on the disc.
    ///
    /// Larger than the 13 pt symbols beside it on purpose: a symbol carries its
    /// own optical padding and a path fills its box edge to edge, so matching
    /// the numbers would not match the sizes.
    private static let logoSide: CGFloat = 16

    /// How wide a worn character's body is: the circle a symbol sits on.
    private static let characterBody: CGFloat = 22

    @ViewBuilder
    private func glyph(_ tint: Color) -> some View {
        if let character {
            // The pill's Mochi where its mark would be, drawn the way the
            // bar's mini grid draws one — the engine fills 60 % of its
            // canvas, so the canvas is wider than the body — and clipped to
            // the disc, so a glance over the edge never leaves it.
            MiniBotCanvasView(task: character, waterLevel: water)
                .frame(width: Self.characterBody / 0.6, height: Self.characterBody / 0.6)
                .frame(width: Self.characterBody, height: Self.characterBody)
                .frame(width: IslandEdgeLayout.diameter, height: IslandEdgeLayout.diameter)
                .clipShape(Circle())
        } else if let logo = pill?.logo {
            // No initial underneath: that is a net for a symbol name macOS
            // might not know, and a path always draws. The mark keeps its own
            // colours rather than taking the pill's — it is artwork, not a
            // symbol, and tinting it would be drawing someone else's logo
            // wrong. The disc's border is still the pill's colour, so the
            // button stays in family with its neighbours.
            //
            // Simplified at this size, for the marks that have a simpler form;
            // Ato's orb has none and draws the same at every size.
            logo.view(side: Self.logoSide, detail: .simplified)
                // This disc is near-black whatever the system appearance is, so
                // a mark that inverts for dark surfaces has to be told; one
                // with fixed colours ignores it.
                .environment(\.colorScheme, .dark)
        } else if builtIn == .chat {
            // The header tab's own mark, so the button and the tab read as
            // one door. A path, so no initial underneath it.
            ChatSparkleIcon(width: Self.logoSide)
                .foregroundColor(tint)
                .background(Circle().fill(Color(hex: "#0E0F11")).frame(width: 22, height: 22))
        } else if builtIn == .site {
            // The site has a mark of its own, so it draws that instead of a
            // symbol. No initial underneath, for the same reason the pill
            // marks go without one: a path always draws.
            // Sized against the disc, not against half of it. The ratios in
            // `NotchSiteGlyph` are measured from the artwork's tile, where the
            // rings reach under half the width — so a side of 17 drew a 7 pt
            // mark adrift in a 34 pt button. Handing it the disc makes the
            // button the tile, and the mark lands at about 17 pt, the size the
            // logos beside it come out at.
            NotchSiteGlyph(side: IslandEdgeLayout.diameter, ink: tint)
                .background(Circle().fill(Color(hex: "#0E0F11")).frame(width: 22, height: 22))
        } else {
            // A symbol macOS does not know draws nothing at all, so the
            // initial sits underneath it rather than instead of it: the
            // button is never blank, whatever happens to the symbol name.
            ZStack {
                Text(initial)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundColor(tint.opacity(0.9))
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(tint)
                    .background(Circle().fill(Color(hex: "#0E0F11")).frame(width: 22, height: 22))
            }
        }
    }
}
