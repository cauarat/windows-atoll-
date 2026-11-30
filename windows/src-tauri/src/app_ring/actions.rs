//! What the Notchy slot offers — `RadialAction.swift`, held to it over
//! tests/fixtures/app-ring/actions.tsv.
//!
//! The table alone: names every platform knows an action by, English titles
//! (the catalogue key, translated where drawn), the Mac's SF Symbol names
//! (which the page draws) and the defaults. Running one is the island's.

use super::catalog as c;

/// name, title, symbol — in the order Settings lists them.
pub const ACTIONS: [(&str, &str, &str); 9] = [
    ("openIsland", "Open Notchy", "capsule.fill"),
    ("clipboard", "Clipboard", "doc.on.clipboard"),
    ("timer", "Focus timer", "timer"),
    ("playPause", "Play / Pause", "playpause.fill"),
    ("nextTrack", "Next", "forward.fill"),
    ("previousTrack", "Previous", "backward.fill"),
    ("muteSounds", "Sounds", "speaker.wave.2"),
    ("settings", "Settings", "gearshape"),
    ("agents", "AI Agents", "sparkles"),
];

/// What the slot holds on a first run: the six the old wheel shipped with.
pub const DEFAULTS: [&str; 6] = ["openIsland", "clipboard", "playPause", "nextTrack", "timer", "settings"];

pub fn title(name: &str) -> Option<&'static str> {
    ACTIONS.iter().find(|a| a.0 == name).map(|a| a.1)
}

pub fn icon(name: &str) -> Option<&'static str> {
    ACTIONS.iter().find(|a| a.0 == name).map(|a| a.2)
}

/// The player's three need the Now Playing pill to be switched on.
pub fn needs_music(name: &str) -> bool {
    matches!(name, "playPause" | "nextTrack" | "previousTrack")
}

/// The stored list, cleaned: unknown names dropped (an action removed in a
/// later version must not leave a slot that cannot open), duplicates dropped,
/// at most `NOTCHY_ACTIONS_MAX`, and the defaults when nothing usable is left.
pub fn sanitized(stored: &[String]) -> Vec<&'static str> {
    let mut out: Vec<&'static str> = Vec::new();
    for raw in stored {
        let Some(known) = ACTIONS.iter().find(|a| a.0 == raw).map(|a| a.0) else { continue };
        if out.contains(&known) {
            continue;
        }
        out.push(known);
        if out.len() == c::NOTCHY_ACTIONS_MAX {
            break;
        }
    }
    if out.is_empty() {
        DEFAULTS.to_vec()
    } else {
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TABLE: &str = include_str!("../../../../tests/fixtures/app-ring/actions.tsv");

    #[test]
    fn the_swift_table_agrees() {
        let mut mine: Vec<String> = ACTIONS.iter().map(|a| format!("action\t{}\t{}\t{}", a.0, a.1, a.2)).collect();
        mine.push(format!("defaults\t{}", DEFAULTS.join(",")));
        let theirs: Vec<&str> = TABLE.lines().filter(|l| !l.is_empty()).collect();
        for row in theirs.iter().filter(|r| r.starts_with("sanitized\t")) {
            let stored = row.split('\t').nth(1).unwrap();
            let list: Vec<String> = match stored {
                "nil" | "-" => Vec::new(),
                some => some.split(',').map(str::to_string).collect(),
            };
            mine.push(format!("sanitized\t{stored}\t{}", sanitized(&list).join(",")));
        }
        assert_eq!(mine, theirs);
    }
}
