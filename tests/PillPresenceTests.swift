import Foundation

/// Who sleeps: Now Playing with nothing playing, a message service that
/// cannot be reached, and the Notifications queue when nothing feeds it.
@main
enum PillPresenceTests {
    static var failures = 0

    static func check<T: Equatable>(_ label: String, _ got: T, _ expected: T) {
        if got == expected { print("  ✓ \(label)") }
        else {
            print("  ✗ \(label)")
            print("    got:      \(got)")
            print("    expected: \(expected)")
            failures += 1
        }
    }

    typealias R = PillPresenceRules
    static let mattermost = "integration_mattermost"
    static let ato = "integration_ato"
    static let whatsapp = "integration_whatsapp"

    static func main() {
        if CommandLine.arguments.contains("--dump") {
            R.dumpLines().forEach { print($0) }
            return
        }

        print("Now Playing")
        check("asleep with nothing playing",
              R.presence(of: R.music, R.Inputs(), previous: .awake), .asleep)
        check("awake while something plays",
              R.presence(of: R.music, R.Inputs(musicPlaying: true), previous: .asleep), .awake)
        check("never 'offline': it has no connection to lose",
              R.presence(of: R.music, R.Inputs(), previous: .offline), .asleep)

        print("A message service")
        var i = R.Inputs(links: [mattermost: .connected], active: [mattermost])
        check("awake once connected", R.presence(of: mattermost, i, previous: .offline), .awake)
        i.links[mattermost] = .down
        check("offline when it drops", R.presence(of: mattermost, i, previous: .awake), .offline)
        i.links[mattermost] = .connecting
        check("still awake while a live connection renews",
              R.presence(of: mattermost, i, previous: .awake), .awake)
        check("still offline while a dead one retries",
              R.presence(of: mattermost, i, previous: .offline), .offline)
        check("offline with no connection at all",
              R.presence(of: whatsapp, R.Inputs(active: [whatsapp]), previous: .awake), .offline)

        print("Notifications")
        i = R.Inputs(links: [mattermost: .down, ato: .connected], active: [mattermost, ato])
        check("awake while any service that feeds it is",
              R.presence(of: R.notifications, i, previous: .asleep), .awake)
        i.links[ato] = .down
        check("asleep when none is", R.presence(of: R.notifications, i, previous: .awake), .asleep)
        check("never 'offline': it is nobody's connection",
              R.presence(of: R.notifications, i, previous: .offline), .asleep)
        i = R.Inputs(links: [mattermost: .connected], active: [ato])
        check("a connected service whose pill is off does not count",
              R.presence(of: R.notifications, i, previous: .awake), .asleep)
        i = R.Inputs(links: [ato: .connecting], active: [ato])
        check("stays up while its only service renews",
              R.presence(of: R.notifications, i, previous: .awake), .awake)
        check("stays down while its only service retries",
              R.presence(of: R.notifications, i, previous: .asleep), .asleep)

        print("Everyone else")
        for id in ["integration_claude", "agent_cursor", "agent_codex", "timer", "site", "hydration"] {
            check("\(id) never sleeps by this rule",
                  R.presence(of: id, R.Inputs(), previous: .asleep), .awake)
        }

        print("Drawing")
        check("an idle pill that is asleep sleeps", R.sleeps(ownIsIdle: true, .asleep), true)
        check("an idle pill that is offline sleeps", R.sleeps(ownIsIdle: true, .offline), true)
        check("an idle pill that is awake does not", R.sleeps(ownIsIdle: true, .awake), false)
        check("a pill with something to say says it, disconnected or not",
              R.sleeps(ownIsIdle: false, .offline), false)

        print("Falling asleep waits; waking does not")
        check("awake → asleep waits", R.delay(shown: .awake, raw: .asleep), R.sleepGrace)
        check("awake → offline waits", R.delay(shown: .awake, raw: .offline), R.sleepGrace)
        check("asleep → awake is at once", R.delay(shown: .asleep, raw: .awake), 0)
        check("offline → awake is at once", R.delay(shown: .offline, raw: .awake), 0)
        check("asleep → offline is at once", R.delay(shown: .asleep, raw: .offline), 0)
        check("the wait covers a track change, and is not a nap", R.sleepGrace >= 2 && R.sleepGrace <= 5, true)

        print("Body colour")
        check("awake keeps its colour", R.bodyHex("#1B6FF3", .awake), "#1B6FF3")
        check("asleep keeps its colour", R.bodyHex("#FA2D48", .asleep), "#FA2D48")
        check("offline fades 55 % of the way to grey", R.bodyHex("#1B6FF3", .offline), "#4770B0")
        check("offline white is a light grey, not white", R.bodyHex("#FFFFFF", .offline), "#AEB0B5")
        check("a colour without its hash still fades", R.bodyHex("8E939C", .offline) != "8E939C", true)
        check("nonsense comes back as it went in", R.bodyHex("nonsense", .offline), "nonsense")
        let faded = R.bodyHex("#25D366", .offline)
        check("a faded colour is a colour", faded.count == 7 && faded.hasPrefix("#"), true)

        print("The table the Windows twin is checked against")
        let lines = R.dumpLines()
        check("every row has the same shape as its kind",
              lines.allSatisfy { line in
                  let f = line.components(separatedBy: "\t")
                  switch f[0] {
                  case "presence": return f.count == 8
                  case "delay", "sleeps", "body": return f.count == 4
                  default: return false
                  }
              }, true)
        check("it asks enough to mean something", lines.count > 200, true)

        print(failures == 0 ? "\nAll passed." : "\n\(failures) failed.")
        exit(failures == 0 ? 0 : 1)
    }
}
