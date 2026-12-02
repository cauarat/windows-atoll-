import Foundation

/// Writing to somebody new: who the recent people are, what a face without a
/// picture shows, and who answers to what was typed.
@main
enum MessageComposeTests {
    static var failures = 0

    static func check(_ what: String, _ ok: Bool) {
        print("  \(ok ? "✓" : "✗") \(what)")
        if !ok { failures += 1 }
    }

    typealias R = ComposeRules

    static func person(_ name: String, _ detail: String = "") -> ComposeRecipient {
        ComposeRecipient(source: .mattermost, id: name, name: name, detail: detail)
    }

    static func main() {
        print("Initials, for a face with no picture")
        check("first and last name", R.initials("Ana Maria Souza") == "AS")
        check("one word gives its first two letters", R.initials("Max") == "MA")
        check("a handle is a word", R.initials("joao.pedro") == "JP")
        check("accents are kept, case is not", R.initials("érica óliver") == "ÉÓ")
        check("punctuation and brackets are skipped", R.initials("Max, ( Toletus - RN1320 )") == "MR")
        check("nothing to read gives a question mark", R.initials("  — ") == "?")

        print("\nWhich card a picked person is written to on")
        check("Mattermost writes on the direct card", R.writesOnCard(.mattermost))
        check("and so does Ato", R.writesOnCard(.ato))
        check("WhatsApp keeps the list's card", !R.writesOnCard(.whatsapp))

        print("\nWhat holds the island open")
        check("a card to write on, with nothing on it yet, does not",
              !R.holdsCard(composing: true, hasDraft: false, replyFocused: false))
        check("…not even with the cursor in it, which it has from the start",
              !R.holdsCard(composing: true, hasDraft: false, replyFocused: true))
        check("words on it do", R.holdsCard(composing: true, hasDraft: true, replyFocused: true))
        check("…whoever has the cursor", R.holdsCard(composing: true, hasDraft: true, replyFocused: false))
        check("a reply is held by its cursor", R.holdsCard(composing: false, hasDraft: false, replyFocused: true))
        check("…and not without it", !R.holdsCard(composing: false, hasDraft: false, replyFocused: false))
        check("words left on a card that is not up hold nothing",
              !R.holdsCard(composing: false, hasDraft: true, replyFocused: false))

        print("\nMattermost: a direct conversation in its own app")
        check("server, team, messages, @handle",
              R.mattermostDirectURL(base: "https://chat.example.com", team: "acme", username: "ana.s")
                == "https://chat.example.com/acme/messages/@ana.s")
        check("a trailing slash on the server is not doubled",
              R.mattermostDirectURL(base: "https://chat.example.com//", team: "acme", username: "ana.s")
                == "https://chat.example.com/acme/messages/@ana.s")
        check("a server under a path keeps it",
              R.mattermostDirectURL(base: "https://example.com/mm/", team: "acme", username: "ana.s")
                == "https://example.com/mm/acme/messages/@ana.s")
        check("a handle that already has its @ gets no second one",
              R.mattermostDirectURL(base: "https://chat.example.com", team: "acme", username: "@ana.s")
                == "https://chat.example.com/acme/messages/@ana.s")
        check("no team yet is no link",
              R.mattermostDirectURL(base: "https://chat.example.com", team: " ", username: "ana.s") == nil)
        check("no handle is no link",
              R.mattermostDirectURL(base: "https://chat.example.com", team: "acme", username: "@") == nil)
        check("no server is no link",
              R.mattermostDirectURL(base: "", team: "acme", username: "ana.s") == nil)

        print("\nMattermost: what a person is called")
        check("the full name when there is one",
              R.mattermostDisplayName(first: "Ana", last: "Souza", nickname: "aninha", username: "ana.s") == "Ana Souza")
        check("half a name is still a name",
              R.mattermostDisplayName(first: " Ana ", last: "", nickname: "", username: "ana.s") == "Ana")
        check("then the nickname",
              R.mattermostDisplayName(first: "", last: "", nickname: "Aninha", username: "ana.s") == "Aninha")
        check("then the handle",
              R.mattermostDisplayName(first: "", last: " ", nickname: "", username: "ana.s") == "ana.s")

        print("\nMattermost: the other person in a direct channel")
        check("the id that is not mine", R.mattermostPartner(channelName: "me1__you2", me: "me1") == "you2")
        check("whichever side I am on", R.mattermostPartner(channelName: "you2__me1", me: "me1") == "you2")
        check("a channel I am not in is nobody's", R.mattermostPartner(channelName: "a__b", me: "me1") == nil)
        check("the channel with myself is nobody's", R.mattermostPartner(channelName: "me1__me1", me: "me1") == nil)
        check("a public channel's name is not two ids", R.mattermostPartner(channelName: "town-square", me: "me1") == nil)
        check("before signing in there is no 'me'", R.mattermostPartner(channelName: "__you2", me: "") == nil)

        print("\nMattermost: the recent people")
        typealias C = R.MattermostChannel
        let channels = [
            C(id: "c1", name: "me__ana", type: "D", lastPostAt: 300),
            C(id: "c2", name: "town-square", type: "O", lastPostAt: 999),
            C(id: "c3", name: "bia__me", type: "D", lastPostAt: 500),
            C(id: "c4", name: "me__caio", type: "D", lastPostAt: 0),
            C(id: "c5", name: "abc123", type: "G", lastPostAt: 800),
            C(id: "c6", name: "me__dani", type: "D", lastPostAt: 100),
            C(id: "c7", name: "me__me", type: "D", lastPostAt: 700),
        ]
        let recents = R.mattermostRecents(channels: channels, me: "me")
        check("direct channels only, newest post first", recents.map(\.userID) == ["bia", "ana", "dani"])
        check("each with the channel that already exists", recents.map(\.channelID) == ["c3", "c1", "c6"])
        check("a channel nobody has written in is not recent", !recents.contains { $0.userID == "caio" })
        check("the limit is the fan's", R.mattermostRecents(channels: channels, me: "me", limit: 2).map(\.userID) == ["bia", "ana"])
        let tied = [C(id: "b", name: "me__x", type: "D", lastPostAt: 5), C(id: "a", name: "me__y", type: "D", lastPostAt: 5)]
        check("a tie is settled the same way every time", R.mattermostRecents(channels: tied, me: "me").map(\.channelID) == ["a", "b"])
        check("nothing before signing in", R.mattermostRecents(channels: channels, me: "").isEmpty)

        print("\nWho answers to what was typed")
        check("the start of the name is best", R.rank(name: "Ana Souza", detail: "@asouza", query: "an") == 0)
        check("then the start of another word", R.rank(name: "Ana Souza", detail: "@asouza", query: "sou") == 1)
        check("then the handle, with or without its @", R.rank(name: "Ana Souza", detail: "@asz", query: "asz") == 2
              && R.rank(name: "Ana Souza", detail: "@asz", query: "@asz") == 2)
        check("then anywhere", R.rank(name: "Mariana", detail: "", query: "ria") == 3)
        check("accents and case do not count", R.rank(name: "Érica", detail: "", query: "eri") == 0)
        check("no match is no match", R.rank(name: "Ana", detail: "@ana", query: "bia") == nil)
        check("nothing typed matches nobody", R.rank(name: "Ana", detail: "", query: "  ") == nil)
        let people = [person("Mariana Lima"), person("Ana Souza"), person("Bianca", "@ana.b"), person("Joana"), person("Caio")]
        check("best first, the given order among equals",
              R.filtered(people, query: "ana").map(\.name) == ["Ana Souza", "Bianca", "Mariana Lima", "Joana"])

        print("\nWhatsApp: the chats that wrote during this run")
        typealias A = R.Arrival
        let t = Date(timeIntervalSince1970: 1_000_000)
        let arrivals = [
            A(chat: "Mãe", messageID: "m1", timestamp: t),
            A(chat: "Trabalho", messageID: "m2", timestamp: t.addingTimeInterval(60)),
            A(chat: "Mãe", messageID: "m3", timestamp: t.addingTimeInterval(120)),
            A(chat: "", messageID: "m4", timestamp: t.addingTimeInterval(180)),
        ]
        let chats = R.whatsappRecents(arrivals)
        check("each chat once, newest first", chats.map(\.chat) == ["Mãe", "Trabalho"])
        check("with the message it last arrived by", chats.first?.messageID == "m3")
        check("a summary notification is nobody's chat", !chats.contains { $0.chat.isEmpty })
        check("the limit is the fan's", R.whatsappRecents(arrivals, limit: 1).count == 1)

        print("\nThe numbers")
        check("a fan of people still fits the arc with its three buttons", R.peopleOnFan + 3 <= 9)
        check("a search waits for two letters and a pause", R.searchMinChars == 2 && R.searchDebounce > 0.1 && R.searchDebounce < 0.6)

        print(failures == 0 ? "\nAll passed." : "\n\(failures) failed.")
        exit(failures == 0 ? 0 : 1)
    }
}
