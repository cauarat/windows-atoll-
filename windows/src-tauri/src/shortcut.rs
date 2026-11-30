// The global shortcuts: the one that closes the island, and the one that is
// held to open the app ring.
//
// Registered here rather than from the page: the island is a non-activating
// window, so a keydown listener in it never hears a key while another app has
// the keyboard, which is the whole time a message is on screen. A registration
// made from JavaScript would also need a capability and would die with the
// window that made it. Rust holds it for the life of the app and sends the
// island an event, the way the tray does.
//
// The Mac does the same with Carbon's RegisterEventHotKey (CloseHotKey.swift).

use std::sync::Mutex;

use tauri::{AppHandle, Emitter, Manager};
use tauri_plugin_global_shortcut::{GlobalShortcutExt, Shortcut, ShortcutState};

use crate::island::WINDOW_LABEL;
use crate::settings::Settings;

/// Why the last registration failed, for the settings window to say so. None
/// when it took, or when nothing was asked for.
#[derive(Default)]
pub struct ShortcutStatus(Mutex<Option<String>>);

/// The same for the app ring's shortcut.
#[derive(Default)]
pub struct RingShortcutStatus(Mutex<Option<String>>);

/// Drops whatever is registered and registers the shortcut `settings` asks for.
///
/// Off with the master switch too: an app that is off has no island to close,
/// and has no business holding keys other apps could use.
pub fn apply(app: &AppHandle, settings: &Settings) {
    // Everything goes first: both are registered again from what is asked
    // for now, and neither may be left behind by the other.
    if let Err(err) = app.global_shortcut().unregister_all() {
        eprintln!("[coucou] shortcuts: {err}");
    }
    let result = register(app, settings);
    if let Err(err) = &result {
        eprintln!("[coucou] close shortcut: {err}");
    }
    if let Some(status) = app.try_state::<ShortcutStatus>() {
        *status.0.lock().unwrap() = result.err();
    }
    let ring = register_ring(app, settings);
    if let Err(err) = &ring {
        eprintln!("[coucou] app ring shortcut: {err}");
    }
    if let Some(status) = app.try_state::<RingShortcutStatus>() {
        *status.0.lock().unwrap() = ring.err();
    }
}

/// The app ring's shortcut: held, the ring is up; let go, what is aimed at is
/// chosen — the Mac's ⌥Space. The plugin says when it goes down and when it
/// comes up, which is all the ring's controller needs to hear.
fn register_ring(app: &AppHandle, settings: &Settings) -> Result<(), String> {
    use crate::app_ring::controller::{self, Message};
    use crate::app_ring::gesture::Source;

    let ring = &settings.app_ring;
    let wanted = settings.enabled && ring.enabled && ring.shortcut_enabled;
    if controller::desktop_owns_shortcut() {
        // Wayland: no program registers a key there. The desktop binds the
        // shortcut and says when it is pressed (app_ring/portal_linux.rs);
        // what is stored here is only what the ring would like it to be.
        controller::ask_desktop_for_shortcut(wanted.then_some(ring.shortcut.as_str()));
        return Ok(());
    }
    controller::set_shortcut(None);
    if !wanted {
        return Ok(());
    }
    let shortcut: Shortcut = ring.shortcut.parse().map_err(|e| format!("{e}"))?;
    app.global_shortcut()
        .on_shortcut(shortcut, |_app, _shortcut, event| {
            // The ring's own account of where the pointer is: on Linux the
            // platform layer has none, and the shortcut opened nothing.
            let Some((x, y)) = controller::pointer() else { return };
            let down = event.state() == ShortcutState::Pressed;
            controller::send(Message::Trigger { source: Source::Shortcut, down, x, y, t: controller::now() });
        })
        .map_err(|e| e.to_string())?;
    controller::set_shortcut(Some(&ring.shortcut));
    Ok(())
}

fn register(app: &AppHandle, settings: &Settings) -> Result<(), String> {
    let shortcuts = app.global_shortcut();
    if !settings.enabled || !settings.close_shortcut_enabled {
        return Ok(());
    }
    let shortcut: Shortcut = settings
        .close_shortcut
        .parse()
        .map_err(|e| format!("{e}"))?;
    shortcuts
        .on_shortcut(shortcut, |app, _shortcut, event| {
            if event.state() == ShortcutState::Pressed {
                let _ = app.emit_to(WINDOW_LABEL, "close-shortcut", ());
            }
        })
        .map_err(|e| e.to_string())
}

/// The reason the close shortcut is not registered, if it was asked for and the
/// system refused it — taken by another app, or (on Wayland) not something an
/// app may register at all.
#[tauri::command]
pub fn close_shortcut_error(status: tauri::State<ShortcutStatus>) -> Option<String> {
    status.0.lock().unwrap().clone()
}

/// The same for the app ring's shortcut.
#[tauri::command]
pub fn ring_shortcut_error(status: tauri::State<RingShortcutStatus>) -> Option<String> {
    status.0.lock().unwrap().clone()
}
