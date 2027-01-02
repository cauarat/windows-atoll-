import Foundation

/// What the WhatsApp Web bridge says, and what the inbox makes of it.
///
/// Pure Foundation, so `scripts/test-whatsapp-rules.sh` can compile it on its
/// own. The bridge itself is `shared/whatsapp-bridge.js`; its Rust twin is in
/// `windows/src-tauri/src/message_proto.rs`, and the two must agree.
enum WhatsAppRules {

    /// Where the page lives.
    static let webURL = URL(string: "https://web.whatsapp.com/")!

    /// What the injected script reports.
    enum Event: Equatable {
        case message(Incoming)
        case state(PageState)
        case sent(requestID: String?)
        case sendFailed(requestID: String?, reason: String)
        /// A chat read or answered somewhere other than Notchy — on the
        /// phone, in WhatsApp's own app: its unread count went from its row
        /// in the chat list, or our own message became the row's preview.
        /// `chat` is the name exactly as the notifications for it gave it,
        /// which is what their `conversationID` holds.
        case settled(chat: String)
        /// The QR code on the page, as a PNG. Sent only while the app asks for
        /// it (`showCode`), and again each time WhatsApp changes it.
        case code(Data)
        /// WhatsApp is about to deliver what came while the page was not
        /// there, and will announce none of it. Answered with the moment to
        /// look from.
        case resuming
        /// All of that has been announced.
        case caughtUp
    }

    /// One notification the page tried to show.
    struct Incoming: Equatable {
        /// The bridge's own handle for the notification, which is what opens
        /// that conversation again when a reply goes out.
        let key: String
        /// The conversation's name as WhatsApp shows it: a contact, a number,
        /// or a group.
        let chat: String
        let body: String
        let timestamp: Date
        /// The voice message this announces, if it is one.
        var voice: Voice?
        /// When WhatsApp says it was sent, when the page could tell.
        var sentAt: Date?
        /// One of several told late: on the card, without announcing it.
        var quiet = false
    }

    /// A voice message, as the card's player needs it.
    struct Voice: Equatable {
        /// WhatsApp's id for the message, which is what its sound is asked
        /// for by.
        let id: String
        let mime: String
        let seconds: TimeInterval?
        /// Who is speaking, in a group.
        let from: String?
    }

    enum PageState: String, Equatable {
        /// Asking for the QR code: nobody is signed in.
        case qr
        /// The chat list is on screen.
        case connected
        /// Neither yet.
        case loading
    }

    /// Reads one message from the bridge. Anything that is not one of ours,
    /// or is missing what it needs, is nil rather than a guess.
    static func event(from body: Any?) -> Event? {
        guard let dict = body as? [String: Any],
              let type = dict["type"] as? String else { return nil }
        switch type {
        case "message":
            guard let key = nonEmpty(dict["key"] as? String),
                  let chat = nonEmpty(dict["chat"] as? String) else { return nil }
            return .message(Incoming(
                key: key,
                chat: chat,
                body: (dict["body"] as? String) ?? "",
                timestamp: date(dict["ts"]) ?? Date(),
                voice: voice(dict["voice"]),
                sentAt: date(dict["at"]),
                quiet: (dict["quiet"] as? Bool) ?? false
            ))
        case "state":
            guard let raw = dict["state"] as? String,
                  let state = PageState(rawValue: raw) else { return nil }
            return .state(state)
        case "sent":
            return .sent(requestID: dict["requestId"] as? String)
        case "sendFailed":
            return .sendFailed(requestID: dict["requestId"] as? String,
                               reason: nonEmpty(dict["reason"] as? String) ?? "unknown")
        case "settled":
            guard let chat = nonEmpty(dict["chat"] as? String) else { return nil }
            return .settled(chat: chat)
        case "code":
            guard let png = (dict["image"] as? String).flatMap(png(fromDataURL:)) else { return nil }
            return .code(png)
        case "resuming":
            return .resuming
        case "caughtUp":
            return .caughtUp
        default:
            return nil
        }
    }

    /// The picture in a `data:` URL, when it is a PNG and no bigger than a QR
    /// code could be. A page is where it came from: it is not taken on trust.
    private static func png(fromDataURL url: String) -> Data? {
        let prefix = "data:image/png;base64,"
        guard url.hasPrefix(prefix), url.utf8.count <= maxCodeLength,
              let data = Data(base64Encoded: String(url.dropFirst(prefix.count))),
              data.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { return nil }
        return data
    }

    /// WhatsApp's code comes to some 9 KB; a dense screen's, a few times that.
    static let maxCodeLength = 400_000

    private static func voice(_ raw: Any?) -> Voice? {
        guard let dict = raw as? [String: Any], let id = nonEmpty(dict["id"] as? String) else { return nil }
        let seconds = (dict["seconds"] as? NSNumber)?.doubleValue ?? 0
        return Voice(id: id, mime: (dict["mime"] as? String) ?? "",
                     seconds: seconds > 0 ? seconds : nil,
                     from: (dict["from"] as? String).flatMap(displayName))
    }

    private static func date(_ millis: Any?) -> Date? {
        guard let millis = (millis as? NSNumber)?.doubleValue, millis > 0 else { return nil }
        return Date(timeIntervalSince1970: millis / 1000)
    }

    /// The name on the card. A name WhatsApp prefixes with `~` is one that is
    /// not in your contacts: the tilde is WhatsApp's note to itself, noise on
    /// a card.
    static func displayName(_ raw: String) -> String? {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix("~") { name.removeFirst() }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// The words on the card, or nil when the notification carried none — a
    /// photo or sticker sent without a caption.
    static func body(_ raw: String) -> String? {
        nonEmpty(raw)
    }

    /// A notification WhatsApp draws when several arrive at once — titled
    /// "WhatsApp" and speaking for no one conversation. Worth showing, not
    /// worth offering a reply to: there is nobody to address it to.
    static func isSummary(chat: String) -> Bool {
        chat.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("WhatsApp") == .orderedSame
    }

    /// Inbox ids carry the bridge's key, which is how a reply finds the
    /// notification it answers without a second table.
    static let idPrefix = "whatsapp:"

    static func messageID(key: String) -> String { idPrefix + key }

    static func key(fromMessageID id: String) -> String? {
        guard id.hasPrefix(idPrefix) else { return nil }
        return nonEmpty(String(id.dropFirst(idPrefix.count)))
    }

    // MARK: - Where the page may go

    /// Hosts the hidden page may load in its main frame. Everything else is
    /// the browser's job: a link in a message opens there, not in a web view
    /// nobody can see.
    static let allowedHosts: Set<String> = [
        "web.whatsapp.com",
        "whatsapp.com",
        "whatsapp.net",
    ]

    /// True for an allowed host or a subdomain of one, anchored on a dot so a
    /// lookalike such as `whatsapp.com.evil.net` does not pass.
    static func keepsInWebView(_ url: URL?) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "about" || scheme == "blob" || scheme == "data" { return true }
        guard scheme == "https", let host = url.host?.lowercased(), !host.isEmpty else { return false }
        return allowedHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
