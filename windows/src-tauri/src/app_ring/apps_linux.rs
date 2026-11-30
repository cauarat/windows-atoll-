//! The apps on the ring, on Linux: the desktop's favourites, what is running
//! with a window, each one's icon, and bringing one forward — `AppRingData`
//! and `AppRingActivation`, with the desktop's launcher entries where the Mac
//! has the Dock.
//!
//! An app is known by its launcher entry — `firefox.desktop` — which is what
//! the desktop pins, what names it and what holds its icon. A window is
//! matched to an entry by the class it declares, the way the desktop's own
//! dock does it; one that matches nothing stands for itself, by that class.
//!
//! The favourites are GNOME's (`org.gnome.shell favorite-apps`), asked
//! through `gsettings` so that a desktop without the key answers nothing
//! rather than ending the process, as reading a missing schema does. Windows
//! are X's own lists (`_NET_CLIENT_LIST`), so under Wayland there are none
//! and the ring holds the favourites alone.
//!
//! Nothing here touches GTK, which belongs to the main thread: files, a
//! command or two, and the X connection the input shares (input_linux.rs).

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::Mutex;
use std::time::Instant;

use x11rb::connection::Connection;
use x11rb::protocol::xproto::{AtomEnum, ClientMessageEvent, ConnectionExt, EventMask, Window};

use super::input::{x, X};
use super::items::{Home, PinnedApp, RunningApp};
use super::windows::{self as ring_windows, Window as RingWindow};
use crate::{i18n, log, platform};

/// The name an app is known by: its launcher entry's, as it is.
pub fn app_id(path: &str) -> String {
    path.to_string()
}

pub fn init_thread() {}

// MARK: Launcher entries

/// One `.desktop` file, as far as the ring reads it.
#[derive(Clone, Debug)]
struct Entry {
    /// `firefox.desktop`.
    id: String,
    file: String,
    name: String,
    icon: Option<String>,
    /// `StartupWMClass`: what its windows call themselves, when it says.
    class: Option<String>,
    /// The program its `Exec` line starts, when that names the app.
    program: Option<String>,
}

/// The folders launcher entries and icons live under, most particular first.
fn data_dirs() -> Vec<PathBuf> {
    let home = platform::home_dir();
    let mut dirs = vec![std::env::var_os("XDG_DATA_HOME").map(PathBuf::from).unwrap_or_else(|| home.join(".local/share"))];
    let shared = std::env::var("XDG_DATA_DIRS").unwrap_or_else(|_| "/usr/local/share:/usr/share".to_string());
    dirs.extend(shared.split(':').filter(|d| !d.is_empty()).map(PathBuf::from));
    // Where Flatpak and Snap put theirs, when the session did not say.
    for extra in ["/var/lib/flatpak/exports/share", "/var/lib/snapd/desktop"] {
        dirs.push(PathBuf::from(extra));
    }
    dirs.push(home.join(".local/share/flatpak/exports/share"));
    let mut seen = Vec::new();
    dirs.retain(|d| {
        let fresh = !seen.contains(d);
        seen.push(d.clone());
        fresh
    });
    dirs
}

/// The value of `key` in a launcher entry's own section, in `lang` when the
/// entry is translated into it.
fn field(text: &str, key: &str, lang: Option<&[String]>) -> Option<String> {
    let mut in_entry = false;
    let mut plain: Option<String> = None;
    let mut best: Option<(usize, String)> = None;
    for line in text.lines() {
        let line = line.trim();
        if line.starts_with('[') {
            in_entry = line == "[Desktop Entry]";
            continue;
        }
        if !in_entry {
            continue;
        }
        let Some((name, value)) = line.split_once('=') else { continue };
        let (name, value) = (name.trim(), value.trim());
        if name == key {
            plain = Some(value.to_string());
        } else if let (Some(wanted), Some(tag)) = (lang, name.strip_prefix(key).and_then(|r| r.strip_prefix('[')).and_then(|r| r.strip_suffix(']'))) {
            if let Some(rank) = wanted.iter().position(|w| w == tag) {
                if best.as_ref().is_none_or(|(known, _)| rank < *known) {
                    best = Some((rank, value.to_string()));
                }
            }
        }
    }
    best.map(|(_, value)| value).or(plain).filter(|v| !v.is_empty())
}

/// How a launcher entry would be tagged for the app's language: `pt_BR`, then `pt`.
fn language_tags() -> Vec<String> {
    let lang = i18n::current();
    let mut tags = vec![lang.replace('-', "_")];
    if let Some((short, _)) = lang.split_once('-') {
        tags.push(short.to_string());
    }
    tags
}

fn read_entry(file: &Path, tags: &[String]) -> Option<Entry> {
    let text = std::fs::read_to_string(file).ok()?;
    if field(&text, "Type", None).is_some_and(|t| t != "Application") {
        return None;
    }
    Some(Entry {
        id: file.file_name()?.to_string_lossy().to_string(),
        file: file.to_string_lossy().to_string(),
        name: field(&text, "Name", Some(tags))?,
        icon: field(&text, "Icon", None),
        class: field(&text, "StartupWMClass", None),
        program: field(&text, "Exec", None).and_then(|exec| program_of(&exec)),
    })
}

/// Programs that start many apps: their name says nothing of which.
const LAUNCHERS: [&str; 12] =
    ["sh", "bash", "env", "flatpak", "snap", "python", "python3", "java", "wine", "electron", "gtk-launch", "xdg-open"];

/// The program an `Exec` line starts, in small letters: the first word that
/// is not `env` or a variable set for it, without its folders.
fn program_of(exec: &str) -> Option<String> {
    let exec = exec.trim();
    let first = match exec.strip_prefix('"') {
        Some(rest) => rest.split('"').next()?,
        None => exec.split_whitespace().find(|word| *word != "env" && !word.contains('='))?,
    };
    let name = first.rsplit('/').next()?.to_lowercase();
    (!name.is_empty() && !LAUNCHERS.contains(&name.as_str())).then_some(name)
}

/// Every launcher entry installed, the more particular folder winning. Read
/// again once a minute at most: an app installed while Notchy runs shows up,
/// and the ring does not read a few hundred files each time it opens.
fn entries() -> Vec<Entry> {
    static KNOWN: Mutex<Option<(Instant, Vec<Entry>)>> = Mutex::new(None);
    if let Ok(guard) = KNOWN.lock() {
        if let Some((at, list)) = guard.as_ref() {
            if at.elapsed().as_secs() < 60 {
                return list.clone();
            }
        }
    }
    let tags = language_tags();
    let mut list: Vec<Entry> = Vec::new();
    for dir in data_dirs() {
        let Ok(files) = std::fs::read_dir(dir.join("applications")) else { continue };
        for file in files.flatten().map(|f| f.path()) {
            if file.extension().is_none_or(|x| x != "desktop") {
                continue;
            }
            let Some(entry) = read_entry(&file, &tags) else { continue };
            if !list.iter().any(|known| known.id == entry.id) {
                list.push(entry);
            }
        }
    }
    if let Ok(mut guard) = KNOWN.lock() {
        *guard = Some((Instant::now(), list.clone()));
    }
    list
}

/// What a command prints, when it runs and says something.
fn said(program: &str, args: &[&str]) -> Option<String> {
    let out = Command::new(program).args(args).output().ok()?;
    if !out.status.success() {
        return None;
    }
    let text = String::from_utf8_lossy(&out.stdout).trim().to_string();
    (!text.is_empty()).then_some(text)
}

/// The words between single quotes in what `gsettings` prints for a list.
fn quoted(list: &str) -> Vec<String> {
    list.split('\'').skip(1).step_by(2).map(str::to_string).collect()
}

/// What the desktop keeps pinned, in its order.
pub fn pinned() -> Vec<PinnedApp> {
    // Each desktop keeps its pins its own way: GNOME's dash in its settings,
    // Plasma's task manager in the panel's own file.
    let plasma = std::env::var("XDG_CURRENT_DESKTOP").map(|d| d.to_uppercase().contains("KDE")).unwrap_or(false);
    let ids = if plasma {
        let config = std::env::var_os("XDG_CONFIG_HOME")
            .map(PathBuf::from)
            .filter(|dir| dir.is_absolute())
            .unwrap_or_else(|| platform::home_dir().join(".config"));
        std::fs::read_to_string(config.join("plasma-org.kde.plasma.desktop-appletsrc")).map(|text| plasma_launchers(&text)).unwrap_or_default()
    } else {
        said("gsettings", &["get", "org.gnome.shell", "favorite-apps"]).map(|list| quoted(&list)).unwrap_or_default()
    };
    let known = entries();
    ids.into_iter()
        .filter_map(|id| known.iter().find(|e| e.id == id))
        .map(|e| PinnedApp { app_id: Some(e.id.clone()), path: e.file.clone(), label: e.name.clone() })
        .collect()
}

/// The launchers Plasma's task manager keeps pinned, as its panel's settings
/// file lists them (`launchers=applications:firefox.desktop,…`): the entries'
/// ids, in its order. A role — `preferred://browser` — names no app and is
/// left out, and a panel that was never changed lists nothing.
fn plasma_launchers(text: &str) -> Vec<String> {
    let mut ids: Vec<String> = Vec::new();
    for line in text.lines() {
        let Some(list) = line.trim().strip_prefix("launchers=") else { continue };
        for item in list.split(',') {
            let item = item.trim().split('?').next().unwrap_or_default();
            let id = match item.strip_prefix("applications:") {
                Some(id) => id,
                None if item.starts_with("file://") && item.ends_with(".desktop") => item.rsplit('/').next().unwrap_or_default(),
                None => continue,
            };
            if !id.is_empty() && !ids.iter().any(|known| known == id) {
                ids.push(id.to_string());
            }
        }
    }
    ids
}

/// The app that is always on the ring, at 12 o'clock: the file manager the
/// desktop opens folders with.
pub fn home(lang: &str) -> Home {
    let known = said("xdg-mime", &["query", "default", "inode/directory"])
        .and_then(|id| entries().into_iter().find(|e| e.id == id));
    match known {
        Some(entry) => Home { app_id: entry.id, path: entry.file, title: entry.name },
        None => Home { app_id: "files".to_string(), path: String::new(), title: i18n::t(lang, "Files") },
    }
}

pub fn home_id() -> String {
    home("en").app_id
}

/// The bin, in the file manager.
pub fn open_bin() {
    platform::open_url("trash:///");
}

// MARK: Windows

/// An atom by name, kept once asked.
fn atom(x: &X, name: &str) -> u32 {
    static ATOMS: Mutex<Option<HashMap<String, u32>>> = Mutex::new(None);
    if let Ok(guard) = ATOMS.lock() {
        if let Some(known) = guard.as_ref().and_then(|a| a.get(name)) {
            return *known;
        }
    }
    let found = x.conn.intern_atom(false, name.as_bytes()).ok().and_then(|c| c.reply().ok()).map(|r| r.atom).unwrap_or(0);
    if found != 0 {
        if let Ok(mut guard) = ATOMS.lock() {
            guard.get_or_insert_with(HashMap::new).insert(name.to_string(), found);
        }
    }
    found
}

/// A window property as 32-bit values (window ids, atoms, a pid).
fn numbers(x: &X, window: Window, property: &str) -> Vec<u32> {
    let reply = x.conn.get_property(false, window, atom(x, property), AtomEnum::ANY, 0, 4096).ok().and_then(|c| c.reply().ok());
    reply.and_then(|r| r.value32().map(|v| v.collect())).unwrap_or_default()
}

/// A window property as bytes (a class, a title).
fn bytes(x: &X, window: Window, property: u32) -> Vec<u8> {
    let reply = x.conn.get_property(false, window, property, AtomEnum::ANY, 0, 1024).ok().and_then(|c| c.reply().ok());
    reply.map(|r| r.value).unwrap_or_default()
}

/// The two names a window declares for itself: its instance and its class.
fn class_of(x: &X, window: Window) -> (String, String) {
    let raw = bytes(x, window, AtomEnum::WM_CLASS.into());
    let mut parts = raw.split(|b| *b == 0).map(|p| String::from_utf8_lossy(p).to_string());
    (parts.next().unwrap_or_default(), parts.next().unwrap_or_default())
}

/// Whether a window stands for an app: an ordinary one the taskbar would list.
fn is_app_window(x: &X, window: Window) -> bool {
    let kinds = numbers(x, window, "_NET_WM_WINDOW_TYPE");
    if !kinds.is_empty() && !kinds.contains(&atom(x, "_NET_WM_WINDOW_TYPE_NORMAL")) {
        return false;
    }
    !numbers(x, window, "_NET_WM_STATE").contains(&atom(x, "_NET_WM_STATE_SKIP_TASKBAR"))
}

/// The launcher entry a window belongs to, by what the window calls itself:
/// the class an entry declares, else an entry named like it.
fn entry_for<'a>(known: &'a [Entry], instance: &str, class: &str) -> Option<&'a Entry> {
    let (instance, class) = (instance.to_lowercase(), class.to_lowercase());
    let is = |name: &str| !name.is_empty() && (name == instance || name == class);
    known
        .iter()
        .find(|e| e.class.as_deref().is_some_and(|c| is(&c.to_lowercase())))
        .or_else(|| known.iter().find(|e| is(&e.id.trim_end_matches(".desktop").to_lowercase())))
        .or_else(|| {
            // `org.gnome.Nautilus.desktop` for a window that says `nautilus`.
            known.iter().find(|e| e.id.trim_end_matches(".desktop").rsplit('.').next().is_some_and(|last| is(&last.to_lowercase())))
        })
        // `debian-xterm.desktop`, which says nothing of its windows but
        // starts `xterm`.
        .or_else(|| known.iter().find(|e| e.program.as_deref().is_some_and(is)))
}

/// The windows each app had when it was last listed, front to back.
static WINDOWS: Mutex<Option<HashMap<String, Vec<Window>>>> = Mutex::new(None);

/// The same windows as the ring counts and fans them out: those of the
/// current desktop — the Mac counts the current Space's — with their titles,
/// the ones on screen front to back, then the minimised ones.
static LISTED: Mutex<Option<HashMap<String, Vec<RingWindow>>>> = Mutex::new(None);

/// A window's own title: the UTF-8 one EWMH asks for, else the old one.
fn title_of(x: &X, window: Window) -> String {
    let utf8 = bytes(x, window, atom(x, "_NET_WM_NAME"));
    let raw = if utf8.is_empty() { bytes(x, window, AtomEnum::WM_NAME.into()) } else { utf8 };
    String::from_utf8_lossy(&raw).trim_end_matches('\0').to_string()
}

/// Whether a window is on the desktop in front: its own, or every desktop.
fn on_current_desktop(x: &X, window: Window, current: Option<u32>) -> bool {
    match (numbers(x, window, "_NET_WM_DESKTOP").first().copied(), current) {
        (Some(d), Some(c)) => d == c || d == 0xFFFF_FFFF,
        _ => true,
    }
}

/// A window that stands for an app, with the app it stands for.
struct Seen {
    window: Window,
    id: String,
    path: Option<String>,
    title: String,
}

/// Every app window, front to back.
fn app_windows(x: &X) -> Vec<Seen> {
    let known = entries();
    let own = std::process::id();
    let mut stacked = numbers(x, x.root, "_NET_CLIENT_LIST_STACKING");
    stacked.reverse();
    stacked
        .into_iter()
        .filter(|w| numbers(x, *w, "_NET_WM_PID").first() != Some(&own) && is_app_window(x, *w))
        .filter_map(|window| {
            let (instance, class) = class_of(x, window);
            if instance.is_empty() && class.is_empty() {
                return None;
            }
            Some(match entry_for(&known, &instance, &class) {
                Some(e) => Seen { window, id: e.id.clone(), path: Some(e.file.clone()), title: e.name.clone() },
                None => {
                    let name = if class.is_empty() { instance } else { class };
                    Seen { window, id: format!("x11:{}", name.to_lowercase()), path: None, title: name }
                }
            })
        })
        .collect()
}

/// The apps that are running with a window, in the order they were opened.
pub fn running() -> Vec<RunningApp> {
    let Some(x) = x() else { return Vec::new() };
    let windows = app_windows(x);
    let front = numbers(x, x.root, "_NET_ACTIVE_WINDOW").first().copied().unwrap_or(0);
    // The order windows were first shown in, which is the order apps came up.
    let opened = numbers(x, x.root, "_NET_CLIENT_LIST");
    let mut by_app: HashMap<String, Vec<Window>> = HashMap::new();
    let mut listed: HashMap<String, (Vec<RingWindow>, Vec<RingWindow>)> = HashMap::new();
    let current = numbers(x, x.root, "_NET_CURRENT_DESKTOP").first().copied();
    let hidden = atom(x, "_NET_WM_STATE_HIDDEN");
    let mut apps: Vec<(usize, RunningApp)> = Vec::new();
    for seen in &windows {
        by_app.entry(seen.id.clone()).or_default().push(seen.window);
        if on_current_desktop(x, seen.window, current) {
            let minimized = numbers(x, seen.window, "_NET_WM_STATE").contains(&hidden);
            let ring = RingWindow {
                id: format!("w{}", seen.window),
                title: title_of(x, seen.window),
                minimized,
                handle: seen.window as u64,
            };
            let (shown, folded) = listed.entry(seen.id.clone()).or_default();
            if minimized { folded.push(ring) } else { shown.push(ring) }
        }
        let active = seen.window == front;
        let at = opened.iter().position(|w| *w == seen.window).unwrap_or(usize::MAX);
        if let Some((first, app)) = apps.iter_mut().find(|(_, a)| a.app_id == seen.id) {
            app.is_active |= active;
            *first = (*first).min(at);
            continue;
        }
        apps.push((at, RunningApp { app_id: seen.id.clone(), path: seen.path.clone(), title: seen.title.clone(), is_active: active, is_hidden: false }));
    }
    if let Ok(mut guard) = WINDOWS.lock() {
        *guard = Some(by_app);
    }
    if let Ok(mut guard) = LISTED.lock() {
        *guard = Some(listed.into_iter().map(|(id, (mut shown, folded))| {
            shown.extend(folded);
            (id, shown)
        }).collect());
    }
    apps.sort_by_key(|(at, _)| *at);
    apps.into_iter().map(|(_, app)| app).collect()
}

/// Each app's own badge — the count its launcher entry publishes — by
/// entry id, which is what an app on the ring is known by here. Starts
/// listening the first time it is asked.
pub fn notifications() -> HashMap<String, String> {
    super::badges::watch();
    super::badges::counts()
}

/// Starts listening for apps' badges ahead of the first ring.
pub fn watch_notifications() {
    super::badges::watch();
}

/// Each running app's windows, by app id, as `running` last listed them.
/// Empty under Wayland, which shows nobody else's windows.
pub fn windows() -> HashMap<String, Vec<RingWindow>> {
    LISTED.lock().ok().and_then(|g| g.clone()).unwrap_or_default()
}

/// Brings one window forward, as a taskbar would: back from minimised too.
pub fn raise_window(handle: u64) {
    if let Some(x) = x() {
        bring_forward(x, handle as Window);
    }
}

/// A picture of a window, twice the size of its tile, as an image address.
///
/// Only while a compositing manager runs: then every window keeps all of
/// itself off screen, covered or not, and X hands it over whole. Without
/// one, the covered parts of a window are whatever covers them, and a
/// minimised window is nowhere at all — each is left to its card.
pub fn picture(handle: u64) -> Option<String> {
    use x11rb::protocol::xproto::{ImageFormat, MapState};
    let x = x()?;
    let screen = x.conn.setup().roots.iter().position(|r| r.root == x.root)?;
    let manager = atom(x, &format!("_NET_WM_CM_S{screen}"));
    let owner = x.conn.get_selection_owner(manager).ok()?.reply().ok()?.owner;
    if owner == x11rb::NONE {
        return None;
    }
    let window = handle as Window;
    let attributes = x.conn.get_window_attributes(window).ok()?.reply().ok()?;
    if attributes.map_state != MapState::VIEWABLE {
        return None;
    }
    let geometry = x.conn.get_geometry(window).ok()?.reply().ok()?;
    let (w, h) = (u32::from(geometry.width), u32::from(geometry.height));
    if w == 0 || h == 0 || geometry.depth < 24 {
        return None;
    }
    let got = x.conn.get_image(ImageFormat::Z_PIXMAP, window, 0, 0, geometry.width, geometry.height, !0).ok()?.reply().ok()?;
    if got.data.len() < (w * h * 4) as usize {
        return None;
    }
    // 24 and 32 bits deep, as every TrueColor visual a desktop uses: blue,
    // green, red, padding, a pixel to four bytes.
    let mut rgba = Vec::with_capacity((w * h * 4) as usize);
    for p in got.data.chunks_exact(4).take((w * h) as usize) {
        rgba.extend_from_slice(&[p[2], p[1], p[0], 255]);
    }
    if rgba.chunks(4).all(|p| p[0] < 6 && p[1] < 6 && p[2] < 6) {
        return None;
    }
    let full = image::RgbaImage::from_raw(w, h, rgba)?;
    let (bw, bh) = (ring_windows::CARD_WIDTH * 2.0, ring_windows::CARD_HEIGHT * 2.0);
    let scale = (bw / f64::from(w)).min(bh / f64::from(h)).min(1.0);
    let small = image::imageops::resize(
        &full,
        ((f64::from(w) * scale).round() as u32).max(1),
        ((f64::from(h) * scale).round() as u32).max(1),
        image::imageops::FilterType::Triangle,
    );
    let mut png = Vec::new();
    small.write_to(&mut std::io::Cursor::new(&mut png), image::ImageFormat::Png).ok()?;
    Some(format!("data:image/png;base64,{}", crate::claude::base64_for(&png)))
}

fn windows_of(id: &str) -> Vec<Window> {
    WINDOWS.lock().ok().and_then(|g| g.as_ref().and_then(|w| w.get(id).cloned())).unwrap_or_default()
}

/// Asks the window manager for something about a window, the way a taskbar
/// does: a message to the root, which only the manager acts on.
fn ask(x: &X, window: Window, what: &str, data: [u32; 5]) {
    let event = ClientMessageEvent::new(32, window, atom(x, what), data);
    let _ = x.conn.send_event(false, x.root, EventMask::SUBSTRUCTURE_REDIRECT | EventMask::SUBSTRUCTURE_NOTIFY, event);
    let _ = x.conn.flush();
}

/// Brings a window forward. 2: asked for by the user, through something
/// like a taskbar, which is what lets it past focus-stealing prevention.
fn bring_forward(x: &X, window: Window) {
    ask(x, window, "_NET_ACTIVE_WINDOW", [2, x11rb::CURRENT_TIME, 0, 0, 0]);
}

/// Brings an app forward by its front window, or starts it when it has none.
pub fn activate(id: &str, path: Option<&str>) {
    if let (Some(x), Some(window)) = (x(), windows_of(id).first().copied()) {
        bring_forward(x, window);
        return;
    }
    match path.filter(|p| !p.is_empty()) {
        Some(file) => launch(id, file),
        // The file manager nobody could name: the home folder, however the
        // desktop opens folders.
        None if id == "files" => platform::open_url(&platform::home_dir().to_string_lossy()),
        None => log::line(format!("app ring: nothing to open for {id}")),
    }
}

/// Starts an app from its launcher entry, as the desktop's own launcher does.
fn launch(id: &str, file: &str) {
    let started = Command::new("gio").args(["launch", file]).spawn().is_ok();
    if !started {
        let _ = Command::new("gtk-launch").arg(id.trim_end_matches(".desktop")).spawn();
    }
}

/// Puts an app's windows away. 3 is the iconic state.
pub fn minimize(id: &str) {
    let Some(x) = x() else { return };
    for window in windows_of(id) {
        ask(x, window, "WM_CHANGE_STATE", [3, 0, 0, 0, 0]);
    }
}

/// Asks an app to close, a window at a time, the way its own X does.
pub fn quit(id: &str) {
    let Some(x) = x() else { return };
    for window in windows_of(id) {
        ask(x, window, "_NET_CLOSE_WINDOW", [x11rb::CURRENT_TIME, 2, 0, 0, 0]);
    }
}

/// The folder a launcher entry is in.
pub fn reveal(path: &str) {
    if let Some(folder) = Path::new(path).parent() {
        platform::reveal_folder(&folder.to_string_lossy());
    }
}

/// The app that was in front before the one that is.
pub fn previous_app() {
    let Some(x) = x() else { return };
    let windows = app_windows(x);
    let front = numbers(x, x.root, "_NET_ACTIVE_WINDOW").first().copied().unwrap_or(0);
    let front_app = windows.iter().find(|w| w.window == front).map(|w| w.id.clone());
    if let Some(other) = windows.iter().find(|w| w.window != front && Some(&w.id) != front_app.as_ref()) {
        bring_forward(x, other.window);
    }
}

/// A launcher entry picked on disk, as the ring would know it: its id, where
/// it is opened from, and its name. For "Add App…" in Settings.
pub fn describe(path: &str) -> Option<(String, String, String)> {
    let entry = read_entry(Path::new(path), &language_tags())?;
    Some((entry.id, entry.file, entry.name))
}

// MARK: Icons

static ICONS: Mutex<Option<HashMap<String, Option<String>>>> = Mutex::new(None);

/// The icon theme the desktop is set to, when it says.
fn theme() -> Option<String> {
    said("gsettings", &["get", "org.gnome.desktop.interface", "icon-theme"]).and_then(|t| quoted(&t).into_iter().next())
}

/// Where icon themes are installed, the user's own first.
fn icon_roots() -> Vec<PathBuf> {
    let mut roots: Vec<PathBuf> = vec![platform::home_dir().join(".icons")];
    roots.extend(data_dirs().into_iter().map(|d| d.join("icons")));
    roots
}

/// The themes a theme says it inherits from (`Inherits=` in its index).
fn inherited(index: &str) -> Vec<String> {
    let line = index.lines().find_map(|l| l.trim().strip_prefix("Inherits").and_then(|r| r.trim_start().strip_prefix('=')));
    line.map(|l| l.split(',').map(|t| t.trim().to_string()).filter(|t| !t.is_empty()).collect()).unwrap_or_default()
}

/// The themes to look in, in order: the desktop's own, the ones it inherits
/// from, and then the common ones whether it names them or not, since any
/// drawing of the bin beats none. Asked once: it costs a `gsettings`.
fn themes() -> &'static [String] {
    static THEMES: std::sync::OnceLock<Vec<String>> = std::sync::OnceLock::new();
    THEMES.get_or_init(|| {
        let roots = icon_roots();
        let mut order: Vec<String> = Vec::new();
        let mut waiting: std::collections::VecDeque<String> = theme().into_iter().collect();
        while let Some(name) = waiting.pop_front() {
            if order.contains(&name) || order.len() >= 16 {
                continue;
            }
            let index = roots.iter().find_map(|root| std::fs::read_to_string(root.join(&name).join("index.theme")).ok());
            waiting.extend(index.map(|text| inherited(&text)).unwrap_or_default());
            order.push(name);
        }
        for common in ["hicolor", "Adwaita", "Humanity", "Yaru", "breeze", "Papirus"] {
            if !order.iter().any(|t| t == common) {
                order.push(common.to_string());
            }
        }
        order
    })
}

/// Where in a theme a drawing may be filed, and the sizes worth having, the
/// largest first: a slot shows it at 48 points on a display that may count
/// two pixels to the point.
const ICON_KINDS: [&str; 6] = ["apps", "places", "legacy", "categories", "devices", "mimetypes"];
const ICON_SIZES: [&str; 11] = ["scalable", "512", "256", "128", "96", "72", "64", "48", "32", "24", "22"];

/// The file an icon's name stands for: the largest drawing of it a theme
/// has, the desktop's own theme first.
fn icon_file(name: &str) -> Option<PathBuf> {
    if name.starts_with('/') {
        let file = PathBuf::from(name);
        return file.is_file().then_some(file);
    }
    // An entry that names the file rather than the icon.
    let name = [".png", ".svg", ".xpm"].iter().find_map(|ext| name.strip_suffix(ext)).unwrap_or(name);
    let roots = icon_roots();
    for theme in themes() {
        for root in &roots {
            let folder = root.join(theme);
            if !folder.is_dir() {
                continue;
            }
            for size in ICON_SIZES {
                let sized = if size == "scalable" { size.to_string() } else { format!("{size}x{size}") };
                for kind in ICON_KINDS {
                    // `48x48/apps` in most themes, `apps/48` in Breeze.
                    for place in [folder.join(&sized).join(kind), folder.join(kind).join(size)] {
                        for ext in ["svg", "png"] {
                            let file = place.join(format!("{name}.{ext}"));
                            if file.is_file() {
                                return Some(file);
                            }
                        }
                    }
                }
            }
        }
    }
    ["png", "svg"].iter().map(|ext| PathBuf::from(format!("/usr/share/pixmaps/{name}.{ext}"))).find(|f| f.is_file())
}

/// A picture file as an image address.
fn address(file: &Path) -> Option<String> {
    let kind = match file.extension()?.to_str()? {
        "svg" => "image/svg+xml",
        "png" => "image/png",
        _ => return None,
    };
    let data = std::fs::read(file).ok()?;
    if data.is_empty() || data.len() > 2 * 1024 * 1024 {
        return None;
    }
    Some(format!("data:{kind};base64,{}", crate::claude::base64_for(&data)))
}

/// An icon by its name in the theme, kept once found.
fn themed(name: &str) -> Option<String> {
    if let Ok(guard) = ICONS.lock() {
        if let Some(known) = guard.as_ref().and_then(|icons| icons.get(name)) {
            return known.clone();
        }
    }
    let found = icon_file(name).and_then(|file| address(&file));
    if let Ok(mut guard) = ICONS.lock() {
        guard.get_or_insert_with(HashMap::new).insert(name.to_string(), found.clone());
    }
    found
}

/// An app's icon, from its launcher entry.
pub fn icon(path: &str) -> Option<String> {
    if path.is_empty() {
        // The file manager nobody could name (`home`): a folder says it.
        return themed("system-file-manager").or_else(|| themed("folder"));
    }
    let text = std::fs::read_to_string(path).ok()?;
    themed(&field(&text, "Icon", None)?)
}

/// As wide as a slot is on a display that counts two pixels to the point.
const SLOT_PIXELS: u32 = 96;

/// For an app that no launcher entry draws: the picture its window carries,
/// and failing that the theme's picture of any program — an empty slot says
/// less than that does.
pub fn window_icon(id: &str) -> Option<String> {
    carried_icon(id).or_else(|| themed("application-x-executable"))
}

/// The picture a window carries itself (`_NET_WM_ICON`). Kept once found;
/// asked again while there is none, since a window may set it after it is
/// shown.
fn carried_icon(id: &str) -> Option<String> {
    let key = format!("window:{id}");
    if let Ok(guard) = ICONS.lock() {
        if let Some(Some(known)) = guard.as_ref().and_then(|icons| icons.get(&key)) {
            return Some(known.clone());
        }
    }
    let x = x()?;
    let window = windows_of(id).first().copied()?;
    let words: Vec<u32> = x
        .conn
        .get_property(false, window, atom(x, "_NET_WM_ICON"), AtomEnum::CARDINAL, 0, 1 << 20)
        .ok()
        .and_then(|c| c.reply().ok())
        .and_then(|r| r.value32().map(|v| v.collect()))?;
    let (width, height, pixels) = best_picture(&words)?;
    let found = picture_address(width, height, pixels)?;
    if let Ok(mut guard) = ICONS.lock() {
        guard.get_or_insert_with(HashMap::new).insert(key, Some(found.clone()));
    }
    Some(found)
}

/// Picks among the pictures of a `_NET_WM_ICON` — a width, a height and that
/// many pixels, again for each size: the smallest that fills a slot, or the
/// largest there is.
fn best_picture(words: &[u32]) -> Option<(u32, u32, &[u32])> {
    let mut best: Option<(u32, u32, &[u32])> = None;
    let mut at = 0;
    while at + 2 <= words.len() {
        let (width, height) = (words[at], words[at + 1]);
        if width == 0 || height == 0 || width > 1024 || height > 1024 {
            break;
        }
        let count = width as usize * height as usize;
        let Some(pixels) = words.get(at + 2..at + 2 + count) else { break };
        let better = match best {
            None => true,
            Some((had, _, _)) if had >= SLOT_PIXELS => width >= SLOT_PIXELS && width < had,
            Some((had, _, _)) => width > had,
        };
        if better {
            best = Some((width, height, pixels));
        }
        at += 2 + count;
    }
    best
}

/// Pixels as X hands them — alpha, red, green, blue in one number — as an
/// image address.
fn picture_address(width: u32, height: u32, pixels: &[u32]) -> Option<String> {
    let mut rgba = Vec::with_capacity(pixels.len() * 4);
    for p in pixels {
        rgba.extend_from_slice(&[(p >> 16) as u8, (p >> 8) as u8, *p as u8, (p >> 24) as u8]);
    }
    let picture = image::RgbaImage::from_raw(width, height, rgba)?;
    let mut out = Vec::new();
    picture.write_to(&mut std::io::Cursor::new(&mut out), image::ImageFormat::Png).ok()?;
    Some(format!("data:image/png;base64,{}", crate::claude::base64_for(&out)))
}

pub fn bin_icon() -> Option<String> {
    themed("user-trash")
}

/// Notchy's own icon, which the app carries.
pub fn own_icon() -> Option<String> {
    let png: &[u8] = include_bytes!("../../icons/128x128.png");
    Some(format!("data:image/png;base64,{}", crate::claude::base64_for(png)))
}

#[cfg(test)]
mod tests {
    use super::*;

    const ENTRY: &str = "[Desktop Entry]\nType=Application\nName=Files\nName[pt_BR]=Arquivos\nName[pt]=Ficheiros\nIcon=org.gnome.Nautilus\nStartupWMClass=org.gnome.Nautilus\nExec=nautilus --new-window %U\n\n[Desktop Action new-window]\nName=New Window\nIcon=other\n";

    #[test]
    fn a_launcher_entry_is_read_in_the_users_language() {
        assert_eq!(field(ENTRY, "Name", None).as_deref(), Some("Files"));
        let tags = ["pt_BR".to_string(), "pt".to_string()];
        assert_eq!(field(ENTRY, "Name", Some(&tags)).as_deref(), Some("Arquivos"));
        let other = ["es".to_string()];
        assert_eq!(field(ENTRY, "Name", Some(&other)).as_deref(), Some("Files"));
        // Another section's lines are another thing's.
        assert_eq!(field(ENTRY, "Icon", None).as_deref(), Some("org.gnome.Nautilus"));
        assert_eq!(field(ENTRY, "NoSuchKey", None), None);
    }

    #[test]
    fn a_window_finds_its_launcher_entry() {
        let entry = |id: &str, class: Option<&str>| Entry {
            id: id.to_string(),
            file: format!("/usr/share/applications/{id}"),
            name: id.to_string(),
            icon: None,
            class: class.map(str::to_string),
            program: None,
        };
        let known = [
            entry("org.gnome.Nautilus.desktop", None),
            entry("firefox.desktop", None),
            entry("code.desktop", Some("Code")),
            entry("google-chrome.desktop", Some("Google-chrome")),
        ];
        let id = |instance: &str, class: &str| entry_for(&known, instance, class).map(|e| e.id.as_str());
        assert_eq!(id("code", "Code"), Some("code.desktop"), "by the class the entry declares");
        assert_eq!(id("google-chrome", "Google-chrome"), Some("google-chrome.desktop"));
        assert_eq!(id("Navigator", "firefox"), Some("firefox.desktop"), "by its own name");
        assert_eq!(id("org.gnome.Nautilus", "org.gnome.Nautilus"), Some("org.gnome.Nautilus.desktop"));
        assert_eq!(id("nautilus", "Nautilus"), Some("org.gnome.Nautilus.desktop"), "by the last word of a dotted name");
        assert_eq!(id("xterm", "XTerm"), None);
        assert_eq!(id("", ""), None);

        // An entry that names neither its windows nor itself after them.
        let mut xterm = entry("debian-xterm.desktop", None);
        xterm.program = program_of("xterm -fa Mono");
        let known = [entry("firefox.desktop", None), xterm];
        assert_eq!(entry_for(&known, "xterm", "XTerm").map(|e| e.id.as_str()), Some("debian-xterm.desktop"), "by the program it starts");
    }

    #[test]
    fn an_exec_line_names_its_program() {
        assert_eq!(program_of("xterm").as_deref(), Some("xterm"));
        assert_eq!(program_of("/usr/bin/Galculator %U").as_deref(), Some("galculator"));
        assert_eq!(program_of("env GDK_BACKEND=x11 LANG=C /opt/app/bin/thing --new").as_deref(), Some("thing"));
        assert_eq!(program_of("\"/opt/My App/my-app\" %F").as_deref(), Some("my-app"));
        // A launcher of many apps names none of them.
        assert_eq!(program_of("flatpak run org.gnome.Maps"), None);
        assert_eq!(program_of("sh -c \"exec thing\""), None);
        assert_eq!(program_of(""), None);
    }

    #[test]
    fn a_theme_names_the_themes_it_stands_on() {
        assert_eq!(inherited("[Icon Theme]\nName=Yaru\nInherits=Humanity,hicolor\nDirectories=16x16/apps\n"), ["Humanity", "hicolor"]);
        assert_eq!(inherited("[Icon Theme]\nInherits = Adwaita , hicolor ,\n"), ["Adwaita", "hicolor"]);
        assert!(inherited("[Icon Theme]\nName=hicolor\n").is_empty());
    }

    #[test]
    fn plasmas_panel_lists_its_pinned_launchers() {
        let file = "[Containments][2][Applets][5]\nplugin=org.kde.plasma.icontasks\n\n[Containments][2][Applets][5][Configuration][General]\nlaunchers=applications:org.kde.dolphin.desktop,preferred://browser,file:///usr/share/applications/org.kde.konsole.desktop,applications:firefox.desktop?wmClass=firefox,applications:org.kde.dolphin.desktop\nshowOnlyCurrentDesktop=false\n";
        assert_eq!(plasma_launchers(file), ["org.kde.dolphin.desktop", "org.kde.konsole.desktop", "firefox.desktop"]);
        assert!(plasma_launchers("[General]\nfoo=bar\n").is_empty());
    }

    #[test]
    fn a_list_as_gsettings_prints_it() {
        assert_eq!(quoted("['firefox.desktop', 'org.gnome.Nautilus.desktop']"), ["firefox.desktop", "org.gnome.Nautilus.desktop"]);
        assert!(quoted("@as []").is_empty());
        assert_eq!(quoted("'Yaru'"), ["Yaru"]);
    }

    #[test]
    fn a_windows_own_picture_is_the_smallest_that_fills_a_slot() {
        // A picture: its width, its height, and that many pixels.
        let picture = |side: u32| {
            let mut words = vec![side, side];
            words.extend(std::iter::repeat(0xff00_00ff).take((side * side) as usize));
            words
        };
        let side = |words: &[u32]| best_picture(words).map(|(w, h, pixels)| (w, h, pixels.len()));
        let all: Vec<u32> = [16, 256, 128, 48].into_iter().flat_map(picture).collect();
        assert_eq!(side(&all), Some((128, 128, 128 * 128)));
        // None fills one: the largest there is.
        let small: Vec<u32> = [16, 48, 32].into_iter().flat_map(picture).collect();
        assert_eq!(side(&small), Some((48, 48, 48 * 48)));
        // One cut short is not a picture, and what came before it still is.
        let mut cut = picture(32);
        cut.extend([64, 64, 0, 0, 0]);
        assert_eq!(side(&cut), Some((32, 32, 32 * 32)));
        assert_eq!(side(&[]), None);
        assert_eq!(side(&[0, 0]), None);
    }
}
