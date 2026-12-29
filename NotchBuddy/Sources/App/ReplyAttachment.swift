import Foundation

/// A file staged on a reply, before it is sent.
///
/// Deliberately separate from `DroppedFile`, which belongs to the upload →
/// choose flow and is singular because that flow asks one question about one
/// file. A reply carries several, and it carries them only until it is sent,
/// so nothing here is persisted.
///
/// Everything in this file is pure over its arguments — no FileManager, no
/// AppKit — because the test runners compile a short closed list of sources
/// and nothing that imports SwiftUI can be among them. The app layer reads
/// sizes off the disk and hands them in.
struct ReplyAttachment: Identifiable, Equatable, Sendable {
    let id: UUID
    let url: URL
    let name: String
    let byteCount: Int
    let kind: AttachmentKind

    init(id: UUID = UUID(), url: URL, byteCount: Int) {
        self.id = id
        self.url = url
        self.name = url.lastPathComponent
        self.byteCount = byteCount
        self.kind = AttachmentKind(extension: url.pathExtension)
    }

    /// What the upload declares the bytes to be.
    ///
    /// A wrong answer here is cosmetic on Mattermost — it sniffs the content
    /// anyway — but `application/octet-stream` for a PNG makes the preview in
    /// the other person's client disappear, so the common types are named.
    var mimeType: String { AttachmentKind.mimeType(forExtension: url.pathExtension) }

    /// Rounded the way a file size is spoken rather than computed — the chip
    /// has room for "2.4 MB" and none for "2,411,724 bytes".
    var sizeLabel: String {
        let units = ["B", "KB", "MB", "GB"]
        var value = Double(byteCount)
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        return unit == 0
            ? "\(byteCount) B"
            : String(format: value < 10 ? "%.1f %@" : "%.0f %@", value, units[unit])
    }
}

// MARK: - Kind

/// What the chip should look like, and nothing more.
///
/// The image and pdf lists match `ClaudeService.readFileAsBlock` so a file that
/// shows an image chip here is the same set the Claude path can read inline.
/// `document` exists only to pick an icon; it is not a claim that anything can
/// parse the file.
///
/// `audio` earns its own case rather than falling to `other` because the chip
/// is a play button for it, and because the MIME matters on the wire: a voice
/// note that goes up as `application/octet-stream` arrives as an unplayable
/// blob. `webm` is deliberately absent — the server derives the type from the
/// file name, and every mime table calls `.webm` video. It is not in `video`
/// either: a `webm` may be the one or the other, and a chip should not guess.
///
/// `video` is an icon and a MIME: a clip declared as bytes arrives as a file to
/// download, where `video/mp4` arrives as something to press play on.
enum AttachmentKind: String, CaseIterable, Sendable {
    case image, pdf, document, audio, video, other

    init(extension ext: String) {
        switch ext.lowercased() {
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "tiff", "bmp":
            self = .image
        case "pdf":
            self = .pdf
        case "m4a", "mp3", "wav", "aac", "ogg", "opus", "flac", "amr":
            self = .audio
        case "mp4", "m4v", "mov", "avi", "mkv":
            self = .video
        case "txt", "md", "csv", "json", "yaml", "yml", "xml", "rtf",
             "doc", "docx", "xls", "xlsx", "ppt", "pptx",
             "pages", "numbers", "key":
            self = .document
        default:
            self = .other
        }
    }

    /// Every extension this kind claims, sorted — the catalogue the parity
    /// check dumps so the TypeScript twin cannot quietly gain or lose one.
    static var catalogue: [(AttachmentKind, [String])] {
        var byKind: [AttachmentKind: [String]] = [:]
        for ext in knownExtensions {
            byKind[AttachmentKind(extension: ext), default: []].append(ext)
        }
        return AttachmentKind.allCases.map { ($0, (byKind[$0] ?? []).sorted()) }
    }

    /// The handful worth naming. Anything else is bytes, and says so.
    static func mimeType(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "png":         return "image/png"
        case "gif":         return "image/gif"
        case "webp":        return "image/webp"
        case "heic":        return "image/heic"
        case "heif":        return "image/heif"
        case "tiff":        return "image/tiff"
        case "bmp":         return "image/bmp"
        case "pdf":         return "application/pdf"
        case "m4a":         return "audio/mp4"
        case "mp3":         return "audio/mpeg"
        case "wav":         return "audio/wav"
        case "aac":         return "audio/aac"
        // A bare `.opus` file is Opus in an Ogg container, so it is audio/ogg
        // too; `audio/opus` names the codec and no server looks it up.
        case "ogg", "opus": return "audio/ogg"
        case "flac":        return "audio/flac"
        case "amr":         return "audio/amr"
        case "mp4":         return "video/mp4"
        case "m4v":         return "video/x-m4v"
        case "mov":         return "video/quicktime"
        case "avi":         return "video/x-msvideo"
        case "mkv":         return "video/x-matroska"
        case "txt":         return "text/plain"
        case "md":          return "text/markdown"
        case "csv":         return "text/csv"
        case "json":        return "application/json"
        case "xml":         return "application/xml"
        case "yaml", "yml": return "application/yaml"
        case "rtf":         return "application/rtf"
        case "zip":         return "application/zip"
        default:            return "application/octet-stream"
        }
    }

    static let knownExtensions = [
        "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "tiff", "bmp",
        "pdf",
        "txt", "md", "csv", "json", "yaml", "yml", "xml", "rtf",
        "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key",
        "m4a", "mp3", "wav", "aac", "ogg", "opus", "flac", "amr",
        "mp4", "m4v", "mov", "avi", "mkv",
    ]
}

// MARK: - Limits

/// How much one service takes, for one file and for a whole message.
struct AttachmentCeiling: Equatable, Sendable {
    let perFile: Int
    /// Nil where the files go up one at a time and nothing adds them up.
    let total: Int?
}

/// What a reply will carry.
///
/// The ceiling belongs to the service, not to this app: one number for all
/// three was 20 MB, and turned away a 27 MB video Mattermost would have taken
/// without a word. `maxBytesPerFile` and `maxTotalBytes` are what is left for
/// where nothing better is known. A refusal from the server is still shown as
/// it comes back: a proxy in front of it may stop short of what it says.
enum AttachmentLimits {
    static let maxCount = 10
    static let maxBytesPerFile = 20 * 1024 * 1024
    static let maxTotalBytes = 50 * 1024 * 1024

    /// What a Mattermost server takes until somebody changes it, and what is
    /// assumed until it has said (`mattermostMaximum(inClientConfig:)`).
    static let mattermostBytesPerFile = 100 * 1024 * 1024
    /// Past this a server's own word is not taken: a file is read whole into
    /// memory on its way up, and the ceiling is what keeps that bounded.
    static let mattermostMostBytesPerFile = 256 * 1024 * 1024
    /// Ato's storage, `AtoEndpoints.maxUploadBytes`.
    static let atoBytesPerFile = 25 * 1024 * 1024

    /// What `source` takes. `serverMaximum` is what the Mattermost server said,
    /// once it has.
    ///
    /// WhatsApp keeps the careful numbers: its files are handed to the page
    /// whole, all in one call.
    static func ceiling(for source: MessageSource?, serverMaximum: Int? = nil) -> AttachmentCeiling {
        switch source {
        case .mattermost:
            let said = serverMaximum.flatMap { $0 > 0 ? $0 : nil } ?? mattermostBytesPerFile
            return AttachmentCeiling(perFile: min(said, mattermostMostBytesPerFile), total: nil)
        case .ato:
            return AttachmentCeiling(perFile: atoBytesPerFile, total: maxTotalBytes)
        case .whatsapp, nil:
            return AttachmentCeiling(perFile: maxBytesPerFile, total: maxTotalBytes)
        }
    }

    /// A ceiling the way it is spoken: "100 MB".
    static func label(_ bytes: Int) -> String {
        bytes >= 1024 * 1024 ? "\(bytes / (1024 * 1024)) MB" : "\(bytes / 1024) KB"
    }

    /// `MaxFileSize` out of what `GET /api/v4/config/client` answers somebody
    /// signed in: bytes, written as a string like everything else in there.
    static func mattermostMaximum(inClientConfig data: Data) -> Int? {
        guard let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        let bytes = (config["MaxFileSize"] as? String).flatMap { Int($0) } ?? config["MaxFileSize"] as? Int
        return bytes.flatMap { $0 > 0 ? $0 : nil }
    }

    /// How long a voice note may run before the recorder stops itself.
    ///
    /// Derived from `maxBytesPerFile`, not chosen for its own sake: refusing a
    /// recording *after* it is made, for a size nobody was shown, is the one
    /// outcome worth engineering away. Five minutes is ~2.4 MB of AAC on the
    /// Mac and ~9.6 MB of 16 kHz WAV in the Tauri build — both inside 20 MB,
    /// the least any service takes, with the slack that says the cap is the
    /// clock and never the scales.
    static let maxRecordingSeconds = 300
}

// MARK: - Voice notes

/// The pure half of recording a reply. The machinery is `VoiceRecorder`, which
/// touches AVFoundation and so cannot live in a file the test runners compile.
enum VoiceNote {

    /// `0:07`, `2:41`, `11:05` — a clock, not a measurement.
    ///
    /// Clamped at zero because `AVAudioRecorder.currentTime` reads back
    /// negative for a moment after `stop()`, and `-1:-7` is a bug report.
    static func durationLabel(seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// How fast a received one can be heard, in the order a click goes through
    /// them: WhatsApp's three, and round to the first again.
    static let speeds: [Double] = [1, 1.5, 2]

    static func speed(after speed: Double) -> Double {
        guard let at = speeds.firstIndex(of: speed) else { return speeds[0] }
        return speeds[(at + 1) % speeds.count]
    }

    /// The one kept from last time. Anything that is not one of the three is
    /// the first: a clip must never play at a speed the button cannot say.
    static func speed(saved: Double?) -> Double {
        saved.flatMap { speeds.contains($0) ? $0 : nil } ?? speeds[0]
    }

    /// `1x`, `1.5x`, `2x` — with a point in every language, as WhatsApp's own
    /// button is read.
    static func speedLabel(_ speed: Double) -> String {
        speed == speed.rounded() ? "\(Int(speed))x" : "\(speed)x"
    }
}

// MARK: - Intake

/// Why a file was turned away. `message` is the sentence in English, the one the
/// tests read; the card shows `localized`, which says it in the user's language.
///
/// A size carries the ceiling it broke, ready to read: "too big" with no number
/// leaves somebody trimming a video by guesswork.
enum AttachmentRejection: Equatable, Sendable {
    case tooMany
    case tooLarge(name: String, limit: String)
    case wouldExceedTotal(name: String, limit: String)
    case duplicate(name: String)
    case notAFile(name: String)

    var message: String {
        switch self {
        case .tooMany:
            return "That is more than \(AttachmentLimits.maxCount) files."
        case .tooLarge(let name, let limit):
            return "\(name) is over \(limit)."
        case .wouldExceedTotal(let name, let limit):
            return "\(name) would take the reply over \(limit)."
        case .duplicate(let name):
            return "\(name) is already attached."
        case .notAFile(let name):
            return "\(name) is a folder."
        }
    }
}

/// A file offered to the reply box, with its size already read.
struct AttachmentCandidate: Equatable, Sendable {
    let url: URL
    let byteCount: Int
    /// False for a directory. The caller knows; this file does not look.
    var isRegularFile: Bool = true
}

enum AttachmentIntake {
    struct Result: Equatable, Sendable {
        var accepted: [ReplyAttachment] = []
        var rejected: [AttachmentRejection] = []
    }

    /// Decides which of `candidates` join `existing`.
    ///
    /// Order matters and is deliberate: a file is checked against what is
    /// already staged *and* against the ones accepted earlier in the same drop,
    /// so dropping the same file twice in one gesture is caught too.
    ///
    /// `ceiling` is what the service they are going to takes. `ids` lets a test
    /// pin the identifiers; the app passes nothing and gets fresh ones.
    static func accept(_ candidates: [AttachmentCandidate],
                       existing: [ReplyAttachment],
                       ceiling: AttachmentCeiling = AttachmentLimits.ceiling(for: nil),
                       ids: [UUID] = []) -> Result {
        var result = Result()
        var staged = existing
        var total = existing.reduce(0) { $0 + $1.byteCount }
        var nextID = ids.makeIterator()

        for candidate in candidates {
            let name = candidate.url.lastPathComponent

            guard candidate.isRegularFile else {
                result.rejected.append(.notAFile(name: name))
                continue
            }
            guard staged.count < AttachmentLimits.maxCount else {
                // One complaint, however many are left — a drop of thirty
                // should not produce thirty lines in a card with one.
                if !result.rejected.contains(.tooMany) { result.rejected.append(.tooMany) }
                continue
            }
            guard !staged.contains(where: { $0.url == candidate.url }) else {
                result.rejected.append(.duplicate(name: name))
                continue
            }
            guard candidate.byteCount <= ceiling.perFile else {
                result.rejected.append(.tooLarge(name: name, limit: AttachmentLimits.label(ceiling.perFile)))
                continue
            }
            if let most = ceiling.total, total + candidate.byteCount > most {
                result.rejected.append(.wouldExceedTotal(name: name, limit: AttachmentLimits.label(most)))
                continue
            }

            let attachment = ReplyAttachment(id: nextID.next() ?? UUID(),
                                             url: candidate.url,
                                             byteCount: candidate.byteCount)
            staged.append(attachment)
            result.accepted.append(attachment)
            total += candidate.byteCount
        }

        return result
    }
}
