import Foundation

/// What stands under the player of a voice message, whatever the service says.
///
/// The rule this holds is the one customers noticed when it broke: a voice
/// message always has something to read under it. Never a blank, never a file
/// name, never "Transcribing…" for ever.
///
/// `--dump` writes every answer for the TypeScript twin to be checked against
/// (`tests/voice-transcript-parity.ts`), so Windows and Linux cannot drift.
@main
enum VoiceTranscriptTests {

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

    /// Everything a transcript can be, under the name the wire gives it.
    static let states: [(name: String, transcript: InboxAudio.Transcript)] = [
        ("none", .none), ("pending", .pending), ("ready", .ready("Oi, bom dia")),
        ("failed", .failed), ("skipped", .skipped), ("noSpeech", .noSpeech),
    ]

    static func name(_ transcript: InboxAudio.Transcript) -> String {
        switch transcript {
        case .none: return "none"
        case .pending: return "pending"
        case .ready(let text): return "ready:" + text
        case .failed: return "failed"
        case .skipped: return "skipped"
        case .noSpeech: return "noSpeech"
        }
    }

    static func audio(_ transcript: InboxAudio.Transcript, duration: TimeInterval? = nil,
                      storage: String = "s1") -> InboxAudio {
        InboxAudio(attachmentID: "a1", storageFileID: storage, fileName: "audio.ogg",
                   contentType: "audio/ogg", duration: duration, transcript: transcript)
    }

    static func dump() {
        for state in states {
            print("line\t\(state.name)\t\(state.transcript.line.rawValue)\t\(state.transcript.needsWriting)")
        }
        for mine in states {
            for service in states {
                // The words differ, so which side won can be told.
                let theirs: InboxAudio.Transcript = service.name == "ready" ? .ready("Do Ato") : service.transcript
                let merged = audio(mine.transcript).refreshed(from: audio(theirs))
                print("merge\t\(mine.name)\t\(service.name)\t\(name(merged.transcript))")
            }
        }
        for attempt in 0..<4 {
            print("retry\t\(attempt)\t\(InboxAudio.retryDelay(after: attempt).map { "\(Int($0))" } ?? "-")")
        }
    }

    static func main() {
        if CommandLine.arguments.contains("--dump") { dump(); return }

        print("There is always something to read under the player")
        let lines = states.map { "\($0.name)=\($0.transcript.line.rawValue)" }.joined(separator: " ")
        check("whatever the service says of its own transcript", lines,
              "none=writing pending=writing ready=words failed=retry skipped=writing noSpeech=noSpeech")

        print("Everything short of words is written out here")
        check("off, on its way, failed or skipped — all of them",
              states.filter { $0.transcript.needsWriting }.map(\.name).joined(separator: " "),
              "none pending failed skipped")

        print("What the service says later")
        func after(_ mine: InboxAudio.Transcript, _ service: InboxAudio.Transcript) -> String {
            name(audio(mine).refreshed(from: audio(service)).transcript)
        }
        check("its words replace this machine's", after(.ready("do Mac"), .ready("do Ato")), "ready:do Ato")
        check("its words replace a failure", after(.failed, .ready("do Ato")), "ready:do Ato")
        check("its words replace \"nobody speaks\"", after(.noSpeech, .ready("do Ato")), "ready:do Ato")
        check("its failure never blanks words already here", after(.ready("do Mac"), .failed), "ready:do Mac")
        check("nor does a late \"pending\"", after(.ready("do Mac"), .pending), "ready:do Mac")
        check("nor does it take away the button to try again", after(.failed, .skipped), "failed")
        check("a length it measured is kept",
              "\(audio(.pending, duration: nil).refreshed(from: audio(.pending, duration: 12.4)).duration ?? -1)", "12.4")
        check("and not lost when it stops saying it",
              "\(audio(.pending, duration: 9).refreshed(from: audio(.pending, duration: nil)).duration ?? -1)", "9.0")
        check("where the file lives follows the service",
              audio(.pending).refreshed(from: audio(.pending, storage: "s2")).storageFileID, "s2")

        print("Trying again on its own")
        check("soon, then once more, then it says so",
              (0..<4).map { InboxAudio.retryDelay(after: $0).map { "\(Int($0))" } ?? "stop" }.joined(separator: " "),
              "5 30 stop stop")

        print("")
        if failures == 0 { print("All good.") } else { print("\(failures) failed."); exit(1) }
    }
}
