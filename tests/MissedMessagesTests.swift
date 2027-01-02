import Foundation

/// How far back to ask a service after a reconnection, and which of a
/// Mattermost server's messages are news — the shared cases of
/// `tests/fixtures/missed-messages.json`, which the Rust twin runs too.
@main
@MainActor
enum MissedMessagesTests {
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

    static func ms(_ value: Any?) -> Int64? { (value as? NSNumber)?.int64Value }
    static func date(_ value: Any?) -> Date? { ms(value).map(MattermostMissed.date) }

    static func main() throws {
        let shared = try JSONSerialization.jsonObject(
            with: Data(contentsOf: URL(fileURLWithPath: "tests/fixtures/missed-messages.json"))) as! [String: Any]

        print("Missed messages — how far back")
        check("the window, the limit and the attempts are the twin's",
              "\(Int64(MissedMessages.window * 1000)) \(MissedMessages.limit) \(MissedMessages.attempts.map { Int64($0) })",
              "\(ms(shared["window"])!) \(ms(shared["limit"])!) \((shared["attempts"] as! [NSNumber]).map(\.int64Value))")
        for c in shared["ledger"] as! [[String: Any]] {
            var record = MissedMessages(account: "me", now: date(c["created"])!)
            var got: [Int64] = [], expected: [Int64] = []
            for step in c["steps"] as! [[String: Any]] {
                if let now = date(step["connect"]) {
                    got.append(MattermostMissed.milliseconds(record.connected(now: now)))
                    expected.append(ms(step["from"])!)
                } else if let at = date(step["saw"]) {
                    record.saw(at, now: date(step["now"])!)
                } else {
                    record.settled()
                }
            }
            check(c["what"] as! String, "\(got)", "\(expected)")
        }

        print("Missed messages — kept between launches")
        let name = "missed-messages-tests-\(ProcessInfo.processInfo.processIdentifier)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let noon = Date(timeIntervalSince1970: 1_798_500_000)
        func seconds(_ from: Date?) -> String { from.map { "\(Int($0.timeIntervalSince(noon)))" } ?? "nothing" }
        do {
            let first = MissedMessagesLedger(service: "test", defaults: defaults)
            check("a first sign-in is owed nothing", seconds(first.connected(account: "me", now: noon)), "nothing")
            first.saw(noon.addingTimeInterval(-60))
        }
        // The app closes, and opens an hour later.
        let second = MissedMessagesLedger(service: "test", defaults: defaults)
        check("the next launch asks from where the last one was",
              seconds(second.connected(account: "me", now: noon.addingTimeInterval(3600))), "0")
        check("nothing is owed to nobody", seconds(second.connected(account: "", now: noon)), "nothing")
        // Closed again before the answer came.
        let third = MissedMessagesLedger(service: "test", defaults: defaults)
        check("cut short, it is asked again",
              seconds(third.connected(account: "me", now: noon.addingTimeInterval(7200))), "0")
        third.settled()
        check("another account starts from now",
              seconds(third.connected(account: "you", now: noon.addingTimeInterval(9000))), "nothing")
        third.forget()
        check("signing out leaves nothing behind",
              "\(defaults.data(forKey: "missedMessages.test") == nil)", "true")

        print("Missed messages — Mattermost")
        let mattermost = shared["mattermost"] as! [String: Any]
        func decoded<T: Decodable>(_ type: T.Type, _ key: String) throws -> T {
            try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: mattermost[key]!))
        }
        let me = MattermostMissed.Me(user: try JSONSerialization.data(withJSONObject: mattermost["me"]!))!
        let monitored = mattermost["monitored"] as! [String]
        let readings = MattermostMissed.readings(
            channels: try decoded([MattermostMissed.Channel].self, "channels"),
            members: try decoded([MattermostMissed.Member].self, "members"),
            since: date(mattermost["since"])!,
            monitored: { monitored.contains($0.name ?? "") })
        check("direct messages, the chosen channels and the ones that called you are read, the latest first",
              readings.map { "\($0.channel.id)>\($0.after)" }.joined(separator: " "),
              (mattermost["readings"] as! [String]).joined(separator: " "))
        check("never more than the limit of them",
              "\(MattermostMissed.readings(channels: (0..<50).map { .init(id: "\($0)", name: nil, display_name: nil, type: "D", team_id: nil, last_post_at: 5000) }, members: [], since: MattermostMissed.date(0), monitored: { _ in false }).count)",
              "\(MattermostMissed.channelLimit)")
        for c in mattermost["mentions"] as! [[String: Any]] {
            let text = c["text"] as! String
            check("“\(text)” \(c["is"] as! Bool ? "calls you" : "does not call you")",
                  "\(MattermostMissed.mentions(text, me: me))", "\(c["is"] as! Bool)")
        }
        let quiet = MattermostMissed.Me(id: "me", username: "ana", firstName: "Ana", answersToChannel: false)
        check("@channel is not you when you turned it off",
              "\(MattermostMissed.mentions("@channel oi, Ana", me: quiet))", "false")
        for c in mattermost["waiting"] as! [[String: Any]] {
            let posts = (c["posts"] as! [[String: Any]]).map {
                MattermostMissed.Post(id: $0["id"] as! String, author: $0["author"] as! String,
                                      createdAt: ms($0["at"])!, deletedAt: ms($0["deleted"]) ?? 0,
                                      isSelfTest: $0["selfTest"] as? Bool ?? false)
            }
            check(c["what"] as! String,
                  MattermostMissed.waiting(posts, after: ms(c["after"])!, me: "me").joined(separator: " "),
                  (c["expect"] as! [String]).joined(separator: " "))
        }

        print("")
        if failures == 0 { print("All missed-message tests passed.") }
        else { print("\(failures) failure(s)."); exit(1) }
    }
}
