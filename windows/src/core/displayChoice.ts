// What the island itself offers about the displays it is on: the small map that
// comes up beside it once it has been put down, and the menu of a right click —
// IslandDisplayChip.swift and IslandDisplayMenu.swift.
//
// Which entries there are, what each of them does to the preference, and where
// both go on the display. Nothing here draws or stores.

import { METRICS, RULES_PC, anchorFor, form as formOf, restingRect, squareEdge, type Bezel, type Point, type Rect, type Size } from "./anchor";
import { shown, toggling, type Mode } from "./displays";

export interface Choice {
  mode: Mode;
  selection: ReadonlySet<string>;
}

/** Either half of it offers these; a display's own is `toggle:` and its key. */
export type Pick = "only" | "all" | "follow" | "every" | "more" | `toggle:${string}`;

/** The preference after `pick`, on the island of display `here`; null when it is not one. */
export function picked(pick: string, here: string, now: Choice, keys: readonly string[]): Choice | null {
  if (pick.startsWith("toggle:")) {
    const key = pick.slice("toggle:".length);
    return keys.includes(key) ? toggling(key, now.mode, now.selection, keys) : null;
  }
  switch (pick) {
    case "only": return { mode: "custom", selection: new Set([here]) };
    case "all": return { mode: "all", selection: now.selection };
    case "follow": return { mode: "cursor", selection: now.selection };
    // The map's one button for all of them goes back the way it came.
    case "every": return now.mode === "all" ? { mode: "custom", selection: new Set([here]) } : { mode: "all", selection: now.selection };
    default: return null;
  }
}

export interface MenuRow {
  /** Null for a line that only says something. */
  id: Pick | null;
  title: string;
  /** Said at the end of the line, dimmed. */
  badge?: string;
  checked?: boolean;
  disabled?: boolean;
  /** A rule above it. */
  rule?: boolean;
}

/** `IslandDisplayMenu.menu(for:)`: the displays, then the ways of choosing them at once. */
export function menuRows(
  displays: readonly { key: string; label: string }[], here: string, now: Choice, t: (key: string) => string,
): MenuRow[] {
  const keys = displays.map((d) => d.key);
  const ticked = shown(keys, now.mode, now.selection);
  const several = keys.length > 1;
  return [
    { id: null, title: t("Show Notchy on") },
    ...displays.map(({ key, label }): MenuRow => ({
      id: `toggle:${key}`, title: label, checked: ticked.has(key),
      // The last one stays: Mochi always has somewhere to be.
      disabled: ticked.has(key) && ticked.size === 1,
      badge: several && key === here ? t("this display") : undefined,
    })),
    ...(several ? [
      { id: "only", title: t("Only on this display"), checked: ticked.size === 1 && ticked.has(here), rule: true },
      { id: "all", title: t("On every display"), checked: now.mode === "all" },
      { id: "follow", title: t("Follow the pointer"), checked: now.mode === "cursor", badge: t("1 Notchy") },
    ] satisfies MenuRow[] : [
      { id: null, title: t("Connect another display to choose"), rule: true, disabled: true },
    ] satisfies MenuRow[]),
    { id: "more", title: t("More display options…"), rule: true },
  ];
}

/** A display drawn on the map, in the map's own px. */
export const TILE_H = 46;

export interface Mini extends Rect {
  /** The side it is pressed against, where its corners are square. */
  square: Bezel | null;
}

export function tileWidth(size: Size): number {
  return Math.round(size.w / Math.max(size.h, 1) * TILE_H);
}

/** The small Notchy on it: where it rests on that display, and in the shape it has there. */
export function mini(size: Size, work: Rect, position: string): Mini {
  const rest = restingRect(position, size, work, METRICS, RULES_PC);
  const anchor = anchorFor(position, work.w, work.h);
  const tab = formOf(anchor) === "tab";
  const square = squareEdge(anchor);
  const k = TILE_H / Math.max(size.h, 1);
  const wide = tileWidth(size);
  const w = Math.max(rest.w * k, tab ? 5 : 13), h = Math.max(rest.h * k, tab ? 13 : 5);
  // Clear of the rounded corners, but flush with the edge it is against.
  const sides = tab ? 0 : 3;
  const between = (v: number, lo: number, hi: number) => Math.min(Math.max(v, lo), Math.max(lo, hi));
  return {
    square, w, h,
    x: between((rest.x + rest.w / 2) * k - w / 2, sides, wide - w - sides),
    y: square === "top" ? 0 : square === "bottom" ? TILE_H - h
      : between((rest.y + rest.h / 2) * k - h / 2, 3, TILE_H - h - 3),
  };
}

/** How far the map is from the island, and either of them from the display's edges. */
const GAP = 10;
const MARGIN = 6;

const within = (origin: Point, size: Size, area: Rect): Rect => ({
  x: Math.max(area.x + MARGIN, Math.min(origin.x, area.x + area.w - MARGIN - size.w)),
  y: Math.max(area.y + MARGIN, Math.min(origin.y, area.y + area.h - MARGIN - size.h)),
  ...size,
});

/** On the side of the island that faces into the display, clear of the taskbar. */
export function mapSpot(map: Size, island: Rect, position: string, screen: Size, work: Rect): Rect {
  const { x, y, w, h } = island;
  const { dock } = anchorFor(position, work.w, work.h);
  const at = dock
    ? { x: dock.side === "right" ? x - GAP - map.w : x + w + GAP, y: y + h / 2 - map.h / 2 }
    : { x: x + w / 2 - map.w / 2, y: y + h / 2 <= screen.h / 2 ? y + h + GAP : y - GAP - map.h };
  return within(at, map, work);
}

/** Where a menu goes for a pointer at `at`: down and to the right of it, or
 *  over to the other side of it where there is no room. */
export function menuSpot(menu: Size, at: Point, area: Rect): Rect {
  const right = area.x + area.w - MARGIN, bottom = area.y + area.h - MARGIN;
  return within({
    x: at.x + menu.w > right ? at.x - menu.w : at.x,
    y: at.y + menu.h > bottom ? at.y - menu.h : at.y,
  }, menu, area);
}
