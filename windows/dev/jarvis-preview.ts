// Dev harness: every Jarvis card, the day's two summaries, his panel and his
// slot in the tab with its dots, each at the height the island asks for, filled
// with dev/jarvis-samples.ts. A button that needs Jarvis answers that he is
// away: nothing leaves this page. Not part of the app bundle.
//
// The store is one singleton and the page shows two dozen states of it, so each
// card is a picture of the moment it was seeded, with its mascot alive. Click
// inside one and it becomes the live one.
//
// `npx vite`, then /dev/jarvis-preview.html — `?only=failed,mask` keeps those
// scenes (`tab` is his slot), `?lang=pt-BR` or `?lang=es` picks the language,
// `?everyday` takes the Christmas look off. The same scene on the real island,
// tab and ring included:
// /index.html?seed-jarvis=failed.

import "../src/style.css";
import { JarvisLooks } from "../src/core/jarvisLooks";
import { Jarvis } from "../src/core/jarvisStore";
import { TAB_W, islandSize, tabHeight } from "../src/core/layout";
import { State } from "../src/core/state";
import { buildSlots } from "../src/island/tabSlots";
import { showJarvisDots, tickJarvis } from "../src/mochi/jarvisLive";
import { buildJarvis, jarvisExtraHeight } from "../src/views/jarvis";
import type { ViewActions, ViewHost } from "../src/views/views";
import { SCENES, fill } from "./jarvis-samples";

const noop = () => {};
const actions: ViewActions = {
  setView: noop, collapse: noop, setFocus: noop, openTerminal: noop,
  openTarget: noop, openUrl: noop, decide: noop, toggleSound: noop,
  setVolume: noop, setAutoClose: noop, openSettingsWindow: noop,
  setPinned: noop, noteDraft: noop, awaitPointer: noop, focusField: noop, closeScreen: noop, blip: noop, startTour: noop,
};

const query = new URLSearchParams(location.search);
const only = query.get("only")?.split(",");
if (query.has("everyday")) JarvisLooks.usesChristmas = false;
State.mode = "expanded";
State.view = "jarvis";

interface Stage { scene: string; el: HTMLElement; label: HTMLElement; view: ViewHost }
let live: Stage | null = null;

function show({ scene, el, label, view }: Stage) {
  view.sync();
  const { h } = islandSize("expanded", "jarvis", 0, "automatic", 0, false, false, jarvisExtraHeight());
  el.style.height = `${h}px`;
  label.textContent = `${scene} — ${h}px`;
}

for (const scene of SCENES) {
  if (only && !only.includes(scene)) continue;
  fill(scene);
  const label = Object.assign(document.createElement("div"), { className: "label" });
  const el = Object.assign(document.createElement("div"), { className: "stage" });
  const inner = Object.assign(document.createElement("div"), { className: "inner" });
  const view = buildJarvis(actions);
  view.el.classList.add("on");
  inner.append(view.el);
  el.append(inner);
  const col = Object.assign(document.createElement("div"), { className: "col" });
  col.append(label, el);
  document.getElementById("cols")!.append(col);
  const stage: Stage = { scene, el, label, view };
  show(stage);
  // The first press inside a card makes it the live one, before the press
  // reaches whatever was under it.
  el.addEventListener("pointerdown", () => {
    if (live === stage) return;
    live = null;
    fill(scene);
    live = stage;
    for (const b of document.querySelectorAll(".label b")) b.remove();
    label.append(" ", Object.assign(document.createElement("b"), { textContent: "live" }));
  }, true);
}

if (!only || only.includes("tab")) {
  fill("inbox");
  const el = Object.assign(document.createElement("div"), { className: "tab-stage" });
  el.style.width = `${TAB_W}px`;
  el.style.height = `${tabHeight(3)}px`;
  el.append(...buildSlots([{ kind: "mochi" }, { kind: "pinned", id: "jarvis" }, { kind: "add" }], null,
    () => null, [], new Set(), () => 0));
  document.getElementById("cols")!.append(el);
  showJarvisDots(Jarvis.waiting);
}

Jarvis.subscribe(() => { if (live) show(live); });
addEventListener("keydown", (e) => { if (e.key === "Escape" && live) Jarvis.stepBack(); });

let last = performance.now();
function loop(now: number) {
  tickJarvis(Math.min(0.05, (now - last) / 1000));
  last = now;
  requestAnimationFrame(loop);
}
requestAnimationFrame(loop);
