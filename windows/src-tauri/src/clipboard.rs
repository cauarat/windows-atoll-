// Clipboard history: what was copied, kept while the app runs.
//
// The history lives in memory and is never written down. Clipboard contents are
// the most sensitive thing this app could hold — passwords on their way to a
// login box, tokens, private messages — so nothing that merely passed through
// touches the disk. Favourites are the exception, because being able to keep
// something is the point of marking it; marking is the act that consents to it
// being stored, and they go to the config directory with 0600.
//
// Polling, because no platform offers a usable "the clipboard changed" signal
// that works for a background app on both Windows and Linux. Twice a second is
// below noticing. Entries are compared against the last one seen rather than
// read blindly, so nothing is added when nothing changed.

use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, MutexGuard};
use std::time::Duration;

use serde::{Deserialize, Serialize};
use tauri::{AppHandle, Emitter, Manager};

/// Enough to scroll, not enough to grow without bound.
const MAX_ENTRIES: usize = 60;
/// Images are held decoded, so a cap on how many is a cap on memory.
const MAX_IMAGES: usize = 12;
/// Bigger than this and it is a document being moved, not a snippet worth
/// keeping. Skipped rather than truncated: half a copied file is worse than none.
const MAX_TEXT: usize = 20_000;

/// Whose turn it is with the clipboard, among this app's own threads.
static TURN: Mutex<()> = Mutex::new(());

/// Held for as long as one of this app's threads has the clipboard open.
///
/// Windows keeps two programs apart, not two threads of one: opened without a
/// window, as arboard opens it, the clipboard goes to whichever thread asked
/// last. The poll below, looking in while a photo was being written, took it
/// away — "Thread does not have a clipboard open" — after the old contents had
/// been emptied, so the photo never arrived and what was there was gone too.
///
/// Windows alone: on Linux a read waits on the program that did the copying,
/// and nothing of ours should wait with it.
pub fn turn() -> Option<MutexGuard<'static, ()>> {
    cfg!(windows).then(|| TURN.lock().unwrap_or_else(|poisoned| poisoned.into_inner()))
}

#[derive(Clone, Serialize, Deserialize, Debug)]
#[serde(rename_all = "camelCase")]
pub struct ClipEntry {
    pub id: String,
    /// "text" or "image".
    pub kind: String,
    /// The text. Empty for an image.
    pub body: String,
    /// An image's thumbnail, raw RGBA base64'd, for the webview to draw on a
    /// canvas. Raw rather than PNG so no encoder has to be carried, and a
    /// thumbnail rather than the original so a 1920×1080 screenshot is not sent
    /// over IPC as eleven megabytes of base64.
    pub thumb: String,
    pub thumb_w: u32,
    pub thumb_h: u32,
    /// The original's size, for the label.
    pub bytes: usize,
    /// Unix milliseconds.
    pub copied_at: i64,
    pub favourite: bool,
}

/// A phrase kept in the Memory tab: written on purpose, to be copied again.
/// Mirrors `MemoryPhrase` in ClipboardMemory.swift.
#[derive(Clone, Serialize, Deserialize, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct MemoryPhrase {
    pub id: String,
    pub text: String,
    /// Unix milliseconds.
    pub saved_at: i64,
    /// A short name of up to two words, given on purpose: what the ring's fan
    /// shows for it. None when none was given, and in files from before it;
    /// an earlier version reads past it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub nickname: Option<String>,
}

impl MemoryPhrase {
    /// What the ring's fan shows: the nickname, or the phrase's initials.
    pub fn badge(&self) -> String {
        self.nickname.as_deref().and_then(memory::cleaned_nickname).unwrap_or_else(|| memory::initials(&self.text))
    }
}

#[derive(Default)]
pub struct Clipboard {
    entries: Mutex<Vec<ClipEntry>>,
    watching: Mutex<bool>,
    memory: Mutex<Vec<MemoryPhrase>>,
    /// What a phrase from the Memory just put on the clipboard: the poller
    /// lets it pass instead of adding it to the history, as on the Mac.
    written: Mutex<Option<String>>,
}

impl Clipboard {
    pub fn new() -> Self {
        Self {
            entries: Mutex::new(load_favourites()),
            watching: Mutex::new(false),
            memory: Mutex::new(load_memory()),
            written: Mutex::new(None),
        }
    }

    pub fn entries(&self) -> Vec<ClipEntry> {
        self.entries.lock().unwrap().clone()
    }

    pub fn is_watching(&self) -> bool {
        *self.watching.lock().unwrap()
    }

    pub fn set_watching(&self, on: bool) {
        *self.watching.lock().unwrap() = on;
    }

    /// Adds what was just copied, unless it is what is already at the top.
    ///
    /// Copying the same thing twice moves it up rather than filling the list
    /// with it — including when it was copied from the island itself.
    fn add(&self, kind: &str, body: String, bytes: usize) -> bool {
        let mut entries = self.entries.lock().unwrap();
        if let Some(idx) = entries.iter().position(|e| e.kind == kind && e.body == body) {
            let mut existing = entries.remove(idx);
            existing.copied_at = now_ms();
            entries.insert(0, existing);
            return true;
        }
        entries.insert(
            0,
            ClipEntry {
                id: next_id(),
                kind: kind.to_string(),
                body,
                thumb: String::new(),
                thumb_w: 0,
                thumb_h: 0,
                bytes,
                copied_at: now_ms(),
                favourite: false,
            },
        );
        trim(&mut entries);
        true
    }

    /// Images carry a thumbnail instead of a body.
    fn add_image(&self, thumb: String, w: u32, h: u32, bytes: usize) {
        let mut entries = self.entries.lock().unwrap();
        if let Some(idx) = entries.iter().position(|e| e.kind == "image" && e.bytes == bytes) {
            let mut existing = entries.remove(idx);
            existing.copied_at = now_ms();
            entries.insert(0, existing);
            return;
        }
        entries.insert(
            0,
            ClipEntry {
                id: next_id(),
                kind: "image".to_string(),
                body: String::new(),
                thumb,
                thumb_w: w,
                thumb_h: h,
                bytes,
                copied_at: now_ms(),
                favourite: false,
            },
        );
        trim(&mut entries);
    }

    pub fn toggle_favourite(&self, id: &str) {
        let mut entries = self.entries.lock().unwrap();
        if let Some(entry) = entries.iter_mut().find(|e| e.id == id) {
            entry.favourite = !entry.favourite;
        }
        save_favourites(&entries);
    }

    pub fn remove(&self, id: &str) {
        let mut entries = self.entries.lock().unwrap();
        entries.retain(|e| e.id != id);
        save_favourites(&entries);
    }

    /// Forgets everything, favourites and what was written down with them.
    pub fn clear(&self) {
        let mut entries = self.entries.lock().unwrap();
        entries.clear();
        save_favourites(&entries);
    }
}

// ── The Memory ────────────────────────────────────────────────────────────────

impl Clipboard {
    pub fn memory(&self) -> Vec<MemoryPhrase> {
        self.memory.lock().unwrap().clone()
    }

    /// Keeps a phrase. False when there was nothing to keep.
    pub fn add_phrase(&self, typed: &str, nickname: &str) -> bool {
        let mut memory = self.memory.lock().unwrap();
        let Some(list) = memory::adding(typed, nickname, &memory, next_phrase_id(), now_ms()) else { return false };
        *memory = list;
        save_memory(&memory);
        true
    }

    pub fn edit_phrase(&self, id: &str, typed: &str, nickname: &str) -> bool {
        let mut memory = self.memory.lock().unwrap();
        let Some(list) = memory::editing(id, typed, nickname, &memory, now_ms()) else { return false };
        *memory = list;
        save_memory(&memory);
        true
    }

    /// Dragged to another place, the one it has in the list without it. The
    /// ring's fan follows the same order.
    pub fn move_phrase(&self, id: &str, to: usize) -> bool {
        let mut memory = self.memory.lock().unwrap();
        let Some(list) = memory::moving(id, to, &memory) else { return false };
        *memory = list;
        save_memory(&memory);
        true
    }

    pub fn remove_phrase(&self, id: &str) {
        let mut memory = self.memory.lock().unwrap();
        memory.retain(|p| p.id != id);
        save_memory(&memory);
    }

    /// On the clipboard, ready to paste; not added to the history, which is
    /// for what passed through.
    pub fn copy_phrase(&self, id: &str) -> bool {
        let Some(text) = self.memory.lock().unwrap().iter().find(|p| p.id == id).map(|p| p.text.clone()) else {
            return false;
        };
        let Ok(mut board) = arboard::Clipboard::new() else { return false };
        *self.written.lock().unwrap() = Some(text.clone());
        let _turn = turn();
        board.set_text(text).is_ok()
    }

    /// Whether `text` is what a phrase just put there, forgetting it once seen.
    fn was_written(&self, text: &str) -> bool {
        let mut written = self.written.lock().unwrap();
        if written.as_deref() == Some(text) {
            *written = None;
            return true;
        }
        false
    }
}

/// The Memory's rules, the Mac's `ClipboardMemory` (tests/fixtures/clipboard-memory.json).
pub mod memory {
    use super::MemoryPhrase;

    /// Enough for a phrasebook; a longer text is a document, not a phrase.
    pub const MAX_LENGTH: usize = 20_000;
    /// So the list stays a list.
    pub const MAX_PHRASES: usize = 200;
    /// A nickname is a word or two, short enough for a pill on the ring.
    pub const NICKNAME_WORDS: usize = 2;
    pub const NICKNAME_MAX_LENGTH: usize = 20;
    /// Small words skipped by the initials, so "Segue o link" is "SL".
    const INITIALS_SKIP: [&str; 18] = [
        "a", "o", "as", "os", "e", "de", "da", "do", "das", "dos", "em", "na", "no", "the", "of", "to", "and", "an",
    ];

    /// What belongs to the character before it: an accent of its own, a skin
    /// tone, what joins two emoji into one.
    fn joins(before: Option<char>, c: char) -> bool {
        matches!(c, '\u{300}'..='\u{36f}' | '\u{200d}' | '\u{fe00}'..='\u{fe0f}' | '\u{1f3fb}'..='\u{1f3ff}')
            || before == Some('\u{200d}')
    }

    /// The characters as they are read, so a cut never splits one.
    fn characters(text: &str) -> Vec<String> {
        let mut out: Vec<String> = Vec::new();
        for c in text.chars() {
            match out.last_mut() {
                Some(last) if joins(last.chars().last(), c) => last.push(c),
                _ => out.push(c.to_string()),
            }
        }
        out
    }

    /// What is kept of a typed nickname: its first two words, spaces made
    /// single, at most `NICKNAME_MAX_LENGTH` characters. None when empty.
    pub fn cleaned_nickname(typed: &str) -> Option<String> {
        let words: Vec<&str> = typed.split_whitespace().take(NICKNAME_WORDS).collect();
        let short: String = characters(&words.join(" ")).into_iter().take(NICKNAME_MAX_LENGTH).collect();
        // "Boa tarde," is "Boa tarde": a comma left from the phrase is noise.
        let name = short.trim_matches([' ', ',', '.', ';', ':', '-', '\u{2013}', '\u{2014}']);
        (!name.is_empty()).then(|| name.to_string())
    }

    /// The initials of a phrase with no nickname: the first letters of its
    /// first two words that start with a letter, small words skipped. One
    /// such word gives its first two letters ("Valeu" is "Va").
    pub fn initials(text: &str) -> String {
        let words: Vec<&str> = text
            .split(|c: char| !c.is_alphanumeric() && !('\u{300}'..='\u{36f}').contains(&c))
            .filter(|w| w.chars().next().is_some_and(char::is_alphabetic))
            .collect();
        let kept: Vec<&str> =
            words.iter().copied().filter(|w| !INITIALS_SKIP.contains(&w.to_lowercase().as_str())).collect();
        let used = if kept.is_empty() { &words } else { &kept };
        let letter = |w: &str, k: usize| characters(w).into_iter().nth(k).unwrap_or_default();
        match used.as_slice() {
            [] => "\u{201c}".to_string(),
            [word] => letter(word, 0).to_uppercase() + &letter(word, 1).to_lowercase(),
            [first, second, ..] => letter(first, 0).to_uppercase() + &letter(second, 0).to_uppercase(),
        }
    }

    /// What is kept of what was typed: blank lines around it go, the lines
    /// inside stay as written. None when nothing is left, or too much.
    pub fn cleaned(typed: &str) -> Option<String> {
        let text = typed.trim();
        (!text.is_empty() && text.chars().count() <= MAX_LENGTH).then(|| text.to_string())
    }

    /// A new phrase goes on top; one already kept moves up instead.
    pub fn adding(
        typed: &str,
        nickname: &str,
        list: &[MemoryPhrase],
        id: String,
        now: i64,
    ) -> Option<Vec<MemoryPhrase>> {
        let text = cleaned(typed)?;
        let id = list.iter().find(|p| p.text == text).map_or(id, |p| p.id.clone());
        let mut out = vec![MemoryPhrase { id, text: text.clone(), saved_at: now, nickname: cleaned_nickname(nickname) }];
        out.extend(list.iter().filter(|p| p.text != text).cloned());
        out.truncate(MAX_PHRASES);
        Some(out)
    }

    /// The phrase dragged to another place: `to` is where it ends up in the
    /// list without it. None when it is gone or already there.
    pub fn moving(id: &str, to: usize, list: &[MemoryPhrase]) -> Option<Vec<MemoryPhrase>> {
        let from = list.iter().position(|p| p.id == id)?;
        let mut out = list.to_vec();
        let phrase = out.remove(from);
        let at = to.min(out.len());
        if at == from {
            return None;
        }
        out.insert(at, phrase);
        Some(out)
    }

    /// An edit keeps the phrase's place; emptied, the phrase is left as it was.
    pub fn editing(
        id: &str,
        typed: &str,
        nickname: &str,
        list: &[MemoryPhrase],
        now: i64,
    ) -> Option<Vec<MemoryPhrase>> {
        let text = cleaned(typed)?;
        let edited = MemoryPhrase { id: id.to_string(), text, saved_at: now, nickname: cleaned_nickname(nickname) };
        if !list.iter().any(|p| p.id == id) {
            return None;
        }
        Some(
            list.iter()
                .filter(|p| p.id == id || p.text != edited.text)
                .map(|p| if p.id == id { edited.clone() } else { p.clone() })
                .collect(),
        )
    }

    /// What the row says, and the ring's fan: the first line that has
    /// something on it.
    pub fn title(text: &str) -> &str {
        text.split('\n').map(str::trim).find(|l| !l.is_empty()).unwrap_or("")
    }

    #[cfg_attr(not(test), allow(dead_code))]
    pub fn line_count(text: &str) -> usize {
        text.split('\n').count()
    }
}

fn next_phrase_id() -> String {
    static NEXT: AtomicU64 = AtomicU64::new(0);
    format!("phrase-{}-{}", now_ms(), NEXT.fetch_add(1, Ordering::Relaxed))
}

fn memory_path() -> std::path::PathBuf {
    crate::platform::config_dir().join("clipboard-memory.json")
}

/// Kept like the favourites: writing a phrase down is the act of keeping it.
fn save_memory(memory: &[MemoryPhrase]) {
    let dir = crate::platform::config_dir();
    if crate::platform::ensure_private_dir(&dir).is_err() {
        return;
    }
    match serde_json::to_vec(memory) {
        Ok(json) => {
            if let Err(err) = std::fs::write(memory_path(), json) {
                crate::log::line(format!("clipboard: could not save the memory — {err}"));
            }
        }
        Err(err) => crate::log::line(format!("clipboard: could not encode the memory — {err}")),
    }
}

fn load_memory() -> Vec<MemoryPhrase> {
    std::fs::read(memory_path())
        .ok()
        .and_then(|bytes| serde_json::from_slice::<Vec<MemoryPhrase>>(&bytes).ok())
        .unwrap_or_default()
}

/// Drops the oldest, and the oldest images sooner. Favourites are kept.
fn trim(entries: &mut Vec<ClipEntry>) {
    let mut images = 0;
    let mut kept: Vec<ClipEntry> = Vec::with_capacity(entries.len());
    for entry in entries.iter() {
        if entry.favourite {
            kept.push(entry.clone());
            continue;
        }
        if entry.kind == "image" {
            images += 1;
            if images > MAX_IMAGES {
                continue;
            }
        }
        if kept.len() >= MAX_ENTRIES {
            continue;
        }
        kept.push(entry.clone());
    }
    *entries = kept;
}

/// Ids come from a counter, not from the clock and the length: two things
/// copied in the same millisecond would otherwise collide.
fn next_id() -> String {
    static NEXT: AtomicU64 = AtomicU64::new(0);
    format!("clip-{}", NEXT.fetch_add(1, Ordering::Relaxed))
}

fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

// ── Favourites on disk ────────────────────────────────────────────────────────

fn favourites_path() -> std::path::PathBuf {
    crate::platform::config_dir().join("clipboard-favourites.json")
}

/// Only text favourites are written down.
///
/// An image favourite would mean carrying raw pixels in a JSON file, which is
/// both enormous and the wrong place for it. It stays for the session, as the
/// history does. The Mac build keeps images too, as PNGs beside the index.
fn save_favourites(entries: &[ClipEntry]) {
    let keep: Vec<&ClipEntry> = entries
        .iter()
        .filter(|e| e.favourite && e.kind == "text")
        .collect();
    let dir = crate::platform::config_dir();
    if crate::platform::ensure_private_dir(&dir).is_err() {
        return;
    }
    match serde_json::to_vec(&keep) {
        Ok(json) => {
            if let Err(err) = std::fs::write(favourites_path(), json) {
                crate::log::line(format!("clipboard: could not save favourites — {err}"));
            }
        }
        Err(err) => crate::log::line(format!("clipboard: could not encode favourites — {err}")),
    }
}

fn load_favourites() -> Vec<ClipEntry> {
    std::fs::read(favourites_path())
        .ok()
        .and_then(|bytes| serde_json::from_slice::<Vec<ClipEntry>>(&bytes).ok())
        .unwrap_or_default()
}

// ── The poller ────────────────────────────────────────────────────────────────

/// Watches the clipboard while the user has asked for it.
///
/// One thread, parked on a sleep rather than a condvar: unlike the cursor poll
/// this is twice a second, so the thread costs nothing measurable even when it
/// has nothing to do, and the simpler shape is worth more than the microseconds.
/// What it must not do twice a second is *read* the clipboard: on Windows a
/// tick first asks whether anything was copied since the last read, and only
/// then opens it.
pub fn spawn(app: AppHandle) {
    let started = std::thread::Builder::new().name("clipboard".into()).spawn(move || {
        let mut board = match arboard::Clipboard::new() {
            Ok(b) => b,
            Err(err) => {
                crate::log::line(format!("clipboard: unavailable — {err}"));
                return;
            }
        };
        let mut last_text: Option<String> = None;
        let mut last_image: Option<usize> = None;
        // The clipboard's change counter as of the last read that got through
        // (`platform::clipboard_sequence`). While it stands still nothing new
        // has been copied, and the clipboard is not opened at all.
        let mut seen: Option<u32> = None;

        loop {
            std::thread::sleep(Duration::from_millis(500));

            let Some(shared) = app.try_state::<crate::Shared>() else { continue };
            if !shared.clipboard.is_watching() {
                continue;
            }

            let sequence = crate::platform::clipboard_sequence();
            if sequence.is_some() && sequence == seen {
                continue;
            }
            seen = sequence;

            let text = {
                let _turn = turn();
                board.get_text()
            };
            match text {
                Ok(text) => {
                    // A phrase from the Memory, put there from the manager.
                    if shared.clipboard.was_written(&text) {
                        last_text = Some(text);
                        last_image = None;
                        continue;
                    }
                    if !text.trim().is_empty()
                        && text.len() <= MAX_TEXT
                        && Some(&text) != last_text.as_ref()
                    {
                        last_text = Some(text.clone());
                        last_image = None;
                        shared.clipboard.add("text", text, 0);
                        let _ = app.emit("clipboard-changed", ());
                        continue;
                    }
                    if !text.trim().is_empty() {
                        continue;
                    }
                }
                // Another program has it open this instant. Asked again on the
                // next tick, not left until the next copy, which may never come.
                Err(arboard::Error::ClipboardOccupied) => {
                    seen = None;
                    continue;
                }
                Err(_) => {}
            }

            let image = {
                let _turn = turn();
                board.get_image()
            };
            match image {
                Ok(image) => {
                    let bytes = image.bytes.len();
                    if last_image != Some(bytes) {
                        last_image = Some(bytes);
                        last_text = None;
                        let (thumb, w, h) = thumbnail(&image);
                        shared.clipboard.add_image(thumb, w, h, bytes);
                        let _ = app.emit("clipboard-changed", ());
                    }
                }
                Err(arboard::Error::ClipboardOccupied) => seen = None,
                Err(_) => {}
            }
        }
    });
    if let Err(err) = started {
        crate::log::line(format!("thread clipboard failed to start — {err}"));
    }
}

/// A small RGBA copy for the row's icon.
///
/// Nearest neighbour, which is all a 40 px square needs and costs no dependency.
fn thumbnail(image: &arboard::ImageData) -> (String, u32, u32) {
    const MAX: usize = 40;
    let (sw, sh) = (image.width.max(1), image.height.max(1));
    let scale = (sw.max(sh) as f64 / MAX as f64).max(1.0);
    let (tw, th) = (((sw as f64 / scale) as usize).max(1), ((sh as f64 / scale) as usize).max(1));

    let mut out = Vec::with_capacity(tw * th * 4);
    for y in 0..th {
        let sy = ((y as f64 * scale) as usize).min(sh - 1);
        for x in 0..tw {
            let sx = ((x as f64 * scale) as usize).min(sw - 1);
            let i = (sy * sw + sx) * 4;
            if i + 3 < image.bytes.len() {
                out.extend_from_slice(&image.bytes[i..i + 4]);
            } else {
                out.extend_from_slice(&[0, 0, 0, 0]);
            }
        }
    }
    (base64(&out), tw as u32, th as u32)
}

/// Base64 by hand rather than another dependency for sixty lines of table.
fn base64(bytes: &[u8]) -> String {
    const SET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let b = [
            chunk[0],
            *chunk.get(1).unwrap_or(&0),
            *chunk.get(2).unwrap_or(&0),
        ];
        let n = ((b[0] as u32) << 16) | ((b[1] as u32) << 8) | b[2] as u32;
        out.push(SET[(n >> 18 & 63) as usize] as char);
        out.push(SET[(n >> 12 & 63) as usize] as char);
        out.push(if chunk.len() > 1 { SET[(n >> 6 & 63) as usize] as char } else { '=' });
        out.push(if chunk.len() > 2 { SET[(n & 63) as usize] as char } else { '=' });
    }
    out
}

/// Puts an entry back on the clipboard.
///
/// Text only. Putting an image back would mean keeping every original's pixels
/// in memory for the one time somebody wants it again, and the thumbnail the
/// row shows is far too small to be worth pasting.
pub fn write_back(entry: &ClipEntry) -> bool {
    if entry.kind != "text" {
        return false;
    }
    let Ok(mut board) = arboard::Clipboard::new() else { return false };
    let _turn = turn();
    board.set_text(entry.body.clone()).is_ok()
}

#[cfg(test)]
mod memory_tests {
    use super::memory::*;
    use super::MemoryPhrase;
    use serde_json::Value;

    const FIXTURE: &str = include_str!("../../../tests/fixtures/clipboard-memory.json");

    fn phrases(v: &Value) -> Vec<MemoryPhrase> {
        v.as_array()
            .unwrap()
            .iter()
            .enumerate()
            .map(|(i, t)| phrase(&format!("p{i}"), t.as_str().unwrap(), None))
            .collect()
    }

    fn phrase(id: &str, text: &str, nickname: Option<&str>) -> MemoryPhrase {
        MemoryPhrase { id: id.into(), text: text.into(), saved_at: 0, nickname: nickname.map(str::to_string) }
    }

    fn texts(list: Option<Vec<MemoryPhrase>>) -> Value {
        list.map_or(Value::Null, |l| Value::from(l.into_iter().map(|p| p.text).collect::<Vec<_>>()))
    }

    #[test]
    fn answers_as_the_mac_does() {
        let file: Value = serde_json::from_str(FIXTURE).unwrap();
        for c in file["cleaned"].as_array().unwrap() {
            let got = cleaned(c["typed"].as_str().unwrap());
            assert_eq!(got.map(Value::from).unwrap_or(Value::Null), c["expect"], "cleaned {:?}", c["typed"]);
        }
        for c in file["adding"].as_array().unwrap() {
            let got = adding(c["typed"].as_str().unwrap(), "", &phrases(&c["list"]), "new".into(), 1);
            assert_eq!(texts(got), c["expect"], "adding {:?}", c["typed"]);
        }
        for c in file["editing"].as_array().unwrap() {
            let list = phrases(&c["list"]);
            let at = c["at"].as_u64().unwrap() as usize;
            let got = editing(&list[at].id, c["typed"].as_str().unwrap(), "", &list, 1);
            assert_eq!(texts(got), c["expect"], "editing {:?}", c["typed"]);
        }
        for c in file["rows"].as_array().unwrap() {
            let text = c["text"].as_str().unwrap();
            assert_eq!(title(text), c["title"].as_str().unwrap());
            assert_eq!(line_count(text) as u64, c["lines"].as_u64().unwrap());
        }
        for c in file["nicknames"].as_array().unwrap() {
            let got = cleaned_nickname(c["typed"].as_str().unwrap());
            assert_eq!(got.map(Value::from).unwrap_or(Value::Null), c["expect"], "nickname {:?}", c["typed"]);
        }
        for c in file["initials"].as_array().unwrap() {
            assert_eq!(initials(c["text"].as_str().unwrap()), c["expect"].as_str().unwrap(), "initials {:?}", c["text"]);
        }
        for c in file["moving"].as_array().unwrap() {
            let list = phrases(&c["list"]);
            let got = moving(&list[c["at"].as_u64().unwrap() as usize].id, c["to"].as_u64().unwrap() as usize, &list);
            assert_eq!(texts(got), c["expect"], "moving {} to {}", c["at"], c["to"]);
        }
    }

    #[test]
    fn a_nickname_is_kept_replaced_and_cleared() {
        let list = adding("Bom dia!", " Oferta   nova. ", &[], "a".into(), 1).unwrap();
        assert_eq!((list[0].nickname.as_deref(), list[0].badge().as_str()), (Some("Oferta nova"), "Oferta nova"));
        let list = editing("a", "Bom dia!", "Saudação", &list, 2).unwrap();
        assert_eq!(list[0].badge(), "Saudação");
        let list = editing("a", "Bom dia!", "", &list, 3).unwrap();
        assert_eq!((list[0].nickname.as_deref(), list[0].badge().as_str()), (None, "BD"));
        // Written again, a kept phrase takes the nickname it is given now.
        let list = adding("Bom dia!", "Oi", &list, "b".into(), 4).unwrap();
        assert_eq!((list.len(), list[0].id.as_str(), list[0].nickname.as_deref()), (1, "a", Some("Oi")));
        // Moved, it keeps it.
        let two = vec![list[0].clone(), phrase("z", "Valeu", None)];
        assert_eq!(moving("a", 1, &two).unwrap()[1].nickname.as_deref(), Some("Oi"));
        assert!(moving("gone", 0, &two).is_none());
    }

    #[test]
    fn a_character_is_never_cut_in_two() {
        // An e with its own accent, and hands with a skin tone: one each.
        assert_eq!(initials("E\u{301}rica"), "E\u{301}r");
        let hands = "\u{1f64f}\u{1f3fc}".repeat(21);
        assert_eq!(cleaned_nickname(&hands), Some("\u{1f64f}\u{1f3fc}".repeat(20)));
    }

    /// What the version before nicknames reads and writes.
    #[derive(serde::Serialize, serde::Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct Earlier {
        id: String,
        text: String,
        saved_at: i64,
    }

    #[test]
    fn the_file_is_read_by_the_version_before_and_the_other_way_round() {
        let old = serde_json::to_string(&[Earlier { id: "a".into(), text: "Bom dia!".into(), saved_at: 7 }]).unwrap();
        let read: Vec<MemoryPhrase> = serde_json::from_str(&old).unwrap();
        assert_eq!((read[0].nickname.as_deref(), read[0].badge().as_str(), read[0].saved_at), (None, "BD", 7));
        assert_eq!(serde_json::to_string(&read).unwrap(), old, "with no nickname, the same file to the letter");

        let named = serde_json::to_string(&[phrase("a", "Bom dia!", Some("Oi"))]).unwrap();
        let back: Vec<Earlier> = serde_json::from_str(&named).unwrap();
        assert_eq!((back[0].id.as_str(), back[0].text.as_str()), ("a", "Bom dia!"));
    }

    #[test]
    fn keeps_the_limits() {
        let long = "a".repeat(MAX_LENGTH);
        assert_eq!(cleaned(&long).as_deref(), Some(long.as_str()));
        assert_eq!(cleaned(&(long + "a")), None);
        let many: Vec<MemoryPhrase> =
            (0..MAX_PHRASES).map(|i| phrase(&format!("p{i}"), &format!("p{i}"), None)).collect();
        let full = adding("new", "", &many, "n".into(), 1).unwrap();
        assert_eq!(full.len(), MAX_PHRASES);
        assert_eq!(full[0].text, "new");
        let again = adding("p3", "", &many, "n".into(), 1).unwrap();
        assert_eq!(again[0].id, "p3", "a kept phrase written again is that same phrase, moved up");
        assert!(editing("gone", "x", "", &many, 1).is_none());
    }
}
