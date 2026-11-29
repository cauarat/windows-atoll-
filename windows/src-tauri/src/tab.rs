//! The docked tab's size — `IslandTabLayout.swift`, the part Rust needs.
//!
//! Rust sizes the dock windows (`island.rs`, `replicas.rs`), so it needs how
//! wide the tab is, how tall it stands for what it holds, and how much it
//! keeps under the bottom tip for the handle. The page draws the rest from
//! `src/core/tab.ts`. All three are held to `tests/fixtures/island-tab.tsv`.

use crate::anchor::Size;
use std::sync::atomic::{AtomicUsize, Ordering};

/// How wide the tab is: a disc and its margins.
pub const WIDTH: f64 = 56.0;
/// A slot's disc, and the gap between two.
const DISC: f64 = 34.0;
const GAP: f64 = 20.0;
const PITCH: f64 = DISC + GAP;
/// The concave ear into the bezel and the convex corner into the inner side.
const EAR_RADIUS: f64 = 17.0;
const CORNER_RADIUS: f64 = 20.0;
const SHOULDER: f64 = EAR_RADIUS + CORNER_RADIUS;
/// The first slot's centre below the top tip, and the body kept below the last.
const FIRST_SLOT: f64 = 47.0;
const TAIL: f64 = 14.0;
/// Mochi and the "+": what the tab holds with nothing pinned.
pub const DEFAULT_SLOTS: usize = 2;
/// More than this and the tab outgrows any screen worth docking to.
pub const MAX_SLOTS: usize = 12;
/// The band kept under the tab for the handle.
pub const HANDLE_REACH: f64 = 24.0;

/// How tall a tab with this many slots is, the "+" counted, tip to tip.
pub const fn height(slots: usize) -> f64 {
    let n = if slots < 1 { 1 } else if slots > MAX_SLOTS { MAX_SLOTS } else { slots };
    FIRST_SLOT + PITCH * ((n - 1) as f64) + TAIL + SHOULDER
}

pub const fn size(slots: usize) -> Size {
    Size { w: WIDTH, h: height(slots) }
}

/// The tab with nothing pinned: what the window is sized for until the page
/// says how many slots it draws.
pub const DEFAULT_TAB: Size = size(DEFAULT_SLOTS);

/// How many slots the page is drawing the live tab with — sent with every
/// `set_collapsed` — which the dock windows and the resting copies are sized
/// from. The page draws from the same count, so the two cannot disagree.
static LIVE_SLOTS: AtomicUsize = AtomicUsize::new(DEFAULT_SLOTS);

/// Takes the page's count; true when it changed, so the windows are placed again.
pub fn set_live_slots(slots: usize) -> bool {
    let n = slots.clamp(1, MAX_SLOTS);
    LIVE_SLOTS.swap(n, Ordering::Relaxed) != n
}

/// The tab as the page is drawing it.
pub fn live() -> Size {
    size(LIVE_SLOTS.load(Ordering::Relaxed))
}

#[cfg(test)]
mod tests {
    use super::*;

    const TABLE: &str = include_str!("../../../tests/fixtures/island-tab.tsv");

    #[test]
    fn the_swift_table_agrees() {
        let mut heights = 0;
        for row in TABLE.lines().filter(|l| !l.is_empty()) {
            let cells: Vec<&str> = row.split('\t').collect();
            match cells[0] {
                "const" => {
                    let v: f64 = cells[2].parse().unwrap();
                    match cells[1] {
                        "width" => assert_eq!(WIDTH, v, "the tab's width"),
                        "handleReach" => assert_eq!(HANDLE_REACH, v, "the handle's reach"),
                        "shoulder" => assert_eq!(SHOULDER, v, "the shoulder"),
                        "pitch" => assert_eq!(PITCH, v, "the pitch"),
                        _ => {}
                    }
                }
                "count" => {
                    let v: usize = cells[2].parse().unwrap();
                    match cells[1] {
                        "defaultSlots" => assert_eq!(DEFAULT_SLOTS, v),
                        "maxSlots" => assert_eq!(MAX_SLOTS, v),
                        _ => {}
                    }
                }
                "height" => {
                    let n: usize = cells[1].parse().unwrap();
                    let h: f64 = cells[2].parse().unwrap();
                    assert!((height(n) - h).abs() < 1e-9, "{n} slots stand {h} tall, not {}", height(n));
                    heights += 1;
                }
                _ => {}
            }
        }
        assert!(heights >= MAX_SLOTS, "the table has a height per slot count");
        assert_eq!(DEFAULT_TAB, Size { w: 56.0, h: 152.0 });
        assert_eq!(height(0), height(1), "one slot is the floor");
        assert_eq!(height(40), height(MAX_SLOTS), "twelve is the ceiling");
    }
}
