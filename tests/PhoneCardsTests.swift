import Foundation

// The lines of PhoneLinkServices.swift (the Mac) through ServerMessage.parse (the iPhone): what the island says about
// its services is what the phone hears. Compiled by scripts/test-phone-cards.sh.

nonisolated(unsafe) var failures = 0
func check(_ condition: @autoclosure () -> Bool, _ what: String, line: Int = #line) {
    if !condition() { failures += 1; print("FAIL line \(line): \(what)") }
}

@main
enum PhoneCardsTests {
    typealias S = PhoneLinkServices

    static func hear(_ line: String) -> ServerMessage? { ServerMessage.parse(Data(line.utf8)) }

    static func main() {
        pills(); oddPills(); inbox(); player(); agenda(); home(); replies()
        if failures > 0 { print("\(failures) FAILED"); exit(1) }
        print("Phone cards tests: all passed")
    }

    // MARK: Whose Mochi it is, and what it looks like

    static func pills() {
        let sent = [
            PhonePillIn(id: "integration_music", name: "Now Playing", color: "#FA2D48", presence: .asleep,
                        character: ["accessory": "sprout", "eye": "sleepy", "shape": "heart"]),
            PhonePillIn(id: MessageSource.mattermost.pillID, name: "Mattermost", color: "#1B6FF3", state: "question", link: .connected,
                        character: ["accessory": "beret", "eye": "sleepy", "shape": "fluffy", "festive": "beanie.-.snowyPines.-"]),
            PhonePillIn(id: MessageSource.ato.pillID, name: "Ato", color: "#1B2FEB", presence: .offline, link: .connecting),
            PhonePillIn(id: MessageSource.whatsapp.pillID, name: "WhatsApp", color: "#25D366", state: "question", presence: .offline, link: .down),
            PhonePillIn(id: "integration_notifications", name: "Notifications", color: "#FFFFFF", character: ["accessory": "antenna", "eye": "pixel"]),
        ]
        guard case .pills(let heard)? = hear(S.pillsLine(S.cleanPills(sent), nowPlaying: true, inbox: true)) else {
            check(false, "a pills line is heard as pills"); return
        }
        check(heard.map(\.id) == sent.map(\.id), "every pill, in the island's order")
        check(zip(heard, sent).allSatisfy { $0.name == $1.name && $0.color == $1.color && $0.state.rawValue == $1.state
            && $0.presence == $1.presence && $0.link == $1.link }, "name, colour, state, presence and link")
        check(heard[1].character == MochiCharacter(accessory: .beret, eye: .sleepy, shape: .fluffy,
                                                   festive: MochiFestive(head: "beanie", texture: "snowyPines")),
              "Mattermost's Mochi wears on the phone what its pill wears on the Mac")
        check(heard[2].character == MochiCharacter(), "a pill that says nothing is a plain one")

        check(heard[0].isPlayer && heard[0].source == nil && heard[1].source == .mattermost && heard[2].source == .ato, "whose pill it is")
        check(heard[4].isNotifications && heard[4].source == nil, "Notifications stands for every service, not for one")

        // Drawn by the island's rule: asleep only with nothing to say, grey only while its service cannot be reached.
        check(heard[0].shownState == .sleeping && heard[0].bodyColor == "#FA2D48", "nothing playing: asleep, in its own red")
        check(heard[1].shownState == .question && heard[1].bodyColor == "#1B6FF3", "a message waiting, awake, in Mattermost's blue")
        check(heard[2].shownState == .sleeping && heard[2].bodyColor == PillPresenceRules.bodyHex("#1B2FEB", .offline), "offline: asleep and faded")
        check(heard[3].shownState == .question, "a message waiting is said, connected or not")

        // Only the half that was offered.
        if case .pills(let only)? = hear(S.pillsLine(S.cleanPills(sent), nowPlaying: true, inbox: false)) {
            check(only.map(\.id) == ["integration_music"], "the player alone")
        } else { check(false, "pills with one switch on") }
        if case .pills(let none)? = hear(S.pillsLine([], nowPlaying: true, inbox: true)) { check(none.isEmpty, "no pills is an empty list") }
        else { check(false, "an island without services") }
    }

    /// A later Mac may say things this phone does not know, and a broken one nonsense: a pill is drawn plainer or left
    /// out, and the line is always heard.
    static func oddPills() {
        let line = #"""
        {"type":"pills","pills":[
          {"id":"integration_later","name":"Later","color":"#123456","state":"levitating","presence":"dreaming","link":"carrier pigeon",
           "character":{"accessory":"jetpack","eye":"dot","shape":"cube"},"somethingNew":1},
          {"id":"integration_later","name":"Twice","color":"#123456"},
          {"id":"no colour","name":"x"},{"id":"bad","name":"x","color":"blue"},{"name":"nobody","color":"#123456"},7]}
        """#.replacingOccurrences(of: "\n", with: "")
        guard case .pills(let heard)? = hear(line) else { check(false, "an odd line is still pills"); return }
        check(heard.count == 1 && heard[0].name == "Later", "one good pill, once")
        check(heard[0].state == .idle && heard[0].presence == .awake && heard[0].link == nil, "what it does not know is the plain case")
        check(heard[0].character == MochiCharacter(eye: .dot), "what it can wear it wears")
        if case .pills(let none)? = hear(#"{"type":"pills"}"#) { check(none.isEmpty, "a bare line") } else { check(false, "bare pills") }
    }

    // MARK: Messages

    static func inbox() {
        let messages = (0..<20).map { n in
            PhoneMessageIn(id: "p\(n)", source: "mattermost", kind: "channel", sender: "Ana", channel: "support", text: "n\(n)",
                           at: UInt64(1_000_000 + n * 1000), read: n < 2, canReply: true)
        } + [
            PhoneMessageIn(id: "p19", source: "ato", kind: "directMessage", sender: "", text: "📷 Photo\nof the app", at: 900_000, read: false,
                           photo: true, files: 2, canReply: false),
        ]
        guard case .inbox(let heard)? = hear(S.inboxLine(PhoneInboxIn(messages: messages))) else { check(false, "an inbox line"); return }
        check(heard.waiting(from: .mattermost) == 18 && heard.waiting(from: .ato) == 1 && heard.waiting(from: .whatsapp) == 0,
              "how many wait is how many wait on the Mac, not how many fit in the line")
        check(heard.waiting(from: nil) == 19, "the Notifications pill counts every service")
        check(heard.messages(from: .mattermost).count == S.maxMessagesPerSource && heard.last(from: .mattermost)?.id == "p19", "newest first")
        check(heard.last(from: nil)?.source == .mattermost && heard.messages(from: nil).last?.source == .ato, "one list over every service, by time")
        check(Set(heard.messages.map(\.key)).count == heard.messages.count && heard.last(from: .ato)?.id == "p19",
              "two services may use the same id, and are still two messages")
        let first = heard.last(from: .mattermost)!, photo = heard.last(from: .ato)!
        check(first.sender == "Ana" && first.channel == "support" && first.text == "n19" && !first.read && first.canReply
              && first.at == Date(timeIntervalSince1970: 1019), "who, where, what, when")
        check(photo.photo && photo.files == 2 && !photo.audio && !photo.canReply && photo.text == "📷 Photo\nof the app", "what came with it")
        check(first.origin == "in support" && photo.origin == "Ato · direct", "the island's origin line")
        let long = PhoneMessageIn(id: "l", source: "ato", kind: "directMessage", sender: "Ana 🤷‍♀️", text: String(repeating: "é", count: 9000),
                                  at: 1, read: false, canReply: true)
        if case .inbox(let cut)? = hear(S.inboxLine(PhoneInboxIn(messages: [long]))) {
            check(cut.messages[0].truncated && cut.messages[0].text.count == S.maxMessageChars && !first.truncated, "a text that was cut says so")
            check(cut.messages[0].sender == "Ana 🤷‍♀️", "and a name keeps its emoji")
        } else { check(false, "a long message") }
        check(PillInfo(.ato).id == MessageSource.ato.pillID && PillInfo(.ato).color == MessageSource.ato.accentHex,
              "a message whose pill is not on the island still has somebody beside it")
    }

    // MARK: The player

    static func player() {
        let song = PhoneNowPlayingIn(app: "com.spotify.client", appName: "Spotify", title: "Marimush", artist: "Someone", album: "One",
                                     playing: true, position: 40, duration: 200, rate: 1, at: 1_000_000, artworkId: "abc", skipBack: 10, skipForward: 30)
        guard case .nowPlaying(let heard?)? = hear(S.nowPlayingLine(song)) else { check(false, "a song"); return }
        check(heard.title == "Marimush" && heard.artist == "Someone" && heard.album == "One" && heard.appName == "Spotify"
              && heard.playing && heard.artworkId == "abc" && heard.skipBack == 10 && heard.skipForward == 30, "the song")
        // Both sides reckon the position the same way, or the Mac would hold back a line the phone needs.
        let later = Date(timeIntervalSince1970: 1025)
        check(abs(heard.elapsed(at: later) - S.reckoned(song, at: 1_025_000)) < 0.001 && heard.elapsed(at: later) == 65, "where the song is, 25 s on")
        if case .nowPlaying(let none)? = hear(S.nowPlayingLine(nil)) { check(none == nil, "nothing loaded") } else { check(false, "a bare player") }

        let jpeg = Data((0..<3000).map { UInt8($0 % 251) })
        if case .artwork(let id, let data)? = hear(S.artworkLine(jpeg)!) { check(id == S.artworkId(jpeg) && data == jpeg, "the cover, byte for byte") }
        else { check(false, "a cover") }
    }

    // MARK: Agenda, Home, replies

    static func agenda() {
        let sent = PhoneAgendaIn(status: "ready", meetings: [
            PhoneMeetingIn(id: "a", department: "onboarding", stage: "connection", start: 1_000_000, end: 4_600_000, title: "Fit Academy",
                           publicId: "GM3941", attempt: 2, attemptState: "confirmed", meetingState: "scheduled"),
        ], updatedAt: 900_000)
        guard case .agenda(let heard)? = hear(S.agendaLine(sent)), let m = heard.meetings.first?.meeting else { check(false, "an agenda"); return }
        check(heard.status == "ready" && heard.updatedAt == Date(timeIntervalSince1970: 900), "its status and time")
        check(m.department == .onboarding && m.stageKey == "connection" && m.title == "Fit Academy" && m.publicID == "GM3941"
              && m.attemptSequence == 2 && m.attemptState == "confirmed" && m.meetingState == "scheduled", "the meeting, as the island's own model")
        check(AgendaRules.phase(of: m, now: Date(timeIntervalSince1970: 2000)) == .now, "and its phase by the island's own rule")
        if case .agenda(let off)? = hear(S.agendaLine(nil)) { check(off.status == "off" && off.meetings.isEmpty, "the Agenda switched off") }
        else { check(false, "no agenda") }
    }

    static func home() {
        if case .home(let h)? = hear(S.homeLine(PhoneHomeIn(focus: "integration_ato", showsPlayer: false, source: "ato"))) {
            check(h == HomeInfo(focus: "integration_ato", showsPlayer: false, source: .ato), "Home on Ato's message")
        } else { check(false, "a home line") }
        if case .home(let h)? = hear(S.homeLine(PhoneHomeIn(focus: nil, showsPlayer: true, source: nil))) {
            check(h == HomeInfo(showsPlayer: true), "Home on the player")
        } else { check(false, "a home line with the player") }
    }

    static func replies() {
        if case .replyDone(let id)? = hear(S.replyDoneLine(replyId: "r1")) { check(id == "r1", "sent") } else { check(false, "replyDone") }
        for reason in S.replyReasons {
            if case .replyError(let id, let heard)? = hear(S.replyErrorLine(replyId: "r2", reason: reason)) {
                check(id == "r2" && heard == reason, "why it was not: \(reason)")
            } else { check(false, "replyError \(reason)") }
        }
    }
}
