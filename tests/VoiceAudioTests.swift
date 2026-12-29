import AVFoundation
import Foundation

/// A voice message is heard whole, and a jump lands where it was asked to.
///
/// The fixtures are six seconds of one tone, 6 dB quieter each second, so what
/// is sounding says which second it is: one as WhatsApp records (Opus in Ogg),
/// one as a browser does (Opus in WebM, of a length not known beforehand).
@main
enum VoiceAudioTests {
    static var failures = 0

    static func check(_ label: String, _ passed: Bool, _ detail: String = "") {
        print(passed ? "  ✓ \(label)" : "  ✗ \(label) \(detail)")
        if !passed { failures += 1 }
    }

    /// Which second of the clip each second of the WAV holds.
    static func seconds(of wav: Data) throws -> [Int] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        try wav.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try AVAudioFile(forReading: url)
        let rate = Int(file.processingFormat.sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let samples = buffer.floatChannelData![0]
        return (0..<Int(buffer.frameLength) / rate).map { second in
            // The middle of it, away from the step on either side.
            let part = second * rate + rate / 4..<second * rate + 3 * rate / 4
            let power = part.reduce(0.0) { $0 + Double(samples[$1] * samples[$1]) } / Double(part.count)
            return Int(((-6 - 10 * log10(max(power, 1e-9))) / 6).rounded())
        }
    }

    static func main() async throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let fixtures = ["steps.ogg", "steps.webm"]
        for name in fixtures {
            let sent = try Data(contentsOf: folder.appendingPathComponent(name))
            let wav = await VoiceAudio.playable(sent)
            check("\(name) becomes a WAV file", wav.starts(with: Array("RIFF".utf8)))
            guard wav.starts(with: Array("RIFF".utf8)) else { continue }
            let player = try AVAudioPlayer(data: wav)
            check("\(name) keeps its whole length", abs(player.duration - 6) < 0.08, "\(player.duration)")
            let heard = try seconds(of: wav)
            check("\(name) holds every second, in order, to the last", heard == Array(0..<6), "\(heard)")
            for place in [5.5, 2.0] {
                player.currentTime = place
                check("\(name) jumps to \(place) s", abs(player.currentTime - place) < 0.05, "\(player.currentTime)")
            }
        }

        let ogg = try Data(contentsOf: folder.appendingPathComponent("steps.ogg"))
        let half = await VoiceAudio.playable(ogg.prefix(ogg.count / 2))
        check("a clip that breaks off is played as far as it goes",
              (try? AVAudioPlayer(data: half)).map { $0.duration > 2 && $0.duration < 4 } ?? false)

        for (label, bytes) in [
            ("an MP3", Data("ID3".utf8) + Data(count: 64)), ("nothing", Data()),
            ("a broken Ogg", Data("OggS".utf8) + Data(repeating: 7, count: 64)),
            ("a broken WebM", Data([0x1A, 0x45, 0xDF, 0xA3, 0xFF, 0xFF]) + Data(repeating: 0xA3, count: 64)),
        ] {
            let back = await VoiceAudio.playable(bytes)
            check("\(label) is handed back as it came", back == bytes)
        }

        let left = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)
            .filter { $0.hasPrefix("Notchy Voice ") }
        check("nothing is left on disk", left.isEmpty, "\(left)")

        print(failures == 0 ? "All voice audio tests passed" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
