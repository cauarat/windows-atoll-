// Dev harness: the walkthrough on a made-up desk, in a plain browser. Not part
// of the app bundle.
//
//   ?displays=2   two displays side by side; the page is whichever the island is on
//   ?lang=pt-BR   its words
//   ?at=bottom-right   where the island lives when it begins
//   ?start=card   the card that offers it, instead of the walkthrough itself
//   ?only=emoji,drag   these of its stories, instead of all of them
//   ?jarvis=0     a computer without Jarvis: nothing of his, anywhere
//   ?start=rest   the island at rest, to be carried or right-clicked
//   ?clock=manual   time stands still until `await step(ms)`: a tab nobody is
//                   looking at is given a frame every second or so
//
// The page is the whole display, and out of a carry the island draws itself
// inside a window Rust would have placed: here `#root` is moved to where that is.

import "../src/style.css";
import { METRICS, RULES_PC, anchorFor, islandX, islandY, panelOrigin } from "../src/core/anchor";
import { setLanguage, type Language } from "../src/core/i18n";
import { Jarvis } from "../src/core/jarvisStore";
import { State } from "../src/core/state";
import { WhatsNew } from "../src/core/whatsNew";
import { STORIES } from "../src/core/whatsNewRules";
import { browserDisplays, screenOf } from "../src/island/browserDesk";
import { Island } from "../src/island/island";

const asked = new URLSearchParams(location.search);
if (asked.get("clock") === "manual") {
  let now = performance.now(), id = 1;
  const frames = new Map<number, FrameRequestCallback>();
  const timers = new Map<number, { at: number; run: () => void }>();
  performance.now = () => now;
  window.requestAnimationFrame = (run) => (frames.set(++id, run), id);
  window.cancelAnimationFrame = (which) => void frames.delete(which);
  window.setTimeout = ((run: () => void, ms = 0) => (timers.set(++id, { at: now + ms, run }), id)) as typeof window.setTimeout;
  window.clearTimeout = (which) => void timers.delete(which as number);
  const settle = new MessageChannel();
  const breath = () => new Promise((done) => {
    settle.port1.onmessage = done;
    settle.port2.postMessage(0);
  });
  Element.prototype.setPointerCapture = () => {};  // a made-up pointer cannot be captured
  Object.assign(window, {
    step: async (ms: number, each?: () => void) => {
      for (const end = now + ms; now < end;) {
        now += 16;
        for (const [which, t] of [...timers]) if (t.at <= now && timers.delete(which)) t.run();
        const due = [...frames.values()];
        frames.clear();
        for (const run of due) run(now);
        await breath();
        each?.();
      }
    },
  });
}
const lang = asked.get("lang");
if (lang) setLanguage(lang as Language);
State.settings = {
  ...State.settings, enabled: true, alwaysVisible: true, position: asked.get("at") ?? "bottom-right", displayPositions: {},
  appRing: { ...State.settings.appRing, enabled: true },
};

const root = document.getElementById("root")!;
const desk = document.getElementById("desk")!;
const island = new Island(root);
const key = "desk-1";
const displays = browserDisplays(key);
island.setScreen(screenOf(displays[0]!));
island.applySettings();
WhatsNew.load("0.0.0", asked.get("only")?.split(",") ?? STORIES);
Jarvis.allowed = asked.get("jarvis") !== "0";
Jarvis.onDue = () => island.alert("jarvis");
Jarvis.onCollapse = () => island.collapse();
island.start();
island.reveal({ silent: true });
island.followPageCursor();

const place = () => {
  const spot = island.tourSpot;
  desk.dataset.display = String(displays.findIndex((d) => d.key === spot.key));
  desk.querySelector(".name")!.textContent = `Display ${Number(desk.dataset.display) + 1}`;
  if (document.documentElement.dataset.carrying) root.style.transform = "";
  else {
    const el = island.islandEl;
    const w = window.innerWidth, h = window.innerHeight;
    const work = { x: 0, y: 0, w, h };
    const o = panelOrigin(spot.position, { w, h }, work, METRICS, RULES_PC);
    const a = anchorFor(spot.position, work.w, work.h);
    const x = o.x + islandX(a, parseFloat(el.style.width)), y = o.y + islandY(a, parseFloat(el.style.height));
    root.style.transform = `translate(${x - parseFloat(el.style.left)}px, ${y - parseFloat(el.style.top)}px)`;
  }
  requestAnimationFrame(place);
};
place();

// For the console, with the manual clock: where things stand, on to a phase of
// the walkthrough, and a hand of our own.
const step = (ms: number) => (window as unknown as { step(ms: number): Promise<void> }).step(ms);
const look = (tag: unknown = "") => {
  const b = island.islandEl.getBoundingClientRect(), t = island.tour;
  return [tag, t ? `${t.phase} ${t.step} ${t.beat}` : "no tour", [b.left, b.top, b.width, b.height].map(Math.round).join(","),
          island.position, island.tourSpot.key, document.documentElement.dataset.carrying ? "carrying" : "",
          document.querySelector(".tc-next")?.className ?? "",
          document.getElementById("aside-tour")?.innerText.replace(/\n+/g, " / ") ?? ""].join(" | ");
};
const until = async (ready: () => boolean, limit = 25_000) => {
  for (let ms = 0; ms < limit && !ready(); ms += 48) await step(48);
  return look(ready() ? "ready" : "LATE");
};
const hand = (type: "move" | "down" | "up", x: number, y: number) => {
  const el = document.elementFromPoint(x, y) ?? document.body;
  const at = { bubbles: true, cancelable: true, clientX: x, clientY: y, screenX: x, screenY: y, button: 0, buttons: type === "up" ? 0 : 1 };
  el.dispatchEvent(new PointerEvent(`pointer${type}`, { ...at, pointerId: 1, pointerType: "mouse", isPrimary: true }));
  el.dispatchEvent(new MouseEvent(`mouse${type}`, at));
};
Object.assign(window, { island, State, look, until, hand });
const start = asked.get("start");
if (start !== "rest") window.setTimeout(() => (start === "card" ? island.showNews() : island.startTour()), 900);
