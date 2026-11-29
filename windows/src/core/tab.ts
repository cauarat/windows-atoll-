/**
 * The docked tab, laid out — `IslandTabLayout.swift`, number for number.
 *
 * A column of 34 px slots on the tab's midline — Mochi on top, then whatever
 * is pinned, then a "+" — between two shoulders that melt into the bezel: a
 * concave ear where the black leaves the screen edge, a short straight, a
 * convex corner into the inner side. Under the bottom tip, a handle that
 * curls the same way as that shoulder.
 *
 * Island-local and y-down, with the bezel at x = 0; a right dock is the
 * mirror image. Imports nothing at run time: tests/island-tab.ts holds it to
 * the table the Swift suite writes (tests/fixtures/island-tab.tsv).
 */

export const TAB_WIDTH = 56;
export const DISC = 34;
export const GAP = 20;
export const PITCH = DISC + GAP;
export const EAR_RADIUS = 17;
export const CORNER_RADIUS = 20;
export const SHOULDER = EAR_RADIUS + CORNER_RADIUS;
export const FIRST_SLOT = 47;
export const TAIL = 14;
export const PLUS_GLYPH = 10;
export const DEFAULT_SLOTS = 2;
export const MAX_SLOTS = 12;
export const MAX_CHARACTERS = 4;
export const HANDLE_RADIUS = 22;
export const HANDLE_DROP = 17;
export const HANDLE_REACH = 24;
export const HANDLE_STROKE = 4;
export const HOVER_SCALE = 1.08;
export const PICKER_WIDTH = 220;
export const PICKER_ROW = 28;
export const PICKER_HEADER = 24;
export const PICKER_INSET = 8;
export const PICKER_DIVIDER = 9;
export const PICKER_GAP = 10;

export interface Point { x: number; y: number }
export interface Size { w: number; h: number }
export interface Rect { x: number; y: number; w: number; h: number }

/** How tall a tab with this many slots is, the "+" counted, tip to tip. */
export function tabHeight(slots: number): number {
  const n = Math.min(Math.max(slots, 1), MAX_SLOTS);
  return FIRST_SLOT + PITCH * (n - 1) + TAIL + SHOULDER;
}

export function tabSize(slots: number): Size {
  return { w: TAB_WIDTH, h: tabHeight(slots) };
}

/** The most slots a tab can hold on a work area this tall, its handle included. */
export function maxSlotsFitting(h: number): number {
  let n = 1;
  while (n < MAX_SLOTS && tabHeight(n + 1) + HANDLE_REACH <= h) n += 1;
  return n;
}

export function slotCenter(i: number): Point {
  return { x: TAB_WIDTH / 2, y: FIRST_SLOT + PITCH * i };
}

export function slotRect(i: number): Rect {
  const c = slotCenter(i);
  return { x: c.x - DISC / 2, y: c.y - DISC / 2, w: DISC, h: DISC };
}

/**
 * Which slot an island-local point is on, across the tab's whole width and
 * half a pitch above and below the slot's centre; null off the tab, on the
 * shoulders, or past the last slot.
 */
export function slotAt(p: Point, slots: number): number | null {
  if (slots <= 0 || p.x < 0 || p.x > TAB_WIDTH) return null;
  const half = PITCH / 2;
  for (let i = 0; i < Math.min(slots, MAX_SLOTS); i++) {
    const cy = slotCenter(i).y;
    if (p.y >= cy - half && p.y < cy + half) return i;
  }
  return null;
}

/** The eight points the outline turns at, in the Swift struct's order. */
export function outlinePoints(
  w: number, h: number, mirrored: boolean, ear = EAR_RADIUS, corner = CORNER_RADIUS,
): Point[] {
  const d = ear + corner;
  const x = (v: number) => (mirrored ? w - v : v);
  return [
    { x: x(0), y: 0 },
    { x: x(ear), y: ear },
    { x: x(w - corner), y: ear },
    { x: x(w), y: d },
    { x: x(w), y: h - d },
    { x: x(w - corner), y: h - ear },
    { x: x(ear), y: h - ear },
    { x: x(0), y: h },
  ];
}

/**
 * The outline as an SVG path, for `clip-path: path(…)`. Built for a left dock
 * and mirrored for a right one: the arcs' sweep flips with the x axis.
 */
export function outlinePath(
  w: number, h: number, mirrored: boolean, ear = EAR_RADIUS, corner = CORNER_RADIUS, swap = false,
): string {
  ear = Math.max(0, Math.min(ear, w / 2, h / 2));
  corner = Math.max(0, Math.min(corner, w / 2, h / 2));
  const [tip, earEnd, straightEnd, cornerEnd, cornerStart, straightStart, earStart, bottom] =
    outlinePoints(w, h, mirrored, ear, corner);
  // Swapping x and y is a reflection, which turns every arc's sweep.
  const sw = (left: 0 | 1) => ((mirrored ? 1 - left : left) ^ (swap ? 1 : 0));
  const n = (v: number) => Math.round(v * 100) / 100;
  const pt = (p: Point) => (swap ? `${n(p.y)} ${n(p.x)}` : `${n(p.x)} ${n(p.y)}`);
  const parts = [`M${pt(tip)}`];
  if (ear > 0) parts.push(`A${n(ear)} ${n(ear)} 0 0 ${sw(0)} ${pt(earEnd)}`);
  parts.push(`L${pt(straightEnd)}`);
  if (corner > 0) parts.push(`A${n(corner)} ${n(corner)} 0 0 ${sw(1)} ${pt(cornerEnd)}`);
  parts.push(`L${pt(cornerStart)}`);
  if (corner > 0) parts.push(`A${n(corner)} ${n(corner)} 0 0 ${sw(1)} ${pt(straightStart)}`);
  parts.push(`L${pt(earStart)}`);
  if (ear > 0) parts.push(`A${n(ear)} ${n(ear)} 0 0 ${sw(0)} ${pt(bottom)}`);
  parts.push("Z");
  return parts.join(" ");
}

/** The bezel an island is pressed against — `IslandAnchor.Bezel`. */
export type Bezel = "top" | "bottom" | "left" | "right";

/**
 * The outline against any bezel — `IslandTabLayout.outlinePath(bezel:)`: the
 * left dock's, turned. Top and bottom are the left and right docks with x
 * and y swapped — a reflection, so the arcs keep their shape and only the
 * winding turns, which a clip does not mind.
 */
export function outlinePathAgainst(
  w: number, h: number, bezel: Bezel, ear = EAR_RADIUS, corner = CORNER_RADIUS,
): string {
  switch (bezel) {
    case "left": return outlinePath(w, h, false, ear, corner);
    case "right": return outlinePath(w, h, true, ear, corner);
    case "top": return outlinePath(h, w, false, ear, corner, true);
    case "bottom": return outlinePath(h, w, true, ear, corner, true);
  }
}

/** An arc the way `Path.addArc` takes one in a y-down view: `clockwise` walks the angle down. */
export interface Arc {
  cx: number;
  cy: number;
  r: number;
  startDegrees: number;
  endDegrees: number;
  clockwise: boolean;
}

/**
 * The handle under a tab this tall: from the top of its circle, on the
 * midline just above the bottom tip, round to the circle's bezel-side point.
 */
export function handleArc(h: number, mirrored: boolean): Arc {
  return {
    cx: TAB_WIDTH / 2, cy: h + HANDLE_DROP, r: HANDLE_RADIUS,
    startDegrees: 270, endDegrees: mirrored ? 360 : 180, clockwise: !mirrored,
  };
}

/** The same arc as an SVG path, for `#dock-handle`. */
export function handlePath(h: number, mirrored: boolean): string {
  const a = handleArc(h, mirrored);
  const sx = a.cx, sy = a.cy - a.r;
  const ex = mirrored ? a.cx + a.r : a.cx - a.r, ey = a.cy;
  // Walking the angle down (left dock) is counter-clockwise on screen: sweep 0.
  return `M${sx} ${sy} A${a.r} ${a.r} 0 0 ${a.clockwise ? 0 : 1} ${ex} ${ey}`;
}

/** Where the handle's ink stops, below the bottom tip: inside HANDLE_REACH. */
export function handleInkBottom(h: number): number {
  return h + HANDLE_DROP + HANDLE_STROKE / 2;
}

export function pickerSize(rows: number, dividers: number): Size {
  return {
    w: PICKER_WIDTH,
    h: PICKER_INSET * 2 + PICKER_HEADER + PICKER_ROW * Math.max(0, rows) + PICKER_DIVIDER * Math.max(0, dividers),
  };
}

/**
 * Where the picker goes, island-local: beside the tab, PICKER_GAP off its
 * inner side, centred on the slot that opened it, kept inside `within`.
 */
export function pickerOrigin(slot: number, size: Size, mirrored: boolean, within: Rect): Point {
  const x = mirrored ? -size.w - PICKER_GAP : TAB_WIDTH + PICKER_GAP;
  let y = slotCenter(slot).y - size.h / 2;
  y = Math.min(y, within.y + within.h - size.h);
  y = Math.max(y, within.y);
  return { x, y };
}

export type Slot =
  | { kind: "mochi" }
  | { kind: "cue" }
  | { kind: "character"; id: string }
  | { kind: "pinned"; id: string }
  | { kind: "add" };

/** The Swift `Slot.key`: what the table compares. */
export function slotKey(s: Slot): string {
  switch (s.kind) {
    case "character": return "character:" + s.id;
    case "pinned": return "pinned:" + s.id;
    default: return s.kind;
  }
}

/**
 * The column, top to bottom: Mochi, the cue if one waits, the other
 * characters, what is pinned, the "+". Never more than MAX_SLOTS, and the "+"
 * is always last.
 */
export function slotsFor(pinned: string[], characters: string[], cue: boolean): Slot[] {
  let out: Slot[] = [{ kind: "mochi" }];
  if (cue) out.push({ kind: "cue" });
  for (const id of characters.slice(0, MAX_CHARACTERS)) out.push({ kind: "character", id });
  for (const id of pinned) out.push({ kind: "pinned", id });
  if (out.length > MAX_SLOTS - 1) out = out.slice(0, MAX_SLOTS - 1);
  out.push({ kind: "add" });
  return out;
}

// ── Moving a pinned button along the column ───────────────────────────────────
//
// A dock's buttons are arranged on the dock: press one, drag it up or down,
// let go. The pinned buttons are one contiguous run of the column, after the
// characters and before the "+", and a button never leaves it.

/** The run of pinned slots, `hi` exclusive — `IslandTabLayout.pinnedRange`. */
export interface Run { lo: number; hi: number }

/**
 * The run of pinned slots, or null with fewer than two: one button has
 * nowhere to go, so a press on it carries the tab as a press on any other
 * slot does.
 */
export function pinnedRange(slots: readonly Slot[]): Run | null {
  let lo = -1;
  let hi = -1;
  slots.forEach((s, i) => {
    if (s.kind === "pinned") {
      if (lo < 0) lo = i;
      hi = i;
    }
  });
  return lo >= 0 && hi > lo ? { lo, hi: hi + 1 } : null;
}

/**
 * A pinned button on the move: the slot it came from, where its centre is
 * now (island-local, y down), and the slot it would land in.
 */
export interface Drag { from: number; y: number; to: number }

/** The slot a dragged button lands in: the one of the run whose centre is nearest `y`, never outside it. */
export function dropIndex(y: number, run: Run): number {
  const first = slotCenter(run.lo).y;
  const i = run.lo + Math.round((y - first) / PITCH);
  return Math.min(Math.max(i, run.lo), run.hi - 1);
}

/** Where the dragged button's centre draws: under the pointer, within half a pitch of the run's ends. */
export function dragY(y: number, run: Run): number {
  return Math.min(Math.max(y, slotCenter(run.lo).y - PITCH / 2), slotCenter(run.hi - 1).y + PITCH / 2);
}

/**
 * The slot each entry of the column draws in while one is dragged: the ones
 * between where it came from and where it would land step aside by one, the
 * rest stay. The dragged one answers `to`, but draws at `y`.
 */
export function drawnIndex(i: number, drag: Drag): number {
  if (i === drag.from) return drag.to;
  if (drag.from < drag.to && i > drag.from && i <= drag.to) return i - 1;
  if (drag.to < drag.from && i >= drag.to && i < drag.from) return i + 1;
  return i;
}

/** The pinned list after the drop. `from` and `to` are slots of the column; `run` says where the list starts in it. */
export function reordered(pinned: readonly string[], from: number, to: number, run: Run): string[] {
  const a = from - run.lo;
  const b = to - run.lo;
  if (a === b || a < 0 || b < 0 || a >= pinned.length || b >= pinned.length) return [...pinned];
  const next = [...pinned];
  const [item] = next.splice(a, 1);
  next.splice(b, 0, item);
  return next;
}
