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
/** How much of a mini's big eyes a character keeps on the tab: at 34 px he is
 *  no pill of the bar (`BotEngine.eyeTrim`). */
export const EYE_TRIM = 0.78;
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
  w: number, h: number, mirrored: boolean, ear = EAR_RADIUS, corner = CORNER_RADIUS,
): string {
  ear = Math.max(0, Math.min(ear, w / 2, h / 2));
  corner = Math.max(0, Math.min(corner, w / 2, h / 2));
  const [tip, earEnd, straightEnd, cornerEnd, cornerStart, straightStart, earStart, bottom] =
    outlinePoints(w, h, mirrored, ear, corner);
  const sw = (left: 0 | 1) => (mirrored ? 1 - left : left);
  const n = (v: number) => Math.round(v * 100) / 100;
  const pt = (p: Point) => `${n(p.x)} ${n(p.y)}`;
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

/**
 * Where a bar or a card meets its bezel it keeps its whole rectangle and grows
 * two ears outside it: concave fillets of this radius at its two corners on
 * the bezel — `IslandTabLayout.bezelEar`, the prototype's own ears. Drawn by
 * style.css's `#island[data-ears]::before/::after`, whose 14 is this.
 */
export const BEZEL_EAR = 14;
/** Under this much of a shoulder the outline is the plain rectangle's. */
export const SHOULDER_GONE = 0.02;

/** The bezel an island is pressed against — `IslandAnchor.Bezel`. */
export type Bezel = "top" | "bottom" | "left" | "right";

/**
 * The island's outline as an SVG path — IslandShape's: square corners on the
 * bezel, the others rounded by `r`, and with `ears` the two fillets outside
 * the rectangle at its corners on the bezel (tab.ts BEZEL_EAR,
 * `IslandTabLayout.earsPath`). Moved by `dx`, `dy` for a box that is not the
 * island's own: the snow's, which runs out onto the ears. Subpaths that do
 * not overlap, so `path(nonzero, …)` is their union. `square` is the bezel
 * the island is pressed against (anchor.ts `squareEdge`), null in the open.
 */
export function islandOutlineD(
  square: Bezel | null, w: number, h: number, r: number, ears: boolean, dx = 0, dy = 0,
): string {
  const n = (v: number) => Math.round(v * 100) / 100;
  const pt = (x: number, y: number) => `${n(x + dx)} ${n(y + dy)}`;
  const rr = Math.min(r, w / 2, h / 2);
  const tl = square === null || square === "bottom" || square === "right" ? rr : 0;
  const tr = square === null || square === "bottom" || square === "left" ? rr : 0;
  const br = square === null || square === "top" || square === "left" ? rr : 0;
  const bl = square === null || square === "top" || square === "right" ? rr : 0;
  const arc = (rad: number, x: number, y: number) => (rad > 0 ? `A${n(rad)} ${n(rad)} 0 0 1 ${pt(x, y)}` : "");
  const parts = [
    `M${pt(tl, 0)}`, `L${pt(w - tr, 0)}`, arc(tr, w, tr),
    `L${pt(w, h - br)}`, arc(br, w - br, h),
    `L${pt(bl, h)}`, arc(bl, 0, h - bl),
    `L${pt(0, tl)}`, arc(tl, tl, 0), "Z",
  ];
  if (ears && square !== null) {
    // Built against the top, then turned: a reflection turns the arcs' sweep,
    // a rotation (the right side: swapped, then mirrored) does not.
    const e = BEZEL_EAR;
    const l = square === "top" || square === "bottom" ? w : h;
    const turn: (x: number, y: number) => [number, number] = {
      top: (x: number, y: number): [number, number] => [x, y],
      bottom: (x: number, y: number): [number, number] => [x, h - y],
      left: (x: number, y: number): [number, number] => [y, x],
      right: (x: number, y: number): [number, number] => [w - y, x],
    }[square];
    const sweep = square === "bottom" || square === "left" ? 0 : 1;
    const p = (x: number, y: number) => { const [X, Y] = turn(x, y); return pt(X, Y); };
    parts.push(
      `M${p(-e, 0)}`, `A${n(e)} ${n(e)} 0 0 ${sweep} ${p(0, e)}`, `L${p(0, 0)}`, "Z",
      `M${p(l, 0)}`, `L${p(l, e)}`, `A${n(e)} ${n(e)} 0 0 ${sweep} ${p(l + e, 0)}`, "Z",
    );
  }
  return parts.filter((part) => part.length > 0).join(" ");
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
 * Whether the column holds the cue — the slot the focus clock and the glass
 * of water are drawn in. The Mac draws both inside it (`IslandTabContent`),
 * so with the cue right-clicked off the tab there is nowhere else for either
 * to be; here they are the island's own elements, placed at the slot, and
 * this is what says whether to place them at all.
 *
 * Takes anything with a `kind`: the column's own slots, and the lighter list
 * a resting copy is sent (`RestingState.tabSlots`).
 */
export function hasCue(slots: readonly { kind: string }[]): boolean {
  return slots.some((s) => s.kind === "cue");
}

/**
 * Whether a slot can be taken off the tab with a right-click, and put back by
 * its row in the "+" card: everything but the "+" itself, which is the way
 * back — `IslandTabLayout.removable`.
 */
export function removable(s: Slot): boolean {
  return s.kind !== "add";
}

/**
 * The column, top to bottom: Mochi, the cue if one waits, the other
 * characters, what is pinned, the "+". Never more than MAX_SLOTS, and the "+"
 * is always last.
 *
 * `hidden` is what was right-clicked off the tab, by slot key; `order` is the
 * column as it was last dragged into shape, also by key. A pinned button that
 * is taken off is taken out of `pinned` instead, so its tick goes out of the
 * "+" card with it.
 */
export function slotsFor(
  pinned: readonly string[], characters: readonly string[], cue: boolean,
  hidden: readonly string[] = [], order: readonly string[] = [],
): Slot[] {
  let out: Slot[] = [{ kind: "mochi" }];
  if (cue) out.push({ kind: "cue" });
  for (const id of characters.slice(0, MAX_CHARACTERS)) out.push({ kind: "character", id });
  for (const id of pinned) out.push({ kind: "pinned", id });
  if (hidden.length > 0) {
    const away = new Set(hidden);
    out = out.filter((s) => !away.has(slotKey(s)));
  }
  out = ordered(out, order);
  if (out.length > MAX_SLOTS - 1) out = out.slice(0, MAX_SLOTS - 1);
  out.push({ kind: "add" });
  return out;
}

/**
 * The column in the order it was dragged into: what `order` names, in its
 * order, then everything it has never seen — a button pinned since the last
 * drag, a task that has just started — at the end, where a freshly pinned
 * button has always gone (`IslandTabLayout.ordered`).
 */
export function ordered(slots: readonly Slot[], order: readonly string[]): Slot[] {
  if (order.length === 0) return [...slots];
  const rest = [...slots];
  const out: Slot[] = [];
  for (const key of order) {
    const i = rest.findIndex((s) => slotKey(s) === key);
    if (i >= 0) out.push(rest.splice(i, 1)[0]);
  }
  return [...out, ...rest];
}

// ── Moving a button along the column ──────────────────────────────────────────
//
// A dock's buttons are arranged on the dock: press one, drag it up or down,
// let go. Every slot but the "+" can be moved — Mochi, the cue, a character, a
// pinned button — and none of them can pass the "+", which is always last.

/** The run a button can be dragged along, `hi` exclusive — `IslandTabLayout.movableRange`. */
export interface Run { lo: number; hi: number }

/**
 * The whole column above the "+", or null with fewer than two in it: one
 * button has nowhere to go, so a press on it carries the tab as a press on
 * any other slot does.
 */
export function movableRange(slots: readonly Slot[]): Run | null {
  const n = slots.length - (slots[slots.length - 1]?.kind === "add" ? 1 : 0);
  return n > 1 ? { lo: 0, hi: n } : null;
}

/**
 * A button on the move: the slot it came from, where its centre is now
 * (island-local, y down), and the slot it would land in.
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

/**
 * The list after the drop — the column's keys, or any list laid along `run`.
 * `from` and `to` are slots of the column; `run` says where the list starts.
 */
export function reordered(list: readonly string[], from: number, to: number, run: Run): string[] {
  const a = from - run.lo;
  const b = to - run.lo;
  if (a === b || a < 0 || b < 0 || a >= list.length || b >= list.length) return [...list];
  const next = [...list];
  const [item] = next.splice(a, 1);
  next.splice(b, 0, item);
  return next;
}

/**
 * The id a pinned slot's key carries, or null for any other key: the way back
 * from a column of keys to the pinned list — `IslandTabLayout.pinnedID`.
 */
export function pinnedID(key: string): string | null {
  return key.startsWith("pinned:") ? key.slice("pinned:".length) : null;
}
