//! The app ring (the "Radial menu"): the Dock in a ring around the pointer —
//! NotchBuddy/Sources/App/Radial/ on the Mac.
//!
//! The rules first: the numbers, where each slot sits, what a press, a move
//! and a release mean, the keyboard, and what stands on the ring in which
//! order. They are the part muscle memory depends on, so each is held to the
//! Mac's own answers through tests/fixtures/app-ring/.
//!
//! On top of them `engine` is the Mac's controller without its window: it
//! decides everything and asks a `Host` for the machine around it. `protocol`
//! is what it tells the page that draws.
//!
//! `controller` is that host on a real machine: a thread, a window, and
//! `input`, which is what listens on each system.
//!
//! Much of it waits for what stands on it — the apps, the fans — hence the
//! allowance, which goes as they arrive.
#![allow(dead_code)]

pub mod actions;
#[cfg_attr(windows, path = "apps_windows.rs")]
#[cfg_attr(target_os = "linux", path = "apps_linux.rs")]
mod apps;
#[cfg(target_os = "linux")]
#[path = "badges_linux.rs"]
mod badges;
pub mod catalog;
pub mod controller;
pub mod engine;
pub mod fans;
pub mod geometry;
pub mod gesture;
#[cfg_attr(windows, path = "input_windows.rs")]
#[cfg_attr(target_os = "linux", path = "input_linux.rs")]
mod input;
pub mod items;
pub mod navigator;
pub mod phrases;
#[cfg(target_os = "linux")]
#[path = "portal_linux.rs"]
mod portal;
pub mod prefs;
pub mod protocol;
pub mod windows;
