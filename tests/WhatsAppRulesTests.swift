import Foundation

/// What the WhatsApp Web bridge (`shared/whatsapp-bridge.js`) sends, read back.
///
/// The payloads are the shapes `post(...)` builds in the bridge, as they arrive
/// through `WKScriptMessage.body`: dictionaries of strings and NSNumbers.
@main
enum WhatsAppRulesTests {
    static var failures = 0

    static func check(_ label: String, _ got: String, _ expected: String) {
        if got == expected { print("  ✓ \(label)") }
        else {
            print("  ✗ \(label)")
            print("    got:      \(got)")
            print("    expected: \(expected)")
            failures += 1
        }
    }

    static func describe(_ event: WhatsAppRules.Event?) -> String {
        guard let event else { return "nil" }
        switch event {
        case .message(let m):
            var line = "message \(m.key) \(m.chat) | \(m.body) @\(Int(m.timestamp.timeIntervalSince1970))"
            if let v = m.voice {
                line += " voice \(v.id) \(v.mime) \(v.seconds.map { "\($0)s" } ?? "-") \(v.from ?? "-")"
            }
            if let sent = m.sentAt { line += " sent \(Int(sent.timeIntervalSince1970))" }
            return m.quiet ? line + " quiet" : line
        case .state(let s): return "state \(s.rawValue)"
        case .sent(let id): return "sent \(id ?? "-")"
        case .sendFailed(let id, let reason): return "sendFailed \(id ?? "-") \(reason)"
        case .settled(let chat): return "settled \(chat)"
        case .code(let png): return "code \(png.count) bytes"
        case .resuming: return "resuming"
        case .caughtUp: return "caughtUp"
        }
    }

    static func main() {
        print("Events from the bridge")

        check("a message reads back whole",
              describe(WhatsAppRules.event(from: [
                  "type": "message", "key": "nabc-1", "chat": "Maria",
                  "body": "Oi, tudo bem?", "tag": NSNull(), "ts": NSNumber(value: 1_763_200_000_000.0),
              ] as [String: Any])),
              "message nabc-1 Maria | Oi, tudo bem? @1763200000")
        check("a voice message, with what its player needs",
              describe(WhatsAppRules.event(from: [
                  "type": "message", "key": "nabc-2", "chat": "Equipe", "body": "João: 🎤 (0:07)",
                  "ts": NSNumber(value: 1_763_200_000_500.0), "at": NSNumber(value: 1_763_199_999_000.0),
                  "voice": ["id": "false_55@c.us_A", "mime": "audio/ogg; codecs=opus",
                            "seconds": NSNumber(value: 7), "from": "~João"] as [String: Any],
                  "quiet": NSNumber(value: true),
              ] as [String: Any])),
              "message nabc-2 Equipe | João: 🎤 (0:07) @1763200000 "
              + "voice false_55@c.us_A audio/ogg; codecs=opus 7.0s João sent 1763199999 quiet")
        check("one whose length and speaker nobody said",
              describe(WhatsAppRules.event(from: [
                  "type": "message", "key": "k", "chat": "Maria", "body": "", "ts": NSNumber(value: 1000.0),
                  "at": NSNull(), "quiet": NSNumber(value: false),
                  "voice": ["id": "v", "mime": "", "seconds": NSNull(), "from": NSNull()] as [String: Any],
              ] as [String: Any])),
              "message k Maria |  @1 voice v  - -")
        check("one nothing can be asked for is words",
              describe(WhatsAppRules.event(from: [
                  "type": "message", "key": "k", "chat": "Maria", "body": "x", "ts": NSNumber(value: 1000.0),
                  "voice": ["id": " ", "mime": "audio/ogg"],
              ] as [String: Any])),
              "message k Maria | x @1")
        check("WhatsApp delivering what was missed", describe(WhatsAppRules.event(from: ["type": "resuming"])), "resuming")
        check("and done with it", describe(WhatsAppRules.event(from: ["type": "caughtUp"])), "caughtUp")
        check("a message with no key is not a message",
              describe(WhatsAppRules.event(from: ["type": "message", "chat": "Maria", "body": "x"])),
              "nil")
        check("nor one with no conversation",
              describe(WhatsAppRules.event(from: ["type": "message", "key": "k", "chat": "  ", "body": "x"])),
              "nil")
        check("the QR state",
              describe(WhatsAppRules.event(from: ["type": "state", "state": "qr"])), "state qr")
        check("signed in",
              describe(WhatsAppRules.event(from: ["type": "state", "state": "connected"])), "state connected")
        check("an unknown state is ignored, not guessed",
              describe(WhatsAppRules.event(from: ["type": "state", "state": "banned"])), "nil")
        check("a reply that went",
              describe(WhatsAppRules.event(from: ["type": "sent", "requestId": "r1"])), "sent r1")
        check("a reply that did not, with why",
              describe(WhatsAppRules.event(from: ["type": "sendFailed", "requestId": "r2",
                                                  "reason": "could not open Maria"])),
              "sendFailed r2 could not open Maria")
        check("a chat read or answered on the phone, by the name its messages carry",
              describe(WhatsAppRules.event(from: ["type": "settled", "chat": "~Maria"])), "settled ~Maria")
        check("one with no chat settles nothing",
              describe(WhatsAppRules.event(from: ["type": "settled", "chat": " "])), "nil")
        check("nor one with the chat missing",
              describe(WhatsAppRules.event(from: ["type": "settled"])), "nil")
        let code = "data:image/png;base64,iVBORw0KGgo="
        check("the QR code, as the picture in it",
              describe(WhatsAppRules.event(from: ["type": "code", "image": code])), "code 8 bytes")
        check("only a PNG is a code",
              describe(WhatsAppRules.event(from: ["type": "code", "image": "data:image/svg+xml;base64,PHN2Zz4="])), "nil")
        check("whatever it calls itself",
              describe(WhatsAppRules.event(from: ["type": "code", "image": "data:image/png;base64,PHN2Zz4="])), "nil")
        check("an address is not a picture",
              describe(WhatsAppRules.event(from: ["type": "code", "image": "https://example.com/a.png"])), "nil")
        check("nor is one far too big for a code",
              describe(WhatsAppRules.event(from: [
                  "type": "code", "image": code + String(repeating: "A", count: WhatsAppRules.maxCodeLength),
              ])), "nil")
        check("a code with no picture",
              describe(WhatsAppRules.event(from: ["type": "code"])), "nil")
        check("something that is not ours",
              describe(WhatsAppRules.event(from: ["hello": "world"])), "nil")
        check("not even a dictionary",
              describe(WhatsAppRules.event(from: "message")), "nil")

        print("What the card says")

        check("a name outside the contacts loses its tilde",
              WhatsAppRules.displayName("~cato") ?? "nil", "cato")
        check("a number stays a number",
              WhatsAppRules.displayName(" +55 11 98888-7777 ") ?? "nil", "+55 11 98888-7777")
        check("a blank name is no name", WhatsAppRules.displayName(" ~ ") ?? "nil", "nil")
        check("a caption-less photo has no body", WhatsAppRules.body("  ") ?? "nil", "nil")
        check("a group's notification keeps who said it",
              WhatsAppRules.body("João: chego às 10") ?? "nil", "João: chego às 10")
        check("WhatsApp's own summary is not a conversation",
              "\(WhatsAppRules.isSummary(chat: "WhatsApp"))", "true")
        check("a person called WhatsApp Suporte is",
              "\(WhatsAppRules.isSummary(chat: "WhatsApp Suporte"))", "false")

        print("Ids carry the key a reply needs")

        let id = WhatsAppRules.messageID(key: "nabc-1")
        check("the id", id, "whatsapp:nabc-1")
        check("and back", WhatsAppRules.key(fromMessageID: id) ?? "nil", "nabc-1")
        check("another source's id has no key",
              WhatsAppRules.key(fromMessageID: "ato:123") ?? "nil", "nil")
        check("an empty key is none", WhatsAppRules.key(fromMessageID: "whatsapp:") ?? "nil", "nil")

        print("Where the hidden page may go")

        let keeps: (String) -> String = { "\(WhatsAppRules.keepsInWebView(URL(string: $0)))" }
        check("WhatsApp Web", keeps("https://web.whatsapp.com/"), "true")
        check("its media hosts", keeps("https://mmg.whatsapp.net/v/t62/abc"), "true")
        check("whatsapp.com itself", keeps("https://www.whatsapp.com/download"), "true")
        check("not plain http", keeps("http://web.whatsapp.com/"), "false")
        check("not a lookalike", keeps("https://web.whatsapp.com.evil.net/"), "false")
        check("not a suffix trick", keeps("https://notwhatsapp.com/"), "false")
        check("not a link in a message", keeps("https://example.com/"), "false")
        check("blob URLs the page makes for media", keeps("blob:https://web.whatsapp.com/1234"), "true")
        check("about:blank", keeps("about:blank"), "true")

        print("")
        if failures == 0 { print("All WhatsApp rules tests passed.") }
        else { print("\(failures) failure(s)."); exit(1) }
    }
}
