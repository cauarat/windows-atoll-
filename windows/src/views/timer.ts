// The timer card: set a length and start it, watch the one that is running,
// answer the one that ran out, or choose the sound it ends with — port of
// FocusTimerView.swift.
//
// The clock lives in `FocusTimer`, not here: every view is built once and kept,
// so a ticker of this one's own would run while something else is on screen.
// This draws it, and only ticks while it is the card being looked at.

import { AlarmPlayer } from "../core/alarmPlayer";
import { ALARM_SOUNDS, alarmGroup, alarmSound } from "../core/alarmSound";
import { Bridge } from "../core/bridge";
import { clockText } from "../core/hydrationText";
import { t } from "../core/i18n";
import { State } from "../core/state";
import { FocusTimer, TIMER_COLOR, TIMER_LABEL, TIMER_OVER, TIMER_PRESETS } from "../core/timer";
import { clock, length, nextTick } from "../core/timerFace";
import { LAST_S } from "../core/timerLight";
import { TimerRing } from "../island/timerLight";
import { h, svg } from "./dom";
import { ICONS } from "./icons";
import { pop } from "./timerBadge";
import { buildWheels } from "./timerWheels";
import type { ViewActions, ViewHost } from "./views";

const GREY = "#8E939C";
const AMBER = "#FFBE3D";

interface Face {
  el: HTMLElement;
  /** Says what there is to say now. Only the face being looked at is asked:
   *  one that is fading out goes on saying what it said. */
  draw(live: boolean): void;
  /** Another takes its place, or nobody is looking any more. */
  leave?(): void;
}

/** `home` is the same card drawn as Home rather than as the timer's own tab. */
export function buildTimer(actions: ViewActions, home = false): ViewHost {
  let live = false;
  let choosing = false;

  const pick = buildPick((on) => actions.focusField(on), () => { choosing = true; draw(); });
  const sounds = buildSounds(() => { choosing = false; AlarmPlayer.endPreview(); draw(); });
  const running = buildRunning();
  const alarm = buildAlarm();
  const faces = [pick, sounds, running, alarm];

  const el = h("div", { class: "view timer" }, h("div", { class: "timer-wrap" }, ...faces.map((f) => f.el)));

  let shown: Face | null = null;

  function draw() {
    if (FocusTimer.isEngaged) choosing = false;
    const face = FocusTimer.isActive ? running : FocusTimer.isRinging ? alarm : choosing ? sounds : pick;
    // Said before it is shown, so it does not come in saying something old.
    face.draw(live);
    if (face === shown) return;
    shown?.leave?.();
    shown = face;
    for (const f of faces) f.el.classList.toggle("on", f === face);
  }

  // The island builds its cards again when the language changes; the one this
  // was then stops listening.
  let placed = false;

  function changed() {
    if (placed && !el.isConnected) {
      for (const off of listening) off();
      if (live) leave();
      return;
    }
    placed ||= el.isConnected;
    const { mode, view, settings } = State;
    const looking = mode === "expanded" && view === (home ? "overview" : "timer")
      && (!home || settings.homeContent === "timer");
    if (looking) {
      // Somebody who left while listening comes back to the timer.
      if (!live) choosing = false;
      live = true;
      draw();
    } else if (live) leave();
  }

  function leave() {
    live = false;
    shown?.leave?.();
    AlarmPlayer.endPreview();
  }

  draw();
  const listening = [State.subscribe(changed), FocusTimer.subscribe(changed), AlarmPlayer.subscribe(changed)];
  return { el, sync: changed };
}

const say = (el: HTMLElement, text: string) => {
  if (el.textContent !== text) el.textContent = text;
};

const bell = (size: number) => {
  const el = h("span", { class: "t-bell" }, svg(ICONS.bell, size), svg(ICONS.bellSlash, size));
  return { el, sounds: (on: boolean) => el.classList.toggle("off", !on) };
};

/** Three bars going up and down: this is what you are hearing. */
const bars = () => h("span", { class: "t-bars", "aria-hidden": "true" }, h("i"), h("i"), h("i"));

/** One thing to do later, instead of whatever was. */
function later() {
  let id: number | null = null;
  const clear = () => {
    if (id != null) window.clearTimeout(id);
    id = null;
  };
  return {
    clear,
    at(ms: number, fn: () => void) {
      clear();
      id = window.setTimeout(() => { id = null; fn(); }, ms);
    },
  };
}

// ── Nothing running: set a length ─────────────────────────────────────────────

function buildPick(keyboard: (on: boolean) => void, chooseSound: () => void): Face {
  const wheels = buildWheels(keyboard);
  const minute = later();

  // A preset turns the wheels rather than starting, so Start is always the
  // thing that starts something.
  const presets = TIMER_PRESETS.map((p) => ({
    kind: p.kind,
    el: h("button", { class: "t-preset", style: `--k:${TIMER_COLOR[p.kind]}`, onclick: () => FocusTimer.load(p.minutes) },
      h("b", { text: t(TIMER_LABEL[p.kind]) }), h("i", { text: t("%lld min", p.minutes) })),
  }));

  const rings = bell(14);
  const at = h("span", { class: "at" });
  const name = h("b");
  const start = h("button", { class: "t-start", text: t("Start"), onclick: () => FocusTimer.startFromPicker() });

  const el = h("div", { class: "t-face t-pick" }, wheels.el,
    h("div", { class: "t-side" },
      h("div", { class: "t-presets" }, ...presets.map((p) => p.el)),
      h("button", { class: "t-sound", "aria-description": t("Sound when it ends"), onclick: chooseSound },
        rings.el, at, name, svg(ICONS.chevronRight, 12, { stroke: 2.6 })),
      start));

  function ends(live: boolean) {
    const ahead = FocusTimer.pickerTotal * 1000, rings = Date.now() + ahead;
    say(at, ahead > 0 ? t("Rings at %@", clockText(rings)) : t("Pick a time"));
    // The minute it would ring at changes once a minute, on the second it does.
    if (live && ahead > 0) minute.at(60_000 - (rings % 60_000) + 20, () => ends(live));
    else minute.clear();
  }

  return {
    el,
    draw(live) {
      wheels.sync(live);
      for (const p of presets) p.el.setAttribute("aria-pressed", String(p.kind === FocusTimer.pickerKind));
      rings.sounds(State.settings.soundEnabled);
      say(name, t(alarmSound(State.settings.alarmSound).name));
      start.disabled = FocusTimer.pickerTotal <= 0;
      ends(live);
    },
    leave() {
      minute.clear();
      wheels.leave();
    },
  };
}

// ── Counting ──────────────────────────────────────────────────────────────────

function buildRunning(): Face {
  const tick = later();
  const label = h("span");
  const rings = bell(12);
  const at = h("span");
  const ends = h("span", { class: "ends" }, rings.el, at);
  const figures = h("div", { class: "t-clock", role: "timer" });
  const ring = new TimerRing(31, 3.4);
  const play = svg(ICONS.play, 26), pause = svg(ICONS.pause, 26);
  const toggle = h("button", {
    class: "t-round main",
    onclick: () => (FocusTimer.isPaused ? FocusTimer.resume() : FocusTimer.pause()),
  }, ring.el, play, pause);

  const el = h("div", { class: "t-face t-run" },
    h("div", { class: "t-left" }, h("div", { class: "t-line" }, label, ends), figures),
    h("button", { class: "t-round", text: "+1", "aria-label": t("+1 min"), onclick: () => FocusTimer.extend() }),
    toggle,
    h("button", { class: "t-round", "aria-label": t("Cancel"), onclick: () => FocusTimer.stop() }, svg(ICONS.xmark, 17)));
  ring.setLive(false);

  /** The number last popped, or 0 when it is not one of the last ten. */
  let popped = 0;

  function draw(live: boolean) {
    const { isPaused, kind, endsAtEpoch } = FocusTimer;
    const left = FocusTimer.shown, last = left <= LAST_S, number = Math.ceil(left);
    el.style.setProperty("--t-tone", isPaused ? GREY : last ? AMBER : TIMER_COLOR[kind]);
    say(label, t(isPaused ? "Paused" : last ? "Almost there" : TIMER_LABEL[kind]));
    ends.style.display = endsAtEpoch != null && !last ? "" : "none";
    if (endsAtEpoch != null) say(at, clockText(endsAtEpoch));
    rings.sounds(State.settings.soundEnabled);
    say(figures, last ? String(number) : clock(left));
    play.style.display = isPaused ? "" : "none";
    pause.style.display = isPaused ? "none" : "";
    toggle.setAttribute("aria-label", t(isPaused ? "Resume" : "Pause"));
    ring.setLive(live);

    const popping = last ? number : 0;
    if (live && popping && popping !== popped) pop(figures);
    popped = popping;
    if (live && FocusTimer.isRunning) tick.at(nextTick(FocusTimer.remaining) * 1000, () => draw(live));
    else tick.clear();
  }

  return {
    el,
    draw,
    leave() {
      tick.clear();
      ring.setLive(false);
      popped = 0;
    },
  };
}

// ── The time is up ────────────────────────────────────────────────────────────

function buildAlarm(): Face {
  const title = h("h4");
  const total = h("span");
  const muted = svg(ICONS.bellSlash, 13);
  const playing = bars();
  const said = h("span");

  const el = h("div", { class: "t-face t-alarm" },
    h("div", {}, title, h("p", {}, total, muted, playing, said)),
    h("div", { class: "t-answers" },
      h("button", { text: t("Repeat"), onclick: () => FocusTimer.repeatLast() }),
      h("button", { class: "stop", text: t("Stop"), onclick: () => FocusTimer.stop() })));

  return {
    el,
    draw() {
      const { alarm } = FocusTimer;
      if (!alarm) return;
      say(title, t(TIMER_OVER[alarm.kind]));
      say(total, length(alarm.total));
      muted.style.display = alarm.heard ? "none" : "";
      playing.style.display = alarm.heard && alarm.fresh ? "" : "none";
      say(said, !alarm.heard ? "" : alarm.fresh
        ? t(alarmSound(State.settings.alarmSound).name)
        : `· ${t("stopped ringing by itself")}`);
    },
  };
}

// ── The sound it ends with ────────────────────────────────────────────────────

function buildSounds(back: () => void): Face {
  let christmas = false;
  /** Nobody has seen it since it was last put away: it opens on the group the
   *  chosen sound is in. */
  let fresh = true;

  const tab = (name: string, value: boolean) => ({
    value,
    el: h("button", { text: t(name), onclick: () => { christmas = value; draw(); } }),
  });
  const tabs = [tab("Normal", false), tab("Christmas", true)];

  const choices = ALARM_SOUNDS.map((s) => ({
    sound: s,
    el: h("button", {
      onclick: () => {
        // Clicking plays it and chooses it: the last one heard is the one kept.
        const { playing } = AlarmPlayer;
        if (playing?.use === "preview" && playing.id === s.id) {
          AlarmPlayer.endPreview();
          return;
        }
        State.settings.alarmSound = s.id;
        void Bridge.saveSettings(State.settings);
        AlarmPlayer.preview(s.id);
        draw();
      },
    }, h("span", { text: t(s.name) }), bars(), svg(ICONS.check, 12, { stroke: 3.2 })),
  }));
  const grids = [false, true].map((value) => {
    const group = new Set(alarmGroup(value));
    return { value, el: h("div", { class: "t-grid" }, ...choices.filter((c) => group.has(c.sound)).map((c) => c.el)) };
  });

  const el = h("div", { class: "t-face t-sounds" },
    h("div", { class: "t-top" },
      h("button", { class: "back", onclick: back }, svg(ICONS.chevronLeft, 14, { stroke: 2.6 }), t("Sound when it ends")),
      h("div", { class: "t-tabs" }, ...tabs.map((x) => x.el))),
    ...grids.map((g) => g.el));

  function draw() {
    const chosen = alarmSound(State.settings.alarmSound), { playing } = AlarmPlayer;
    if (fresh) christmas = chosen.christmas;
    fresh = false;
    for (const x of tabs) x.el.setAttribute("aria-pressed", String(x.value === christmas));
    for (const g of grids) g.el.style.display = g.value === christmas ? "" : "none";
    for (const c of choices) {
      c.el.setAttribute("aria-pressed", String(c.sound === chosen));
      c.el.classList.toggle("playing", playing?.use === "preview" && playing.id === c.sound.id);
    }
  }

  return { el, draw, leave: () => { fresh = true; } };
}
