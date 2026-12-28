// Dev harness: the timer from the wheels to the alarm, and the light around the
// island — the real `Island` in a plain browser, on a clock of its own, so any
// moment of it can be looked at standing still. Not part of the app bundle.
//
//   /dev/timer-preview.html                       every moment, side by side
//   /dev/timer-preview.html?scenes=pick,run       only those
//   /dev/timer-preview.html?scene=alarm           one of them, as its window
//   /dev/timer-preview.html?live=1                as it happens, with its sound: yours to press
//
// lang=es or pt-BR; pos=top-center, bottom-right, right:0.5…; seconds=15 sets
// the wheels of the live one; zoom=0.6; motion=0 for less of it.

import "../src/style.css";
import { AlarmPlayer } from "../src/core/alarmPlayer";
import { setLanguage, type Language } from "../src/core/i18n";
import { PANEL_H, PANEL_W } from "../src/core/layout";
import { State } from "../src/core/state";
import { FocusTimer } from "../src/core/timer";
import { Island } from "../src/island/island";
import { TimerLight } from "../src/island/timerLight";

const params = new URLSearchParams(location.search);

interface Clock {
  /** This many milliseconds go by. */
  pass(ms: number): Promise<void>;
  /** And these at once, as for a computer that slept. */
  skip(ms: number): void;
}
interface Stage extends Clock { island: Island; press(selector: string): Promise<void>; close(): Promise<void> }

/** Each leaves the island as it is to be looked at. */
const SCENES: Record<string, (s: Stage) => Promise<void>> = {
  "pick": async () => {},
  "pick-deep": async (s) => { FocusTimer.load(45); await s.pass(1200); },
  "pick-custom": async (s) => {
    FocusTimer.setPicker("hours", 1);
    FocusTimer.setPicker("minutes", 12);
    FocusTimer.setPicker("seconds", 30);
    await s.pass(1200);
  },
  "pick-zero": async (s) => { FocusTimer.load(0); await s.pass(1200); },
  "sounds-normal": async (s) => { await s.press(".t-sound"); await s.pass(600); },
  "sounds-christmas": async (s) => {
    State.settings.alarmSound = "jingle";
    State.notify();
    await s.press(".t-sound");
    await s.pass(600);
  },
  "run-starting": async (s) => { FocusTimer.startFromPicker(); await s.pass(100); },
  "run": async (s) => { FocusTimer.startFromPicker(); await s.pass(1300); },
  "run-half": async (s) => { FocusTimer.startFromPicker(); await s.pass(1300); s.skip(750_000); await s.pass(600); },
  "run-paused": async (s) => { FocusTimer.startFromPicker(); await s.pass(1300); FocusTimer.pause(); await s.pass(1000); },
  "run-deep": async (s) => { FocusTimer.start("deep", 45); await s.pass(1300); },
  "run-hours": async (s) => { FocusTimer.startSeconds("timer", 7384); await s.pass(1300); },
  "last-9": async (s) => { FocusTimer.startSeconds("focus", 13); await s.pass(4300); },
  "last-tick": async (s) => { FocusTimer.startSeconds("focus", 13); await s.pass(6850); },
  "alarm": async (s) => { await over(s); await s.pass(1000); },
  "alarm-later": async (s) => { await over(s); await s.pass(2000); },
  "alarm-christmas": async (s) => { State.settings.alarmSound = "jingle"; await over(s); await s.pass(1400); },
  "alarm-muted": async (s) => { State.settings.soundEnabled = false; await over(s); await s.pass(1000); },
  "thanks": async (s) => { await over(s); await s.pass(1000); FocusTimer.stop(); await s.pass(350); },
  "after": async (s) => { await over(s); await s.pass(1000); FocusTimer.stop(); await s.pass(1900); },
  "mini-focus": async (s) => { FocusTimer.startFromPicker(); await s.pass(1300); s.skip(500_000); await s.close(); },
  "mini-hours": async (s) => { FocusTimer.startSeconds("timer", 7384); await s.pass(1300); await s.close(); },
  "mini-paused": async (s) => { FocusTimer.start("rest", 5); await s.pass(1300); FocusTimer.pause(); await s.close(); },
  "mini-last": async (s) => { FocusTimer.startSeconds("focus", 13); await s.pass(6000); await s.close(); },
  "mini-alarm": async (s) => { await over(s); s.skip(61_000); await s.pass(3000); await s.close(); },
  "home": async (s) => { State.settings.homeContent = "timer"; s.island.alert("overview"); await s.pass(800); },
};

/** Twenty-five minutes, to the last moment of them. */
async function over(s: Stage) {
  FocusTimer.startFromPicker();
  await s.pass(1300);
  s.skip(1500_000 - 1300 - 1000);
  await s.pass(1000);
}

function gallery() {
  document.documentElement.classList.add("gallery");
  const cases = document.createElement("div");
  cases.className = "cases";
  const zoom = Number(params.get("zoom") ?? 0.6);
  for (const scene of params.get("scenes")?.split(",") ?? Object.keys(SCENES)) {
    const box = document.createElement("div");
    box.className = "case";
    const holder = document.createElement("div");
    holder.className = "holder";
    const tall = params.has("pos") ? PANEL_H : 250;
    holder.style.width = `${PANEL_W * zoom}px`;
    holder.style.height = `${tall * zoom}px`;
    const frame = document.createElement("iframe");
    const q = new URLSearchParams(params);
    q.set("scene", scene);
    frame.src = `${location.pathname}?${q}`;
    frame.style.width = `${PANEL_W}px`;
    frame.style.height = `${PANEL_H}px`;
    frame.style.transform = `scale(${zoom})`;
    holder.append(frame);
    box.append(scene, holder);
    cases.append(box);
  }
  document.body.append(cases);
}

/** Every timer and every frame of the page, moved on by hand. */
function clock(): Clock {
  let now = 0;
  let next = 1;
  const jobs = new Map<number, { at: number; run: () => void; every: number | null }>();
  const started = Date.now();
  const add = (run: () => void, wait: number, every: number | null) => {
    jobs.set(next, { at: now + Math.max(1, wait), run, every });
    return next++;
  };
  const drop = (id?: number) => void jobs.delete(id ?? -1);
  Object.assign(window, {
    setTimeout: (run: () => void, wait = 0) => add(run, wait, null),
    setInterval: (run: () => void, wait = 0) => add(run, wait, Math.max(1, wait)),
    clearTimeout: drop, clearInterval: drop, cancelAnimationFrame: drop,
    requestAnimationFrame: (run: FrameRequestCallback) => add(() => run(now), 16 - (now % 16), null),
  });
  Date.now = () => started + now;
  performance.now = () => now;

  // A turn of the page's own loop, for promises and layout to catch up.
  const channel = new MessageChannel();
  let turn: () => void = () => {};
  channel.port1.onmessage = () => turn();
  const breathe = () => new Promise<void>((done) => {
    turn = done;
    channel.port2.postMessage(0);
  });
  return {
    skip(ms) { now += ms; },
    async pass(ms) {
      const until = now + ms;
      while (now < until) {
        now += 4;
        for (const [id, job] of [...jobs]) {
          if (job.at > now || !jobs.has(id)) continue;
          if (job.every == null) jobs.delete(id);
          else job.at = now + job.every;
          job.run();
        }
        // The style sheet's own transitions keep the same time.
        for (const animation of document.getAnimations()) {
          if (animation.playState === "running") {
            animation.pause();
            animation.currentTime = 0;
          } else {
            const end = animation.effect?.getComputedTiming().endTime;
            const at = Number(animation.currentTime ?? 0) + 4;
            if (typeof end === "number" && at >= end) animation.finish();
            else animation.currentTime = at;
          }
        }
        await breathe();
      }
    },
  };
}

/** Nothing can be heard on a clock that stands still, so here a sound is only
 *  said to be playing, and as loud as it usually is. */
function pretend() {
  const player = AlarmPlayer as unknown as Record<string, unknown> & { notify(): void };
  const play = (use: string) => (id: string) => {
    player.playing = { id, use, since: Date.now() / 1000 };
    player.notify();
  };
  Object.assign(player, { prepare: () => {}, ring: play("ring"), preview: play("preview"), level: () => (AlarmPlayer.playing ? 0.42 : null) });
}

async function one() {
  const live = params.has("live");
  const real = window.setTimeout.bind(window);
  document.documentElement.classList.toggle("alone", window.top === window);
  if (params.get("motion") === "0") {
    const asked = window.matchMedia.bind(window);
    window.matchMedia = (query) => (query.includes("reduced-motion")
      ? { ...asked("all"), matches: true, addEventListener() {}, removeEventListener() {} } as MediaQueryList : asked(query));
  }
  const time: Clock = live ? { pass: (ms) => new Promise<void>((done) => real(done, ms)), skip() {} } : clock();
  if (!live) pretend();
  const lang = params.get("lang") as Language | null;
  if (lang) setLanguage(lang);

  State.settings = {
    ...State.settings,
    ...(lang ? { language: lang } : {}),
    islandSnow: false,
    alwaysVisible: true,
    soundEnabled: true,
    // Nobody is over it, and it is to be looked at for as long as it takes.
    autoCloseInterval: 100_000,
    position: params.get("pos") ?? "top-center",
    homeContent: "automatic",
  };
  const island = new Island(document.getElementById("root")!);
  island.setScreen({
    key: "preview", x: 0, y: 0, width: 1920, height: 1080, scale: 1,
    workX: 0, workY: 0, workWidth: 1920, workHeight: 1080,
  });
  island.applySettings();
  State.loadIntegrationTasks();
  island.start();
  void time.pass(0);
  island.alert("timer");
  await time.pass(1200);

  const shown = (selector: string) => [...document.querySelectorAll<HTMLElement>(selector)]
    .find((el) => el.closest(".view.on") && el.offsetParent)!;
  if (live) {
    const seconds = Number(params.get("seconds") ?? 15);
    FocusTimer.setPicker("minutes", Math.floor(seconds / 60));
    FocusTimer.setPicker("seconds", seconds % 60);
    return;
  }
  await SCENES[params.get("scene")!]({
    ...time, island,
    async press(selector) { shown(selector).click(); await time.pass(50); },
    async close() { island.collapse(); await time.pass(1200); },
  });
  document.getElementById("measure")!.textContent = JSON.stringify({
    mode: State.mode, view: State.view, light: TimerLight.isOn, ringing: FocusTimer.isRinging, left: FocusTimer.remaining,
  });
  document.documentElement.dataset.ready = "1";
}

if (params.has("scene") || params.has("live")) void one();
else gallery();
