import Foundation

/// What somebody did with Notchy, for the turn of the year: how many messages
/// they answered from it, and how long it was open.
///
/// The rules alone, so the tests can hold them. `Recap` keeps the numbers.
enum RecapRules {
    struct Count: Equatable, Sendable {
        var replies = 0
        /// Seconds Notchy was open with the Mac awake.
        var open: Double = 0
        /// The day it began to count.
        var since: Date?
    }

    /// A number worth telling. None of them, and there is no recap.
    enum Tile: Equatable, Sendable {
        case replies(Int), hours(Int)
        var value: Int { switch self { case .replies(let n), .hours(let n): n } }
    }

    static func tiles(_ count: Count) -> [Tile] {
        let hours = Int(count.open / 3600)
        return (count.replies >= 1 ? [.replies(count.replies)] : []) + (hours >= 1 ? [.hours(hours)] : [])
    }

    /// How often the time so far is written down. A timer nobody waits for: it
    /// may come with whatever else wakes the Mac.
    static let every: Double = 600
    static let slack: Double = 120

    /// What passed between two readings of the clock that stops with the Mac.
    /// Back in time or far too long is not time anybody had it open.
    static func stretch(from: Double, to: Double) -> Double {
        let t = to - from
        return t > 0 && t <= 3 * every ? t : 0
    }

    /// `128,214`: replies and hours, for looking at it.
    static func made(_ text: String) -> Count? {
        let n = text.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        return n.count == 2 ? Count(replies: n[0], open: Double(n[1]) * 3600) : nil
    }
}
