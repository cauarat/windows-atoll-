import Foundation

/// The speeds a received voice message can be heard at: which come after
/// which, what the button says, and what a saved one may be. `--dump` writes
/// the table the TypeScript twin is checked against.
@main
enum VoiceSpeedTests {
    static var failures = 0

    static func check(_ ok: Bool, _ what: String) {
        print("  \(ok ? "✓" : "✗") \(what)")
        if !ok { failures += 1 }
    }

    /// Everything that may be found where the speed is kept.
    static let saved: [Double?] = [nil, 1, 1.5, 2, 0, -1, 0.5, 1.25, 3, 100]

    static func main() {
        if CommandLine.arguments.contains("--dump") { dump(); return }

        print("One button, WhatsApp's three speeds")
        var speed = VoiceNote.speeds[0]
        var said = [VoiceNote.speedLabel(speed)]
        for _ in 0..<3 {
            speed = VoiceNote.speed(after: speed)
            said.append(VoiceNote.speedLabel(speed))
        }
        check(said == ["1x", "1.5x", "2x", "1x"], "a click goes on to the next, and round: \(said)")

        print("What was kept from last time")
        check(VoiceNote.speed(saved: nil) == 1, "nothing kept is 1x")
        check(VoiceNote.speed(saved: 2) == 2, "2x is still 2x")
        check(saved.allSatisfy { VoiceNote.speeds.contains(VoiceNote.speed(saved: $0)) },
              "whatever is found there, one of the three plays")
        check(VoiceNote.speed(after: 7) == 1, "from anywhere else, a click comes back to 1x")

        if failures > 0 { print("\(failures) failed."); exit(1) }
        print("All good.")
    }

    static func dump() {
        for s in VoiceNote.speeds {
            print("speed\t\(s)\t\(VoiceNote.speedLabel(s))\t\(VoiceNote.speed(after: s))")
        }
        for s in saved {
            print("saved\t\(s.map { "\($0)" } ?? "none")\t\(VoiceNote.speed(saved: s))")
        }
    }
}
