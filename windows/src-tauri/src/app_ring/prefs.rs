//! Every setting of the app ring — `AppRingPreferences.swift`, as one object
//! in settings.json (`appRing`), named as the page names it
//! (windows/src/core/appRing/catalog.ts, `AppRingSettings`).
//!
//! A field missing from an older settings.json takes the default here, which
//! is the Mac's (`AppRingCatalog.Defaults`).

use serde::{Deserialize, Serialize};

use super::items::Options;

/// An app the user kept on the ring with "Keep in Ring".
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RingPin {
    pub id: String,
    #[serde(default)]
    pub path: Option<String>,
    #[serde(default)]
    pub title: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct RingSettings {
    pub enabled: bool,
    /// The middle button opens the ring.
    pub middle_button: bool,
    /// The apps that keep their middle click: the trigger is let through to
    /// whichever of them is under the pointer. Kept with their names, for
    /// Settings to list them.
    pub pass_through: Vec<RingPin>,
    /// A side button that opens it too: "off", "back" or "forward".
    pub side_button: String,
    pub shortcut_enabled: bool,
    /// Held to open the ring, let go to choose.
    pub shortcut: String,
    /// A second press where the first was goes back to the previous app.
    pub double_press: bool,
    /// The taskbar's apps — the Dock's, on the Mac.
    pub show_dock: bool,
    pub show_other_apps: bool,
    pub show_trash: bool,
    pub show_notchy: bool,
    /// The Clipboard Manager as a slot of its own, beside Notchy.
    pub show_clipboard: bool,
    pub show_mascots: bool,
    /// Each open app's window count on its icon, and its windows fanned out
    /// when the pointer rests on it.
    pub show_windows: bool,
    pub pinned: Vec<RingPin>,
    /// Ids of what the user removed from the ring.
    pub hidden: Vec<String>,
    pub notchy_actions: Vec<String>,
    /// "auto", "glass" or "outline".
    pub look: String,
    /// "system", or one of the catalogue's colours by name.
    pub accent: String,
}

/// Alt+Space is the Mac's default and is Windows's own window menu, so the
/// default here adds Control: a platform-forced difference (docs/parity).
pub const DEFAULT_SHORTCUT: &str = "Ctrl+Alt+Space";

impl Default for RingSettings {
    fn default() -> Self {
        RingSettings {
            enabled: false,
            middle_button: true,
            pass_through: Vec::new(),
            side_button: "off".to_string(),
            shortcut_enabled: true,
            shortcut: DEFAULT_SHORTCUT.to_string(),
            double_press: super::catalog::DEFAULT_DOUBLE_PRESS,
            show_dock: true,
            show_other_apps: true,
            show_trash: true,
            show_notchy: true,
            show_clipboard: true,
            show_mascots: true,
            show_windows: true,
            pinned: Vec::new(),
            hidden: Vec::new(),
            notchy_actions: super::actions::DEFAULTS.iter().map(|a| a.to_string()).collect(),
            look: "auto".to_string(),
            accent: "system".to_string(),
        }
    }
}

impl RingSettings {
    /// The side button as the hook counts them: 0 for none, 1 for back
    /// (XBUTTON1), 2 for forward.
    pub fn side(&self) -> u8 {
        match self.side_button.as_str() {
            "back" => 1,
            "forward" => 2,
            _ => 0,
        }
    }

    pub fn options(&self) -> Options {
        Options {
            show_dock: self.show_dock,
            show_other_apps: self.show_other_apps,
            // The taskbar keeps no folders.
            show_dock_folders: false,
            show_trash: self.show_trash,
            show_notchy: self.show_notchy,
            show_clipboard: self.show_clipboard,
            show_mascots: self.show_mascots,
        }
    }

    /// "glass" or "outline": Automatic is glass here, and Liquid Glass is the Mac's.
    pub fn look(&self) -> &'static str {
        if self.look == "outline" {
            "outline"
        } else {
            "glass"
        }
    }

    /// The accent as a hex, or None for the system's own (`AppRingAccent`).
    pub fn accent_hex(&self) -> Option<&'static str> {
        Some(match self.accent.as_str() {
            "blue" => "#0A84FF",
            "purple" => "#BF5AF2",
            "pink" => "#FF375F",
            "orange" => "#FF9F0A",
            "green" => "#30D158",
            "graphite" => "#8E8E93",
            _ => return None,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TABLE: &str = include_str!("../../../../tests/fixtures/app-ring/catalog.tsv");

    /// The accents are the Mac's, name for name.
    #[test]
    fn the_accents_are_the_macs() {
        let mut seen = 0;
        for row in TABLE.lines() {
            let Some((name, value)) = row.split_once('\t') else { continue };
            let Some(accent) = name.strip_prefix("accent.") else { continue };
            let settings = RingSettings { accent: accent.to_string(), ..Default::default() };
            assert_eq!(settings.accent_hex().unwrap_or("system"), value, "{accent}");
            seen += 1;
        }
        assert_eq!(seen, 7);
    }

    /// A settings.json from before the ring, or with half of it, starts where
    /// a fresh install does for what is missing.
    #[test]
    fn what_is_missing_takes_the_default() {
        let fresh: RingSettings = serde_json::from_str("{}").unwrap();
        assert_eq!(fresh, RingSettings::default());
        assert!(!fresh.enabled && fresh.middle_button && fresh.double_press && fresh.show_mascots);
        assert_eq!((fresh.side(), fresh.look()), (0, "glass"));

        let some: RingSettings = serde_json::from_str(r#"{"enabled":true,"sideButton":"forward","look":"outline"}"#).unwrap();
        assert!(some.enabled && some.middle_button);
        assert_eq!((some.side(), some.look()), (2, "outline"));
        assert_eq!(some.notchy_actions.len(), 6);
        assert!(!some.options().show_dock_folders && some.options().show_trash);
    }
}
