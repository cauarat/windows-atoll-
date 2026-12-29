//
//  VoiceTranscriber.swift
//  Notchy
//
//  What was said in a voice message, written out on this Mac.
//
//  Mattermost does not transcribe at all, and Ato only when the workspace has
//  it on; either way the card had a player and nothing under it. Apple's
//  speech recognizer does it here instead, on the device only: the audio of a
//  customer's message never goes anywhere it was not already. A Mac whose
//  recognizer cannot work offline gets no transcript rather than one made on
//  someone's server. It is written in the language that is spoken in it,
//  whatever the app's own is: see SpokenLanguage.swift.
//
//  macOS 26 and later use SpeechTranscriber, which works with Siri and
//  Dictation turned off (the older recognizer refuses outright then, and
//  plenty of Macs have both off). macOS 15 keeps SFSpeechRecognizer.
//
//  The Windows and Linux twin is src-tauri/src/voice_text.rs, with an engine
//  of its own: neither system has a recognizer to ask.
//

import AVFoundation
import Foundation
import Speech
import Synchronization

enum VoiceTranscriber {
    /// What came of listening to one voice message.
    enum Outcome: Equatable, Sendable {
        case words(String)
        /// Heard from end to end, and nobody speaks in it.
        case noSpeech
        /// It went wrong this time; asking again may well work.
        case failed
        /// This Mac cannot do it as it is set up, now or in half a minute.
        case unavailable
    }

    /// The longest it may take before the card says so. A minute of audio
    /// takes about a second, so this is for a recognizer that has hung.
    static func timeout(forAudio seconds: TimeInterval) -> Duration { .seconds(max(180, seconds)) }

    /// The longest the system may take to fetch its own model, the first time.
    static let installTimeout: Duration = .seconds(300)

    /// The language the app speaks, which is the first one tried.
    static var appLanguage: String {
        switch AppLanguage.current.resolved {
        case .ptBR: return "pt-BR"
        case .es: return "es-ES"
        default: return "en-US"
        }
    }

    static func transcribe(_ data: Data, fileName: String) async -> Outcome {
        // The same audio the player gets, so what is heard is what is written.
        let data = await VoiceAudio.playable(data)
        // A file, because that is what the recognizer reads, named for what
        // the bytes really are: Ato has been seen calling MP3s `.ogg`.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Notchy Transcripts", isDirectory: true)
        let file = folder.appendingPathComponent(
            UUID().uuidString + "-" + MessageCopy.audioFileName(fileName, data: data))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            log("could not write the audio: \(error.localizedDescription)")
            return .failed
        }
        defer { try? FileManager.default.removeItem(at: file) }

        if #available(macOS 26, *), let outcome = await transcribeOnDevice(file) { return outcome }
        return await transcribeLegacy(file)
    }

    /// What the card is told, once every language that could be tried was.
    /// `missed` says that one of them could not, this time.
    private static func outcome(_ takes: [SpokenLanguage.Take], missed: Bool) -> Outcome {
        if missed, !SpokenLanguage.holdsAlone(takes) { return .failed }
        guard let best = SpokenLanguage.best(of: takes) else { return .noSpeech }
        return .words(best.words.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: - macOS 26 and later

    /// Nil when this Mac has no such transcriber, for the older one to try.
    @available(macOS 26, *)
    private static func transcribeOnDevice(_ file: URL) async -> Outcome? {
        guard SpeechTranscriber.isAvailable else {
            log("no on-device transcriber")
            return nil
        }
        let installed = Set(await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) })
        var here: [Locale] = [], away: [Locale] = []
        for language in SpokenLanguage.order(app: appLanguage) {
            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language))
            else { continue }
            if installed.contains(locale.identifier(.bcp47)) { here.append(locale) } else { away.append(locale) }
        }
        guard !(here + away).isEmpty else {
            log("no on-device transcriber for any language")
            return nil
        }

        let audio: AVAudioFile
        do { audio = try AVAudioFile(forReading: file) } catch {
            log("the audio did not open: \(error.localizedDescription)")
            return .failed
        }
        let length = Double(audio.length) / max(1, audio.processingFormat.sampleRate)

        // The languages this Mac has go first: only when none of them is sure
        // does it wait for another to be fetched.
        var takes: [SpokenLanguage.Take] = []
        var missed = false
        for (locale, isHere) in here.map({ ($0, true) }) + away.map({ ($0, false) }) {
            if SpokenLanguage.isSettled(takes, nextIsHere: isHere) { break }
            guard await install(locale), let take = await listen(to: file, lasting: length, in: locale) else {
                missed = true
                continue
            }
            takes.append(take)
        }
        return outcome(takes, missed: missed)
    }

    /// Languages whose model never finished coming, and when it was given up:
    /// each message would otherwise wait for it all over again.
    private static let stuck = Mutex<[String: Date]>([:])

    /// Apple's own model for the language, fetched once by the system the
    /// first time, as Dictation would.
    @available(macOS 26, *)
    private static func install(_ locale: Locale) async -> Bool {
        let language = locale.identifier
        if let since = stuck.withLock({ $0[language] }), Date().timeIntervalSince(since) < 600 { return false }
        let installed: Bool? = await within(installTimeout, else: nil) {
            do {
                let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
                if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                    log("installing the \(language) speech model")
                    try await install.downloadAndInstall()
                }
                return true
            } catch {
                log("the \(language) speech model did not install: \(error.localizedDescription)")
                return false
            }
        }
        if installed == nil { stuck.withLock { $0[language] = Date() } }
        return installed ?? false
    }

    /// What is said in it, if it is said in this language. Nil when it went wrong.
    @available(macOS 26, *)
    private static func listen(to file: URL, lasting length: TimeInterval,
                               in locale: Locale) async -> SpokenLanguage.Take? {
        await within(timeout(forAudio: length), else: nil) {
            let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                                attributeOptions: [.transcriptionConfidence])
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let words = Task {
                var text = "", sure = 0.0, letters = 0
                for try await result in transcriber.results {
                    text += String(result.text.characters)
                    for run in result.text.runs {
                        guard let confidence = run.transcriptionConfidence else { continue }
                        let count = result.text[run.range].characters.count
                        sure += confidence * Double(count)
                        letters += count
                    }
                }
                return SpokenLanguage.Take(language: locale.identifier(.bcp47), words: text,
                                           confidence: letters > 0 ? sure / Double(letters) : nil)
            }
            do {
                let audio = try AVAudioFile(forReading: file)
                if let end = try await analyzer.analyzeSequence(from: audio) {
                    try await analyzer.finalizeAndFinish(through: end)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
                return try await words.value
            } catch {
                words.cancel()
                await analyzer.cancelAndFinishNow()
                log("transcription ended: \(error.localizedDescription)")
                return nil
            }
        }
    }

    // MARK: - macOS 15

    private static func transcribeLegacy(_ file: URL) async -> Outcome {
        guard await authorized() else {
            log("speech recognition is not allowed")
            return .unavailable
        }
        let length = (try? AVAudioFile(forReading: file)).map {
            Double($0.length) / max(1, $0.processingFormat.sampleRate)
        } ?? 0
        var takes: [SpokenLanguage.Take] = []
        var missed = false, canListen = false
        // Only the languages Dictation already has here: this recognizer has
        // no way to fetch another.
        for language in SpokenLanguage.order(app: appLanguage) {
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
                  recognizer.supportsOnDeviceRecognition
            else { continue }
            canListen = true
            if let take = await listen(to: file, lasting: length, in: language, with: recognizer) {
                takes.append(take)
            } else {
                missed = true
            }
            if SpokenLanguage.isSettled(takes, nextIsHere: true) { break }
        }
        guard canListen else {
            log("no on-device recognizer for any language")
            return .unavailable
        }
        return outcome(takes, missed: missed)
    }

    private static func listen(to file: URL, lasting length: TimeInterval, in language: String,
                               with recognizer: SFSpeechRecognizer) async -> SpokenLanguage.Take? {
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true

        let answer = Once<SpokenLanguage.Take?>()
        return await withCheckedContinuation { done in
            answer.set(done)
            let task = recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    // 1110 is the recognizer's "no speech detected": an
                    // answer about the audio, not something that went wrong.
                    let silent = (error as NSError).code == 1110
                    let nothing = SpokenLanguage.Take(language: language, words: "", confidence: nil)
                    if answer.finish(silent ? nothing : nil), !silent {
                        log("recognition ended: \(error.localizedDescription)")
                    }
                } else if let result, result.isFinal {
                    let words = result.bestTranscription
                    let letters = words.segments.reduce(0) { $0 + $1.substring.count }
                    let sure = words.segments.reduce(0.0) { $0 + Double($1.confidence) * Double($1.substring.count) }
                    // 0 throughout is how it says that it does not say.
                    answer.finish(SpokenLanguage.Take(
                        language: language, words: words.formattedString,
                        confidence: sure > 0 ? sure / Double(letters) : nil))
                }
            }
            nonisolated(unsafe) let recognition = task
            Task {
                try? await Task.sleep(for: timeout(forAudio: length))
                if answer.finish(nil) {
                    recognition.cancel()
                    log("recognition took too long")
                }
            }
        }
    }

    /// Asks once; after that the answer in System Settings is the answer.
    private static func authorized() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { done in
                SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0 == .authorized) }
            }
        default:
            return false
        }
    }

    // MARK: - Never waiting for ever

    /// The answer of `work`, or `late` once `limit` is up — whether or not
    /// `work` takes any notice of being cancelled. A task group would wait
    /// for it, and a recognizer that hangs would leave the card saying
    /// "Transcribing…" for good.
    private static func within<Answer: Sendable>(_ limit: Duration, else late: Answer,
                                                 _ work: @escaping @Sendable () async -> Answer) async -> Answer {
        let answer = Once<Answer>()
        return await withCheckedContinuation { done in
            answer.set(done)
            let job = Task { answer.finish(await work()) }
            Task {
                try? await Task.sleep(for: limit)
                if answer.finish(late) {
                    job.cancel()
                    log("gave up waiting after \(limit)")
                }
            }
        }
    }

    fileprivate static func log(_ line: String) {
        appendAppLog("messages.log", "transcript: \(line)")
    }

    /// Resumes the continuation exactly once, whichever answer comes first.
    private final class Once<Answer: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Answer, Never>?

        func set(_ continuation: CheckedContinuation<Answer, Never>) {
            lock.withLock { self.continuation = continuation }
        }

        /// False when it had already finished.
        @discardableResult
        func finish(_ answer: Answer) -> Bool {
            let pending: CheckedContinuation<Answer, Never>? = lock.withLock {
                defer { continuation = nil }
                return continuation
            }
            pending?.resume(returning: answer)
            return pending != nil
        }
    }
}

/// Starts a transcript for every voice message that has no words yet, and
/// puts it on the message when it is done.
///
/// It starts whatever the service says it will do itself: Ato's own takes
/// anything from seconds to never, this one about a second, and Ato's words
/// replace it when they come (`InboxAudio.refreshed`). One at a time, the
/// newest first — the newest is the one on the card.
///
/// Every message that goes in comes out saying something: the words, that
/// there are none, or that it could not be done, with a button to try again.
@MainActor
final class VoiceTranscripts {
    static let shared = VoiceTranscripts()
    private init() {}

    private struct Job {
        let message: String
        let source: MessageSource
        let attachment: String
        var attempt = 0
    }

    /// Attachments already taken on, so a change to a message does not start
    /// its transcript over.
    private var taken: Set<String> = []
    private var queue: [Job] = []
    private var isWorking = false

    /// "🎤 Voice message", for the list, the pill and the banner.
    nonisolated static var voiceMessage: String { "🎤 " + L("Voice message") }

    /// What the list, the pill and the banner say for a voice message: what
    /// was said once there is a transcript, that it is a voice message until then.
    nonisolated static func cardBody(for audio: InboxAudio) -> String {
        audio.transcript.text ?? voiceMessage
    }

    /// Called for every message that arrives or changes.
    func consider(_ message: InboxMessage) {
        guard let audio = message.audio, audio.transcript.needsWriting,
              taken.insert(audio.attachmentID).inserted
        else { return }
        put(.pending, on: message.id, attachment: audio.attachmentID)
        enqueue(Job(message: message.id, source: message.source, attachment: audio.attachmentID))
    }

    /// The button on the card: starts over, with its automatic attempts too.
    func retry(_ message: InboxMessage) {
        guard let audio = message.audio, audio.transcript.line == .retry else { return }
        taken.remove(audio.attachmentID)
        consider(message)
    }

    #if DEBUG
    /// Leaves an attachment's transcript exactly as it is, for looking at a
    /// state of the card that would otherwise pass in a second.
    func hold(_ attachment: String) { taken.insert(attachment) }
    #endif

    private func enqueue(_ job: Job) {
        queue.append(job)
        guard !isWorking else { return }
        isWorking = true
        Task {
            while let next = queue.popLast() { await write(next) }
            isWorking = false
        }
    }

    private func write(_ job: Job) async {
        // Gone from the inbox, or Ato answered while this one waited.
        guard let audio = MessageInbox.shared.messages.first(where: { $0.id == job.message })?.audio,
              audio.attachmentID == job.attachment, audio.transcript.needsWriting
        else { return }

        let outcome: VoiceTranscriber.Outcome
        do {
            let data: Data
            switch job.source {
            case .ato: data = try await AtoClient.shared.voiceNoteData(audio)
            case .mattermost: data = try await MattermostClient.shared.voiceNoteData(audio)
            case .whatsapp: data = try await WhatsAppWebController.shared.voiceNoteData(audio)
            }
            outcome = await VoiceTranscriber.transcribe(data, fileName: audio.fileName)
        } catch {
            VoiceTranscriber.log("the audio did not come: \(error.localizedDescription)")
            outcome = .failed
        }

        switch outcome {
        case .words(let words):
            put(.ready(words), on: job.message, attachment: job.attachment)
        case .noSpeech:
            put(.noSpeech, on: job.message, attachment: job.attachment)
        case .unavailable:
            put(.failed, on: job.message, attachment: job.attachment)
        case .failed:
            guard let delay = InboxAudio.retryDelay(after: job.attempt) else {
                put(.failed, on: job.message, attachment: job.attachment)
                return
            }
            var again = job
            again.attempt += 1
            Task {
                try? await Task.sleep(for: .seconds(delay))
                enqueue(again)
            }
        }
    }

    private func put(_ transcript: InboxAudio.Transcript, on id: String, attachment: String) {
        MessageInbox.shared.update(id) { message in
            guard var audio = message.audio, audio.attachmentID == attachment,
                  // Ato may have answered on its own meanwhile: its words win.
                  audio.transcript.text == nil
            else { return }
            audio.transcript = transcript
            message.audio = audio
            message.body = Self.cardBody(for: audio)
        }
    }
}
