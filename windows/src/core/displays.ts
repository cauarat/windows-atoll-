// Which displays Mochi is on, which one is live, and where she sits on each.
//
// The rules half of IslandDisplays.swift, value for value, and checked against
// the table its tests write (tests/fixtures/island-displays.tsv) by
// tests/island-displays-parity.ts; displays.rs is the third port. Free
// functions over plain values, so they answer with no display attached.
//
// A display arrives here already keyed. Telling two identical monitors apart —
// the ColorSync UUID and its place among its twins, `IslandDisplays.keys(for:)`
// — is the Mac's own business, read off its own screens, and stays there.
//
// Frames are in the Mac's space, y-up, because that is where the table was
// written: see `pointerIsOn` for the one rule where that shows.
//
// Imports nothing, so the parity suite can compile it on its own.

export interface Point {
  x: number;
  y: number;
}

export interface Rect {
  x: number;
  y: number;
  w: number;
  h: number;
}

/** A display reduced to what the rules actually need. */
export interface DisplayInfo {
  /** Stable across reconnects and reboots; null when the system will not give one. */
  id: string | null;
  frame: Rect;
  /** What the display calls itself. */
  name: string;
}

// ── Telling displays apart ────────────────────────────────────────────────────

/**
 * Whether a stored entry means this display.
 *
 * Exactly, or — for a bare UUID written before displays had keys — every
 * display with that UUID, which is what ticking "LF24T35" meant then.
 */
export function matches(entry: string, key: string): boolean {
  return entry === key || (!entry.includes("#") && key.startsWith(`${entry}#`));
}

/** Swift's `(minX, minY) < (minX, minY)`: left to right, then by `y` where two share an x. */
function leftToRight(a: Rect, b: Rect): number {
  if (a.x !== b.x) return a.x < b.x ? -1 : 1;
  if (a.y !== b.y) return a.y < b.y ? -1 : 1;
  return 0;
}

/**
 * What Settings calls each display: its name, numbered left to right when two
 * displays share it.
 */
export function labels(displays: readonly DisplayInfo[]): string[] {
  const names = displays.map((d) => (d.name === "" ? "Display" : d.name));
  return displays.map((_, i) => {
    const twins = displays
      .map((_, j) => j)
      .filter((j) => names[j] === names[i])
      .sort((a, b) => leftToRight(displays[a].frame, displays[b].frame));
    if (twins.length <= 1) return names[i];
    return `${names[i]} (${twins.indexOf(i) + 1})`;
  });
}

// ── Which displays ────────────────────────────────────────────────────────────

/**
 * Where the island may be: on the display the pointer is on; on every display,
 * live under the pointer; on the main display only; on the displays ticked on
 * the map, an island on each.
 */
export type Mode = "cursor" | "all" | "main" | "custom";
export const MODES: readonly Mode[] = ["cursor", "all", "main", "custom"];

/**
 * The mode a preference describes. Before there were modes there was only the
 * selection: empty meant "follow the pointer everywhere", anything else meant
 * "these displays".
 */
export function migratedMode(stored: string | null, selection: ReadonlySet<string>): Mode {
  const known = MODES.find((m) => m === stored);
  if (known != null) return known;
  return selection.size === 0 ? "cursor" : "custom";
}

/**
 * The displays the island may be on, as indices; the first display is the main
 * one.
 *
 * A custom choice with none of its displays attached falls back to the main
 * display. Unplugging the one display somebody picked must not leave Mochi with
 * nowhere to be, and must not turn into an island on every display either; the
 * choice is kept for when the display comes back.
 */
export function allowed(keys: readonly string[], mode: Mode, selection: ReadonlySet<string>): number[] {
  if (keys.length === 0) return [];
  switch (mode) {
    case "cursor":
    case "all":
      return keys.map((_, i) => i);
    case "main":
      return [0];
    case "custom": {
      const entries = [...selection];
      const picked = keys
        .map((_, i) => i)
        .filter((i) => entries.some((entry) => matches(entry, keys[i])));
      return picked.length === 0 ? [0] : picked;
    }
  }
}

/**
 * Whether a point is on a display, the way the pointer is.
 *
 * In the Mac's y-up space a pointer pressed against the top of the screen
 * reads the frame's top edge — `y + h` — which a half-open containment test
 * would leave out, and the top of the screen is exactly where the notch is. So
 * the bottom edge is the one left out instead. A caller in a y-down space
 * flips first, or the top row of its screen falls through.
 */
export function pointerIsOn(p: Point, r: Rect): boolean {
  return p.x >= r.x && p.x < r.x + r.w && p.y > r.y && p.y <= r.y + r.h;
}

/** Where the live island goes, and which displays get a resting one. */
export interface Plan {
  live: number | null;
  resting: number[];
}

/**
 * The whole of "which island is where", as one function.
 *
 * The live island goes to the allowed display under the pointer, except while
 * it is locked — a card open, or being carried — when moving it would take it
 * out from under the hand. `main` never follows the pointer. `all` and
 * `custom` rest an island on every other allowed display.
 */
export function plan(
  displays: readonly DisplayInfo[], keys: readonly string[], mode: Mode,
  selection: ReadonlySet<string>, cursor: Point | null, liveOn: number | null, liveLocked: boolean,
): Plan {
  const ok = allowed(keys, mode, selection);
  if (ok.length === 0) return { live: null, resting: [] };
  const first = ok[0];
  const under = cursor == null ? undefined : ok.find((i) => pointerIsOn(cursor, displays[i].frame));
  let live: number;
  if (liveLocked && liveOn != null && ok.includes(liveOn)) {
    live = liveOn;
  } else if (under != null) {
    live = under;
  } else if (liveOn != null && ok.includes(liveOn)) {
    live = liveOn;
  } else {
    live = first;
  }
  const resting = mode === "all" || mode === "custom" ? ok.filter((i) => i !== live) : [];
  return { live, resting };
}

// ── Choosing from the island itself ───────────────────────────────────────────

/**
 * The attached displays that show a Notchy under the preference, as keys: what
 * the island's right-click menu ticks. Following the pointer, every display can
 * have it, so every one is ticked.
 */
export function shown(keys: readonly string[], mode: Mode, selection: ReadonlySet<string>): Set<string> {
  return new Set(allowed(keys, mode, selection).map((i) => keys[i]));
}

/** Chosen displays that are not attached right now. */
function away(keys: readonly string[], mode: Mode, selection: ReadonlySet<string>): string[] {
  if (mode !== "custom") return [];
  return [...selection].filter((entry) => !keys.some((k) => matches(entry, k)));
}

/**
 * The choice after ticking or unticking `key` in that menu.
 *
 * It starts from what is ticked now, so unticking one display out of "every
 * display" leaves the others. The last display cannot be unticked: Mochi always
 * has somewhere to be. Every attached display ticked is "every display". Chosen
 * displays that are not attached are kept.
 */
export function toggling(
  key: string, mode: Mode, selection: ReadonlySet<string>, keys: readonly string[],
): { mode: Mode; selection: Set<string> } {
  const ticked = shown(keys, mode, selection);
  if (ticked.has(key)) {
    if (ticked.size <= 1) return { mode, selection: new Set(selection) };
    ticked.delete(key);
  } else {
    ticked.add(key);
  }
  return {
    mode: keys.every((k) => ticked.has(k)) ? "all" : "custom",
    selection: new Set([...ticked, ...away(keys, mode, selection)]),
  };
}

/**
 * The displays with a Notchy on them while one is carried off `origin`: where a
 * duplicate cannot be put down, as there is never more than one on a display.
 * Following the pointer there is only ever the one in the hand, however many
 * displays it may go to.
 */
export function occupied(
  keys: readonly string[], mode: Mode, selection: ReadonlySet<string>, origin: string | null,
): Set<string> {
  const had = mode === "cursor" ? new Set<string>() : shown(keys, mode, selection);
  if (origin != null && keys.includes(origin)) had.add(origin);
  return had;
}

/**
 * The choice after a duplicate was put down on `target`: the displays that had
 * one, and that one. A display that already has one takes no other, so nothing
 * changes. Every attached display is "every display"; chosen displays that are
 * not attached are kept.
 */
export function duplicating(
  target: string, origin: string | null, mode: Mode, selection: ReadonlySet<string>,
  keys: readonly string[],
): { mode: Mode; selection: Set<string> } {
  const now = occupied(keys, mode, selection, origin);
  if (!keys.includes(target) || now.has(target)) return { mode, selection: new Set(selection) };
  now.add(target);
  return {
    mode: keys.every((k) => now.has(k)) ? "all" : "custom",
    selection: new Set([...now, ...away(keys, mode, selection)]),
  };
}

// ── Where on each ─────────────────────────────────────────────────────────────

/** A display's own position, or the default one it has never been given. */
export function position(
  key: string, positions: Readonly<Record<string, string>>, fallback: string,
): string {
  return Object.hasOwn(positions, key) ? positions[key] : fallback;
}

/**
 * What the choice of displays becomes once the island has been dropped on
 * `target`, having been picked up on `origin`.
 *
 * The drop wins: a hand that carried the island somewhere wanted it there.
 * Following the pointer, or on every display, it is already allowed. On the
 * main display alone, or one chosen display, the choice moves with it. Among
 * several chosen displays, the one it came from is swapped for the one it went
 * to. Chosen displays that are not attached are kept.
 */
export function afterDrop(
  mode: Mode, selection: ReadonlySet<string>, keys: readonly string[],
  origin: string | null, target: string,
): { mode: Mode; selection: Set<string> } {
  switch (mode) {
    case "cursor":
    case "all":
      return { mode, selection: new Set(selection) };
    case "main":
      if (keys[0] === target) return { mode, selection: new Set(selection) };
      return { mode: "custom", selection: new Set([target]) };
    case "custom": {
      // Bare UUIDs become keys first, so the set is edited display by display.
      const set = new Set<string>();
      for (const entry of selection) {
        const hits = keys.filter((k) => matches(entry, k));
        if (hits.length === 0) set.add(entry);
        else for (const k of hits) set.add(k);
      }
      const attached = [...set].filter((k) => keys.includes(k));
      if (attached.includes(target)) return { mode: "custom", selection: set };
      if (attached.length <= 1) {
        for (const k of attached) set.delete(k);
      } else if (origin != null && attached.includes(origin)) {
        set.delete(origin);
      }
      set.add(target);
      return { mode: "custom", selection: set };
    }
  }
}
