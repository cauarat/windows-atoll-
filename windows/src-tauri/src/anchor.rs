// Where the island sits on screen, and what that means inside its window —
// IslandAnchor.swift and src/core/anchor.ts, ported a third time.
//
// Three kinds of position. Six names put the island against the top or the
// bottom edge of the display; a dock holds it against the left or right edge,
// standing up as a tab; a dropped point puts it anywhere at all. `resolve`
// turns any of them into the one shape everything else is placed from, so
// nothing downstream has to know which it was given.
//
// Pure on purpose — no Tauri, no OS — so the table the Swift suite writes,
// tests/fixtures/island-anchor.tsv, is asserted here row for row by `cargo
// test` with no display attached. Where the three ports disagree, Rust puts the
// window in one place and the page draws the island in another: an island that
// is not where it looks, which is an island nobody can click. The operations
// are written in Swift's order, and `min` and `max` are Swift's, because the
// table holds Swift's doubles to the last bit.
//
// Everything is in logical pixels, y-down from the top-left, like the page;
// island.rs turns it into one monitor's physical pixels.

/// The island's own pinned edge for a bar: `Top` grows down, `Bottom` up.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Edge {
    Top,
    Bottom,
}

/// Where along that edge it sits.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Align {
    Left,
    Centre,
    Right,
}

/// The side of the display a docked island stands against.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Side {
    Left,
    Right,
}

impl Side {
    pub const ALL: [Side; 2] = [Side::Left, Side::Right];

    /// The word the preference spells it with: `left:0.42`.
    pub fn name(self) -> &'static str {
        match self {
            Side::Left => "left",
            Side::Right => "right",
        }
    }
}

/// A screen edge the island is pressed against: where its corners go square
/// and bleed into the bezel. The page draws the corners, so the PC only reads
/// this in the table's tests.
#[cfg_attr(not(test), allow(dead_code))]
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Bezel {
    Top,
    Bottom,
    Left,
    Right,
}

/// What the resting island looks like: the horizontal bar, or the tab a
/// docked island stands up into.
#[cfg_attr(not(test), allow(dead_code))]
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Form {
    Bar,
    Tab,
}

/// Prefix of a dropped point, as written into `Settings::position`.
pub const FREE_PREFIX: &str = "free:";

/// The six names, in the order Settings shows them — `POSITIONS` in
/// src/core/anchor.ts, `IslandAnchor.presets` — which is the order the zones
/// are built in too. What Settings calls them, and the two docks after them, is
/// the page's to say.
pub const PRESETS: [&str; 6] =
    ["top-left", "top-centre", "top-right", "bottom-left", "bottom-centre", "bottom-right"];

/// How near a spot a release still counts as aimed at it, in logical px.
///
/// Around each of the six names it is the margin of the zone a drag lights
/// up; along the top and bottom of the work area it is how close a dropped
/// island has to be to press itself flush against the edge. Hugging an edge —
/// square corners bleeding into the bezel, growing out of it — is most of what
/// the island looks like, so it is worth a band this wide to land on.
pub const MAGNET: f64 = 48.0;

// Swift's own `max` and `min`, not `f64`'s: they agree on every number but a
// signed zero, and the table tells "-0.0" from "0.0".

const fn max(x: f64, y: f64) -> f64 {
    if y >= x {
        y
    } else {
        x
    }
}

const fn min(x: f64, y: f64) -> f64 {
    if y < x {
        y
    } else {
        x
    }
}

fn clamp(v: f64, lo: f64, hi: f64) -> f64 {
    min(max(v, lo), hi)
}

#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub struct Size {
    pub w: f64,
    pub h: f64,
}

#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

/// y-down from the top-left, with CGRect's arithmetic in CGRect's order — what
/// the table was computed with.
#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

impl Rect {
    pub fn max_x(&self) -> f64 {
        self.x + self.w
    }

    pub fn max_y(&self) -> f64 {
        self.y + self.h
    }

    pub fn mid_x(&self) -> f64 {
        self.x + self.w / 2.0
    }

    pub fn mid_y(&self) -> f64 {
        self.y + self.h / 2.0
    }

    /// Half-open, like `CGRect.contains`: the right and bottom edges are outside.
    pub fn contains(&self, p: Point) -> bool {
        p.x >= self.x && p.x < self.max_x() && p.y >= self.y && p.y < self.max_y()
    }

    /// `CGRect.insetBy(dx:dy:)`: negative grows it.
    fn inset(&self, dx: f64, dy: f64) -> Rect {
        Rect { x: self.x + dx, y: self.y + dy, w: self.w - 2.0 * dx, h: self.h - 2.0 * dy }
    }

    /// `CGRect.intersection`, with CGRect's null rect for two that never meet.
    fn intersection(&self, other: &Rect) -> Rect {
        let x = max(self.x, other.x);
        let y = max(self.y, other.y);
        let x2 = min(self.max_x(), other.max_x());
        let y2 = min(self.max_y(), other.max_y());
        if x2 < x || y2 < y {
            return Rect { x: f64::INFINITY, y: f64::INFINITY, w: 0.0, h: 0.0 };
        }
        Rect { x, y, w: x2 - x, h: y2 - y }
    }
}

/// The sizes the arithmetic needs.
///
/// `rest` is the resting bar, which is what a drop is aiming with; `tab` is the
/// same island docked against a side of the screen and standing up. Passed in
/// rather than read from island.rs so that the Mac's numbers — its resting
/// island is the notch, which every display measures for itself — can be put
/// through the same rules by the table's tests.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Metrics {
    pub rest: Size,
    pub panel: Size,
    pub tab: Size,
}

impl Metrics {
    /// `IslandAnchor.Metrics(rest:panel:)`: the tab follows the bar.
    pub const fn new(rest: Size, panel: Size) -> Self {
        Metrics { rest, panel, tab: tab_size(rest.h) }
    }
}

/// The docked tab for a resting bar this tall: the bar stood on its end.
///
/// As thick as the bar is tall — never under 32, because a tab is something a
/// pointer aims at along the edge of the screen — and long enough for Mochi at
/// the top and the bar's right-hand side below him.
pub const fn tab_size(bar_height: f64) -> Size {
    let t = max(32.0, bar_height);
    Size { w: t, h: 2.0 * t + 24.0 }
}

/// The PC island's own numbers — `COMPACT_W`, `NOTCH_H`, `PANEL_W` and
/// `PANEL_H` in src/core/layout.ts, and `METRICS` in src/core/anchor.ts.
/// island.rs sizes its windows from these.
pub const METRICS: Metrics = Metrics::new(Size { w: 288.0, h: 32.0 }, Size { w: 760.0, h: 700.0 });

/// Where a dropped island rests: its centre, as a fraction of the work area.
///
/// Fractions, because the same pair on a screen of another size or another
/// scale is the same place: a display that changes resolution still finds the
/// island where it was put.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct FreePoint {
    pub fx: f64,
    pub fy: f64,
}

/// Where a docked island rests: the side, and the tab's centre as a fraction
/// of the work area's height.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct DockPoint {
    pub side: Side,
    pub fy: f64,
}

// ── Reading and writing the preference ───────────────────────────────────────

/// Anything unknown falls back to the default rather than nowhere.
///
/// A dock reads as `Bottom` here, and `align_of` reads it as `Right`. That is
/// what an older build does with one — bottom-right, which is a place — so
/// `resolve` asks about docks first.
pub fn edge_of(p: &str) -> Edge {
    if p.starts_with("top-") {
        Edge::Top
    } else {
        Edge::Bottom
    }
}

pub fn align_of(p: &str) -> Align {
    if p.ends_with("-left") {
        Align::Left
    } else if p.ends_with("-centre") || p.ends_with("-center") {
        // Both spellings, so a settings.json hand-edited either way still works.
        Align::Centre
    } else {
        Align::Right
    }
}

#[cfg_attr(not(test), allow(dead_code))]
pub fn is_free(p: &str) -> bool {
    p.starts_with(FREE_PREFIX)
}

#[cfg_attr(not(test), allow(dead_code))]
pub fn is_dock(p: &str) -> bool {
    parse_dock(p).is_some()
}

/// Swift's `CharacterSet.whitespaces`: the tab and the space separators, which
/// is not `char::is_whitespace` — a line break is not trimmed, so a preference
/// with one in it is malformed on all three sides alike.
fn is_blank(c: char) -> bool {
    matches!(c, '\t' | ' ' | '\u{a0}' | '\u{1680}' | '\u{202f}' | '\u{205f}' | '\u{3000}')
        || ('\u{2000}'..='\u{200a}').contains(&c)
}

/// A decimal the way Swift's `Double(_:)` reads one, once trimmed. Rust's
/// grammar is Swift's but for hexadecimal floats, which nobody writes into a
/// preference.
fn parse_number(s: &str) -> Option<f64> {
    let n: f64 = s.trim_matches(is_blank).parse().ok()?;
    n.is_finite().then_some(n)
}

/// `free:0.734,0.882` → the point. Anything malformed reads as not-free.
pub fn parse_free(p: &str) -> Option<FreePoint> {
    let rest = p.strip_prefix(FREE_PREFIX)?;
    let parts: Vec<&str> = rest.split(',').collect();
    let [a, b] = parts.as_slice() else { return None };
    let (fx, fy) = (parse_number(a)?, parse_number(b)?);
    Some(FreePoint { fx: clamp(fx, 0.0, 1.0), fy: clamp(fy, 0.0, 1.0) })
}

/// `right:0.42` → the dock. Anything malformed reads as not-docked.
pub fn parse_dock(p: &str) -> Option<DockPoint> {
    for side in Side::ALL {
        let Some(rest) = p.strip_prefix(side.name()).and_then(|r| r.strip_prefix(':')) else {
            continue;
        };
        let fy = parse_number(rest)?;
        return Some(DockPoint { side, fy: clamp(fy, 0.0, 1.0) });
    }
    None
}

/// Four decimals: a pixel on an 8K display, and short enough to read in a
/// file. Trailing zeros dropped, so the three ports write the same string.
pub fn fraction(n: f64) -> String {
    let v = (clamp(n, 0.0, 1.0) * 10_000.0).round() / 10_000.0;
    if v == v.round() {
        format!("{}", v as i64)
    } else {
        format!("{v}")
    }
}

pub fn format_free(fx: f64, fy: f64) -> String {
    format!("{FREE_PREFIX}{},{}", fraction(fx), fraction(fy))
}

pub fn format_dock(side: Side, fy: f64) -> String {
    format!("{}:{}", side.name(), fraction(fy))
}

// ── Placing a dropped island ─────────────────────────────────────────────────

/// The screen edge a dropped point is near enough to hug, or None out in the open.
pub fn hug(fy: f64, area_h: f64, m: &Metrics) -> Option<Edge> {
    let y = fy * area_h;
    if y - m.rest.h / 2.0 <= MAGNET {
        return Some(Edge::Top);
    }
    if area_h - (y + m.rest.h / 2.0) <= MAGNET {
        return Some(Edge::Bottom);
    }
    None
}

/// Window origin and island offsets for a dropped point, in logical pixels
/// relative to the work area.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct FreeGeometry {
    /// Window origin inside the work area.
    pub win_x: f64,
    pub win_y: f64,
    /// The island's resting centre x, inside the window.
    pub off_x: f64,
    /// The island's pinned edge y, inside the window.
    pub off_y: f64,
    /// Which of the island's own edges is pinned: `Top` grows down, `Bottom` up.
    pub grow: Edge,
}

/// The whole of free placement, as one function.
///
/// The island grows away from the half it was dropped in, so a point near the
/// bottom unfolds upward into the room that is there rather than off the
/// screen. The window is clamped to the work area; the page then clamps the
/// island inside the window, which is what makes a wide view slide inward near
/// an edge instead of hanging off it.
///
/// Dropped near the top or the bottom, it is pressed all the way against that
/// edge. It hugs it — square corners — so a few pixels of daylight under a
/// square corner would read as a mistake rather than a choice.
pub fn free_geometry(fx: f64, fy: f64, area_w: f64, area_h: f64, m: &Metrics) -> FreeGeometry {
    let half_w = m.rest.w / 2.0;
    let half_h = m.rest.h / 2.0;
    let cx = clamp(fx * area_w, half_w, max(half_w, area_w - half_w));
    let mut cy = clamp(fy * area_h, half_h, max(half_h, area_h - half_h));
    match hug(fy, area_h, m) {
        Some(Edge::Top) => cy = half_h,
        Some(Edge::Bottom) => cy = max(half_h, area_h - half_h),
        None => {}
    }
    let grow = if cy < area_h / 2.0 { Edge::Top } else { Edge::Bottom };
    let edge_y = if grow == Edge::Top { cy - half_h } else { cy + half_h };
    let win_x = fit(cx - m.panel.w / 2.0, area_w, m.panel.w);
    let raw_y = if grow == Edge::Top { edge_y } else { edge_y - m.panel.h };
    let win_y = fit(raw_y, area_h, m.panel.h);
    FreeGeometry { win_x, win_y, off_x: cx - win_x, off_y: edge_y - win_y, grow }
}

/// A window larger than the display pins to the near corner rather than drifting.
fn fit(v: f64, area: f64, size: f64) -> f64 {
    if size >= area {
        0.0
    } else {
        clamp(v, 0.0, area - size)
    }
}

// ── Placing a docked island ──────────────────────────────────────────────────

/// Window origin and the tab's place inside it, in logical pixels relative to
/// the work area.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct DockGeometry {
    pub side: Side,
    /// Window origin inside the work area.
    pub win_x: f64,
    pub win_y: f64,
    /// The bezel's x inside the window: 0 on the left, the work area's right
    /// edge on the right. What the island is pressed against.
    pub edge_x: f64,
    /// The tab's centre y, inside the window.
    pub off_y: f64,
}

/// The whole of docking, as one function.
///
/// The window stands against the bezel and is centred on the tab, clamped to
/// the work area. An island that opens from a dock opens out of the edge and
/// is centred on the tab, so a card is beside the hand that reached for it
/// rather than at the top of the screen.
pub fn dock_geometry(side: Side, fy: f64, area_w: f64, area_h: f64, m: &Metrics) -> DockGeometry {
    let half = m.tab.h / 2.0;
    let cy = clamp(fy * area_h, half, max(half, area_h - half));
    let win_x = if side == Side::Left { 0.0 } else { fit(area_w - m.panel.w, area_w, m.panel.w) };
    let win_y = fit(cy - m.panel.h / 2.0, area_h, m.panel.h);
    let edge_x = if side == Side::Left { 0.0 } else { min(m.panel.w, area_w - win_x) };
    DockGeometry { side, win_x, win_y, edge_x, off_y: cy - win_y }
}

// ── What the island reads ────────────────────────────────────────────────────

/// A position resolved against a display: the one shape everything is placed from.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Resolved {
    /// The island's own pinned edge. `Top` grows down, `Bottom` grows up.
    /// Meaningless for a dock, which grows out of the side.
    pub edge: Edge,
    pub align: Align,
    /// The top or bottom screen edge it is pressed against, or None.
    pub hug: Option<Edge>,
    /// Set for a dropped point; None for one of the six names.
    pub free: Option<FreeGeometry>,
    /// Set for a dock; None otherwise.
    pub dock: Option<DockGeometry>,
}

/// Resolves a stored position against the work area it will be placed in.
///
/// The area is only read for a dropped point and a dock, so the six names
/// still answer before any display has been measured.
pub fn resolve(p: &str, area_w: f64, area_h: f64, m: &Metrics) -> Resolved {
    if let Some(d) = parse_dock(p) {
        let g = dock_geometry(d.side, d.fy, area_w, area_h, m);
        let align = if d.side == Side::Left { Align::Left } else { Align::Right };
        return Resolved { edge: Edge::Top, align, hug: None, free: None, dock: Some(g) };
    }
    let Some(pt) = parse_free(p) else {
        let e = edge_of(p);
        return Resolved { edge: e, align: align_of(p), hug: Some(e), free: None, dock: None };
    };
    let free = free_geometry(pt.fx, pt.fy, area_w, area_h, m);
    Resolved {
        edge: free.grow,
        align: Align::Centre,
        hug: hug(pt.fy, area_h, m),
        free: Some(free),
        dock: None,
    }
}

/// A docked island rests as a tab; everywhere else as the bar.
#[cfg_attr(not(test), allow(dead_code))]
pub fn form(a: &Resolved) -> Form {
    if a.dock.is_none() {
        Form::Bar
    } else {
        Form::Tab
    }
}

/// The bezel whose corners go square, or None out in the open. The twin of
/// `radiusCss` in src/core/anchor.ts, which is what draws them.
#[cfg_attr(not(test), allow(dead_code))]
pub fn square_edge(a: &Resolved) -> Option<Bezel> {
    if let Some(d) = a.dock {
        return Some(if d.side == Side::Left { Bezel::Left } else { Bezel::Right });
    }
    a.hug.map(|e| match e {
        Edge::Top => Bezel::Top,
        Edge::Bottom => Bezel::Bottom,
    })
}

/// Island x inside the window, for an island `w` wide.
pub fn island_x(a: &Resolved, w: f64, m: &Metrics) -> f64 {
    if let Some(d) = a.dock {
        return if d.side == Side::Left { d.edge_x } else { max(0.0, d.edge_x - w) };
    }
    if let Some(free) = a.free {
        return clamp(free.off_x - w / 2.0, 0.0, max(0.0, m.panel.w - w));
    }
    match a.align {
        Align::Left => 0.0,
        Align::Centre => (m.panel.w - w) / 2.0,
        Align::Right => m.panel.w - w,
    }
}

/// Island y inside the window, y-down, for an island `h` tall.
///
/// At the bottom this is rewritten as `h` changes, which is what makes the
/// island grow upward out of the edge and retract back into it. A dock keeps
/// the island centred on its tab as it grows, inside the window.
pub fn island_y(a: &Resolved, h: f64, m: &Metrics) -> f64 {
    if let Some(d) = a.dock {
        return clamp(d.off_y - h / 2.0, 0.0, max(0.0, m.panel.h - h));
    }
    if let Some(free) = a.free {
        let y = if a.edge == Edge::Top { free.off_y } else { free.off_y - h };
        return clamp(y, 0.0, max(0.0, m.panel.h - h));
    }
    if a.edge == Edge::Top {
        0.0
    } else {
        m.panel.h - h
    }
}

// ── On the screen ────────────────────────────────────────────────────────────

/// What differs between the platforms about where a named position sits.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Rules {
    /// Top positions placed against the screen's own top edge rather than the
    /// work area's. On a Mac that is the notch alone: anywhere else along the
    /// top, the resting bar would sit over the menus and the status items. A PC
    /// has no menu bar, so all three.
    pub top_over_frame: &'static [Align],
    /// Kept between a bottom position and the bottom of the work area.
    pub bottom_gap: f64,
}

#[cfg_attr(not(test), allow(dead_code))]
pub const RULES_MAC: Rules = Rules { top_over_frame: &[Align::Centre], bottom_gap: 0.0 };

/// The 2 px is `BOTTOM_GAP` in island.rs: the row an auto-hidden taskbar pops
/// back out of.
pub const RULES_PC: Rules =
    Rules { top_over_frame: &[Align::Left, Align::Centre, Align::Right], bottom_gap: 2.0 };

/// The window's origin on the screen for a stored position.
///
/// `screen` is the display's size and `work` its work area inside it, both
/// y-down from the display's own top-left; the answer is in the same space.
pub fn panel_origin(p: &str, screen: Size, work: Rect, m: &Metrics, rules: &Rules) -> Point {
    let a = resolve(p, work.w, work.h, m);
    if let Some(d) = a.dock {
        return Point { x: work.x + d.win_x, y: work.y + d.win_y };
    }
    if let Some(f) = a.free {
        return Point { x: work.x + f.win_x, y: work.y + f.win_y };
    }
    let area = if a.edge == Edge::Top && rules.top_over_frame.contains(&a.align) {
        Rect { x: 0.0, y: 0.0, w: screen.w, h: screen.h }
    } else {
        work
    };
    let x = match a.align {
        Align::Left => area.x,
        Align::Centre => area.mid_x() - m.panel.w / 2.0,
        Align::Right => area.max_x() - m.panel.w,
    };
    let y = if a.edge == Edge::Top { area.y } else { area.max_y() - rules.bottom_gap - m.panel.h };
    Point { x, y }
}

/// Where the resting island sits on the screen for a stored position — what a
/// zone outlines and what a drop lands on. Same space as `panel_origin`.
pub fn resting_rect(p: &str, screen: Size, work: Rect, m: &Metrics, rules: &Rules) -> Rect {
    let a = resolve(p, work.w, work.h, m);
    let o = panel_origin(p, screen, work, m, rules);
    let size = if a.dock.is_none() { m.rest } else { m.tab };
    Rect {
        x: o.x + island_x(&a, size.w, m),
        y: o.y + island_y(&a, size.h, m),
        w: size.w,
        h: size.h,
    }
}

// ── Where a drop lands ───────────────────────────────────────────────────────

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum ZoneKind {
    /// One of the six names in `PRESETS`.
    Preset(&'static str),
    Dock(Side),
}

/// A place a drag can be let go of to land somewhere exact.
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct DropZone {
    pub kind: ZoneKind,
    /// The area a release snaps from — what an overlay outlines.
    pub rect: Rect,
    /// Where the island lands. A dock's is at the middle of its side; the real
    /// spot follows the pointer up and down the strip.
    pub landing: Rect,
}

/// The zones a drag lights up on one display.
///
/// Built from `resting_rect`, so a zone is exactly where its island would land
/// and an overlay can never point at a spot the drop does not reach. The six
/// names get their landing spot and `MAGNET` around it; the two docks get
/// strips down the sides of the work area, between the corners.
pub fn zones(screen: Size, work: Rect, m: &Metrics, rules: &Rules) -> Vec<DropZone> {
    let bounds = Rect { x: 0.0, y: 0.0, w: screen.w, h: screen.h };
    let mut out: Vec<DropZone> = PRESETS
        .iter()
        .map(|&name| {
            let land = resting_rect(name, screen, work, m, rules);
            DropZone {
                kind: ZoneKind::Preset(name),
                rect: land.inset(-MAGNET, -MAGNET).intersection(&bounds),
                landing: land,
            }
        })
        .collect();
    // Swift's `max()` and `min()` over a sequence: the first of equals, and the
    // work area's own edge when there is nothing to take one from.
    let mut from: Option<f64> = None;
    let mut to: Option<f64> = None;
    for z in &out {
        let ZoneKind::Preset(name) = z.kind else { continue };
        if edge_of(name) == Edge::Top {
            if from.is_none_or(|f| f < z.rect.max_y()) {
                from = Some(z.rect.max_y());
            }
        } else if to.is_none_or(|t| z.rect.y < t) {
            to = Some(z.rect.y);
        }
    }
    let from = from.unwrap_or(work.y);
    let to = to.unwrap_or(work.max_y());
    let strip_w = m.tab.w + MAGNET;
    for side in Side::ALL {
        let x = if side == Side::Left { work.x } else { work.max_x() - strip_w };
        out.push(DropZone {
            kind: ZoneKind::Dock(side),
            rect: Rect { x, y: from, w: strip_w, h: max(0.0, to - from) },
            landing: resting_rect(&format_dock(side, 0.5), screen, work, m, rules),
        });
    }
    out
}

/// The zone under the pointer, or None out in the open. Where two overlap — a
/// narrow display — the one whose landing spot is nearest wins, and of two as
/// near, the first.
pub fn zone_at(p: Point, zones: &[DropZone]) -> Option<DropZone> {
    let mut best: Option<(DropZone, f64)> = None;
    for z in zones.iter().filter(|z| z.rect.contains(p)) {
        let d = (z.landing.mid_x() - p.x).hypot(z.landing.mid_y() - p.y);
        if best.is_none_or(|(_, b)| d < b) {
            best = Some((*z, d));
        }
    }
    best.map(|(z, _)| z)
}

/// What a release stores.
///
/// The zone under the pointer when there is one — the pointer, because that is
/// what the zone lit up for — and otherwise the place the island's resting
/// centre was carried to, as a fraction of the work area. Same space as
/// `panel_origin`.
pub fn drop_position(
    pointer: Point,
    centre: Point,
    screen: Size,
    work: Rect,
    m: &Metrics,
    rules: &Rules,
) -> String {
    if let Some(z) = zone_at(pointer, &zones(screen, work, m, rules)) {
        match z.kind {
            ZoneKind::Preset(name) => return name.to_string(),
            ZoneKind::Dock(side) => {
                // `!(h > 0)` rather than `h <= 0`, so a NaN is the middle too.
                if !(work.h > 0.0) {
                    return format_dock(side, 0.5);
                }
                let half = m.tab.h / 2.0 / work.h;
                let fy = (pointer.y - work.y) / work.h;
                return format_dock(side, clamp(fy, half, max(half, 1.0 - half)));
            }
        }
    }
    free_position(centre, work)
}

/// What a release out in the open stores: the place the island's resting
/// centre was carried to, as a fraction of the work area — `drop_position`'s
/// answer when no zone is under the pointer, and the one island.rs keeps for a
/// dock until it can place one.
pub fn free_position(centre: Point, work: Rect) -> String {
    let fx = if work.w > 0.0 { (centre.x - work.x) / work.w } else { 0.5 };
    let fy = if work.h > 0.0 { (centre.y - work.y) / work.h } else { 0.5 };
    format_free(fx, fy)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;

    /// Written by `IslandAnchorTests --dump`, checked in, and kept current by
    /// scripts/test-island-anchor.sh, which fails when the Swift answers move
    /// and this table does not.
    const TABLE: &str = include_str!("../../../tests/fixtures/island-anchor.tsv");

    /// Every row of one kind. `lines` takes a CRLF checkout as well, which is
    /// what a Windows runner may hand over.
    fn rows(kind: &str) -> Vec<Vec<&'static str>> {
        TABLE
            .lines()
            .map(|line| line.split('\t').collect::<Vec<_>>())
            .filter(|row| row[0] == kind)
            .collect()
    }

    /// Swift wrote each number as the shortest digits that read back as the
    /// same double, so reading them back and comparing with `==` is exact.
    fn n(s: &str) -> f64 {
        s.parse().unwrap_or_else(|_| panic!("not a number in the table: {s:?}"))
    }

    fn edge_name(e: Edge) -> &'static str {
        match e {
            Edge::Top => "top",
            Edge::Bottom => "bottom",
        }
    }

    fn align_name(a: Align) -> &'static str {
        match a {
            Align::Left => "left",
            Align::Centre => "centre",
            Align::Right => "right",
        }
    }

    fn bezel_name(b: Option<Bezel>) -> &'static str {
        match b {
            None => "-",
            Some(Bezel::Top) => "top",
            Some(Bezel::Bottom) => "bottom",
            Some(Bezel::Left) => "left",
            Some(Bezel::Right) => "right",
        }
    }

    fn form_name(f: Form) -> &'static str {
        match f {
            Form::Bar => "bar",
            Form::Tab => "tab",
        }
    }

    fn kind_name(k: ZoneKind) -> String {
        match k {
            ZoneKind::Preset(name) => name.to_string(),
            ZoneKind::Dock(side) => format!("dock-{}", side.name()),
        }
    }

    /// Every row that is off in one failure, rather than the first of them.
    fn none_wrong(wrong: &[String], of: usize, what: &str) {
        assert!(wrong.is_empty(), "{} of {of} {what}:\n  {}", wrong.len(), wrong.join("\n  "));
    }

    fn rect_matches(r: &Rect, cols: &[&str]) -> bool {
        [r.x, r.y, r.w, r.h].iter().zip(cols).all(|(&v, &c)| v == n(c))
    }

    /// The islands, the platforms and the displays the table names.
    struct Settings {
        metrics: HashMap<&'static str, Metrics>,
        rules: HashMap<&'static str, Rules>,
        displays: HashMap<&'static str, (Size, Rect)>,
    }

    impl Settings {
        fn read() -> Self {
            let metrics = rows("metrics")
                .into_iter()
                .map(|r| {
                    let m = Metrics::new(
                        Size { w: n(r[2]), h: n(r[3]) },
                        Size { w: n(r[4]), h: n(r[5]) },
                    );
                    (r[1], m)
                })
                .collect();
            let rules = rows("rules")
                .into_iter()
                .map(|r| {
                    let ours = match r[1] {
                        "pc" => RULES_PC,
                        "mac" => RULES_MAC,
                        other => panic!("the table names rules this side does not have: {other}"),
                    };
                    (r[1], ours)
                })
                .collect();
            let displays = rows("display")
                .into_iter()
                .map(|r| {
                    let screen = Size { w: n(r[2]), h: n(r[3]) };
                    let work = Rect { x: n(r[4]), y: n(r[5]), w: n(r[6]), h: n(r[7]) };
                    (r[1], (screen, work))
                })
                .collect();
            Settings { metrics, rules, displays }
        }

        fn get(&self, m: &str, r: &str, d: &str) -> (Metrics, Rules, Size, Rect) {
            let (screen, work) = self.displays[d];
            (self.metrics[m], self.rules[r], screen, work)
        }
    }

    #[test]
    fn the_tab_is_the_bar_stood_on_its_end() {
        let table = rows("metrics");
        assert!(!table.is_empty());
        for r in table {
            let m = Metrics::new(Size { w: n(r[2]), h: n(r[3]) }, Size { w: n(r[4]), h: n(r[5]) });
            assert_eq!((m.tab.w, m.tab.h), (n(r[6]), n(r[7])), "{}: the tab Swift gives it", r[1]);
        }
    }

    #[test]
    fn the_platforms_differ_where_swift_says() {
        let settings = Settings::read();
        let table = rows("rules");
        assert!(!table.is_empty());
        for r in table {
            let ours = settings.rules[r[1]];
            let spots: Vec<&str> = ours.top_over_frame.iter().map(|&a| align_name(a)).collect();
            assert_eq!(spots.join(","), r[2], "{}: the spots placed over the frame", r[1]);
            assert_eq!(ours.bottom_gap, n(r[3]), "{}: the gap at the bottom", r[1]);
        }
    }

    #[test]
    fn every_preference_reads_the_way_swift_reads_it() {
        let table = rows("parse");
        assert!(!table.is_empty());
        let mut wrong = Vec::new();
        for r in &table {
            let mine = if let Some(d) = parse_dock(r[1]) {
                format_dock(d.side, d.fy)
            } else if let Some(f) = parse_free(r[1]) {
                format_free(f.fx, f.fy)
            } else {
                format!("{}-{}", edge_name(edge_of(r[1])), align_name(align_of(r[1])))
            };
            if mine != r[2] {
                wrong.push(format!("{:?}: got {mine}, Swift says {}", r[1], r[2]));
            }
        }
        none_wrong(&wrong, table.len(), "preferences read differently");
    }

    #[test]
    fn every_zone_is_where_swift_outlines_it() {
        let settings = Settings::read();
        let table = rows("zone");
        assert!(!table.is_empty());
        let mut combos: Vec<(&str, &str, &str)> = Vec::new();
        for r in &table {
            if !combos.contains(&(r[1], r[2], r[3])) {
                combos.push((r[1], r[2], r[3]));
            }
        }
        let mut wrong = Vec::new();
        for (mn, rn, dn) in combos {
            let (m, rules, screen, work) = settings.get(mn, rn, dn);
            let want: Vec<&Vec<&str>> =
                table.iter().filter(|r| (r[1], r[2], r[3]) == (mn, rn, dn)).collect();
            let mine = zones(screen, work, &m, &rules);
            assert_eq!(mine.len(), want.len(), "{mn}/{rn} on {dn}: as many zones as Swift");
            for (z, r) in mine.iter().zip(want) {
                let kind = kind_name(z.kind);
                let same = kind == r[4]
                    && rect_matches(&z.rect, &r[5..9])
                    && rect_matches(&z.landing, &r[9..13]);
                if !same {
                    wrong.push(format!(
                        "{mn} on {dn}, {}: got {kind} {:?} → {:?}",
                        r[4], z.rect, z.landing
                    ));
                }
            }
        }
        none_wrong(&wrong, table.len(), "zones moved");
    }

    #[test]
    fn every_drop_lands_where_swift_puts_it() {
        let settings = Settings::read();
        let table = rows("case");
        assert!(!table.is_empty());
        let mut wrong = Vec::new();
        for r in &table {
            let (m, rules, screen, work) = settings.get(r[1], r[2], r[3]);
            let what = format!("{} on {}, {}", r[1], r[3], r[4]);
            let pointer = Point { x: n(r[5]), y: n(r[6]) };
            let centre = Point { x: n(r[7]), y: n(r[8]) };

            let stored = drop_position(pointer, centre, screen, work, &m, &rules);
            if stored != r[9] {
                wrong.push(format!("{what}: stored {stored}, Swift says {}", r[9]));
            }

            // Placed from Swift's answer, so one wrong drop does not hide the
            // placement checks behind it.
            let a = resolve(r[9], work.w, work.h, &m);
            let o = panel_origin(r[9], screen, work, &m, &rules);
            let rest = resting_rect(r[9], screen, work, &m, &rules);
            let names = [
                edge_name(a.edge),
                align_name(a.align),
                a.hug.map_or("-", edge_name),
                bezel_name(square_edge(&a)),
                form_name(form(&a)),
            ];
            let numbers = [
                o.x,
                o.y,
                rest.x,
                rest.y,
                rest.w,
                rest.h,
                island_x(&a, 640.0, &m),
                island_y(&a, 160.0, &m),
            ];
            let names_same = names.iter().zip(&r[10..15]).all(|(a, b)| a == b);
            let numbers_same = numbers.iter().zip(&r[15..23]).all(|(&v, &c)| v == n(c));
            if !names_same || !numbers_same {
                wrong.push(format!(
                    "{what}: placed {names:?} {numbers:?}, Swift says {:?} {:?}",
                    &r[10..15],
                    &r[15..23]
                ));
            }
        }
        none_wrong(&wrong, table.len(), "drops land elsewhere");
    }

    // ── A few by name, for what they mean ────────────────────────────────────

    /// 1080p with a 40 px taskbar along the bottom, at 100 %.
    const SCREEN: Size = Size { w: 1920.0, h: 1080.0 };
    const WORK: Rect = Rect { x: 0.0, y: 0.0, w: 1920.0, h: 1040.0 };

    fn drop_at(x: f64, y: f64) -> String {
        let p = Point { x, y };
        drop_position(p, p, SCREEN, WORK, &METRICS, &RULES_PC)
    }

    #[test]
    fn the_pc_island_is_the_one_island_rs_sizes() {
        assert_eq!((METRICS.rest.w, METRICS.rest.h), (288.0, 32.0));
        assert_eq!((METRICS.panel.w, METRICS.panel.h), (760.0, 700.0));
        assert_eq!(METRICS.tab, tab_size(32.0));
        assert_eq!((METRICS.tab.w, METRICS.tab.h), (32.0, 88.0));
    }

    /// The downgrade path: an older build has no docks, and reads one as the
    /// bottom-right corner — a place, rather than nowhere.
    #[test]
    fn an_older_build_reads_a_dock_as_bottom_right() {
        assert!(is_dock("right:0.42"));
        assert!(!is_free("left:0.5"));
        assert_eq!((edge_of("left:0.4"), align_of("left:0.4")), (Edge::Bottom, Align::Right));
    }

    #[test]
    fn malformed_values_fall_back_rather_than_vanish() {
        assert_eq!(parse_free("free:banana"), None);
        assert_eq!(parse_dock("left:banana"), None);
        // Empty, which a looser parser reads as 0.
        assert_eq!(parse_free("free:,0.5"), None);
        assert_eq!(parse_free("free:0.5,0.5,0.5"), None);
        // A line break is not the blank Swift trims.
        assert_eq!(parse_dock("left:\n0.5"), None);
        assert_eq!(parse_free("free:2,-1"), Some(FreePoint { fx: 1.0, fy: 0.0 }));
        assert_eq!(parse_dock("right: 7"), Some(DockPoint { side: Side::Right, fy: 1.0 }));
    }

    #[test]
    fn written_the_way_it_is_read() {
        assert_eq!(format_free(0.73456, 0.88211), "free:0.7346,0.8821");
        assert_eq!(format_dock(Side::Left, 0.5), "left:0.5");
        assert_eq!(format_free(1.0, 0.0), "free:1,0");
        // A negative zero still writes as nought.
        assert_eq!(fraction(-0.0), "0");
    }

    #[test]
    fn the_island_grows_away_from_the_half_it_was_dropped_in() {
        let high = free_geometry(0.5, 0.25, WORK.w, WORK.h, &METRICS);
        assert_eq!(high.grow, Edge::Top);
        assert_eq!(high.win_x, (WORK.w - METRICS.panel.w) / 2.0, "the window centres on the drop");
        assert_eq!(high.win_x + high.off_x, 960.0, "and the island's centre lands on it");

        let low = free_geometry(0.5, 0.75, WORK.w, WORK.h, &METRICS);
        assert_eq!(low.grow, Edge::Bottom);
        assert_eq!(low.win_y + low.off_y - METRICS.rest.h / 2.0, 0.75 * WORK.h);
    }

    /// Near an edge the window stops at the work area, and the island slides
    /// in rather than hanging off it.
    #[test]
    fn the_window_never_leaves_the_work_area() {
        assert_eq!(free_geometry(0.02, 0.5, WORK.w, WORK.h, &METRICS).win_x, 0.0);
        let right = free_geometry(0.98, 0.5, WORK.w, WORK.h, &METRICS);
        assert_eq!(right.win_x, WORK.w - METRICS.panel.w);
        let wide = resolve("free:0.02,0.5", WORK.w, WORK.h, &METRICS);
        assert!(island_x(&wide, 640.0, &METRICS) >= 0.0, "a wide view slides inward");
    }

    /// Hugging means touching: square corners a few pixels short of the bezel
    /// read as a mistake.
    #[test]
    fn a_free_island_near_an_edge_is_pressed_flush_against_it() {
        let top = resolve("free:0.4,0.02", WORK.w, WORK.h, &METRICS);
        assert_eq!(top.hug, Some(Edge::Top));
        assert_eq!(top.free.unwrap().win_y + island_y(&top, 32.0, &METRICS), 0.0);
        let bottom = resolve("free:0.7,0.985", WORK.w, WORK.h, &METRICS);
        assert_eq!(bottom.free.unwrap().win_y + island_y(&bottom, 32.0, &METRICS) + 32.0, WORK.h);
        let open = resolve("free:0.5,0.5", WORK.w, WORK.h, &METRICS);
        assert_eq!((open.hug, square_edge(&open)), (None, None));
    }

    #[test]
    fn a_drop_on_a_spot_is_that_spot_and_off_them_stays_free() {
        assert_eq!(drop_at(1770.0, 1024.0), "bottom-right");
        assert_eq!(drop_at(150.0, 16.0), "top-left");
        // The thing the zones must not do: along the top but nowhere near a
        // spot is still free, or free placement along that edge would have
        // been quietly taken away.
        assert!(is_free(&drop_at(600.0, 16.0)));
        assert_eq!(drop_at(700.0, 500.0), "free:0.3646,0.4808");
    }

    #[test]
    fn a_drop_against_a_side_docks_there_and_fits_on_the_screen() {
        assert_eq!(drop_at(4.0, 520.0), "left:0.5");
        assert_eq!(drop_at(1915.0, 100.0), "right:0.0962");
        let low = resting_rect("right:1", SCREEN, WORK, &METRICS, &RULES_PC);
        assert_eq!(low.max_y(), WORK.max_y());
        assert_eq!(low.max_x(), SCREEN.w);
    }

    #[test]
    fn no_two_zones_overlap_and_each_holds_its_landing() {
        let zs = zones(SCREEN, WORK, &METRICS, &RULES_PC);
        assert_eq!(zs.len(), 8);
        let overlap = |a: &Rect, b: &Rect| {
            a.x < b.max_x() && b.x < a.max_x() && a.y < b.max_y() && b.y < a.max_y()
        };
        for (i, a) in zs.iter().enumerate() {
            for b in &zs[i + 1..] {
                assert!(!overlap(&a.rect, &b.rect), "{:?} overlaps {:?}", a.kind, b.kind);
            }
            assert!(a.rect.x <= a.landing.x && a.landing.max_x() <= a.rect.max_x(), "{:?}", a.kind);
        }
    }
}
