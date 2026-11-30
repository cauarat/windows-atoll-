//! Apps' own badges under Linux — what the Mac reads off the Dock.
//!
//! An app that has something waiting says so on the session bus, the way
//! docks and taskbars that show counts hear it: the Unity launcher API, a
//! `com.canonical.Unity.LauncherEntry.Update` signal naming its launcher
//! entry (`application://firefox.desktop`) with a `count` and whether it is
//! `count-visible`. Nothing can be asked for: an app says it when it
//! changes, so a count set before Notchy listened shows the next time it
//! changes. Apps that never say (most) have no badge. Works under X and
//! Wayland alike, since it is the bus and not the display.
//!
//! One thread, asleep on the bus between signals.

use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use std::time::Duration;

use dbus::arg::{prop_cast, PropMap};
use dbus::blocking::Connection;
use dbus::message::MatchRule;

use crate::log;

const ENTRY: &str = "com.canonical.Unity.LauncherEntry";

/// Each launcher entry's count, by entry id (`firefox.desktop`), while visible.
static COUNTS: Mutex<Option<HashMap<String, String>>> = Mutex::new(None);

/// Starts listening, once.
pub fn watch() {
    static STARTED: AtomicBool = AtomicBool::new(false);
    if STARTED.swap(true, Ordering::Relaxed) {
        return;
    }
    let spawned = std::thread::Builder::new().name("app-ring-badges".into()).spawn(run);
    if let Err(err) = spawned {
        log::line(format!("app ring: no thread for apps' badges — {err}"));
    }
}

fn run() {
    let conn = match Connection::new_session() {
        Ok(conn) => conn,
        Err(err) => {
            log::line(format!("app ring: no session bus for apps' badges — {err}"));
            return;
        }
    };
    let heard = conn.add_match(
        MatchRule::new_signal(ENTRY, "Update"),
        |(uri, props): (String, PropMap), _: &Connection, _: &dbus::Message| {
            record(&uri, &props);
            true
        },
    );
    if let Err(err) = heard {
        log::line(format!("app ring: apps' badges cannot be heard — {err}"));
        return;
    }
    loop {
        let _ = conn.process(Duration::from_secs(3600));
    }
}

/// The entry a signal names: `application://firefox.desktop` → `firefox.desktop`.
pub fn entry_of(uri: &str) -> &str {
    uri.strip_prefix("application://").unwrap_or(uri)
}

fn record(uri: &str, props: &PropMap) {
    let entry = entry_of(uri).to_string();
    let count = prop_cast::<i64>(props, "count").copied();
    let visible = prop_cast::<bool>(props, "count-visible").copied();
    let Ok(mut guard) = COUNTS.lock() else { return };
    let counts = guard.get_or_insert_with(HashMap::new);
    // A signal may carry only what changed: what it leaves out stays as it was.
    let was = counts.get(&entry).cloned();
    let shown = match (visible, count) {
        (Some(false), _) => None,
        (_, Some(n)) if n > 0 => Some(n.to_string()),
        (_, Some(_)) => None,
        (Some(true), None) => was,
        (None, None) => was,
    };
    match shown {
        Some(text) => {
            counts.insert(entry, text);
        }
        None => {
            counts.remove(&entry);
        }
    }
}

/// What each entry shows now, by entry id.
pub fn counts() -> HashMap<String, String> {
    COUNTS.lock().ok().and_then(|g| g.clone()).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_entry_is_named_by_its_launcher_file() {
        assert_eq!(entry_of("application://org.telegram.desktop.desktop"), "org.telegram.desktop.desktop");
        assert_eq!(entry_of("firefox.desktop"), "firefox.desktop");
    }
}
