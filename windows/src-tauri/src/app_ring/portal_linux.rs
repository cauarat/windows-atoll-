//! What opens the ring under Wayland: the desktop's own global shortcut.
//!
//! Wayland lets no program hear a key that was pressed over another one's
//! window, and no program take a mouse button from under the pointer. What a
//! desktop offers instead is `org.freedesktop.portal.GlobalShortcuts`: a
//! program names a shortcut and says what it would like it to be, the
//! desktop binds it — asking the user where it sees fit — and says when it
//! goes down (`Activated`) and when it comes up (`Deactivated`). Those two
//! are a press and a release, which is all the ring's controller needs.
//!
//! One thread holds the session and sleeps in the bus's own wait. It is told
//! that what is wanted changed by a signal on the same bus (`wake`), so that
//! nothing has to poll and nothing runs while no key is pressed.
//!
//! Nothing here says where the pointer is: the ring's page does, once its
//! surface is on the screen (controller.rs, `Message::Summon`).

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use dbus::arg::{PropMap, RefArg, Variant};
use dbus::blocking::stdintf::org_freedesktop_dbus::Properties;
use dbus::blocking::Connection;
use dbus::message::MatchRule;
use dbus::Path;

use super::controller::{self, Message};
use crate::log;

const DESKTOP: &str = "org.freedesktop.portal.Desktop";
const OBJECT: &str = "/org/freedesktop/portal/desktop";
const SHORTCUTS: &str = "org.freedesktop.portal.GlobalShortcuts";
const REQUEST: &str = "org.freedesktop.portal.Request";
const SESSION: &str = "org.freedesktop.portal.Session";

/// The ring's one shortcut, by the name the desktop files it under.
const SHORTCUT: &str = "open-ring";

/// The signal this program sends itself to say that what is wanted changed.
const WAKE_OBJECT: &str = "/fr/louisraille/NotchBuddy/ring";
const WAKE: &str = "fr.louisraille.NotchBuddy.Ring";

/// What the ring wants of the desktop now.
#[derive(Clone, Default, PartialEq)]
struct Wanted {
    on: bool,
    /// The shortcut it would like, as the shortcuts specification writes one.
    trigger: Option<String>,
    /// What the desktop shows the user beside it.
    description: String,
    /// Counted up each time it is said again, so that an answer already
    /// given — a refusal — is not asked for a second time.
    said: u64,
}

static WANTED: Mutex<Option<Wanted>> = Mutex::new(None);
static HELD: AtomicBool = AtomicBool::new(false);

/// How the shortcut stands, for Settings.
#[derive(Clone, Default)]
pub struct Standing {
    /// The shortcut the desktop bound, in its own words. Empty while it has
    /// bound none.
    pub described: Option<String>,
    /// Why there is none, when the desktop would not have it.
    pub refused: Option<String>,
}

static STANDING: Mutex<Option<Standing>> = Mutex::new(None);

pub fn standing() -> Standing {
    STANDING.lock().ok().and_then(|s| s.clone()).unwrap_or_default()
}

fn stands(standing: Standing) {
    if let Ok(mut guard) = STANDING.lock() {
        *guard = Some(standing);
    }
}

/// Whether the desktop offers global shortcuts at all. A portal that
/// answers is asked once — what it offers does not change under a session —
/// but one that does not answer may only not be up yet, at login, so that is
/// not taken for a no: it is asked again, a few seconds later at the soonest.
pub fn available() -> bool {
    static KNOWN: OnceLock<bool> = OnceLock::new();
    static ASKED: Mutex<Option<Instant>> = Mutex::new(None);
    if let Some(known) = KNOWN.get() {
        return *known;
    }
    {
        let Ok(mut asked) = ASKED.lock() else { return false };
        if asked.is_some_and(|at| at.elapsed() < Duration::from_secs(5)) {
            return false;
        }
        *asked = Some(Instant::now());
    }
    let Ok(conn) = Connection::new_session() else { return false };
    let portal = conn.with_proxy(DESKTOP, OBJECT, Duration::from_secs(3));
    match portal.get::<u32>(SHORTCUTS, "version") {
        Ok(_) => *KNOWN.get_or_init(|| true),
        // It answered, and has no such thing.
        Err(err) if says_no(&err) => *KNOWN.get_or_init(|| false),
        Err(_) => false,
    }
}

/// Whether an error is the portal saying it has no such interface, rather
/// than nobody answering.
fn says_no(err: &dbus::Error) -> bool {
    matches!(
        err.name(),
        Some(
            "org.freedesktop.DBus.Error.UnknownMethod"
                | "org.freedesktop.DBus.Error.UnknownInterface"
                | "org.freedesktop.DBus.Error.UnknownProperty"
                | "org.freedesktop.DBus.Error.InvalidArgs"
        )
    )
}

/// Whether the shortcut is down, by the desktop's own account.
pub fn held() -> bool {
    HELD.load(Ordering::Relaxed)
}

/// Says what the ring wants: its shortcut bound, or let go.
pub fn want(on: bool, accelerator: Option<&str>, description: String) {
    let changed = {
        let Ok(mut guard) = WANTED.lock() else { return };
        let said = guard.as_ref().map(|w| w.said).unwrap_or(0) + 1;
        let next = Wanted { on, trigger: accelerator.and_then(trigger_for), description, said };
        let changed = guard.as_ref().is_none_or(|was| was.on != next.on);
        *guard = Some(next);
        changed
    };
    if !on {
        HELD.store(false, Ordering::Relaxed);
    }
    if !listen() && changed {
        wake();
    }
}

/// Starts the thread that holds the session, once. Whether it just did.
fn listen() -> bool {
    static STARTED: AtomicBool = AtomicBool::new(false);
    if STARTED.swap(true, Ordering::Relaxed) {
        return false;
    }
    let spawned = std::thread::Builder::new().name("app-ring-portal".into()).spawn(run);
    if let Err(err) = spawned {
        log::line(format!("app ring: no thread for the desktop's shortcut — {err}"));
    }
    true
}

/// Wakes the session's thread from its wait: a signal on the bus it listens
/// to, from a connection of its own.
fn wake() {
    let Ok(conn) = Connection::new_session() else { return };
    if let Ok(signal) = dbus::Message::new_signal(WAKE_OBJECT, WAKE, "Changed") {
        let _ = conn.channel().send(signal);
        conn.channel().flush();
    }
}

/// A shortcut as Settings stores it — `Ctrl+Alt+Space` — as the shortcuts
/// specification writes it: `CTRL+ALT+space`, the key by the name xkbcommon
/// gives its symbol. None for a key with no such name here: the desktop then
/// asks the user for one.
pub fn trigger_for(accelerator: &str) -> Option<String> {
    let mut parts: Vec<String> = Vec::new();
    let mut key: Option<String> = None;
    for part in accelerator.split('+').map(str::trim).filter(|p| !p.is_empty()) {
        match part {
            "Ctrl" | "Control" => parts.push("CTRL".into()),
            "Alt" | "Option" => parts.push("ALT".into()),
            "Shift" => parts.push("SHIFT".into()),
            "Super" | "Meta" | "Cmd" | "Command" => parts.push("LOGO".into()),
            other => key = Some(symbol_for(other)?),
        }
    }
    parts.push(key?);
    Some(parts.join("+"))
}

/// The name of the symbol a key types, for a key as the DOM names its code.
fn symbol_for(key: &str) -> Option<String> {
    let mut letters = key.chars();
    if let (Some(only), None) = (letters.next(), letters.next()) {
        return only.is_ascii_alphanumeric().then(|| only.to_ascii_lowercase().to_string());
    }
    let function = key.strip_prefix('F').and_then(|n| n.parse::<u8>().ok()).filter(|n| (1..=24).contains(n));
    if function.is_some() {
        return Some(key.to_string());
    }
    let name = match key {
        "Space" => "space",
        "Enter" => "Return",
        "Tab" => "Tab",
        "Escape" => "Escape",
        "Backspace" => "BackSpace",
        "Delete" => "Delete",
        "Insert" => "Insert",
        "Home" => "Home",
        "End" => "End",
        "PageUp" => "Page_Up",
        "PageDown" => "Page_Down",
        "ArrowUp" => "Up",
        "ArrowDown" => "Down",
        "ArrowLeft" => "Left",
        "ArrowRight" => "Right",
        "Comma" => "comma",
        "Period" => "period",
        "Slash" => "slash",
        "Backslash" => "backslash",
        "Semicolon" => "semicolon",
        "Quote" => "apostrophe",
        "Backquote" => "grave",
        "Minus" => "minus",
        "Equal" => "equal",
        "BracketLeft" => "bracketleft",
        "BracketRight" => "bracketright",
        _ => return None,
    };
    Some(name.to_string())
}

// MARK: The session

/// What a request's answer said, lifted out of the bus's own types: those
/// may not leave the thread they were read on.
#[derive(Default)]
struct Answer {
    code: u32,
    session: Option<String>,
    /// Each shortcut bound, and how the desktop describes its trigger.
    shortcuts: Vec<(String, String)>,
}

fn read_answer(code: u32, results: &PropMap) -> Answer {
    let session = results.get("session_handle").and_then(|v| v.0.as_str()).map(str::to_string);
    let mut shortcuts = Vec::new();
    // `a(sa{sv})`: a name, then what is said of it.
    if let Some(list) = results.get("shortcuts").and_then(|v| v.0.as_iter()) {
        for entry in list {
            let Some(mut fields) = entry.as_iter() else { continue };
            let Some(id) = fields.next().and_then(|f| f.as_str()).map(str::to_string) else { continue };
            let mut described = String::new();
            if let Some(mut said) = fields.next().and_then(|f| f.as_iter()) {
                // A dictionary is read as a key, its value, the next key…
                while let (Some(key), Some(value)) = (said.next(), said.next()) {
                    if key.as_str() == Some("trigger_description") {
                        described = value.as_str().unwrap_or_default().to_string();
                    }
                }
            }
            shortcuts.push((id, described));
        }
    }
    Answer { code, session, shortcuts }
}

fn text(value: &str) -> Variant<Box<dyn RefArg>> {
    Variant(Box::new(value.to_string()))
}

/// Asks the portal for something it answers later, and waits for the answer.
/// None when the call failed, nothing came in time, or it was declined.
///
/// The answer arrives as a signal on an object named after this connection
/// and the token sent with the call, so it is listened for before the call
/// is made: a portal quick enough would otherwise have answered already.
fn ask(
    conn: &Connection,
    token: &str,
    wait: Duration,
    call: impl FnOnce() -> Result<(Path<'static>,), dbus::Error>,
) -> Option<Answer> {
    let sender = conn.unique_name().trim_start_matches(':').replace('.', "_");
    let expected = format!("{OBJECT}/request/{sender}/{token}");
    let answer: Arc<Mutex<Option<Answer>>> = Arc::default();
    let listen_at = |path: &str| {
        let slot = answer.clone();
        let rule = MatchRule::new_signal(REQUEST, "Response").with_path(Path::new(path.to_string()).ok()?);
        conn.add_match(rule, move |(code, results): (u32, PropMap), _: &Connection, _: &dbus::Message| {
            if let Ok(mut guard) = slot.lock() {
                *guard = Some(read_answer(code, &results));
            }
            // Heard once: the match goes with it.
            false
        })
        .ok()
    };
    let first = listen_at(&expected);
    let handle = match call() {
        Ok((handle,)) => handle.to_string(),
        Err(err) => {
            log::line(format!("app ring: the desktop's shortcuts would not be asked — {err}"));
            if let Some(id) = first {
                let _ = conn.remove_match(id);
            }
            return None;
        }
    };
    // A portal that names its requests some other way says so here.
    let second = if handle != expected { listen_at(&handle) } else { None };

    let until = Instant::now() + wait;
    while answer.lock().map(|a| a.is_none()).unwrap_or(false) && Instant::now() < until {
        let _ = conn.process(Duration::from_millis(250));
    }
    for id in [first, second].into_iter().flatten() {
        // Gone already if it was the one that heard.
        let _ = conn.remove_match(id);
    }
    let heard = answer.lock().ok().and_then(|mut a| a.take());
    match heard {
        Some(answer) if answer.code == 0 => Some(answer),
        Some(answer) => {
            log::line(format!("app ring: the desktop declined the shortcut ({})", answer.code));
            None
        }
        None => {
            log::line("app ring: the desktop never answered about the shortcut");
            None
        }
    }
}

/// A session with the ring's shortcut bound in it: its handle, or None with
/// the reason left for Settings.
fn bind(conn: &Connection, wanted: &Wanted) -> Option<String> {
    // Not up yet, at login: its first call is what starts it, and may wait.
    let portal = conn.with_proxy(DESKTOP, OBJECT, Duration::from_secs(10));
    let stamp = std::process::id();

    let mut options = PropMap::new();
    let token = format!("notchy_ring_{stamp}_{}", wanted.said);
    options.insert("handle_token".into(), text(&token));
    options.insert("session_handle_token".into(), text(&format!("notchy_ring_session_{stamp}_{}", wanted.said)));
    let created = ask(conn, &token, Duration::from_secs(15), || portal.method_call(SHORTCUTS, "CreateSession", (options,)));
    let Some(session) = created.and_then(|a| a.session) else {
        stands(Standing { described: None, refused: Some("The desktop opened no session for shortcuts.".into()) });
        return None;
    };
    let Ok(session_path) = Path::new(session.clone()) else { return None };

    let mut said = PropMap::new();
    said.insert("description".into(), text(&wanted.description));
    if let Some(trigger) = &wanted.trigger {
        said.insert("preferred_trigger".into(), text(trigger));
    }
    let shortcuts: Vec<(String, PropMap)> = vec![(SHORTCUT.to_string(), said)];
    let mut options = PropMap::new();
    let token = format!("notchy_ring_bind_{stamp}_{}", wanted.said);
    options.insert("handle_token".into(), text(&token));
    // The desktop may ask the user which keys: as long as they take to say.
    let bound = ask(conn, &token, Duration::from_secs(600), || {
        portal.method_call(SHORTCUTS, "BindShortcuts", (session_path.clone(), shortcuts, "", options))
    });
    match bound {
        Some(answer) => {
            let described = answer.shortcuts.into_iter().find(|(id, _)| id == SHORTCUT).map(|(_, text)| text);
            log::line(format!("app ring: the desktop bound the shortcut ({})", described.as_deref().unwrap_or("not among its answers")));
            stands(Standing { described: Some(described.unwrap_or_default()), refused: None });
            Some(session)
        }
        None => {
            close(conn, &session);
            stands(Standing { described: None, refused: Some("The desktop bound no shortcut.".into()) });
            None
        }
    }
}

fn close(conn: &Connection, session: &str) {
    let Ok(path) = Path::new(session.to_string()) else { return };
    let proxy = conn.with_proxy(DESKTOP, path, Duration::from_secs(5));
    let closed: Result<(), dbus::Error> = proxy.method_call(SESSION, "Close", ());
    if let Err(err) = closed {
        log::line(format!("app ring: the shortcut's session would not close — {err}"));
    }
}

fn run() {
    let conn = match Connection::new_session() {
        Ok(conn) => conn,
        Err(err) => {
            log::line(format!("app ring: no session bus for the desktop's shortcut — {err}"));
            return;
        }
    };
    // The session that is live, for the signals to tell theirs from another's.
    let live: Arc<Mutex<Option<String>>> = Arc::default();
    for (member, down) in [("Activated", true), ("Deactivated", false)] {
        let live = live.clone();
        let Ok(object) = Path::new(OBJECT) else { return };
        let rule = MatchRule::new_signal(SHORTCUTS, member).with_path(object);
        let heard = conn.add_match(
            rule,
            move |(session, id, _at, _options): (Path<'static>, String, u64, PropMap), _: &Connection, _: &dbus::Message| {
                let ours = live.lock().map(|l| l.as_deref() == Some(&*session)).unwrap_or(false);
                if ours && id == SHORTCUT {
                    HELD.store(down, Ordering::Relaxed);
                    controller::send(Message::Summon { down, t: controller::now() });
                }
                true
            },
        );
        if let Err(err) = heard {
            log::line(format!("app ring: the desktop's shortcut cannot be heard — {err}"));
            return;
        }
    }
    // Its own signal, only to come out of the wait below.
    let woken = conn.add_match(MatchRule::new_signal(WAKE, "Changed"), |(): (), _: &Connection, _: &dbus::Message| true);
    if let Err(err) = woken {
        log::line(format!("app ring: the shortcut's thread cannot be woken — {err}"));
    }

    let mut session: Option<String> = None;
    let mut answered: u64 = 0;
    // A portal that is not up yet at login is asked a few times more.
    let mut tries = 0u32;
    loop {
        let wanted = WANTED.lock().ok().and_then(|w| w.clone()).unwrap_or_default();
        if !wanted.on {
            tries = 0;
            if let Some(old) = session.take() {
                if let Ok(mut guard) = live.lock() {
                    *guard = None;
                }
                close(&conn, &old);
                HELD.store(false, Ordering::Relaxed);
            }
        } else if session.is_none() && (answered != wanted.said || (tries > 0 && tries < 5)) {
            // Asked once for each time it is wanted: a refusal stands until
            // the ring is switched on again or its settings are saved.
            if answered != wanted.said {
                tries = 0;
            }
            answered = wanted.said;
            session = bind(&conn, &wanted);
            if let Ok(mut guard) = live.lock() {
                *guard = session.clone();
            }
            // Nobody there to refuse: asked again in a while.
            tries = if session.is_none() && !available() { tries + 1 } else { 0 };
        }
        // Until the next signal: a press, a release, or `wake` — or, while
        // the portal has not shown up, until it is worth asking again.
        let wait = if tries > 0 && tries < 5 { Duration::from_secs(20) } else { Duration::from_secs(3600) };
        let _ = conn.process(wait);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_stored_shortcut_is_written_as_the_desktop_reads_one() {
        assert_eq!(trigger_for("Ctrl+Alt+Space").as_deref(), Some("CTRL+ALT+space"));
        assert_eq!(trigger_for("Ctrl+Shift+K").as_deref(), Some("CTRL+SHIFT+k"));
        assert_eq!(trigger_for("Super+1").as_deref(), Some("LOGO+1"));
        assert_eq!(trigger_for("Alt+F5").as_deref(), Some("ALT+F5"));
        assert_eq!(trigger_for("Ctrl+ArrowUp").as_deref(), Some("CTRL+Up"));
        assert_eq!(trigger_for("Ctrl+Comma").as_deref(), Some("CTRL+comma"));
        assert_eq!(trigger_for("Ctrl+Enter").as_deref(), Some("CTRL+Return"));
        // A key with no name here, or no key at all: the desktop asks.
        assert_eq!(trigger_for("Ctrl+NumpadAdd"), None);
        assert_eq!(trigger_for("Ctrl+Alt"), None);
        assert_eq!(trigger_for(""), None);
        assert_eq!(trigger_for("Ctrl+F99"), None);
    }

    #[test]
    fn an_answer_is_read_out_of_the_buss_own_shapes() {
        let mut said = PropMap::new();
        said.insert("description".into(), text("Open the ring"));
        said.insert("trigger_description".into(), text("Ctrl+Alt+Space"));
        let mut other = PropMap::new();
        other.insert("description".into(), text("Another"));
        let list: Vec<(String, PropMap)> = vec![(SHORTCUT.to_string(), said), ("other".to_string(), other)];
        let mut results = PropMap::new();
        results.insert("shortcuts".into(), Variant(Box::new(list)));
        results.insert("session_handle".into(), text("/org/freedesktop/portal/desktop/session/1_42/t"));

        let answer = read_answer(0, &results);
        assert_eq!(answer.session.as_deref(), Some("/org/freedesktop/portal/desktop/session/1_42/t"));
        assert_eq!(answer.shortcuts, [(SHORTCUT.to_string(), "Ctrl+Alt+Space".to_string()), ("other".to_string(), String::new())]);
        assert!(read_answer(1, &PropMap::new()).session.is_none());
    }
}
