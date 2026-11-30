//! An app's windows on the ring: the number on its icon and where its
//! windows go when the pointer rests on it — `AppRingWindows.swift`, held to
//! it through tests/fixtures/app-ring/windows.tsv.
//!
//! Which windows count is each system's own business (the Mac asks
//! Accessibility, Windows the Alt+Tab list, Linux the window manager), and so
//! are a browser's tabs, which only the Mac lists. What is shared is the
//! badge and the fan's layout: up to six previews on an arc by the app's
//! slot, a list beside the ring past that.
//!
//! Written in Swift's order of operations: the table holds Swift's doubles to
//! the third decimal.

use std::f64::consts::PI;

use super::catalog as c;
use super::geometry::{self, Geometry, Point, Rect, Vector};

// MARK: Numbers (CSS pixels, the Mac's points)

pub const MIN_SIDE: f64 = 40.0;
pub const ARC_MAX: usize = 6;
pub const TILE_WIDTH: f64 = 116.0;
pub const TILE_HEIGHT: f64 = 76.0;
pub const TILE_GAP: f64 = 12.0;
pub const TILE_CORNER: f64 = 9.0;
pub const COLUMN_WIDTH: f64 = 264.0;
pub const COLUMN_GAP: f64 = 16.0;
pub const COLUMN_PAD: f64 = 6.0;
pub const ROW_HEIGHT: f64 = 40.0;
pub const ROW_GAP: f64 = 2.0;
pub const ROW_PREVIEW_WIDTH: f64 = 48.0;
pub const ROW_PREVIEW_HEIGHT: f64 = 30.0;
pub const COLUMN_ROWS_MAX: usize = 10;
pub const COLUMN_SCROLL_INTERVAL: f64 = 0.15;
pub const BADGE_HEIGHT: f64 = 16.0;
pub const BADGE_OFFSET: f64 = 18.0;
pub const BADGE_MAX: usize = 99;
pub const MINIMIZED_OPACITY: f64 = 0.45;

/// One of an app's windows, as the system around the ring found it.
#[derive(Clone, PartialEq, Debug)]
pub struct Window {
    /// Unique among this opening's windows: "w" and the system's handle.
    pub id: String,
    pub title: String,
    pub minimized: bool,
    /// The system's handle for it: an HWND, an X window.
    pub handle: u64,
}

/// The number on an app's icon. None when it has no window: an app open
/// with none keeps only its running dot.
pub fn badge(count: usize) -> Option<String> {
    if count == 0 {
        None
    } else if count > BADGE_MAX {
        Some(format!("{BADGE_MAX}+"))
    } else {
        Some(count.to_string())
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Column {
    /// Relative to the ring's centre, y down.
    pub frame: Rect,
    pub on_right: bool,
    /// How many rows show at once; the rest scroll.
    pub rows: usize,
}

#[derive(Clone, PartialEq, Debug)]
pub enum Layout {
    /// Tile centres relative to the ring's centre, item by item.
    Arc(Vec<Vector>),
    Column(Column),
}

fn contains(outer: Rect, r: Rect) -> bool {
    r.x >= outer.x && r.y >= outer.y && r.x + r.width <= outer.x + outer.width && r.y + r.height <= outer.y + outer.height
}

/// Where an app's windows go: an arc when there are few and it fits on the
/// screen, a list beside the ring otherwise. `center` and `frame` share one
/// space with y down.
pub fn layout(g: &Geometry, slot: usize, count: usize, center: Point, frame: Rect) -> Layout {
    let anchor = g.angle_of_slot(slot);
    if count <= ARC_MAX {
        let spots = arc(anchor, count, g.outer());
        let m = c::SCREEN_MARGIN;
        let room = Rect { x: frame.x + m, y: frame.y + m, width: frame.width - 2.0 * m, height: frame.height - 2.0 * m };
        let fits = spots.iter().all(|s| {
            contains(
                room,
                Rect {
                    x: center.x + s.dx - TILE_WIDTH / 2.0,
                    y: center.y + s.dy - TILE_HEIGHT / 2.0,
                    width: TILE_WIDTH,
                    height: TILE_HEIGHT,
                },
            )
        });
        if fits {
            return Layout::Arc(spots);
        }
    }
    Layout::Column(column(anchor, count, g.outer(), g.radius, center, frame))
}

// MARK: Arc

/// How far out a tile sits at angle `a`: its nearest edge `FAN_GAP` past the band.
pub fn radial(a: f64, outer: f64) -> f64 {
    outer + c::FAN_GAP + TILE_WIDTH / 2.0 * a.sin().abs() + TILE_HEIGHT / 2.0 * a.cos().abs()
}

/// Half a tile measured along the ring at angle `a`.
pub fn across(a: f64) -> f64 {
    TILE_WIDTH / 2.0 * a.cos().abs() + TILE_HEIGHT / 2.0 * a.sin().abs()
}

/// The turn from one tile to the next going `dir` (+1 clockwise), taken at
/// the angle between them.
pub fn step(a: f64, dir: f64, outer: f64) -> f64 {
    let first = (2.0 * across(a) + TILE_GAP) / radial(a, outer);
    let mid = a + dir * first / 2.0;
    (2.0 * across(mid) + TILE_GAP) / radial(mid, outer)
}

/// Whether, round `anchor`, clockwise is the way a row is read.
pub fn reads_clockwise(anchor: f64) -> bool {
    anchor.cos() + anchor.sin() >= -1e-9
}

/// Tile centres round `anchor`, the front window first in reading order.
pub fn arc(anchor: f64, count: usize, outer: f64) -> Vec<Vector> {
    if count == 0 {
        return Vec::new();
    }
    let mut angles = vec![anchor; count];
    let (lo, hi);
    if count % 2 == 1 {
        lo = count / 2;
        hi = lo;
    } else {
        hi = count / 2;
        lo = hi - 1;
        let half = (2.0 * across(anchor) + TILE_GAP) / radial(anchor, outer) / 2.0;
        angles[hi] = anchor + half;
        angles[lo] = anchor - half;
    }
    for k in (hi + 1)..count {
        angles[k] = angles[k - 1] + step(angles[k - 1], 1.0, outer);
    }
    for k in (0..lo).rev() {
        angles[k] = angles[k + 1] - step(angles[k + 1], -1.0, outer);
    }
    if !reads_clockwise(anchor) {
        angles.reverse();
    }
    angles.iter().map(|a| geometry::offset(*a, radial(*a, outer))).collect()
}

/// The tile a pointer means, `p` from the ring's centre.
pub fn arc_item(p: Vector, spots: &[Vector], outer: f64) -> Option<usize> {
    let d = geometry::length(p);
    if spots.is_empty() || d <= outer {
        return None;
    }
    let a = geometry::angle_of(p);
    let mut best = None;
    let mut best_gap = f64::INFINITY;
    for (k, s) in spots.iter().enumerate() {
        let gap = geometry::angular_gap(a, geometry::angle_of(*s));
        if gap < best_gap - 1e-9 {
            best = Some(k);
            best_gap = gap;
        }
    }
    let k = best?;
    let sk = geometry::angle_of(spots[k]);
    let reach = geometry::length(spots[k]) + TILE_WIDTH.max(TILE_HEIGHT) / 2.0 + c::STICKY_REACH;
    let half = (across(sk) + TILE_GAP / 2.0) / geometry::length(spots[k]);
    (best_gap <= half && d <= reach).then_some(k)
}

// MARK: Column

pub fn column_height(rows: usize) -> f64 {
    rows as f64 * ROW_HEIGHT + (rows.max(1) - 1) as f64 * ROW_GAP + 2.0 * COLUMN_PAD
}

pub fn column(anchor: f64, count: usize, outer: f64, radius: f64, center: Point, frame: Rect) -> Column {
    let m = c::SCREEN_MARGIN;
    let fit = ((frame.height - 2.0 * m - 2.0 * COLUMN_PAD + ROW_GAP) / (ROW_HEIGHT + ROW_GAP)) as i64;
    let rows = (count as i64).min(COLUMN_ROWS_MAX as i64).min(fit).max(1) as usize;
    let height = column_height(rows);
    let max_x = frame.x + frame.width;
    let max_y = frame.y + frame.height;
    let room_right = max_x - m - (center.x + outer + COLUMN_GAP);
    let room_left = (center.x - outer - COLUMN_GAP) - (frame.x + m);
    let mut right = anchor.sin() >= -0.05;
    if right && room_right < COLUMN_WIDTH && room_left > room_right {
        right = false;
    }
    if !right && room_left < COLUMN_WIDTH && room_right > room_left {
        right = true;
    }
    let x = if right { center.x + outer + COLUMN_GAP } else { center.x - outer - COLUMN_GAP - COLUMN_WIDTH };
    let anchor_y = center.y + geometry::offset(anchor, radius).dy;
    let top = frame.y + m;
    let y = top.max((max_y - m - height).min(anchor_y - height / 2.0));
    Column {
        frame: Rect { x: x - center.x, y: y - center.y, width: COLUMN_WIDTH, height },
        on_right: right,
        rows,
    }
}

/// The row under `p` (from the ring's centre), the list scrolled down `scroll` rows.
pub fn row(p: Vector, c: &Column, scroll: usize, count: usize) -> Option<usize> {
    let f = c.frame;
    if p.dx < f.x || p.dx > f.x + f.width || p.dy < f.y || p.dy > f.y + f.height {
        return None;
    }
    let y = p.dy - f.y - COLUMN_PAD;
    if y < 0.0 {
        return None;
    }
    let i = (y / (ROW_HEIGHT + ROW_GAP)) as usize;
    if i >= c.rows {
        return None;
    }
    let k = scroll + i;
    (k < count).then_some(k)
}

/// Scrolled just enough that row `focus` shows.
pub fn scroll_keeping(focus: usize, scroll: usize, rows: usize, count: usize) -> usize {
    let mut s = scroll as i64;
    let (f, r) = (focus as i64, rows as i64);
    if f < s {
        s = f;
    } else if f >= s + r {
        s = f - r + 1;
    }
    s.min((count as i64 - r).max(0)).max(0) as usize
}

/// A row's top, relative to the list's frame, as drawn.
pub fn row_top(visible_index: usize) -> f64 {
    COLUMN_PAD + visible_index as f64 * (ROW_HEIGHT + ROW_GAP)
}

/// For the angles the table is printed in.
pub fn degrees(v: f64) -> f64 {
    v * 180.0 / PI
}

#[cfg(test)]
mod tests {
    use super::*;

    const TABLE: &str = include_str!("../../../../tests/fixtures/app-ring/windows.tsv");

    fn n(v: f64) -> String {
        format!("{v:.3}")
    }

    /// The rows every system shares: the Mac's own inputs (which windows
    /// Accessibility counts, a browser's tabs) are its business.
    fn shared(line: &str) -> bool {
        !["qualifies.", "order", "tabs.", "host.", "minSide"].iter().any(|p| line.starts_with(p))
    }

    fn mine() -> Vec<String> {
        let mut out = vec![
            format!("arcMax\t{ARC_MAX}"),
            format!("tile\t{}x{}", n(TILE_WIDTH), n(TILE_HEIGHT)),
            format!("tileGap\t{}", n(TILE_GAP)),
            format!("tileCorner\t{}", n(TILE_CORNER)),
            format!("columnWidth\t{}", n(COLUMN_WIDTH)),
            format!("columnGap\t{}", n(COLUMN_GAP)),
            format!("columnPad\t{}", n(COLUMN_PAD)),
            format!("rowHeight\t{}", n(ROW_HEIGHT)),
            format!("rowGap\t{}", n(ROW_GAP)),
            format!("rowPreview\t{}x{}", n(ROW_PREVIEW_WIDTH), n(ROW_PREVIEW_HEIGHT)),
            format!("columnRowsMax\t{COLUMN_ROWS_MAX}"),
            format!("columnScrollInterval\t{COLUMN_SCROLL_INTERVAL:.3}"),
            format!("badgeHeight\t{}", n(BADGE_HEIGHT)),
            format!("badgeOffset\t{}", n(BADGE_OFFSET)),
            format!("badgeMax\t{BADGE_MAX}"),
            format!("minimizedOpacity\t{MINIMIZED_OPACITY:.3}"),
        ];
        for count in [0, 1, 9, 99, 100, 250] {
            out.push(format!("badge.{count}\t{}", badge(count).unwrap_or_else(|| "-".into())));
        }
        for tier in [8, 16, 24] {
            let g = Geometry::new(tier);
            for slot in [0, tier / 4, tier / 2, tier * 3 / 4] {
                for count in [1, 2, 6] {
                    let spots = arc(g.angle_of_slot(slot), count, g.outer());
                    let said: Vec<String> = spots.iter().map(|s| format!("{},{}", n(s.dx), n(s.dy))).collect();
                    out.push(format!("arc.{tier}.{slot}.{count}\t{}", said.join(" ")));
                }
            }
        }
        let g = Geometry::new(16);
        let spots = arc(g.angle_of_slot(4), 3, g.outer());
        let between = Vector { dx: (spots[0].dx + spots[1].dx) / 2.0 + 400.0, dy: (spots[0].dy + spots[1].dy) / 2.0 };
        for (name, p) in [
            ("on1", spots[1]),
            ("between", between),
            ("inside", Vector { dx: g.outer() - 2.0, dy: 0.0 }),
            ("far", Vector { dx: 900.0, dy: 0.0 }),
        ] {
            let k = arc_item(p, &spots, g.outer()).map_or("-".to_string(), |k| k.to_string());
            out.push(format!("arcItem.{name}\t{k}"));
        }
        let reads: Vec<String> = (0..8)
            .map(|k| format!("{}:{}", k * 45, u8::from(reads_clockwise((k * 45) as f64 * PI / 180.0))))
            .collect();
        out.push(format!("readsClockwise\t{}", reads.join(",")));

        let screen = Rect { x: 0.0, y: 0.0, width: 1440.0, height: 900.0 };
        let mid = Point { x: 720.0, y: 450.0 };
        for (name, center, slot, count) in [
            ("mid.right.3", mid, 4, 3),
            ("mid.right.9", mid, 4, 9),
            ("mid.left.9", mid, 12, 9),
            ("mid.top.6", mid, 0, 6),
            ("edge.right.4", Point { x: 1180.0, y: 450.0 }, 4, 4),
            ("edge.right.12", Point { x: 1180.0, y: 450.0 }, 4, 12),
            ("low.left.30", Point { x: 400.0, y: 640.0 }, 10, 30),
        ] {
            match layout(&g, slot, count, center, screen) {
                Layout::Arc(s) => out.push(format!("layout.{name}\tarc {}", s.len())),
                Layout::Column(c) => out.push(format!(
                    "layout.{name}\tcolumn {} rows={} x={} y={} w={} h={}",
                    if c.on_right { "right" } else { "left" },
                    c.rows,
                    n(c.frame.x),
                    n(c.frame.y),
                    n(c.frame.width),
                    n(c.frame.height)
                )),
            }
        }
        let col = column(g.angle_of_slot(4), 30, g.outer(), g.radius, mid, screen);
        let f = col.frame;
        for (name, p) in [
            ("first", Vector { dx: f.x + f.width / 2.0, dy: f.y + COLUMN_PAD + 1.0 }),
            ("third", Vector { dx: f.x + f.width / 2.0, dy: f.y + row_top(2) + ROW_HEIGHT / 2.0 }),
            ("gap", Vector { dx: f.x + f.width / 2.0, dy: f.y + 2.0 }),
            ("outside", Vector { dx: f.x + f.width + 5.0, dy: f.y + f.height / 2.0 }),
        ] {
            for s in [0, 5] {
                let k = row(p, &col, s, 30).map_or("-".to_string(), |k| k.to_string());
                out.push(format!("row.{name}.{s}\t{k}"));
            }
        }
        for (focus, from) in [(0, 0), (9, 0), (10, 0), (29, 0), (3, 12), (25, 25)] {
            out.push(format!("scroll.{focus}.{from}\t{}", scroll_keeping(focus, from, 10, 30)));
        }
        out
    }

    #[test]
    fn the_swift_table_agrees() {
        let theirs: Vec<&str> = TABLE.lines().filter(|l| !l.is_empty() && shared(l)).collect();
        let mine = mine();
        assert_eq!(mine.len(), theirs.len(), "as many shared rows as the Mac prints");
        for (m, t) in mine.iter().zip(theirs.iter()) {
            assert_eq!(m, t);
        }
    }

    #[test]
    fn six_tiles_never_overlap_at_any_ring_size() {
        for tier in c::TIERS {
            let g = Geometry::new(tier);
            for slot in 0..tier {
                let spots = arc(g.angle_of_slot(slot), ARC_MAX, g.outer());
                for (k, s) in spots.iter().enumerate() {
                    for t in &spots[k + 1..] {
                        assert!(
                            (s.dx - t.dx).abs() >= TILE_WIDTH + 1.0 || (s.dy - t.dy).abs() >= TILE_HEIGHT + 1.0,
                            "{tier} slots, slot {slot}"
                        );
                    }
                }
            }
        }
    }
}
