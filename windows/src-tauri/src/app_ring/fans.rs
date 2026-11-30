//! Which mascots stand on the ring and what each fans out into —
//! `AppRingMascots.swift`, held to it over tests/fixtures/app-ring/mascots.tsv.
//!
//! Pure. A fan's items never move: one that cannot be used right now greys
//! out in place, because the ring is only quick while the same flick keeps
//! meaning the same thing.

use std::collections::HashSet;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum MascotAction {
    // Now Playing
    VolumeDown,
    PreviousTrack,
    SeekBack,
    PlayPause,
    SeekForward,
    NextTrack,
    VolumeUp,
    // The message services and the queue over them
    OpenInbox,
    Reconnect,
    ShowQr,
    MarkAllRead,
    // Writing to somebody new, and to one of the recent people
    NewMessage,
    Person,
}

impl MascotAction {
    pub const ALL: [MascotAction; 13] = [
        MascotAction::VolumeDown,
        MascotAction::PreviousTrack,
        MascotAction::SeekBack,
        MascotAction::PlayPause,
        MascotAction::SeekForward,
        MascotAction::NextTrack,
        MascotAction::VolumeUp,
        MascotAction::OpenInbox,
        MascotAction::Reconnect,
        MascotAction::ShowQr,
        MascotAction::MarkAllRead,
        MascotAction::NewMessage,
        MascotAction::Person,
    ];

    /// The name every platform knows it by.
    pub fn raw(self) -> &'static str {
        match self {
            MascotAction::VolumeDown => "volumeDown",
            MascotAction::PreviousTrack => "previousTrack",
            MascotAction::SeekBack => "seekBack",
            MascotAction::PlayPause => "playPause",
            MascotAction::SeekForward => "seekForward",
            MascotAction::NextTrack => "nextTrack",
            MascotAction::VolumeUp => "volumeUp",
            MascotAction::OpenInbox => "openInbox",
            MascotAction::Reconnect => "reconnect",
            MascotAction::ShowQr => "showQR",
            MascotAction::MarkAllRead => "markAllRead",
            MascotAction::NewMessage => "newMessage",
            MascotAction::Person => "person",
        }
    }

    pub fn named(raw: &str) -> Option<MascotAction> {
        MascotAction::ALL.into_iter().find(|a| a.raw() == raw)
    }

    /// English: the catalogue key. A person's button is called by their name.
    pub fn title(self) -> &'static str {
        match self {
            MascotAction::VolumeDown => "Volume down",
            MascotAction::PreviousTrack => "Previous",
            MascotAction::SeekBack => "Skip back",
            MascotAction::PlayPause => "Play / Pause",
            MascotAction::SeekForward => "Skip forward",
            MascotAction::NextTrack => "Next",
            MascotAction::VolumeUp => "Volume up",
            MascotAction::OpenInbox => "Open inbox",
            MascotAction::Reconnect => "Reconnect",
            MascotAction::ShowQr => "Show QR code",
            MascotAction::MarkAllRead => "Mark all as read",
            MascotAction::NewMessage => "New message…",
            MascotAction::Person => "",
        }
    }

    /// The Mac's SF Symbol at rest; the page draws the name.
    pub fn icon(self) -> &'static str {
        match self {
            MascotAction::VolumeDown => "speaker.minus.fill",
            MascotAction::PreviousTrack => "backward.fill",
            MascotAction::SeekBack => "gobackward",
            MascotAction::PlayPause => "playpause.fill",
            MascotAction::SeekForward => "goforward",
            MascotAction::NextTrack => "forward.fill",
            MascotAction::VolumeUp => "speaker.plus.fill",
            MascotAction::OpenInbox => "tray.full.fill",
            MascotAction::Reconnect => "arrow.clockwise",
            MascotAction::ShowQr => "qrcode",
            MascotAction::MarkAllRead => "checkmark.circle",
            MascotAction::NewMessage => "square.and.pencil",
            MascotAction::Person => "person.fill",
        }
    }

    /// Whether the ring stays up after it runs: the player's buttons are
    /// pressed in runs, and a ring that closed after each would have to be
    /// opened again.
    pub fn keeps_open(self) -> bool {
        matches!(
            self,
            MascotAction::VolumeDown
                | MascotAction::PreviousTrack
                | MascotAction::SeekBack
                | MascotAction::PlayPause
                | MascotAction::SeekForward
                | MascotAction::NextTrack
                | MascotAction::VolumeUp
        )
    }
}

// Pill ids are contract values.
pub const MUSIC: &str = "integration_music";
pub const WHATSAPP: &str = "integration_whatsapp";
pub const NOTIFICATIONS: &str = "integration_notifications";
pub const CLAUDE_CODE: &str = "integration_claude";
pub const MESSAGE_SERVICES: [&str; 3] = ["integration_mattermost", "integration_ato", "integration_whatsapp"];

/// The pills that get a slot: the ones switched on, in the catalogue's
/// order. Never Claude Code, which is a session and not a pill.
pub fn slots(catalog: &[&str], active: &HashSet<String>) -> Vec<String> {
    catalog.iter().filter(|id| **id != CLAUDE_CODE && active.contains(**id)).map(|id| id.to_string()).collect()
}

/// What a pill is doing, as its mascot shows it (core/pillPresence.ts).
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub enum Presence {
    #[default]
    Awake,
    Asleep,
    Offline,
}

impl Presence {
    pub fn named(raw: &str) -> Presence {
        match raw {
            "asleep" => Presence::Asleep,
            "offline" => Presence::Offline,
            _ => Presence::Awake,
        }
    }
}

/// What a fan needs to know about its pill, right now.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub struct Context {
    pub presence: Presence,
    /// Something is loaded, playing or paused.
    pub has_track: bool,
    /// The current output has a volume of its own to set.
    pub has_volume: bool,
    /// WhatsApp is waiting for its QR code to be scanned.
    pub needs_qr: bool,
    /// Messages waiting in the inbox.
    pub unread: usize,
    /// The service can be written to from here: it knows its people.
    pub composes: bool,
    /// How many recent people are known, as of when the fan opened.
    pub people: usize,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Entry {
    pub action: MascotAction,
    /// Which of the recent people, for `Person`.
    pub index: usize,
    pub available: bool,
}

/// The most people a fan shows.
pub const PEOPLE_ON_FAN: usize = 5;

fn entry(action: MascotAction, available: bool) -> Entry {
    Entry { action, index: 0, available }
}

/// A pill's fan, in arc order — the first entry sits counter-clockwise.
/// Empty for a pill that has none.
pub fn fan(pill: &str, c: &Context) -> Vec<Entry> {
    if pill == MUSIC {
        return vec![
            entry(MascotAction::VolumeDown, c.has_volume),
            entry(MascotAction::PreviousTrack, c.has_track),
            entry(MascotAction::SeekBack, c.has_track),
            // Always there: with nothing loaded it asks the last player to start.
            entry(MascotAction::PlayPause, true),
            entry(MascotAction::SeekForward, c.has_track),
            entry(MascotAction::NextTrack, c.has_track),
            entry(MascotAction::VolumeUp, c.has_volume),
        ];
    }
    if MESSAGE_SERVICES.contains(&pill) {
        let mut out = Vec::new();
        if c.composes {
            let reachable = c.presence != Presence::Offline;
            out.push(entry(MascotAction::NewMessage, reachable));
            for index in 0..c.people.min(PEOPLE_ON_FAN) {
                out.push(Entry { action: MascotAction::Person, index, available: reachable });
            }
        }
        out.push(entry(MascotAction::OpenInbox, true));
        out.push(if pill == WHATSAPP && c.needs_qr {
            entry(MascotAction::ShowQr, true)
        } else {
            entry(MascotAction::Reconnect, c.presence == Presence::Offline)
        });
        return out;
    }
    if pill == NOTIFICATIONS {
        return vec![entry(MascotAction::OpenInbox, true), entry(MascotAction::MarkAllRead, c.unread > 0)];
    }
    Vec::new()
}

/// One press of the system's own volume keys, as the Mac counts them: a sixteenth.
pub const VOLUME_STEPS: f64 = 16.0;

/// `level` moved by `steps` presses, on that grid, so a level between two
/// notches lands on one.
pub fn volume(level: f64, steps: i32) -> f64 {
    let notch = (level.clamp(0.0, 1.0) * VOLUME_STEPS).round();
    (notch + steps as f64).clamp(0.0, VOLUME_STEPS) / VOLUME_STEPS
}

/// The dial for a skip of `seconds`: numbered when the Mac has one, plain otherwise.
pub fn seek_symbol(seconds: u32, forward: bool) -> String {
    let base = if forward { "goforward" } else { "gobackward" };
    if [5, 10, 15, 30, 45, 60, 75, 90].contains(&seconds) {
        format!("{base}.{seconds}")
    } else {
        base.to_string()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::app_ring::items;

    const TABLE: &str = include_str!("../../../../tests/fixtures/app-ring/mascots.tsv");

    fn context(name: &str) -> Option<Context> {
        let base = Context::default();
        Some(match name {
            "nothing" => Context { presence: Presence::Asleep, ..base },
            "volume" => Context { presence: Presence::Asleep, has_volume: true, ..base },
            "playing" => Context { has_track: true, has_volume: true, ..base },
            "awake" | "empty" => base,
            "offline" => Context { presence: Presence::Offline, ..base },
            "qr" => Context { presence: Presence::Offline, needs_qr: true, ..base },
            "people" => Context { composes: true, people: 3, ..base },
            "people-offline" => Context { presence: Presence::Offline, composes: true, people: 2, ..base },
            "people-many" => Context { composes: true, people: 9, ..base },
            "people-none" => Context { composes: true, ..base },
            "unread" => Context { unread: 3, ..base },
            _ => return None,
        })
    }

    /// Every row the Mac wrote, said again from here.
    #[test]
    fn the_swift_table_agrees() {
        let dash = |s: String| if s.is_empty() { "-".to_string() } else { s };
        let mut seen = 0;
        for row in TABLE.lines().filter(|l| !l.is_empty()) {
            let r: Vec<&str> = row.split('\t').collect();
            let mine = match r[0] {
                "action" => match MascotAction::named(r[1]) {
                    Some(a) => format!("action\t{}\t{}\t{}\t{}", a.raw(), a.title(), a.icon(), if a.keeps_open() { 1 } else { 0 }),
                    None => format!("action\t{}\t(not in Rust)", r[1]),
                },
                "fan" => {
                    let c = context(r[2]).unwrap_or_else(|| panic!("a context this test does not know: {}", r[2]));
                    let said: Vec<String> = fan(r[1], &c)
                        .iter()
                        .map(|e| {
                            let index = if e.action == MascotAction::Person { e.index.to_string() } else { String::new() };
                            format!("{}{index}{}", e.action.raw(), if e.available { "" } else { "!" })
                        })
                        .collect();
                    format!("fan\t{}\t{}\t{}", r[1], r[2], dash(said.join(",")))
                }
                "slots" => {
                    let catalog = [CLAUDE_CODE, MUSIC, "integration_mattermost", "integration_ato", WHATSAPP, NOTIFICATIONS];
                    let on: HashSet<String> = if r[1] == "-" { HashSet::new() } else { r[1].split(',').map(str::to_string).collect() };
                    format!("slots\t{}\t{}", r[1], dash(slots(&catalog, &on).join(",")))
                }
                "volume" => format!("volume\t{}\t{}\t{:.4}", r[1], r[2], volume(r[1].parse().unwrap(), r[2].parse().unwrap())),
                "seek" => {
                    let s: u32 = r[1].parse().unwrap();
                    format!("seek\t{}\t{}\t{}", r[1], seek_symbol(s, false), seek_symbol(s, true))
                }
                "id" => {
                    let id = items::mascot_id(MUSIC);
                    format!(
                        "id\t{id}\t{}\t{}",
                        items::pill_of_mascot(&id).unwrap_or("-"),
                        items::pill_of_mascot("com.apple.finder").unwrap_or("-")
                    )
                }
                other => format!("{other}\t(a row this test does not know)"),
            };
            assert_eq!(mine, row);
            seen += 1;
        }
        assert!(seen >= 60, "the table was read: {seen} rows");
    }
}
