//! What the controller tells the ring's page: the Rust half of
//! windows/src/core/appRing/protocol.ts, field for field.
//!
//! One controller owns the gesture and decides everything; the page only
//! draws what it is told. A snapshot when the ring opens, a patch for each
//! change after it.

use serde::Serialize;

use super::items::Kind;

#[derive(Clone, Copy, PartialEq, Eq, Debug, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum RingKind {
    App,
    Folder,
    Trash,
    Notchy,
    Clipboard,
    Mascot,
    More,
}

impl From<Kind> for RingKind {
    fn from(kind: Kind) -> RingKind {
        match kind {
            Kind::App => RingKind::App,
            Kind::Folder => RingKind::Folder,
            Kind::Trash => RingKind::Trash,
            Kind::Notchy => RingKind::Notchy,
            Kind::Clipboard => RingKind::Clipboard,
            Kind::Mascot => RingKind::Mascot,
            Kind::More => RingKind::More,
        }
    }
}

/// One slot of the ring.
#[derive(Clone, PartialEq, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RingSlot {
    pub id: String,
    pub kind: RingKind,
    /// In the user's language already, except "+n".
    pub title: String,
    /// The icon, as an image address; None for what the page draws itself.
    pub icon: Option<String>,
    pub running: bool,
    pub frontmost: bool,
    /// For "+n": how many it stands for.
    pub count: usize,
    /// For a mascot: its pill's id.
    pub pill: Option<String>,
    /// Typing has narrowed the ring past this one.
    pub dimmed: bool,
    /// How many windows the app has, as its icon says it; None without any.
    pub badge: Option<String>,
    /// The app's own badge — its notifications — red on the icon's top right.
    pub notification: Option<String>,
}

/// One button of a fan.
#[derive(Clone, PartialEq, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RingFanItem {
    pub id: String,
    /// An English catalogue key when `translatable`, a name otherwise.
    pub title: String,
    pub translatable: bool,
    /// The Mac's SF Symbol name, which the page draws.
    pub symbol: Option<String>,
    /// An image instead: an app behind "+n", a person's picture.
    pub icon: Option<String>,
    pub available: bool,
    /// A person without a picture: their initials on `accent`.
    pub initials: Option<String>,
    pub accent: Option<String>,
    /// One of an app's windows.
    pub window: Option<RingWindow>,
    /// A phrase of the Memory: a pill with its name on it, not a disc.
    pub phrase: Option<RingPhrase>,
}

/// A phrase's pill on the Clipboard's fan.
#[derive(Clone, PartialEq, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RingPhrase {
    /// Its nickname, or its initials.
    pub label: String,
    /// The pill's, CSS pixels: the same for every phrase of the fan. The
    /// page draws it this wide because this is what the pointer is held to.
    pub width: f64,
}

/// A window on its app's fan.
#[derive(Clone, PartialEq, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RingWindow {
    pub minimized: bool,
    /// Its picture, as an image address, once it has been taken; until
    /// then, and where none can be, a card with its title.
    pub preview: Option<String>,
}

#[derive(Clone, Copy, PartialEq, Debug, Serialize)]
pub struct RingRect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

/// Where an app's windows go: a column of cards beside the ring.
#[derive(Clone, PartialEq, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RingWindowLayout {
    /// The column, from the ring's centre.
    pub frame: RingRect,
    /// How many cards show at once, which side of the ring it is on, and how
    /// far down it is scrolled.
    pub rows: usize,
    pub on_right: bool,
    pub scroll: usize,
}

#[derive(Clone, PartialEq, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RingFan {
    pub slot: usize,
    pub items: Vec<RingFanItem>,
    pub target: Option<usize>,
    /// For an app's windows, where they go; None for a fan of buttons.
    pub layout: Option<RingWindowLayout>,
}

/// A line in the centre: a catalogue key, or words that are already the user's.
#[derive(Clone, PartialEq, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RingLine {
    pub text: String,
    pub translatable: bool,
}

#[derive(Clone, Copy, PartialEq, Debug, Serialize)]
pub struct RingPoint {
    pub x: f64,
    pub y: f64,
}

/// Everything the ring is, when it opens.
#[derive(Clone, PartialEq, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RingSnapshot {
    /// Counts up with every opening, so the page can say which one it painted.
    pub seq: u64,
    pub slots: Vec<Option<RingSlot>>,
    /// How many slots the end group holds, for the separator.
    pub end_count: usize,
    /// The ring's centre in the window, CSS pixels from its top left.
    pub center: RingPoint,
    /// "glass" or "outline".
    pub look: &'static str,
    pub dark: bool,
    /// The accent colour as a hex, or None for the system's own.
    pub accent: Option<String>,
    pub reduce_motion: bool,
    pub target: Option<usize>,
    pub fan: Option<RingFan>,
    /// What has been typed.
    pub filter: String,
    /// A catalogue key under the label ("Click to choose"), or empty.
    pub hint: String,
    /// Under a mascot's name: what is playing, why it sleeps, the volume just set.
    pub detail: Option<RingLine>,
    /// The cover of what is playing, while Now Playing has the centre.
    pub artwork: Option<String>,
}

/// What changed since. A key that is absent did not change; one that is
/// there and null was cleared — hence the options inside options.
#[derive(Clone, PartialEq, Debug, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RingPatch {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub slots: Option<Vec<Option<RingSlot>>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub end_count: Option<usize>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub target: Option<Option<usize>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub fan: Option<Option<RingFan>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub filter: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub hint: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub detail: Option<Option<RingLine>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub artwork: Option<Option<String>>,
}

impl RingPatch {
    pub fn is_empty(&self) -> bool {
        *self == RingPatch::default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The page tells "did not change" from "was cleared" by whether the key
    /// is there (`"fan" in patch`), so the difference has to survive JSON.
    #[test]
    fn a_patch_says_only_what_changed() {
        let nothing = serde_json::to_string(&RingPatch::default()).unwrap();
        assert_eq!(nothing, "{}");

        let cleared = RingPatch { target: Some(None), fan: Some(None), ..Default::default() };
        assert_eq!(serde_json::to_string(&cleared).unwrap(), r#"{"target":null,"fan":null}"#);

        let aimed = RingPatch { target: Some(Some(3)), hint: Some(String::new()), ..Default::default() };
        assert_eq!(serde_json::to_string(&aimed).unwrap(), r#"{"target":3,"hint":""}"#);
        assert!(!aimed.is_empty() && RingPatch::default().is_empty());
    }

    #[test]
    fn a_phrase_says_its_name_and_how_wide_it_is() {
        let phrase = RingPhrase { label: "Boa tarde".into(), width: 84.0 };
        assert_eq!(serde_json::to_string(&phrase).unwrap(), r#"{"label":"Boa tarde","width":84.0}"#);
    }

    /// The names the page reads (windows/src/core/appRing/protocol.ts).
    #[test]
    fn the_wire_names_are_the_pages() {
        let slot = RingSlot {
            id: "mascot:integration_music".into(), kind: RingKind::Mascot, title: "Now Playing".into(), icon: None,
            running: false, frontmost: false, count: 0, pill: Some("integration_music".into()), dimmed: false,
            badge: None,
            notification: None,
        };
        let snapshot = RingSnapshot {
            seq: 1, slots: vec![Some(slot), None], end_count: 1, center: RingPoint { x: 10.0, y: 20.0 },
            look: "glass", dark: true, accent: None, reduce_motion: false, target: None, fan: None,
            filter: String::new(), hint: String::new(), detail: None, artwork: None,
        };
        let json: serde_json::Value = serde_json::to_value(&snapshot).unwrap();
        let keys: Vec<&str> = json.as_object().unwrap().keys().map(String::as_str).collect();
        assert_eq!(keys, ["seq", "slots", "endCount", "center", "look", "dark", "accent", "reduceMotion",
                          "target", "fan", "filter", "hint", "detail", "artwork"]);
        assert_eq!(json["slots"][0]["kind"], "mascot");
        assert_eq!(json["slots"][1], serde_json::Value::Null);
        let slot_keys: Vec<&str> = json["slots"][0].as_object().unwrap().keys().map(String::as_str).collect();
        assert_eq!(slot_keys, ["id", "kind", "title", "icon", "running", "frontmost", "count", "pill", "dimmed", "badge", "notification"]);
    }
}
