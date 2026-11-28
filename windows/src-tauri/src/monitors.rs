// The displays attached right now, each with the key its spot and its place in
// the choice of displays are stored by, in the order the rules take them: the
// main display first, then the rest as the OS lists them.
//
// The Mac keys a display by its ColorSync UUID and its place among the displays
// that share it (IslandDisplays+Screens.swift). Windows keys one by its
// monitor's device path, hashed (`displays::windows_key`); Linux by GDK's name
// for the output, twins numbered left to right (`displays::linux_key`). Keying
// asks the OS for the display configuration, so the keys are kept until the set
// of monitors changes — which the cursor poll's watchdog checks twice a second,
// and tells every page about as `displays-changed`.

use std::sync::Mutex;

use serde::Serialize;
use tauri::{AppHandle, Emitter, Manager, Monitor};

use crate::anchor::{Point, Rect, Size};
use crate::displays::{self, DisplayInfo};
use crate::platform;

/// One attached display.
#[derive(Clone, Debug)]
pub struct Attached {
    pub key: String,
    /// What Settings calls it: its own name, numbered when two share one.
    pub label: String,
    pub primary: bool,
    pub monitor: Monitor,
}

impl Attached {
    pub fn scale(&self) -> f64 {
        self.monitor.scale_factor()
    }

    /// The display in physical pixels, y-down from the main display's top-left.
    pub fn frame(&self) -> Rect {
        frame_of(&self.monitor)
    }

    /// Its work area — the display less whatever the taskbar keeps — the same way.
    pub fn work(&self) -> Rect {
        let a = self.monitor.work_area();
        Rect {
            x: a.position.x as f64,
            y: a.position.y as f64,
            w: a.size.width as f64,
            h: a.size.height as f64,
        }
    }

    /// Whether a physical point is on this display, the way the pointer is: the
    /// top row in, the row under the bottom edge out (`displays::y_up`).
    pub fn holds(&self, x: f64, y: f64) -> bool {
        displays::pointer_is_on(displays::y_up_point(Point { x, y }), &displays::y_up(self.frame()))
    }

    /// The display's size and its work area inside it, in its own logical
    /// pixels, y-down from its own top-left: the space anchor.rs works in.
    pub fn layout(&self) -> (Size, Rect) {
        let (f, a, s) = (self.frame(), self.work(), self.scale());
        let screen = Size { w: f.w / s, h: f.h / s };
        let work = Rect { x: (a.x - f.x) / s, y: (a.y - f.y) / s, w: a.w / s, h: a.h / s };
        (screen, work)
    }
}

fn frame_of(m: &Monitor) -> Rect {
    let (p, s) = (m.position(), m.size());
    Rect { x: p.x as f64, y: p.y as f64, w: s.width as f64, h: s.height as f64 }
}

/// What the set of monitors looked like when it was keyed: each one's name,
/// place, size, work area and scale. Anything that would move the island moves
/// this too, which is what lets the watchdog ask for nothing else.
type Signature = Vec<(Option<String>, (i32, i32, u32, u32), (i32, i32, u32, u32), u64)>;

fn signature_of(monitors: &[Monitor]) -> Signature {
    monitors
        .iter()
        .map(|m| {
            let (p, s, a) = (m.position(), m.size(), m.work_area());
            (
                m.name().cloned(),
                (p.x, p.y, s.width, s.height),
                (a.position.x, a.position.y, a.size.width, a.size.height),
                m.scale_factor().to_bits(),
            )
        })
        .collect()
}

struct Keyed {
    signature: Signature,
    keys: Vec<String>,
    labels: Vec<String>,
}

/// The keys of the monitor set last seen, and what that set was.
static KEYED: Mutex<Option<Keyed>> = Mutex::new(None);

/// The set the pages were last told about — `refresh`'s, apart from `KEYED`,
/// which everything that asks for the displays brings up to date.
static REPORTED: Mutex<Option<Signature>> = Mutex::new(None);

/// The displays attached right now, the main display first.
pub fn attached(app: &AppHandle) -> Vec<Attached> {
    attached_with_signature(app).0
}

fn attached_with_signature(app: &AppHandle) -> (Vec<Attached>, Signature) {
    let Ok(mut monitors) = app.available_monitors() else { return (Vec::new(), Vec::new()) };
    // The main display first: `displays::allowed` takes index 0 as the main one.
    let primary = app.primary_monitor().ok().flatten();
    let mut has_primary = false;
    if let Some(p) = &primary {
        if let Some(i) = monitors.iter().position(|m| same(m, p)) {
            let m = monitors.remove(i);
            monitors.insert(0, m);
            has_primary = true;
        }
    }
    let signature = signature_of(&monitors);
    let (keys, labels) = {
        let mut slot = KEYED.lock().unwrap();
        if slot.as_ref().map(|k| &k.signature) != Some(&signature) {
            let (keys, labels) = key(&monitors);
            *slot = Some(Keyed { signature: signature.clone(), keys, labels });
        }
        let k = slot.as_ref().expect("just keyed");
        (k.keys.clone(), k.labels.clone())
    };
    let list = monitors
        .into_iter()
        .zip(keys)
        .zip(labels)
        .enumerate()
        .map(|(i, ((monitor, key), label))| Attached { key, label, primary: has_primary && i == 0, monitor })
        .collect();
    (list, signature)
}

/// Whether two monitor descriptors are the same display: tao hands out a new
/// descriptor every time, so they are compared by where they are.
pub fn same(a: &Monitor, b: &Monitor) -> bool {
    a.position() == b.position() && a.size() == b.size()
}

/// Every monitor's key and label, in the order given.
fn key(monitors: &[Monitor]) -> (Vec<String>, Vec<String>) {
    let ids = platform::monitor_identities();
    let mut bases = Vec::with_capacity(monitors.len());
    let mut names = Vec::with_capacity(monitors.len());
    for m in monitors {
        let tao_name = m.name().map(String::as_str);
        let found = tao_name.and_then(|n| ids.iter().find(|id| id.gdi_name.eq_ignore_ascii_case(n)));
        match found {
            Some(id) => {
                bases.push(displays::windows_key(&id.device_path));
                names.push(id.friendly.clone());
            }
            // The display configuration said nothing about it: the GDI number
            // is the one name Windows has left, and it is at least a name
            // nothing else answers to right now.
            None if cfg!(windows) => {
                bases.push(displays::windows_key(tao_name.unwrap_or("")));
                names.push(String::new());
            }
            None => {
                let scale = m.scale_factor();
                let (w, h) = (m.size().width as f64 / scale, m.size().height as f64 / scale);
                bases.push(displays::linux_key(tao_name, w, h));
                names.push(tao_name.unwrap_or("").to_string());
            }
        }
    }
    let frames: Vec<Rect> = monitors.iter().map(frame_of).collect();
    // A device path names one monitor already; GDK's name for an output is not
    // always unique, so Linux numbers every one the way the Mac does.
    let keys = displays::twin_keys(&bases, &frames, cfg!(target_os = "linux"));
    let infos: Vec<DisplayInfo> = frames
        .iter()
        .zip(&names)
        .map(|(frame, name)| DisplayInfo { id: None, frame: *frame, name: name.clone() })
        .collect();
    (keys, displays::labels(&infos))
}

// ── What the pages are told ───────────────────────────────────────────────────

#[derive(Serialize, Clone, Copy, PartialEq, Debug)]
#[serde(rename_all = "camelCase")]
pub struct RectPayload {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl From<Rect> for RectPayload {
    fn from(r: Rect) -> Self {
        RectPayload { x: r.x, y: r.y, width: r.w, height: r.h }
    }
}

/// One display, as the `displays` command and `displays-changed` describe it.
#[derive(Serialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct DisplayPayload {
    pub key: String,
    pub label: String,
    pub primary: bool,
    pub scale: f64,
    /// Where it is, in physical pixels — the one space every display shares,
    /// and the one the OS arranges them in.
    pub physical: RectPayload,
    /// The same rectangle in this display's own logical pixels.
    pub logical: RectPayload,
    /// Its work area, in its logical pixels.
    pub work: RectPayload,
    /// Whether the live island is on it now — where Settings starts "Custom"
    /// from, as the Mac's starts it from `currentScreenKey`.
    pub live: bool,
}

fn payload(list: &[Attached], live: Option<&str>) -> Vec<DisplayPayload> {
    list.iter()
        .map(|d| {
            let (f, a, s) = (d.frame(), d.work(), d.scale());
            let logical = |r: Rect| Rect { x: r.x / s, y: r.y / s, w: r.w / s, h: r.h / s };
            DisplayPayload {
                key: d.key.clone(),
                label: d.label.clone(),
                primary: d.primary,
                scale: s,
                physical: f.into(),
                logical: logical(f).into(),
                work: logical(a).into(),
                live: live == Some(d.key.as_str()),
            }
        })
        .collect()
}

/// The display the live island was last placed on, by key.
fn live_key(app: &AppHandle) -> Option<String> {
    app.try_state::<crate::Shared>()?.gate.live.lock().unwrap().clone()
}

/// The displays attached right now — for the Settings map.
#[tauri::command]
pub fn displays(app: AppHandle) -> Vec<DisplayPayload> {
    payload(&attached(&app), live_key(&app).as_deref())
}

/// Looks at the monitors again, and tells every page if the set has changed
/// since it was last told — not on the first look, which is no change anyone
/// needs telling about. The watchdog's, twice a second: the displays, and
/// whether they had changed.
pub fn refresh(app: &AppHandle) -> (Vec<Attached>, bool) {
    let (list, signature) = attached_with_signature(app);
    if signature.is_empty() {
        return (list, false);
    }
    let changed = {
        let mut reported = REPORTED.lock().unwrap();
        let changed = reported.as_ref().is_some_and(|r| *r != signature);
        *reported = Some(signature);
        changed
    };
    if changed {
        let _ = app.emit("displays-changed", payload(&list, live_key(app).as_deref()));
    }
    (list, changed)
}
