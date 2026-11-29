// Dev harness: the island docked against a side, and carried — the real
// `Island`, in a plain browser. Not part of the app bundle.
//
// Outside Tauri there is no Rust to size the window or to make a surface of
// it, so each case is an iframe the size of the window Rust would give it:
// the tab and its handle (36 × 116), the strip a hidden tab folds into
// (4 × 88), the panel (760 × 700), or — for a carry — a whole display, which
// is what the island's window becomes while it is in the hand (island.ts's
// browser stand-in makes the viewport that display).
//
//   /dev/dock-preview.html                       every case
//   /dev/dock-preview.html?only=7                one of them, as big as the page
//   /dev/dock-preview.html?only=8&crop=880,580,400,140   part of one, bigger still
//   /dev/dock-preview.html?dock=left&mode=rest   one case, as its window
//
// One case takes: dock=left|right with mode=rest|hidden|open, or
// carry=strip|corner|open (where the pointer is taken, over a display of
// w × h, 1280 × 720 by default), and drop=1 to let go there: the island glides
// into its spot and the trail of where it went is measured. Each writes what
// it measured into <pre id="measure">.

import "../src/style.css";
import { Island } from "../src/island/island";
import { State } from "../src/core/state";
import { PANEL_H, PANEL_W, TAB_W, DOCK_STRIP_W, tabHeight } from "../src/core/layout";
import { dockRestSize } from "../src/core/fold";
import { FocusTimer } from "../src/core/timer";

/** The window a tab with this many slots rests in. */
const dockRest = (slots: number) => dockRestSize({ w: TAB_W, h: tabHeight(slots) });
/** The tab with nothing pinned: Mochi and the "+". */
const DOCK_REST = dockRest(2);

interface Case {
  label: string;
  q: string;
  /** The window's size, and how much bigger the gallery draws it. */
  w: number;
  h: number;
  zoom: number;
}

const CASES: Case[] = [
  { label: "Docked left, at rest: Mochi on top, the + under him, the handle curling to the bezel",
    q: "dock=left&mode=rest", w: DOCK_REST.w, h: DOCK_REST.h, zoom: 3 },
  { label: "Docked right, at rest", q: "dock=right&mode=rest", w: DOCK_REST.w, h: DOCK_REST.h, zoom: 3 },
  { label: "Docked left, hidden: the strip on the edge", q: "dock=left&mode=hidden",
    w: DOCK_STRIP_W, h: tabHeight(2), zoom: 3 },
  { label: "Docked right, hidden", q: "dock=right&mode=hidden", w: DOCK_STRIP_W, h: tabHeight(2), zoom: 3 },
  { label: "Docked left, a focus timer running: the clock takes the slot under Mochi",
    q: "dock=left&mode=rest&timer=1", w: dockRest(3).w, h: dockRest(3).h, zoom: 3 },
  { label: "Docked left, three pinned buttons: the ring's discs, in order, then the +",
    q: "dock=left&mode=rest&pinned=integration_mattermost,settings,hydration",
    w: dockRest(5).w, h: dockRest(5).h, zoom: 3 },
  { label: "Docked right, three pinned buttons, one under the pointer",
    q: "dock=right&mode=rest&pinned=integration_mattermost,settings,hydration&hover=2",
    w: dockRest(5).w, h: dockRest(5).h, zoom: 3 },
  { label: "Docked right, buttons wearing their mascots: Mattermost's Mochi, the timer's, the water's glass; Settings keeps its symbol",
    q: "dock=right&mode=rest&pinned=integration_mattermost,timer,hydration,settings&mascots=integration_mattermost,timer,hydration",
    w: dockRest(6).w, h: dockRest(6).h, zoom: 3 },
  { label: "Docked left, every character: one slot each before what is pinned",
    q: "dock=left&mode=rest&all=1&pinned=settings", w: dockRest(7).w, h: dockRest(7).h, zoom: 3 },
  { label: "Docked left, wearing Mattermost's character in Mochi's slot",
    q: "dock=left&mode=rest&character=integration_mattermost", w: DOCK_REST.w, h: DOCK_REST.h, zoom: 3 },
  { label: "Docked right, the + clicked: the picker beside the tab, in the panel it needs",
    q: "dock=right&mode=rest&pinned=integration_mattermost&picker=1", w: PANEL_W, h: PANEL_H, zoom: 0.8 },
  { label: "Docked left, open: the card out of the edge, centred on the tab, the ring off the bezel",
    q: "dock=left&mode=open", w: PANEL_W, h: PANEL_H, zoom: 0.8 },
  { label: "Docked right, open", q: "dock=right&mode=open", w: PANEL_W, h: PANEL_H, zoom: 0.8 },
  { label: "Carried over the left strip: the bar stands up as the tab, landing where the pointer is",
    q: "carry=strip", w: 1280, h: 720, zoom: 0.5 },
  { label: "Carried over the bottom-right spot: lit, with the island's silhouette",
    q: "carry=corner", w: 1280, h: 720, zoom: 0.5 },
  { label: "Carried out in the open: nothing lit, all four corners rounded",
    q: "carry=open", w: 1280, h: 720, zoom: 0.5 },
  { label: "Let go over the left strip: it glides into its spot and docks there",
    q: "carry=strip&drop=1", w: 1280, h: 720, zoom: 0.5 },
  { label: "Let go over the bottom-right spot: it glides from the hand into the corner",
    q: "carry=corner&drop=1", w: 1280, h: 720, zoom: 0.5 },
];

const params = new URLSearchParams(location.search);

if (params.has("dock") || params.has("carry") || params.has("pos")) void one();
else gallery();

function gallery() {
  document.documentElement.classList.add("gallery");
  const cases = document.createElement("div");
  cases.className = "cases";
  const only = params.has("only") ? Number(params.get("only")) : null;
  // x, y, w, h of the case's own window to show, for a closer look.
  const crop = params.get("crop")?.split(",").map(Number);
  for (const [i, c0] of CASES.entries()) {
    if (only != null && i !== only) continue;
    const [cx, cy, cw, ch] = crop?.length === 4 ? crop : [0, 0, c0.w, c0.h];
    // One on its own takes the page, so a small pane can still read it.
    const fit = Math.min((window.innerWidth - 60) / cw, (window.innerHeight - 90) / ch);
    const c = only != null ? { ...c0, zoom: fit } : c0;
    const box = document.createElement("div");
    box.className = "case";
    const label = document.createElement("div");
    label.className = "label";
    label.append(c.label, " ", Object.assign(document.createElement("b"), { textContent: `?${c.q}` }));
    const holder = document.createElement("div");
    holder.className = "holder";
    holder.style.width = `${(only != null ? cw : c.w) * c.zoom}px`;
    holder.style.height = `${(only != null ? ch : c.h) * c.zoom}px`;
    const frame = document.createElement("iframe");
    frame.src = `${location.pathname}?${c.q}`;
    frame.style.width = `${c.w}px`;
    frame.style.height = `${c.h}px`;
    frame.style.transform = only != null
      ? `scale(${c.zoom}) translate(${-cx}px, ${-cy}px)`
      : `scale(${c.zoom})`;
    holder.append(frame);
    box.append(label, holder);
    cases.append(box);
  }
  document.body.append(cases);
}

/**
 * A hidden pane hands out no animation frames, and the island's springs only
 * move when one arrives: frames come from a timer here, so it settles however
 * the page is being looked at.
 */
function frames() {
  window.requestAnimationFrame = (cb: FrameRequestCallback) =>
    window.setTimeout(() => cb(performance.now()), 16);
}

function sleep(ms: number): Promise<void> {
  return new Promise((r) => window.setTimeout(r, ms));
}

async function one() {
  frames();
  const dock = params.get("dock");
  const carry = params.get("carry");
  const mode = params.get("mode") ?? "rest";
  const w = Number(params.get("w") ?? 1280);
  const h = Number(params.get("h") ?? 720);

  State.settings = {
    ...State.settings,
    // Snow falls at random; without it two renders of a case are the same
    // picture. `snow=1` asks for it, to see the bank run onto the ears.
    islandSnow: params.get("snow") === "1",
    // Hidden needs the fold the preference otherwise holds off.
    alwaysVisible: mode !== "hidden",
    // Against a side as a tab, or — `pos` — anywhere else a bar can rest, to
    // see its shoulders melt into that bezel.
    position: dock ? `${dock}:0.5` : params.get("pos") ?? "bottom-right",
    islandEdgeButtons: [
      { action: "integration_mattermost", side: "left" },
      { action: "integration_ato", side: "left" },
      { action: "settings", side: "right" },
      { action: "hydration", side: "bottom" },
      { action: "agenda", side: "bottom" },
    ],
    agendaEnabled: true,
    // The docked tab's column.
    tabPinned: (params.get("pinned") ?? "").split(",").filter((s) => s.length > 0),
    tabShowsAllCharacters: params.get("all") === "1",
    tabCharacter: params.get("character") ?? "automatic",
    tabMascots: (params.get("mascots") ?? "").split(",").filter((s) => s.length > 0),
  };

  const root = document.getElementById("root")!;
  const island = new Island(root);
  // The display: for a dock, one the panel sits on with room either side;
  // for a carry, the viewport itself, which is what the surface would be.
  const display = carry ? { width: w, height: h } : { width: 1920, height: 1080 };
  island.setScreen({
    key: "preview", x: 0, y: 0, ...display, scale: 1,
    workX: 0, workY: 0, workWidth: display.width, workHeight: display.height,
  });
  island.applySettings();
  State.loadIntegrationTasks();
  island.start();
  if (params.get("timer") === "1") FocusTimer.start("focus", 25);
  if (mode === "open") {
    island.alert("overview");
  } else if (mode !== "hidden") {
    island.reveal({ silent: true });
  }
  // The fold's own wait, and the window it asks for.
  await sleep(900);

  // A press on the "+": the picker opens beside the tab. The press goes to the
  // island as a pointer's would, so the release is the click `tabClick` answers.
  if (params.get("picker") === "1" || params.has("hover")) {
    const isl = document.getElementById("island")!;
    const pointer = (type: string, x: number, y: number) =>
      new PointerEvent(type, { button: 0, buttons: 1, pointerId: 1, bubbles: true,
                               clientX: x, clientY: y, screenX: x, screenY: y });
    const slot = params.has("hover")
      ? document.querySelectorAll(".tab-slot")[Number(params.get("hover"))]
      : document.querySelector('.tab-slot[data-kind="add"]');
    if (slot) {
      const r = slot.getBoundingClientRect();
      const at = { x: r.left + r.width / 2, y: r.top + r.height / 2 };
      island.onCursor(at.x, at.y);
      if (params.get("picker") === "1") {
        isl.dispatchEvent(pointer("pointerdown", at.x, at.y));
        window.dispatchEvent(pointer("pointerup", at.x, at.y));
        await sleep(600);
      }
    }
  }

  if (carry) {
    const isl = document.getElementById("island")!;
    const r = isl.getBoundingClientRect();
    const at = { x: r.left + r.width / 2, y: r.top + r.height / 2 };
    const pointer = (type: string, x: number, y: number) =>
      new PointerEvent(type, { button: 0, buttons: 1, pointerId: 1, bubbles: true,
                               clientX: x, clientY: y, screenX: x, screenY: y });
    isl.dispatchEvent(pointer("pointerdown", at.x, at.y));
    window.dispatchEvent(pointer("pointermove", at.x + 8, at.y));
    await sleep(120);
    const target = carry === "strip" ? { x: 24, y: h * 0.42 }
      : carry === "corner" ? { x: w - 120, y: h - 20 }
      : { x: w * 0.45, y: h * 0.4 };
    // A few steps on the way, as a hand would.
    for (let i = 1; i <= 6; i++) {
      const x = at.x + ((target.x - at.x) * i) / 6;
      const y = at.y + ((target.y - at.y) * i) / 6;
      window.dispatchEvent(new MouseEvent("mousemove", { clientX: x, clientY: y, bubbles: true }));
      await sleep(40);
    }
    await sleep(900);
    if (params.get("drop") === "1") {
      const trail: unknown[] = [];
      const isl2 = document.getElementById("island")!;
      const watch = window.setInterval(() => {
        const r2 = isl2.getBoundingClientRect();
        trail.push([Math.round(r2.left), Math.round(r2.top), Math.round(r2.width), Math.round(r2.height),
                    document.documentElement.dataset.carrying ?? "-"]);
      }, 50);
      window.dispatchEvent(pointer("pointerup", target.x, target.y));
      await sleep(1500);
      window.clearInterval(watch);
      (window as unknown as { trail: unknown[] }).trail = trail;
      document.title = JSON.stringify({ position: State.settings.displayPositions, trail });
    }
  }
  measure();
}

/** What landed where, for a headless run to read. */
function measure() {
  const rect = (el: Element | null) => {
    if (!el) return null;
    const r = el.getBoundingClientRect();
    return { x: +r.left.toFixed(1), y: +r.top.toFixed(1), w: +r.width.toFixed(1), h: +r.height.toFixed(1) };
  };
  const isl = document.getElementById("island");
  const out = {
    island: rect(isl),
    radius: isl ? getComputedStyle(isl).borderRadius : null,
    bot: rect(document.getElementById("bot-canvas")),
    grid: rect(document.getElementById("mini-grid")),
    handle: document.getElementById("dock-handle")?.classList.contains("on")
      ? { box: rect(document.getElementById("dock-handle")),
          arc: document.querySelector("#dock-handle path")?.getAttribute("d") }
      : null,
    clip: isl ? getComputedStyle(isl).clipPath : null,
    slots: [...document.querySelectorAll(".tab-slot")].map((el) => ({
      kind: (el as HTMLElement).dataset.kind, hover: el.classList.contains("hover"), ...rect(el) })),
    picker: document.getElementById("tab-picker")?.classList.contains("on")
      ? { box: rect(document.getElementById("tab-picker")),
          rows: document.querySelectorAll(".tp-row").length,
          pinned: [...document.querySelectorAll(".tp-row.pinned .tp-name")].map((el) => el.textContent) }
      : null,
    ring: [...document.querySelectorAll(".ring-btn")].map(rect),
    zones: document.querySelectorAll(".drop-zone").length,
    hot: rect(document.querySelector(".drop-zone.hot")),
    landing: document.getElementById("drop-landing")?.classList.contains("on")
      ? rect(document.getElementById("drop-landing")) : null,
  };
  document.getElementById("measure")!.textContent = JSON.stringify(out, null, 1);
}
