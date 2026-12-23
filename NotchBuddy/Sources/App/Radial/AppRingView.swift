import AppKit
import SwiftUI

/// Something in a fan: an action of the Notchy slot, an app behind "+n", or
/// one of a mascot's buttons.
struct AppRingFanItem: Identifiable, Equatable {
    let id: String
    /// An action's English title (translated where drawn), or an app's name.
    let title: String
    let translatable: Bool
    let symbol: String?
    let icon: NSImage?
    let available: Bool
    let action: RadialAction?
    let item: AppRingItem?
    /// A mascot's button (`AppRingMascots`).
    var mascot: AppRingMascotAction? = nil
    /// Runs without closing the ring: the player's buttons, pressed in runs.
    var keepsOpen = false
    /// Somebody to write to: drawn as their picture, or their initials on
    /// their service's colour until it has one.
    var person: ComposeRecipient? = nil
    var avatar: NSImage? = nil
    /// One of an app's windows, or a browser's tabs.
    var window: AppRingWindow? = nil
    /// A phrase from the Clipboard Manager's Memory: chosen, it is copied.
    var phrase: MemoryPhrase? = nil
    /// Drawn as a pill this size with `label` on it, not as a disc.
    var pill: CGSize? = nil
    var label: String? = nil

    /// The box it takes on its fan.
    var fanSize: CGSize {
        pill ?? CGSize(width: AppRingCatalog.fanItemSize, height: AppRingCatalog.fanItemSize)
    }
}

/// What the ring panel draws. Changed only while the ring is open.
@MainActor @Observable
final class AppRingModel {
    var composition = AppRingComposition.empty
    var geometry = AppRingGeometry(slotCount: AppRingCatalog.tiers[0])
    var icons: [String: NSImage] = [:]
    /// The ring's centre in the panel's own coordinates (y down).
    var center: CGPoint = .zero
    var target: Int?
    var fanSlot: Int?
    var fanItems: [AppRingFanItem] = []
    /// The open fan has phrase pills, so it is laid out by its items' sizes.
    var fanHasPills: Bool { fanItems.contains { $0.pill != nil } }
    var fanTarget: Int?
    /// An English key, translated where drawn. Empty: no hint.
    var hint = ""
    var filter = ""
    var look: AppRingLook = .glass
    var dark = true
    var accent: Color = .accentColor
    var reduceMotion = false
    var shown = false
    /// The ring is up. The mascots are only mounted, and so only animate,
    /// while it is: the panel is ordered out rather than destroyed, and a
    /// mascot left ticking behind it would cost a frame sixty times a second
    /// for a ring nobody can see.
    var live = false
    /// Who is asleep (`AppState.pillPresence`), for the mark on a tile.
    var presence: [String: PillPresence] = [:]
    /// A second line in the centre, under a mascot's name: what is playing,
    /// why it sleeps, the volume just set.
    var detail: AppRingMascotFans.Line?
    /// The cover of what is playing, while Now Playing has the centre.
    var artwork: NSImage?
    /// Each open app's windows (or a browser's tabs), by item id, as the
    /// census found them at this opening.
    var windows: [String: [AppRingWindow]] = [:]
    /// Pictures of windows, by the window server's number.
    var thumbnails: [UInt32: NSImage] = [:]
    /// Where the open fan's windows go, when the fan is an app's windows.
    var windowLayout: AppRingWindows.Column?
    /// How many cards the column beside the ring is scrolled down.
    var columnScroll = 0
    /// How many phrases of the Clipboard's fan are scrolled past.
    var fanScroll = 0
    /// The Dock's badge for each app that has one, by item id.
    var notifications: [String: String] = [:]

    func windowCount(_ item: AppRingItem) -> Int {
        item.kind == .app ? (windows[item.id]?.count ?? 0) : 0
    }

    func preview(_ w: AppRingWindow) -> NSImage? {
        guard w.kind == .window || w.showing, let n = w.windowNumber else { return nil }
        return thumbnails[n]
    }

    func scale(ofSlot i: Int) -> CGFloat {
        if fanSlot != nil { return i == fanSlot ? AppRingCatalog.fanAnchorScale : 1 }
        return geometry.scale(ofSlot: i, target: target)
    }

    var label: (text: String, translatable: Bool)? {
        if let f = fanSlot, f < composition.slots.count {
            if let t = fanTarget, t < fanItems.count { return (fanItems[t].title, fanItems[t].translatable) }
            if let item = composition.slots[f] { return (item.title, false) }
        }
        if let t = target, t < composition.slots.count, let item = composition.slots[t] {
            return (item.title, false)
        }
        return nil
    }
}

/// The whole panel: an almost-transparent shield, so a click anywhere on the
/// screen lands here rather than in the app underneath, and the ring on it.
struct AppRingRootView: View {
    let model: AppRingModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001)
            AppRingBody(model: model)
                .frame(width: model.geometry.reach * 2, height: model.geometry.reach * 2)
                .position(model.center)
        }
        .ignoresSafeArea()
    }
}

struct AppRingBody: View {
    let model: AppRingModel

    private var reach: CGFloat { model.geometry.reach }

    var body: some View {
        let g = model.geometry
        ZStack {
            AppRingBackground(look: model.look, inner: g.inner, outer: g.outer,
                              dark: model.dark, accent: model.accent)
                .frame(width: reach * 2, height: reach * 2)

            if let sep = g.separatorAngle(endCount: model.composition.endCount) {
                Capsule()
                    .fill(model.dark ? Color.white.opacity(0.3) : Color.black.opacity(0.22))
                    .frame(width: 1.5, height: 40)
                    .rotationEffect(.radians(sep))
                    .position(point(AppRingGeometry.offset(angle: sep, distance: g.radius)))
            }

            if let t = model.target, model.fanSlot == nil, model.look != .outline {
                Circle()
                    .fill(RadialGradient(colors: [model.accent.opacity(0.5), model.accent.opacity(0)],
                                         center: .center, startRadius: 0, endRadius: 39 * model.scale(ofSlot: t)))
                    .frame(width: 78 * model.scale(ofSlot: t), height: 78 * model.scale(ofSlot: t))
                    .position(point(g.center(ofSlot: t, scale: model.scale(ofSlot: t))))
            }
            if let t = model.target ?? model.fanSlot {
                Circle()
                    .fill(model.accent)
                    .frame(width: 6, height: 6)
                    .shadow(color: model.accent.opacity(0.9), radius: 4)
                    .position(point(g.marker(ofSlot: t)))
            }

            ForEach(Array(model.composition.slots.enumerated()), id: \.offset) { i, slot in
                if let item = slot {
                    if item.isRunning {
                        Circle()
                            .fill(dotColor(front: item.isFrontmost))
                            .frame(width: 4, height: 4)
                            .position(point(g.runningDot(ofSlot: i)))
                    }
                    AppRingSlotView(item: item, icon: model.icons[item.id], dark: model.dark,
                                    outlined: model.look == .outline && model.target == i,
                                    accent: model.accent,
                                    dimmed: dimmed(item),
                                    presence: presence(of: item),
                                    live: model.live,
                                    badge: AppRingWindows.badge(model.windowCount(item)),
                                    notification: item.kind == .app
                                        ? AppRingWindows.notificationBadge(model.notifications[item.id]) : nil)
                        .scaleEffect(model.scale(ofSlot: i))
                        .position(point(g.center(ofSlot: i, scale: model.scale(ofSlot: i))))
                        .zIndex(model.target == i ? 2 : 1)
                }
            }

            if let f = model.fanSlot, let layout = model.windowLayout {
                windowFan(layout, slot: f)
            } else if let f = model.fanSlot {
                let size = CGSize(width: AppRingCatalog.fanItemSize, height: AppRingCatalog.fanItemSize)
                let spots = model.fanHasPills
                    ? g.fanSpots(anchor: g.angle(ofSlot: f), sizes: model.fanItems.map(\.fanSize))
                    : g.fanArc(anchor: g.angle(ofSlot: f), count: model.fanItems.count, item: size)
                ForEach(Array(model.fanItems.enumerated()), id: \.element.id) { k, fan in
                    AppRingFanView(item: fan, dark: model.dark, accent: model.accent,
                                   focused: model.fanTarget == k)
                        .scaleEffect(model.fanTarget == k ? AppRingCatalog.fanAnchorScale : 1)
                        .position(point(spots[k]))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }

            AppRingCentre(model: model)
                .position(x: reach, y: reach)
        }
        .scaleEffect(model.shown || model.reduceMotion ? 1 : AppRingCatalog.openScaleFrom)
        .opacity(model.shown ? 1 : 0)
        .animation(model.reduceMotion ? .easeOut(duration: AppRingCatalog.closeDuration)
                   : .spring(response: AppRingCatalog.openResponse, dampingFraction: AppRingCatalog.openDamping),
                   value: model.shown)
        .animation(.spring(response: AppRingCatalog.aimResponse, dampingFraction: AppRingCatalog.aimDamping),
                   value: model.target)
        .animation(.spring(response: AppRingCatalog.aimResponse, dampingFraction: AppRingCatalog.aimDamping),
                   value: model.fanSlot)
        .animation(.spring(response: AppRingCatalog.aimResponse, dampingFraction: AppRingCatalog.aimDamping),
                   value: model.fanTarget)
        .animation(.spring(response: AppRingCatalog.aimResponse, dampingFraction: AppRingCatalog.aimDamping),
                   value: model.fanScroll)
    }

    private func point(_ v: CGVector) -> CGPoint { CGPoint(x: reach + v.dx, y: reach + v.dy) }

    /// An app's windows: a column of cards beside the ring, Beckon's way.
    private func windowFan(_ c: AppRingWindows.Column, slot: Int) -> some View {
        let icon = model.composition.slots[slot].flatMap { model.icons[$0.id] }
        return AppRingWindowColumn(items: model.fanItems, model: model, icon: icon, column: c,
                                   scroll: model.columnScroll, target: model.fanTarget)
            .frame(width: c.frame.width, height: c.frame.height)
            .position(point(CGVector(dx: c.frame.midX, dy: c.frame.midY)))
            .zIndex(3)
            .transition(.opacity.combined(with: .offset(x: c.onRight ? -12 : 12)))
    }

    private func dotColor(front: Bool) -> Color {
        model.dark ? Color.white.opacity(front ? 0.95 : 0.55) : Color.black.opacity(front ? 0.85 : 0.42)
    }

    private func dimmed(_ item: AppRingItem) -> Bool {
        !model.filter.isEmpty && !AppRingNavigator.matches(item.title, model.filter)
    }

    private func presence(of item: AppRingItem) -> PillPresence {
        guard item.kind == .mascot, let pill = AppRingMascots.pillID(ofItem: item.id) else { return .awake }
        return model.presence[pill] ?? .awake
    }
}

/// One app, folder, Notchy, mascot, Trash or "+n".
struct AppRingSlotView: View {
    let item: AppRingItem
    let icon: NSImage?
    let dark: Bool
    let outlined: Bool
    let accent: Color
    let dimmed: Bool
    var presence: PillPresence = .awake
    var live = false
    /// How many windows the app has, when it has any.
    var badge: String? = nil
    /// The Dock's badge: its notifications.
    var notification: String? = nil

    var body: some View {
        ZStack {
            if item.kind == .mascot, let pill = AppRingMascots.pillID(ofItem: item.id) {
                AppRingMascotTile(pillID: pill, presence: presence, live: live)
            } else if item.kind == .clipboard {
                AppRingSymbolTile(symbol: RadialAction.clipboard.icon,
                                  tintHex: IslandEdgeAction.clipboard.colorHex)
            } else if item.kind == .more {
                Circle()
                    .fill(dark ? Color.white.opacity(0.16) : Color.black.opacity(0.08))
                    .overlay(Circle().strokeBorder(dark ? Color.white.opacity(0.22) : Color.black.opacity(0.12), lineWidth: 1))
                    .frame(width: 44, height: 44)
                Text(verbatim: item.title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(dark ? .white : Color(hex: "#1D1D1F"))
            } else if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: AppRingCatalog.iconSize, height: AppRingCatalog.iconSize)
                    .shadow(color: .black.opacity(0.28), radius: 3, y: 2)
            } else {
                RoundedRectangle(cornerRadius: 11)
                    .fill(Color.gray.opacity(0.5))
                    .frame(width: AppRingCatalog.iconSize, height: AppRingCatalog.iconSize)
            }
            if outlined {
                RoundedRectangle(cornerRadius: 13)
                    .strokeBorder(accent, lineWidth: 2)
                    .frame(width: AppRingCatalog.iconSize + 8, height: AppRingCatalog.iconSize + 8)
            }
            if let badge {
                AppRingWindowBadge(text: badge)
                    .offset(x: AppRingWindows.badgeOffset, y: AppRingWindows.badgeOffset)
                    .transition(.opacity)
            }
            if let notification {
                AppRingNotificationBadge(text: notification)
                    .offset(x: AppRingWindows.notificationOffset, y: -AppRingWindows.notificationOffset)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: badge)
        .animation(.easeOut(duration: 0.18), value: notification)
        .frame(width: AppRingCatalog.iconSize, height: AppRingCatalog.iconSize)
        .opacity(dimmed ? 0.28 : 1)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: item.title))
        .accessibilityValue(badge.map { Text(verbatim: $0) } ?? Text(verbatim: ""))
    }
}

/// A pill's mascot on the ring: alive, on a tile of its own.
///
/// The tile is a Dock icon's size and shape and always dark, whatever the
/// ring's look and the Mac's appearance — a white mascot on a light glass
/// ring, or on the Outline look's pale band, was a mascot nobody could see.
/// Behind him a soft pool of his pill's colour, so the body has something to
/// stand out from even where it is nearly black itself.
struct AppRingMascotTile: View {
    let pillID: String
    let presence: PillPresence
    let live: Bool

    /// The tab draws its mascots from the same tasks: a message waiting shows
    /// here as it does there.
    @ObservedObject private var state = AppState.shared

    var body: some View {
        let side = AppRingCatalog.mascotTile
        let corner = AppRingCatalog.mascotCorner
        let tint = Color(hex: PillCatalog.definition(for: pillID)?.color ?? "#8E939C")
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color(hex: "#101114"))
                .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(tint.opacity(presence == .offline ? 0.14 : 0.30), lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 3, y: 2)
            Circle()
                .fill(RadialGradient(colors: [tint.opacity(presence == .awake ? 0.32 : 0.14), tint.opacity(0)],
                                     center: .center, startRadius: 0, endRadius: side * 0.46))
                .frame(width: side - 4, height: side - 4)
            if live {
                // Drawn at the size the Dock's magnification grows him to and
                // shown smaller, so growing only ever gives pixels back: a
                // canvas scaled up past its own size is a blurred mascot.
                let over = AppRingCatalog.targetScale
                let canvas = AppRingCatalog.mascotBody * over / 0.6
                MiniBotCanvasView(task: state.tabTask(for: pillID))
                    .frame(width: canvas, height: canvas)
                    .scaleEffect(1 / over)
                    .frame(width: side, height: side)
                    .shadow(color: .black.opacity(0.55), radius: 2.5, y: 1.5)
            }
            if presence == .offline {
                // Disconnected, said twice: he is asleep and greyed, and this
                // is the mark that says why.
                ZStack {
                    Circle().fill(Color(hex: "#101114"))
                    Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundColor(Color.white.opacity(0.88))
                }
                .frame(width: AppRingCatalog.mascotBadge, height: AppRingCatalog.mascotBadge)
                .offset(x: side / 2 - 5, y: side / 2 - 5)
            }
        }
        .frame(width: side, height: side)
    }
}

/// One of Notchy's own tools on the ring, the Clipboard: its symbol on the
/// mascots' dark tile, so it stands with them as one of Notchy's, and in the
/// colour the island's edge button gives it.
struct AppRingSymbolTile: View {
    let symbol: String
    let tintHex: String

    var body: some View {
        let side = AppRingCatalog.mascotTile
        let corner = AppRingCatalog.mascotCorner
        let tint = Color(hex: tintHex)
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color(hex: "#101114"))
                .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(tint.opacity(0.30), lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 3, y: 2)
            Circle()
                .fill(RadialGradient(colors: [tint.opacity(0.32), tint.opacity(0)],
                                     center: .center, startRadius: 0, endRadius: side * 0.46))
                .frame(width: side - 4, height: side - 4)
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(tint)
        }
        .frame(width: side, height: side)
    }
}

/// An item in a fan.
struct AppRingFanView: View {
    let item: AppRingFanItem
    let dark: Bool
    let accent: Color
    let focused: Bool

    var body: some View {
        ZStack {
            if let person = item.person {
                // A face: the picture when there is one, the initials on the
                // service's colour otherwise, in the same disc as the buttons.
                ComposeAvatar(person: person, image: item.avatar,
                              accent: Color(hex: person.source.accentHex), size: AppRingCatalog.fanItemSize)
                    .overlay(Circle().strokeBorder(focused ? accent : (dark ? Color.white.opacity(0.28) : Color.black.opacity(0.14)),
                                                   lineWidth: focused ? 2 : 1))
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 2)
            } else if let pill = item.pill {
                // A phrase: its nickname, or its initials, on a pill.
                Capsule()
                    .fill(dark ? Color.white.opacity(0.14) : Color.black.opacity(0.06))
                    .background(Capsule().fill(.ultraThinMaterial))
                    .overlay(Capsule().strokeBorder(focused ? accent : (dark ? Color.white.opacity(0.22) : Color.black.opacity(0.12)),
                                                    lineWidth: focused ? 2 : 1))
                    .frame(width: pill.width, height: pill.height)
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 2)
                Text(verbatim: item.label ?? "")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(dark ? .white : Color(hex: "#1D1D1F"))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: pill.width - 16)
            } else if let icon = item.icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: AppRingCatalog.fanItemSize, height: AppRingCatalog.fanItemSize)
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 2)
            } else {
                Circle()
                    .fill(dark ? Color.white.opacity(0.14) : Color.black.opacity(0.06))
                    .background(Circle().fill(.ultraThinMaterial))
                    .overlay(Circle().strokeBorder(focused ? accent : (dark ? Color.white.opacity(0.22) : Color.black.opacity(0.12)),
                                                   lineWidth: focused ? 2 : 1))
                    .frame(width: AppRingCatalog.fanItemSize, height: AppRingCatalog.fanItemSize)
                if let symbol = item.symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(dark ? .white : Color(hex: "#1D1D1F"))
                }
            }
        }
        .opacity(item.available ? 1 : 0.35)
        .accessibilityElement()
        .accessibilityLabel(item.translatable ? Text(loc: item.title) : Text(verbatim: item.title))
    }
}

/// The middle: what is typed, the target's name, a hint.
struct AppRingCentre: View {
    let model: AppRingModel

    var body: some View {
        VStack(spacing: 8) {
            if !model.filter.isEmpty {
                HStack(spacing: 2) {
                    Text(verbatim: model.filter)
                    Rectangle().fill(model.accent).frame(width: 1.5, height: 16)
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(model.dark ? .white : Color(hex: "#1D1D1F"))
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 10).fill(model.accent.opacity(model.dark ? 0.28 : 0.16)))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(model.accent.opacity(0.6), lineWidth: 1))
            }
            if let art = model.artwork {
                Image(nsImage: art)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 2)
            }
            if let label = model.label {
                (label.translatable ? Text(loc: label.text) : Text(verbatim: label.text))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .foregroundColor(model.dark ? .white : Color(hex: "#1D1D1F"))
                    .padding(.horizontal, 13).padding(.vertical, 6)
                    .background(Capsule().fill(model.dark ? Color(hex: "#101114").opacity(0.76) : Color.white.opacity(0.88)))
                    .frame(maxWidth: model.geometry.inner * 2 - 36)
            }
            if let detail = model.detail {
                // What is playing, why a mascot sleeps, the volume just set.
                (detail.translatable ? Text(loc: detail.text) : Text(verbatim: detail.text))
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundColor(model.dark ? Color.white.opacity(0.86) : Color.black.opacity(0.78))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    // On a backdrop of its own: the middle of the ring is
                    // whatever window is underneath, and a track's name in
                    // white over a white page was a track nobody could read.
                    .background(Capsule().fill(model.dark ? Color(hex: "#101114").opacity(0.62) : Color.white.opacity(0.78)))
                    .frame(maxWidth: model.geometry.inner * 2 - 30)
            }
            if !model.hint.isEmpty {
                Text(loc: model.hint)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(model.dark ? Color.white.opacity(0.7) : Color.black.opacity(0.68))
            }
            if model.filter.isEmpty && model.label == nil && model.hint.isEmpty {
                Circle()
                    .fill(model.dark ? Color.white.opacity(0.6) : Color.black.opacity(0.45))
                    .frame(width: 5, height: 5)
            }
        }
        .fixedSize()
    }
}


// MARK: - Windows

/// The number of windows an app has, on its icon's bottom right: the same
/// dark capsule whatever the look, so it reads over any icon.
struct AppRingWindowBadge: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 10, weight: .semibold))
            .monospacedDigit()
            .foregroundColor(.white)
            .padding(.horizontal, 4)
            .frame(minWidth: AppRingWindows.badgeHeight, minHeight: AppRingWindows.badgeHeight,
                   maxHeight: AppRingWindows.badgeHeight)
            .background(Capsule().fill(Color(hex: "#121214").opacity(0.88)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// The Dock's own badge — the app's notifications — on the icon's top
/// right, red, where the Dock puts it.
struct AppRingNotificationBadge: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .foregroundColor(.white)
            .padding(.horizontal, 5)
            .frame(minWidth: AppRingWindows.notificationHeight, minHeight: AppRingWindows.notificationHeight,
                   maxHeight: AppRingWindows.notificationHeight)
            .background(Capsule().fill(Color(hex: AppRingWindows.notificationColor)))
            .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// One window, as a card in the column: its picture when Screen Recording
/// allows one, its app's icon and its title otherwise (and for a tab its
/// window is not showing).
struct AppRingWindowCard: View {
    let window: AppRingWindow
    let title: String
    let preview: NSImage?
    let icon: NSImage?
    let dark: Bool
    let accent: Color
    let focused: Bool

    var body: some View {
        let size = AppRingWindows.card
        let shape = RoundedRectangle(cornerRadius: AppRingWindows.cardCorner, style: .continuous)
        ZStack {
            if let preview {
                Image(nsImage: preview)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .clipped()
            } else {
                shape.fill(dark ? Color(hex: "#1C1C21").opacity(0.78) : Color.white.opacity(0.82))
                VStack(spacing: 4) {
                    if let icon {
                        Image(nsImage: icon).resizable().interpolation(.high).frame(width: 26, height: 26)
                    }
                    Text(verbatim: title)
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(window.host == nil ? 2 : 1)
                        .multilineTextAlignment(.center)
                        .foregroundColor(dark ? Color.white.opacity(0.9) : Color(hex: "#1D1D1F"))
                    if let host = window.host {
                        Text(verbatim: host)
                            .font(.system(size: 9))
                            .lineLimit(1)
                            .foregroundColor(dark ? Color.white.opacity(0.55) : Color.black.opacity(0.5))
                    }
                }
                .padding(.horizontal, 8)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        // Beckon's frame: a light rim round every card, the accent's round
        // the one aimed at.
        .overlay(shape.strokeBorder(focused ? accent : Color.white.opacity(dark ? 0.32 : 0.6),
                                    lineWidth: focused ? 2.5 : 2))
        .shadow(color: .black.opacity(focused ? 0.45 : 0.3), radius: focused ? 10 : 6, y: 3)
        .opacity(window.minimized ? AppRingWindows.minimizedOpacity : 1)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: title))
    }
}

/// An app's windows beside the ring, front first, scrolled by the wheel,
/// by the arrows, or by resting on the first or last card.
struct AppRingWindowColumn: View {
    let items: [AppRingFanItem]
    let model: AppRingModel
    let icon: NSImage?
    let column: AppRingWindows.Column
    let scroll: Int
    let target: Int?

    var body: some View {
        let end = min(scroll + column.rows, items.count)
        ZStack(alignment: .topLeading) {
            VStack(spacing: AppRingWindows.cardGap) {
                ForEach(scroll..<end, id: \.self) { k in
                    if let w = items[k].window {
                        AppRingWindowCard(window: w, title: items[k].title, preview: model.preview(w), icon: icon,
                                          dark: model.dark, accent: model.accent, focused: target == k)
                            .scaleEffect(target == k ? 1.04 : 1)
                            .zIndex(target == k ? 1 : 0)
                    }
                }
            }
            if items.count > column.rows {
                // Where the cards shown sit among them all, on the column's
                // far side.
                let track = AppRingWindows.columnHeight(rows: column.rows)
                let thumb = max(18, track * CGFloat(column.rows) / CGFloat(items.count))
                let top = (track - thumb) * CGFloat(scroll) / CGFloat(max(items.count - column.rows, 1))
                Capsule()
                    .fill(model.dark ? Color.white.opacity(0.4) : Color.black.opacity(0.3))
                    .frame(width: 3, height: thumb)
                    .offset(x: column.onRight ? AppRingWindows.card.width + 6 : -9, y: top)
            }
        }
        .animation(.spring(response: AppRingCatalog.aimResponse, dampingFraction: AppRingCatalog.aimDamping), value: target)
        .animation(.easeOut(duration: 0.12), value: scroll)
    }
}

// MARK: - The band

/// A ring with a hole: the outer circle one way, the inner the other, so the
/// middle stays empty whatever the fill rule.
struct AppRingAnnulus: Shape {
    var inner: CGFloat
    var outer: CGFloat

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        var p = Path()
        p.move(to: CGPoint(x: c.x + outer, y: c.y))
        p.addArc(center: c, radius: outer, startAngle: .degrees(0), endAngle: .degrees(360), clockwise: false)
        p.closeSubpath()
        p.move(to: CGPoint(x: c.x + inner, y: c.y))
        p.addArc(center: c, radius: inner, startAngle: .degrees(360), endAngle: .degrees(0), clockwise: true)
        p.closeSubpath()
        return p
    }
}

/// The band itself, in the chosen look: the Dock's Liquid Glass, the frosted
/// glass the Dock had before it, or a plain outline.
struct AppRingBackground: View {
    let look: AppRingLook
    let inner: CGFloat
    let outer: CGFloat
    let dark: Bool
    let accent: Color

    var body: some View {
        let shape = AppRingAnnulus(inner: inner, outer: outer)
        ZStack {
            // The shadow the band casts, under everything.
            shape
                .fill(Color.black.opacity(dark ? 0.32 : 0.16), style: FillStyle(eoFill: true))
                .frame(width: outer * 2, height: outer * 2)
                .blur(radius: 16)
                .offset(y: 10)
            band
                .frame(width: outer * 2, height: outer * 2)
            Circle()
                .strokeBorder(rim, lineWidth: 1)
                .frame(width: outer * 2, height: outer * 2)
            Circle()
                .stroke(rim, lineWidth: 1)
                .frame(width: inner * 2, height: inner * 2)
        }
    }

    private var rim: Color {
        switch look {
        case .outline: return dark ? Color.white.opacity(0.18) : Color.black.opacity(0.14)
        case .liquidGlass: return dark ? Color.white.opacity(0.22) : Color.white.opacity(0.6)
        default: return dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10)
        }
    }

    @ViewBuilder private var band: some View {
        let shape = AppRingAnnulus(inner: inner, outer: outer)
        switch look {
        case .outline:
            shape.fill(dark ? Color(hex: "#1C1C1F") : Color(hex: "#F4F4F6"), style: FillStyle(eoFill: true))
        case .liquidGlass:
            if #available(macOS 26.0, *) {
                Color.clear
                    .glassEffect(.regular.tint(accent.opacity(0.10)), in: shape)
            } else {
                frosted
            }
        case .glass, .auto:
            frosted
        }
    }

    private var frosted: some View {
        ZStack {
            AppRingBlurView(material: dark ? .hudWindow : .popover, inner: inner, outer: outer)
            AppRingAnnulus(inner: inner, outer: outer)
                .fill(dark ? Color(hex: "#202126").opacity(0.35) : Color.white.opacity(0.25), style: FillStyle(eoFill: true))
        }
    }
}

/// Behind-window blur cut to the ring: AppKit's own vibrancy, the material
/// the Dock was made of before Liquid Glass.
struct AppRingBlurView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let inner: CGFloat
    let outer: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.blendingMode = .behindWindow
        // Notchy is never the active app while the ring is up: without this
        // the blur would draw as the inactive, flat grey.
        v.state = .active
        v.material = material
        v.maskImage = Self.mask(inner: inner, outer: outer)
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = material
        if v.maskImage?.size != NSSize(width: outer * 2, height: outer * 2) {
            v.maskImage = Self.mask(inner: inner, outer: outer)
        }
    }

    /// Drawn into a bitmap up front rather than with a drawing handler, which
    /// AppKit may call off the main thread.
    static func mask(inner: CGFloat, outer: CGFloat) -> NSImage? {
        let scale: CGFloat = 2
        let side = Int((outer * 2 * scale).rounded(.up))
        guard side > 0, let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.addEllipse(in: CGRect(x: 0, y: 0, width: outer * 2, height: outer * 2))
        ctx.addEllipse(in: CGRect(x: outer - inner, y: outer - inner, width: inner * 2, height: inner * 2))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fillPath(using: .evenOdd)
        guard let image = ctx.makeImage() else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: outer * 2, height: outer * 2))
    }
}
