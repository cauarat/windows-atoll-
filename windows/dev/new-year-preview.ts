// Dev harness: the turn of the year, from the numbers to the recap — the real
// `Island` in a plain browser, on a clock of its own, so any moment of it can be
// looked at standing still. Not part of the app bundle.
//
//   /dev/new-year-preview.html                    its moments, side by side
//   /dev/new-year-preview.html?at=-0.2,0.4        only those, in seconds after the turn
//   /dev/new-year-preview.html?scene=1.4          one of them, as its window
//   /dev/new-year-preview.html?live=1             as it happens
//
// pos=top-center, bottom-right, right:0.5, free:0.5,0.4…; recap=128,214 for the
// numbers of the recap, recap=0,0 for none; lang=es or pt-BR; mochi=0; zoom=0.6;
// motion=0 for less of it.

import "../src/style.css";
import { setLanguage, type Language } from "../src/core/i18n";
import { PANEL_H, PANEL_W } from "../src/core/layout";
import { State } from "../src/core/state";
import { Island } from "../src/island/island";
import { NewYear } from "../src/island/newYear";

const params = new URLSearchParams(location.search);
const MOMENTS = "-5.5,-0.2,0.4,1.4,3.2,6";
/** From the start of the page to the turn. */
const AWAY = 12;

function gallery() {
  document.documentElement.classList.add("gallery");
  const cases = document.createElement("div");
  cases.className = "cases";
  const zoom = Number(params.get("zoom") ?? 0.6);
  for (const at of (params.get("at") ?? MOMENTS).split(",")) {
    const box = document.createElement("div");
    box.className = "case";
    const holder = document.createElement("div");
    holder.className = "holder";
    holder.style.width = `${PANEL_W * zoom}px`;
    holder.style.height = `${Number(params.get("tall") ?? PANEL_H) * zoom}px`;
    const frame = document.createElement("iframe");
    const q = new URLSearchParams(params);
    q.set("scene", at);
    q.set("new-year", String(AWAY));
    if (!q.has("recap")) q.set("recap", "128,214");
    frame.src = `${location.pathname}?${q}`;
    frame.style.width = `${PANEL_W}px`;
    frame.style.height = `${PANEL_H}px`;
    frame.style.transform = `scale(${zoom})`;
    holder.append(frame);
    box.append(`${Number(at) < 0 ? "" : "+"}${at} s`, holder);
    cases.append(box);
  }
  document.body.append(cases);
}

/** Every timer and every frame of the page, moved on by hand. What it costs is
 *  told by the real one. */
function clock() {
  let now = 0;
  let next = 1;
  const jobs = new Map<number, { at: number; run: () => void; every: number | null }>();
  const started = Date.now(), real = performance.now.bind(performance);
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

  const channel = new MessageChannel();
  let turn: () => void = () => {};
  channel.port1.onmessage = () => turn();
  const breathe = () => new Promise<void>((done) => {
    turn = done;
    channel.port2.postMessage(0);
  });
  const spent: number[] = [];
  return {
    spent,
    now: () => now,
    async pass(ms: number) {
      const until = now + ms;
      while (now < until) {
        now += 8;
        const from = real();
        for (const [id, job] of [...jobs]) {
          if (job.at > now || !jobs.has(id)) continue;
          if (job.every == null) jobs.delete(id);
          else job.at = now + job.every;
          job.run();
        }
        spent.push(real() - from);
        for (const animation of document.getAnimations()) {
          if (animation.playState === "running") {
            animation.pause();
            animation.currentTime = 0;
          } else {
            const end = animation.effect?.getComputedTiming().endTime;
            const at = Number(animation.currentTime ?? 0) + 8;
            if (typeof end === "number" && at >= end) animation.finish();
            else animation.currentTime = at;
          }
        }
        await breathe();
      }
    },
  };
}

async function one() {
  const live = params.has("live");
  document.documentElement.classList.toggle("alone", window.top === window);
  if (params.get("motion") === "0") {
    const asked = window.matchMedia.bind(window);
    window.matchMedia = (query) => (query.includes("reduced-motion")
      ? { ...asked("all"), matches: true, addEventListener() {}, removeEventListener() {} } as MediaQueryList : asked(query));
  }
  if (!params.has("new-year") || !params.has("recap")) {
    if (!params.has("new-year")) params.set("new-year", String(AWAY));
    if (!params.has("recap")) params.set("recap", "128,214");
    history.replaceState(null, "", `?${params}`);
  }
  const time = live ? null : clock();
  const lang = params.get("lang") as Language | null;
  if (lang) setLanguage(lang);
  State.settings = {
    ...State.settings,
    ...(lang ? { language: lang } : {}),
    islandSnow: false,
    alwaysVisible: true,
    soundEnabled: false,
    hideCharacters: params.get("mochi") === "0",
    position: params.get("pos") ?? "top-center",
  };
  const island = new Island(document.getElementById("root")!);
  island.setScreen({
    key: "preview", x: 0, y: 0, width: 1920, height: 1080, scale: 1,
    workX: 0, workY: 0, workWidth: 1920, workHeight: 1080,
  });
  island.applySettings();
  State.loadIntegrationTasks();
  island.start();
  island.reveal({ silent: true });
  NewYear.start(island.yearHost);
  if (!time) return;
  await time.pass((Number(params.get("new-year")) + Number(params.get("scene"))) * 1000);
  const { spent } = time, drawn = spent.filter((ms) => ms > 0.3).sort((a, b) => a - b);
  const box = (el: Element | null) => {
    const r = el?.getBoundingClientRect();
    return r && [r.left, r.top, r.width, r.height].map((v) => +v.toFixed(1));
  };
  const said = {
    scene: params.get("scene"), mode: State.mode, view: State.view, moving: NewYear.isMoving,
    island: box(document.getElementById("island")), card: box(document.querySelector(".ny-card")),
    ms: [0.5, 0.95, 1].map((q) => +(drawn[Math.ceil(q * drawn.length) - 1] ?? 0).toFixed(2)),
  };
  document.getElementById("measure")!.textContent = JSON.stringify(said);
  document.documentElement.dataset.ready = "1";
}

if (params.has("scene") || params.has("live")) void one();
else gallery();
