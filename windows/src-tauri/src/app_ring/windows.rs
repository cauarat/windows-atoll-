//! An app's windows on the ring: the numbers on its icon and the column of
//! cards its windows go in when the pointer rests on it —
//! `AppRingWindows.swift`, held to it through tests/fixtures/app-ring/windows.tsv.
//!
//! Which windows count is each system's own business (the Mac asks
//! Accessibility, Windows the Alt+Tab list, Linux the window manager), and so
//! are a browser's tabs, which only the Mac lists. What is shared is the
//! badges and the column: Beckon's, a card per window beside the ring.
//!
//! Written in Swift's order of operations: the table holds Swift's doubles to
//! the third decimal.

use super::catalog as c;
use super::geometry::{self, Geometry, Point, Rect, Vector};

// MARK: Numbers (CSS pixels, the Mac's points)

pub const MIN_SIDE: f64 = 40.0;
/// One window: a card in a column beside the ring, Beckon's way.
pub const CARD_WIDTH: f64 = 128.0;
pub const CARD_HEIGHT: f64 = 80.0;
pub const CARD_GAP: f64 = 8.0;
pub const CARD_CORNER: f64 = 10.0;
/// From the ring's outer edge to the column.
pub const COLUMN_GAP: f64 = 18.0;
/// The most cards shown at once; the rest scroll.
pub const COLUMN_CARDS_MAX: usize = 8;
pub const COLUMN_SCROLL_INTERVAL: f64 = 0.15;
/// The number of windows: a dark capsule at the icon's bottom right.
pub const BADGE_HEIGHT: f64 = 16.0;
pub const BADGE_OFFSET: f64 = 18.0;
pub const BADGE_MAX: usize = 99;
/// The app's notifications: a red capsule at the icon's top right.
pub const NOTIFICATION_HEIGHT: f64 = 18.0;
pub const NOTIFICATION_OFFSET: f64 = 18.0;
pub const NOTIFICATION_COLOR: &str = "#FF3B30";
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

/// The number of windows on an app's icon. None when it has none: an app
/// open with none keeps only its running dot.
pub fn badge(count: usize) -> Option<String> {
    if count == 0 {
        None
    } else if count > BADGE_MAX {
        Some(format!("{BADGE_MAX}+"))
    } else {
        Some(count.to_string())
    }
}

/// An app's own badge — its notifications — as the ring shows it: nothing
/// for none, a count past 99 as "99+", a short mark as it is, a longer word
/// as a dot.
pub fn notification_badge(label: Option<&str>) -> Option<String> {
    let text = label?.trim();
    if text.is_empty() {
        return None;
    }
    let digits: String = text.chars().filter(|c| !matches!(c, ',' | '.' | ' ')).collect();
    if !digits.is_empty() && digits.chars().all(|c| c.is_ascii_digit()) {
        let n: u64 = digits.parse().unwrap_or(u64::MAX);
        return match n {
            0 => None,
            n if n > BADGE_MAX as u64 => Some(format!("{BADGE_MAX}+")),
            n => Some(n.to_string()),
        };
    }
    Some(if text.chars().count() > 3 { "•".to_string() } else { text.to_string() })
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Column {
    /// Relative to the ring's centre, y down.
    pub frame: Rect,
    pub on_right: bool,
    /// How many cards show at once; the rest scroll.
    pub rows: usize,
}

pub fn column_height(rows: usize) -> f64 {
    rows as f64 * CARD_HEIGHT + (rows.max(1) - 1) as f64 * CARD_GAP
}

/// Where an app's windows go: a column of cards beside the ring, on the side
/// its slot is on unless only the other has room, centred on the slot's
/// height and kept on the screen. `center` and `frame` share one space, y down.
pub fn column(g: &Geometry, slot: usize, count: usize, center: Point, frame: Rect) -> Column {
    let anchor = g.angle_of_slot(slot);
    let m = c::SCREEN_MARGIN;
    let fit = ((frame.height - 2.0 * m + CARD_GAP) / (CARD_HEIGHT + CARD_GAP)) as i64;
    let rows = (count as i64).min(COLUMN_CARDS_MAX as i64).min(fit).max(1) as usize;
    let height = column_height(rows);
    let max_x = frame.x + frame.width;
    let max_y = frame.y + frame.height;
    let room_right = max_x - m - (center.x + g.outer() + COLUMN_GAP);
    let room_left = (center.x - g.outer() - COLUMN_GAP) - (frame.x + m);
    let mut right = anchor.sin() >= -0.05;
    if right && room_right < CARD_WIDTH && room_left > room_right {
        right = false;
    }
    if !right && room_left < CARD_WIDTH && room_right > room_left {
        right = true;
    }
    let x = if right { center.x + g.outer() + COLUMN_GAP } else { center.x - g.outer() - COLUMN_GAP - CARD_WIDTH };
    let anchor_y = center.y + geometry::offset(anchor, g.radius).dy;
    let y = (frame.y + m).max((max_y - m - height).min(anchor_y - height / 2.0));
    Column { frame: Rect { x: x - center.x, y: y - center.y, width: CARD_WIDTH, height }, on_right: right, rows }
}

/// The card under `p` (from the ring's centre), the column scrolled down
/// `scroll` cards. The gaps beside and between the cards count for the card
/// next to them: a flick that stops a little short still lands.
pub fn row(p: Vector, col: &Column, scroll: usize, count: usize) -> Option<usize> {
    let f = col.frame;
    if p.dx < f.x - COLUMN_GAP || p.dx > f.x + f.width + COLUMN_GAP || p.dy < f.y || p.dy > f.y + f.height {
        return None;
    }
    let i = (((p.dy - f.y) / (CARD_HEIGHT + CARD_GAP)) as usize).min(col.rows - 1);
    let k = scroll + i;
    (k < count).then_some(k)
}

/// Scrolled just enough that card `focus` shows.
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

/// A card's top, relative to the column's frame, as drawn.
pub fn row_top(visible_index: usize) -> f64 {
    visible_index as f64 * (CARD_HEIGHT + CARD_GAP)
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

    fn mine(theirs: &[&str]) -> Vec<String> {
        let mut out = vec![
            format!("card\t{}x{}", n(CARD_WIDTH), n(CARD_HEIGHT)),
            format!("cardGap\t{}", n(CARD_GAP)),
            format!("cardCorner\t{}", n(CARD_CORNER)),
            format!("columnGap\t{}", n(COLUMN_GAP)),
            format!("columnCardsMax\t{COLUMN_CARDS_MAX}"),
            format!("columnScrollInterval\t{COLUMN_SCROLL_INTERVAL:.3}"),
            format!("badgeHeight\t{}", n(BADGE_HEIGHT)),
            format!("badgeOffset\t{}", n(BADGE_OFFSET)),
            format!("badgeMax\t{BADGE_MAX}"),
            format!("notificationHeight\t{}", n(NOTIFICATION_HEIGHT)),
            format!("notificationOffset\t{}", n(NOTIFICATION_OFFSET)),
            format!("notificationColor\t{NOTIFICATION_COLOR}"),
            format!("minimizedOpacity\t{MINIMIZED_OPACITY:.3}"),
        ];
        for count in [0, 1, 9, 99, 100, 250] {
            out.push(format!("badge.{count}\t{}", badge(count).unwrap_or_else(|| "-".into())));
        }
        // The labels are the Mac's own; asked again here, each as the table names it.
        for line in theirs.iter().filter(|l| l.starts_with("notification.") && !l.starts_with("notificationH")
            && !l.starts_with("notificationO") && !l.starts_with("notificationC"))
        {
            let label = line.split('\t').next().unwrap().trim_start_matches("notification.");
            out.push(format!("notification.{label}\t{}", notification_badge(Some(label)).unwrap_or_else(|| "-".into())));
        }

        let g = Geometry::new(16);
        let screen = Rect { x: 0.0, y: 0.0, width: 1440.0, height: 900.0 };
        let mid = Point { x: 720.0, y: 450.0 };
        let said = |c: Column| {
            format!(
                "{} rows={} x={} y={} w={} h={}",
                if c.on_right { "right" } else { "left" },
                c.rows,
                n(c.frame.x),
                n(c.frame.y),
                n(c.frame.width),
                n(c.frame.height)
            )
        };
        for (name, center, slot, count) in [
            ("mid.right.1", mid, 4, 1),
            ("mid.right.2", mid, 4, 2),
            ("mid.right.30", mid, 4, 30),
            ("mid.left.3", mid, 12, 3),
            ("mid.top.5", mid, 0, 5),
            ("mid.bottom.5", mid, 8, 5),
            ("edge.right.4", Point { x: 1180.0, y: 450.0 }, 4, 4),
            ("edge.left.4", Point { x: 260.0, y: 450.0 }, 12, 4),
            ("low.right.6", Point { x: 720.0, y: 760.0 }, 6, 6),
            ("short.right.12", mid, 4, 12),
        ] {
            let frame = if name.starts_with("short") { Rect { height: 400.0, ..screen } } else { screen };
            out.push(format!("column.{name}\t{}", said(column(&g, slot, count, center, frame))));
        }
        let col = column(&g, 4, 30, mid, screen);
        let f = col.frame;
        let cx = f.x + f.width / 2.0;
        for (name, p) in [
            ("first", Vector { dx: cx, dy: f.y + 1.0 }),
            ("third", Vector { dx: cx, dy: f.y + row_top(2) + CARD_HEIGHT / 2.0 }),
            ("gap", Vector { dx: cx, dy: f.y + row_top(1) - CARD_GAP / 2.0 }),
            ("short", Vector { dx: f.x - COLUMN_GAP + 1.0, dy: f.y + row_top(1) + 4.0 }),
            ("beyond", Vector { dx: f.x + f.width + COLUMN_GAP + 1.0, dy: f.y + f.height / 2.0 }),
            ("above", Vector { dx: cx, dy: f.y - 1.0 }),
            ("last", Vector { dx: cx, dy: f.y + f.height }),
        ] {
            for s in [0, 5] {
                let k = row(p, &col, s, 30).map_or("-".to_string(), |k| k.to_string());
                out.push(format!("row.{name}.{s}\t{k}"));
            }
        }
        for (focus, from) in [(0, 0), (7, 0), (8, 0), (29, 0), (3, 12), (25, 25)] {
            out.push(format!("scroll.{focus}.{from}\t{}", scroll_keeping(focus, from, 8, 30)));
        }
        out
    }

    #[test]
    fn the_swift_table_agrees() {
        let theirs: Vec<&str> = TABLE.lines().filter(|l| !l.is_empty() && shared(l)).collect();
        let mine = mine(&theirs);
        assert_eq!(mine.len(), theirs.len(), "as many shared rows as the Mac prints");
        for (m, t) in mine.iter().zip(theirs.iter()) {
            assert_eq!(m, t);
        }
    }
}
