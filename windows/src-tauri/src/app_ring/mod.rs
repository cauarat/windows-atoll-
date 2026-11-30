//! The app ring (the "Radial menu"): the Dock in a ring around the pointer —
//! NotchBuddy/Sources/App/Radial/ on the Mac.
//!
//! So far the rules only, with no window and nothing listening: the numbers,
//! where each slot sits, what a press, a move and a release mean, the
//! keyboard, and what stands on the ring in which order. They are the part
//! muscle memory depends on, so each is held to the Mac's own answers through
//! tests/fixtures/app-ring/ before anything is built on them.
//!
//! Nothing calls them yet, hence the allowance: it goes with the controller.
#![allow(dead_code)]

pub mod catalog;
pub mod geometry;
pub mod gesture;
pub mod items;
pub mod navigator;
