// Where the island sits on screen, and what that means inside the window.
//
// Rust places the window against the chosen edge of the display (see
// island.rs); this decides where the island is drawn inside it, which way it
// grows, and which corners are square. The two halves have to agree: the rect
// pushed back to Rust is what decides click-through.
//
// Three kinds of position live here. Six names put the island against the top
// or the bottom edge, which is what Settings offers. A dock holds it against
// the left or right edge, standing up as a tab. A dropped point puts it
// anywhere — see "Free placement" below. `anchorFor` turns any of them into the
// one shape the rest of the island reads, so nothing downstream has to know
// which it was given.
//
// IslandAnchor.swift and src-tauri/src/anchor.rs are the other two ports of
// this arithmetic, value for value, and scripts/test-island-anchor.sh holds all
// three to the table in tests/fixtures/island-anchor.tsv. The operations below
// are written in Swift's order, and `min`/`max` are Swift's, because the table
// compares the numbers to the last bit.

export type IslandPosition =
  | "top-left"
  | "top-centre"
  | "top-right"
  | "bottom-left"
  | "bottom-centre"
  | "bottom-right";

/**
 * Next to the clock, where the notifications already are.
 *
 * Not the Mac's default, which is the notch: there is no notch on a PC, and
 * `IslandAnchor.defaultPosition` says why the two differ.
 */
export const DEFAULT_POSITION: IslandPosition = "bottom-right";

export const POSITIONS: ReadonlyArray<readonly [IslandPosition, string]> = [
  ["top-left", "Top left"],
  ["top-centre", "Top centre"],
  ["top-right", "Top right"],
  ["bottom-left", "Bottom left"],
  ["bottom-centre", "Bottom centre"],
  ["bottom-right", "Bottom right"],
];

/** The island's own pinned edge for a bar: "top" grows down, "bottom" up. */
export type Edge = "top" | "bottom";
export type Align = "left" | "centre" | "right";

/** The side of the display a docked island stands against. */
export type Side = "left" | "right";
export const SIDES: readonly Side[] = ["left", "right"];

/**
 * A screen edge the island is pressed against: where its corners go square and
 * bleed into the bezel.
 */
export type Bezel = "top" | "bottom" | "left" | "right";

/**
 * What the resting island looks like: the horizontal bar, or the tab a docked
 * island stands up into.
 */
export type Form = "bar" | "tab";

/**
 * The two docks and what to call them, after the six in Settings. English, for
 * the same reason POSITIONS is: it is the catalogue key, translated where drawn.
 */
export const DOCKS: ReadonlyArray<readonly [Side, string]> = [
  ["left", "Left edge"],
  ["right", "Right edge"],
];

// Swift's own `min` and `max`, which are not `Math`'s: they answer the other
// way round for a signed zero, and the table prints "-0.0" and "0.0" apart.
// Nothing ships that depends on the sign; the parity check would see it anyway.

function max(x: number, y: number): number {
  return y >= x ? y : x;
}

function min(x: number, y: number): number {
  return y < x ? y : x;
}

function clamp(n: number, lo: number, hi: number): number {
  return min(max(n, lo), hi);
}

/**
 * Mirrors `island::parse_position`: anything unknown falls back to the default.
 *
 * A dock reads as "bottom" here, and `alignOf` reads it as "right". That is
 * what an older build does with one — bottom-right, which is a place, rather
 * than nowhere — so `anchorFor` asks about docks first.
 */
export function edgeOf(p: string): Edge {
  return p.startsWith("top-") ? "top" : "bottom";
}

export function alignOf(p: string): Align {
  if (p.endsWith("-left")) return "left";
  // Both spellings, so a hand-edited settings.json still works.
  if (p.endsWith("-centre") || p.endsWith("-center")) return "centre";
  return "right";
}

// ── Free placement ────────────────────────────────────────────────────────────
//
// A list of six is a poor answer to "put Mochi there". The island can be picked
// up and dropped, and where it is dropped is kept as a *fraction* of the
// display's work area rather than as pixels.
//
// Fractions, because of what they do across displays: the same pair on a screen
// of another size or another scale is the same place, so the island reappears
// where it was put on whichever display the cursor is on. Pixels would need one
// position per monitor and would land somewhere else the moment one is resized.
//
// The stored string stays a single field — `free:0.734,0.882`, or `left:0.42`
// for a dock — because `parse_position` and `edgeOf` already fall back to the
// default on anything they do not recognise. An older build reading either
// lands in the bottom-right corner instead of losing the island.

/** Prefix that tells a dropped point from one of the six names. */
export const FREE_PREFIX = "free:";

/**
 * How near a spot a release still counts as aimed at it, in logical px.
 *
 * Around each of the six names it is the margin of the zone a drag lights up;
 * along the top and bottom of the work area it is how close a dropped island
 * has to be to press itself flush against the edge. Hugging an edge — square
 * corners bleeding into the bezel, growing out of it — is most of what the
 * island looks like, so it is worth a band this wide to land on.
 */
export const MAGNET = 48;

/**
 * The sizes the arithmetic needs, so the same rules can answer for a Mac as
 * well: there the resting island is the notch, which every display measures
 * for itself, and the panel is its own size. `tab` is the same island docked
 * against a side of the screen and standing up.
 */
export interface Metrics {
  restW: number;
  restH: number;
  panelW: number;
  panelH: number;
  tabW: number;
  tabH: number;
}

export interface Size {
  w: number;
  h: number;
}

export interface Point {
  x: number;
  y: number;
}

/** y-down, like the page, with the origin at the top-left. */
export interface Rect {
  x: number;
  y: number;
  w: number;
  h: number;
}

/**
 * The docked tab with nothing pinned to it: Mochi and the "+", which is
 * `tabSize(DEFAULT_SLOTS)` in core/tab.ts. Written out because this file is
 * compiled on its own by the parity suite; tests/island-tab.ts holds the two
 * to each other. `IslandAnchor.defaultTab`.
 */
export const DEFAULT_TAB: Size = { w: 56, h: 152 };

/** `IslandAnchor.Metrics(rest:panel:tab:)`: the default tab unless given. */
export function metricsFor(
  restW: number, restH: number, panelW: number, panelH: number,
  tab: Size = DEFAULT_TAB,
): Metrics {
  return { restW, restH, panelW, panelH, tabW: tab.w, tabH: tab.h };
}

/**
 * The PC island's own numbers — `COMPACT_W`, `NOTCH_H`, `PANEL_W`, `PANEL_H` in
 * core/layout.ts. Passed in rather than imported: this file is compiled on its
 * own by the parity suite, and the Mac's resting island is the notch, which
 * every display measures for itself.
 */
export const METRICS: Metrics = metricsFor(288, 32, 760, 700);

/** Where a dropped island rests: its centre, as a fraction of the work area. */
export interface FreePoint {
  fx: number;
  fy: number;
}

/**
 * Where a docked island rests: the side, and the tab's centre as a fraction of
 * the work area's height.
 */
export interface DockPoint {
  side: Side;
  fy: number;
}

export function isFree(p: string): boolean {
  return p.startsWith(FREE_PREFIX);
}

export function isDock(p: string): boolean {
  return parseDock(p) != null;
}

/** Swift's `CharacterSet.whitespaces`: tabs and the space separators, not line breaks. */
const BLANK = /^[\t\p{Zs}]+|[\t\p{Zs}]+$/gu;

/**
 * A decimal the way Swift's `Double(_:)` reads one. `Number` is looser — it
 * reads "" as 0, and takes "0x10" and "Infinity" — so `free:,` would have been
 * a point here and nothing in the other two ports. Swift also reads a
 * hexadecimal float, which Rust cannot; nobody writes one into a preference.
 */
const DECIMAL = /^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$/;

function parseNumber(s: string): number | null {
  const t = s.replace(BLANK, "");
  if (!DECIMAL.test(t)) return null;
  const n = Number(t);
  return Number.isFinite(n) ? n : null;
}

/** `free:0.734,0.882` → the point. Anything malformed reads as not-free. */
export function parseFree(p: string): FreePoint | null {
  if (!isFree(p)) return null;
  const parts = p.slice(FREE_PREFIX.length).split(",");
  if (parts.length !== 2) return null;
  const fx = parseNumber(parts[0]);
  const fy = parseNumber(parts[1]);
  if (fx == null || fy == null) return null;
  return { fx: clamp(fx, 0, 1), fy: clamp(fy, 0, 1) };
}

/** `right:0.42` → the dock. Anything malformed reads as not-docked. */
export function parseDock(p: string): DockPoint | null {
  for (const side of SIDES) {
    const prefix = `${side}:`;
    if (!p.startsWith(prefix)) continue;
    const fy = parseNumber(p.slice(prefix.length));
    if (fy == null) return null;
    return { side, fy: clamp(fy, 0, 1) };
  }
  return null;
}

/**
 * Four decimals: a pixel on an 8K display, and short enough to read in a file.
 * Trailing zeros dropped, so the three ports write the same string.
 */
export function fraction(n: number): string {
  return String(Math.round(clamp(n, 0, 1) * 10_000) / 10_000);
}

export function formatFree(fx: number, fy: number): string {
  return `${FREE_PREFIX}${fraction(fx)},${fraction(fy)}`;
}

export function formatDock(side: Side, fy: number): string {
  return `${side}:${fraction(fy)}`;
}

// ── Placing a dropped island ──────────────────────────────────────────────────

/**
 * The edge a free point is near enough to hug, or null out in the open.
 *
 * An island dropped along the top edge but nowhere near one of the spots is
 * still a free island — it just hugs the edge while it is there, pressed flush
 * against it by `freeGeometry`.
 */
export function hugOf(fy: number, areaH: number, m: Metrics = METRICS): Edge | null {
  const y = fy * areaH;
  if (y - m.restH / 2 <= MAGNET) return "top";
  if (areaH - (y + m.restH / 2) <= MAGNET) return "bottom";
  return null;
}

/** Window origin and island offsets for a dropped point, in work-area pixels. */
export interface FreeGeometry {
  /** Window origin inside the work area. Rust adds the area's own origin. */
  winX: number;
  winY: number;
  /** The island's resting centre x, inside the window. */
  offX: number;
  /** The island's anchored edge y, inside the window. */
  offY: number;
  /** Which of the island's own edges is pinned: "top" grows down, "bottom" up. */
  grow: Edge;
}

/**
 * The whole of free placement, as one pure function — because Rust has it too
 * (`anchor::free_geometry`) and the two have to land on the same pixel.
 *
 * The island grows away from the half it was dropped in, so a point near the
 * bottom unfolds upward into the room that is there rather than off the screen.
 * The window is clamped to the work area; the island is then clamped inside the
 * window by `islandX`/`islandY`, which is what makes a wide view slide inward
 * near an edge instead of hanging off it.
 *
 * Dropped near the top or the bottom, it is pressed all the way against that
 * edge. It hugs it — square corners — so a few pixels of daylight under a
 * square corner would read as a mistake rather than a choice.
 */
export function freeGeometry(
  fx: number, fy: number, areaW: number, areaH: number, m: Metrics = METRICS,
): FreeGeometry {
  const halfW = m.restW / 2;
  const halfH = m.restH / 2;
  const cx = clamp(fx * areaW, halfW, max(halfW, areaW - halfW));
  let cy = clamp(fy * areaH, halfH, max(halfH, areaH - halfH));
  switch (hugOf(fy, areaH, m)) {
    case "top":
      cy = halfH;
      break;
    case "bottom":
      cy = max(halfH, areaH - halfH);
      break;
    case null:
      break;
  }
  const grow: Edge = cy < areaH / 2 ? "top" : "bottom";
  const edgeY = grow === "top" ? cy - halfH : cy + halfH;
  const winX = fitWindow(cx - m.panelW / 2, areaW, m.panelW);
  const rawY = grow === "top" ? edgeY : edgeY - m.panelH;
  const winY = fitWindow(rawY, areaH, m.panelH);
  return { winX, winY, offX: cx - winX, offY: edgeY - winY, grow };
}

/** A window larger than the display pins to the near corner rather than drifting. */
function fitWindow(v: number, area: number, size: number): number {
  return size >= area ? 0 : clamp(v, 0, area - size);
}

// ── Placing a docked island ───────────────────────────────────────────────────

/** Window origin and the tab's place inside it, in work-area pixels. */
export interface DockGeometry {
  side: Side;
  /** Window origin inside the work area. */
  winX: number;
  winY: number;
  /**
   * The bezel's x inside the window: 0 on the left, the work area's right edge
   * on the right. What the island is pressed against.
   */
  edgeX: number;
  /** The tab's centre y, inside the window. */
  offY: number;
}

/**
 * The whole of docking, as one function.
 *
 * The window stands against the bezel and is centred on the tab, clamped to the
 * work area. An island that opens from a dock opens out of the edge and is
 * centred on the tab, so a card is beside the hand that reached for it rather
 * than at the top of the screen.
 */
export function dockGeometry(
  side: Side, fy: number, areaW: number, areaH: number, m: Metrics = METRICS,
): DockGeometry {
  const half = m.tabH / 2;
  const cy = clamp(fy * areaH, half, max(half, areaH - half));
  const winX = side === "left" ? 0 : fitWindow(areaW - m.panelW, areaW, m.panelW);
  const winY = fitWindow(cy - m.panelH / 2, areaH, m.panelH);
  const edgeX = side === "left" ? 0 : min(m.panelW, areaW - winX);
  return { side, winX, winY, edgeX, offY: cy - winY };
}

// ── What the island reads ─────────────────────────────────────────────────────

/** A position resolved against a display: the one shape the island draws from. */
export interface IslandAnchor {
  /**
   * The island's own pinned edge. "top" grows down, "bottom" grows up.
   * Meaningless for a dock, which grows out of the side.
   */
  edge: Edge;
  align: Align;
  /** The top or bottom screen edge it is pressed against, or null. */
  hug: Edge | null;
  /** Set for a dropped point; null for one of the six names. */
  free: FreeGeometry | null;
  /** Set for a dock; null otherwise. */
  dock: DockGeometry | null;
}

/**
 * Resolves a stored position against the work area it will be placed in.
 *
 * `areaW`/`areaH` are only read for a dropped point and a dock, so the six
 * names still answer before the first `ScreenInfo` arrives.
 */
export function anchorFor(
  p: string, areaW: number, areaH: number, m: Metrics = METRICS,
): IslandAnchor {
  const d = parseDock(p);
  if (d != null) {
    const dock = dockGeometry(d.side, d.fy, areaW, areaH, m);
    return { edge: "top", align: d.side === "left" ? "left" : "right", hug: null, free: null, dock };
  }
  const pt = parseFree(p);
  if (pt == null) {
    const edge = edgeOf(p);
    return { edge, align: alignOf(p), hug: edge, free: null, dock: null };
  }
  const free = freeGeometry(pt.fx, pt.fy, areaW, areaH, m);
  return { edge: free.grow, align: "centre", hug: hugOf(pt.fy, areaH, m), free, dock: null };
}

/** A docked island rests as a tab; everywhere else as the bar. */
export function form(a: IslandAnchor): Form {
  return a.dock == null ? "bar" : "tab";
}

/** The bezel whose corners go square, or null out in the open. See `radiusCss`. */
export function squareEdge(a: IslandAnchor): Bezel | null {
  if (a.dock) return a.dock.side;
  return a.hug;
}

/**
 * Where the island is drawn inside the window, given whether that window *is*
 * the resting bar — see `foldFor` in core/fold.ts, and `Fold::Bar` in island.rs.
 *
 * A boolean rather than the fold itself so this file goes on importing nothing:
 * it is compiled on its own by the parity suite.
 *
 * "Is", not "is about to be". The window and the island's offsets inside it
 * change in opposite directions — the bar's 0,0 is the very screen pixel the
 * panel's offsets land the island on — and the resize is an IPC round trip
 * away, so for its length only one of the two pairs is right.
 */
export function islandOrigin(
  a: IslandAnchor,
  windowIsBar: boolean,
  w: number,
  h: number,
): { x: number; y: number } {
  // The window is the bar, so the island fills it and there is nothing left to
  // place it inside. Anywhere else it takes its anchor within the panel's
  // frame — the wake strip included, where the island has retracted to nothing
  // and those offsets land outside the window, which is as invisible as a
  // retracted island is meant to be.
  if (windowIsBar) return { x: 0, y: 0 };
  return { x: islandX(a, w), y: islandY(a, h) };
}

/** Island x inside the window, for an island `w` wide. */
export function islandX(a: IslandAnchor, w: number, m: Metrics = METRICS): number {
  if (a.dock) return a.dock.side === "left" ? a.dock.edgeX : max(0, a.dock.edgeX - w);
  if (a.free) return clamp(a.free.offX - w / 2, 0, max(0, m.panelW - w));
  switch (a.align) {
    case "left":
      return 0;
    case "centre":
      return (m.panelW - w) / 2;
    case "right":
      return m.panelW - w;
  }
}

/**
 * Island y inside the window, for an island `h` tall.
 *
 * At the bottom this is rewritten on every animation frame as `h` changes, which
 * is what makes the island grow upward out of the edge and retract back into it.
 * A dock keeps the island centred on its tab as it grows, inside the window.
 */
export function islandY(a: IslandAnchor, h: number, m: Metrics = METRICS): number {
  if (a.dock) return clamp(a.dock.offY - h / 2, 0, max(0, m.panelH - h));
  if (a.free) {
    const y = a.edge === "top" ? a.free.offY : a.free.offY - h;
    return clamp(y, 0, max(0, m.panelH - h));
  }
  return a.edge === "top" ? 0 : m.panelH - h;
}

/**
 * Square against the edge it retracts into, rounded on the other side — and
 * rounded the whole way round once it is out in the open, where there is no
 * bezel for a square corner to disappear into. The twin of
 * `IslandAnchor.squareEdge`; corners in CSS order, top-left first. `b` is the
 * two on the bezel, which round as the island is lifted off it.
 */
export function radiusCss(a: IslandAnchor, r: number, b = 0): string {
  switch (squareEdge(a)) {
    case null:
      return `${r}px`;
    case "top":
      return `${b}px ${b}px ${r}px ${r}px`;
    case "bottom":
      return `${r}px ${r}px ${b}px ${b}px`;
    case "left":
      return `${b}px ${r}px ${r}px ${b}px`;
    case "right":
      return `${r}px ${b}px ${b}px ${r}px`;
  }
}

// ── On the screen ─────────────────────────────────────────────────────────────

/** What differs between the platforms about where a named position sits. */
export interface Rules {
  /**
   * Top positions placed against the screen's own top edge rather than the
   * work area's. On a Mac that is the notch alone: anywhere else along the top,
   * the resting bar would sit over the menus and the status items. A PC has no
   * menu bar, so all three.
   */
  topOverFrame: readonly Align[];
  /** Kept between a bottom position and the bottom of the work area. */
  bottomGap: number;
}

export const RULES_MAC: Rules = { topOverFrame: ["centre"], bottomGap: 0 };
/** `BOTTOM_GAP` in island.rs: the row an auto-hidden taskbar pops out of. */
export const RULES_PC: Rules = { topOverFrame: ["left", "centre", "right"], bottomGap: 2 };

// CGRect's own arithmetic, in its order: the table holds what Swift computed.

const maxX = (r: Rect) => r.x + r.w;
const maxY = (r: Rect) => r.y + r.h;
const midX = (r: Rect) => r.x + r.w / 2;
const midY = (r: Rect) => r.y + r.h / 2;

/** Half-open, like `CGRect.contains`: the right and bottom edges are outside. */
function contains(r: Rect, p: Point): boolean {
  return p.x >= r.x && p.x < maxX(r) && p.y >= r.y && p.y < maxY(r);
}

/** `CGRect.intersection`, with CGRect's null rect for two that never meet. */
function intersection(a: Rect, b: Rect): Rect {
  const x = max(a.x, b.x);
  const y = max(a.y, b.y);
  const x2 = min(maxX(a), maxX(b));
  const y2 = min(maxY(a), maxY(b));
  if (x2 < x || y2 < y) return { x: Infinity, y: Infinity, w: 0, h: 0 };
  return { x, y, w: x2 - x, h: y2 - y };
}

/** `CGRect.insetBy(dx:dy:)`: negative grows it. */
function inset(r: Rect, dx: number, dy: number): Rect {
  return { x: r.x + dx, y: r.y + dy, w: r.w - 2 * dx, h: r.h - 2 * dy };
}

/**
 * The window's origin on the screen for a stored position.
 *
 * `screen` is the display's size and `work` its work area inside it, both
 * y-down from the display's own top-left; the answer is in the same space.
 */
export function panelOrigin(
  p: string, screen: Size, work: Rect, m: Metrics, rules: Rules,
): Point {
  const a = anchorFor(p, work.w, work.h, m);
  if (a.dock) return { x: work.x + a.dock.winX, y: work.y + a.dock.winY };
  if (a.free) return { x: work.x + a.free.winX, y: work.y + a.free.winY };
  const area: Rect = a.edge === "top" && rules.topOverFrame.includes(a.align)
    ? { x: 0, y: 0, w: screen.w, h: screen.h }
    : work;
  let x: number;
  switch (a.align) {
    case "left":
      x = area.x;
      break;
    case "centre":
      x = midX(area) - m.panelW / 2;
      break;
    case "right":
      x = maxX(area) - m.panelW;
      break;
  }
  const y = a.edge === "top" ? area.y : maxY(area) - rules.bottomGap - m.panelH;
  return { x, y };
}

/**
 * Where the resting island sits on the screen for a stored position — what a
 * zone outlines and what a drop lands on. Same space as `panelOrigin`.
 */
export function restingRect(
  p: string, screen: Size, work: Rect, m: Metrics, rules: Rules,
): Rect {
  const a = anchorFor(p, work.w, work.h, m);
  const o = panelOrigin(p, screen, work, m, rules);
  const w = a.dock == null ? m.restW : m.tabW;
  const h = a.dock == null ? m.restH : m.tabH;
  return { x: o.x + islandX(a, w, m), y: o.y + islandY(a, h, m), w, h };
}

// ── Where a drop lands ────────────────────────────────────────────────────────

export type DropZoneKind =
  | { type: "preset"; name: IslandPosition }
  | { type: "dock"; side: Side };

/** A place a drag can be let go of to land somewhere exact. */
export interface DropZone {
  kind: DropZoneKind;
  /** The area a release snaps from — what an overlay outlines. */
  rect: Rect;
  /**
   * Where the island lands. A dock's is at the middle of its side; the real
   * spot follows the pointer up and down the strip.
   */
  landing: Rect;
}

/**
 * The zones a drag lights up on one display.
 *
 * Built from `restingRect`, so a zone is exactly where its island would land
 * and an overlay can never point at a spot the drop does not reach. The six
 * names get their landing spot and `MAGNET` around it; the two docks get strips
 * down the sides of the work area, between the corners.
 */
export function zones(screen: Size, work: Rect, m: Metrics, rules: Rules): DropZone[] {
  const bounds: Rect = { x: 0, y: 0, w: screen.w, h: screen.h };
  const out: DropZone[] = POSITIONS.map(([name]) => {
    const land = restingRect(name, screen, work, m, rules);
    return {
      kind: { type: "preset", name },
      rect: intersection(inset(land, -MAGNET, -MAGNET), bounds),
      landing: land,
    };
  });
  // Swift's `max()` and `min()` over a sequence, falling back when it is empty.
  let from: number | null = null;
  let to: number | null = null;
  for (const z of out) {
    if (z.kind.type !== "preset") continue;
    if (edgeOf(z.kind.name) === "top") {
      if (from == null || from < maxY(z.rect)) from = maxY(z.rect);
    } else if (to == null || z.rect.y < to) {
      to = z.rect.y;
    }
  }
  const top = from ?? work.y;
  const bottom = to ?? maxY(work);
  const stripW = m.tabW + MAGNET;
  for (const side of SIDES) {
    const x = side === "left" ? work.x : maxX(work) - stripW;
    out.push({
      kind: { type: "dock", side },
      rect: { x, y: top, w: stripW, h: max(0, bottom - top) },
      landing: restingRect(formatDock(side, 0.5), screen, work, m, rules),
    });
  }
  return out;
}

/**
 * The zone under the pointer, or null out in the open. Where two overlap — a
 * narrow display — the one whose landing spot is nearest wins, and of two as
 * near, the first.
 */
export function zoneAt(p: Point, list: readonly DropZone[]): DropZone | null {
  let best: DropZone | null = null;
  let bestD = 0;
  for (const z of list) {
    if (!contains(z.rect, p)) continue;
    const d = Math.hypot(midX(z.landing) - p.x, midY(z.landing) - p.y);
    if (best == null || d < bestD) {
      best = z;
      bestD = d;
    }
  }
  return best;
}

/**
 * What a release stores.
 *
 * The zone under the pointer when there is one — the pointer, because that is
 * what the zone lit up for — and otherwise the place the island's resting
 * centre was carried to, as a fraction of the work area. Same space as
 * `panelOrigin`.
 */
export function dropPosition(
  pointer: Point, centre: Point, screen: Size, work: Rect, m: Metrics, rules: Rules,
): string {
  const z = zoneAt(pointer, zones(screen, work, m, rules));
  if (z != null) {
    if (z.kind.type === "preset") return z.kind.name;
    if (!(work.h > 0)) return formatDock(z.kind.side, 0.5);
    const half = m.tabH / 2 / work.h;
    const fy = (pointer.y - work.y) / work.h;
    return formatDock(z.kind.side, clamp(fy, half, max(half, 1 - half)));
  }
  const fx = work.w > 0 ? (centre.x - work.x) / work.w : 0.5;
  const fy = work.h > 0 ? (centre.y - work.y) / work.h : 0.5;
  return formatFree(fx, fy);
}
