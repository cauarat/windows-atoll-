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
/// tabs stand in for its windows, the number on the icon, and where the
/// previews go when the pointer rests on it.
///
/// Pure, so the Windows twin is held to the same answers
/// (`tests/fixtures/app-ring/windows.tsv`). The census that feeds it is
/// `AppRingWindowCensus`; the previews, `AppRingThumbnails`.
enum AppRingWindows {

    // MARK: Numbers (points)

    /// Smaller than this on either side is a strip, a handle or a helper,
    /// not a window anybody would count.
    static let minSide: CGFloat = 40
    /// More than this many, and the fan becomes a list beside the ring.
    static let arcMax = 6
    /// A preview on the arc, or the card that stands in for one.
    static let tile = CGSize(width: 116, height: 76)
    static let tileGap: CGFloat = 12
    static let tileCorner: CGFloat = 9
    /// The list beside the ring.
    static let columnWidth: CGFloat = 264
    static let columnGap: CGFloat = 16
    static let columnPad: CGFloat = 6
    static let rowHeight: CGFloat = 40
    static let rowGap: CGFloat = 2
    static let rowPreview = CGSize(width: 48, height: 30)
    static let columnRowsMax = 10
    /// Resting on the first or last row of a list longer than it shows
    /// scrolls it a row this often.
    static let columnScrollInterval: Double = 0.15
    /// The number on the icon: a capsule at its bottom right.
    static let badgeHeight: CGFloat = 16
    static let badgeOffset: CGFloat = 18
    static let badgeMax = 99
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

    // MARK: The number on the icon

    /// Nil when there is nothing to count: an app that is open with no
    /// window keeps only its running dot.
    static func badge(_ count: Int) -> String? {
        if count <= 0 { return nil }
        return count > badgeMax ? "\(badgeMax)+" : String(count)
    }

    // MARK: The fan

    struct Column: Equatable, Sendable {
        /// Relative to the ring's centre, y down.
        var frame: CGRect
        var onRight: Bool
        /// How many rows show at once; the rest scroll.
        var rows: Int
    }

    enum Layout: Equatable, Sendable {
        /// Previews on an arc outside the ring, item by item: centres
        /// relative to the ring's centre.
        case arc([CGVector])
        case column(Column)
    }

    /// Where an app's previews go. Up to `arcMax` on an arc around its slot,
    /// when the arc fits on the screen; otherwise a list beside the ring, on
    /// the side the slot is on unless only the other has room.
    ///
    /// `center` and `frame` (the screen's visible part) share one space with
    /// y down.
    static func layout(geometry g: AppRingGeometry, slot: Int, count: Int,
                       center: CGPoint, frame: CGRect) -> Layout {
        let anchor = g.angle(ofSlot: slot)
        if count <= arcMax {
            let spots = arc(anchor: anchor, count: count, outer: g.outer)
            let room = frame.insetBy(dx: AppRingCatalog.screenMargin, dy: AppRingCatalog.screenMargin)
            let fits = spots.allSatisfy { s in
                room.contains(CGRect(x: center.x + s.dx - tile.width / 2, y: center.y + s.dy - tile.height / 2,
                                     width: tile.width, height: tile.height))
            }
            if fits { return .arc(spots) }
        }
        return .column(column(anchor: anchor, count: count, outer: g.outer, radius: g.radius,
                              center: center, frame: frame))
    }

    // MARK: Arc

    /// How far out a tile sits at angle `a`: its nearest edge `fanGap` past
    /// the band, whichever way it is turned to the ring.
    static func radial(_ a: Double, outer: CGFloat) -> CGFloat {
        outer + AppRingCatalog.fanGap
            + tile.width / 2 * CGFloat(abs(sin(a))) + tile.height / 2 * CGFloat(abs(cos(a)))
    }

    /// Half a tile measured along the ring at angle `a`.
    static func across(_ a: Double) -> CGFloat {
        tile.width / 2 * CGFloat(abs(cos(a))) + tile.height / 2 * CGFloat(abs(sin(a)))
    }

    /// The turn from one tile to the next going `dir` (+1 clockwise), taken
    /// at the angle between them: wide where tiles sit side by side, at 12
    /// and 6 o'clock, narrow where they stack, at 3 and 9.
    static func step(from a: Double, dir: Double, outer: CGFloat) -> Double {
        let first = Double(2 * across(a) + tileGap) / Double(radial(a, outer: outer))
        let mid = a + dir * first / 2
        return Double(2 * across(mid) + tileGap) / Double(radial(mid, outer: outer))
    }

    /// Whether, round `anchor`, clockwise is the way a row is read: down the
    /// right side, left to right along the top. Elsewhere the first preview
    /// goes at the other end, so the front window is always read first.
    static func readsClockwise(_ anchor: Double) -> Bool { cos(anchor) + sin(anchor) >= -1e-9 }

    /// Tile centres round `anchor`, the front window first in reading order.
    static func arc(anchor: Double, count: Int, outer: CGFloat) -> [CGVector] {
        guard count > 0 else { return [] }
        var angles = [Double](repeating: anchor, count: count)
        var lo: Int
        var hi: Int
        if count % 2 == 1 {
            lo = count / 2
            hi = lo
        } else {
            hi = count / 2
            lo = hi - 1
            let half = Double(2 * across(anchor) + tileGap) / Double(radial(anchor, outer: outer)) / 2
            angles[hi] = anchor + half
            angles[lo] = anchor - half
        }
        if hi + 1 < count {
            for k in (hi + 1)..<count { angles[k] = angles[k - 1] + step(from: angles[k - 1], dir: 1, outer: outer) }
        }
        if lo > 0 {
            for k in stride(from: lo - 1, through: 0, by: -1) {
                angles[k] = angles[k + 1] - step(from: angles[k + 1], dir: -1, outer: outer)
            }
        }
        if !readsClockwise(anchor) { angles.reverse() }
        return angles.map { AppRingGeometry.offset(angle: $0, distance: radial($0, outer: outer)) }
    }

    /// The tile a pointer means, `p` from the ring's centre: once past the
    /// band, the tile nearest its direction, unless it points between two by
    /// more than half the gap — or so far out that it has left them behind.
    static func arcItem(at p: CGVector, spots: [CGVector], outer: CGFloat) -> Int? {
        let d = AppRingGeometry.length(p)
        guard !spots.isEmpty, d > outer else { return nil }
        let a = AppRingGeometry.angle(of: p)
        var best: Int?
        var bestGap = Double.infinity
        for (k, s) in spots.enumerated() {
            let gap = AppRingGeometry.angularGap(a, AppRingGeometry.angle(of: s))
            if gap < bestGap - 1e-9 {
                best = k
                bestGap = gap
            }
        }
        guard let k = best else { return nil }
        let sk = AppRingGeometry.angle(of: spots[k])
        let reach = AppRingGeometry.length(spots[k]) + max(tile.width, tile.height) / 2 + AppRingCatalog.stickyReach
        let half = Double(across(sk) + tileGap / 2) / Double(AppRingGeometry.length(spots[k]))
        return bestGap <= half && d <= reach ? k : nil
    }

    // MARK: Column

    static func columnHeight(rows: Int) -> CGFloat {
        CGFloat(rows) * rowHeight + CGFloat(max(rows - 1, 0)) * rowGap + 2 * columnPad
    }

    static func column(anchor: Double, count: Int, outer: CGFloat, radius: CGFloat,
                       center: CGPoint, frame: CGRect) -> Column {
        let m = AppRingCatalog.screenMargin
        let fit = Int((frame.height - 2 * m - 2 * columnPad + rowGap) / (rowHeight + rowGap))
        let rows = max(1, min(count, columnRowsMax, fit))
        let height = columnHeight(rows: rows)
        let roomRight = frame.maxX - m - (center.x + outer + columnGap)
        let roomLeft = (center.x - outer - columnGap) - (frame.minX + m)
        var right = sin(anchor) >= -0.05
        if right, roomRight < columnWidth, roomLeft > roomRight { right = false }
        if !right, roomLeft < columnWidth, roomRight > roomLeft { right = true }
        let x = right ? center.x + outer + columnGap : center.x - outer - columnGap - columnWidth
        let anchorY = center.y + AppRingGeometry.offset(angle: anchor, distance: radius).dy
        let top = frame.minY + m
        let y = max(top, min(frame.maxY - m - height, anchorY - height / 2))
        return Column(frame: CGRect(x: x - center.x, y: y - center.y, width: columnWidth, height: height),
                      onRight: right, rows: rows)
    }

    /// The row under `p` (from the ring's centre), with the list scrolled
    /// down `scroll` rows.
    static func row(at p: CGVector, column c: Column, scroll: Int, count: Int) -> Int? {
        let f = c.frame
        guard p.dx >= f.minX, p.dx <= f.maxX, p.dy >= f.minY, p.dy <= f.maxY else { return nil }
        let y = p.dy - f.minY - columnPad
        guard y >= 0 else { return nil }
        let i = Int(y / (rowHeight + rowGap))
        guard i < c.rows else { return nil }
        let k = scroll + i
        return k < count ? k : nil
    }

    /// Scrolled just enough that row `focus` shows.
    static func scroll(keeping focus: Int, from scroll: Int, rows: Int, count: Int) -> Int {
        var s = scroll
        if focus < s { s = focus } else if focus >= s + rows { s = focus - rows + 1 }
        return min(max(s, 0), max(count - rows, 0))
    }

    /// A row's top, relative to the list's frame, as drawn.
    static func rowTop(_ visibleIndex: Int) -> CGFloat {
        columnPad + CGFloat(visibleIndex) * (rowHeight + rowGap)
    }
}

extension AppRingWindows {

    /// The table as tab-separated lines, for the parity test and for reading
    /// at a glance. Numbers with three decimals, angles in degrees.
    static func dumpLines() -> [String] {
        func n(_ v: CGFloat) -> String { String(format: "%.3f", Double(v)) }
        func a(_ v: Double) -> String { String(format: "%.3f", v * 180 / .pi) }
        var out = [
            "minSide\t\(n(minSide))",
            "arcMax\t\(arcMax)",
            "tile\t\(n(tile.width))x\(n(tile.height))",
            "tileGap\t\(n(tileGap))",
            "tileCorner\t\(n(tileCorner))",
            "columnWidth\t\(n(columnWidth))",
            "columnGap\t\(n(columnGap))",
            "columnPad\t\(n(columnPad))",
            "rowHeight\t\(n(rowHeight))",
            "rowGap\t\(n(rowGap))",
            "rowPreview\t\(n(rowPreview.width))x\(n(rowPreview.height))",
            "columnRowsMax\t\(columnRowsMax)",
            "columnScrollInterval\t\(String(format: "%.3f", columnScrollInterval))",
            "badgeHeight\t\(n(badgeHeight))",
            "badgeOffset\t\(n(badgeOffset))",
            "badgeMax\t\(badgeMax)",
            "minimizedOpacity\t\(String(format: "%.3f", minimizedOpacity))",
        ]
        for c in [0, 1, 9, 99, 100, 250] { out.append("badge.\(c)\t\(badge(c) ?? "-")") }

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

        for tier in [8, 16, 24] {
            let g = AppRingGeometry(slotCount: tier)
            for slot in [0, tier / 4, tier / 2, tier * 3 / 4] {
                for count in [1, 2, 6] {
                    let spots = arc(anchor: g.angle(ofSlot: slot), count: count, outer: g.outer)
                    out.append("arc.\(tier).\(slot).\(count)\t" + spots.map { "\(n($0.dx)),\(n($0.dy))" }.joined(separator: " "))
                }
            }
        }
        let g = AppRingGeometry(slotCount: 16)
        let spots = arc(anchor: g.angle(ofSlot: 4), count: 3, outer: g.outer)
        for (name, p) in [("on1", spots[1]), ("between", CGVector(dx: (spots[0].dx + spots[1].dx) / 2 + 400,
                                                                 dy: (spots[0].dy + spots[1].dy) / 2)),
                          ("inside", CGVector(dx: g.outer - 2, dy: 0)), ("far", CGVector(dx: 900, dy: 0))] {
            out.append("arcItem.\(name)\t\(arcItem(at: p, spots: spots, outer: g.outer).map(String.init) ?? "-")")
        }
        out.append("readsClockwise\t" + stride(from: 0, to: 360, by: 45).map { "\($0):\(readsClockwise(Double($0) * .pi / 180) ? 1 : 0)" }
            .joined(separator: ","))

        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let mid = CGPoint(x: 720, y: 450)
        for (name, center, slot, count) in [("mid.right.3", mid, 4, 3), ("mid.right.9", mid, 4, 9),
                                            ("mid.left.9", mid, 12, 9), ("mid.top.6", mid, 0, 6),
                                            ("edge.right.4", CGPoint(x: 1180, y: 450), 4, 4),
                                            ("edge.right.12", CGPoint(x: 1180, y: 450), 4, 12),
                                            ("low.left.30", CGPoint(x: 400, y: 640), 10, 30)] {
            switch layout(geometry: g, slot: slot, count: count, center: center, frame: screen) {
            case .arc(let s):
                out.append("layout.\(name)\tarc \(s.count)")
            case .column(let c):
                out.append("layout.\(name)\tcolumn \(c.onRight ? "right" : "left") rows=\(c.rows) "
                           + "x=\(n(c.frame.minX)) y=\(n(c.frame.minY)) w=\(n(c.frame.width)) h=\(n(c.frame.height))")
            }
        }
        let c = column(anchor: g.angle(ofSlot: 4), count: 30, outer: g.outer, radius: g.radius, center: mid, frame: screen)
        for (name, p) in [("first", CGVector(dx: c.frame.midX, dy: c.frame.minY + columnPad + 1)),
                          ("third", CGVector(dx: c.frame.midX, dy: c.frame.minY + rowTop(2) + rowHeight / 2)),
                          ("gap", CGVector(dx: c.frame.midX, dy: c.frame.minY + 2)),
                          ("outside", CGVector(dx: c.frame.maxX + 5, dy: c.frame.midY))] {
            for s in [0, 5] {
                out.append("row.\(name).\(s)\t\(row(at: p, column: c, scroll: s, count: 30).map(String.init) ?? "-")")
            }
        }
        for (focus, from) in [(0, 0), (9, 0), (10, 0), (29, 0), (3, 12), (25, 25)] {
            out.append("scroll.\(focus).\(from)\t\(scroll(keeping: focus, from: from, rows: 10, count: 30))")
        }
        return out
    }
}
