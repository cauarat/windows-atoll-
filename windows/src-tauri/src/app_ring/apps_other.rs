//! The apps on the ring, where nothing lists them yet (Linux: the desktop's
//! own launcher entries and windows come with its input). The ring there
//! holds the file manager, the bin, Notchy and the mascots.

use super::items::{PinnedApp, RunningApp};
use crate::platform;

pub fn app_id(path: &str) -> String {
    path.to_string()
}

pub fn init_thread() {}

pub fn pinned() -> Vec<PinnedApp> {
    Vec::new()
}

pub fn running() -> Vec<RunningApp> {
    Vec::new()
}

pub fn describe(_path: &str) -> Option<(String, String, String)> {
    None
}

pub fn icon(_path: &str) -> Option<String> {
    None
}

pub fn bin_icon() -> Option<String> {
    None
}

pub fn own_icon() -> Option<String> {
    None
}

pub fn activate(_id: &str, path: Option<&str>) {
    if let Some(path) = path.filter(|p| !p.is_empty()) {
        platform::open_application(std::path::Path::new(path));
    }
}

pub fn previous_app() {}

pub fn minimize(_id: &str) {}

pub fn quit(_id: &str) {}

pub fn reveal(path: &str) {
    platform::reveal_folder(path);
}
