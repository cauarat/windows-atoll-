// What this version brought that is worth showing — for the tray's "See what's
// new" and Settings' button beside the version number.
//
// Read from shared/whats-new.json, the file the Mac reads too, compiled in: it
// works with no network, and only the entry of the version that is running is
// ever looked at. The rules are WhatsNewRules.swift and core/whatsNewRules.ts;
// the page keeps what has been answered and draws the card (views/news.ts).

use std::collections::HashMap;

use tauri::{AppHandle, Emitter};

const TABLE: &str = include_str!("../../../shared/whats-new.json");

/// The stories this app knows how to tell — `STORIES` in core/whatsNewRules.ts.
const KNOWN: [&str; 12] = [
    "jarvis-notice", "jarvis-day", "client-stage", "ring-phrases", "jarvis-panel", "voice-text", "files",
    "loose-mascots", "emoji", "write", "buttons", "drag",
];

/// What Jarvis brought. Nobody is told of him on a computer without him:
/// neither the card, nor the walkthrough, nor the way in where he is all there
/// is to tell. The same four are marked `jarvis` in core/fullTour.ts.
const ABOUT_JARVIS: [&str; 4] = ["jarvis-notice", "jarvis-day", "client-stage", "jarvis-panel"];

/// The version whose news is shown. `NOTCHY_NEWS_VERSION` pretends to be
/// another, as on the Mac: the way to look at one with nothing to show.
fn version() -> String {
    std::env::var("NOTCHY_NEWS_VERSION").unwrap_or_else(|_| env!("CARGO_PKG_VERSION").to_string())
}

/// What this copy has to show. Empty hides every way in.
pub fn stories() -> Vec<String> {
    told_here(stories_of(&version(), TABLE), crate::jarvis::allowed())
}

fn told_here(mut stories: Vec<String>, jarvis: bool) -> Vec<String> {
    stories.retain(|s| jarvis || !ABOUT_JARVIS.contains(&s.as_str()));
    stories
}

fn stories_of(version: &str, table: &str) -> Vec<String> {
    let table: HashMap<String, Vec<String>> = serde_json::from_str(table).unwrap_or_default();
    table
        .get(version)
        .map(|named| named.iter().filter(|s| KNOWN.contains(&s.as_str())).cloned().collect())
        .unwrap_or_default()
}

/// Asked for, from the tray or Settings: the island brings the card up again,
/// whatever was answered before. While the welcome is up the island is waiting
/// on it, so the welcome is what comes back — as with "Open Notchy".
pub fn show(app: &AppHandle) {
    if crate::welcome_up(app) {
        crate::open_island(app);
        return;
    }
    let _ = app.emit_to(crate::island::WINDOW_LABEL, "tray", "news".to_string());
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tells_the_same_stories_as_the_other_two() {
        let fixture: serde_json::Value =
            serde_json::from_str(include_str!("../../../tests/fixtures/whats-new.json")).unwrap();
        let table = fixture["table"].to_string();
        for case in fixture["cases"].as_array().unwrap() {
            let expected: Vec<String> = serde_json::from_value(case["stories"].clone()).unwrap();
            assert_eq!(stories_of(case["version"].as_str().unwrap(), &table), expected, "{}", case["name"]);
        }
    }

    #[test]
    fn without_jarvis_nothing_of_his_is_told() {
        let all: Vec<String> = KNOWN.map(String::from).to_vec();
        assert_eq!(told_here(all.clone(), true), all);
        let rest = told_here(all, false);
        assert_eq!(rest, ["ring-phrases", "voice-text", "files", "loose-mascots", "emoji", "write", "buttons", "drag"]);
        assert!(told_here(vec!["jarvis-panel".into()], false).is_empty(), "and then there is no way in either");
    }

    #[test]
    fn every_story_shipped_is_one_it_can_tell() {
        let table: HashMap<String, Vec<String>> = serde_json::from_str(TABLE).unwrap();
        for (version, named) in table {
            assert_eq!(stories_of(&version, TABLE), named);
        }
    }
}
