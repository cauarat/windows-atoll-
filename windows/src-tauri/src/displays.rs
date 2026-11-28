// Which displays Mochi is on, which one is live, and where she sits on each —
// the rules half of IslandDisplays.swift, ported value for value and held to
// the table its tests write, tests/fixtures/island-displays.tsv, as
// src/core/displays.ts is.
//
// Nothing on the PC calls these yet: the island here still follows `screen`,
// "primary" or "cursor", one display at a time. They are ported ahead of being
// wired so the rules exist once, in one shape, on all three sides — which is
// why the module allows dead code outside its tests.
//
// A display arrives already keyed. Telling two identical monitors apart — the
// ColorSync UUID and its place among its twins — is the Mac's own business,
// read off its own screens. Frames are in the Mac's y-up space, the one the
// table was written in; `pointer_is_on` is the one rule where that shows.

#![cfg_attr(not(test), allow(dead_code))]

use std::collections::{BTreeSet, HashMap};

use crate::anchor::{Point, Rect};

/// A display reduced to what the rules actually need.
#[derive(Clone, PartialEq, Debug)]
pub struct DisplayInfo {
    /// Stable across reconnects and reboots; None when the system will not give one.
    pub id: Option<String>,
    pub frame: Rect,
    /// What the display calls itself.
    pub name: String,
}

// ── Telling displays apart ───────────────────────────────────────────────────

/// Whether a stored entry means this display.
///
/// Exactly, or — for a bare UUID written before displays had keys — every
/// display with that UUID, which is what ticking "LF24T35" meant then.
pub fn matches(entry: &str, key: &str) -> bool {
    entry == key
        || (!entry.contains('#')
            && key.strip_prefix(entry).is_some_and(|rest| rest.starts_with('#')))
}

/// Swift's `(minX, minY) < (minX, minY)`: left to right, then by `y` where two
/// share an x.
fn left_to_right(a: &Rect, b: &Rect) -> std::cmp::Ordering {
    let by = |p: f64, q: f64| p.partial_cmp(&q).unwrap_or(std::cmp::Ordering::Equal);
    by(a.x, b.x).then(by(a.y, b.y))
}

/// What Settings calls each display: its name, numbered left to right when two
/// displays share it.
pub fn labels(displays: &[DisplayInfo]) -> Vec<String> {
    let names: Vec<&str> = displays
        .iter()
        .map(|d| if d.name.is_empty() { "Display" } else { d.name.as_str() })
        .collect();
    (0..displays.len())
        .map(|i| {
            let mut twins: Vec<usize> =
                (0..displays.len()).filter(|&j| names[j] == names[i]).collect();
            twins.sort_by(|&a, &b| left_to_right(&displays[a].frame, &displays[b].frame));
            if twins.len() <= 1 {
                return names[i].to_string();
            }
            let place = twins.iter().position(|&j| j == i).unwrap_or(0) + 1;
            format!("{} ({place})", names[i])
        })
        .collect()
}

// ── Which displays ───────────────────────────────────────────────────────────

/// Where the island may be.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Mode {
    /// One island, on the display the pointer is on.
    Cursor,
    /// An island on every display; the one under the pointer is live.
    All,
    /// The main display only.
    Main,
    /// The displays ticked on the map, an island on each.
    Custom,
}

/// In the order Settings offers them, and the order the table walks them.
pub const MODES: [Mode; 4] = [Mode::Cursor, Mode::All, Mode::Main, Mode::Custom];

impl Mode {
    /// The word the preference spells it with.
    pub fn name(self) -> &'static str {
        match self {
            Mode::Cursor => "cursor",
            Mode::All => "all",
            Mode::Main => "main",
            Mode::Custom => "custom",
        }
    }

    pub fn from_name(s: &str) -> Option<Mode> {
        MODES.into_iter().find(|m| m.name() == s)
    }
}

/// The mode a preference describes. Before there were modes there was only the
/// selection: empty meant "follow the pointer everywhere", anything else meant
/// "these displays".
pub fn migrated_mode(stored: Option<&str>, selection: &BTreeSet<String>) -> Mode {
    if let Some(m) = stored.and_then(Mode::from_name) {
        return m;
    }
    if selection.is_empty() {
        Mode::Cursor
    } else {
        Mode::Custom
    }
}

/// The displays the island may be on, as indices; the first display is the main
/// one.
///
/// A custom choice with none of its displays attached falls back to the main
/// display. Unplugging the one display somebody picked must not leave Mochi with
/// nowhere to be, and must not turn into an island on every display either; the
/// choice is kept for when the display comes back.
pub fn allowed(keys: &[String], mode: Mode, selection: &BTreeSet<String>) -> Vec<usize> {
    if keys.is_empty() {
        return Vec::new();
    }
    match mode {
        Mode::Cursor | Mode::All => (0..keys.len()).collect(),
        Mode::Main => vec![0],
        Mode::Custom => {
            let picked: Vec<usize> = (0..keys.len())
                .filter(|&i| selection.iter().any(|entry| matches(entry, &keys[i])))
                .collect();
            if picked.is_empty() {
                vec![0]
            } else {
                picked
            }
        }
    }
}

/// Whether a point is on a display, the way the pointer is.
///
/// In the Mac's y-up space a pointer pressed against the top of the screen
/// reads the frame's top edge — `y + h` — which a half-open containment test
/// would leave out, and the top of the screen is exactly where the notch is. So
/// the bottom edge is the one left out instead. A caller in a y-down space, as
/// every monitor here is, flips first or loses the top row of its screen.
pub fn pointer_is_on(p: Point, r: &Rect) -> bool {
    p.x >= r.x && p.x < r.x + r.w && p.y > r.y && p.y <= r.y + r.h
}

/// Where the live island goes, and which displays get a resting one.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Plan {
    pub live: Option<usize>,
    pub resting: Vec<usize>,
}

/// The whole of "which island is where", as one function.
///
/// The live island goes to the allowed display under the pointer, except while
/// it is locked — a card open, or being carried — when moving it would take it
/// out from under the hand. `Main` never follows the pointer. `All` and
/// `Custom` rest an island on every other allowed display.
pub fn plan(
    displays: &[DisplayInfo],
    keys: &[String],
    mode: Mode,
    selection: &BTreeSet<String>,
    cursor: Option<Point>,
    live_on: Option<usize>,
    live_locked: bool,
) -> Plan {
    let ok = allowed(keys, mode, selection);
    let Some(&first) = ok.first() else {
        return Plan { live: None, resting: Vec::new() };
    };
    let under =
        cursor.and_then(|c| ok.iter().copied().find(|&i| pointer_is_on(c, &displays[i].frame)));
    let on = live_on.filter(|i| ok.contains(i));
    let live = match (live_locked, on, under) {
        (true, Some(on), _) => on,
        (_, _, Some(under)) => under,
        (_, Some(on), None) => on,
        _ => first,
    };
    let resting = if mode == Mode::All || mode == Mode::Custom {
        ok.into_iter().filter(|&i| i != live).collect()
    } else {
        Vec::new()
    };
    Plan { live: Some(live), resting }
}

// ── Where on each ────────────────────────────────────────────────────────────

/// A display's own position, or the default one it has never been given.
pub fn position(key: &str, positions: &HashMap<String, String>, fallback: &str) -> String {
    positions.get(key).cloned().unwrap_or_else(|| fallback.to_string())
}

/// What the choice of displays becomes once the island has been dropped on
/// `target`, having been picked up on `origin`.
///
/// The drop wins: a hand that carried the island somewhere wanted it there.
/// Following the pointer, or on every display, it is already allowed. On the
/// main display alone, or one chosen display, the choice moves with it. Among
/// several chosen displays, the one it came from is swapped for the one it went
/// to. Chosen displays that are not attached are kept.
pub fn after_drop(
    mode: Mode,
    selection: &BTreeSet<String>,
    keys: &[String],
    origin: Option<&str>,
    target: &str,
) -> (Mode, BTreeSet<String>) {
    match mode {
        Mode::Cursor | Mode::All => (mode, selection.clone()),
        Mode::Main => {
            if keys.first().map(String::as_str) == Some(target) {
                return (mode, selection.clone());
            }
            (Mode::Custom, BTreeSet::from([target.to_string()]))
        }
        Mode::Custom => {
            // Bare UUIDs become keys first, so the set is edited display by display.
            let mut set = BTreeSet::new();
            for entry in selection {
                let hits: Vec<&String> = keys.iter().filter(|k| matches(entry, k)).collect();
                if hits.is_empty() {
                    set.insert(entry.clone());
                } else {
                    set.extend(hits.into_iter().cloned());
                }
            }
            let attached: Vec<String> = set.iter().filter(|k| keys.contains(k)).cloned().collect();
            if attached.iter().any(|k| k == target) {
                return (Mode::Custom, set);
            }
            if attached.len() <= 1 {
                for k in &attached {
                    set.remove(k);
                }
            } else if let Some(o) = origin.filter(|o| attached.iter().any(|k| k == o)) {
                set.remove(o);
            }
            set.insert(target.to_string());
            (Mode::Custom, set)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Written by `IslandDisplaysTests --dump`, checked in, and kept current by
    /// scripts/test-island-displays.sh.
    const TABLE: &str = include_str!("../../../tests/fixtures/island-displays.tsv");

    fn rows(kind: &str) -> Vec<Vec<&'static str>> {
        TABLE
            .lines()
            .map(|line| line.split('\t').collect::<Vec<_>>())
            .filter(|row| row[0] == kind)
            .collect()
    }

    fn n(s: &str) -> f64 {
        s.parse().unwrap_or_else(|_| panic!("not a number in the table: {s:?}"))
    }

    fn set(s: &str) -> BTreeSet<String> {
        if s == "-" {
            BTreeSet::new()
        } else {
            s.split(',').map(str::to_string).collect()
        }
    }

    fn list<T: ToString>(xs: impl IntoIterator<Item = T>) -> String {
        let v: Vec<String> = xs.into_iter().map(|x| x.to_string()).collect();
        if v.is_empty() {
            "-".to_string()
        } else {
            v.join(",")
        }
    }

    /// Every row that is off in one failure, rather than the first of them.
    fn none_wrong(wrong: &[String], of: usize, what: &str) {
        assert!(wrong.is_empty(), "{} of {of} {what}:\n  {}", wrong.len(), wrong.join("\n  "));
    }

    fn mode(s: &str) -> Mode {
        Mode::from_name(s)
            .unwrap_or_else(|| panic!("the table names a mode this side does not have: {s}"))
    }

    /// The displays the table was written over, keyed, in its order.
    fn attached() -> (Vec<DisplayInfo>, Vec<String>) {
        rows("display")
            .into_iter()
            .map(|r| {
                let frame = Rect { x: n(r[2]), y: n(r[3]), w: n(r[4]), h: n(r[5]) };
                (DisplayInfo { id: None, frame, name: String::new() }, r[1].to_string())
            })
            .unzip()
    }

    /// The pointers the table names, as `IslandDisplaysTests.dump` places them.
    fn cursor(name: &str) -> Option<Point> {
        match name {
            "laptop" => Some(Point { x: 700.0, y: 500.0 }),
            "twinA" => Some(Point { x: 2000.0, y: 500.0 }),
            "twinB" => Some(Point { x: 4000.0, y: 500.0 }),
            "nowhere" => Some(Point { x: -500.0, y: -500.0 }),
            "none" => None,
            "top-of-laptop" => Some(Point { x: 700.0, y: 982.0 }),
            other => panic!("the table names a pointer this side does not know: {other}"),
        }
    }

    #[test]
    fn every_plan_is_the_one_swift_makes() {
        let (displays, keys) = attached();
        let table = rows("plan");
        assert!(!table.is_empty() && !keys.is_empty());
        let mut wrong = Vec::new();
        for r in &table {
            let live_on = if r[4] == "-" { None } else { Some(r[4].parse().unwrap()) };
            let p =
                plan(&displays, &keys, mode(r[1]), &set(r[2]), cursor(r[3]), live_on, r[5] == "1");
            let got = format!(
                "{} {}",
                p.live.map_or("-".to_string(), |i| i.to_string()),
                list(p.resting)
            );
            let want = format!("{} {}", r[6], r[7]);
            if got != want {
                wrong.push(format!("{r:?}: got {got}"));
            }
        }
        none_wrong(&wrong, table.len(), "plans differ");
    }

    #[test]
    fn every_drop_changes_the_choice_the_way_swift_does() {
        let (_, keys) = attached();
        let table = rows("drop");
        assert!(!table.is_empty());
        let mut wrong = Vec::new();
        for r in &table {
            let origin = if r[3] == "-" { None } else { Some(r[3]) };
            let (m, s) = after_drop(mode(r[1]), &set(r[2]), &keys, origin, r[4]);
            let got = format!("{} {}", m.name(), list(s));
            let want = format!("{} {}", r[5], r[6]);
            if got != want {
                wrong.push(format!("{r:?}: got {got}"));
            }
        }
        none_wrong(&wrong, table.len(), "drops differ");
    }

    // ── The named cases, as IslandDisplaysTests.swift words them ─────────────

    /// This Mac: a notched laptop, and two identical Samsungs to its right that
    /// macOS gives the same UUID, because they have no serial number.
    fn this_mac() -> Vec<DisplayInfo> {
        let d = |id: &str, x: f64, w: f64, h: f64, name: &str| DisplayInfo {
            id: Some(id.to_string()),
            frame: Rect { x, y: 0.0, w, h },
            name: name.to_string(),
        };
        vec![
            d("builtin", 0.0, 1512.0, 982.0, "Built-in Retina Display"),
            d("samsung", 1512.0, 1920.0, 1080.0, "LF24T35"),
            d("samsung", 3432.0, 1920.0, 1080.0, "LF24T35"),
        ]
    }

    #[test]
    fn a_bare_uuid_means_both_twins_and_a_key_means_one() {
        assert!(matches("samsung", "samsung#2"));
        assert!(!matches("samsung#1", "samsung#2"));
        assert!(!matches("sam", "samsung#1"), "a UUID is not a prefix of another");
    }

    #[test]
    fn settings_numbers_the_twins_left_to_right() {
        let mac = this_mac();
        assert_eq!(labels(&mac), ["Built-in Retina Display", "LF24T35 (1)", "LF24T35 (2)"]);
        let shuffled = [mac[0].clone(), mac[2].clone(), mac[1].clone()];
        assert_eq!(labels(&shuffled), ["Built-in Retina Display", "LF24T35 (2)", "LF24T35 (1)"]);
        let nameless = DisplayInfo { id: None, frame: Rect::default(), name: String::new() };
        assert_eq!(labels(&[nameless]), ["Display"]);
    }

    #[test]
    fn the_mode_a_preference_from_before_modes_describes() {
        let none = BTreeSet::new();
        let some = BTreeSet::from(["samsung".to_string()]);
        assert_eq!(migrated_mode(None, &none), Mode::Cursor);
        assert_eq!(migrated_mode(None, &some), Mode::Custom);
        assert_eq!(migrated_mode(Some("all"), &some), Mode::All, "a stored mode wins");
        assert_eq!(
            migrated_mode(Some("everywhere"), &none),
            Mode::Cursor,
            "one from a newer build falls back"
        );
    }

    #[test]
    fn no_displays_at_all_is_nothing_not_a_crash() {
        let p = plan(&[], &[], Mode::All, &BTreeSet::new(), Some(Point::default()), None, false);
        assert_eq!(p, Plan { live: None, resting: Vec::new() });
    }

    /// The pointer pressed against the top of the screen — where the notch is —
    /// reads the display's maxY, which a half-open test leaves out.
    #[test]
    fn the_very_top_row_of_a_screen_is_on_it() {
        let laptop = this_mac()[0].frame;
        assert!(pointer_is_on(Point { x: 700.0, y: 982.0 }, &laptop));
        assert!(
            !pointer_is_on(Point { x: 700.0, y: 0.0 }, &laptop),
            "the bottom row of the one above is not"
        );
    }

    #[test]
    fn a_display_keeps_its_own_position() {
        let positions = HashMap::from([("samsung#2".to_string(), "right:0.4".to_string())]);
        assert_eq!(position("samsung#2", &positions, "top-centre"), "right:0.4");
        assert_eq!(
            position("samsung#1", &positions, "top-centre"),
            "top-centre",
            "its twin keeps the default"
        );
    }
}
