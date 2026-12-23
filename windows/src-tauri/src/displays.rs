// Which displays Mochi is on, which one is live, and where she sits on each —
// the rules half of IslandDisplays.swift, ported value for value and held to
// the table its tests write, tests/fixtures/island-displays.tsv, as
// src/core/displays.ts is.
//
// island.rs asks these where the live island goes (`plan`), and where it sits
// once it is there (`position`); a drop asks `after_drop`, replicas.rs which
// displays rest a copy (`plan`'s `resting`), and monitors.rs what Settings
// calls each display (`labels`).
//
// A display arrives already keyed. The Mac tells two identical monitors apart
// by the ColorSync UUID and its place among its twins; a PC has neither, and
// "Telling displays apart, here" below is how Windows and Linux key theirs.
// Frames are in the Mac's y-up space, the one the table was written in;
// `pointer_is_on` is the one rule where that shows, and `y_up` turns a PC's
// y-down monitor into it.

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

// ── Telling displays apart, here ─────────────────────────────────────────────
//
// What a key is made of is each platform's business, as the ColorSync UUID is
// the Mac's: only the rules above have to agree on what one means. A prefix per
// platform, so a settings.json carried from one to the other matches nothing
// rather than the wrong display.

/// FNV-1a, 64 bits: a short, stable stand-in for a long device path. Nobody
/// has to agree with it but this build and the next, so the simplest hash that
/// spreads well is enough.
pub fn fnv64(bytes: &[u8]) -> u64 {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for &byte in bytes {
        hash ^= u64::from(byte);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    hash
}

/// A Windows monitor's key: `w:` and the hash of its device path, which names
/// the monitor and the connector it is on and outlives a reboot, a reconnect
/// and a change of the display's number. Lowercased first, because Windows
/// hands the same path back in more than one case.
pub fn windows_key(device_path: &str) -> String {
    format!("w:{:016x}", fnv64(device_path.to_lowercase().as_bytes()))
}

/// A Linux output's key before twins are told apart: `l:` and its name, or its
/// size when GDK gives none — which is at least the same display each time it
/// comes back.
pub fn linux_key(name: Option<&str>, w: f64, h: f64) -> String {
    match name.map(str::trim).filter(|n| !n.is_empty()) {
        Some(name) => format!("l:{name}"),
        None => format!("l:{}x{}", w.round(), h.round()),
    }
}

/// Keys that two displays share get their place among the displays that share
/// them, left to right — `base#1`, `base#2` — the way the Mac numbers twins
/// (`IslandDisplays.keys(for:)`). With `always`, a key nobody shares is numbered
/// too, so it does not change when a twin is plugged in beside it: the Mac's
/// choice, and Linux's, whose names are not always unique. Without it a unique
/// key is left as it is: a Windows device path already is.
pub fn twin_keys(bases: &[String], frames: &[Rect], always: bool) -> Vec<String> {
    (0..bases.len())
        .map(|i| {
            let mut twins: Vec<usize> = (0..bases.len()).filter(|&j| bases[j] == bases[i]).collect();
            if twins.len() <= 1 && !always {
                return bases[i].clone();
            }
            twins.sort_by(|&a, &b| left_to_right(&frames[a], &frames[b]));
            let place = twins.iter().position(|&j| j == i).unwrap_or(0) + 1;
            format!("{}#{place}", bases[i])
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
/// every monitor here is, flips first (`y_up`) or loses the top row of its
/// screen.
pub fn pointer_is_on(p: Point, r: &Rect) -> bool {
    p.x >= r.x && p.x < r.x + r.w && p.y > r.y && p.y <= r.y + r.h
}

/// A y-down monitor — Windows' and GDK's, origin at the top-left of the main
/// display — in the y-up space the rules were written in.
///
/// Mirrored about y = 0, so the top row of a monitor lands on its y-up top edge
/// and the rule above keeps it: a pointer pressed against the top of a PC's
/// screen is on that screen, and the row just under its bottom edge is on the
/// one below. Any units, as long as the pointer is in the same ones.
pub fn y_up(frame: Rect) -> Rect {
    Rect { x: frame.x, y: -(frame.y + frame.h), w: frame.w, h: frame.h }
}

/// A y-down pointer, in the space `y_up` puts its monitors in.
pub fn y_up_point(p: Point) -> Point {
    Point { x: p.x, y: -p.y }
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

/// The displays with a Notchy on them while one is carried off `origin`: where
/// a duplicate cannot be put down, as there is never more than one on a
/// display. Following the pointer there is only ever the one in the hand,
/// however many displays it may go to.
pub fn occupied(
    keys: &[String],
    mode: Mode,
    selection: &BTreeSet<String>,
    origin: Option<&str>,
) -> BTreeSet<String> {
    let mut had = BTreeSet::new();
    if mode != Mode::Cursor {
        had.extend(allowed(keys, mode, selection).into_iter().map(|i| keys[i].clone()));
    }
    had.extend(keys.iter().filter(|k| origin == Some(k.as_str())).cloned());
    had
}

/// The choice after a duplicate was put down on `target`: the displays that had
/// one, and that one. A display that already has one takes no other, so nothing
/// changes. Every attached display is "every display"; chosen displays that are
/// not attached are kept.
pub fn duplicating(
    mode: Mode,
    selection: &BTreeSet<String>,
    keys: &[String],
    origin: Option<&str>,
    target: &str,
) -> (Mode, BTreeSet<String>) {
    let mut now = occupied(keys, mode, selection, origin);
    if !keys.iter().any(|k| k == target) || now.contains(target) {
        return (mode, selection.clone());
    }
    now.insert(target.to_string());
    let next = if keys.iter().all(|k| now.contains(k)) { Mode::All } else { Mode::Custom };
    if mode == Mode::Custom {
        now.extend(selection.iter().filter(|e| !keys.iter().any(|k| matches(e, k))).cloned());
    }
    (next, now)
}

/// The choice after ticking or unticking `key` on the island's own menu.
///
/// It starts from what is ticked now, so unticking one display out of "every
/// display" leaves the others. The last display cannot be unticked: Mochi
/// always has somewhere to be. Every attached display ticked is "every
/// display". Chosen displays that are not attached are kept.
pub fn toggling(
    mode: Mode,
    selection: &BTreeSet<String>,
    keys: &[String],
    key: &str,
) -> (Mode, BTreeSet<String>) {
    let mut ticked: BTreeSet<String> =
        allowed(keys, mode, selection).into_iter().map(|i| keys[i].clone()).collect();
    if ticked.contains(key) {
        if ticked.len() <= 1 {
            return (mode, selection.clone());
        }
        ticked.remove(key);
    } else {
        ticked.insert(key.to_string());
    }
    let next = if keys.iter().all(|k| ticked.contains(k)) { Mode::All } else { Mode::Custom };
    if mode == Mode::Custom {
        ticked.extend(selection.iter().filter(|e| !keys.iter().any(|k| matches(e, k))).cloned());
    }
    (next, ticked)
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

    #[test]
    fn every_tick_changes_the_choice_the_way_swift_does() {
        let (_, keys) = attached();
        let table = rows("toggle");
        assert!(!table.is_empty());
        let mut wrong = Vec::new();
        for r in &table {
            let (m, s) = toggling(mode(r[1]), &set(r[2]), &keys, r[3]);
            let got = format!("{} {}", m.name(), list(s));
            if got != format!("{} {}", r[4], r[5]) {
                wrong.push(format!("{r:?}: got {got}"));
            }
        }
        none_wrong(&wrong, table.len(), "ticks differ");
    }

    #[test]
    fn every_duplicate_changes_the_choice_the_way_swift_does() {
        let (_, keys) = attached();
        let table = rows("duplicate");
        assert!(!table.is_empty());
        let mut wrong = Vec::new();
        for r in &table {
            let origin = if r[3] == "-" { None } else { Some(r[3]) };
            let had = occupied(&keys, mode(r[1]), &set(r[2]), origin);
            let (m, s) = duplicating(mode(r[1]), &set(r[2]), &keys, origin, r[4]);
            let got = format!("{} {} {}", list(had), m.name(), list(s));
            if got != format!("{} {} {}", r[5], r[6], r[7]) {
                wrong.push(format!("{r:?}: got {got}"));
            }
        }
        none_wrong(&wrong, table.len(), "duplicates differ");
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

    // ── The PC's own ─────────────────────────────────────────────────────────

    #[test]
    fn the_hash_is_fnv_1a() {
        // The published test vectors.
        assert_eq!(fnv64(b""), 0xcbf2_9ce4_8422_2325);
        assert_eq!(fnv64(b"a"), 0xaf63_dc4c_8601_ec8c);
        assert_eq!(fnv64(b"foobar"), 0x8594_4171_f739_67e8);
    }

    #[test]
    fn a_windows_monitor_is_its_device_path_whatever_the_case() {
        let path = r"\\?\DISPLAY#DEL40F0#5&2a8c1b3&0&UID4353#{e6f07b5f-ee97-4a90-b076-33f57bf4eaa7}";
        let key = windows_key(path);
        assert!(key.starts_with("w:") && key.len() == 2 + 16, "{key}");
        assert_eq!(key, windows_key(&path.to_uppercase()));
        assert_ne!(key, windows_key(&path.replace("UID4353", "UID4354")), "another connector");
        assert!(!key.contains('#'), "a key with a # in it would read as one twin of several");
    }

    #[test]
    fn a_linux_output_is_its_name_or_its_size() {
        assert_eq!(linux_key(Some("HDMI-1"), 1920.0, 1080.0), "l:HDMI-1");
        assert_eq!(linux_key(Some("  "), 1920.0, 1080.0), "l:1920x1080");
        assert_eq!(linux_key(None, 2560.4, 1440.0), "l:2560x1440");
    }

    #[test]
    fn twins_are_numbered_left_to_right() {
        let frame = |x: f64| Rect { x, y: 0.0, w: 1920.0, h: 1080.0 };
        let bases = ["l:U2720Q", "l:eDP-1", "l:U2720Q"].map(String::from);
        let frames = [frame(3840.0), frame(0.0), frame(1920.0)];
        assert_eq!(twin_keys(&bases, &frames, true), ["l:U2720Q#2", "l:eDP-1#1", "l:U2720Q#1"]);
        // Unique keys are left alone unless asked, and a twin still gets told apart.
        assert_eq!(twin_keys(&bases, &frames, false), ["l:U2720Q#2", "l:eDP-1", "l:U2720Q#1"]);
        // A bare key someone stored before the twin arrived means both, as on the Mac.
        assert!(matches("l:U2720Q", "l:U2720Q#2") && matches("l:U2720Q", "l:U2720Q#1"));
    }

    /// The flip a PC's monitors need before `pointer_is_on`: two 1080p
    /// monitors stacked, y-down, the lower one starting at y = 1080.
    #[test]
    fn a_pcs_top_row_is_on_its_monitor_and_its_bottom_row_is_not() {
        let upper = y_up(Rect { x: 0.0, y: 0.0, w: 1920.0, h: 1080.0 });
        let lower = y_up(Rect { x: 0.0, y: 1080.0, w: 1920.0, h: 1080.0 });
        let at = |x: f64, y: f64| y_up_point(Point { x, y });
        assert!(pointer_is_on(at(500.0, 0.0), &upper), "the very top row");
        assert!(pointer_is_on(at(500.0, 1079.0), &upper));
        assert!(!pointer_is_on(at(500.0, 1080.0), &upper), "the row under it is the next monitor's");
        assert!(pointer_is_on(at(500.0, 1080.0), &lower));
        assert!(!pointer_is_on(at(1920.0, 10.0), &upper), "the right edge is the neighbour's");

        // And `plan` with it: the pointer pressed against the top of the lower
        // monitor sends the island there.
        let shown = [upper, lower].map(|frame| DisplayInfo { id: None, frame, name: String::new() });
        let keys = ["w:a".to_string(), "w:b".to_string()];
        let p = plan(&shown, &keys, Mode::Cursor, &BTreeSet::new(), Some(at(10.0, 1080.0)), Some(0), false);
        assert_eq!(p.live, Some(1));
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
