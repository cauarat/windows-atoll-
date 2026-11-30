import CoreGraphics
import Foundation

/// One of an app's windows, or one of a browser's tabs, as the ring lists it
/// in that app's fan.
struct AppRingWindow: Equatable, Sendable, Identifiable {
    enum Kind: String, Sendable { case window, tab }

    let id: String
    let kind: Kind
    let title: String
    /// A tab's site, to tell two tabs with the same title apart.
    var host: String? = nil
    var minimized = false
    /// The window server's number for the window — for a tab, its window's:
    /// what a preview is captured from and what raising looks for.
    var windowNumber: UInt32? = nil
    /// The browser's own id for a tab's window, and the tab's place in it,
    /// counted from 1: what the script that brings it forward names.
    var scriptWindow: String? = nil
    var tabIndex: Int? = nil
    /// The tab its window shows. It borrows the window's preview; a tab
    /// behind it has none of its own to show.
    var showing = false
}

/// A window as Accessibility describes it.
struct AppRingAXWindow: Equatable, Sendable {
    var role = "AXWindow"
    var subrole = "AXStandardWindow"
    var title = ""
    var minimized = false
    /// Global, in Accessibility's space: top left of the primary display, y down.
    var frame = CGRect.zero
    var windowNumber: UInt32? = nil
}

/// A browser window as its own scripting describes it.
struct AppRingScriptWindow: Equatable, Sendable {
    struct Tab: Equatable, Sendable {
        var title: String
        var url: String
    }

    var id: String
    var minimized = false
    var visible = true
    /// The same space as `AppRingAXWindow.frame`.
    var bounds: CGRect? = nil
    /// The tab it shows, counted from 1.
    var current = 1
    var tabs: [Tab] = []
}

/// An app's windows on the ring: which count, in which order, how a browser's
/// tabs stand in for its windows, the numbers on the icon, and the column of
/// cards beside the ring when the pointer rests on it.
///
/// Pure, so the Windows twin is held to the same answers
/// (`tests/fixtures/app-ring/windows.tsv`). The census that feeds it is
/// `AppRingWindowCensus`; the previews, `AppRingThumbnails`.
enum AppRingWindows {

    // MARK: Numbers (points)

    /// Smaller than this on either side is a strip, a handle or a helper,
    /// not a window anybody would count.
    static let minSide: CGFloat = 40
    /// One window: a card in a column beside the ring, Beckon's way — its
    /// picture when there is one, its app's icon and its title when not.
    static let card = CGSize(width: 128, height: 80)
    static let cardGap: CGFloat = 8
    static let cardCorner: CGFloat = 10
    /// From the ring's outer edge to the column.
    static let columnGap: CGFloat = 18
    /// The most cards shown at once; the rest scroll.
    static let columnCardsMax = 8
    /// Resting on the first or last card of a longer column scrolls it a
    /// card this often.
    static let columnScrollInterval: Double = 0.15
    /// The number of windows on the icon: a dark capsule at its bottom right.
    static let badgeHeight: CGFloat = 16
    static let badgeOffset: CGFloat = 18
    static let badgeMax = 99
    /// The app's notifications, as the Dock shows them: a red capsule at the
    /// icon's top right, so it never sits on the number of windows.
    static let notificationHeight: CGFloat = 18
    static let notificationOffset: CGFloat = 18
    static let notificationColor = "#FF3B30"
    /// A minimised window, or a tab in one, is drawn at this opacity.
    static let minimizedOpacity: Double = 0.45

    // MARK: Which windows count

    /// A window a person would call one: a standard window, big enough to
    /// hold something. Dialogs, sheets, palettes, tooltips and the strips
    /// some apps keep off screen are not. A minimised window always counts —
    /// Accessibility reports the size it will come back at.
    static func qualifies(_ w: AppRingAXWindow) -> Bool {
        guard w.role == "AXWindow", w.subrole == "AXStandardWindow" else { return false }
        return w.minimized || (w.frame.width >= minSide && w.frame.height >= minSide)
    }

    /// An app's windows, front to back: those on screen in Accessibility's
    /// own order (it lists them front first), then the minimised ones. `app`
    /// keeps two apps' windows apart when the window server's number is not
    /// known.
    static func windows(_ ax: [AppRingAXWindow], app: String) -> [AppRingWindow] {
        var shown: [AppRingWindow] = []
        var minimized: [AppRingWindow] = []
        for (i, w) in ax.enumerated() where qualifies(w) {
            let id = "w" + (w.windowNumber.map(String.init) ?? "\(app).\(i)")
            let item = AppRingWindow(id: id, kind: .window, title: w.title, minimized: w.minimized,
                                     windowNumber: w.windowNumber)
            if w.minimized { minimized.append(item) } else { shown.append(item) }
        }
        return shown + minimized
    }

    // MARK: Browsers

    /// How a browser is asked for its tabs. Safari and the browsers built on
    /// Chromium answer the same few questions, each in its own words.
    enum Dialect: String, Sendable { case safari, chromium }

    static let browsers: [String: Dialect] = [
        "com.apple.Safari": .safari,
        "com.apple.SafariTechnologyPreview": .safari,
        "com.google.Chrome": .chromium,
        "com.google.Chrome.beta": .chromium,
        "com.google.Chrome.dev": .chromium,
        "com.google.Chrome.canary": .chromium,
        "org.chromium.Chromium": .chromium,
        "com.brave.Browser": .chromium,
        "com.microsoft.edgemac": .chromium,
        "com.vivaldi.Vivaldi": .chromium,
        "company.thebrowser.Browser": .chromium,
    ]

    /// A browser's tabs in place of its windows: every tab of every window
    /// its scripting lists, those of windows on screen first, each window's
    /// tabs in the tab bar's order. A window the script does not list — a
    /// DevTools window, a picture in picture — still counts, as a window,
    /// after the tabs. A window the script lists and Accessibility does not
    /// (one on another Space) keeps its tabs: they can still be brought
    /// forward by the script alone.
    ///
    /// `windows`: the browser's windows as `windows(_:app:)` gave them;
    /// `frames`: where each of them is, by id. `numbered`: the script's ids
    /// are the window server's numbers (Safari's are).
    static func tabs(script: [AppRingScriptWindow], windows: [AppRingWindow], frames: [String: CGRect],
                     numbered: Bool, app: String) -> [AppRingWindow] {
        var unmatched = windows
        var shown: [AppRingWindow] = []
        var minimized: [AppRingWindow] = []
        for (n, sw) in script.enumerated() where sw.visible || sw.minimized {
            let match = matchIndex(sw, in: unmatched, frames: frames, numbered: numbered)
            let window = match.map { unmatched.remove(at: $0) }
            let key = window?.windowNumber.map(String.init) ?? "\(app).s\(sw.id.isEmpty ? String(n) : sw.id)"
            let current = min(max(sw.current, 1), max(sw.tabs.count, 1))
            for (k, tab) in sw.tabs.enumerated() {
                let item = AppRingWindow(id: "t\(key).\(k + 1)", kind: .tab, title: tab.title,
                                         host: host(tab.url), minimized: sw.minimized,
                                         windowNumber: window?.windowNumber,
                                         scriptWindow: sw.id, tabIndex: k + 1, showing: k + 1 == current)
                if sw.minimized { minimized.append(item) } else { shown.append(item) }
            }
        }
        return shown + minimized + unmatched
    }

    /// Which of `candidates` a script's window is. Safari's id is the window
    /// server's number; a Chromium browser's is its own, so there the frame
    /// says, and when two windows share a frame, the title of the tab each
    /// shows.
    static func matchIndex(_ sw: AppRingScriptWindow, in candidates: [AppRingWindow],
                           frames: [String: CGRect], numbered: Bool) -> Int? {
        if numbered, let number = UInt32(sw.id) {
            if let i = candidates.firstIndex(where: { $0.windowNumber == number }) { return i }
        }
        guard let b = sw.bounds else { return nil }
        let same = candidates.indices.filter { i in
            guard candidates[i].minimized == sw.minimized, let f = frames[candidates[i].id] else { return false }
            return abs(f.minX - b.minX) <= 2 && abs(f.minY - b.minY) <= 2
                && abs(f.width - b.width) <= 2 && abs(f.height - b.height) <= 2
        }
        if same.count <= 1 { return same.first }
        let shows = sw.tabs.indices.contains(sw.current - 1) ? sw.tabs[sw.current - 1].title : ""
        return same.first { !shows.isEmpty && candidates[$0].title.hasPrefix(shows) } ?? same.first
    }

    /// A tab's site, without the "www." that every other one has too.
    static func host(_ url: String) -> String? {
        guard let h = URL(string: url)?.host, !h.isEmpty else { return nil }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    // MARK: The numbers on the icon

    /// Nil when there is nothing to count: an app that is open with no
    /// window keeps only its running dot.
    static func badge(_ count: Int) -> String? {
        if count <= 0 { return nil }
        return count > badgeMax ? "\(badgeMax)+" : String(count)
    }

    /// The Dock's label for an app, as the ring shows it: nothing for none,
    /// a count past 99 as "99+", a short mark (a dot, a "!") as the Dock has
    /// it, and longer words as a dot — the capsule is for a glance, not a
    /// sentence.
    static func notificationBadge(_ label: String?) -> String? {
        guard let text = label?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        let digits = text.filter { $0 != "," && $0 != "." && $0 != " " }
        if let n = Int(digits) {
            if n <= 0 { return nil }
            return n > badgeMax ? "\(badgeMax)+" : String(n)
        }
        return text.count > 3 ? "•" : text
    }

    // MARK: The column

    struct Column: Equatable, Sendable {
        /// Relative to the ring's centre, y down.
        var frame: CGRect
        var onRight: Bool
        /// How many cards show at once; the rest scroll.
        var rows: Int
    }

    static func columnHeight(rows: Int) -> CGFloat {
        CGFloat(rows) * card.height + CGFloat(max(rows - 1, 0)) * cardGap
    }

    /// Where an app's windows go: a column of cards beside the ring, on the
    /// side its slot is on unless only the other has room, centred on the
    /// slot's height and kept on the screen. `center` and `frame` (the
    /// screen's visible part) share one space with y down.
    static func column(geometry g: AppRingGeometry, slot: Int, count: Int,
                       center: CGPoint, frame: CGRect) -> Column {
        let anchor = g.angle(ofSlot: slot)
        let m = AppRingCatalog.screenMargin
        let fit = Int((frame.height - 2 * m + cardGap) / (card.height + cardGap))
        let rows = max(1, min(count, columnCardsMax, fit))
        let height = columnHeight(rows: rows)
        let roomRight = frame.maxX - m - (center.x + g.outer + columnGap)
        let roomLeft = (center.x - g.outer - columnGap) - (frame.minX + m)
        var right = sin(anchor) >= -0.05
        if right, roomRight < card.width, roomLeft > roomRight { right = false }
        if !right, roomLeft < card.width, roomRight > roomLeft { right = true }
        let x = right ? center.x + g.outer + columnGap : center.x - g.outer - columnGap - card.width
        let anchorY = center.y + AppRingGeometry.offset(angle: anchor, distance: g.radius).dy
        let y = max(frame.minY + m, min(frame.maxY - m - height, anchorY - height / 2))
        return Column(frame: CGRect(x: x - center.x, y: y - center.y, width: card.width, height: height),
                      onRight: right, rows: rows)
    }

    /// The card under `p` (from the ring's centre), the column scrolled
    /// down `scroll` cards. The gap between the ring and the column, and
    /// the gaps between cards, count for the card beside them: a flick
    /// toward a card that stops a little short still lands on it.
    static func row(at p: CGVector, column c: Column, scroll: Int, count: Int) -> Int? {
        let f = c.frame
        guard p.dx >= f.minX - columnGap, p.dx <= f.maxX + columnGap,
              p.dy >= f.minY, p.dy <= f.maxY else { return nil }
        let i = min(Int((p.dy - f.minY) / (card.height + cardGap)), c.rows - 1)
        let k = scroll + i
        return k < count ? k : nil
    }

    /// Scrolled just enough that card `focus` shows.
    static func scroll(keeping focus: Int, from scroll: Int, rows: Int, count: Int) -> Int {
        var s = scroll
        if focus < s { s = focus } else if focus >= s + rows { s = focus - rows + 1 }
        return min(max(s, 0), max(count - rows, 0))
    }

    /// A card's top, relative to the column's frame, as drawn.
    static func rowTop(_ visibleIndex: Int) -> CGFloat {
        CGFloat(visibleIndex) * (card.height + cardGap)
    }
}

extension AppRingWindows {

    /// The table as tab-separated lines, for the parity test and for reading
    /// at a glance. Numbers with three decimals.
    static func dumpLines() -> [String] {
        func n(_ v: CGFloat) -> String { String(format: "%.3f", Double(v)) }
        var out = [
            "minSide\t\(n(minSide))",
            "card\t\(n(card.width))x\(n(card.height))",
            "cardGap\t\(n(cardGap))",
            "cardCorner\t\(n(cardCorner))",
            "columnGap\t\(n(columnGap))",
            "columnCardsMax\t\(columnCardsMax)",
            "columnScrollInterval\t\(String(format: "%.3f", columnScrollInterval))",
            "badgeHeight\t\(n(badgeHeight))",
            "badgeOffset\t\(n(badgeOffset))",
            "badgeMax\t\(badgeMax)",
            "notificationHeight\t\(n(notificationHeight))",
            "notificationOffset\t\(n(notificationOffset))",
            "notificationColor\t\(notificationColor)",
            "minimizedOpacity\t\(String(format: "%.3f", minimizedOpacity))",
        ]
        for c in [0, 1, 9, 99, 100, 250] { out.append("badge.\(c)\t\(badge(c) ?? "-")") }
        for label in ["", " ", "0", "3", "11", "99", "100", "1,234", "•", "!", "New", "Updated"] {
            out.append("notification.\(label)\t\(notificationBadge(label) ?? "-")")
        }

        let cases: [(String, AppRingAXWindow)] = [
            ("standard", AppRingAXWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 600))),
            ("dialog", AppRingAXWindow(subrole: "AXDialog", frame: CGRect(x: 0, y: 0, width: 400, height: 200))),
            ("floating", AppRingAXWindow(subrole: "AXFloatingWindow", frame: CGRect(x: 0, y: 0, width: 300, height: 300))),
            ("sheet", AppRingAXWindow(role: "AXSheet", subrole: "", frame: CGRect(x: 0, y: 0, width: 400, height: 300))),
            ("strip", AppRingAXWindow(frame: CGRect(x: 0, y: 0, width: 1512, height: 33))),
            ("tiny", AppRingAXWindow(frame: CGRect(x: 0, y: 0, width: 1, height: 1))),
            ("minimized", AppRingAXWindow(minimized: true, frame: CGRect(x: 0, y: 0, width: 1, height: 1))),
        ]
        for (name, w) in cases { out.append("qualifies.\(name)\t\(qualifies(w) ? 1 : 0)") }

        let ax = [
            AppRingAXWindow(title: "A", minimized: true, frame: CGRect(x: 0, y: 0, width: 800, height: 600), windowNumber: 11),
            AppRingAXWindow(title: "B", frame: CGRect(x: 0, y: 0, width: 800, height: 600), windowNumber: 12),
            AppRingAXWindow(subrole: "AXDialog", title: "C", frame: CGRect(x: 0, y: 0, width: 400, height: 200), windowNumber: 13),
            AppRingAXWindow(title: "D", frame: CGRect(x: 10, y: 10, width: 900, height: 700)),
        ]
        out.append("order\t" + windows(ax, app: "app").map { "\($0.id):\($0.title)\($0.minimized ? "~" : "")" }
            .joined(separator: ","))

        // A browser: two windows its script lists (one matched by number, one
        // by frame), one window it does not (DevTools), one on another Space.
        let frames: [String: CGRect] = [
            "w21": CGRect(x: 0, y: 0, width: 1200, height: 800),
            "w22": CGRect(x: 40, y: 40, width: 1000, height: 700),
            "w23": CGRect(x: 80, y: 80, width: 600, height: 400),
        ]
        let browserWindows = [
            AppRingWindow(id: "w21", kind: .window, title: "News", windowNumber: 21),
            AppRingWindow(id: "w22", kind: .window, title: "Mail - Inbox", windowNumber: 22),
            AppRingWindow(id: "w23", kind: .window, title: "DevTools", windowNumber: 23),
        ]
        let script = [
            AppRingScriptWindow(id: "21", current: 2, tabs: [.init(title: "Docs", url: "https://www.example.com/a"),
                                                             .init(title: "News", url: "https://news.example.org/")]),
            AppRingScriptWindow(id: "907", bounds: CGRect(x: 41, y: 39, width: 1000, height: 701), current: 1,
                                tabs: [.init(title: "Mail", url: "https://mail.example.com/")]),
            AppRingScriptWindow(id: "908", minimized: true, bounds: CGRect(x: 0, y: 0, width: 500, height: 500),
                                current: 1, tabs: [.init(title: "Later", url: "about:blank")]),
            AppRingScriptWindow(id: "909", visible: false, tabs: [.init(title: "Hidden", url: "https://x.test/")]),
        ]
        func said(_ list: [AppRingWindow]) -> String {
            list.map { w in
                [w.id, w.kind.rawValue, w.title, w.host ?? "-", w.windowNumber.map(String.init) ?? "-",
                 w.scriptWindow ?? "-", w.tabIndex.map(String.init) ?? "-",
                 (w.showing ? "s" : "") + (w.minimized ? "~" : "")].joined(separator: "|")
            }.joined(separator: ",")
        }
        out.append("tabs.safari\t" + said(tabs(script: script, windows: browserWindows, frames: frames,
                                                 numbered: true, app: "b")))
        out.append("tabs.chromium\t" + said(tabs(script: script, windows: browserWindows, frames: frames,
                                                   numbered: false, app: "b")))
        for url in ["https://www.example.com/x", "http://sub.example.org:8080/", "about:blank", "file:///tmp/a.html"] {
            out.append("host.\(url)\t\(host(url) ?? "-")")
        }

        let g = AppRingGeometry(slotCount: 16)
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let mid = CGPoint(x: 720, y: 450)
        func said(_ c: Column) -> String {
            "\(c.onRight ? "right" : "left") rows=\(c.rows) x=\(n(c.frame.minX)) y=\(n(c.frame.minY)) "
                + "w=\(n(c.frame.width)) h=\(n(c.frame.height))"
        }
        for (name, center, slot, count) in [("mid.right.1", mid, 4, 1), ("mid.right.2", mid, 4, 2),
                                            ("mid.right.30", mid, 4, 30), ("mid.left.3", mid, 12, 3),
                                            ("mid.top.5", mid, 0, 5), ("mid.bottom.5", mid, 8, 5),
                                            ("edge.right.4", CGPoint(x: 1180, y: 450), 4, 4),
                                            ("edge.left.4", CGPoint(x: 260, y: 450), 12, 4),
                                            ("low.right.6", CGPoint(x: 720, y: 760), 6, 6),
                                            ("short.right.12", mid, 4, 12)] {
            let frame = name.hasPrefix("short") ? CGRect(x: 0, y: 0, width: 1440, height: 400) : screen
            out.append("column.\(name)\t" + said(column(geometry: g, slot: slot, count: count, center: center, frame: frame)))
        }
        let c = column(geometry: g, slot: 4, count: 30, center: mid, frame: screen)
        for (name, p) in [("first", CGVector(dx: c.frame.midX, dy: c.frame.minY + 1)),
                          ("third", CGVector(dx: c.frame.midX, dy: c.frame.minY + rowTop(2) + card.height / 2)),
                          ("gap", CGVector(dx: c.frame.midX, dy: c.frame.minY + rowTop(1) - cardGap / 2)),
                          ("short", CGVector(dx: c.frame.minX - columnGap + 1, dy: c.frame.minY + rowTop(1) + 4)),
                          ("beyond", CGVector(dx: c.frame.maxX + columnGap + 1, dy: c.frame.midY)),
                          ("above", CGVector(dx: c.frame.midX, dy: c.frame.minY - 1)),
                          ("last", CGVector(dx: c.frame.midX, dy: c.frame.maxY))] {
            for s in [0, 5] {
                out.append("row.\(name).\(s)\t\(row(at: p, column: c, scroll: s, count: 30).map(String.init) ?? "-")")
            }
        }
        for (focus, from) in [(0, 0), (7, 0), (8, 0), (29, 0), (3, 12), (25, 25)] {
            out.append("scroll.\(focus).\(from)\t\(scroll(keeping: focus, from: from, rows: 8, count: 30))")
        }
        return out
    }
}
