import AppKit

/// Counts what `RecapRules` tells at the turn of the year. The numbers are in
/// this Mac's preferences and go nowhere else.
@MainActor
final class Recap {
    static let shared = Recap()

    private enum Key {
        static let replies = "recapReplies", open = "recapOpen", since = "recapSince"
    }
    private let store = UserDefaults.standard
    /// Up to where the time is written down, on a clock that stops in sleep.
    private var from: Double?
    private var timer: Timer?
    private var watches: [NSObjectProtocol] = []

    private init() {}

    func start() {
        guard from == nil else { return }
        from = ProcessInfo.processInfo.systemUptime
        if store.object(forKey: Key.since) == nil { store.set(Date(), forKey: Key.since) }

        let timer = Timer(timeInterval: RecapRules.every, repeats: true) { _ in
            MainActor.assumeIsolated { Recap.shared.save() }
        }
        timer.tolerance = RecapRules.slack
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let workspace = NSWorkspace.shared.notificationCenter, app = NotificationCenter.default
        for (center, name) in [(workspace, NSWorkspace.willSleepNotification),
                               (workspace, NSWorkspace.didWakeNotification),
                               (app, NSApplication.willTerminateNotification)] {
            watches.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Recap.shared.save() }
            })
        }
    }

    /// An answer that went.
    func answered() {
        store.set(store.integer(forKey: Key.replies) + 1, forKey: Key.replies)
    }

    private func save() {
        guard let from else { return }
        let now = ProcessInfo.processInfo.systemUptime
        self.from = now
        store.set(store.double(forKey: Key.open) + RecapRules.stretch(from: from, to: now), forKey: Key.open)
    }

    /// The numbers as they are now.
    func read() -> RecapRules.Count {
        save()
        let since = store.object(forKey: Key.since) as? Date
        #if DEBUG
        // `NOTCHY_RECAP=128,214` stands in for them, and is never written down.
        if var made = ProcessInfo.processInfo.environment["NOTCHY_RECAP"].flatMap(RecapRules.made) {
            made.since = since
            return made
        }
        #endif
        return .init(replies: store.integer(forKey: Key.replies), open: store.double(forKey: Key.open), since: since)
    }
}
