import AppKit
import SwiftUI

/// Who a message is from and where, at the head of its card — and the way to
/// the conversation it belongs to: a click opens that person's, not just the
/// app it is in.
struct MessageOriginButton: View {
    private let source: MessageSource
    private let name: String
    private let origin: String
    /// Whether there is one place to go.
    private let opens: Bool
    /// Ato's own mascot, still, where the others have a dot.
    private let logo: Bool
    /// The stage of a contract Jarvis knows, said in place of where it came from.
    private let stage: (name: String, hex: String)?
    private let open: () -> Void

    @State private var hovering = false

    init(message: InboxMessage, logo: Bool = false, stage: (name: String, hex: String)? = nil,
         open: @escaping () -> Void) {
        source = message.source
        name = message.senderName
        if let channel = message.channel, !channel.isEmpty {
            origin = L("in \(channel)")
        } else {
            origin = L("\(message.source.displayName) · direct")
        }
        opens = MessageConversation.canOpen(message)
        self.logo = logo
        self.stage = stage
        self.open = open
    }

    /// Somebody being written to, headed the way a message from them is.
    init(person: ComposeRecipient, open: @escaping () -> Void) {
        source = person.source
        name = person.name
        origin = L("\(person.source.displayName) · direct")
        opens = person.externalURL != nil
        logo = false
        stage = nil
        self.open = open
    }

    var body: some View {
        if opens {
            Button(action: open) {
                label
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(hovering ? 0.12 : 0)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.16), value: hovering)
            // The pill is drawn around the words, which keep their place.
            .padding(.leading, -8).padding(.vertical, -3)
            .help(L("Open the conversation in \(source.displayName)"))
            .accessibilityLabel(Text(verbatim:
                L("Open the conversation with \(name) in \(source.displayName)")))
        } else {
            label
        }
    }

    private var label: some View {
        HStack(spacing: 7) {
            if logo, source == .ato {
                AtoLogo(side: 10)
            } else {
                Circle()
                    .fill(Color(hex: source.accentHex))
                    .frame(width: 8, height: 8)
            }
            Text(verbatim: name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color(hex: "#F5F6F8"))
                .lineLimit(1)
            place
            if opens {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(Color(hex: "#8E939C"))
                    .opacity(hovering ? 1 : 0.6)
                    .offset(x: hovering ? 1 : 0, y: hovering ? -1 : 0)
                    .fixedSize()
                    .animation(.easeOut(duration: 0.16), value: hovering)
            }
        }
        // One thing, whatever the card around it is doing: opening, it was laid
        // out first at the size of the bar, with no room for the name, and what
        // follows the name slid out from under it.
        .transaction { $0.animation = nil }
        .geometryGroup()
    }

    @ViewBuilder private var place: some View {
        #if !APPSTORE
        if let stage {
            JarvisStageChip(name: stage.name, hex: stage.hex)
        } else {
            originText
        }
        #else
        originText
        #endif
    }

    private var originText: some View {
        Text(verbatim: origin)
            .font(.system(size: 12))
            .foregroundColor(Color(hex: "#8E939C"))
            .lineLimit(1)
    }
}

/// Opening the conversation a message belongs to, in the service it came from.
@MainActor
enum MessageConversation {

    /// Whether there is one place to go. A WhatsApp notice about several chats
    /// at once has none, and neither has a message with no address.
    static func canOpen(_ message: InboxMessage) -> Bool {
        switch message.source {
        case .whatsapp: return message.conversationID != nil
        default:        return message.link != nil
        }
    }

    static func open(_ message: InboxMessage) {
        guard canOpen(message) else { return }
        switch message.source {
        case .whatsapp:
            // WhatsApp gives a conversation no address, so it is found in the
            // page Notchy is linked with, and shown in a window of its own.
            guard let chat = message.conversationID else { return }
            WhatsAppWebController.shared.showConversation(chat: chat, key: WhatsAppRules.key(fromMessageID: message.id))
        default:
            if let link = message.link { open(link, in: message.source) }
        }
    }

    /// A conversation by its address, the way the user reaches its service.
    static func open(_ link: URL, in source: MessageSource) {
        if source == .mattermost { openMattermost(link) } else { NSWorkspace.shared.open(link) }
    }

    /// The post in Mattermost's own app when that is what the pill opens, and
    /// in the browser otherwise.
    private static func openMattermost(_ link: URL) {
        let setting = MattermostSettings.openTarget
        guard case .application(let bundleID) = PillOpen.target(setting: setting,
                                                                installedBundleID: installedBundleID(setting),
                                                                serverURL: link),
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else {
            NSWorkspace.shared.open(link)
            return
        }
        // Only the desktop app answers to `mattermost://`. Another browser
        // picked as the way in gets the ordinary address; anything that opens
        // neither would swallow the click, so that goes to the default browser.
        let ways = [PillOpen.mattermostAppLink(for: link), link].compactMap { $0 }
        guard let url = ways.first(where: { way in
            NSWorkspace.shared.urlsForApplications(toOpen: way).contains {
                $0.standardizedFileURL == app.standardizedFileURL
            }
        }) else {
            NSWorkspace.shared.open(link)
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config) { _, error in
            if let error { appendAppLog("island.log", "open conversation in \(bundleID): \(error.localizedDescription)") }
        }
    }
}
