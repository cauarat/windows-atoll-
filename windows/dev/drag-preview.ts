// Dev harness: where a dropped island ends up, in a plain browser.
// Not part of the app bundle.
//
// The gesture itself cannot be driven here — there is no window to move and no
// cursor to read — so this draws the thing the gesture produces: for a set of
// drops, what gets stored, where Rust puts the window, and where the page then
// draws the island inside it. If those three disagree the island is not where
// it looks, which is an island nobody can click.
//
// The red dot is where the island was dropped. The dashed box is the window.
// The black shape is the island at rest, with the open card drawn behind it in
// outline so the growth direction is visible.

import "../src/style.css";
import {
  METRICS, RULES_PC, anchorFor, dropPosition, form, islandX, islandY, panelOrigin, radiusCss,
} from "../src/core/anchor";
import { COMPACT_W, EXPANDED_W, NOTCH_H, PANEL_H, PANEL_W } from "../src/core/layout";
import { h } from "../src/views/dom";

/** A 1080p screen with a 40 px taskbar along the bottom, drawn at a third. */
const SCREEN = { w: 1920, h: 1080 };
const WORK = { x: 0, y: 0, w: 1920, h: 1040 };
const AREA_W = WORK.w;
const AREA_H = WORK.h;
const SCALE = 0.32;

const DROPS: Array<[string, number, number]> = [
  ["the six corners still snap — bottom right", 1770, 1024],
  ["…and top left", 150, 16],
  ["along the top, off to one side", 600, 16],
  ["the open middle", 700, 500],
  ["low, but not on the edge", 1200, 900],
  ["hard against the left, halfway down", 0, 520],
  ["bottom right-ish, but not close enough to snap", 1500, 820],
];

const px = (n: number) => `${n * SCALE}px`;

function stage(title: string, dx: number, dy: number): HTMLElement {
  // Let go with the island centred on the pointer, so both are the drop point.
  const at = { x: dx, y: dy };
  const stored = dropPosition(at, at, SCREEN, WORK, METRICS, RULES_PC);
  const a = anchorFor(stored, AREA_W, AREA_H);

  const area = h("div", { class: "area" });
  area.style.width = px(AREA_W);
  area.style.height = px(AREA_H);

  // The window, where Rust puts it.
  const origin = panelOrigin(stored, SCREEN, WORK, METRICS, RULES_PC);
  const win = h("div", { class: "win" });
  win.style.left = px(origin.x);
  win.style.top = px(origin.y);
  win.style.width = px(PANEL_W);
  win.style.height = px(PANEL_H);

  // The island at rest, where the page draws it inside that window: the bar,
  // or the tab a docked island stands up into.
  const docked = form(a) === "tab";
  const restW = docked ? METRICS.tabW : COMPACT_W;
  const restH = docked ? METRICS.tabH : NOTCH_H;
  const rest = h("div", { class: "island" });
  rest.style.left = px(islandX(a, restW));
  rest.style.top = px(islandY(a, restH));
  rest.style.width = px(restW);
  rest.style.height = px(restH);
  rest.style.borderRadius = radiusCss(a, 14 * SCALE);

  // The open card, so which way it grows is visible.
  const open = h("div", { class: "island" });
  open.style.left = px(islandX(a, EXPANDED_W));
  open.style.top = px(islandY(a, 300));
  open.style.width = px(EXPANDED_W);
  open.style.height = px(300);
  open.style.background = "transparent";
  open.style.outline = "1px solid rgba(255,255,255,.22)";
  open.style.borderRadius = radiusCss(a, 22 * SCALE);

  win.append(open, rest);

  const dot = h("div", { class: "drop" });
  dot.style.left = px(dx);
  dot.style.top = px(dy);
  area.append(win, dot);

  return h("div", {},
    h("h2", { text: title }),
    area,
    h("div", {
      class: "cap",
      text: `${stored}   edge=${a.edge} align=${a.align} hug=${a.hug ?? "free"} form=${form(a)}`,
    }));
}

const stages = document.getElementById("stages")!;
stages.append(h("p", {
  class: "note",
  text: "Red dot: where it was dropped. Dashed box: the window Rust places. "
      + "Black: the island at rest. Outline: the open card, so the growth "
      + "direction shows. Work area 1920×1040, drawn at a third.",
}));
for (const [title, x, y] of DROPS) stages.append(stage(title, x, y));
