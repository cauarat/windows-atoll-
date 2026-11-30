//! What a press, a move and a release mean — `AppRingTrigger.swift`: the
//! gesture machine and the button gate, run against the Mac's own scenarios
//! (tests/fixtures/app-ring/gesture.json).
//!
//! Points are global and y-down, in logical pixels. Time is in seconds on any
//! clock that only goes forward.

use super::catalog as c;
use super::geometry::{length, Point, Vector};
use std::collections::HashMap;

/// What opened the ring. The names are the Mac's (`AppRingTriggerSource`):
/// the fixtures use them, and the log does.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Source {
    Middle,
    Side,
    Shortcut,
    /// Three fingers on a Mac trackpad. Never produced here — Windows and
    /// Linux turn that tap into the middle click — and kept so the Mac's
    /// scenarios run unchanged.
    TrackpadClick,
    TrackpadTap,
    /// "Show the ring", in Settings.
    Button,
}

impl Source {
    pub fn named(name: &str) -> Option<Source> {
        Some(match name {
            "middle" => Source::Middle,
            "side" => Source::Side,
            "shortcut" => Source::Shortcut,
            "trackpadClick" => Source::TrackpadClick,
            "trackpadTap" => Source::TrackpadTap,
            "button" => Source::Button,
            _ => return None,
        })
    }
}

/// What the input layer tells the machine.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Input {
    /// The trigger went down: a mouse button, the shortcut.
    Press(Source, Point, f64),
    /// That trigger came back up.
    Release(Source, Point, f64),
    Move(Point),
    /// A click while the ring is open for clicking.
    Click(Point),
    Escape,
}

/// What the machine asks for. Whether a direction lands on a slot is the
/// controller's business: it knows the ring. The machine only knows phases.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Output {
    /// Show the ring for a press at this point; `sticky` when it opens for
    /// clicking straight away.
    Open { at: Point, sticky: bool },
    /// The direction to aim along, measured from the press point while held
    /// and from the ring's centre while open for clicking. None: no target.
    Aim(Option<Vector>),
    /// Released quickly without aiming: stay up for a click.
    BecomeSticky,
    /// Run whatever this direction lands on.
    Commit(Vector),
    Close,
    /// Pressed twice, quickly, in the middle: back to the app before.
    PreviousApp,
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Phase {
    Idle,
    Holding { source: Source, from: Point, since: f64 },
    Sticky { pressed_at: Point, opened_at: f64 },
}

/// Turns presses, moves and releases into "open", "aim", "commit" and "close".
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct TriggerMachine {
    phase: Phase,
    /// The ring's centre once the controller has placed it (it may move off
    /// the press point to stay on screen) and its outer radius.
    center: Point,
    outer: f64,
    far: bool,
    pub double_press_enabled: bool,
}

impl Default for TriggerMachine {
    fn default() -> Self {
        TriggerMachine {
            phase: Phase::Idle,
            center: Point { x: 0.0, y: 0.0 },
            outer: 0.0,
            far: false,
            double_press_enabled: c::DEFAULT_DOUBLE_PRESS,
        }
    }
}

impl TriggerMachine {
    pub fn phase(&self) -> Phase {
        self.phase
    }

    pub fn is_open(&self) -> bool {
        self.phase != Phase::Idle
    }

    /// The controller placed the ring.
    pub fn placed(&mut self, center: Point, outer: f64) {
        self.center = center;
        self.outer = outer;
    }

    /// A commit that opened a fan (the Notchy slot, "+n") keeps the ring up
    /// for the next click. Dated far enough back that it is never mistaken
    /// for the first half of a double press.
    pub fn stay_open_for_click(&mut self, at: Point) {
        self.phase = Phase::Sticky { pressed_at: at, opened_at: f64::NEG_INFINITY };
        self.far = false;
    }

    /// The controller closed the ring for a reason of its own: a commit from
    /// the keyboard, a desktop change, the master switch.
    pub fn reset(&mut self) {
        self.phase = Phase::Idle;
        self.far = false;
    }

    pub fn step(&mut self, input: Input) -> Vec<Output> {
        match (self.phase, input) {
            (Phase::Idle, Input::Press(source, p, t)) => {
                // A button somewhere: nothing is held, so there is nothing to
                // flick with — it opens for clicking.
                if source == Source::TrackpadTap || source == Source::Button {
                    self.phase = Phase::Sticky { pressed_at: p, opened_at: t };
                    return vec![Output::Open { at: p, sticky: true }];
                }
                self.phase = Phase::Holding { source, from: p, since: t };
                self.far = false;
                vec![Output::Open { at: p, sticky: false }]
            }
            (Phase::Idle, _) => vec![],

            (Phase::Holding { from, .. }, Input::Move(q)) => {
                self.far = self.is_far(q);
                let v = q.minus(from);
                let aimed = !self.far && length(v) > c::DEAD_ZONE;
                vec![Output::Aim(if aimed { Some(v) } else { None })]
            }
            (Phase::Holding { source, from, since }, Input::Release(s, q, t)) => {
                if s != source {
                    return vec![];
                }
                if self.is_far(q) {
                    self.phase = Phase::Idle;
                    return vec![Output::Close];
                }
                let v = q.minus(from);
                if length(v) > c::DEAD_ZONE {
                    self.phase = Phase::Idle;
                    return vec![Output::Commit(v)];
                }
                if t - since <= c::QUICK_PRESS {
                    self.phase = Phase::Sticky { pressed_at: from, opened_at: since };
                    return vec![Output::BecomeSticky];
                }
                // Held, then let go without going anywhere: "never mind".
                self.phase = Phase::Idle;
                vec![Output::Close]
            }
            (Phase::Holding { .. }, Input::Escape) => {
                self.phase = Phase::Idle;
                vec![Output::Close]
            }
            // Another source pressing or releasing while one is held, or a
            // click: the held trigger owns the gesture.
            (Phase::Holding { .. }, _) => vec![],

            (Phase::Sticky { .. }, Input::Move(q)) => {
                let v = q.minus(self.center);
                vec![Output::Aim(if self.in_reach(v) { Some(v) } else { None })]
            }
            (Phase::Sticky { .. }, Input::Click(q)) => {
                let v = q.minus(self.center);
                self.phase = Phase::Idle;
                if self.in_reach(v) { vec![Output::Commit(v)] } else { vec![Output::Close] }
            }
            (Phase::Sticky { pressed_at, opened_at }, Input::Press(_, q, t)) => {
                self.phase = Phase::Idle;
                let from_press = q.minus(pressed_at);
                if self.double_press_enabled && t - opened_at <= c::DOUBLE_PRESS && length(from_press) <= c::DEAD_ZONE {
                    return vec![Output::Close, Output::PreviousApp];
                }
                let v = q.minus(self.center);
                if self.in_reach(v) { vec![Output::Commit(v)] } else { vec![Output::Close] }
            }
            (Phase::Sticky { .. }, Input::Escape) => {
                self.phase = Phase::Idle;
                vec![Output::Close]
            }
            // The release of the press that made it sticky, or of a second
            // press that already closed it: nothing to do.
            (Phase::Sticky { .. }, Input::Release(..)) => vec![],
        }
    }

    fn is_far(&self, q: Point) -> bool {
        self.outer > 0.0 && length(q.minus(self.center)) > self.outer + c::CANCEL_BEYOND
    }

    fn in_reach(&self, v: Vector) -> bool {
        let d = length(v);
        d > c::DEAD_ZONE && d < self.outer + c::STICKY_REACH
    }
}

/// What the hook does with one button event.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Decision {
    /// Let the event through untouched.
    Pass,
    /// Swallow it. `report` says whether the ring needs to hear about it.
    Swallow { report: bool },
}

/// Decides, on the hook's thread, which button events the ring takes and
/// which go on to the app under the pointer.
///
/// The one rule that matters: a release goes where its press went. A press the
/// ring swallowed has its release swallowed too, or the app below gets an
/// orphan up; a press that went to the app has its release go to the app too,
/// or the app is left believing a button is still down. A release nobody saw
/// pressed passes — a stray up is harmless, a swallowed one is not.
#[derive(Clone, PartialEq, Debug, Default)]
pub struct ButtonGate {
    /// Button or key → owned by the ring.
    owners: HashMap<i64, bool>,
}

impl ButtonGate {
    /// A trigger went down. `pass_through`: the app under the pointer is one
    /// the user lets keep its middle click.
    pub fn trigger_down(&mut self, id: i64, ring_open: bool, pass_through: bool) -> Decision {
        if self.owners.get(&id) == Some(&true) {
            return Decision::Swallow { report: false }; // key repeat
        }
        if !ring_open && pass_through {
            self.owners.insert(id, false);
            return Decision::Pass;
        }
        self.owners.insert(id, true);
        Decision::Swallow { report: true }
    }

    pub fn up(&mut self, id: i64) -> Decision {
        match self.owners.remove(&id) {
            Some(true) => Decision::Swallow { report: true },
            _ => Decision::Pass,
        }
    }

    /// A drag (or a repeat) of a button already down.
    pub fn dragged(&self, id: i64) -> Decision {
        if self.owns(id) { Decision::Swallow { report: true } } else { Decision::Pass }
    }

    pub fn owns(&self, id: i64) -> bool {
        self.owners.get(&id) == Some(&true)
    }

    /// The hardware says nothing is held, or the hook was put back after
    /// being removed: forget everything, so nothing stays swallowed.
    pub fn reset(&mut self) {
        self.owners.clear();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    const SCENARIOS: &str = include_str!("../../../../tests/fixtures/app-ring/gesture.json");

    fn num(v: &Value) -> f64 {
        v.as_f64().expect("a number")
    }

    fn input(a: &[Value]) -> Input {
        match a[0].as_str().expect("a kind") {
            kind @ ("press" | "release") => {
                let source = Source::named(a[1].as_str().unwrap()).expect("a known source");
                let p = Point { x: num(&a[2]), y: num(&a[3]) };
                let t = num(&a[4]);
                if kind == "press" { Input::Press(source, p, t) } else { Input::Release(source, p, t) }
            }
            "move" => Input::Move(Point { x: num(&a[1]), y: num(&a[2]) }),
            "click" => Input::Click(Point { x: num(&a[1]), y: num(&a[2]) }),
            "escape" => Input::Escape,
            other => panic!("unknown input {other}"),
        }
    }

    fn output(a: &[Value]) -> Output {
        match a[0].as_str().expect("a kind") {
            "open" => Output::Open { at: Point { x: num(&a[1]), y: num(&a[2]) }, sticky: a[3].as_bool().unwrap_or(false) },
            "aim" => {
                if a.len() > 1 && !a[1].is_null() {
                    Output::Aim(Some(Vector { dx: num(&a[1]), dy: num(&a[2]) }))
                } else {
                    Output::Aim(None)
                }
            }
            "becomeSticky" => Output::BecomeSticky,
            "commit" => Output::Commit(Vector { dx: num(&a[1]), dy: num(&a[2]) }),
            "close" => Output::Close,
            "previousApp" => Output::PreviousApp,
            other => panic!("unknown output {other}"),
        }
    }

    fn near(a: Vector, b: Vector) -> bool {
        (a.dx - b.dx).abs() <= 0.01 && (a.dy - b.dy).abs() <= 0.01
    }

    fn same(got: &[Output], want: &[Output]) -> bool {
        got.len() == want.len()
            && got.iter().zip(want).all(|(g, w)| match (g, w) {
                (Output::Aim(Some(p)), Output::Aim(Some(q))) | (Output::Commit(p), Output::Commit(q)) => near(*p, *q),
                _ => g == w,
            })
    }

    #[test]
    fn the_macs_scenarios() {
        let file: Value = serde_json::from_str(SCENARIOS).expect("gesture.json parses");
        let outer = num(&file["outer"]);
        let scenarios = file["scenarios"].as_array().expect("scenarios");
        assert!(scenarios.len() >= 17, "every scenario the Mac runs");
        for scenario in scenarios {
            let name = scenario["name"].as_str().unwrap_or("?");
            let mut m = TriggerMachine::default();
            if let Some(dp) = scenario["doublePress"].as_bool() {
                m.double_press_enabled = dp;
            }
            for (k, step) in scenario["steps"].as_array().expect("steps").iter().enumerate() {
                let got = m.step(input(step["in"].as_array().expect("in")));
                let want: Vec<Output> =
                    step["out"].as_array().expect("out").iter().map(|o| output(o.as_array().unwrap())).collect();
                assert!(same(&got, &want), "{name} — step {k}: got {got:?}, want {want:?}");
                if let Some(p) = step["place"].as_array() {
                    m.placed(Point { x: num(&p[0]), y: num(&p[1]) }, outer);
                }
            }
        }
    }

    #[test]
    fn a_release_goes_where_its_press_went() {
        let mut g = ButtonGate::default();
        assert_eq!(g.trigger_down(2, false, false), Decision::Swallow { report: true }, "a middle press opens the ring and is swallowed");
        assert_eq!(g.dragged(2), Decision::Swallow { report: true }, "its drags are the ring's");
        assert_eq!(g.up(2), Decision::Swallow { report: true }, "so is its release");
        assert_eq!(g.up(2), Decision::Pass, "a release nobody saw pressed passes");
        assert_eq!(g.trigger_down(2, false, true), Decision::Pass, "in a pass-through app the press goes to the app");
        assert_eq!(g.dragged(2), Decision::Pass, "with its drags");
        assert_eq!(g.up(2), Decision::Pass, "and its release");
        assert_eq!(g.trigger_down(2, true, true), Decision::Swallow { report: true }, "with the ring open, the ring takes it anyway");
        assert_eq!(g.trigger_down(2, true, false), Decision::Swallow { report: false }, "a repeat of a held key is swallowed quietly");
        assert!(g.owns(2), "the gate knows what it holds");
        g.reset();
        assert!(!g.owns(2) && g.up(2) == Decision::Pass, "after a reset nothing stays swallowed");
    }
}
