//! The app ring's numbers — `AppRingCatalog.swift`, held to it through
//! tests/fixtures/app-ring/catalog.tsv, which the Swift suite writes.
//!
//! Logical pixels (the Mac's points) and seconds.

pub const ICON_SIZE: f64 = 48.0;
pub const ICON_GAP: f64 = 14.0;
pub const SLOT_PITCH: f64 = 62.0;
/// The ring takes the smallest tier that fits, so the slots only move when
/// the count crosses one: a flick learned yesterday still opens the same app.
pub const TIERS: [usize; 5] = [8, 12, 16, 20, 24];
pub const MAX_SLOTS: usize = 24;
pub const MIN_RADIUS: f64 = 112.0;
pub const BAND_WIDTH: f64 = 68.0;
/// How far the pointer has to travel from where it was pressed before a
/// direction counts.
pub const DEAD_ZONE: f64 = 24.0;
/// Past the ring's outer edge by this much, a flick cancels instead.
pub const CANCEL_BEYOND: f64 = 120.0;
/// In click mode, how far past the ring a hover or a click still counts.
pub const STICKY_REACH: f64 = 60.0;
pub const SCREEN_MARGIN: f64 = 12.0;
pub const RUNNING_DOT_INSET: f64 = 29.5;
pub const MARKER_INSET: f64 = 9.0;

pub const TARGET_SCALE: f64 = 1.35;
pub const WAVE_WIDTH: f64 = 1.1;
pub const FAN_ANCHOR_SCALE: f64 = 1.18;

pub const FAN_GAP: f64 = 22.0;
pub const FAN_ITEM_SIZE: f64 = 44.0;
pub const FAN_ITEM_GAP: f64 = 12.0;
pub const FAN_ARC_MAX: usize = 9;
/// A phrase on the Clipboard's fan is a pill with its nickname or initials,
/// as wide as the longest one needs within these bounds.
pub const PHRASE_PILL_HEIGHT: f64 = 30.0;
pub const PHRASE_PILL_MIN_WIDTH: f64 = 52.0;
pub const PHRASE_PILL_MAX_WIDTH: f64 = 104.0;
pub const PHRASE_PILL_PADDING: f64 = 26.0;

/// A press released this fast without aiming leaves the ring open for a click.
pub const QUICK_PRESS: f64 = 0.30;
/// A second press this soon after the first, still in the dead zone, goes
/// back to the previous app.
pub const DOUBLE_PRESS: f64 = 0.45;
pub const FAN_DWELL: f64 = 0.25;

pub const OPEN_RESPONSE: f64 = 0.22;
pub const OPEN_DAMPING: f64 = 0.82;
pub const AIM_RESPONSE: f64 = 0.18;
pub const AIM_DAMPING: f64 = 0.86;
pub const OPEN_SCALE_FROM: f64 = 0.88;
pub const CLOSE_DURATION: f64 = 0.12;

pub const NOTCHY_ACTIONS_MIN: usize = 1;
pub const NOTCHY_ACTIONS_MAX: usize = 9;

/// The least left between two phrases of the Clipboard's fan for both to
/// stand round the ring.
pub const FAN_CLEARANCE: f64 = 4.0;

pub const MASCOT_TILE: f64 = 40.0;
pub const MASCOT_CORNER: f64 = 9.0;
pub const MASCOT_BODY: f64 = 30.0;
pub const MASCOT_BADGE: f64 = 14.0;

/// `AppRingCatalog.Defaults.doublePress`.
pub const DEFAULT_DOUBLE_PRESS: bool = true;

#[cfg(test)]
mod tests {
    use super::*;

    const TABLE: &str = include_str!("../../../../tests/fixtures/app-ring/catalog.tsv");

    #[test]
    fn the_swift_table_agrees() {
        let mut seen = 0;
        for row in TABLE.lines().filter(|l| !l.is_empty()) {
            let (name, value) = row.split_once('\t').expect("a name and a value");
            let number = |v: f64| {
                let want: f64 = value.parse().unwrap_or_else(|_| panic!("{name} is a number"));
                assert!((v - want).abs() < 1e-9, "{name}: the Mac has {want}, Rust {v}");
            };
            seen += 1;
            match name {
                "iconSize" => number(ICON_SIZE),
                "iconGap" => number(ICON_GAP),
                "slotPitch" => number(SLOT_PITCH),
                "tiers" => {
                    let want: Vec<usize> = value.split(',').map(|t| t.parse().unwrap()).collect();
                    assert_eq!(TIERS.to_vec(), want, "the tiers");
                }
                "maxSlots" => assert_eq!(MAX_SLOTS.to_string(), value),
                "minRadius" => number(MIN_RADIUS),
                "bandWidth" => number(BAND_WIDTH),
                "deadZone" => number(DEAD_ZONE),
                "cancelBeyond" => number(CANCEL_BEYOND),
                "stickyReach" => number(STICKY_REACH),
                "screenMargin" => number(SCREEN_MARGIN),
                "runningDotInset" => number(RUNNING_DOT_INSET),
                "markerInset" => number(MARKER_INSET),
                "targetScale" => number(TARGET_SCALE),
                "waveWidth" => number(WAVE_WIDTH),
                "fanAnchorScale" => number(FAN_ANCHOR_SCALE),
                "fanGap" => number(FAN_GAP),
                "fanItemSize" => number(FAN_ITEM_SIZE),
                "fanItemGap" => number(FAN_ITEM_GAP),
                "fanArcMax" => assert_eq!(FAN_ARC_MAX.to_string(), value),
                "fanClearance" => number(FAN_CLEARANCE),
                "phrasePillHeight" => number(PHRASE_PILL_HEIGHT),
                "phrasePillMinWidth" => number(PHRASE_PILL_MIN_WIDTH),
                "phrasePillMaxWidth" => number(PHRASE_PILL_MAX_WIDTH),
                "phrasePillPadding" => number(PHRASE_PILL_PADDING),
                "quickPress" => number(QUICK_PRESS),
                "doublePress" => number(DOUBLE_PRESS),
                "fanDwell" => number(FAN_DWELL),
                "openResponse" => number(OPEN_RESPONSE),
                "openDamping" => number(OPEN_DAMPING),
                "aimResponse" => number(AIM_RESPONSE),
                "aimDamping" => number(AIM_DAMPING),
                "openScaleFrom" => number(OPEN_SCALE_FROM),
                "closeDuration" => number(CLOSE_DURATION),
                "notchyActions" => {
                    assert_eq!(format!("{NOTCHY_ACTIONS_MIN}-{NOTCHY_ACTIONS_MAX}"), value);
                }
                "mascotTile" => number(MASCOT_TILE),
                "mascotCorner" => number(MASCOT_CORNER),
                "mascotBody" => number(MASCOT_BODY),
                "mascotBadge" => number(MASCOT_BADGE),
                // Names and colours the page draws, and the Mac's trackpad:
                // the TypeScript twin answers for those.
                _ => seen -= 1,
            }
        }
        assert_eq!(seen, 39, "every number the Mac lists is a number Rust has");
    }
}
