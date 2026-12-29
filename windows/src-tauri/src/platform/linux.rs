// Linux: XDG directories for files, xdg-open for links and folders, and
// gtk-layer-shell for the island window.
//
// Wayland gives an app no global cursor position and no say over where its
// window goes, so the island works differently from Windows:
//   * it is a layer-shell surface anchored to the edge the user chose, above
//     everything, on compositors that support it (COSMIC, KDE, wlroots — not
//     GNOME);
//   * click-through is the window's input region, set to the island shape, so
//     the compositor itself sends every other click to whatever is underneath;
//   * the cursor comes from the page's own mouse events, which only fire over
//     the island — Mochi's eyes follow the pointer there, not across the screen.

use std::cell::Cell;
use std::os::raw::c_int;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;

use gtk::glib::translate::ToGlibPtr;
use gtk::prelude::*;
use tauri::{AppHandle, Webview, WebviewWindow, Window};
use webkit2gtk::{LoadEvent, ScriptDialogType, SettingsExt, URIResponseExt, WebResourceExt, WebViewExt};

use super::{home_dir, LocalTime};
use crate::anchor::Side;
use crate::island::{Align, Edge};
use crate::page_model::{self, Signal};
use crate::replicas::Spot;

/// File name of the Claude Code relay.
pub const HOOK_EXE: &str = "coucou-hook";

/// Environment variable holding the home directory.
pub const HOME_VAR: &str = "HOME";

// ── Files ─────────────────────────────────────────────────────────────────────

/// An XDG base directory (`$XDG_CONFIG_HOME` …), or its fallback under the home
/// directory when it is unset or not absolute.
fn xdg(var: &str, fallback: &str) -> PathBuf {
    std::env::var_os(var)
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
        .unwrap_or_else(|| home_dir().join(fallback))
}

/// ~/.config/coucou — preferences.
pub fn config_dir() -> PathBuf {
    xdg("XDG_CONFIG_HOME", ".config").join("coucou")
}

/// ~/.local/share/coucou — where coucou-hook, the inbox and the log live. The
/// relay has to sit at a stable path: an AppImage is mounted somewhere new on
/// every launch.
pub fn local_dir() -> PathBuf {
    xdg("XDG_DATA_HOME", ".local/share").join("coucou")
}

/// Environment the webview must inherit, set before any thread or process
/// starts.
///
/// Inside an AppImage, WebKit uses the GStreamer bundled with it, and GStreamer
/// keeps its plugin registry in ~/.cache/gstreamer-1.0 by default — the same
/// file the system's GStreamer uses. The AppImage is mounted somewhere new on
/// every launch, so each launch would rewrite the system's registry with
/// plugin paths that vanish once Coucou quits. Give ours its own file.
pub fn prepare_environment() {
    if std::env::var_os("APPIMAGE").is_none() || std::env::var_os("GST_REGISTRY").is_some() {
        return;
    }
    let cache = xdg("XDG_CACHE_HOME", ".cache").join("coucou");
    if std::fs::create_dir_all(&cache).is_ok() {
        std::env::set_var("GST_REGISTRY", cache.join("gstreamer-registry.bin"));
    }
}

pub fn local_time() -> LocalTime {
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    unsafe {
        let now = libc::time(std::ptr::null_mut());
        libc::localtime_r(&now, &mut tm);
    }
    LocalTime {
        year: (tm.tm_year + 1900) as u32,
        month: (tm.tm_mon + 1) as u32,
        day: tm.tm_mday as u32,
        hour: tm.tm_hour as u32,
        minute: tm.tm_min as u32,
        second: tm.tm_sec as u32,
    }
}

/// Creates `dir` and closes it to other users. The log, the inbox of dropped
/// files and the relay binary live under these directories; with the default
/// umask they would come out 0755 and readable by anyone on the machine.
pub fn ensure_private_dir(dir: &Path) -> std::io::Result<()> {
    std::fs::create_dir_all(dir)?;
    std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700))
}

/// True when `dir` is a real directory (not a symlink), owned by us, with no
/// access for group or others: what `$XDG_RUNTIME_DIR` promises, checked
/// rather than assumed, since the socket in it decides who can answer a
/// permission request.
fn is_private_dir(dir: &Path) -> bool {
    use std::os::unix::fs::MetadataExt;
    std::fs::symlink_metadata(dir)
        .map(|m| {
            m.file_type().is_dir() && m.uid() == unsafe { libc::getuid() } && m.mode() & 0o077 == 0
        })
        .unwrap_or(false)
}

/// Where coucou-hook finds us: `$XDG_RUNTIME_DIR/coucou.sock`, or
/// `/run/user/<uid>/coucou.sock` when the variable is missing. A directory
/// that is not ours and private means no relay at all — never a fallback to a
/// shared place like /tmp. Must match `socket_path()` in hook/src/unix.rs
/// exactly.
pub fn relay_socket_path() -> Option<PathBuf> {
    let dir = std::env::var_os("XDG_RUNTIME_DIR")
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
        .unwrap_or_else(|| PathBuf::from(format!("/run/user/{}", unsafe { libc::getuid() })));
    is_private_dir(&dir).then(|| dir.join("coucou.sock"))
}

// ── Who we are ────────────────────────────────────────────────────────────────

/// The account's full name, raw, for a greeting with nothing typed under
/// Settings › Your name: the GECOS field of its passwd entry, up to the first
/// comma — where `adduser` and the desktops' Users panels put the name, with
/// office and phone numbers after it. None when that is empty.
///
/// `getpwuid_r`, not `getpwuid`: `boot` runs once per window, and the plain
/// call hands back a buffer the next caller overwrites.
pub fn account_name() -> Option<String> {
    let uid = unsafe { libc::getuid() };
    let mut entry: libc::passwd = unsafe { std::mem::zeroed() };
    let mut found: *mut libc::passwd = std::ptr::null_mut();
    let mut buf: Vec<libc::c_char> = vec![0; 1024];
    loop {
        let rc = unsafe {
            libc::getpwuid_r(uid, &mut entry, buf.as_mut_ptr(), buf.len(), &mut found)
        };
        // Too small for this entry: grow and ask again, within reason.
        if rc == libc::ERANGE && buf.len() < 1 << 16 {
            let grown = buf.len() * 4;
            buf.resize(grown, 0);
            continue;
        }
        if rc != 0 || found.is_null() || entry.pw_gecos.is_null() {
            return None;
        }
        break;
    }
    // `pw_gecos` points into `buf`, which is still alive here.
    let gecos = unsafe { std::ffi::CStr::from_ptr(entry.pw_gecos) }.to_string_lossy();
    let full = gecos.split(',').next().unwrap_or("").trim();
    (!full.is_empty()).then(|| full.to_string())
}

// ── Recovery ──────────────────────────────────────────────────────────────────

/// Nothing to register: no desktop session manager offers Windows' "start this
/// again if it dies", so on Linux a crash stays a crash until someone relaunches.
pub fn register_restart(_marker: &str) {}

// ── Processes ─────────────────────────────────────────────────────────────────

/// Nothing to hide: a spawned process only gets a terminal if it asks for one.
pub fn no_console(cmd: &mut Command) -> &mut Command {
    cmd
}

/// Nothing to ask for here either: coucou-voice steps back by itself (`nice`).
pub fn in_the_background(cmd: &mut Command) -> &mut Command {
    cmd
}

pub fn open_url(url: &str) {
    let _ = Command::new("xdg-open").arg(url).spawn();
}

pub fn reveal_folder(path: &str) {
    let _ = Command::new("xdg-open").arg(path).spawn();
}

/// Launch an application by path. A .desktop file is handed to xdg-open,
/// which knows how to read it; anything else is executed directly.
pub fn open_application(path: &std::path::Path) -> bool {
    if path.extension().and_then(|e| e.to_str()) == Some("desktop") {
        return Command::new("xdg-open").arg(path).spawn().is_ok();
    }
    Command::new(path).spawn().is_ok()
}

/// The same, on one address. xdg-open takes a .desktop file with nothing to
/// open in it; `gio launch` is what hands one an address.
pub fn open_application_with(path: &std::path::Path, address: &str) -> bool {
    if path.extension().and_then(|e| e.to_str()) == Some("desktop") {
        return Command::new("gio").arg("launch").arg(path).arg(address).spawn().is_ok();
    }
    Command::new(path).arg(address).spawn().is_ok()
}

/// Our own `which`: the first executable file named `stem` on $PATH.
pub fn find_on_path(stem: &str) -> Option<PathBuf> {
    let dirs = std::env::var_os("PATH")?;
    std::env::split_paths(&dirs)
        .map(|dir| dir.join(stem))
        .find(|p| {
            std::fs::metadata(p)
                .map(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
                .unwrap_or(false)
        })
}

// ── Cursor ────────────────────────────────────────────────────────────────────

/// Nothing polls the cursor here: the page reports it over the island, and the
/// input region decides click-through (see the top of this file).
pub const CURSOR_POLL: bool = false;

pub fn cursor_physical() -> Option<(f64, f64)> {
    None
}

pub fn left_button_down() -> bool {
    false
}

pub fn any_button_down() -> bool {
    false
}

/// No keyboard to read without having it. A carry stays on its output here, so
/// there is no other display to put a copy on either.
pub fn alt_down() -> bool {
    false
}

pub fn escape_down() -> bool {
    false
}

/// GDK names each output itself, and tao hands that name over with the
/// monitor (monitors.rs): there is no display configuration to read here.
pub fn monitor_identities() -> Vec<super::MonitorIdentity> {
    Vec::new()
}

/// No such counter here: the clipboard poll reads on every tick, as it always
/// has (see the Windows twin).
pub fn clipboard_sequence() -> Option<u32> {
    None
}

// ── Island window ─────────────────────────────────────────────────────────────

/// The few gtk-layer-shell calls we need, straight from the C library.
mod layer {
    use gtk::ffi::GtkWindow;
    use std::os::raw::{c_char, c_int};

    pub const LAYER_OVERLAY: c_int = 3;
    // GtkLayerShellEdge, in the header's own order.
    pub const EDGE_LEFT: c_int = 0;
    pub const EDGE_RIGHT: c_int = 1;
    pub const EDGE_TOP: c_int = 2;
    pub const EDGE_BOTTOM: c_int = 3;
    pub const KEYBOARD_NONE: c_int = 0;
    pub const KEYBOARD_EXCLUSIVE: c_int = 1;
    pub const KEYBOARD_ON_DEMAND: c_int = 2;

    #[link(name = "gtk-layer-shell")]
    extern "C" {
        pub fn gtk_layer_is_supported() -> c_int;
        pub fn gtk_layer_init_for_window(window: *mut GtkWindow);
        pub fn gtk_layer_set_namespace(window: *mut GtkWindow, name_space: *const c_char);
        pub fn gtk_layer_set_layer(window: *mut GtkWindow, layer: c_int);
        pub fn gtk_layer_set_anchor(window: *mut GtkWindow, edge: c_int, anchor: c_int);
        pub fn gtk_layer_set_exclusive_zone(window: *mut GtkWindow, zone: c_int);
        pub fn gtk_layer_set_margin(window: *mut GtkWindow, edge: c_int, margin_size: c_int);
        pub fn gtk_layer_set_keyboard_mode(window: *mut GtkWindow, mode: c_int);
        pub fn gtk_layer_set_monitor(window: *mut GtkWindow, monitor: *mut gtk::gdk::ffi::GdkMonitor);
    }
}

/// True once the island window is a layer-shell surface.
static LAYER_SURFACE: AtomicBool = AtomicBool::new(false);

/// Set while the surface's next map needs the unmap-and-map that gets WebKitGTK
/// painting: the first, and the one after a move to another output.
static REPAINT_ON_MAP: AtomicBool = AtomicBool::new(true);

/// The output the surface was last put on, by its logical geometry.
static LAYER_OUTPUT: Mutex<Option<(i32, i32, i32, i32)>> = Mutex::new(None);

/// The input region last asked for, re-applied whenever the window is mapped:
/// GTK resets it to the whole window on map. Until the page reports the island
/// shape it is empty, so nothing takes the mouse.
type Region = Option<(f64, f64, f64, f64)>;
static INPUT_REGION: Mutex<Region> = Mutex::new(Some((0.0, 0.0, 0.0, 0.0)));

fn gtk_window_ptr(win: &gtk::ApplicationWindow) -> *mut gtk::ffi::GtkWindow {
    let w: &gtk::Window = win.upcast_ref();
    w.to_glib_none().0
}

/// WebKitGTK has no competing drop target to remove.
pub fn unblock_webview_drops(_app: &AppHandle) {}

/// Lets `getUserMedia` exist at all.
///
/// `WebKitSettings:enable-media-stream` is FALSE by default and wry never sets
/// it, so without this `navigator.mediaDevices` is undefined: the microphone
/// button has nothing to ask, and the permission handler in `lib.rs` is never
/// even reached. The Windows twin is empty because WebView2 exposes the API
/// already and only its prompt needed answering.
///
/// Reached through `webkit_web_view_get_settings`, not the GObject property:
/// `WebKitWebView:settings` is write/construct-only, and reading it with
/// `property("settings")` panics — "property 'settings' of type
/// 'WebKitWebView' is not readable". That panic ran before the island was ever
/// shown, so every Linux build up to 0.1.29 died at launch; nobody saw it,
/// because no Linux build had been published or started. The manual run of
/// linux.yml starts the AppImage now, which is how it surfaced.
///
/// Capture itself goes through GStreamer — without `gstreamer1.0-pulseaudio`
/// installed there is no source to open, whatever this says.
pub fn enable_media_stream(webview: &Webview) {
    let _ = webview.with_webview(|webview| {
        let Some(settings) = WebViewExt::settings(&webview.inner()) else { return };
        settings.set_enable_media_stream(true);
        settings.set_enable_mediasource(true);
    });
}

/// Turns the island into an overlay surface that never takes the keyboard. Must
/// run before the window is first shown: a layer surface cannot be made out of a
/// window the compositor already knows. The edge it anchors to is set here only
/// as a starting point — `set_layer_anchor` moves it afterwards, and
/// `island::apply_geometry` calls that on every placement.
///
/// Without layer-shell (GNOME, X11, or COUCOU_LAYER_SHELL=0) the window stays
/// an ordinary always-on-top window that refuses focus; where it lands is then
/// up to the window manager.
pub fn make_non_activating(win: &Window) {
    let Ok(gw) = win.gtk_window() else { return };
    // COUCOU_LAYER_SHELL=0 is the way out on a compositor where it misbehaves.
    let wanted = std::env::var("COUCOU_LAYER_SHELL").map(|v| v != "0").unwrap_or(true);
    let supported = unsafe { layer::gtk_layer_is_supported() } != 0;
    if !wanted || !supported || gw.is_realized() {
        let why = if !wanted {
            "COUCOU_LAYER_SHELL=0"
        } else if supported {
            "window already shown"
        } else {
            "compositor has no layer-shell"
        };
        crate::log::line(format!("island is a regular window ({why})"));
        gw.set_accept_focus(false);
        return;
    }
    // tao gives undecorated Wayland windows an empty titlebar to force
    // client-side decorations. A layer surface has none, and a client-decorated
    // GtkWindow recomputes its own input region (shadow margins included) on
    // every map, over ours.
    gw.set_titlebar(None::<&gtk::Widget>);
    let ptr = gtk_window_ptr(&gw);
    unsafe {
        layer::gtk_layer_init_for_window(ptr);
        layer::gtk_layer_set_namespace(ptr, c"coucou".as_ptr());
        layer::gtk_layer_set_layer(ptr, layer::LAYER_OVERLAY);
        layer::gtk_layer_set_keyboard_mode(ptr, layer::KEYBOARD_NONE);
    }
    // A starting anchor, so the surface is never mapped unanchored. The real one
    // arrives microseconds later: lib.rs calls island::apply_geometry — and so
    // set_layer_anchor — right after this, with the position from settings.
    // Taken from the default rather than written out again, so there is one
    // place that says where a fresh install puts the island.
    let default_position = crate::settings::Settings::default().position;
    let (edge, align) = crate::island::parse_position(&default_position);
    anchor(ptr, edge, align);
    // WebKitGTK in a freshly mapped layer surface never paints its first frame
    // (seen on COSMIC, and reproduced with a bare GTK window + WebKitGTK, no
    // Tauri involved): the surface stays empty. Unmapping and mapping it once,
    // right after the first map, gets it drawing for good — and again after
    // every map gtk-layer-shell makes of its own, which moving the surface to
    // another output is (`set_layer_monitor`).
    gw.connect_map_event(move |w, _| {
        apply_input_region(w, *INPUT_REGION.lock().unwrap());
        if REPAINT_ON_MAP.swap(false, Ordering::Relaxed) {
            let w = w.clone();
            gtk::glib::idle_add_local_once(move || {
                w.hide();
                w.show_all();
                apply_input_region(&w, *INPUT_REGION.lock().unwrap());
            });
        }
        gtk::glib::Propagation::Proceed
    });
    LAYER_SURFACE.store(true, Ordering::Relaxed);
    crate::log::line("island is a layer-shell overlay");
}

/// Anchors the surface to one edge, and to one side of it unless it is centred —
/// with a single anchored edge the compositor centres the surface on the other
/// axis, which is exactly what `Align::Centre` wants.
///
/// Anchoring two edges of a fixed-size surface pins it into that corner; it is
/// anchoring two *opposite* edges that would stretch it, which never happens
/// here.
fn anchor(ptr: *mut gtk::ffi::GtkWindow, edge: Edge, align: Align) {
    let top = (edge == Edge::Top) as c_int;
    let bottom = (edge == Edge::Bottom) as c_int;
    let left = (align == Align::Left) as c_int;
    let right = (align == Align::Right) as c_int;
    unsafe {
        layer::gtk_layer_set_anchor(ptr, layer::EDGE_TOP, top);
        layer::gtk_layer_set_anchor(ptr, layer::EDGE_BOTTOM, bottom);
        layer::gtk_layer_set_anchor(ptr, layer::EDGE_LEFT, left);
        layer::gtk_layer_set_anchor(ptr, layer::EDGE_RIGHT, right);
        // Back from a dropped point: margins it pushed itself out with would
        // otherwise still be holding the island off the edge it just chose.
        layer::gtk_layer_set_margin(ptr, layer::EDGE_LEFT, 0);
        layer::gtk_layer_set_margin(ptr, layer::EDGE_TOP, 0);
        // -1 at the top: sit right against the screen edge, over any top panel,
        // the way the Mac island sits in the notch. 0 at the bottom: respect
        // what the panels down there have claimed, so the island rests on the
        // taskbar instead of covering its clock. Same split as the work area on
        // Windows.
        let zone = match edge {
            Edge::Top => -1,
            Edge::Bottom => 0,
        };
        layer::gtk_layer_set_exclusive_zone(ptr, zone);
    }
}

/// Moves the island to another edge or corner. On Wayland the compositor places
/// a layer surface itself and ignores `set_position`, so this — not the
/// coordinates `island::apply_geometry` computes — is what moves it.
///
/// Only `gtk_layer_init_for_window` has to happen before the first map; the
/// anchor can be changed whenever. Without layer-shell there is no surface to
/// anchor and the window manager has already placed the window.
pub fn set_layer_anchor(win: &Window, edge: Edge, align: Align) {
    if !LAYER_SURFACE.load(Ordering::Relaxed) {
        return;
    }
    let Ok(gw) = win.gtk_window() else { return };
    anchor(gtk_window_ptr(&gw), edge, align);
}

/// Puts the island's window where it goes, in physical pixels: place and size
/// in one request.
///
/// `set_size` waits for GTK's next idle and `set_position` does not, so a window
/// on its way to being small was moved while it was still the panel. A window
/// manager that keeps part of every window on screen then held back the resting
/// bar by a tenth of the panel's height, and it hung above the bottom edge.
pub fn place(win: &Window, x: i32, y: i32, w: u32, h: u32) {
    if LAYER_SURFACE.load(Ordering::Relaxed) {
        return;
    }
    let island = win.clone();
    let _ = win.run_on_main_thread(move || {
        let Ok(gw) = island.gtk_window() else { return };
        let Some(surface) = gw.window() else { return };
        // Until it has been resizable once, the window manager holds it to the
        // panel's size: `set_resizable` is as late as `set_size`.
        let any = gtk::gdk::Geometry::new(0, 0, 0, 0, 0, 0, 0, 0, 0.0, 0.0, gtk::gdk::Gravity::NorthWest);
        surface.set_geometry_hints(&any, gtk::gdk::WindowHints::empty());
        let scale = gw.scale_factor().max(1);
        surface.move_resize(x / scale, y / scale, (w as i32 / scale).max(1), (h as i32 / scale).max(1));
    });
}

/// Puts a dropped island where it was dropped.
///
/// `set_position` is ignored on Wayland, so the way to place a layer surface
/// anywhere but an edge is to anchor it to the top-left corner and push it out
/// with margins. `x` and `y` are the window's origin inside the work area, in
/// logical pixels — the same two numbers `apply_geometry` hands to
/// `set_position` everywhere else.
///
/// The exclusive zone goes to 0: a floating island claims no screen edge, so it
/// must not make the compositor reserve one.
pub fn set_layer_free(win: &Window, x: f64, y: f64) {
    if !LAYER_SURFACE.load(Ordering::Relaxed) {
        return;
    }
    let Ok(gw) = win.gtk_window() else { return };
    anchor_free(gtk_window_ptr(&gw), x, y);
}

/// `set_layer_free`'s anchors, for any layer surface.
fn anchor_free(ptr: *mut gtk::ffi::GtkWindow, x: f64, y: f64) {
    unsafe {
        layer::gtk_layer_set_anchor(ptr, layer::EDGE_TOP, 1);
        layer::gtk_layer_set_anchor(ptr, layer::EDGE_LEFT, 1);
        layer::gtk_layer_set_anchor(ptr, layer::EDGE_BOTTOM, 0);
        layer::gtk_layer_set_anchor(ptr, layer::EDGE_RIGHT, 0);
        layer::gtk_layer_set_margin(ptr, layer::EDGE_LEFT, x.round() as c_int);
        layer::gtk_layer_set_margin(ptr, layer::EDGE_TOP, y.round() as c_int);
        layer::gtk_layer_set_exclusive_zone(ptr, 0);
    }
}

/// Stands a docked island against a side: anchored to that side and to the
/// top, pushed down to `y` — the window's top inside the work area, in logical
/// pixels, as `set_layer_free` takes it. A tab claims no edge of the screen, so
/// no exclusive zone either.
pub fn set_layer_side(win: &Window, side: Side, y: f64) {
    if !LAYER_SURFACE.load(Ordering::Relaxed) {
        return;
    }
    let Ok(gw) = win.gtk_window() else { return };
    anchor_side(gtk_window_ptr(&gw), side, y);
}

/// `set_layer_side`'s anchors, for any layer surface.
fn anchor_side(ptr: *mut gtk::ffi::GtkWindow, side: Side, y: f64) {
    let left = (side == Side::Left) as c_int;
    unsafe {
        layer::gtk_layer_set_anchor(ptr, layer::EDGE_TOP, 1);
        layer::gtk_layer_set_anchor(ptr, layer::EDGE_BOTTOM, 0);
        layer::gtk_layer_set_anchor(ptr, layer::EDGE_LEFT, left);
        layer::gtk_layer_set_anchor(ptr, layer::EDGE_RIGHT, 1 - left);
        layer::gtk_layer_set_margin(ptr, layer::EDGE_LEFT, 0);
        layer::gtk_layer_set_margin(ptr, layer::EDGE_RIGHT, 0);
        layer::gtk_layer_set_margin(ptr, layer::EDGE_TOP, y.round() as c_int);
        layer::gtk_layer_set_exclusive_zone(ptr, 0);
    }
}

/// Makes the surface the whole output, panels and all: what a carried island
/// is drawn on, in the output's own coordinates — the ones its zones are in.
pub fn set_layer_fill(win: &Window) {
    if !LAYER_SURFACE.load(Ordering::Relaxed) {
        return;
    }
    let Ok(gw) = win.gtk_window() else { return };
    let ptr = gtk_window_ptr(&gw);
    unsafe {
        for edge in [layer::EDGE_TOP, layer::EDGE_BOTTOM, layer::EDGE_LEFT, layer::EDGE_RIGHT] {
            layer::gtk_layer_set_anchor(ptr, edge, 1);
            layer::gtk_layer_set_margin(ptr, edge, 0);
        }
        // -1: over the panels as well, so the surface's 0,0 is the output's.
        layer::gtk_layer_set_exclusive_zone(ptr, -1);
    }
}

/// Puts the surface on the output with this logical geometry — GDK's, which is
/// what tao's monitor is divided down to.
///
/// Left to itself the compositor puts a layer surface on an output of its own
/// choosing, which need not be the display the island is placed for. Asked
/// only when the output changes: moving a mapped surface to another one is a
/// remap, and the remap is a fresh map WebKitGTK will not paint.
pub fn set_layer_monitor(win: &Window, logical: (i32, i32, i32, i32)) {
    if !LAYER_SURFACE.load(Ordering::Relaxed) {
        return;
    }
    if *LAYER_OUTPUT.lock().unwrap() == Some(logical) {
        return;
    }
    let Ok(gw) = win.gtk_window() else { return };
    let Some(monitor) = monitor_at(logical) else { return };
    *LAYER_OUTPUT.lock().unwrap() = Some(logical);
    if gw.is_mapped() {
        REPAINT_ON_MAP.store(true, Ordering::Relaxed);
    }
    unsafe { layer::gtk_layer_set_monitor(gtk_window_ptr(&gw), monitor.to_glib_none().0) };
}

/// GDK's monitor with this logical geometry — the output tao's display is.
fn monitor_at(logical: (i32, i32, i32, i32)) -> Option<gtk::gdk::Monitor> {
    let display = gtk::gdk::Display::default()?;
    (0..display.n_monitors()).filter_map(|i| display.monitor(i)).find(|m| {
        let g = m.geometry();
        (g.x(), g.y(), g.width(), g.height()) == logical
    })
}

// ── Resting copies ────────────────────────────────────────────────────────────
//
// The island on the displays it is not on (replicas.rs): each a layer surface
// of its own, on its own display's output for as long as it exists — a copy is
// for one display, and is destroyed rather than moved — and anchored the way
// the island anchors itself at the same spot. Main thread only, like every GTK
// call; replicas.rs runs them there.

/// The copies that became layer surfaces, by label. The rest are ordinary
/// windows, placed by their coordinates.
static REPLICA_LAYERS: Mutex<Vec<String>> = Mutex::new(Vec::new());

/// Makes a copy, just built and not yet shown, a layer surface on `output` —
/// the island's `make_non_activating`, with the output set once and before
/// the first map, since moving a mapped surface is a remap WebKitGTK will not
/// paint. Without layer-shell it stays an ordinary always-on-top window that
/// refuses focus, as the island does then, and the window manager places it.
pub fn make_replica_surface(win: &Window, output: (i32, i32, i32, i32)) {
    let Ok(gw) = win.gtk_window() else { return };
    let wanted = std::env::var("COUCOU_LAYER_SHELL").map(|v| v != "0").unwrap_or(true);
    let supported = unsafe { layer::gtk_layer_is_supported() } != 0;
    if !wanted || !supported || gw.is_realized() {
        gw.set_accept_focus(false);
        return;
    }
    // No client-side titlebar: see `make_non_activating`.
    gw.set_titlebar(None::<&gtk::Widget>);
    let ptr = gtk_window_ptr(&gw);
    unsafe {
        layer::gtk_layer_init_for_window(ptr);
        layer::gtk_layer_set_namespace(ptr, c"coucou-replica".as_ptr());
        layer::gtk_layer_set_layer(ptr, layer::LAYER_OVERLAY);
        layer::gtk_layer_set_keyboard_mode(ptr, layer::KEYBOARD_NONE);
    }
    if let Some(monitor) = monitor_at(output) {
        unsafe { layer::gtk_layer_set_monitor(ptr, monitor.to_glib_none().0) };
    }
    // WebKitGTK paints nothing in a freshly mapped layer surface until it has
    // been unmapped and mapped once (`make_non_activating`). A copy never
    // changes output, so its first map is the only one that needs it.
    let first = Rc::new(Cell::new(true));
    gw.connect_map_event(move |w, _| {
        if first.replace(false) {
            let w = w.clone();
            gtk::glib::idle_add_local_once(move || {
                w.hide();
                w.show_all();
            });
        }
        gtk::glib::Propagation::Proceed
    });
    REPLICA_LAYERS.lock().unwrap().push(win.label().to_string());
}

/// Anchors a copy at its spot, as `island::apply_geometry` anchors the island
/// there. A copy that is not a layer surface was placed by its coordinates.
pub fn place_replica(win: &Window, spot: Spot) {
    if !REPLICA_LAYERS.lock().unwrap().iter().any(|l| l == win.label()) {
        return;
    }
    let Ok(gw) = win.gtk_window() else { return };
    let ptr = gtk_window_ptr(&gw);
    match spot {
        Spot::Preset(edge, align) => anchor(ptr, edge, align),
        Spot::Free { x, y } => anchor_free(ptr, x, y),
        Spot::Side { side, y } => anchor_side(ptr, side, y),
    }
}

/// A copy destroyed: nothing is kept about it.
pub fn forget_replica(label: &str) {
    REPLICA_LAYERS.lock().unwrap().retain(|l| l != label);
}

// ── The app ring ──────────────────────────────────────────────────────────────
//
// Under Wayland the ring is a layer surface too (app_ring/input_linux.rs): the
// whole of an output, above everything, mapped only while a ring is up. The
// compositor says which output — the one the user is on — since nothing tells
// a program where the pointer is before it has a surface under it.

/// Whether this session's compositor has layer surfaces, and nobody asked for
/// them to be left alone.
static LAYER_SHELL: AtomicBool = AtomicBool::new(false);

/// Asks, once, whether windows can be layer surfaces here. On the main
/// thread, and before anything that depends on the answer: at launch the
/// ring's shortcut is set up before the island's window is touched, and the
/// ring's own thread asks from off the main one, where GTK must not be.
pub fn probe_layer_shell() {
    let wanted = std::env::var("COUCOU_LAYER_SHELL").map(|v| v != "0").unwrap_or(true);
    let supported = unsafe { layer::gtk_layer_is_supported() } != 0;
    LAYER_SHELL.store(wanted && supported, Ordering::Relaxed);
}

/// Whether windows here can be layer surfaces (`probe_layer_shell`).
pub fn has_layer_surfaces() -> bool {
    LAYER_SHELL.load(Ordering::Relaxed)
}

/// Makes the ring's window, just built and not yet shown, a layer surface that
/// fills its output. No keyboard until the ring asks for it
/// (`ring_takes_keyboard`): a surface that held it from the start would take
/// it from the user the moment it is first mapped.
pub fn make_ring_surface(win: &Window) -> bool {
    let Ok(gw) = win.gtk_window() else { return false };
    if !has_layer_surfaces() || gw.is_realized() {
        return false;
    }
    // No client-side titlebar: see `make_non_activating`.
    gw.set_titlebar(None::<&gtk::Widget>);
    let ptr = gtk_window_ptr(&gw);
    unsafe {
        layer::gtk_layer_init_for_window(ptr);
        layer::gtk_layer_set_namespace(ptr, c"coucou-ring".as_ptr());
        layer::gtk_layer_set_layer(ptr, layer::LAYER_OVERLAY);
        layer::gtk_layer_set_keyboard_mode(ptr, layer::KEYBOARD_NONE);
        for edge in [layer::EDGE_TOP, layer::EDGE_BOTTOM, layer::EDGE_LEFT, layer::EDGE_RIGHT] {
            layer::gtk_layer_set_anchor(ptr, edge, 1);
            layer::gtk_layer_set_margin(ptr, edge, 0);
        }
        // -1: over the panels as well, so the surface's 0,0 is the output's.
        layer::gtk_layer_set_exclusive_zone(ptr, -1);
    }
    // WebKitGTK paints nothing in a freshly mapped layer surface until it has
    // been unmapped and mapped once (`make_non_activating`). And GTK gives a
    // window the whole of itself as its input region each time it is mapped.
    let first = Rc::new(Cell::new(true));
    gw.connect_map_event(move |w, _| {
        apply_ring_input(w);
        if first.replace(false) {
            let w = w.clone();
            gtk::glib::idle_add_local_once(move || {
                w.hide();
                w.show_all();
                apply_ring_input(&w);
            });
        }
        gtk::glib::Propagation::Proceed
    });
    true
}

/// Whether the ring's surface takes the pointer. Not while it is only up to
/// get its page drawing (the controller's `prime`): a surface over the whole
/// screen that nobody can see must not be in anybody's way.
static RING_TAKES_POINTER: AtomicBool = AtomicBool::new(true);

fn apply_ring_input(gw: &impl IsA<gtk::Widget>) {
    let takes = RING_TAKES_POINTER.load(Ordering::Relaxed);
    apply_input_region(gw, if takes { None } else { Some((0.0, 0.0, 0.0, 0.0)) });
}

pub fn ring_takes_pointer(win: &Window, takes: bool) {
    RING_TAKES_POINTER.store(takes, Ordering::Relaxed);
    if let Ok(gw) = win.gtk_window() {
        apply_ring_input(&gw);
    }
}

/// Says where the pointer is over the ring's page, and how large the page
/// is: when the window comes up under the pointer, and as the pointer moves
/// over it.
///
/// Heard from GDK, not from the page, and only what the compositor itself
/// said. A window that comes back on screen is first handed a crossing GDK
/// makes up from the last position it knew, which the page then sees as a
/// `mousemove` like any other: a ring asked for with the pointer somewhere
/// new opened where the pointer had been the time before. The made-up one
/// carries no time, and is left alone.
///
/// The compositor's own word that the pointer is over the window again never
/// arrives as an event, though: GDK already believes the pointer is there —
/// nobody told it otherwise when the surface went away — and passes nothing
/// on. So each time the window comes up, the pointer is asked for once the
/// window has been drawn, which is what puts its surface on the screen, and
/// after a round trip to the compositor, which is what brings its answer.
pub fn watch_ring_pointer(win: &WebviewWindow, said: impl Fn(f64, f64, f64, f64) + Send + 'static) {
    let _ = win.with_webview(move |webview| {
        let view = webview.inner();
        let said = Rc::new(said);

        let entered = said.clone();
        view.connect_enter_notify_event(move |w, event| {
            if event.time() != 0 {
                let (x, y) = event.position();
                entered(x, y, w.allocated_width() as f64, w.allocated_height() as f64);
            }
            gtk::glib::Propagation::Proceed
        });
        let moved = said.clone();
        view.connect_motion_notify_event(move |w, event| {
            let (x, y) = event.position();
            moved(x, y, w.allocated_width() as f64, w.allocated_height() as f64);
            gtk::glib::Propagation::Proceed
        });

        let Some(top) = view.toplevel() else { return };
        // Set by each map, taken by the first frame painted after it.
        let fresh = Rc::new(Cell::new(false));
        let mapped = fresh.clone();
        top.connect_map_event(move |_, _| {
            mapped.set(true);
            gtk::glib::Propagation::Proceed
        });
        let page = view.clone();
        top.connect_realize(move |top| {
            let Some(clock) = top.window().and_then(|w| w.frame_clock()) else { return };
            let fresh = fresh.clone();
            let page = page.clone();
            let said = said.clone();
            clock.connect_after_paint(move |_| {
                if !fresh.replace(false) {
                    return;
                }
                let page = page.clone();
                let said = said.clone();
                // A compositor that answers a moment after it maps the
                // surface, rather than as it does, still answers by then.
                gtk::glib::timeout_add_local_once(std::time::Duration::from_millis(25), move || {
                    let Some(window) = page.window() else { return };
                    let display = window.display();
                    display.sync();
                    let Some(pointer) = display.default_seat().and_then(|seat| seat.pointer()) else { return };
                    let (_, x, y, _) = window.device_position_double(&pointer);
                    let (width, height) = (page.allocated_width() as f64, page.allocated_height() as f64);
                    if (0.0..=width).contains(&x) && (0.0..=height).contains(&y) {
                        said(x, y, width, height);
                    }
                });
            });
        });
    });
}

/// The ring takes the keyboard, or gives it back: all of it while it has it,
/// as a menu does, so that typing narrows the ring whatever was in front.
pub fn ring_takes_keyboard(win: &Window, takes: bool) {
    if !has_layer_surfaces() {
        return;
    }
    let Ok(gw) = win.gtk_window() else { return };
    gw.set_accept_focus(takes);
    let mode = if takes { layer::KEYBOARD_EXCLUSIVE } else { layer::KEYBOARD_NONE };
    unsafe { layer::gtk_layer_set_keyboard_mode(gtk_window_ptr(&gw), mode) };
}

/// Temporarily allow keyboard focus so a text field inside the island can be
/// typed in.
pub fn set_activating(win: &Window, activating: bool) {
    let Ok(gw) = win.gtk_window() else { return };
    // The island is created `focusable: false` (tauri.linux.conf.json), so GTK
    // refuses focus until we say otherwise — on a layer surface too.
    gw.set_accept_focus(activating);
    if LAYER_SURFACE.load(Ordering::Relaxed) {
        let mode = if activating { layer::KEYBOARD_ON_DEMAND } else { layer::KEYBOARD_NONE };
        unsafe { layer::gtk_layer_set_keyboard_mode(gtk_window_ptr(&gw), mode) };
    }
}

// ── Keeping the island where it belongs ───────────────────────────────────────
//
// Nothing to do here. A layer-shell surface in `LAYER_OVERLAY` is above every
// ordinary window by the compositor's own rules, and it belongs to an output
// rather than to a workspace, so neither the stacking order nor a workspace
// switch can take Mochi away. Windows has no such promise and has to put the
// island back by hand; these exist so that the poll can call them without
// knowing which platform it is on.

/// No foreground-window handle to watch, and nothing that would need one.
pub fn foreground_window() -> isize {
    0
}

/// The window manager gives the keyboard back itself when a page's window
/// goes; there is no handle to give it to.
pub fn takes_foreground_back(_win: &Window, _window: isize) -> bool {
    false
}

pub fn give_foreground(_win: &Window, _window: isize) -> bool {
    false
}

/// The compositor keeps an overlay surface on top; there is nothing to re-assert.
pub fn reassert_above(_win: &Window) {}

/// A layer surface is already on every workspace.
pub fn follow_virtual_desktop(_win: &Window) {}

/// No flag to have been left set: click-through here is the input region, and
/// `refresh_click_through` sets it from the size the window was given.
pub fn is_click_through(_win: &Window) -> Option<bool> {
    None
}

/// Only this rectangle (window-logical pixels) takes the mouse; `None` means
/// the whole window does. Everything outside goes to the window underneath.
pub fn set_input_region(win: &Window, rect: Region) {
    *INPUT_REGION.lock().unwrap() = rect;
    let Ok(gw) = win.gtk_window() else { return };
    apply_input_region(&gw, rect);
}

fn apply_input_region(gw: &impl IsA<gtk::Widget>, rect: Region) {
    match rect {
        None => gw.input_shape_combine_region(None),
        Some((x, y, w, h)) => {
            let Some(gdk_window) = gw.window() else { return };
            let region = gtk::cairo::Region::create_rectangle(&gtk::cairo::RectangleInt::new(
                x.floor() as i32,
                y.floor() as i32,
                w.ceil().max(0.0) as i32,
                h.ceil().max(0.0) as i32,
            ));
            gdk_window.input_shape_combine_region(&region, 0, 0);
        }
    }
}

// ── Pages ─────────────────────────────────────────────────────────────────────
//
// Here a page is a window of its own, glued over the island's card (web.rs):
// Tauri packs a window's child webviews into its GtkBox, so one cannot be put
// over the card. Most of what Windows does through WebView2 has no WebKitGTK
// counterpart and is a no-op; what the page window does need is below.
//
// WebKit is reached through `webkit2gtk`, at the version wry is built on.
// `WebViewExt::settings` is named in full wherever it is used: gtk's
// `WidgetExt::settings` is in scope too, and a WebKitWebView is a widget.

/// Whether the island is the window the keyboard goes to.
pub fn is_foreground(win: &Window) -> bool {
    win.is_focused().unwrap_or(false)
}

/// A page is a window of its own here (web.rs's glued host), not a child of
/// the island's: the island's focus is never in one.
pub fn page_has_focus(_win: &Window, _label: &str) -> bool {
    false
}

/// Reports what a page window's WebKit does, as `Signal`s: each load as it
/// starts, as its document arrives and as it ends — with the main resource's
/// HTTP status, and WebKit's error under the WebView2 name the island already
/// has words for. WebKit numbers no load, so each one it starts gets the next
/// number here. The title comes from the builder's callback (web.rs).
///
/// WebKit's own page for a failure is never loaded: the island shows its own
/// words instead, as it does over WebView2.
///
/// No script dialog is ever shown, as a WKWebView with no UI delegate shows
/// none: alert, confirm and prompt are dismissed, and "Leave site?" is
/// answered yes — the host blanking a page that guards a draft must not stop
/// on a question nobody asked for.
pub fn page_hooks(page: &Webview, signal: impl Fn(Signal) + Send + 'static) {
    let _ = page.with_webview(move |webview| {
        let view = webview.inner();
        let signal: Rc<dyn Fn(Signal)> = Rc::new(signal);
        // The load under way, and how it failed if it did: load-failed comes
        // just before its FINISHED.
        let nav = Rc::new(Cell::new(0u64));
        let failure: Rc<Cell<Option<i32>>> = Rc::new(Cell::new(None));

        let (on, id, failed) = (signal.clone(), nav.clone(), failure.clone());
        view.connect_load_changed(move |view, event| match event {
            LoadEvent::Started => {
                id.set(id.get() + 1);
                failed.set(None);
                let url = view.uri().map(|u| u.to_string()).unwrap_or_default();
                // WebKit reports a redirect apart (Redirected), never as a
                // load starting.
                on(Signal::Started {
                    id: id.get(),
                    url,
                    by_user: false,
                    redirected: false,
                    cancelled: false,
                });
            }
            LoadEvent::Committed => {
                if let Some(url) = view.uri() {
                    on(Signal::Source(url.to_string()));
                }
                on(Signal::Content { id: id.get(), error_page: false });
            }
            LoadEvent::Finished => {
                let error = failed.take();
                // A failed load's resource, if any, is the page before it.
                let status = match error {
                    Some(_) => 0,
                    None => view
                        .main_resource()
                        .and_then(|resource| resource.response())
                        .map_or(0, |response| response.status_code()),
                };
                if let Some(url) = view.uri() {
                    on(Signal::Source(url.to_string()));
                }
                on(Signal::Finished {
                    id: id.get(),
                    success: error.is_none(),
                    status: status.min(u32::from(u16::MAX)) as u16,
                    error: error.unwrap_or(0),
                });
            }
            _ => {}
        });

        view.connect_load_failed(move |_, _, _, error| {
            failure.set(Some(web_error_status(error)));
            // Handled: no error page of WebKit's goes up over the island.
            true
        });

        view.connect_script_dialog(|_, dialog| {
            if matches!(dialog.dialog_type(), ScriptDialogType::BeforeUnloadConfirm) {
                dialog.confirm_set_confirmed(true);
            }
            // Handled, unanswered otherwise: dismissed.
            true
        });
    });
}

/// The WebView2 web error status a WebKitGTK load failure stands for, by the
/// error's domain and code, so it reaches the island as the same words.
fn web_error_status(error: &gtk::glib::Error) -> i32 {
    use gtk::gio::{IOErrorEnum, ResolverError, TlsError};
    use webkit2gtk::{NetworkError, PolicyError};
    let name = if error.matches(NetworkError::Cancelled)
        || error.matches(IOErrorEnum::Cancelled)
        // A response turned into a download, or refused by the policy.
        || error.matches(PolicyError::FrameLoadInterruptedByPolicyChange)
    {
        "OperationCanceled"
    } else if error.is::<ResolverError>() {
        "HostNameNotResolved"
    } else if error.is::<TlsError>() {
        "CertificateIsInvalid"
    } else {
        match error.kind::<IOErrorEnum>() {
            Some(IOErrorEnum::TimedOut) => "Timeout",
            Some(IOErrorEnum::HostNotFound) => "HostNameNotResolved",
            Some(IOErrorEnum::ConnectionRefused) => "CannotConnect",
            Some(IOErrorEnum::HostUnreachable) => "ServerUnreachable",
            Some(IOErrorEnum::NetworkUnreachable | IOErrorEnum::NotConnected) => "Disconnected",
            // G_IO_ERROR_CONNECTION_CLOSED is G_IO_ERROR_BROKEN_PIPE.
            Some(IOErrorEnum::BrokenPipe) => "ConnectionAborted",
            _ => "Unknown",
        }
    };
    page_model::web_error_code(name)
}

/// No browser keys and no swipe navigation to turn off here. Element
/// fullscreen is, as WKWebView keeps it off: the page's window would go
/// fullscreen with it (web.rs keeps the API off in every frame as well).
pub fn page_settings(page: &Webview, _swipe: bool, _browser_keys: bool) {
    let _ = page.with_webview(|webview| {
        if let Some(settings) = WebViewExt::settings(&webview.inner()) {
            settings.set_enable_fullscreen(false);
        }
    });
}

/// WebKitGTK has no way to pause a hidden page from here; it is muted, and
/// WebKit throttles a page whose window is hidden.
pub fn page_suspend(_page: &Webview) {}

pub fn page_resume(_page: &Webview) {}

/// No per-page colour scheme in WebKitGTK: the page follows the desktop's.
pub fn page_force_dark(_page: &Webview) {}

/// A window of its own: square corners.
pub fn page_clip(_page: &Webview, _w: i32, _h: i32, _ellipse: i32) {}

/// No drop target of the island's to keep apart from the page's.
pub fn page_register(_page: &Webview) {}

pub fn page_forget(_label: &str) {}

/// WebKitGTK's own clear, as Tauri makes it.
pub fn clear_profile_and_wait(page: &Webview, _timeout: std::time::Duration) -> bool {
    page.clear_all_browsing_data().is_ok()
}

/// The page's own window moved with it; there is nothing to tell.
pub fn notify_webview_moved(_webview: &Webview) {}

/// No way to reset a WebKitGTK history from here; the back button is never
/// offered on this platform (canGoBack stays false), and that is the answer.
pub fn page_reset_history(_page: &Webview, then: impl FnOnce(bool) + Send + 'static) {
    then(false);
}

/// Silences a page that is out of sight: WebKitGTK's `is-muted` (2.30 and up).
pub fn page_set_muted(page: &Webview, muted: bool) {
    let _ = page.with_webview(move |webview| {
        let view = webview.inner();
        // `set_property` panics on a property this WebKit does not have.
        if view.find_property("is-muted").is_some() {
            view.set_property("is-muted", muted);
        }
    });
}

/// The site's back button.
pub fn page_go_back(page: &Webview) {
    let _ = page.eval("history.back()");
}

/// Escape inside a page window is the island's own Escape. Caught on the
/// window, ahead of WebKit, the way the Mac's key monitor takes it.
pub fn page_watch_escape(win: &WebviewWindow, on_escape: impl Fn() + Send + 'static) {
    let Ok(gw) = win.gtk_window() else { return };
    let _ = gw.connect_key_press_event(move |_, event| {
        if event.keyval() == gtk::gdk::keys::constants::Escape {
            on_escape();
            return gtk::glib::Propagation::Stop;
        }
        gtk::glib::Propagation::Proceed
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_private_directory_of_ours_can_hold_the_relay_socket() {
        let base = std::env::temp_dir().join(format!("coucou-rt-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&base);
        let dir = base.join("runtime");
        std::fs::create_dir_all(&dir).unwrap();
        let set = |mode| std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(mode)).unwrap();

        set(0o700);
        assert!(is_private_dir(&dir));

        // Readable or reachable by group or others: no.
        for open in [0o750, 0o705, 0o755, 0o777, 0o1777] {
            set(open);
            assert!(!is_private_dir(&dir), "{open:o} must be refused");
        }

        // A symlink to a private directory: no, the link itself is what we got.
        set(0o700);
        let link = base.join("link");
        std::os::unix::fs::symlink(&dir, &link).unwrap();
        assert!(!is_private_dir(&link));

        // Missing: no.
        assert!(!is_private_dir(&base.join("missing")));

        let _ = std::fs::remove_dir_all(&base);
    }

    #[test]
    fn private_dirs_are_closed_to_everyone_else() {
        use std::os::unix::fs::MetadataExt;
        let dir = std::env::temp_dir().join(format!("coucou-priv-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o755)).unwrap();
        ensure_private_dir(&dir).unwrap();
        assert_eq!(std::fs::metadata(&dir).unwrap().mode() & 0o777, 0o700);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
