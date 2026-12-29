#if DEBUG
import AppKit

/// Debug builds only: opens the ring frozen on a known state, for screenshots
/// and for comparing with the design canvas and the Windows port. Input cannot
/// be synthesised on the machine this was built on, so this is the way to see
/// the ring without a hand on the mouse.
///
/// - `NOTCHY_SEED_RING=dock|notchy|filter|mascots|music|mattermost|ato|whatsapp|notifications|windows|thumbnails|tabs|column|clipboard|phrases`
///   — what to show: the real Dock, the Notchy slot's fan open, "ca" typed,
///   the first mascot aimed at, that pill's fan open (with
///   `NOTCHY_RING_TARGET` as the button in focus), or made-up windows on the
///   open apps with one app's fan open as cards, pictures, tabs or a list;
///   `clipboard` is the phrases kept, `phrases` forty made-up ones.
///   `NOTCHY_SEED_PRESENCE` says who is asleep;
/// - `NOTCHY_RING_STYLE=liquidGlass|glass|outline` — overrides the look;
/// - `NOTCHY_RING_TARGET=<slot>` — the slot aimed at;
/// - `NOTCHY_RING_AT=x,y` — where, in global points from the top left
///   (default: the middle of the main display).
///
/// It opens three seconds after launch, past the greeting, and performs and
/// saves nothing: the first click anywhere closes it.
///
/// The same can be asked of a Notchy that is already running, with
/// `scripts/ring-preview.sh music target=3 style=outline` — a launch per
/// state is a Keychain prompt per state on a Mac where the build is new, and
/// several states are what a look at the ring usually takes. `presence=` pins
/// who is asleep (`integration_music=asleep+integration_ato=offline`, or
/// `live` to let go), `compose=mattermost[:demo]` opens the new-message card,
/// and `seed=close` puts the ring away.
enum AppRingPreview {
    @MainActor
    static func startIfAsked() {
        AppRingPreviewListener.shared.start()
        let env = ProcessInfo.processInfo.environment
        guard let seed = env["NOTCHY_SEED_RING"] else { return }
        let style = env["NOTCHY_RING_STYLE"].flatMap(AppRingLook.init(rawValue:))
        let target = env["NOTCHY_RING_TARGET"].flatMap(Int.init)
        let at = env["NOTCHY_RING_AT"].flatMap(point)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            open(seed: seed, style: style, target: target, at: at)
        }
    }

    @MainActor
    fileprivate static func open(seed: String, style: AppRingLook?, target: Int?, at: CGPoint?) {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let main = NSScreen.main ?? NSScreen.screens.first
        let fallback = main.map {
            AppRingGeometry.flipped(CGPoint(x: $0.frame.midX, y: $0.frame.midY), primaryHeight: primaryHeight)
        } ?? .zero
        AppRingController.shared.debugOpen(at: at ?? fallback, seed: seed, style: style, target: target)
    }

    fileprivate static func point(_ raw: String) -> CGPoint? {
        let parts = raw.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        return parts.count == 2 ? CGPoint(x: parts[0], y: parts[1]) : nil
    }

    /// `seed=music;target=3;style=outline;at=700,400;presence=integration_music=asleep`
    @MainActor
    fileprivate static func run(_ spec: String) {
        var fields: [String: String] = [:]
        for pair in spec.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { fields[parts[0]] = parts[1] }
        }
        if let presence = fields["presence"] { PillPresenceWatcher.shared.pin(presence) }
        // `island=close` folds the island, the way its X does: a card that
        // took the keyboard cannot be closed from a script otherwise, and the
        // next look has to start from a closed island to be a fair one.
        if fields["island"] == "close" {
            NotificationCenter.default.post(name: .islandDismiss, object: nil)
        }
        // `island=music` opens the Now Playing card, as its pill on the ring
        // does: the transport row can then be looked at, and clicked, without
        // a hover on the notch first.
        // `island=open` opens it as a click on the closed island does, with
        // the pointer wherever it is: the opening to set beside a hover's.
        if fields["island"] == "open" {
            AppDelegate.shared?.islandController?.debugClickOpen()
        }
        if fields["island"] == "music" {
            AppRingMascotFans.openCard("integration_music")
        }
        // `compose=mattermost` opens the new-message card on that service's
        // people; `compose=mattermost:demo` on a made-up person, to look at
        // the writing half without picking anybody real — the direct card,
        // for Mattermost and Ato. `draft=…` puts words in its editor, which a
        // script cannot type: a long one shows the card grown, and past the
        // cap, its scroll bar.
        if let compose = fields["compose"] {
            let parts = compose.split(separator: ":").map(String.init)
            if let source = MessageSource(rawValue: parts.first ?? "") {
                let demo = parts.count > 1
                    ? ComposeRecipient(source: source, id: "demo", name: "Ana Souza", detail: "@ana.souza",
                                       externalURL: URL(string: "https://example.com"))
                    : nil
                AppRingMascotFans.compose(source, to: demo, draft: fields["draft"])
                // Which view the island ended up on, now and once it settled:
                // a request another view took over is otherwise invisible.
                appendAppLog("radial.log", "preview compose: view \(AppState.shared.view.rawValue)")
                logCard("compose", after: [0.6])
            }
        }
        // `drop=/path/one.mp4|/path/two.m4a` lets go of those files over the
        // island, once a card asked for in the same breath is up: a script
        // cannot drag. What the card holds is written down after.
        if let drop = fields["drop"] {
            let urls = drop.split(separator: "|").map { URL(fileURLWithPath: String($0)) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                AppDelegate.shared?.islandController?.debugDrop(urls)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    let state = AppState.shared
                    appendAppLog("radial.log", "preview drop: view \(state.view.rawValue), holds "
                                 + state.replyAttachments.map { "\($0.name) (\($0.sizeLabel))" }.joined(separator: ", ")
                                 + ", notice \(state.replyNotice ?? "none")")
                }
            }
        }
        // `message=voice:/path/to/audio.mp3` puts a made-up customer's voice
        // message on the card, its audio served from memory: played and
        // written out for real, with no server. `transcript=pending`,
        // `failed` or `noSpeech` holds it in that state instead.
        if let message = fields["message"] { seedMessage(message, transcript: fields["transcript"]) }
        // `query=ana` types into the card's search, which a script cannot.
        if let query = fields["query"] { MessageComposer.shared.query = query }
        guard let seed = fields["seed"] else { return }
        if seed == "close" {
            AppRingController.shared.close(animated: false, reason: "debug close")
            return
        }
        open(seed: seed, style: fields["style"].flatMap(AppRingLook.init(rawValue:)),
             target: fields["target"].flatMap(Int.init), at: fields["at"].flatMap(point))
        // `pick=0` chooses that person on the fan the seed opened, as a click
        // would, and writes down whether the card is still there 1, 3 and 10
        // seconds later. Nothing is sent: the card only opens.
        if let pick = fields["pick"].flatMap(Int.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                let said = AppRingController.shared.debugPick(pick)
                appendAppLog("radial.log", "preview pick: \(said)")
                logCard("pick", after: [1, 3, 10])
            }
        }
    }

    @MainActor
    private static func seedMessage(_ spec: String, transcript: String?) {
        let parts = spec.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0] == "voice",
              let data = FileManager.default.contents(atPath: parts[1])
        else { return }
        let id = "seedvoice\(Int(Date().timeIntervalSince1970))"
        let name = "5588900000000 - Marina Costa - 2026-12-23 09-46." + (parts[1] as NSString).pathExtension
        let held: InboxAudio.Transcript? = switch transcript {
        case "pending": .pending
        case "failed": .failed
        case "noSpeech": .noSpeech
        default: nil
        }
        let audio = InboxAudio(attachmentID: id, storageFileID: id, fileName: name,
                               contentType: "", duration: nil, transcript: held ?? .none)
        if held != nil { VoiceTranscripts.shared.hold(id) }
        MattermostClient.shared.seedVoiceNoteForPreview(id: id, data: data)
        MessageInbox.shared.ingest(InboxMessage(
            id: id, source: .mattermost, kind: .directMessage, sender: "Marina Costa",
            channel: "Financeiro", conversationID: "notchy-preview", body: MattermostClient.cardBody(for: audio),
            timestamp: Date(), link: nil, audio: audio,
            files: [InboxFile(fileID: id, name: name, mimeType: "", byteCount: data.count)]))
        NotificationCenter.default.post(name: .showMessageCard, object: nil)
    }

    /// Where the island is, and what holds its card, some seconds from now.
    @MainActor
    private static func logCard(_ what: String, after seconds: [TimeInterval]) {
        for s in seconds {
            DispatchQueue.main.asyncAfter(deadline: .now() + s) {
                let state = AppState.shared
                appendAppLog("radial.log", "preview \(what): after \(s) s on \(state.view.rawValue), "
                             + "mode \(state.mode.rawValue), cursor \(state.isReplying), "
                             + "draft \(state.composeHasDraft)")
            }
        }
    }
}

/// Hears `scripts/ring-preview.sh`. An object rather than a closure, because
/// only the selector form of the observer can ask for a notification to be
/// delivered to an app that is never the active one — and Notchy never is.
final class AppRingPreviewListener: NSObject {
    @MainActor static let shared = AppRingPreviewListener()
    static let name = Notification.Name("com.cauarati.Notchy.debug.ring")
    private var started = false

    @MainActor
    func start() {
        guard !started else { return }
        started = true
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(asked(_:)), name: Self.name, object: nil,
            suspensionBehavior: .deliverImmediately)
    }

    @objc private func asked(_ note: Notification) {
        let spec = note.object as? String ?? ""
        // Distributed notifications arrive on the main thread.
        DispatchQueue.main.async { MainActor.assumeIsolated { AppRingPreview.run(spec) } }
    }
}
#endif
