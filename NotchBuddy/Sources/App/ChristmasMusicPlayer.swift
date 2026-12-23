#if !APPSTORE
import AppKit
import MediaPlayer
import WebKit

// MARK: - Christmas music

/// Notchy's own Christmas music: one YouTube song on a loop, played by
/// Notchy itself rather than by a browser.
///
/// It starts with the greeting at launch during the season, and the Christmas
/// folder on the left of the player starts it again after something else has
/// played. While it is the source, ``MusicController`` shows it on the card
/// exactly as it would any other app's track.
///
/// Three things here were found out the hard way, in a spike before any of it
/// was written:
///
/// - **The page needs a window.** A `WKWebView` that has never been in one
///   loads the page and never starts its media: `readyState` stays 0 forever.
///   So it lives in a borderless window parked far off every screen, fully
///   transparent and ignoring the mouse.
/// - **The embed needs a Referer.** Without one YouTube refuses with
///   `embedder.identity.missing.referrer`. The app's own public site is the
///   identity it gives.
/// - **macOS does not report it.** MediaRemote shows nothing at all while this
///   plays, so the card cannot learn about it from the system the way it does
///   for Spotify. That is why the card asks this object directly.
///
/// And one more, found later, in front of the user:
///
/// - **WebKit takes Now Playing late.** It claims the Mac's play/pause only
///   once the video makes a sound, and at launch that was anywhere from one to
///   thirty-four seconds after the page was asked for, measured on one Mac in
///   one afternoon. Until then the play key, a tap on the headphones or the
///   system's own toggle went to whatever played last — and *started* it:
///   somebody's paused Spotify or YouTube tab, out of nowhere, just as Notchy
///   said hello, and the card then stepped aside for it. So the player claims
///   Now Playing itself the moment the music is asked for
///   (``claimNowPlaying()``), and gives it back when the music steps aside or
///   stops.
///
/// Nothing runs until the first `play()`, and a player that steps aside for
/// another app is torn down, not paused: the island owes 0 % CPU when hidden,
/// and a parked YouTube page is not that.
@MainActor
final class ChristmasMusicPlayer: NSObject, ObservableObject {
    static let shared = ChristmasMusicPlayer()

    /// Frank Sinatra's "Silent Night", from his own channel: two and a half
    /// minutes, looped.
    ///
    /// It was "Vintage Christmas Songs 50s 60s 70s" from Silent Christmas
    /// (`asv5QPt2UQM`) until YouTube closed that channel in December 2026. A
    /// video that is gone fails without a word on screen: the page only
    /// reports `auth`, logged as `christmas: page error: auth` in media.log,
    /// and the island stays silent. An official artist channel is the safer
    /// home for it.
    static let videoID = "iUnWS9R2RUo"

    /// How loud the music plays, in YouTube's own player, out of 100: half, so
    /// the hello is music and not a blast at whatever the Mac's volume is.
    static let volume = 50

    /// Who is embedding, for YouTube's embedder check.
    private static let referer = "https://louis-cfm.github.io/coucou/"

    /// The name of the bridge's message handler.
    private static let handlerName = "notchyChristmas"

    private static let safariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
        + "(KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    /// The Christmas music is what the player card is showing. True from a
    /// `play()` until another app starts playing or the player is stopped —
    /// paused included, so pausing it does not hand the card back to whatever
    /// played last week.
    @Published private(set) var isActive = false
    @Published private(set) var isPlaying = false
    @Published private(set) var title = ""
    @Published private(set) var author = ""
    @Published private(set) var duration: Double = 0
    @Published private(set) var artwork: NSImage?

    /// When it last became the source. Another app still reports itself as
    /// playing for a moment after it was told to pause, and that is not the
    /// user choosing it over the Christmas music.
    private(set) var activatedAt = Date.distantPast

    /// Where playback was at `anchorDate`, so the scrubber can move without a
    /// message from the page every frame.
    private var anchorTime: Double = 0
    private var anchorDate = Date()

    /// Where to pick up after the page was torn down.
    private var resumeAt: Double = 0

    /// The launch greeting starts it once per run, however often the greeting
    /// is replayed from the debug menu.
    private var startedWithGreeting = false

    /// Asked to play, and the page has not said it is playing yet. A pause in
    /// this window — the play key, pressed at a sudden sound — has no video to
    /// pause yet, so it takes the page down instead of being lost.
    private var starting = false

    /// What was registered with the Mac's remote commands while this is the
    /// music, so exactly that is taken back.
    private var commandTargets: [(command: MPRemoteCommand, target: Any)] = []

    private var window: NSWindow?
    private var webView: WKWebView?
    private var artworkTask: Task<Void, Never>?

    private override init() { super.init() }

    /// Where playback has got to, extrapolated from the last report.
    var elapsed: Double {
        guard isPlaying else { return anchorTime }
        let t = anchorTime + Date().timeIntervalSince(anchorDate)
        return duration > 0 ? min(t, duration) : t
    }

    // MARK: - Starting

    /// Called as the launch greeting begins. Plays only in season, with the
    /// setting on, and once per run.
    func startWithGreeting() {
        let state = AppState.shared
        guard !startedWithGreeting,
              IslandSnowLayer.seasonOpen(),
              state.christmasMusic,
              state.isEnabled
        else { return }
        startedWithGreeting = true
        play()
    }

    /// The Christmas music becomes what is playing.
    ///
    /// Whatever else was playing is paused first — two songs at once is never
    /// what a click on the folder meant.
    func play() {
        guard AppState.shared.isEnabled else { return }
        let other = NowPlayingController.shared.playbackState
        if other.isPlaying, !Self.isOwn(other.bundleIdentifier) {
            NowPlayingController.shared.pause()
        }
        activatedAt = Date()
        isActive = true
        starting = !isPlaying
        // Before the page, not once it plays: the play key belongs to this
        // music from the moment it is asked for.
        claimNowPlaying()
        if webView == nil {
            load()
        } else {
            run("window.__notchyChristmas && window.__notchyChristmas.play()")
        }
        loadArtwork()
    }

    func pause() {
        if starting {
            // Nothing has played yet, so there is no video to pause. The page
            // goes; the music stays on the card, paused where it was.
            tearDown()
            publishNowPlaying()
            log("paused before it started")
            return
        }
        run("window.__notchyChristmas && window.__notchyChristmas.pause()")
    }

    func toggle() {
        isPlaying || starting ? pause() : play()
    }

    func seek(to time: Double) {
        let t = max(0, duration > 0 ? min(time, duration - 1) : time)
        anchorTime = t
        anchorDate = Date()
        run("window.__notchyChristmas && window.__notchyChristmas.seek(\(t))")
        publishNowPlaying()
    }

    /// Another app started playing: the Christmas music steps aside, and its
    /// page goes with it. The folder brings it back from where it was.
    ///
    /// `source` is the app it stepped aside for, by bundle id, for the log:
    /// from the card, stepping aside looks exactly like a player that never
    /// started.
    func yield(to source: String) {
        guard isActive else { return }
        tearDown()
        isActive = false
        releaseNowPlaying()
        log("yielded to \(source) at \(Int(resumeAt)) s")
    }

    /// Off entirely: the setting, or Notchy's master switch.
    func stop() {
        guard isActive || webView != nil else { return }
        tearDown()
        isActive = false
        releaseNowPlaying()
    }

    /// Notchy's own bundle — what MediaRemote names while this player holds
    /// Now Playing (``claimNowPlaying()``).
    static func isOwn(_ bundleIdentifier: String) -> Bool {
        !bundleIdentifier.isEmpty && bundleIdentifier == Bundle.main.bundleIdentifier
    }

    // MARK: - The page

    private func load() {
        let config = WKWebViewConfiguration()
        // Nothing to remember between runs, and nothing of anyone's to share.
        config.websiteDataStore = .nonPersistent()
        // Starting without a click is the whole point.
        config.mediaTypesRequiringUserActionForPlayback = []
        // Off every screen, and must keep playing all the same.
        config.preferences.inactiveSchedulingPolicy = .none

        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: Self.bridge,
                                              injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true,
                                              in: .page))
        controller.add(self, contentWorld: .page, name: Self.handlerName)
        config.userContentController = controller

        let frame = NSRect(x: 0, y: 0, width: 480, height: 270)
        let view = WKWebView(frame: frame, configuration: config)
        view.customUserAgent = Self.safariUserAgent

        // A web view that was never in a window never starts its media.
        let host = NSWindow(contentRect: frame.offsetBy(dx: -20000, dy: -20000),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.alphaValue = 0
        host.ignoresMouseEvents = true
        host.hasShadow = false
        host.isExcludedFromWindowsMenu = true
        host.collectionBehavior = [.transient, .ignoresCycle, .canJoinAllSpaces]
        host.contentView = view
        host.orderBack(nil)

        window = host
        webView = view

        var request = URLRequest(url: Self.embedURL(startingAt: resumeAt))
        request.setValue(Self.referer, forHTTPHeaderField: "Referer")
        view.load(request)
        log("page started at \(Int(resumeAt)) s")
    }

    private static func embedURL(startingAt seconds: Double) -> URL {
        var parts = URLComponents(string: "https://www.youtube-nocookie.com/embed/\(videoID)")!
        parts.queryItems = [
            URLQueryItem(name: "autoplay", value: "1"),
            URLQueryItem(name: "loop", value: "1"),
            URLQueryItem(name: "playlist", value: videoID),
            URLQueryItem(name: "start", value: String(Int(seconds))),
        ]
        return parts.url!
    }

    private func tearDown() {
        resumeAt = elapsed
        starting = false
        isPlaying = false
        anchorTime = resumeAt
        guard let view = webView else { return }
        view.stopLoading()
        // Unloading the page is what actually stops the sound; a web view kept
        // alive by anything at all would otherwise carry on singing.
        view.loadHTMLString("", baseURL: nil)
        view.configuration.userContentController.removeScriptMessageHandler(forName: Self.handlerName,
                                                                            contentWorld: .page)
        window?.contentView = nil
        window?.orderOut(nil)
        window?.close()
        window = nil
        webView = nil
        log("page stopped")
    }

    private func run(_ script: String) {
        webView?.evaluateJavaScript(script, completionHandler: nil)
    }

    /// The video's own thumbnail, from the same service the music comes from.
    /// The 16:9 frame is cropped square by the card, which is what every
    /// player's art does. Also asked for by the album on the left of the card,
    /// so it wears its cover before the first click; once is enough.
    func loadArtwork() {
        guard artwork == nil, artworkTask == nil else { return }
        let id = Self.videoID
        artworkTask = Task { [weak self] in
            for name in ["maxresdefault", "mqdefault"] {
                guard let url = URL(string: "https://i.ytimg.com/vi/\(id)/\(name).jpg"),
                      let (data, response) = try? await URLSession.shared.data(from: url),
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      let image = NSImage(data: data)
                else { continue }
                self?.artwork = image
                break
            }
            self?.artworkTask = nil
        }
    }

    // MARK: - Reports from the page

    fileprivate func handle(_ body: Any) {
        guard let report = body as? [String: Any] else { return }
        if let error = report["error"] as? String, !error.isEmpty {
            log("page error: \(error)")
        }
        if let t = report["t"] as? Double {
            anchorTime = t
            anchorDate = Date()
        }
        if let d = report["d"] as? Double, d.isFinite, d > 0, d != duration { duration = d }
        if let playing = report["playing"] as? Bool {
            if playing { starting = false }
            if playing != isPlaying { isPlaying = playing }
        }
        if let t = report["title"] as? String, !t.isEmpty, t != title { title = t }
        if let a = report["author"] as? String, !a.isEmpty, a != author { author = a }
        publishNowPlaying()
    }

    // MARK: - The Mac's Now Playing

    /// Makes this music the Mac's Now Playing: the play key, the headphones and
    /// Control Center act on it, and on nothing that played before it.
    ///
    /// Needs no sound from this process — the system takes the claim from the
    /// info and the handlers alone, which is the point: it holds before the
    /// page has played a note.
    private func claimNowPlaying() {
        if commandTargets.isEmpty {
            let center = MPRemoteCommandCenter.shared()
            let commands: [(MPRemoteCommand, (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus)] = [
                (center.playCommand, Self.handler { $0.play() }),
                (center.pauseCommand, Self.handler { $0.pause() }),
                (center.togglePlayPauseCommand, Self.handler { $0.toggle() }),
                (center.changePlaybackPositionCommand, Self.seekHandler),
            ]
            commandTargets = commands.map { command, handler in
                command.isEnabled = true
                return (command, command.addTarget(handler: handler))
            }
        }
        publishNowPlaying()
    }

    /// The track as the card shows it — and playing from the moment it is asked
    /// for, since a claim made "paused" would not take the play key from the
    /// app that had it.
    private func publishNowPlaying() {
        guard isActive, !commandTargets.isEmpty else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title.isEmpty ? L("Notchy's Christmas music") : title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if !author.isEmpty { info[MPMediaItemPropertyArtist] = author }
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        center.playbackState = isPlaying || starting ? .playing : .paused
    }

    /// Hands Now Playing back. Whatever played before becomes the system's
    /// again — paused, as it was.
    private func releaseNowPlaying() {
        guard !commandTargets.isEmpty else { return }
        for (command, target) in commandTargets { command.removeTarget(target) }
        commandTargets.removeAll()
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
    }

    /// A remote-command handler that does its work on the main actor.
    ///
    /// Built outside the class's isolation on purpose. MediaPlayer promises no
    /// particular queue for handlers, and a closure written inside this
    /// @MainActor type would carry a main-queue assertion to whichever one it
    /// is called on — a SIGTRAP, not a build error. This one only hops.
    nonisolated private static func handler(
        _ action: @escaping @MainActor @Sendable (ChristmasMusicPlayer) -> Void
    ) -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { _ in
            Task { @MainActor in action(ChristmasMusicPlayer.shared) }
            return .success
        }
    }

    /// The scrubber in Control Center.
    nonisolated private static func seekHandler(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
        let position = event.positionTime
        Task { @MainActor in ChristmasMusicPlayer.shared.seek(to: position) }
        return .success
    }

    private func log(_ line: String) {
        appendAppLog("media.log", "christmas: \(line)")
    }

    /// Watches the page's `<video>` and reports on it: at once for play, pause
    /// and seek, and every five seconds otherwise — the card extrapolates in
    /// between. `ended` restarts it, in case the embed's own loop does not.
    ///
    /// It also sets the volume, on every start, before a sound is made. YouTube
    /// puts its own player's level back on the `<video>` (100, with nothing
    /// remembered), so the level goes to the player; the element is set as
    /// well for the instant before the player takes it. `play` fires ahead of
    /// the audio and does not bubble, hence listening for it on the way down.
    private static let bridge = #"""
    (() => {
      if (window.__notchyChristmas) return;
      const post = (m) => { try { window.webkit.messageHandlers.notchyChristmas.postMessage(m); } catch (_) {} };
      const player = () => document.querySelector('#movie_player');
      const VOLUME = \#(volume);
      const level = (v) => {
        try { const p = player(); if (p && p.setVolume) p.setVolume(VOLUME); } catch (_) {}
        if (v) v.volume = VOLUME / 100;
      };
      document.addEventListener('play', (e) => {
        if (e.target instanceof HTMLMediaElement) level(e.target);
      }, true);
      let video = null, last = 0;
      const report = (now) => {
        if (!video) return;
        const at = Date.now();
        if (!now && at - last < 5000) return;
        last = at;
        let data = {};
        try { data = (player() && player().getVideoData && player().getVideoData()) || {}; } catch (_) {}
        post({
          playing: !video.paused && !video.ended,
          t: video.currentTime || 0,
          d: isFinite(video.duration) ? video.duration : 0,
          title: data.title || '',
          author: data.author || '',
          error: data.errorCode || ''
        });
      };
      const attach = (v) => {
        video = v;
        level(v);
        ['play', 'playing', 'pause', 'seeked', 'durationchange', 'loadedmetadata'].forEach((e) =>
          v.addEventListener(e, () => report(true)));
        v.addEventListener('timeupdate', () => report(false));
        v.addEventListener('ended', () => { v.currentTime = 0; v.play().catch(() => {}); });
        report(true);
      };
      window.__notchyChristmas = {
        play: () => { if (video) video.play().catch(() => {}); },
        pause: () => { if (video) video.pause(); },
        seek: (t) => { if (video) { video.currentTime = t; report(true); } }
      };
      const find = () => {
        const v = document.querySelector('video');
        if (v) { attach(v); return true; }
        return false;
      };
      if (!find()) {
        const poll = setInterval(() => { if (find()) clearInterval(poll); }, 250);
        setTimeout(() => {
          clearInterval(poll);
          if (!video) {
            let code = 'no video';
            try { code = (player() && player().getVideoData && player().getVideoData().errorCode) || code; } catch (_) {}
            post({ error: code });
          }
        }, 20000);
      }
    })();
    """#
}

extension ChristmasMusicPlayer: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame else { return }
        handle(message.body)
    }
}
#endif
