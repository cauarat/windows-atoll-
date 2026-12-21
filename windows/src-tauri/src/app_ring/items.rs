//! What stands on the ring, in which order, in which slot — `AppRingItems.swift`,
//! run against the compositions the Mac answers (tests/fixtures/app-ring/items.json).
//!
//! The order is the thing muscle memory depends on, so it is the same on
//! every platform: the home app at 12 o'clock, the pinned apps clockwise from
//! it, the Trash, Notchy and the pills' mascots counter-clockwise, and the
//! open apps that are not pinned in between.

use super::catalog as c;
use super::geometry::tier_for;
use std::collections::{HashMap, HashSet};

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Kind {
    App,
    Folder,
    Trash,
    Notchy,
    Clipboard,
    Mascot,
    More,
}

/// Where on the ring it lives. `Start` fills clockwise from 12 o'clock, `End`
/// counter-clockwise from it, `Middle` takes what is left between — so an app
/// opening or quitting moves nothing else.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Group {
    Start,
    Middle,
    End,
}

/// One thing on the app ring.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Item {
    pub id: String,
    pub kind: Kind,
    pub title: String,
    pub path: Option<String>,
    /// The app's identity, for an app: what it is found running by.
    pub app_id: Option<String>,
    pub group: Group,
    pub is_running: bool,
    pub is_frontmost: bool,
    pub is_hidden: bool,
    /// For "+n": how many items it stands for.
    pub count: usize,
}

impl Item {
    fn plain(id: String, kind: Kind, title: String, path: Option<String>, group: Group) -> Item {
        Item { id, kind, title, path, app_id: None, group, is_running: false, is_frontmost: false, is_hidden: false, count: 0 }
    }
}

/// An app the taskbar (the Dock, on the Mac) keeps, running or not.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct PinnedApp {
    /// Its identity when it has one; its path stands in otherwise.
    pub app_id: Option<String>,
    pub path: String,
    pub label: String,
}

#[derive(Clone, PartialEq, Eq, Debug)]
pub struct PinnedFolder {
    pub path: String,
    pub label: String,
}

/// A running app with a window of its own, as the system reports it.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct RunningApp {
    pub app_id: String,
    pub path: Option<String>,
    pub title: String,
    pub is_active: bool,
    pub is_hidden: bool,
}

/// An app the user kept on the ring with "Keep in Ring".
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Pin {
    pub kind: String,
    pub id: String,
    pub path: Option<String>,
    pub title: String,
}

/// A pill's mascot: which pill, and its name in the user's language.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Mascot {
    pub pill_id: String,
    pub title: String,
}

/// The app that is always there, always at 12 o'clock: Finder on the Mac,
/// the file manager here.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Home {
    pub app_id: String,
    pub path: String,
    pub title: String,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Options {
    pub show_dock: bool,
    pub show_other_apps: bool,
    pub show_dock_folders: bool,
    pub show_trash: bool,
    pub show_notchy: bool,
    pub show_clipboard: bool,
    pub show_mascots: bool,
}

impl Default for Options {
    fn default() -> Self {
        Options {
            show_dock: true,
            show_other_apps: true,
            show_dock_folders: true,
            show_trash: true,
            show_notchy: true,
            show_clipboard: true,
            show_mascots: true,
        }
    }
}

pub const TRASH_ID: &str = "trash";
pub const NOTCHY_ID: &str = "notchy";
pub const CLIPBOARD_ID: &str = "clipboard";
pub const MORE_ID: &str = "more";

pub fn folder_id(path: &str) -> String {
    format!("folder:{path}")
}

/// A mascot's id on the ring: its own namespace, so it can be removed from
/// the ring like an app without colliding with one.
pub fn mascot_id(pill_id: &str) -> String {
    format!("mascot:{pill_id}")
}

pub fn pill_of_mascot(id: &str) -> Option<&str> {
    id.strip_prefix("mascot:")
}

/// The ring, slot by slot.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Composition {
    pub tier: usize,
    pub slots: Vec<Option<Item>>,
    /// What "+n" stands for.
    pub overflow: Vec<Item>,
    pub end_count: usize,
}

impl Composition {
    pub fn occupied(&self) -> Vec<bool> {
        self.slots.iter().map(Option::is_some).collect()
    }

    pub fn slot_of(&self, id: &str) -> Option<usize> {
        self.slots.iter().position(|s| s.as_ref().is_some_and(|i| i.id == id))
    }
}

/// What the three fixed items are called, in the user's language.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Titles {
    pub trash: String,
    pub notchy: String,
    pub clipboard: String,
}

/// Clockwise from 12 o'clock: the home app, the pinned apps in their own
/// order (running or not), then the user's pins. Counter-clockwise from 12
/// o'clock: Trash, Notchy, the Clipboard, the pills' mascots in the tab's order, then the
/// pinned folders. Running apps that are not pinned fill the slots in
/// between, in the order they were launched. Past `MAX_SLOTS`, the last free
/// slot becomes "+n".
#[allow(clippy::too_many_arguments)]
pub fn compose(
    home: &Home,
    dock: &[PinnedApp],
    folders: &[PinnedFolder],
    running: &[RunningApp],
    pins: &[Pin],
    hidden: &HashSet<String>,
    options: Options,
    titles: &Titles,
    mascots: &[Mascot],
) -> Composition {
    let mut by_id: HashMap<&str, &RunningApp> = HashMap::new();
    for r in running {
        by_id.entry(r.app_id.as_str()).or_insert(r);
    }
    let mut seen: HashSet<String> = HashSet::new();

    let app = |id: &str, path: Option<&str>, title: &str, group: Group| -> Item {
        let r = by_id.get(id);
        Item {
            id: id.to_string(),
            kind: Kind::App,
            title: title.to_string(),
            path: path.map(str::to_string).or_else(|| r.and_then(|r| r.path.clone())),
            app_id: Some(id.to_string()),
            group,
            is_running: r.is_some(),
            is_frontmost: r.is_some_and(|r| r.is_active),
            is_hidden: r.is_some_and(|r| r.is_hidden),
            count: 0,
        }
    };

    let mut start: Vec<Item> = Vec::new();
    // The home app is the one fixed point: always there, always at 12 o'clock.
    let home_title = by_id.get(home.app_id.as_str()).map(|r| r.title.as_str()).unwrap_or(&home.title);
    start.push(app(&home.app_id, Some(&home.path), home_title, Group::Start));
    seen.insert(home.app_id.clone());
    if options.show_dock {
        for d in dock {
            let id = d.app_id.clone().unwrap_or_else(|| d.path.clone());
            if seen.contains(&id) || hidden.contains(&id) {
                continue;
            }
            start.push(app(&id, Some(&d.path), &d.label, Group::Start));
            seen.insert(id);
        }
    }
    for p in pins.iter().filter(|p| p.kind == "app") {
        if seen.contains(&p.id) || hidden.contains(&p.id) {
            continue;
        }
        start.push(app(&p.id, p.path.as_deref(), &p.title, Group::Start));
        seen.insert(p.id.clone());
    }

    let mut middle: Vec<Item> = Vec::new();
    if options.show_other_apps {
        for r in running {
            if seen.contains(&r.app_id) || hidden.contains(&r.app_id) {
                continue;
            }
            middle.push(app(&r.app_id, r.path.as_deref(), &r.title, Group::Middle));
            seen.insert(r.app_id.clone());
        }
    }

    let mut end: Vec<Item> = Vec::new();
    if options.show_dock_folders {
        for f in folders.iter().filter(|f| !hidden.contains(&folder_id(&f.path))) {
            end.push(Item::plain(folder_id(&f.path), Kind::Folder, f.label.clone(), Some(f.path.clone()), Group::End));
        }
    }
    if options.show_mascots {
        // Reversed: the end group fills towards 12 o'clock, and the first
        // mascot belongs next to Notchy, the rest walking away from it.
        for m in mascots.iter().rev().filter(|m| !hidden.contains(&mascot_id(&m.pill_id))) {
            end.push(Item::plain(mascot_id(&m.pill_id), Kind::Mascot, m.title.clone(), None, Group::End));
        }
    }
    // Next to Notchy, on the mascots' side: one of Notchy's own, and Trash
    // and Notchy keep the slots a flick has learned.
    if options.show_clipboard && !hidden.contains(CLIPBOARD_ID) {
        end.push(Item::plain(CLIPBOARD_ID.to_string(), Kind::Clipboard, titles.clipboard.clone(), None, Group::End));
    }
    if options.show_notchy {
        end.push(Item::plain(NOTCHY_ID.to_string(), Kind::Notchy, titles.notchy.clone(), None, Group::End));
    }
    if options.show_trash {
        end.push(Item::plain(TRASH_ID.to_string(), Kind::Trash, titles.trash.clone(), None, Group::End));
    }

    // Too many: "+n" takes the last free slot and stands for the rest.
    let mut overflow: Vec<Item> = Vec::new();
    if start.len() + middle.len() + end.len() > c::MAX_SLOTS {
        let cap = c::MAX_SLOTS - 1;
        if end.len() > cap {
            end = end.split_off(end.len() - cap);
        }
        let room = cap - end.len();
        if start.len() > room {
            overflow = start.split_off(room);
            overflow.append(&mut middle);
        } else {
            let fit = room - start.len();
            overflow = middle.split_off(fit);
        }
        let mut more = Item::plain(MORE_ID.to_string(), Kind::More, format!("+{}", overflow.len()), None, Group::Middle);
        more.count = overflow.len();
        middle.push(more);
    }

    let total = start.len() + middle.len() + end.len();
    let tier = tier_for(total);
    let end_count = end.len();
    let mut slots: Vec<Option<Item>> = vec![None; tier];
    let start_count = start.len();
    for (k, item) in start.into_iter().enumerate() {
        slots[k] = Some(item);
    }
    for (k, item) in end.into_iter().enumerate() {
        slots[tier - end_count + k] = Some(item);
    }
    let mut m = start_count;
    for item in middle {
        while m < tier && slots[m].is_some() {
            m += 1;
        }
        if m >= tier {
            break;
        }
        slots[m] = Some(item);
        m += 1;
    }
    Composition { tier, slots, overflow, end_count }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    const SCENARIOS: &str = include_str!("../../../../tests/fixtures/app-ring/items.json");

    fn text(v: &Value, key: &str) -> String {
        v[key].as_str().unwrap_or("").to_string()
    }

    fn list<'a>(v: &'a Value, key: &str) -> Vec<&'a Value> {
        v[key].as_array().map(|a| a.iter().collect()).unwrap_or_default()
    }

    fn ids(v: &Value, key: &str) -> Vec<String> {
        list(v, key).iter().map(|x| x.as_str().unwrap_or("").to_string()).collect()
    }

    #[test]
    fn the_macs_compositions() {
        let file: Value = serde_json::from_str(SCENARIOS).expect("items.json parses");
        // The fixtures were written on the Mac: Finder is its home app.
        let home = Home {
            app_id: "com.apple.finder".into(),
            path: "/System/Library/CoreServices/Finder.app".into(),
            title: "Finder".into(),
        };
        let titles = Titles { trash: "Trash".into(), notchy: "Notchy".into(), clipboard: "Clipboard".into() };
        let scenarios = file["scenarios"].as_array().expect("scenarios");
        assert!(scenarios.len() >= 8, "every composition the Mac checks");
        for s in scenarios {
            let name = s["name"].as_str().unwrap_or("?");
            let dock: Vec<PinnedApp> = list(s, "dock")
                .iter()
                .map(|d| PinnedApp { app_id: d["bundleID"].as_str().map(str::to_string), path: text(d, "path"), label: text(d, "label") })
                .collect();
            let folders: Vec<PinnedFolder> =
                list(s, "folders").iter().map(|f| PinnedFolder { path: text(f, "path"), label: text(f, "label") }).collect();
            let mut running: Vec<RunningApp> = list(s, "running")
                .iter()
                .map(|r| RunningApp {
                    app_id: text(r, "bundleID"),
                    path: r["path"].as_str().map(str::to_string),
                    title: text(r, "title"),
                    is_active: r["active"].as_bool().unwrap_or(false),
                    is_hidden: r["hidden"].as_bool().unwrap_or(false),
                })
                .collect();
            // "com.example.app0", "App 0" and so on: a crowd, without listing it.
            for k in 0..s["manyRunning"].as_u64().unwrap_or(0) {
                running.push(RunningApp {
                    app_id: format!("com.example.app{k}"),
                    path: None,
                    title: format!("App {k}"),
                    is_active: false,
                    is_hidden: false,
                });
            }
            let pins: Vec<Pin> = list(s, "pins")
                .iter()
                .map(|p| Pin { kind: "app".into(), id: text(p, "id"), path: None, title: text(p, "title") })
                .collect();
            let hidden: HashSet<String> = ids(s, "hidden").into_iter().collect();
            let mascots: Vec<Mascot> =
                list(s, "mascots").iter().map(|m| Mascot { pill_id: text(m, "pillID"), title: text(m, "title") }).collect();
            let mut options = Options::default();
            if let Some(o) = s["options"].as_object() {
                let flag = |key: &str, default: bool| o.get(key).and_then(Value::as_bool).unwrap_or(default);
                options = Options {
                    show_dock: flag("showDock", true),
                    show_other_apps: flag("showOtherApps", true),
                    show_dock_folders: flag("showDockFolders", true),
                    show_trash: flag("showTrash", true),
                    show_notchy: flag("showNotchy", true),
                    show_clipboard: flag("showClipboard", true),
                    show_mascots: flag("showMascots", true),
                };
            }

            let got = compose(&home, &dock, &folders, &running, &pins, &hidden, options, &titles, &mascots);
            let want = &s["expect"];
            assert_eq!(got.tier as u64, want["tier"].as_u64().unwrap(), "{name}: the tier");
            assert_eq!(got.end_count as u64, want["endCount"].as_u64().unwrap(), "{name}: the end group");
            let slots: Vec<String> =
                got.slots.iter().map(|x| x.as_ref().map(|i| i.id.clone()).unwrap_or_else(|| "-".into())).collect();
            assert_eq!(slots, ids(want, "slots"), "{name}: slot by slot");
            let overflow: Vec<String> = got.overflow.iter().map(|i| i.id.clone()).collect();
            assert_eq!(overflow, ids(want, "overflow"), "{name}: behind \"+n\"");
            let which = |pick: fn(&Item) -> bool| -> Vec<String> {
                got.slots.iter().flatten().filter(|i| pick(i)).map(|i| i.id.clone()).collect()
            };
            assert_eq!(which(|i| i.is_running), ids(want, "running"), "{name}: who is running");
            assert_eq!(which(|i| i.is_frontmost), ids(want, "frontmost"), "{name}: who is in front");
            assert_eq!(which(|i| i.is_hidden), ids(want, "hiddenApps"), "{name}: who is hidden");
            let titles_got: Vec<String> = got.slots.iter().flatten().map(|i| i.title.clone()).collect();
            assert_eq!(titles_got, ids(want, "titles"), "{name}: what each is called");
            let more = got.slots.iter().flatten().find(|i| i.kind == Kind::More).map(|i| i.count as u64);
            assert_eq!(more, want["more"].as_u64(), "{name}: how many \"+n\" stands for");
        }
    }
}
