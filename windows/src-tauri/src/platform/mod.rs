// Everything that differs between operating systems, behind one set of names.
//
// The rest of the app calls `platform::…` and never touches Win32 or a Linux
// API directly. Each OS file exposes the same functions; the compiler picks one.

use std::path::PathBuf;

#[cfg(windows)]
mod windows;
#[cfg(windows)]
pub use self::windows::*;

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "linux")]
pub use self::linux::*;

/// Wall-clock time in the user's time zone, for log lines and backup names.
pub struct LocalTime {
    pub year: u32,
    pub month: u32,
    pub day: u32,
    pub hour: u32,
    pub minute: u32,
    pub second: u32,
}

/// The user's home directory, where `.claude/settings.json` lives.
pub fn home_dir() -> PathBuf {
    std::env::var_os(HOME_VAR)
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."))
}

/// What the OS calls one active monitor, for telling it from the others across
/// reboots and reconnects — monitors.rs keys it. Windows reads it from the
/// display configuration; Linux has GDK's name for the output, which tao hands
/// over itself, and returns none of these.
#[cfg_attr(target_os = "linux", allow(dead_code))]
pub struct MonitorIdentity {
    /// The GDI device name, `\\.\DISPLAY1`: what tao's `Monitor::name()` says,
    /// and so what ties this to the monitor tao reports. It is handed out
    /// afresh as monitors come and go, so it is never what is stored.
    pub gdi_name: String,
    /// The monitor's device path, which names the monitor and the connector it
    /// is on, and outlives a reboot: what the key is made from.
    pub device_path: String,
    /// What the monitor calls itself, from its EDID — "DELL U2720Q". Empty for
    /// many built-in panels.
    pub friendly: String,
}
