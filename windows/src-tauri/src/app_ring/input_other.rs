//! What the ring hears where nothing listens for it yet (Linux: X11 and
//! Wayland each get an input of their own). The ring can still be opened by
//! the debug preview and clicked on its own page.

use super::gesture::Source;
use crate::platform;

pub const HOME_TITLE: &str = "Files";

pub fn home_path() -> String {
    String::new()
}

pub fn open_bin() {
    platform::open_url("trash:///");
}

pub fn beep() {}

pub fn cursor() -> Option<(f64, f64)> {
    platform::cursor_physical()
}

pub fn above(win: &tauri::WebviewWindow) {
    platform::reassert_above(&win.as_ref().window());
}

pub fn listen(_middle: bool, _side: u8) {}

pub fn set_shortcut(_accelerator: Option<&str>) {}

pub fn pass_through(_ids: Vec<String>) {}

pub fn keys(_on: bool) {}

pub fn trigger_down(_source: Source) -> bool {
    true
}
