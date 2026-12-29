import AppKit
import SwiftUI

/// What an edge button can be besides a pill.
///
/// Kept apart from `RadialAction` on purpose: the wheel is for what you do
/// often enough to learn a flick for, and the ring is for what you want in
/// sight. The two overlap but they are not the same list, and collapsing them
/// would mean every wedge had to earn a place on the island's border too.
enum IslandEdgeAction: String, CaseIterable, Identifiable {
    case agents, clipboard, timer, settings, site
    /// Were tabs in the island's header. They hang underneath it now, which is
    /// why a fresh ring deals them onto `.bottom` (`IslandEdgeLayout.defaults`).
    case hydration, agenda
    /// The chat tab, as a button: the built-in chat, or ChatGPT's own page
    /// when that is what the user asked for — `AppState.chatTabView` makes
    /// the choice, so the button and the header tab can never disagree.
    case chat
    /// Jarvis: the list of his notices still waiting.
    case jarvis

    var id: String { rawValue }

    var title: String {
        switch self {
        case .agents:    return "AI Agents"
        case .clipboard: return "Clipboard"
        case .timer:     return "Focus timer"
        case .settings:  return "Settings"
        case .site:      return NotchSite.hostLabel
        case .hydration: return "Hydration"
        case .agenda:    return "Agenda"
        case .chat:      return "Chat"
        case .jarvis:    return "Jarvis"
        }
    }

    var icon: String {
        switch self {
        case .agents:    return "sparkles"
        case .clipboard: return "doc.on.clipboard"
        case .timer:     return "timer"
        case .settings:  return "gearshape"
        case .site:      return "globe"
        case .hydration: return "drop.fill"
        case .agenda:    return "calendar"
        // Drawn, not a symbol: `IslandEdgeDisc` puts the header tab's own
        // sparkle bubble on this one. The name is the net under it.
        case .chat:      return "bubble.left.and.text.bubble.right.fill"
        // Drawn too, where he exists: his radar (`JarvisMark`).
        case .jarvis:    return "scope"
        }
    }

    var colorHex: String {
        switch self {
        case .agents:    return "#E07950"
        case .clipboard: return "#8AB4F8"
        case .timer:     return "#F5A524"
        case .settings:  return "#8E939C"
        case .site:      return "#38BDF8"
        // Hydration's colour in Settings; the Agenda card's own accent.
        case .hydration: return "#22D3EE"
        case .agenda:    return "#38BDF8"
        // The island's own white, as the Notifications pill wears: the chat
        // stands for no brand, whichever one is answering behind it.
        case .chat:      return "#F5F6F8"
        case .jarvis:    return "#2FD8A5"
        }
    }

    /// Whether the docked tab offers it. The agents panel stays off the tab,
    /// as does the Claude Code pill (`AppState.tabCanPin`) — the owner's call.
    var pinsToTab: Bool { self != .agents }

    /// Whether, pinned to the tab, it can wear a mascot in place of its
    /// symbol: Mochi in its colour for the timer and the site, Mochi as a
    /// glass of water for Hydration. Settings, the Agenda and the Clipboard
    /// keep their symbols — the owner's call (2026-11-29).
    var tabMascot: Bool { self == .timer || self == .site || self == .hydration }

    /// Whether it is worth offering. An unavailable one still draws rather than
    /// moving everything after it — except the Agenda and Jarvis, which are not
    /// drawn at all while they are off (`AppState.drawnEdgeButtons`).
    @MainActor
    var isAvailable: Bool {
        switch self {
        case .agents:
            #if APPSTORE
            return false
            #else
            return AppState.shared.showAgentsPanel
            #endif
        case .agenda:
            // An Actuar tool, and off by default: a disc onto a sign-in prompt
            // is not something everyone should carry.
            #if APPSTORE
            return false
            #else
            return UserDefaults.standard.bool(forKey: AgendaSettings.enabledKey)
            #endif
        case .jarvis:
            #if APPSTORE
            return false
            #else
            return JarvisStore.shared.enabled
            #endif
        default: return true
        }
    }

    /// Whether Settings lists it to be added. Jarvis is only for whoever has
    /// him: until his switch is on, he is not in the menu.
    @MainActor
    var isOffered: Bool { self != .jarvis || isAvailable }

    /// His own button, saved by somebody who had him, on a Mac that has not:
    /// Settings leaves it out, and keeps it as it was.
    static func isMissing(_ id: String) -> Bool { id == jarvis.rawValue && !JarvisPermit.here }

    @MainActor
    func perform() {
        switch self {
        case .agents:
            #if !APPSTORE
            AgentsPanelController.shared.toggle()
            #endif
        case .clipboard: ClipboardPanelController.shared.toggle()
        case .timer:
            FocusTimer.shared.isEngaged ? FocusTimer.shared.stop() : FocusTimer.shared.startFromPicker()
        case .settings:
            NotificationCenter.default.post(name: .openFullSettings, object: "island")
        case .site:
            NotificationCenter.default.post(name: .hookExpand, object: IslandView.web)
        case .hydration:
            // What the header tab did: opening it by hand ends whatever the
            // reminder card had moved on to say.
            HydrationStore.shared.clearPrompt()
            show(.hydration)
        case .agenda:
            show(.agenda)
        case .jarvis:
            #if !APPSTORE
            JarvisStore.shared.openByHand()
            show(.jarvis)
            #endif
        case .chat:
            // Opens the way the site does — a notification's own route — so a
            // press on a resting tab brings the island up on the chat rather
            // than on Home and then over to it.
            NotificationCenter.default.post(name: .hookExpand, object: AppState.shared.chatTabView)
        }
    }

    /// The ring is only drawn round the open island, so this switches the view
    /// in place, on the spring a header tab switches it with.
    @MainActor
    private func show(_ view: IslandView) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            AppState.shared.view = view
        }
    }
}
