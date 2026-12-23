//
//  InboxAudio.swift
//  Notchy
//
//  A voice message on an inbox card: enough to fetch it, say how long it is,
//  and show what was said once the service has transcribed it.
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

        var text: String? {
            if case .ready(let text) = self { return text }
            return nil
        }

        /// Still worth asking about again.
        var isPending: Bool { self == .pending }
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
