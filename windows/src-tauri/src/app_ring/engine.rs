//! The app ring's controller, without its window: `AppRingController.swift`.
//!
//! Opens the ring where the pointer is, follows the aim, opens a fan where
//! the pointer rests, runs what was chosen and puts everything away again.
//! Everything it needs from the machine around it — the apps, the screen, the
//! page that draws, the pills — it asks of a `Host`, so the whole of it runs
//! in a test with nothing on screen. The window, the hooks and the page are
//! the host's business (`controller.rs`).
//!
//! Points are in the ring's own space: CSS pixels from the top left of the
//! window the ring is drawn in, which covers the display it opened on.

use super::catalog as c;
use super::geometry::{self, Geometry, Point, Rect, Size, Vector};
use super::gesture::{Input, Output, Phase, Source, TriggerMachine};
use super::items::{self, Composition, Item, Kind};
use super::navigator::{self, Effect, Key, Navigator};
use super::protocol::{
    RingFan, RingFanItem, RingLine, RingPatch, RingPoint, RingRect, RingSlot, RingSnapshot, RingWindow, RingWindowLayout,
};
use super::windows::{self as win, Column, Window};
use std::collections::{HashMap, HashSet};

/// The catalogue key the centre shows under a minimised window's title.
pub const MINIMIZED: &str = "Minimized";
/// More phrases than stand round the ring: how to reach them.
pub const SCROLL_FOR_MORE: &str = "Scroll for more";

/// The catalogue key the centre shows while the ring waits for a click.
pub const CLICK_TO_CHOOSE: &str = "Click to choose";

/// How the ring is dressed, read when it opens.
#[derive(Clone, PartialEq, Debug)]
pub struct Appearance {
    /// "glass" or "outline".
    pub look: &'static str,
    pub dark: bool,
    pub accent: Option<String>,
    pub reduce_motion: bool,
}

/// What a fan's button does when it is chosen.
#[derive(Clone, PartialEq, Debug)]
pub enum FanRun {
    /// One of the Notchy slot's actions, by its raw value.
    Action(String),
    /// One of a mascot's buttons, by its raw value; for a face, `person` is
    /// the person's id on their service.
    Mascot { action: String, person: Option<String> },
    /// An app behind "+n".
    Item(Item),
    /// One of an app's windows.
    Window(Window),
    /// A phrase of the Clipboard Manager's Memory, by its id: copied.
    Phrase(String),
}

/// One button of a fan: its face for the page, and what it does.
#[derive(Clone, PartialEq, Debug)]
pub struct FanButton {
    pub face: RingFanItem,
    /// Pressed in runs — the player's buttons: the ring stays for the next press.
    pub keeps_open: bool,
    pub run: FanRun,
}

/// What was chosen, handed over once the ring is on its way out.
#[derive(Clone, PartialEq, Debug)]
pub enum Choice {
    /// Bring an app forward, open a folder, the bin.
    Open(Item),
    /// Bring one of an app's windows forward, restored if it was minimised.
    Window { item: Item, window: Window },
    /// One of the Notchy slot's actions.
    Action(String),
    /// A mascot's button that closes the ring: its queue, a new message.
    Mascot { pill: String, action: String, person: Option<String> },
    /// A click on the mascot himself: his card, in the island.
    Card(String),
    /// From an app's menu: put its windows away, ask it to close, or show
    /// where its program is.
    Hide(Item),
    Quit(Item),
    Reveal(Item),
    /// The radial menu's pane in Settings.
    Settings,
    /// A phrase of the Clipboard Manager's Memory, by its id: on the clipboard.
    Phrase(String),
}

/// The machine around the ring.
pub trait Host {
    /// Seconds on a clock that only goes forward.
    fn now(&self) -> f64;
    /// The part of the display under `at` the ring may stand in, in the
    /// ring's space, having made that display the ring's. None: no display.
    fn work_area(&mut self, at: Point) -> Option<Rect>;
    fn compose(&mut self) -> Composition;
    fn icon(&mut self, item: &Item) -> Option<String>;
    fn appearance(&mut self) -> Appearance;
    /// Whether the trigger a held ring was opened by is still down, asked of
    /// the hardware.
    fn is_down(&mut self, source: Source) -> bool;

    fn notchy_fan_count(&mut self) -> usize;
    fn notchy_fan(&mut self) -> Vec<FanButton>;
    /// The Clipboard slot's fan: the manager, then every phrase of the
    /// Memory as a pill, in its order (`phrases::fan`). Empty when nothing is
    /// kept.
    fn clipboard_fan(&mut self) -> Vec<FanButton>;
    /// How long a mascot's fan would be, opened now.
    fn mascot_fan_count(&mut self, pill: &str) -> usize;
    /// A mascot's fan as it opens. The people on it are read now and kept
    /// until another fan opens.
    fn open_mascot_fan(&mut self, pill: &str) -> Vec<FanButton>;
    /// The fan that is open, as it stands now: the same buttons, the same people.
    fn refresh_mascot_fan(&mut self, pill: &str) -> Vec<FanButton>;
    fn mascot_status(&mut self, pill: &str) -> Option<RingLine>;
    fn mascot_artwork(&mut self, pill: &str) -> Option<String>;
    /// The pointer arrived on a mascot: ask now for what its fan will show.
    fn warm(&mut self, pill: &str);

    /// Every open app's windows, front to back, by item id, as they are
    /// when the ring opens. Empty when Settings says not to show them.
    fn windows(&mut self, composition: &Composition) -> HashMap<String, Vec<Window>>;
    /// Each app's own badge — its notifications — by item id, where the
    /// system says it. Empty where nothing does.
    fn notifications(&mut self, composition: &Composition) -> HashMap<String, String>;
    /// Asks for pictures of these windows. Each arrives, when it can be
    /// taken, through `RingCore::preview_arrived` with this `generation`.
    fn capture(&mut self, windows: &[Window], generation: u64);

    fn show(&mut self, snapshot: &RingSnapshot);
    fn patch(&mut self, patch: &RingPatch);
    fn hide(&mut self, animated: bool);
    /// The ring takes the keyboard, or gives it back.
    fn keys(&mut self, on: bool);
    fn sound(&mut self, name: &str);
    fn beep(&mut self);
    /// Runs a choice. The ring has been told to close by now.
    fn run(&mut self, choice: Choice);
    /// Runs a mascot's button that keeps the ring open. A line to show in
    /// the centre for a moment — the volume it set — or None.
    fn run_kept(&mut self, pill: &str, action: &str) -> Option<RingLine>;
    fn previous_app(&mut self);
    fn log(&mut self, line: String);
}

/// What the page was last told of the parts that change while the ring is open.
#[derive(Clone, PartialEq, Debug, Default)]
struct Told {
    slots: Vec<Option<RingSlot>>,
    end_count: usize,
    target: Option<usize>,
    fan: Option<RingFan>,
    filter: String,
    hint: String,
    detail: Option<RingLine>,
    artwork: Option<String>,
}

pub struct RingCore {
    machine: TriggerMachine,
    navigator: Navigator,
    geometry: Geometry,
    composition: Composition,
    icons: Vec<Option<String>>,
    center: Point,
    last_pointer: Option<Point>,
    aimed_at: f64,
    release_misses: u32,
    source: Option<Source>,
    target: Option<usize>,
    fan_slot: Option<usize>,
    fan: Vec<FanButton>,
    /// The open Clipboard fan whole: the manager, then every phrase. `fan` is
    /// those shown, `phrase_rows` phrases of them from `phrase_scroll`.
    clipboard: Vec<FanButton>,
    phrase_rows: usize,
    phrase_scroll: usize,
    fan_target: Option<usize>,
    filter: String,
    hint: &'static str,
    detail: Option<RingLine>,
    artwork: Option<String>,
    /// A line a button just earned — the volume it set — shown in the centre
    /// until the pointer moves on.
    flash: Option<RingLine>,
    seq: u64,
    has_keys: bool,
    /// Each open app's windows at this opening, by item id.
    windows: HashMap<String, Vec<Window>>,
    /// Pictures of windows, by handle, as image addresses.
    previews: HashMap<u64, String>,
    /// Windows whose picture has been asked for at this opening.
    pictured: HashSet<u64>,
    /// Each app's notification badge, by item id.
    notifications: HashMap<String, String>,
    /// Where the open fan's windows go, when the fan is an app's windows.
    layout: Option<Column>,
    column_scroll: usize,
    column_scrolled_at: f64,
    fan_target_since: f64,
    wheel: f64,
    /// The display's part the ring stands in: where a list has to fit.
    work: Rect,
    /// The page has been told to show the ring and not yet to put it away.
    /// Not the same as the machine being open: a release ends the gesture
    /// before what it chose is run.
    showing: bool,
    told: Told,
}

impl Default for RingCore {
    fn default() -> Self {
        RingCore {
            machine: TriggerMachine::default(),
            navigator: Navigator::default(),
            geometry: Geometry::new(c::TIERS[0]),
            composition: Composition { tier: c::TIERS[0], slots: vec![None; c::TIERS[0]], overflow: vec![], end_count: 0 },
            icons: vec![],
            center: Point { x: 0.0, y: 0.0 },
            last_pointer: None,
            aimed_at: 0.0,
            release_misses: 0,
            source: None,
            target: None,
            fan_slot: None,
            fan: vec![],
            fan_target: None,
            filter: String::new(),
            hint: "",
            detail: None,
            artwork: None,
            flash: None,
            seq: 0,
            has_keys: false,
            windows: HashMap::new(),
            previews: HashMap::new(),
            pictured: HashSet::new(),
            notifications: HashMap::new(),
            layout: None,
            column_scroll: 0,
            clipboard: Vec::new(),
            phrase_rows: 0,
            phrase_scroll: 0,
            column_scrolled_at: 0.0,
            fan_target_since: 0.0,
            wheel: 0.0,
            work: Rect { x: 0.0, y: 0.0, width: 0.0, height: 0.0 },
            showing: false,
            told: Told::default(),
        }
    }
}

const FAN_ITEM: Size = Size { width: c::FAN_ITEM_SIZE, height: c::FAN_ITEM_SIZE };

/// How much room a fan's button takes: a phrase's pill, or the disc every
/// other one is.
fn fan_size(button: &FanButton) -> Size {
    match &button.face.phrase {
        Some(phrase) => Size { width: phrase.width, height: c::PHRASE_PILL_HEIGHT },
        None => FAN_ITEM,
    }
}

/// The slots as the page draws them.
fn faces(
    composition: &Composition,
    icons: &[Option<String>],
    filter: &str,
    windows: &HashMap<String, Vec<Window>>,
    notifications: &HashMap<String, String>,
) -> Vec<Option<RingSlot>> {
    composition
        .slots
        .iter()
        .enumerate()
        .map(|(k, slot)| {
            slot.as_ref().map(|item| RingSlot {
                id: item.id.clone(),
                kind: item.kind.into(),
                title: item.title.clone(),
                icon: icons.get(k).cloned().flatten(),
                running: item.is_running,
                frontmost: item.is_frontmost,
                count: item.count,
                pill: (item.kind == Kind::Mascot).then(|| items::pill_of_mascot(&item.id).map(str::to_string)).flatten(),
                dimmed: !filter.is_empty() && !navigator::matches(&item.title, filter),
                badge: if item.kind == Kind::App { win::badge(windows.get(&item.id).map_or(0, Vec::len)) } else { None },
                notification: if item.kind == Kind::App {
                    win::notification_badge(notifications.get(&item.id).map(String::as_str))
                } else {
                    None
                },
            })
        })
        .collect()
}

/// The sequence no opening has: a rehearsal's, so that the page's answer to
/// one is never taken for an answer to a press.
pub const REHEARSAL: u64 = 0;

/// What a press in the middle of `work` would show, for a page to draw once
/// where nobody sees it. It opens nothing: no ring's state is touched, no
/// sound is asked for and the keyboard stays where it is.
///
/// It is aimed at Notchy with his fan out, so that the marker, the glow and
/// a fan's buttons have been drawn once too, and not only the slots.
pub fn rehearsal<H: Host>(host: &mut H, work: Rect) -> RingSnapshot {
    let composition = host.compose();
    let icons: Vec<Option<String>> = composition.slots.iter().map(|s| s.as_ref().and_then(|item| host.icon(item))).collect();
    let look = host.appearance();
    let notchy = composition.slots.iter().position(|s| s.as_ref().is_some_and(|item| item.kind == Kind::Notchy));
    let fan = notchy.and_then(|slot| {
        let items: Vec<RingFanItem> = host.notchy_fan().into_iter().map(|b| b.face).collect();
        (!items.is_empty()).then_some(RingFan { slot, items, target: Some(0), layout: None })
    });
    RingSnapshot {
        seq: REHEARSAL,
        slots: faces(&composition, &icons, "", &HashMap::new(), &HashMap::new()),
        end_count: composition.end_count,
        center: RingPoint { x: work.x + work.width / 2.0, y: work.y + work.height / 2.0 },
        look: look.look,
        dark: look.dark,
        accent: look.accent,
        reduce_motion: look.reduce_motion,
        target: notchy.or_else(|| composition.slots.iter().position(Option::is_some)),
        fan,
        filter: String::new(),
        hint: String::new(),
        detail: None,
        artwork: None,
    }
}

impl RingCore {
    pub fn is_open(&self) -> bool {
        self.machine.is_open()
    }

    /// Open, and waiting for a click rather than for a release.
    pub fn is_sticky(&self) -> bool {
        matches!(self.machine.phase(), Phase::Sticky { .. })
    }

    /// The ring has the keyboard: keys are its own until it closes.
    pub fn has_keys(&self) -> bool {
        self.has_keys
    }

    pub fn set_double_press(&mut self, on: bool) {
        self.machine.double_press_enabled = on;
    }

    // MARK: Input

    /// A press, a release, a click or Escape from whatever listens.
    pub fn input<H: Host>(&mut self, host: &mut H, input: Input) {
        if let Input::Press(source, _, _) = input {
            if !self.machine.is_open() {
                self.source = Some(source);
            }
        }
        if self.chooses_window(host, &input) {
            self.flush(host);
            return;
        }
        let outputs = self.machine.step(input);
        self.perform(host, outputs);
        self.flush(host);
    }

    /// A window's tile reaches further out than "never mind" begins, and a
    /// list beside the ring much further: letting go of the held trigger
    /// over one, or pressing it again over one in click mode, chooses it,
    /// however far from the ring that is.
    fn chooses_window<H: Host>(&mut self, host: &mut H, input: &Input) -> bool {
        let (Some(slot), Some(_)) = (self.fan_slot, self.layout.as_ref()) else { return false };
        let at = match (self.machine.phase(), input) {
            (Phase::Holding { source: held, .. }, Input::Release(s, p, _)) if held == *s => *p,
            (Phase::Sticky { .. }, Input::Press(_, p, _)) => *p,
            _ => return false,
        };
        let Some(k) = self.window_hit(at) else { return false };
        self.machine.reset();
        self.run_fan(host, slot, k);
        true
    }

    /// The listener was torn down and put back: a held trigger may have been
    /// let go without the ring hearing it.
    pub fn input_was_reset<H: Host>(&mut self, host: &mut H) {
        if matches!(self.machine.phase(), Phase::Holding { .. }) {
            self.close(host, true, "listener reset");
        }
    }

    fn perform<H: Host>(&mut self, host: &mut H, outputs: Vec<Output>) {
        for output in outputs {
            match output {
                Output::Open { at, sticky } => self.open(host, at, sticky),
                Output::Aim(v) => self.aim(host, v),
                Output::BecomeSticky => self.become_sticky(host),
                Output::Commit(v) => self.commit(host, v),
                Output::Close => self.close(host, true, "gesture"),
                Output::PreviousApp => host.previous_app(),
            }
        }
    }

    // MARK: Opening

    fn open<H: Host>(&mut self, host: &mut H, p: Point, sticky: bool) {
        let Some(work) = host.work_area(p) else {
            self.machine.reset();
            return;
        };
        let composition = host.compose();
        let geometry = Geometry::new(composition.tier);
        // Kept inside the screen with room for a fan beyond the band.
        self.center = geometry::clamp(p, geometry.placement_radius(), work);
        self.machine.placed(self.center, geometry.outer());

        self.icons = composition.slots.iter().map(|s| s.as_ref().and_then(|item| host.icon(item))).collect();
        // Counted as the ring opens: what each open app has, now.
        self.windows = host.windows(&composition);
        self.notifications = host.notifications(&composition);
        self.previews.clear();
        self.pictured.clear();
        self.layout = None;
        self.column_scroll = 0;
        self.wheel = 0.0;
        self.work = work;
        self.composition = composition;
        self.geometry = geometry;
        self.target = None;
        self.fan_slot = None;
        self.fan.clear();
        self.forget_phrases();
        self.fan_target = None;
        self.filter.clear();
        self.hint = if sticky { CLICK_TO_CHOOSE } else { "" };
        self.detail = None;
        self.artwork = None;
        self.flash = None;
        self.navigator = Navigator::default();
        self.last_pointer = None;
        self.release_misses = 0;
        self.seq += 1;

        let told = self.told_now();
        let look = host.appearance();
        host.show(&RingSnapshot {
            seq: self.seq,
            slots: told.slots.clone(),
            end_count: told.end_count,
            center: RingPoint { x: self.center.x, y: self.center.y },
            look: look.look,
            dark: look.dark,
            accent: look.accent,
            reduce_motion: look.reduce_motion,
            target: None,
            fan: None,
            filter: String::new(),
            hint: told.hint.clone(),
            detail: None,
            artwork: None,
        });
        self.told = told;
        self.showing = true;
        if sticky || self.source == Some(Source::Shortcut) {
            self.take_keys(host);
        }
        host.sound("peek");
        let items = self.composition.slots.iter().flatten().count();
        host.log(format!(
            "ring opened by {:?}{}: {items} items in {} slots",
            self.source,
            if sticky { " for clicking" } else { "" },
            self.composition.tier
        ));
    }

    fn become_sticky<H: Host>(&mut self, host: &mut H) {
        self.hint = CLICK_TO_CHOOSE;
        self.take_keys(host);
    }

    fn take_keys<H: Host>(&mut self, host: &mut H) {
        if !self.has_keys {
            self.has_keys = true;
            host.keys(true);
        }
    }

    // MARK: Following the pointer

    /// Called for every frame the ring is open, with where the pointer is.
    /// The Mac's display link: the aim follows, a fan opens where the pointer
    /// rests, and a release nobody reported is caught.
    pub fn tick<H: Host>(&mut self, host: &mut H, pointer: Point) {
        if !self.machine.is_open() {
            return;
        }
        if self.last_pointer != Some(pointer) {
            self.last_pointer = Some(pointer);
            let outputs = self.machine.step(Input::Move(pointer));
            self.perform(host, outputs);
            self.follow_fan(host, pointer);
        }
        if self.machine.is_open() {
            self.open_fan_on_dwell(host);
            self.warm_pictures(host);
            self.scroll_column_at_edge(host);
            self.catch_lost_release(host, pointer);
        }
        self.flush(host);
    }

    /// A release the listener never reported would leave the ring held for
    /// ever. The hardware's own state is the tie-breaker.
    fn catch_lost_release<H: Host>(&mut self, host: &mut H, p: Point) {
        let Phase::Holding { source, .. } = self.machine.phase() else {
            self.release_misses = 0;
            return;
        };
        self.release_misses = if host.is_down(source) { 0 } else { self.release_misses + 1 };
        if self.release_misses >= 2 {
            self.release_misses = 0;
            let release = Input::Release(source, p, host.now());
            if !self.chooses_window(host, &release) {
                let outputs = self.machine.step(release);
                self.perform(host, outputs);
            }
        }
    }

    // MARK: Aiming

    fn aim<H: Host>(&mut self, host: &mut H, v: Option<Vector>) {
        let Some(v) = v else {
            if self.fan_slot.is_none() {
                self.set_target(host, None);
            }
            return;
        };
        let slot = self.geometry.nearest_slot(geometry::angle_of(v), &self.composition.occupied());
        if self.fan_slot.is_some() && slot != self.fan_slot {
            let inside = self.last_pointer.is_some_and(|p| geometry::length(self.from_centre(p)) < self.geometry.outer());
            if inside {
                // Back inside the ring, pointing somewhere else: the fan folds.
                self.close_fan(host);
            }
        }
        if self.fan_slot.is_none() {
            self.set_target(host, slot);
        }
    }

    fn set_target<H: Host>(&mut self, host: &mut H, slot: Option<usize>) {
        if self.target == slot {
            return;
        }
        self.target = slot;
        self.aimed_at = host.now();
        self.navigator.pointer_focused(slot);
        self.flash = None;
        self.refresh_status(host);
        // The people a message service's fan shows are asked for as the
        // pointer arrives, so they are there when it opens.
        if let Some(pill) = self.mascot_pill(slot) {
            host.warm(&pill);
        }
    }

    fn from_centre(&self, p: Point) -> Vector {
        p.minus(self.center)
    }

    // MARK: Fans

    fn item(&self, slot: usize) -> Option<&Item> {
        self.composition.slots.get(slot).and_then(Option::as_ref)
    }

    fn fan_count<H: Host>(&self, host: &mut H, slot: usize) -> Option<usize> {
        let item = self.item(slot)?;
        match item.kind {
            // A fan with nothing in it is no fan: the slot is then chosen
            // like any other, rather than opening on an empty arc.
            Kind::Notchy => Some(host.notchy_fan_count()).filter(|n| *n > 0),
            Kind::Clipboard if self.fan_slot == Some(slot) => Some(self.clipboard.len()).filter(|n| *n > 0),
            Kind::Clipboard => Some(host.clipboard_fan().len()).filter(|n| *n > 0),
            Kind::More => Some(self.composition.overflow.len()).filter(|n| *n > 0),
            Kind::Mascot => {
                let pill = items::pill_of_mascot(&item.id)?;
                // An open fan is as long as it was opened.
                if self.fan_slot == Some(slot) {
                    return (!self.fan.is_empty()).then_some(self.fan.len());
                }
                let count = host.mascot_fan_count(pill);
                (count > 0).then_some(count)
            }
            Kind::App => {
                if self.fan_slot == Some(slot) {
                    return (!self.fan.is_empty()).then_some(self.fan.len());
                }
                let count = self.windows.get(&item.id).map_or(0, Vec::len);
                (count > 0).then_some(count)
            }
            _ => None,
        }
    }

    /// How many of the open Clipboard fan's phrases are past the ones shown.
    fn phrases_hidden(&self) -> usize {
        self.clipboard.len().saturating_sub(1 + self.phrase_rows)
    }

    /// The manager, then as many phrases as stand round the ring, from the
    /// one scrolled to.
    fn show_phrases(&mut self, from: usize) {
        self.phrase_scroll = from.min(self.phrases_hidden());
        self.fan = self.clipboard.iter().take(1).cloned().collect();
        self.fan.extend(self.clipboard.iter().skip(1 + self.phrase_scroll).take(self.phrase_rows).cloned());
    }

    /// An item of the whole Clipboard fan, brought on if it is not shown, as
    /// its place among those that are.
    fn reveal_phrase(&mut self, index: usize) -> usize {
        if self.clipboard.is_empty() || index == 0 {
            return index;
        }
        let count = self.clipboard.len() - 1;
        self.show_phrases(win::scroll_keeping(index - 1, self.phrase_scroll, self.phrase_rows, count));
        index - self.phrase_scroll
    }

    fn forget_phrases(&mut self) {
        self.clipboard.clear();
        self.phrase_rows = 0;
        self.phrase_scroll = 0;
    }

    /// The pill whose mascot stands in `slot`, or None for anything else.
    fn mascot_pill(&self, slot: Option<usize>) -> Option<String> {
        let item = self.item(slot?)?;
        if item.kind != Kind::Mascot {
            return None;
        }
        items::pill_of_mascot(&item.id).map(str::to_string)
    }

    /// The centre's second line and cover, for whatever is aimed at.
    fn refresh_status<H: Host>(&mut self, host: &mut H) {
        if self.layout.is_some() {
            self.artwork = None;
            let minimized = self.fan_target.and_then(|k| self.fan.get(k)).is_some_and(|b| match &b.run {
                FanRun::Window(w) => w.minimized,
                _ => false,
            });
            self.detail = minimized.then(|| RingLine { text: MINIMIZED.to_string(), translatable: true });
            return;
        }
        match self.mascot_pill(self.fan_slot.or(self.target)) {
            None => {
                self.detail = (self.phrases_hidden() > 0)
                    .then(|| RingLine { text: SCROLL_FOR_MORE.to_string(), translatable: true });
                self.artwork = None;
            }
            Some(pill) => {
                self.detail = self.flash.clone().or_else(|| host.mascot_status(&pill));
                self.artwork = host.mascot_artwork(&pill);
            }
        }
    }

    /// Something a mascot shows changed while the ring is open — a track, a
    /// connection, the player starting. The fan is rebuilt in place: same
    /// buttons, same slots, each as it stands now.
    pub fn pills_changed<H: Host>(&mut self, host: &mut H) {
        if !self.machine.is_open() {
            return;
        }
        self.refresh_mascots(host);
        self.flush(host);
    }

    fn refresh_mascots<H: Host>(&mut self, host: &mut H) {
        if let Some(pill) = self.mascot_pill(self.fan_slot) {
            self.fan = host.refresh_mascot_fan(&pill);
            if self.fan_target.is_some_and(|k| k >= self.fan.len()) {
                self.fan_target = None;
            }
        }
        self.refresh_status(host);
    }

    fn open_fan_on_dwell<H: Host>(&mut self, host: &mut H) {
        if self.fan_slot.is_some() {
            return;
        }
        let Some(t) = self.target else { return };
        if self.fan_count(host, t).is_none() {
            return;
        }
        // An app's windows only open for a pointer that rests on it: a flick
        // past the ring onto an app has always meant "open the app".
        let is_app = self.item(t).is_some_and(|i| i.kind == Kind::App);
        let past = !is_app
            && self.last_pointer.is_some_and(|p| geometry::length(self.from_centre(p)) > self.geometry.outer());
        if past || host.now() - self.aimed_at >= c::FAN_DWELL {
            self.open_fan(host, t);
        }
    }

    fn open_fan<H: Host>(&mut self, host: &mut H, slot: usize) {
        let Some(item) = self.item(slot).cloned() else { return };
        let fan = match item.kind {
            Kind::Notchy => host.notchy_fan(),
            Kind::Clipboard => host.clipboard_fan(),
            Kind::More => {
                let overflow = self.composition.overflow.clone();
                overflow
                    .into_iter()
                    .map(|o| FanButton {
                        face: RingFanItem {
                            id: o.id.clone(),
                            title: o.title.clone(),
                            translatable: false,
                            symbol: None,
                            icon: host.icon(&o),
                            available: true,
                            initials: None,
                            accent: None,
                            window: None,
                            phrase: None,
                        },
                        keeps_open: false,
                        run: FanRun::Item(o),
                    })
                    .collect()
            }
            Kind::App => {
                if self.open_window_fan(host, slot, &item) {
                    self.fan_target = None;
                    self.fan_slot = Some(slot);
                    self.target = Some(slot);
                    self.flash = None;
                    self.refresh_status(host);
                }
                return;
            }
            Kind::Mascot => {
                let Some(pill) = items::pill_of_mascot(&item.id) else { return };
                let fan = host.open_mascot_fan(pill);
                if fan.is_empty() {
                    return;
                }
                fan
            }
            _ => return,
        };
        if fan.is_empty() {
            return;
        }
        if item.kind == Kind::Clipboard {
            // Pills are wide where the arc runs across and low where it runs
            // down: how many stand round the ring depends on where it starts.
            let sizes: Vec<Size> = fan.iter().map(fan_size).collect();
            let round = self.geometry.fan_capacity(self.geometry.angle_of_slot(slot), &sizes);
            self.clipboard = fan;
            self.phrase_rows = round.saturating_sub(1).max(1);
            self.show_phrases(0);
        } else {
            self.fan = fan;
        }
        self.fan_target = None;
        self.fan_slot = Some(slot);
        self.target = Some(slot);
        self.flash = None;
        self.refresh_status(host);
    }

    fn close_fan<H: Host>(&mut self, host: &mut H) {
        self.fan_slot = None;
        self.fan.clear();
        self.forget_phrases();
        self.fan_target = None;
        self.layout = None;
        self.column_scroll = 0;
        self.wheel = 0.0;
        self.flash = None;
        self.refresh_status(host);
    }

    fn fan_hover(&self, p: Point) -> Option<usize> {
        let anchor = self.geometry.angle_of_slot(self.fan_slot?);
        if self.fan.iter().any(|b| b.face.phrase.is_some()) {
            let sizes: Vec<Size> = self.fan.iter().map(fan_size).collect();
            return self.geometry.fan_spot_hover(self.from_centre(p), anchor, &sizes);
        }
        self.geometry.fan_hover(self.from_centre(p), anchor, self.fan.len(), FAN_ITEM)
    }

    /// Whether `v` is on the icon standing in `slot`, rather than past the
    /// ring in its direction.
    fn is_on_icon(&self, v: Vector, slot: usize) -> bool {
        geometry::length(v) <= self.geometry.outer()
            && self.geometry.hover(v, &self.composition.occupied()) == Some(slot)
    }

    /// The Clipboard in `slot`, or None for anything else.
    fn clipboard_item(&self, slot: usize) -> Option<Item> {
        self.item(slot).filter(|item| item.kind == Kind::Clipboard).cloned()
    }

    fn follow_fan<H: Host>(&mut self, host: &mut H, p: Point) {
        if self.fan_slot.is_none() {
            return;
        }
        let k = if self.layout.is_some() { self.window_hit(p) } else { self.fan_hover(p) };
        if self.fan_target != k {
            self.fan_target = k;
            self.fan_target_since = host.now();
            if self.layout.is_some() {
                self.refresh_status(host);
            }
            // The volume a press just set belongs to that button.
            if self.flash.is_some() {
                self.flash = None;
                self.refresh_status(host);
            }
        }
    }

    // MARK: Choosing

    fn commit<H: Host>(&mut self, host: &mut H, v: Vector) {
        if let Some(slot) = self.fan_slot {
            if let Some(index) = self.fan_target {
                self.run_fan(host, slot, index);
                return;
            }
            // An app's windows are something extra on its slot: let go of
            // anything but one of them and it is the ring that is chosen.
            if self.layout.is_none() {
                match self.clipboard_item(slot).filter(|_| self.is_on_icon(v, slot)) {
                    // Let go on the Clipboard itself, its phrases open: the
                    // manager.
                    Some(item) => self.finish(host, Choice::Open(item)),
                    None => self.stay_open(host),
                }
                return;
            }
            self.close_fan(host);
        }
        match self.geometry.nearest_slot(geometry::angle_of(v), &self.composition.occupied()) {
            Some(slot) => self.commit_slot(host, slot),
            None => self.close(host, true, "nothing aimed"),
        }
    }

    fn commit_slot<H: Host>(&mut self, host: &mut H, slot: usize) {
        let Some(item) = self.item(slot).cloned() else {
            self.close(host, true, "empty slot");
            return;
        };
        // The Clipboard's icon, clicked, is the manager itself: its phrases
        // fan out on hover, and the manager is a click away there too.
        if !matches!(item.kind, Kind::App | Kind::Clipboard) && self.fan_count(host, slot).is_some() {
            // Flicked onto the Notchy slot, a mascot or "+n": what is inside
            // fans out and the ring stays for the next click.
            self.set_target(host, Some(slot));
            self.open_fan(host, slot);
            self.stay_open(host);
            return;
        }
        self.finish(host, Choice::Open(item));
    }

    fn run_fan<H: Host>(&mut self, host: &mut H, slot: usize, index: usize) {
        let Some(button) = self.fan.get(index).cloned() else {
            self.stay_open(host);
            return;
        };
        match button.run {
            FanRun::Mascot { action, person } => {
                let Some(pill) = self.mascot_pill(Some(slot)) else {
                    self.stay_open(host);
                    return;
                };
                if !button.face.available {
                    self.refuse(host);
                } else if button.keeps_open {
                    // The player's buttons are pressed in runs: the ring
                    // stays, in click mode, with the same buttons under the
                    // pointer.
                    self.flash = host.run_kept(&pill, &action);
                    self.refresh_mascots(host);
                    self.stay_open(host);
                } else {
                    self.finish(host, Choice::Mascot { pill, action, person });
                }
            }
            FanRun::Action(action) => {
                if button.face.available {
                    self.finish(host, Choice::Action(action));
                } else {
                    self.refuse(host);
                }
            }
            FanRun::Item(item) => self.finish(host, Choice::Open(item)),
            FanRun::Phrase(id) => self.finish(host, Choice::Phrase(id)),
            FanRun::Window(window) => match self.item(slot).cloned() {
                Some(item) => self.finish(host, Choice::Window { item, window }),
                None => self.stay_open(host),
            },
        }
    }

    /// A button that cannot be pressed right now. The ring stays, for
    /// clicking: a held trigger let go over one has already ended the gesture.
    fn refuse<H: Host>(&mut self, host: &mut H) {
        host.beep();
        self.stay_open(host);
    }

    /// The machine let go (a commit), but the ring has more to offer: back
    /// into click mode, where it was.
    fn stay_open<H: Host>(&mut self, host: &mut H) {
        self.machine.stay_open_for_click(self.center);
        self.hint = CLICK_TO_CHOOSE;
        self.take_keys(host);
    }

    /// Closes, then runs the choice, so an app coming forward never races
    /// the ring going away.
    fn finish<H: Host>(&mut self, host: &mut H, choice: Choice) {
        host.sound("blip");
        self.close(host, true, "chosen");
        host.run(choice);
    }

    // MARK: Closing

    pub fn close<H: Host>(&mut self, host: &mut H, animated: bool, reason: &str) {
        self.machine.reset();
        self.source = None;
        if self.has_keys {
            self.has_keys = false;
            host.keys(false);
        }
        self.fan_slot = None;
        self.fan.clear();
        self.forget_phrases();
        self.fan_target = None;
        self.target = None;
        self.flash = None;
        self.detail = None;
        self.artwork = None;
        self.layout = None;
        // Other apps' pictures live only while the ring is up.
        self.previews.clear();
        self.windows.clear();
        self.notifications.clear();
        if self.showing {
            self.showing = false;
            host.log(format!("ring closed: {reason}"));
            host.hide(animated);
        }
    }

    // MARK: Clicks and keys

    /// A button went down while the ring is open, anywhere.
    pub fn click<H: Host>(&mut self, host: &mut H, p: Point, right: bool) -> Option<usize> {
        if !self.machine.is_open() {
            return None;
        }
        if right {
            // The slot under the pointer, for the host to put a menu on.
            let slot = self.geometry.hover(self.from_centre(p), &self.composition.occupied())?;
            self.item(slot)?;
            self.set_target(host, Some(slot));
            self.flush(host);
            return Some(slot);
        }
        if let (Some(slot), Some(col)) = (self.fan_slot, self.layout) {
            if let Some(index) = self.window_hit(p) {
                self.run_fan(host, slot, index);
                self.flush(host);
                return None;
            }
            // Beside the column, but not on a card: nothing, rather than the
            // ring underneath deciding what a click far from it meant.
            let v = self.from_centre(p);
            let m = c::SCREEN_MARGIN;
            let f = col.frame;
            if v.dx >= f.x - m && v.dx <= f.x + f.width + m && v.dy >= f.y - m && v.dy <= f.y + f.height + m {
                return None;
            }
        } else if let Some(slot) = self.fan_slot {
            if let Some(index) = self.fan_hover(p) {
                self.run_fan(host, slot, index);
                self.flush(host);
                return None;
            }
            if self.is_on_icon(self.from_centre(p), slot) {
                // His fan is what he can do from here; a click on the mascot
                // himself is "take me there" — his card, in the island.
                if let Some(pill) = self.mascot_pill(Some(slot)) {
                    self.finish(host, Choice::Card(pill));
                    return None;
                }
                // The Clipboard's phrases are open because the pointer rests
                // on it: a click on the icon itself is still the manager.
                if let Some(item) = self.clipboard_item(slot) {
                    self.finish(host, Choice::Open(item));
                    return None;
                }
            }
        }
        if self.is_sticky() {
            let outputs = self.machine.step(Input::Click(p));
            self.perform(host, outputs);
        }
        self.flush(host);
        None
    }

    /// A menu is up over the ring: the ring waits under it, for a click, as
    /// it does after a quick press — a held trigger let go while the menu is
    /// open would otherwise choose whatever was aimed at.
    pub fn wait_under_menu<H: Host>(&mut self, host: &mut H) {
        if !self.machine.is_open() {
            return;
        }
        self.stay_open(host);
        self.flush(host);
    }

    /// What stands in a slot, for the host's menu.
    pub fn item_at(&self, slot: usize) -> Option<&Item> {
        self.item(slot)
    }

    /// A choice made in the host's menu: the ring closes and it runs.
    pub fn choose<H: Host>(&mut self, host: &mut H, choice: Choice) {
        self.finish(host, choice);
    }

    /// The shortcut for Settings, pressed while the ring has the keyboard.
    pub fn open_settings<H: Host>(&mut self, host: &mut H) {
        if !self.machine.is_open() {
            return;
        }
        self.close(host, false, "settings");
        host.run(Choice::Settings);
    }

    /// A key, while the ring has the keyboard. False when the ring is closed.
    pub fn key<H: Host>(&mut self, host: &mut H, key: Key) -> bool {
        if !self.machine.is_open() {
            return false;
        }
        // An app's windows are extra: Return on the app opens the app, and on
        // one of its windows (pointed at, or reached with the arrows) that one.
        if key == Key::Enter {
            if let (Some(slot), Some(_)) = (self.fan_slot, self.layout.as_ref()) {
                match self.fan_target {
                    Some(k) => self.run_fan(host, slot, k),
                    None => self.commit_slot(host, slot),
                }
                self.flush(host);
                return true;
            }
            // A list that scrolls under the arrows: Return takes what is lit.
            if let (true, Some(slot), Some(k)) = (self.phrases_hidden() > 0, self.fan_slot, self.fan_target) {
                self.run_fan(host, slot, k);
                self.flush(host);
                return true;
            }
            if let (None, Some(f)) = (self.navigator.fan_slot(), self.navigator.focus()) {
                if self.item(f).is_some_and(|i| i.kind == Kind::App) {
                    self.commit_slot(host, f);
                    self.flush(host);
                    return true;
                }
            }
        }
        // A list reads down: ↓ is the next row.
        let key = if key == Key::Down && self.navigator.fan_slot().is_some() && self.layout.is_some() {
            Key::Right
        } else {
            key
        };
        let titles: Vec<Option<String>> =
            self.composition.slots.iter().map(|s| s.as_ref().map(|item| item.title.clone())).collect();
        let counts: Vec<Option<usize>> = (0..titles.len()).map(|slot| self.fan_count(host, slot)).collect();
        let effect = self.navigator.handle(&key, &titles, |slot| counts.get(slot).copied().flatten());
        self.filter = self.navigator.filter().to_string();
        match effect {
            Effect::None => {}
            Effect::Focus(slot) => {
                if self.fan_slot.is_some() {
                    self.close_fan(host);
                }
                self.set_target(host, slot);
            }
            Effect::OpenFan(slot) => {
                self.set_target(host, Some(slot));
                self.open_fan(host, slot);
                if self.fan_slot == Some(slot) {
                    self.fan_target = Some(0);
                    self.keep_row_in_view();
                }
            }
            Effect::FocusFan(index) => {
                self.fan_target = Some(self.reveal_phrase(index));
                self.keep_row_in_view();
                if self.layout.is_some() {
                    self.refresh_status(host);
                }
            }
            Effect::CloseFan => self.close_fan(host),
            Effect::Commit(slot) => self.commit_slot(host, slot),
            Effect::CommitFan { slot, index } => self.run_fan(host, slot, index),
            Effect::Close => {
                let outputs = self.machine.step(Input::Escape);
                self.perform(host, outputs);
                if self.machine.is_open() {
                    self.close(host, true, "escape");
                }
            }
        }
        self.flush(host);
        true
    }

    // MARK: Windows

    /// Lays out the fan of `item`'s windows on `slot`. False when it has none.
    fn open_window_fan<H: Host>(&mut self, host: &mut H, slot: usize, item: &Item) -> bool {
        let windows = self.windows.get(&item.id).cloned().unwrap_or_default();
        if windows.is_empty() {
            return false;
        }
        self.fan = windows
            .iter()
            .map(|w| FanButton {
                face: RingFanItem {
                    id: w.id.clone(),
                    title: if w.title.is_empty() { item.title.clone() } else { w.title.clone() },
                    translatable: false,
                    symbol: None,
                    icon: None,
                    available: true,
                    initials: None,
                    accent: None,
                    window: Some(RingWindow { minimized: w.minimized, preview: None }),
                    phrase: None,
                },
                keeps_open: false,
                run: FanRun::Window(w.clone()),
            })
            .collect();
        self.layout = Some(win::column(&self.geometry, slot, windows.len(), self.center, self.work));
        self.column_scroll = 0;
        self.picture(host, &windows);
        true
    }

    /// The face the page draws: a window's with its picture, once there is one.
    fn face(&self, button: &FanButton) -> RingFanItem {
        let mut face = button.face.clone();
        if let (FanRun::Window(w), Some(window)) = (&button.run, face.window.as_mut()) {
            window.preview = self.previews.get(&w.handle).cloned();
        }
        face
    }

    fn wire_layout(&self, col: &Column) -> RingWindowLayout {
        RingWindowLayout {
            frame: RingRect { x: col.frame.x, y: col.frame.y, width: col.frame.width, height: col.frame.height },
            rows: col.rows,
            on_right: col.on_right,
            scroll: self.column_scroll,
        }
    }

    /// Pictures for these windows, each asked for once per opening.
    fn picture<H: Host>(&mut self, host: &mut H, windows: &[Window]) {
        let wanted: Vec<Window> = windows.iter().filter(|w| self.pictured.insert(w.handle)).cloned().collect();
        if !wanted.is_empty() {
            host.capture(&wanted, self.seq);
        }
    }

    /// A window's picture, taken. Dropped when it is for an earlier opening.
    pub fn preview_arrived<H: Host>(&mut self, host: &mut H, handle: u64, url: String, generation: u64) {
        if generation != self.seq || !self.machine.is_open() {
            return;
        }
        self.previews.insert(handle, url);
        self.flush(host);
    }

    /// The pictures start being taken halfway through the wait for the fan,
    /// so they are there when it opens — and not for every app a flick
    /// sweeps across.
    fn warm_pictures<H: Host>(&mut self, host: &mut H) {
        if self.fan_slot.is_some() {
            return;
        }
        let Some(t) = self.target else { return };
        let Some(item) = self.item(t).filter(|i| i.kind == Kind::App) else { return };
        if host.now() - self.aimed_at < c::FAN_DWELL / 2.0 {
            return;
        }
        if let Some(windows) = self.windows.get(&item.id).cloned() {
            self.picture(host, &windows);
        }
    }

    /// The window fan's item under a point.
    fn window_hit(&self, p: Point) -> Option<usize> {
        let col = self.layout.as_ref()?;
        win::row(self.from_centre(p), col, self.column_scroll, self.fan.len())
    }

    fn keep_row_in_view(&mut self) {
        if let (Some(col), Some(t)) = (self.layout.as_ref(), self.fan_target) {
            self.column_scroll = win::scroll_keeping(t, self.column_scroll, col.rows, self.fan.len());
        }
    }

    /// Resting on the last row shown of a longer list shows the next one,
    /// and on the first, the one before.
    fn scroll_column_at_edge<H: Host>(&mut self, host: &mut H) {
        let (Some(col), Some(t)) = (self.layout.as_ref(), self.fan_target) else { return };
        let rows = col.rows;
        let now = host.now();
        if now - self.column_scrolled_at < win::COLUMN_SCROLL_INTERVAL
            || now - self.fan_target_since < win::COLUMN_SCROLL_INTERVAL
        {
            return;
        }
        if t + 1 == self.column_scroll + rows && self.column_scroll + rows < self.fan.len() {
            self.column_scroll += 1;
        } else if t == self.column_scroll && self.column_scroll > 0 {
            self.column_scroll -= 1;
        } else {
            return;
        }
        self.column_scrolled_at = now;
        if let Some(p) = self.last_pointer {
            self.follow_fan(host, p);
        }
    }

    /// The wheel over the ring, in rows (positive: towards the end): the
    /// list beside it scrolls, or the phrases round it when there are more
    /// than fit.
    pub fn wheel<H: Host>(&mut self, host: &mut H, rows: f64) {
        if self.layout.is_none() && self.phrases_hidden() == 0 {
            return;
        }
        self.wheel += rows;
        let steps = self.wheel.trunc();
        if steps == 0.0 {
            return;
        }
        self.wheel -= steps;
        let to = |at: usize, top: usize| (at as i64 + steps as i64).clamp(0, top as i64) as usize;
        if let Some(col) = self.layout.as_ref() {
            self.column_scroll = to(self.column_scroll, self.fan.len().saturating_sub(col.rows));
        } else {
            self.show_phrases(to(self.phrase_scroll, self.phrases_hidden()));
        }
        if let Some(p) = self.last_pointer {
            self.follow_fan(host, p);
        }
        self.flush(host);
    }

    // MARK: Telling the page

    fn told_now(&self) -> Told {
        Told {
            slots: faces(&self.composition, &self.icons, &self.filter, &self.windows, &self.notifications),
            end_count: self.composition.end_count,
            target: self.target,
            fan: self.fan_slot.map(|slot| RingFan {
                slot,
                items: self.fan.iter().map(|b| self.face(b)).collect(),
                target: self.fan_target,
                layout: self.layout.as_ref().map(|l| self.wire_layout(l)),
            }),
            filter: self.filter.clone(),
            hint: self.hint.to_string(),
            detail: self.detail.clone(),
            artwork: self.artwork.clone(),
        }
    }

    /// Tells the page what changed since it was last told, if anything did.
    fn flush<H: Host>(&mut self, host: &mut H) {
        if !self.machine.is_open() {
            return;
        }
        let now = self.told_now();
        let was = &self.told;
        let patch = RingPatch {
            slots: (now.slots != was.slots).then(|| now.slots.clone()),
            end_count: (now.end_count != was.end_count).then_some(now.end_count),
            target: (now.target != was.target).then_some(now.target),
            fan: (now.fan != was.fan).then(|| now.fan.clone()),
            filter: (now.filter != was.filter).then(|| now.filter.clone()),
            hint: (now.hint != was.hint).then(|| now.hint.clone()),
            detail: (now.detail != was.detail).then(|| now.detail.clone()),
            artwork: (now.artwork != was.artwork).then(|| now.artwork.clone()),
        };
        if !patch.is_empty() {
            host.patch(&patch);
            self.told = now;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::app_ring::items::Group;
    use crate::app_ring::phrases::{self, Phrase};

    const MUSIC: &str = "integration_music";

    /// A machine around the ring that remembers what it was asked.
    struct Fake {
        clock: f64,
        composition: Composition,
        down: bool,
        has_track: bool,
        volume: u32,
        shown: Vec<RingSnapshot>,
        patches: Vec<RingPatch>,
        hidden: Vec<bool>,
        keys: Vec<bool>,
        sounds: Vec<String>,
        beeps: usize,
        ran: Vec<Choice>,
        kept: Vec<String>,
        warmed: Vec<String>,
        windows: HashMap<String, Vec<Window>>,
        notifications: HashMap<String, String>,
        captured: Vec<u64>,
        phrases: usize,
    }

    fn item(id: &str, kind: Kind, group: Group) -> Item {
        Item {
            id: id.into(), kind, title: id.into(), path: None, app_id: None, group,
            is_running: false, is_frontmost: false, is_hidden: false, count: 0,
        }
    }

    impl Fake {
        /// Eight slots: Files at 12 o'clock, Safari and Chrome after it, and
        /// from the end the bin, Notchy and Now Playing's mascot.
        fn new() -> Fake {
            let mut slots: Vec<Option<Item>> = vec![None; 8];
            slots[0] = Some(item("files", Kind::App, Group::Start));
            slots[1] = Some(item("safari", Kind::App, Group::Start));
            slots[2] = Some(item("chrome", Kind::App, Group::Start));
            slots[5] = Some(item(&items::mascot_id(MUSIC), Kind::Mascot, Group::End));
            slots[6] = Some(item(items::NOTCHY_ID, Kind::Notchy, Group::End));
            slots[7] = Some(item(items::TRASH_ID, Kind::Trash, Group::End));
            Fake {
                clock: 100.0,
                composition: Composition { tier: 8, slots, overflow: vec![], end_count: 3 },
                down: true,
                has_track: true,
                volume: 50,
                shown: vec![], patches: vec![], hidden: vec![], keys: vec![], sounds: vec![],
                beeps: 0, ran: vec![], kept: vec![], warmed: vec![],
                windows: HashMap::new(), notifications: HashMap::new(), captured: vec![],
                phrases: 0,
            }
        }

        fn button(id: &str, available: bool, keeps_open: bool, run: FanRun) -> FanButton {
            FanButton {
                face: RingFanItem {
                    id: id.into(), title: id.into(), translatable: true, symbol: Some(id.into()), icon: None,
                    available, initials: None, accent: None,
                    window: None,
                    phrase: None,
                },
                keeps_open,
                run,
            }
        }

        fn music_fan(&self) -> Vec<FanButton> {
            let mascot = |a: &str| FanRun::Mascot { action: a.into(), person: None };
            vec![
                Fake::button("volumeDown", true, true, mascot("volumeDown")),
                Fake::button("nextTrack", self.has_track, true, mascot("nextTrack")),
                Fake::button("openInbox", true, false, mascot("openInbox")),
            ]
        }

        /// The last thing the page was told about a key, or None if it never was.
        fn last<T>(&self, pick: impl Fn(&RingPatch) -> Option<T>) -> Option<T> {
            self.patches.iter().rev().find_map(pick)
        }
    }

    impl Host for Fake {
        fn now(&self) -> f64 { self.clock }
        fn work_area(&mut self, _at: Point) -> Option<Rect> {
            Some(Rect { x: 0.0, y: 0.0, width: 1600.0, height: 1000.0 })
        }
        fn compose(&mut self) -> Composition { self.composition.clone() }
        fn icon(&mut self, item: &Item) -> Option<String> {
            (item.kind == Kind::App).then(|| format!("icon:{}", item.id))
        }
        fn appearance(&mut self) -> Appearance {
            Appearance { look: "glass", dark: true, accent: None, reduce_motion: false }
        }
        fn is_down(&mut self, _source: Source) -> bool { self.down }
        fn notchy_fan_count(&mut self) -> usize { 2 }
        fn clipboard_fan(&mut self) -> Vec<FanButton> {
            let phrase = |k: usize| Phrase { id: k.to_string(), title: format!("Phrase {k}"), badge: "Boa tarde".into() };
            phrases::fan(&(0..self.phrases).map(phrase).collect::<Vec<_>>())
        }
        fn notchy_fan(&mut self) -> Vec<FanButton> {
            vec![
                Fake::button("settings", true, false, FanRun::Action("settings".into())),
                Fake::button("nextTrack", false, false, FanRun::Action("nextTrack".into())),
            ]
        }
        fn mascot_fan_count(&mut self, _pill: &str) -> usize { 3 }
        fn open_mascot_fan(&mut self, _pill: &str) -> Vec<FanButton> { self.music_fan() }
        fn refresh_mascot_fan(&mut self, _pill: &str) -> Vec<FanButton> { self.music_fan() }
        fn mascot_status(&mut self, _pill: &str) -> Option<RingLine> {
            Some(RingLine { text: "A song".into(), translatable: false })
        }
        fn mascot_artwork(&mut self, _pill: &str) -> Option<String> { Some("cover".into()) }
        fn warm(&mut self, pill: &str) { self.warmed.push(pill.into()); }
        fn windows(&mut self, _composition: &Composition) -> HashMap<String, Vec<Window>> { self.windows.clone() }
        fn notifications(&mut self, _composition: &Composition) -> HashMap<String, String> { self.notifications.clone() }
        fn capture(&mut self, windows: &[Window], _generation: u64) {
            self.captured.extend(windows.iter().map(|w| w.handle));
        }
        fn show(&mut self, snapshot: &RingSnapshot) { self.shown.push(snapshot.clone()); }
        fn patch(&mut self, patch: &RingPatch) { self.patches.push(patch.clone()); }
        fn hide(&mut self, animated: bool) { self.hidden.push(animated); }
        fn keys(&mut self, on: bool) { self.keys.push(on); }
        fn sound(&mut self, name: &str) { self.sounds.push(name.into()); }
        fn beep(&mut self) { self.beeps += 1; }
        fn run(&mut self, choice: Choice) { self.ran.push(choice); }
        fn run_kept(&mut self, _pill: &str, action: &str) -> Option<RingLine> {
            self.kept.push(action.into());
            if action == "volumeDown" {
                self.volume -= 6;
                return Some(RingLine { text: format!("Volume {} %", self.volume), translatable: false });
            }
            None
        }
        fn previous_app(&mut self) {}
        fn log(&mut self, _line: String) {}
    }

    const AT: Point = Point { x: 800.0, y: 500.0 };

    /// Where slot `k` of an eight-slot ring sits, `scale` of the way out.
    fn toward(k: usize, distance: f64) -> Point {
        let v = geometry::offset(Geometry::new(8).angle_of_slot(k), distance);
        Point { x: AT.x + v.dx, y: AT.y + v.dy }
    }

    fn press_at(core: &mut RingCore, host: &mut Fake, p: Point) {
        let t = host.clock;
        core.input(host, Input::Press(Source::Middle, p, t));
    }

    fn release_at(core: &mut RingCore, host: &mut Fake, p: Point) {
        let t = host.clock;
        core.input(host, Input::Release(Source::Middle, p, t));
    }

    fn held() -> (RingCore, Fake) {
        let mut host = Fake::new();
        let mut core = RingCore::default();
        press_at(&mut core, &mut host, AT);
        (core, host)
    }

    /// `n` windows on Chrome (slot 2), the last one minimised.
    fn with_windows(n: usize) -> (RingCore, Fake) {
        let mut host = Fake::new();
        let list = (0..n as u64)
            .map(|k| Window { id: format!("w{k}"), title: format!("Page {k}"), minimized: k + 1 == n as u64, handle: 100 + k })
            .collect();
        host.windows.insert("chrome".into(), list);
        let mut core = RingCore::default();
        press_at(&mut core, &mut host, AT);
        (core, host)
    }

    /// Rests the pointer on Chrome long enough for its windows to fan out.
    fn rest_on_chrome(core: &mut RingCore, host: &mut Fake) {
        let on = toward(2, 146.0 - 34.0);
        core.tick(host, on);
        host.clock += c::FAN_DWELL + 0.01;
        core.tick(host, on);
    }

    #[test]
    fn an_open_app_wears_how_many_windows_it_has() {
        let (_core, host) = with_windows(3);
        let slots = &host.shown[0].slots;
        assert_eq!(slots[2].as_ref().unwrap().badge.as_deref(), Some("3"));
        assert_eq!(slots[1].as_ref().unwrap().badge, None, "no window, no number");
        assert_eq!(slots[5].as_ref().unwrap().badge, None, "a mascot has none");
    }

    #[test]
    fn an_app_with_notifications_wears_them_in_red() {
        let mut host = Fake::new();
        host.notifications.insert("safari".into(), "1,234".into());
        host.notifications.insert("chrome".into(), "0".into());
        let mut core = RingCore::default();
        press_at(&mut core, &mut host, AT);
        let slots = &host.shown[0].slots;
        assert_eq!(slots[1].as_ref().unwrap().notification.as_deref(), Some("99+"));
        assert_eq!(slots[2].as_ref().unwrap().notification, None, "nothing waiting, no badge");
    }

    #[test]
    fn resting_on_an_app_fans_out_its_windows() {
        let (mut core, mut host) = with_windows(3);
        rest_on_chrome(&mut core, &mut host);
        let fan = host.last(|p| p.fan.clone()).flatten().expect("a fan");
        assert_eq!(fan.slot, 2);
        assert_eq!(fan.items.len(), 3);
        let layout = fan.layout.as_ref().expect("a column");
        assert!(layout.on_right && layout.rows == 3, "a card each, beside the ring on Chrome's side");
        assert!(fan.items[2].window.as_ref().unwrap().minimized);
        assert_eq!(host.captured, vec![100, 101, 102], "their pictures are asked for once");
        // A picture arrives and the tile shows it.
        let seq = host.shown[0].seq;
        core.preview_arrived(&mut host, 101, "data:png".into(), seq);
        let fan = host.last(|p| p.fan.clone()).flatten().unwrap();
        assert_eq!(fan.items[1].window.as_ref().unwrap().preview.as_deref(), Some("data:png"));
        // One for an earlier opening is dropped.
        let before = host.patches.len();
        core.preview_arrived(&mut host, 100, "old".into(), seq + 7);
        assert_eq!(host.patches.len(), before);
    }

    #[test]
    fn a_flick_past_the_ring_onto_an_app_still_opens_the_app() {
        let (mut core, mut host) = with_windows(3);
        let far = toward(2, 146.0 + 40.0);
        core.tick(&mut host, far);
        release_at(&mut core, &mut host, far);
        assert!(matches!(host.ran.last(), Some(Choice::Open(item)) if item.id == "chrome"));
    }

    #[test]
    fn letting_go_over_a_window_far_out_brings_that_window_forward() {
        let (mut core, mut host) = with_windows(3);
        rest_on_chrome(&mut core, &mut host);
        let Some(Some(fan)) = host.last(|p| p.fan.clone()) else { panic!("a fan") };
        let f = fan.layout.unwrap().frame;
        // Out past where "never mind" begins, on the third card's far edge.
        let p = Point { x: AT.x + f.x + f.width + win::COLUMN_GAP - 1.0, y: AT.y + f.y + win::row_top(2) + 10.0 };
        assert!(geometry::length(p.minus(AT)) > 146.0 + c::CANCEL_BEYOND);
        core.tick(&mut host, p);
        release_at(&mut core, &mut host, p);
        assert!(matches!(host.ran.last(), Some(Choice::Window { window, .. }) if window.handle == 102));
    }

    #[test]
    fn letting_go_on_the_app_with_its_windows_out_opens_the_app() {
        let (mut core, mut host) = with_windows(3);
        rest_on_chrome(&mut core, &mut host);
        release_at(&mut core, &mut host, toward(2, 146.0 - 34.0));
        assert!(matches!(host.ran.last(), Some(Choice::Open(item)) if item.id == "chrome"));
    }

    #[test]
    fn many_windows_make_a_list_that_scrolls() {
        let (mut core, mut host) = with_windows(25);
        rest_on_chrome(&mut core, &mut host);
        let fan = host.last(|p| p.fan.clone()).flatten().unwrap();
        let layout = fan.layout.unwrap();
        assert_eq!((layout.rows, layout.scroll), (win::COLUMN_CARDS_MAX, 0));
        core.wheel(&mut host, 3.4);
        let layout = host.last(|p| p.fan.clone()).flatten().unwrap().layout.unwrap();
        assert_eq!(layout.scroll, 3, "whole rows, the rest kept for the next turn");
        core.wheel(&mut host, 100.0);
        let layout = host.last(|p| p.fan.clone()).flatten().unwrap().layout.unwrap();
        assert_eq!(layout.scroll, 25 - win::COLUMN_CARDS_MAX, "never past the end");
    }

    #[test]
    fn return_on_an_app_opens_it_and_up_goes_into_its_windows() {
        let (mut core, mut host) = with_windows(2);
        release_at(&mut core, &mut host, AT); // quick: open for clicking
        core.key(&mut host, Key::Right);
        core.key(&mut host, Key::Right);
        core.key(&mut host, Key::Right);
        core.key(&mut host, Key::Up);
        let fan = host.last(|p| p.fan.clone()).flatten().expect("↑ opens the windows");
        assert_eq!((fan.slot, fan.target), (2, Some(0)));
        core.key(&mut host, Key::Enter);
        assert!(matches!(host.ran.last(), Some(Choice::Window { window, .. }) if window.handle == 100));

        let (mut core, mut host) = with_windows(2);
        release_at(&mut core, &mut host, AT);
        for _ in 0..3 {
            core.key(&mut host, Key::Right);
        }
        core.key(&mut host, Key::Enter);
        assert!(matches!(host.ran.last(), Some(Choice::Open(item)) if item.id == "chrome"), "Return on the app opens it");
    }

    #[test]
    fn a_press_opens_the_ring_where_the_pointer_is() {
        let (core, host) = held();
        assert!(core.is_open() && !core.is_sticky() && !core.has_keys());
        let shown = &host.shown[0];
        assert_eq!((shown.seq, shown.center, shown.end_count), (1, RingPoint { x: 800.0, y: 500.0 }, 3));
        assert_eq!(shown.slots.len(), 8);
        assert_eq!(shown.slots[0].as_ref().unwrap().icon.as_deref(), Some("icon:files"));
        assert_eq!(shown.slots[5].as_ref().unwrap().pill.as_deref(), Some(MUSIC));
        assert_eq!(shown.hint, "");
        assert_eq!(host.sounds, ["peek"]);
    }

    #[test]
    fn a_rehearsal_is_what_a_press_would_show_and_opens_nothing() {
        let mut host = Fake::new();
        let drawn = rehearsal(&mut host, Rect { x: 0.0, y: 0.0, width: 1600.0, height: 1000.0 });
        assert_eq!((drawn.seq, drawn.center), (REHEARSAL, RingPoint { x: 800.0, y: 500.0 }));
        assert!(host.shown.is_empty() && host.sounds.is_empty() && host.keys.is_empty());
        let (_, pressed) = held();
        assert_eq!(drawn.slots, pressed.shown[0].slots);
        // Aimed at Notchy, with his fan out.
        let fan = drawn.fan.expect("a fan");
        assert_eq!((drawn.target, fan.slot, fan.items.len(), fan.target), (Some(6), 6, 2, Some(0)));
        // No opening is ever numbered as one.
        assert_ne!(pressed.shown[0].seq, REHEARSAL);
    }

    #[test]
    fn a_flick_and_release_opens_what_was_aimed_at() {
        let (mut core, mut host) = held();
        core.tick(&mut host, toward(1, 90.0));
        assert_eq!(host.last(|p| p.target), Some(Some(1)));
        host.clock += 0.5;
        release_at(&mut core, &mut host, toward(1, 90.0));
        assert!(!core.is_open());
        assert_eq!(host.hidden, [true]);
        assert!(matches!(&host.ran[..], [Choice::Open(item)] if item.id == "safari"));
        assert_eq!(host.sounds, ["peek", "blip"]);
    }

    #[test]
    fn a_ring_opened_against_an_edge_keeps_room_for_a_fan() {
        let mut host = Fake::new();
        let mut core = RingCore::default();
        press_at(&mut core, &mut host, Point { x: 3.0, y: 500.0 });
        assert_eq!(host.shown[0].center.x, Geometry::new(8).placement_radius() + c::SCREEN_MARGIN);
    }

    #[test]
    fn resting_on_a_mascot_opens_its_fan() {
        let (mut core, mut host) = held();
        core.tick(&mut host, toward(5, 90.0));
        assert_eq!(host.warmed, [MUSIC]);
        assert_eq!(host.last(|p| p.detail.clone()).unwrap().unwrap().text, "A song");
        assert!(host.last(|p| p.fan.clone()).is_none(), "not before the pointer has rested");
        host.clock += c::FAN_DWELL + 0.01;
        core.tick(&mut host, toward(5, 90.0));
        let fan = host.last(|p| p.fan.clone()).unwrap().unwrap();
        assert_eq!((fan.slot, fan.items.len(), fan.target), (5, 3, None));
    }

    /// Slot 5's fan, open, with the pointer on its button `k`.
    fn on_fan_button(k: usize) -> (RingCore, Fake, Point) {
        let (mut core, mut host) = held();
        core.tick(&mut host, toward(5, 90.0));
        host.clock += c::FAN_DWELL + 0.01;
        core.tick(&mut host, toward(5, 90.0));
        let g = Geometry::new(8);
        let v = g.fan_arc(g.angle_of_slot(5), 3, FAN_ITEM)[k];
        let p = Point { x: AT.x + v.dx, y: AT.y + v.dy };
        core.tick(&mut host, p);
        assert_eq!(host.last(|p| p.fan.clone()).unwrap().unwrap().target, Some(k));
        (core, host, p)
    }

    #[test]
    fn a_players_button_runs_and_the_ring_stays() {
        let (mut core, mut host, p) = on_fan_button(0);
        host.clock += 0.4;
        release_at(&mut core, &mut host, p);
        assert!(core.is_open() && core.is_sticky() && core.has_keys());
        assert_eq!(host.kept, ["volumeDown"]);
        assert_eq!(host.last(|p| p.detail.clone()).unwrap().unwrap().text, "Volume 44 %");
        assert_eq!(host.last(|p| p.hint.clone()).unwrap(), CLICK_TO_CHOOSE);
        // Pressed in runs: every click is another step.
        core.click(&mut host, p, false);
        core.click(&mut host, p, false);
        assert_eq!(host.kept.len(), 3);
        assert_eq!(host.last(|p| p.detail.clone()).unwrap().unwrap().text, "Volume 32 %");
        assert!(host.hidden.is_empty() && host.ran.is_empty());
    }

    /// The Clipboard on slot 4, its fan opened by resting on it.
    fn with_phrases(n: usize) -> (RingCore, Fake) {
        let mut host = Fake::new();
        host.phrases = n;
        host.composition.slots[4] = Some(item(items::CLIPBOARD_ID, Kind::Clipboard, Group::Start));
        let mut core = RingCore::default();
        press_at(&mut core, &mut host, AT);
        core.tick(&mut host, toward(4, 90.0));
        host.clock += c::FAN_DWELL + 0.01;
        core.tick(&mut host, toward(4, 90.0));
        (core, host)
    }

    fn fan_ids(host: &Fake) -> Vec<String> {
        host.last(|p| p.fan.clone()).unwrap().unwrap().items.into_iter().map(|i| i.id).collect()
    }

    #[test]
    fn every_phrase_kept_is_on_the_clipboards_fan() {
        for n in [1, 8, 9, 10, 15] {
            let (_core, host) = with_phrases(n);
            let fan = host.last(|p| p.fan.clone()).unwrap().unwrap();
            assert!(fan.items[0].phrase.is_none() && fan.items[1..].iter().all(|i| i.phrase.is_some()), "a disc, then pills");
            let ids = fan_ids(&host);
            assert_eq!(ids.len(), n + 1, "{n} phrases and the manager");
            assert_eq!((ids[0].as_str(), ids[n].as_str()), ("clipboard", format!("phrase:{}", n - 1).as_str()));
            assert!(host.last(|p| p.detail.clone()).flatten().is_none(), "nothing more to scroll to");
        }
    }

    #[test]
    fn more_phrases_than_fit_are_reached_by_the_wheel_and_the_arrows() {
        let (mut core, mut host) = with_phrases(200);
        let shown = fan_ids(&host).len() - 1;
        assert!(shown >= 15 && shown < 200, "{shown} at once");
        assert_eq!(host.last(|p| p.detail.clone()).unwrap().unwrap().text, SCROLL_FOR_MORE);
        core.wheel(&mut host, 3.0);
        let ids = fan_ids(&host);
        assert_eq!((ids[0].as_str(), ids[1].as_str()), ("clipboard", "phrase:3"), "the manager stays");
        core.wheel(&mut host, 500.0);
        assert_eq!(fan_ids(&host).last().unwrap(), "phrase:199");
        core.wheel(&mut host, -500.0);
        assert_eq!(fan_ids(&host)[1], "phrase:0");

        // One arrow past the last one shown brings on the next.
        core.close(&mut host, false, "test");
        host.down = false;
        let t = host.clock;
        core.input(&mut host, Input::Press(Source::Shortcut, AT, t));
        core.input(&mut host, Input::Release(Source::Shortcut, AT, t + 0.05));
        while core.navigator.focus() != Some(4) {
            assert!(core.key(&mut host, Key::Right));
        }
        core.key(&mut host, Key::Up);
        for _ in 0..=shown {
            core.key(&mut host, Key::Right);
        }
        let fan = host.last(|p| p.fan.clone()).unwrap().unwrap();
        assert_eq!(fan.items[fan.target.unwrap()].id, format!("phrase:{shown}"));
        core.key(&mut host, Key::Enter);
        assert!(matches!(host.ran.last(), Some(Choice::Phrase(id)) if *id == shown.to_string()), "what is lit is copied");
    }

    /// The middle of the Clipboard fan's item `k`, where the page draws it.
    fn on_phrase(host: &Fake, k: usize) -> Point {
        let fan = host.last(|p| p.fan.clone()).unwrap().unwrap();
        let sizes: Vec<Size> = fan
            .items
            .iter()
            .map(|i| i.phrase.as_ref().map_or(FAN_ITEM, |p| Size { width: p.width, height: c::PHRASE_PILL_HEIGHT }))
            .collect();
        let g = Geometry::new(8);
        let v = g.fan_spots(g.angle_of_slot(fan.slot), &sizes)[k];
        Point { x: AT.x + v.dx, y: AT.y + v.dy }
    }

    #[test]
    fn the_pill_under_the_pointer_is_the_phrase_that_is_copied() {
        for k in 0..=7 {
            let (mut core, mut host) = with_phrases(7);
            let p = on_phrase(&host, k);
            core.tick(&mut host, p);
            assert_eq!(host.last(|p| p.fan.clone()).unwrap().unwrap().target, Some(k));
            host.clock += 0.4;
            release_at(&mut core, &mut host, p);
            assert!(!core.is_open());
            let chosen = if k == 0 { Choice::Action("clipboard".into()) } else { Choice::Phrase((k - 1).to_string()) };
            assert_eq!(host.ran, [chosen]);
        }
    }

    /// A click on the icon is the clipboard itself, however far its phrases got.
    #[test]
    fn the_clipboards_icon_opens_the_manager_with_its_phrases_out_or_not() {
        let opens_the_manager = |host: &Fake| {
            assert!(matches!(&host.ran[..], [Choice::Open(item)] if item.kind == Kind::Clipboard), "{:?}", host.ran);
        };
        // Let go on it, its phrases out.
        let (mut core, mut host) = with_phrases(3);
        host.clock += 0.4;
        release_at(&mut core, &mut host, toward(4, 90.0));
        assert!(!core.is_open());
        opens_the_manager(&host);

        // Let go on it before they came out.
        let mut host = Fake::new();
        host.phrases = 3;
        host.composition.slots[4] = Some(item(items::CLIPBOARD_ID, Kind::Clipboard, Group::Start));
        let mut core = RingCore::default();
        press_at(&mut core, &mut host, AT);
        host.clock += 0.4;
        core.tick(&mut host, toward(4, 90.0));
        release_at(&mut core, &mut host, toward(4, 90.0));
        assert!(!core.is_open());
        opens_the_manager(&host);

        // Clicked, in click mode, its phrases out.
        let mut host = Fake::new();
        host.phrases = 3;
        host.down = false;
        host.composition.slots[4] = Some(item(items::CLIPBOARD_ID, Kind::Clipboard, Group::Start));
        let mut core = RingCore::default();
        let t = host.clock;
        core.input(&mut host, Input::Press(Source::Shortcut, AT, t));
        core.input(&mut host, Input::Release(Source::Shortcut, AT, t + 0.05));
        core.tick(&mut host, toward(4, 90.0));
        host.clock += c::FAN_DWELL + 0.01;
        core.tick(&mut host, toward(4, 90.0));
        assert_eq!(fan_ids(&host).len(), 4);
        core.click(&mut host, toward(4, 90.0), false);
        assert!(!core.is_open());
        opens_the_manager(&host);
    }

    /// The Mac once left the ring on screen here, with nobody holding it.
    #[test]
    fn letting_go_on_a_greyed_button_keeps_the_ring_for_clicking() {
        let mut probe = Fake::new();
        probe.has_track = false;
        let (mut core, mut host) = (RingCore::default(), probe);
        press_at(&mut core, &mut host, AT);
        core.tick(&mut host, toward(5, 90.0));
        host.clock += c::FAN_DWELL + 0.01;
        core.tick(&mut host, toward(5, 90.0));
        let g = Geometry::new(8);
        let v = g.fan_arc(g.angle_of_slot(5), 3, FAN_ITEM)[1];
        let p = Point { x: AT.x + v.dx, y: AT.y + v.dy };
        core.tick(&mut host, p);
        host.clock += 0.4;
        release_at(&mut core, &mut host, p);
        assert_eq!(host.beeps, 1);
        assert!(core.is_open() && core.is_sticky(), "still open, and something still listens");
        assert!(host.kept.is_empty() && host.ran.is_empty() && host.hidden.is_empty());
        assert!(core.key(&mut host, Key::Escape));
        assert!(!core.is_open());
    }

    #[test]
    fn a_button_that_leaves_closes_the_ring_and_runs() {
        let (mut core, mut host, p) = on_fan_button(2);
        host.clock += 0.4;
        release_at(&mut core, &mut host, p);
        assert!(!core.is_open());
        assert_eq!(host.ran, [Choice::Mascot { pill: MUSIC.into(), action: "openInbox".into(), person: None }]);
        assert_eq!(host.keys, Vec::<bool>::new());
    }

    /// A face is chosen by who it is: the list it came from may have moved on
    /// by the time the choice is run.
    #[test]
    fn a_face_on_a_fan_is_chosen_by_who_it_is() {
        let (mut core, mut host, p) = on_fan_button(2);
        core.fan[2] = Fake::button("person:0", true, false, FanRun::Mascot { action: "person".into(), person: Some("u-ana".into()) });
        host.clock += 0.4;
        release_at(&mut core, &mut host, p);
        assert_eq!(
            host.ran,
            [Choice::Mascot { pill: MUSIC.into(), action: "person".into(), person: Some("u-ana".into()) }]
        );
    }

    #[test]
    fn a_click_on_the_mascot_with_his_fan_open_opens_his_card() {
        let (mut core, mut host, p) = on_fan_button(0);
        host.clock += 0.4;
        release_at(&mut core, &mut host, p);
        let on_mascot = toward(5, Geometry::new(8).outer() - 20.0);
        core.tick(&mut host, on_mascot);
        core.click(&mut host, on_mascot, false);
        assert_eq!(host.ran, [Choice::Card(MUSIC.into())]);
        assert_eq!(host.keys, [true, false]);
    }

    #[test]
    fn back_inside_pointing_elsewhere_folds_the_fan() {
        let (mut core, mut host, _) = on_fan_button(0);
        core.tick(&mut host, toward(1, 90.0));
        assert_eq!(host.last(|p| p.fan.clone()), Some(None));
        assert_eq!(host.last(|p| p.target), Some(Some(1)));
        assert_eq!(host.last(|p| p.detail.clone()), Some(None));
    }

    #[test]
    fn a_quick_press_waits_for_a_click_and_takes_the_keyboard() {
        let (mut core, mut host) = held();
        host.clock += 0.1;
        release_at(&mut core, &mut host, AT);
        assert!(core.is_sticky() && core.has_keys());
        assert_eq!(host.keys, [true]);
        assert_eq!(host.last(|p| p.hint.clone()).unwrap(), CLICK_TO_CHOOSE);

        // Typing narrows the ring and aims at what is left.
        assert!(core.key(&mut host, Key::Text("ch".into())));
        assert_eq!(host.last(|p| p.filter.clone()).unwrap(), "ch");
        assert_eq!(host.last(|p| p.target), Some(Some(2)));
        let slots = host.last(|p| p.slots.clone()).unwrap();
        assert!(slots[1].as_ref().unwrap().dimmed && !slots[2].as_ref().unwrap().dimmed);

        assert!(core.key(&mut host, Key::Enter));
        assert!(matches!(&host.ran[..], [Choice::Open(item)] if item.id == "chrome"));
        assert_eq!(host.keys, [true, false]);
    }

    #[test]
    fn a_trigger_let_go_unheard_is_caught() {
        let (mut core, mut host) = held();
        core.tick(&mut host, toward(1, 90.0));
        host.down = false;
        host.clock += 1.0;
        core.tick(&mut host, toward(1, 90.0));
        assert!(core.is_open(), "one miss is not enough");
        core.tick(&mut host, toward(1, 90.0));
        assert!(!core.is_open());
        assert!(matches!(&host.ran[..], [Choice::Open(item)] if item.id == "safari"));
    }

    #[test]
    fn a_right_click_names_the_slot_and_closes_nothing() {
        let (mut core, mut host) = held();
        host.clock += 0.1;
        release_at(&mut core, &mut host, AT);
        let slot = core.click(&mut host, toward(2, Geometry::new(8).outer() - 20.0), true);
        assert_eq!(slot, Some(2));
        assert_eq!(core.item_at(2).unwrap().id, "chrome");
        assert!(core.is_open());
        core.choose(&mut host, Choice::Settings);
        assert!(!core.is_open());
        assert_eq!(host.ran, [Choice::Settings]);
    }

    #[test]
    fn the_page_is_told_nothing_twice() {
        let (mut core, mut host) = held();
        core.tick(&mut host, toward(1, 90.0));
        let told = host.patches.len();
        core.tick(&mut host, toward(1, 90.0));
        core.tick(&mut host, toward(1, 91.0));
        assert_eq!(host.patches.len(), told);
    }
}
