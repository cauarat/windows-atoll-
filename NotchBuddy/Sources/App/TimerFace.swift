import Foundation

/// What the timer shows: how a time is written, and how its wheels turn.
///
/// Pure: `windows/src/core/timerFace.ts` is the same, checked against
/// `tests/fixtures/timer-face.tsv`.
enum TimerFace {

    // MARK: Times

    /// `m:ss`, or `h:mm:ss` once there is an hour to show. A second that has
    /// begun counts, so it reads zero only when the time is up.
    static func clock(_ left: Double) -> String {
        let t = Int(max(0, left).rounded(.up))
        let h = t / 3600, m = t % 3600 / 60, s = t % 60
        return h > 0 ? "\(h):\(two(m)):\(two(s))" : "\(m):\(two(s))"
    }

    /// How long a timer was: `45 s`, `25 min`, `1 h 05`. The units are the
    /// same in every language the app speaks.
    static func length(_ total: Double) -> String {
        let t = Int(total.rounded())
        let h = t / 3600, m = t % 3600 / 60, s = t % 60
        if h > 0 { return m > 0 ? "\(h) h \(two(m))" : "\(h) h" }
        if m > 0 { return s > 0 ? "\(m) min \(s) s" : "\(m) min" }
        return "\(s) s"
    }

    private static func two(_ v: Int) -> String { v < 10 ? "0\(v)" : "\(v)" }

    /// When the figures next change, `left` seconds from the end: in how long.
    /// Figures drawn then, and only then, change on the second and not near it.
    static func nextTick(_ left: Double) -> Double {
        let part: Double = left - left.rounded(.down)
        return part > 0.0005 ? part : 1
    }

    // MARK: The wheels

    /// Hours, minutes, seconds: the highest number on each.
    static let tops = [23, 59, 59]
    static let row: Double = 30
    /// Rows either side of the middle that can be seen at all.
    static let around = 4

    struct Row: Equatable, Sendable {
        /// Degrees, away from the reader above and below the middle.
        var angle: Double
        var scale: Double
        var opacity: Double
    }

    /// How a row looks `d` rows from the middle, below it being positive.
    static func row(_ d: Double) -> Row {
        let far: Double = abs(d)
        return Row(angle: min(80, max(-80, -d * 24)), scale: 1 - min(0.24, far * 0.1),
                   opacity: min(1, max(0.12, 1 - far * 0.55)))
    }

    /// The row the wheel stops on when it is let go at `offset`, still moving
    /// at `speed` rows a second.
    static func stop(_ offset: Double, speed: Double, top: Int) -> Int {
        min(top, max(0, Int((offset + min(12, max(-12, speed * 0.18))).rounded())))
    }

    /// Typing on a wheel: two figures close together are one number, and one
    /// that would be too big starts again from the second.
    static func typed(_ before: Int?, _ digit: Int, top: Int) -> Int {
        guard let before else { return digit }
        let both = before % 10 * 10 + digit
        return both > top ? digit : both
    }
    /// How close together, in seconds.
    static let typing: Double = 1.2
}
