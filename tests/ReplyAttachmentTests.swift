import Foundation

/// What a reply will and will not carry.
///
/// The intake rules are the part worth pinning: they decide what a user sees
/// refused after a drop, and they are the only place a count, a size and a
/// duplicate are weighed against each other. `--dump` writes the
/// extension-to-kind catalogue the TypeScript twin is checked against.
@main
enum ReplyAttachmentTests {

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

    static func file(_ name: String, _ bytes: Int = 1024) -> AttachmentCandidate {
        AttachmentCandidate(url: URL(fileURLWithPath: "/tmp/\(name)"), byteCount: bytes)
    }

    static func names(_ result: AttachmentIntake.Result) -> String {
        result.accepted.map(\.name).joined(separator: ",")
    }

    static func refusals(_ result: AttachmentIntake.Result) -> String {
        result.rejected.map(\.message).joined(separator: " | ")
    }

    static func main() {
        if CommandLine.arguments.contains("--dump") { dump(); return }

        print("Attachment kinds")

        check("png is an image", AttachmentKind(extension: "png").rawValue, "image")
        check("…and so is HEIC, whatever its case", AttachmentKind(extension: "HEIC").rawValue, "image")
        check("pdf stands alone", AttachmentKind(extension: "pdf").rawValue, "pdf")
        check("docx is a document", AttachmentKind(extension: "docx").rawValue, "document")
        check("a binary is just a file", AttachmentKind(extension: "zip").rawValue, "other")
        check("no extension at all", AttachmentKind(extension: "").rawValue, "other")
        check("mp4 is a video", AttachmentKind(extension: "MP4").rawValue, "video")
        check("…and so is what an iPhone films", AttachmentKind(extension: "mov").rawValue, "video")

        print("Sizes, as a chip says them")

        check("bytes stay bytes", ReplyAttachment(url: URL(fileURLWithPath: "/tmp/a"), byteCount: 512).sizeLabel, "512 B")
        check("a kilobyte", ReplyAttachment(url: URL(fileURLWithPath: "/tmp/a"), byteCount: 2048).sizeLabel, "2.0 KB")
        check("a big one loses the decimal", ReplyAttachment(url: URL(fileURLWithPath: "/tmp/a"), byteCount: 15 * 1024 * 1024).sizeLabel, "15 MB")

        print("Intake — the ordinary case")

        let two = AttachmentIntake.accept([file("spec.pdf"), file("shot.png")], existing: [])
        check("both land", names(two), "spec.pdf,shot.png")
        check("nothing is refused", refusals(two), "")

        print("Intake — what gets turned away")

        let dupe = AttachmentIntake.accept([file("spec.pdf")], existing: two.accepted)
        check("the same file twice", refusals(dupe), "spec.pdf is already attached.")
        check("…and it does not land", names(dupe), "")

        let sameGesture = AttachmentIntake.accept([file("a.png"), file("a.png")], existing: [])
        check("the same file twice in one drop", names(sameGesture), "a.png")

        let big = AttachmentIntake.accept([file("huge.mov", 21 * 1024 * 1024)], existing: [])
        check("over the per-file ceiling", refusals(big), "huge.mov is over 20 MB.")

        let folder = AttachmentIntake.accept(
            [AttachmentCandidate(url: URL(fileURLWithPath: "/tmp/Docs"), byteCount: 0, isRegularFile: false)],
            existing: [])
        check("a folder", refusals(folder), "Docs is a folder.")

        print("Intake — the ceilings")

        let many = (1...12).map { file("f\($0).txt") }
        let capped = AttachmentIntake.accept(many, existing: [])
        check("ten at most", "\(capped.accepted.count)", "10")
        check("and says so once, not twice", refusals(capped), "That is more than 10 files.")

        // Four at 15 MB is 60 MB: the fourth is the one that cannot fit.
        let heavy = (1...4).map { file("v\($0).mov", 15 * 1024 * 1024) }
        let total = AttachmentIntake.accept(heavy, existing: [])
        check("the total ceiling holds", "\(total.accepted.count)", "3")
        check("…and names the one that broke it", refusals(total), "v4.mov would take the reply over 50 MB.")

        print("Intake — the ceiling is the service's own")

        // The file that was turned away without a word: a 27 MB screen
        // recording, on its way to somebody on Mattermost.
        let clip = file("tour.mp4", 27_935_667)
        let mattermost = AttachmentLimits.ceiling(for: .mattermost)
        check("a 27 MB video goes to Mattermost",
              names(AttachmentIntake.accept([clip], existing: [], ceiling: mattermost)), "tour.mp4")
        check("…not to Ato, whose storage stops at 25",
              refusals(AttachmentIntake.accept([clip], existing: [], ceiling: AttachmentLimits.ceiling(for: .ato))),
              "tour.mp4 is over 25 MB.")
        check("…nor to WhatsApp",
              refusals(AttachmentIntake.accept([clip], existing: [], ceiling: AttachmentLimits.ceiling(for: .whatsapp))),
              "tour.mp4 is over 20 MB.")
        check("Mattermost adds nothing up", "\(AttachmentIntake.accept(heavy, existing: [], ceiling: mattermost).accepted.count)", "4")
        check("…and stops at 100 MB until it says otherwise",
              refusals(AttachmentIntake.accept([file("film.mov", 101 * 1024 * 1024)], existing: [], ceiling: mattermost)),
              "film.mov is over 100 MB.")
        check("a file, two voice notes and a picture ride together",
              names(AttachmentIntake.accept([clip, file("note 1.m4a", 90_000), file("note 2.m4a", 120_000), file("shot.png")],
                                            existing: [], ceiling: mattermost)),
              "tour.mp4,note 1.m4a,note 2.m4a,shot.png")

        print("The server's own word")

        func perFile(_ said: Int?) -> String {
            AttachmentLimits.label(AttachmentLimits.ceiling(for: .mattermost, serverMaximum: said).perFile)
        }
        check("lower than usual is honoured", perFile(52_428_800), "50 MB")
        check("higher too", perFile(209_715_200), "200 MB")
        check("…up to what this app will hold in memory", perFile(2_147_483_648), "256 MB")
        check("nonsense is not", perFile(0), "100 MB")
        check("it is nobody else's", AttachmentLimits.label(AttachmentLimits.ceiling(for: .ato, serverMaximum: 209_715_200).perFile), "25 MB")
        check("a small ceiling reads in KB", AttachmentLimits.label(512 * 1024), "512 KB")

        func said(_ json: String) -> String {
            AttachmentLimits.mattermostMaximum(inClientConfig: Data(json.utf8)).map(String.init) ?? "nil"
        }
        check("bytes, as the server writes them", said(#"{"MaxFileSize":"104857600","SiteName":"x"}"#), "104857600")
        check("…or as a number", said(#"{"MaxFileSize":52428800}"#), "52428800")
        check("missing, as it is before signing in", said(#"{"SiteName":"x"}"#), "nil")
        check("not a number", said(#"{"MaxFileSize":"lots"}"#), "nil")
        check("not JSON", said("<html>"), "nil")

        print("Intake — a refusal never costs an acceptance")

        let mixed = AttachmentIntake.accept([file("huge.mov", 99 * 1024 * 1024), file("fine.txt")], existing: [])
        check("the good one still lands", names(mixed), "fine.txt")

        print("Multipart — the exact bytes on the wire")

        var form = MultipartBody(boundary: "BOUND")
        form.addField(name: "channel_id", value: "c123")
        form.addFile(name: "files", filename: "a.txt",
                     mimeType: "text/plain", contents: Data("hi".utf8))
        let wire = String(decoding: form.finished(), as: UTF8.self)

        check("the whole body, byte for byte", wire,
              "--BOUND\r\n"
              + "Content-Disposition: form-data; name=\"channel_id\"\r\n\r\n"
              + "c123\r\n"
              + "--BOUND\r\n"
              + "Content-Disposition: form-data; name=\"files\"; filename=\"a.txt\"\r\n"
              + "Content-Type: text/plain\r\n\r\n"
              + "hi\r\n"
              + "--BOUND--\r\n")

        check("the content type carries the boundary", form.contentType,
              "multipart/form-data; boundary=BOUND")

        // A quote would close the header early and let the rest be read as
        // something else; a newline would end it outright.
        check("a quote in a filename", MultipartBody.escape("a\"b.txt"), "ab.txt")
        check("a newline in a filename", MultipartBody.escape("a\nb.txt"), "ab.txt")

        var binary = MultipartBody(boundary: "B")
        binary.addFile(name: "files", filename: "x.bin",
                       mimeType: "application/octet-stream",
                       contents: Data([0x00, 0xFF, 0x0D, 0x0A]))
        // The payload must appear verbatim: a NUL must not truncate it and the
        // bare CRLF inside it must not be mistaken for a part separator.
        let bytes = [UInt8](binary.finished())
        let payload: [UInt8] = [0x00, 0xFF, 0x0D, 0x0A]
        let carriesPayload = bytes.indices.contains { i in
            i + payload.count <= bytes.count && Array(bytes[i..<i + payload.count]) == payload
        }
        check("raw bytes survive untouched", carriesPayload ? "kept" : "mangled", "kept")
        check("…and the body still closes properly",
              String(decoding: binary.finished().suffix(7), as: UTF8.self), "--B--\r\n")

        print("MIME types")

        check("png", AttachmentKind.mimeType(forExtension: "PNG"), "image/png")
        check("pdf", AttachmentKind.mimeType(forExtension: "pdf"), "application/pdf")
        check("mp4", AttachmentKind.mimeType(forExtension: "mp4"), "video/mp4")
        check("mov", AttachmentKind.mimeType(forExtension: "MOV"), "video/quicktime")
        check("something unknown", AttachmentKind.mimeType(forExtension: "xyz"),
              "application/octet-stream")

        print("Voice notes")

        check("what the Mac records", AttachmentKind(extension: "m4a").rawValue, "audio")
        check("what the Tauri build records", AttachmentKind(extension: "WAV").rawValue, "audio")
        check("m4a", AttachmentKind.mimeType(forExtension: "m4a"), "audio/mp4")
        check("mp3", AttachmentKind.mimeType(forExtension: "mp3"), "audio/mpeg")
        check("opus is Ogg in a file", AttachmentKind.mimeType(forExtension: "opus"), "audio/ogg")

        // Not an oversight, and the check is here so it cannot become one: the
        // server reads the type off the file name, and every MIME table calls
        // `.webm` video. A voice note named that arrives as a video.
        check("webm is deliberately not audio",
              AttachmentKind(extension: "webm").rawValue, "other")

        check("a clock, not a measurement", VoiceNote.durationLabel(seconds: 7), "0:07")
        check("past a minute", VoiceNote.durationLabel(seconds: 161), "2:41")
        // currentTime reads back negative for a moment after stop().
        check("and never negative", VoiceNote.durationLabel(seconds: -3), "0:00")

        // The cap exists to keep a recording inside the per-file limit. If
        // either moves without the other, a clip is refused after it is made.
        let worstCaseBytesPerSecond = 32 * 1024   // 16 kHz mono 16-bit PCM
        check("a full recording still fits in one file",
              AttachmentLimits.maxRecordingSeconds * worstCaseBytesPerSecond
                  <= AttachmentLimits.maxBytesPerFile ? "fits" : "refused after the fact",
              "fits")

        print("Sources — who can take a file")

        check("Mattermost can", "\(MessageSource.mattermost.supportsAttachments)", "true")
        check("Ato can — uploaded to storage first, then named in the message",
              "\(MessageSource.ato.supportsAttachments)", "true")
        check("WhatsApp can — the page takes the file as a person would give it",
              "\(MessageSource.whatsapp.supportsAttachments)", "true")

        // A source added without an answer would not compile, but one added
        // with the wrong answer should still be visible here.
        for source in MessageSource.allCases where source.supportsAttachments {
            if !source.supportsReply {
                print("  ✗ \(source.rawValue) takes files but cannot reply")
                failures += 1
            }
        }

        print("")
        if failures == 0 { print("All reply attachment tests passed.") }
        else { print("\(failures) failure(s)."); exit(1) }
    }

    /// The catalogue the TypeScript twin is diffed against.
    static func dump() {
        for (kind, extensions) in AttachmentKind.catalogue {
            print("kind\t\(kind.rawValue)\t\(extensions.joined(separator: ","))")
        }
        print("limit\tmaxCount\t\(AttachmentLimits.maxCount)")
        print("limit\tmaxBytesPerFile\t\(AttachmentLimits.maxBytesPerFile)")
        print("limit\tmaxTotalBytes\t\(AttachmentLimits.maxTotalBytes)")
        print("limit\tmaxRecordingSeconds\t\(AttachmentLimits.maxRecordingSeconds)")
        // What each service takes: untold, told little, told too much.
        for source in MessageSource.allCases {
            for told in [nil, 52_428_800, 2_147_483_648] as [Int?] {
                let c = AttachmentLimits.ceiling(for: source, serverMaximum: told)
                print("ceiling\t\(source.rawValue)\t\(told.map(String.init) ?? "-")\t\(c.perFile)\t\(c.total.map(String.init) ?? "-")")
            }
        }
        for ext in AttachmentKind.knownExtensions + ["webm", "zip"] {
            print("mime\t\(ext)\t\(AttachmentKind.mimeType(forExtension: ext))")
        }
        for source in MessageSource.allCases {
            print("source\t\(source.rawValue)\t\(source.supportsAttachments)")
        }
    }
}
