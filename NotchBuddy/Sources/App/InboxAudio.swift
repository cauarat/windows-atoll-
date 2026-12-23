//
//  InboxAudio.swift
//  Notchy
//
//  A voice message on an inbox card: enough to fetch it, say how long it is,
//  and show what was said — in the service's words when it transcribes, in
//  this Mac's when it does not (VoiceTranscriber).
//
//  Foundation only and its own file, so scripts/test-ato-rules.sh can compile
//  it beside AtoRules without dragging in the inbox behind it.
//

import Foundation

struct InboxAudio: Equatable, Sendable {
    /// Where the transcript stands — Ato's `TranscriptionStatusType`, with the
    /// text carried by the one state that has any.
    enum Transcript: Equatable, Sendable {
        /// Transcription is off for the workspace, or this file is not one it
        /// transcribes.
        case none
        /// On its way: Ato transcribes after the message has arrived.
        case pending
        case ready(String)
        case failed
        /// Ato decided not to — too long, too short, no speech.
        case skipped
        /// Listened to from one end to the other, and nobody speaks in it.
        /// Only this Mac says so; the service has no word for it.
        case noSpeech

        var text: String? {
            if case .ready(let text) = self { return text }
            return nil
        }

        /// Still worth asking about again.
        var isPending: Bool { self == .pending }

        /// Whether there is still something to write out here. Everything a
        /// service can say short of the words themselves is a yes: off,
        /// failed, skipped, or still on its way.
        var needsWriting: Bool { text == nil && self != .noSpeech }

        /// What stands under the player. A closed list on purpose, with no
        /// case for nothing: a voice message always has something to read
        /// under it — the words, that they are coming, that there are none,
        /// or a way to ask again. `transcriptLine` in voiceTranscript.ts.
        enum Line: String, Equatable, Sendable {
            case words, writing, noSpeech, retry
        }

        var line: Line {
            switch self {
            case .ready: return .words
            case .noSpeech: return .noSpeech
            case .failed: return .retry
            case .none, .pending, .skipped: return .writing
            }
        }
    }

    /// Ato's `MessageAttachmentId` — what `onMessageTranscribed` names.
    let attachmentID: String
    /// What the storage service is asked for to get the file itself.
    let storageFileID: String
    let fileName: String
    let contentType: String
    /// Ato measures it while transcribing, so it can arrive after the message.
    var duration: TimeInterval?
    var transcript: Transcript

    /// This voice message after the service said something new about it.
    ///
    /// The service's words always win — they are what the rest of the team
    /// reads. Anything short of words never takes away what is already here:
    /// an Ato that failed, or says "pending" a minute late, does not blank a
    /// transcript this Mac wrote. `mergeAudio` in voiceTranscript.ts.
    func refreshed(from service: InboxAudio) -> InboxAudio {
        var merged = service
        merged.duration = service.duration ?? duration
        if service.transcript.text == nil { merged.transcript = transcript }
        return merged
    }

    /// How long to wait before listening again after attempt number `attempt`
    /// (from 0) went wrong, or nil when it is time to say so and leave it to
    /// the button. A dropped connection is usually back within half a minute.
    static func retryDelay(after attempt: Int) -> Double? {
        let delays: [Double] = [5, 30]
        return delays.indices.contains(attempt) ? delays[attempt] : nil
    }

    /// Extensions WhatsApp, phones and browsers record voice in, for a file
    /// whose content type did not come through.
    static let audioExtensions: Set<String> = [
        "ogg", "oga", "opus", "mp3", "m4a", "aac", "wav", "amr", "weba", "caf", "flac",
    ]

    /// Whether a file is a voice message or other audio — the one rule every
    /// source uses, so a file that plays on an Ato card plays on a Mattermost
    /// one too.
    static func isAudio(contentType: String?, fileName: String?) -> Bool {
        let type = (contentType ?? "").lowercased()
        if type.hasPrefix("audio/") { return true }
        // A WhatsApp voice note has been seen as `video/ogg`, and some
        // gateways send everything as octet-stream: the name decides then.
        if !type.isEmpty, !type.hasSuffix("/ogg"), type != "application/octet-stream" {
            return false
        }
        let ext = (fileName ?? "").split(separator: ".").last.map { $0.lowercased() } ?? ""
        return audioExtensions.contains(ext)
    }
}
