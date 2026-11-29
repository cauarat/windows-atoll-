import Foundation

/// The keyboard, while the ring is open for clicking.
///
/// ← and → walk the ring, ↑ goes into a fan (the Notchy slot, "+n") and ↓
/// comes back, Return runs what has focus, Esc steps back one level at a time
/// (filter, fan, ring), and typing jumps to the first item whose name starts
/// with what was typed, ignoring case and accents. Pure, like the rest of the
/// ring's rules, so the Windows twin answers the same.
struct AppRingNavigator: Equatable, Sendable {

    enum Key: Equatable, Sendable {
        case left, right, up, down, enter, escape, tab, backspace
        case text(String)
    }

    enum Effect: Equatable, Sendable {
        case none
        /// Focus moved; nil clears it.
        case focus(slot: Int?)
        case openFan(slot: Int)
        case focusFan(index: Int)
        case closeFan
        case commit(slot: Int)
        case commitFan(slot: Int, index: Int)
        case close
    }

    private(set) var focus: Int?
    private(set) var fanSlot: Int?
    private(set) var fanFocus = 0
    private(set) var filter = ""

    /// The pointer moved onto a slot: the keyboard carries on from there.
    mutating func pointerFocused(_ slot: Int?) {
        if fanSlot == nil { focus = slot }
    }

    /// `titles`: each slot's name, nil where the slot is empty. `fanCount`:
    /// how many items a slot fans out into, nil for a slot that has no fan.
    mutating func handle(_ key: Key, titles: [String?], fanCount: (Int) -> Int?) -> Effect {
        if let open = fanSlot {
            let count = fanCount(open) ?? 0
            switch key {
            case .left, .up:
                guard count > 0 else { return .none }
                fanFocus = (fanFocus + count - 1) % count
                return .focusFan(index: fanFocus)
            case .right, .tab:
                guard count > 0 else { return .none }
                fanFocus = (fanFocus + 1) % count
                return .focusFan(index: fanFocus)
            case .down, .escape:
                fanSlot = nil
                return .closeFan
            case .enter:
                return count > 0 ? .commitFan(slot: open, index: fanFocus) : .none
            case .backspace, .text:
                return .none
            }
        }

        switch key {
        case .left:
            return move(by: -1, titles: titles)
        case .right:
            return move(by: 1, titles: titles)
        case .up:
            guard let f = focus, let n = fanCount(f), n > 0 else { return .none }
            fanSlot = f
            fanFocus = 0
            return .openFan(slot: f)
        case .down:
            return .none
        case .enter:
            guard let f = focus else { return .none }
            if let n = fanCount(f), n > 0 {
                fanSlot = f
                fanFocus = 0
                return .openFan(slot: f)
            }
            return .commit(slot: f)
        case .escape:
            if !filter.isEmpty {
                filter = ""
                return .focus(slot: focus)
            }
            return .close
        case .tab:
            return jumpToMatch(titles: titles, after: focus)
        case .backspace:
            guard !filter.isEmpty else { return .none }
            filter.removeLast()
            return filter.isEmpty ? .focus(slot: focus) : jumpToMatch(titles: titles, after: nil)
        case .text(let s):
            let clean = s.filter { !$0.isNewline && $0 != "\t" }
            guard !clean.isEmpty else { return .none }
            filter += clean
            return jumpToMatch(titles: titles, after: nil)
        }
    }

    private mutating func move(by delta: Int, titles: [String?]) -> Effect {
        let n = titles.count
        guard n > 0, titles.contains(where: { $0 != nil }) else { return .none }
        // From nothing, → starts at Finder and ← at the slot just left of it.
        var i = focus ?? (delta > 0 ? n - 1 : 0)
        repeat { i = (i + delta + n) % n } while titles[i] == nil
        focus = i
        return .focus(slot: i)
    }

    private mutating func jumpToMatch(titles: [String?], after: Int?) -> Effect {
        guard !filter.isEmpty else { return .none }
        let matches = titles.indices.filter { i in titles[i].map { Self.matches($0, filter) } ?? false }
        guard !matches.isEmpty else {
            focus = nil
            return .focus(slot: nil)
        }
        let next = after.flatMap { a in matches.first { $0 > a } } ?? matches[0]
        focus = next
        return .focus(slot: next)
    }

    /// Whether a name answers to what was typed: its start, or the start of
    /// any of its words, ignoring case and accents ("ca" finds "Câmera").
    static func matches(_ title: String, _ typed: String) -> Bool {
        let t = fold(typed)
        guard !t.isEmpty else { return false }
        let name = fold(title)
        if name.hasPrefix(t) { return true }
        return name.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "." })
            .contains { $0.hasPrefix(t) }
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
