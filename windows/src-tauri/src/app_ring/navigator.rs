//! The keyboard, while the ring is open for clicking — `AppRingNavigator.swift`,
//! run against the scenarios the Mac runs (tests/fixtures/app-ring/navigator.json).
//!
//! ← and → walk the ring, ↑ goes into a fan (the Notchy slot, a mascot, "+n")
//! and ↓ comes back, Return runs what has focus, Esc steps back one level at a
//! time (filter, fan, ring), and typing jumps to the first item whose name
//! starts with what was typed, ignoring case and accents.

#[derive(Clone, PartialEq, Eq, Debug)]
pub enum Key {
    Left,
    Right,
    Up,
    Down,
    Enter,
    Escape,
    Tab,
    Backspace,
    Text(String),
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Effect {
    None,
    /// Focus moved; `None` clears it.
    Focus(Option<usize>),
    OpenFan(usize),
    FocusFan(usize),
    CloseFan,
    Commit(usize),
    CommitFan { slot: usize, index: usize },
    Close,
}

#[derive(Clone, PartialEq, Eq, Debug, Default)]
pub struct Navigator {
    focus: Option<usize>,
    fan_slot: Option<usize>,
    fan_focus: usize,
    filter: String,
}

impl Navigator {
    pub fn filter(&self) -> &str {
        &self.filter
    }

    pub fn focus(&self) -> Option<usize> {
        self.focus
    }

    /// The fan the keyboard went into, if it did.
    pub fn fan_slot(&self) -> Option<usize> {
        self.fan_slot
    }

    /// The pointer moved onto a slot: the keyboard carries on from there.
    pub fn pointer_focused(&mut self, slot: Option<usize>) {
        if self.fan_slot.is_none() {
            self.focus = slot;
        }
    }

    /// `titles`: each slot's name, `None` where the slot is empty. `fan_count`:
    /// how many items a slot fans out into, `None` for a slot that has no fan.
    pub fn handle(&mut self, key: &Key, titles: &[Option<String>], fan_count: impl Fn(usize) -> Option<usize>) -> Effect {
        if let Some(open) = self.fan_slot {
            let count = fan_count(open).unwrap_or(0);
            return match key {
                Key::Left | Key::Up => {
                    if count == 0 {
                        return Effect::None;
                    }
                    self.fan_focus = (self.fan_focus + count - 1) % count;
                    Effect::FocusFan(self.fan_focus)
                }
                Key::Right | Key::Tab => {
                    if count == 0 {
                        return Effect::None;
                    }
                    self.fan_focus = (self.fan_focus + 1) % count;
                    Effect::FocusFan(self.fan_focus)
                }
                Key::Down | Key::Escape => {
                    self.fan_slot = None;
                    Effect::CloseFan
                }
                Key::Enter => {
                    if count > 0 { Effect::CommitFan { slot: open, index: self.fan_focus } } else { Effect::None }
                }
                Key::Backspace | Key::Text(_) => Effect::None,
            };
        }

        match key {
            Key::Left => self.step_by(-1, titles),
            Key::Right => self.step_by(1, titles),
            Key::Up => match self.focus {
                Some(f) if fan_count(f).is_some_and(|n| n > 0) => self.open_fan(f),
                _ => Effect::None,
            },
            Key::Down => Effect::None,
            Key::Enter => {
                let Some(f) = self.focus else { return Effect::None };
                if fan_count(f).is_some_and(|n| n > 0) {
                    return self.open_fan(f);
                }
                Effect::Commit(f)
            }
            Key::Escape => {
                if !self.filter.is_empty() {
                    self.filter.clear();
                    return Effect::Focus(self.focus);
                }
                Effect::Close
            }
            Key::Tab => self.jump_to_match(titles, self.focus),
            Key::Backspace => {
                if self.filter.is_empty() {
                    return Effect::None;
                }
                self.filter.pop();
                if self.filter.is_empty() { Effect::Focus(self.focus) } else { self.jump_to_match(titles, None) }
            }
            Key::Text(s) => {
                let clean: String = s.chars().filter(|ch| *ch != '\n' && *ch != '\r' && *ch != '\t').collect();
                if clean.is_empty() {
                    return Effect::None;
                }
                self.filter.push_str(&clean);
                self.jump_to_match(titles, None)
            }
        }
    }

    fn open_fan(&mut self, slot: usize) -> Effect {
        self.fan_slot = Some(slot);
        self.fan_focus = 0;
        Effect::OpenFan(slot)
    }

    fn step_by(&mut self, delta: isize, titles: &[Option<String>]) -> Effect {
        let n = titles.len() as isize;
        if n == 0 || titles.iter().all(|t| t.is_none()) {
            return Effect::None;
        }
        // From nothing, → starts at the first slot and ← at the one just left of it.
        let mut i = match self.focus {
            Some(f) => f as isize,
            None => if delta > 0 { n - 1 } else { 0 },
        };
        loop {
            i = (i + delta + n) % n;
            if titles[i as usize].is_some() {
                break;
            }
        }
        self.focus = Some(i as usize);
        Effect::Focus(self.focus)
    }

    fn jump_to_match(&mut self, titles: &[Option<String>], after: Option<usize>) -> Effect {
        if self.filter.is_empty() {
            return Effect::None;
        }
        let found: Vec<usize> = titles
            .iter()
            .enumerate()
            .filter(|(_, t)| t.as_deref().is_some_and(|t| matches(t, &self.filter)))
            .map(|(i, _)| i)
            .collect();
        if found.is_empty() {
            self.focus = None;
            return Effect::Focus(None);
        }
        let next = after.and_then(|a| found.iter().copied().find(|i| *i > a)).unwrap_or(found[0]);
        self.focus = Some(next);
        Effect::Focus(Some(next))
    }
}

/// Whether a name answers to what was typed: its start, or the start of any
/// of its words, ignoring case and accents ("ca" finds "Câmera").
pub fn matches(title: &str, typed: &str) -> bool {
    let t = fold(typed);
    if t.is_empty() {
        return false;
    }
    let name = fold(title);
    name.starts_with(&t) || name.split([' ', '-', '.']).any(|word| word.starts_with(&t))
}

/// Lower case, without accents. The Mac asks Foundation for this
/// (`folding(options:)`); here it is a table over the Latin letters with
/// marks, which is every alphabet the app is translated into and the names
/// their programs carry. A letter outside it compares as itself.
pub fn fold(s: &str) -> String {
    s.chars().flat_map(char::to_lowercase).map(unaccented).collect()
}

fn unaccented(ch: char) -> char {
    match ch {
        'à' | 'á' | 'â' | 'ã' | 'ä' | 'å' | 'ā' | 'ă' | 'ą' => 'a',
        'ç' | 'ć' | 'ĉ' | 'ċ' | 'č' => 'c',
        'ď' | 'đ' => 'd',
        'è' | 'é' | 'ê' | 'ë' | 'ē' | 'ĕ' | 'ė' | 'ę' | 'ě' => 'e',
        'ĝ' | 'ğ' | 'ġ' | 'ģ' => 'g',
        'ĥ' | 'ħ' => 'h',
        'ì' | 'í' | 'î' | 'ï' | 'ĩ' | 'ī' | 'ĭ' | 'į' | 'ı' => 'i',
        'ĵ' => 'j',
        'ķ' => 'k',
        'ĺ' | 'ļ' | 'ľ' | 'ŀ' | 'ł' => 'l',
        'ñ' | 'ń' | 'ņ' | 'ň' => 'n',
        'ò' | 'ó' | 'ô' | 'õ' | 'ö' | 'ø' | 'ō' | 'ŏ' | 'ő' => 'o',
        'ŕ' | 'ŗ' | 'ř' => 'r',
        'ś' | 'ŝ' | 'ş' | 'š' => 's',
        'ţ' | 'ť' | 'ŧ' => 't',
        'ù' | 'ú' | 'û' | 'ü' | 'ũ' | 'ū' | 'ŭ' | 'ů' | 'ű' | 'ų' => 'u',
        'ŵ' => 'w',
        'ý' | 'ÿ' | 'ŷ' => 'y',
        'ź' | 'ż' | 'ž' => 'z',
        other => other,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    const SCENARIOS: &str = include_str!("../../../../tests/fixtures/app-ring/navigator.json");

    fn key(v: &Value) -> Key {
        if let Some(pair) = v.as_array() {
            return Key::Text(pair[1].as_str().expect("the text typed").to_string());
        }
        match v.as_str().expect("a key") {
            "left" => Key::Left,
            "right" => Key::Right,
            "up" => Key::Up,
            "down" => Key::Down,
            "enter" => Key::Enter,
            "escape" => Key::Escape,
            "tab" => Key::Tab,
            "backspace" => Key::Backspace,
            other => panic!("unknown key {other}"),
        }
    }

    fn slot(v: &Value) -> usize {
        v.as_u64().expect("a slot") as usize
    }

    fn effect(a: &[Value]) -> Effect {
        match a[0].as_str().expect("an effect") {
            "none" => Effect::None,
            "focus" => Effect::Focus(a[1].as_u64().map(|n| n as usize)),
            "openFan" => Effect::OpenFan(slot(&a[1])),
            "focusFan" => Effect::FocusFan(slot(&a[1])),
            "closeFan" => Effect::CloseFan,
            "commit" => Effect::Commit(slot(&a[1])),
            "commitFan" => Effect::CommitFan { slot: slot(&a[1]), index: slot(&a[2]) },
            "close" => Effect::Close,
            other => panic!("unknown effect {other}"),
        }
    }

    #[test]
    fn the_macs_scenarios() {
        let file: Value = serde_json::from_str(SCENARIOS).expect("navigator.json parses");
        let scenarios = file["scenarios"].as_array().expect("scenarios");
        assert!(scenarios.len() >= 8, "every scenario the Mac runs");
        for scenario in scenarios {
            let name = scenario["name"].as_str().unwrap_or("?");
            let titles: Vec<Option<String>> = scenario["titles"]
                .as_array()
                .expect("titles")
                .iter()
                .map(|t| t.as_str().map(str::to_string))
                .collect();
            let fans = scenario["fans"].as_object().cloned().unwrap_or_default();
            let fan_count = |i: usize| fans.get(&i.to_string()).and_then(Value::as_u64).map(|n| n as usize);
            let mut nav = Navigator::default();
            for (k, step) in scenario["steps"].as_array().expect("steps").iter().enumerate() {
                if let Some(p) = step.get("pointer") {
                    nav.pointer_focused(p.as_u64().map(|n| n as usize));
                    continue;
                }
                let got = nav.handle(&key(&step["key"]), &titles, fan_count);
                let want = effect(step["effect"].as_array().expect("effect"));
                assert_eq!(got, want, "{name} — step {k}");
                if let Some(filter) = step.get("filter").and_then(Value::as_str) {
                    assert_eq!(nav.filter(), filter, "{name} — step {k}: what is typed so far");
                }
            }
        }
        for row in file["matches"].as_array().expect("matches") {
            let (title, typed, want) = (row[0].as_str().unwrap(), row[1].as_str().unwrap(), row[2].as_bool().unwrap());
            assert_eq!(matches(title, typed), want, "\"{typed}\" against \"{title}\"");
        }
    }
}
