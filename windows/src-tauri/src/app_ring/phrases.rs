//! The Clipboard's fan: the manager first, always in the same place, then
//! every phrase of the Memory as a pill with its nickname, or its initials —
//! `clipboardFan` in AppRingController.swift.
//!
//! The Mac measures the labels with the font it draws them in. Here the page
//! draws and this side decides what the pointer is on, so the one width they
//! both go by is worked out here, from how wide a letter runs in the fonts
//! the page may get, and sent with each pill.

use super::catalog as c;
use super::engine::{FanButton, FanRun};
use super::navigator;
use super::protocol::{RingFanItem, RingPhrase};

/// The size of a pill's label, as the page writes it (`.ring-phrase`).
const LABEL_SIZE: f64 = 13.0;

/// One phrase, as the fan shows it.
pub struct Phrase {
    pub id: String,
    /// Its first line: what the centre says while the pointer is on it.
    pub title: String,
    /// Its nickname, or its initials.
    pub badge: String,
}

/// How far a character runs in a semibold interface font, in ems: between
/// Segoe UI, which is narrow, and Noto Sans, which is not. What it is off by
/// over a whole nickname is less than the room left round the label.
fn advance(ch: char) -> f64 {
    match ch {
        '\u{300}'..='\u{36f}' | '\u{200d}' | '\u{fe00}'..='\u{fe0f}' | '\u{1f3fb}'..='\u{1f3ff}' => return 0.0,
        '\u{1100}'..='\u{11ff}' | '\u{2e80}'..='\u{d7ff}' | '\u{f900}'..='\u{faff}' | '\u{ff00}'..='\u{ff60}' => {
            return 1.0
        }
        '\u{2600}'..='\u{27bf}' | '\u{1f000}'..='\u{1faff}' => return 1.35,
        _ => {}
    }
    // An accent takes no room of its own.
    let plain = navigator::fold(&ch.to_string()).chars().next().unwrap_or(ch);
    let letter = if ch.is_uppercase() { plain.to_ascii_uppercase() } else { plain };
    match letter {
        ' ' | 'i' | 'j' | 'l' | 'I' | '!' | '.' | ',' | ':' | ';' | '\'' | '|' | '\u{2019}' => 0.29,
        'f' | 't' | 'r' | '(' | ')' | '[' | ']' | '-' | '/' | '"' | '\u{201c}' | '\u{201d}' => 0.40,
        'c' | 'k' | 's' | 'v' | 'x' | 'y' | 'z' | 'J' | '?' | '*' => 0.52,
        'w' | 'A' | 'C' | 'D' | 'G' | 'H' | 'N' | 'O' | 'Q' | 'U' | 'V' | '&' => 0.75,
        'm' | 'M' | 'W' | '%' | '@' => 0.93,
        _ => 0.61,
    }
}

fn label_width(label: &str) -> f64 {
    label.chars().map(advance).sum::<f64>() * LABEL_SIZE
}

/// One width for every pill, the longest label's, so the arc reads as one row
/// of names rather than a ragged one.
pub fn pill_width(phrases: &[Phrase]) -> f64 {
    let widest = phrases.iter().map(|p| label_width(&p.badge)).fold(0.0, f64::max);
    (widest.ceil() + c::PHRASE_PILL_PADDING).clamp(c::PHRASE_PILL_MIN_WIDTH, c::PHRASE_PILL_MAX_WIDTH)
}

/// Empty when nothing is kept: the slot then opens the manager.
pub fn fan(phrases: &[Phrase]) -> Vec<FanButton> {
    if phrases.is_empty() {
        return Vec::new();
    }
    let face = |id: String, title: String, translatable: bool, symbol: &str, phrase: Option<RingPhrase>| RingFanItem {
        id,
        title,
        translatable,
        symbol: Some(symbol.to_string()),
        icon: None,
        available: true,
        initials: None,
        accent: None,
        window: None,
        phrase,
    };
    let width = pill_width(phrases);
    let mut fan = vec![FanButton {
        face: face("clipboard".into(), "Clipboard Manager".into(), true, "doc.on.clipboard", None),
        keeps_open: false,
        run: FanRun::Action("clipboard".into()),
    }];
    fan.extend(phrases.iter().map(|p| FanButton {
        face: face(
            format!("phrase:{}", p.id),
            p.title.clone(),
            false,
            "quote.opening",
            Some(RingPhrase { label: p.badge.clone(), width }),
        ),
        keeps_open: false,
        run: FanRun::Phrase(p.id.clone()),
    }));
    fan
}

#[cfg(test)]
mod tests {
    use super::*;

    fn phrase(id: &str, badge: &str) -> Phrase {
        Phrase { id: id.into(), title: format!("Phrase {id}"), badge: badge.into() }
    }

    #[test]
    fn the_manager_then_a_pill_for_each_phrase() {
        assert!(fan(&[]).is_empty(), "nothing kept: the slot opens the manager");
        let fan = fan(&[phrase("a", "Boa tarde"), phrase("b", "SL")]);
        assert_eq!(fan.iter().map(|b| b.face.id.as_str()).collect::<Vec<_>>(), ["clipboard", "phrase:a", "phrase:b"]);
        assert_eq!(fan[0].face.phrase, None, "the manager is a disc");
        assert_eq!(fan[0].run, FanRun::Action("clipboard".into()));
        assert_eq!(fan[1].run, FanRun::Phrase("a".into()));
        assert_eq!(fan[1].face.title, "Phrase a", "the centre says the phrase");
        let pills: Vec<&RingPhrase> = fan[1..].iter().filter_map(|b| b.face.phrase.as_ref()).collect();
        assert_eq!((pills[0].label.as_str(), pills[1].label.as_str()), ("Boa tarde", "SL"));
        assert_eq!(pills[0].width, pills[1].width, "one width for all");
    }

    #[test]
    fn as_wide_as_the_longest_label_within_the_bounds() {
        let width = |badges: &[&str]| pill_width(&badges.iter().map(|b| phrase("p", b)).collect::<Vec<_>>());
        assert_eq!(width(&["SL", "Va"]), c::PHRASE_PILL_MIN_WIDTH, "initials alone");
        assert_eq!(width(&["SL", "Supercalifragilistic"]), c::PHRASE_PILL_MAX_WIDTH);
        let one = width(&["SL", "Boa tarde"]);
        assert!((80.0..=92.0).contains(&one), "{one}");
        assert_eq!(width(&["Liberacao"]), width(&["Liberação"]), "an accent takes no room");
        assert_eq!(width(&["\u{1f64f}\u{1f3fc}\u{1f64f}"]), width(&["\u{1f64f}\u{1f64f}"]), "nor a skin tone");
    }
}
