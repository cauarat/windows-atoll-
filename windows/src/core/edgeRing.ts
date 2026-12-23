// The buttons around the island's border — port of IslandEdgeLayout.swift and
// IslandEdgeAction.swift.
//
// Kept free of the DOM so the geometry can be read, and reasoned about, on its
// own. That matters more here than anywhere else in this app: these circles
// decide what the pointer can click on a transparent window covering part of
// the screen, and getting them wrong makes that part of the display unclickable
// — the island pushes their bounds to Rust as its own.
//
// A side that faces a bezel has nowhere to put a button. The island draws by
// the Mac's rule for that, "Out of the way of the bezel" below: a button whose
// side has no room goes to the row under the island, else the row over it.
// `layout` is this port's older answer — `bottom` read as "away from the edge
// the island rests on", a side mirrored inward against a corner — kept for
// what still reads it. The stored side keeps its name either way: it is a
// contract value.

import type { Align, Edge } from "./anchor";

export type EdgeSide = "left" | "right" | "bottom";

/** One button on the island's border. `action` is a pill id or a built-in. */
export interface EdgeButton {
  action: string;
  side: EdgeSide;
}

export const DIAMETER = 34;
/** Clear air between the island's edge and a button. */
export const GAP = 10;
/** Between two buttons on the same side. */
export const SPACING = 8;

/** How far a run of `count` buttons reaches along its side. */
export function span(count: number): number {
  return count <= 0 ? 0 : count * DIAMETER + (count - 1) * SPACING;
}

/** Where the island sits, which is what decides where a side can be. */
export interface Anchor {
  edge: Edge;
  align: Align;
}

/**
 * The side a button is actually drawn on.
 *
 * A column that would fall outside the window is mirrored to the other side,
 * and both columns merge into one when that happens — two runs at the same x,
 * each numbering itself from zero, would draw every button on top of another.
 */
function effectiveSide(side: EdgeSide, align: Align): EdgeSide {
  if (side === "bottom") return "bottom";
  if (align === "right") return "left";
  if (align === "left") return "right";
  return side;
}

export interface PlacedButton {
  button: EdgeButton;
  /** Centre, in island-local coordinates: origin at the island's top-left. */
  x: number;
  y: number;
}

/**
 * Every button's centre, island-local.
 *
 * Side buttons stack down the island's middle; the row spreads across it. A run
 * longer than the island simply overhangs, which is the normal case rather than
 * an edge case: the island is 32 px tall when it rests and two buttons are 76.
 */
export function layout(
  all: readonly EdgeButton[],
  anchor: Anchor,
  islandW: number,
  islandH: number,
): PlacedButton[] {
  const groups = new Map<EdgeSide, EdgeButton[]>();
  for (const button of all) {
    const side = effectiveSide(button.side, anchor.align);
    const list = groups.get(side);
    if (list) list.push(button);
    else groups.set(side, [button]);
  }

  const out: PlacedButton[] = [];
  const step = DIAMETER + SPACING;
  const reach = GAP + DIAMETER / 2;
  for (const [side, list] of groups) {
    list.forEach((button, index) => {
      const offset = (index - (list.length - 1) / 2) * step;
      if (side === "bottom") {
        // Away from the edge the island rests on, so it is always on screen.
        const y = anchor.edge === "top" ? islandH + reach : -reach;
        out.push({ button, x: islandW / 2 + offset, y });
      } else {
        const x = side === "left" ? -reach : islandW + reach;
        out.push({ button, x, y: islandH / 2 + offset });
      }
    });
  }
  return out;
}

export interface Rect {
  x: number;
  y: number;
  w: number;
  h: number;
}

/**
 * The island plus its buttons, island-local. `(0, 0, w, h)` when there are
 * none, so an island with no ring behaves exactly as it did before there was
 * one.
 */
export function chromeBounds(
  all: readonly EdgeButton[],
  anchor: Anchor,
  islandW: number,
  islandH: number,
): Rect {
  let minX = 0;
  let minY = 0;
  let maxX = islandW;
  let maxY = islandH;
  for (const placed of layout(all, anchor, islandW, islandH)) {
    minX = Math.min(minX, placed.x - DIAMETER / 2);
    minY = Math.min(minY, placed.y - DIAMETER / 2);
    maxX = Math.max(maxX, placed.x + DIAMETER / 2);
    maxY = Math.max(maxY, placed.y + DIAMETER / 2);
  }
  return { x: minX, y: minY, w: maxX - minX, h: maxY - minY };
}

/**
 * The buttons that are actually on screen.
 *
 * They belong to the open island, not to the bar it rests as: around a resting
 * bar they would float against the screen edge with nothing to be attached to.
 * One function rather than a check in each place, because the drawing and the
 * click-through have to agree exactly — a button drawn with no clickable area
 * does nothing, and a clickable area with no button steals clicks from whatever
 * is behind it.
 */
export function visible(all: readonly EdgeButton[], expanded: boolean): readonly EdgeButton[] {
  return expanded ? all : [];
}

/** The one pill that joins the dashboard in the row instead of the column. */
const ROW_PILL = "integration_music";

/**
 * What a fresh install starts with: the message services down the near side,
 * and what you glance at rather than answer — the player and the dashboard —
 * in the row along the island's inner edge.
 *
 * The Mac deals its pills alternately left and right and leaves the dashboard
 * alone underneath. This is the arrangement of the Mac that was being copied
 * from rather than that default, which is also the safer of the two here: the
 * row is the one side that can never be against a screen edge, and a column
 * that can be is mirrored inward by `effectiveSide` anyway.
 *
 * Water and the calendar close the row: they were tabs in the island's header
 * until they moved out onto the ring, on both platforms.
 *
 * The dashboard is dealt rather than migrated in. The Mac has a migration
 * because a free-standing satellite preceded the ring there; no release of this
 * build had carried a ring before it, so there was nothing to migrate. The two
 * header tabs are the exception, and settings.rs v2 adds them to a stored ring.
 */
export function defaults(pills: readonly string[]): EdgeButton[] {
  const out: EdgeButton[] = [];
  for (const action of pills) if (action !== ROW_PILL) out.push({ action, side: "left" });
  if (pills.includes(ROW_PILL)) out.push({ action: ROW_PILL, side: "bottom" });
  return addingMoved(out);
}

/**
 * The built-ins that used to be tabs in the island's header and now hang off
 * its inner edge: water, then the calendar — `IslandEdgeLayout.movedFromHeader`.
 * A ring somebody already arranged is given them once by the settings
 * migration in Rust (`settings.rs`, v2), with this same rule.
 */
export const MOVED_FROM_HEADER: readonly string[] = ["hydration", "agenda"];

/** `list` with whichever of `MOVED_FROM_HEADER` it lacks added in the row. */
export function addingMoved(list: readonly EdgeButton[]): EdgeButton[] {
  const taken = new Set(list.map((b) => b.action));
  return [
    ...list,
    ...MOVED_FROM_HEADER.filter((a) => !taken.has(a)).map((action) => ({ action, side: "bottom" as const })),
  ];
}

/**
 * The ring the island draws, and so the one the pointer can hit: without the
 * Agenda while the Agenda is off, and without Jarvis while his notices are —
 * `AppState.drawnEdgeButtons`. Filtered on the
 * way out rather than out of the stored list, so switching it off and on again
 * gives the disc back where the user had put it.
 */
export function drawn(all: readonly EdgeButton[], agendaEnabled: boolean, jarvisEnabled: boolean): EdgeButton[] {
  return all.filter((b) => (b.action !== "agenda" || agendaEnabled) && (b.action !== "jarvis" || jarvisEnabled));
}

// ── Out of the way of the bezel ──────────────────────────────────────────────
//
// The Mac's own answer to the problem `effectiveSide` solves here, from
// `IslandEdgeLayout.blocked` and `placed`: a side with less than one button's
// room between the island and the edge of what can be drawn in sends its
// buttons to the row under the island, else to the row over it. A docked
// island needs it — pressed against the left of the screen, there is no room
// on its left at all, and a corner's mirroring has no answer for the row.
//
// What the island draws with (island.ts, `ringPlacement`), and what its
// click-through rect is measured from. Where it and `layout` above overlap they
// agree — pinned to the bottom edge an island has no room below it, and its
// row goes above, at the same distance `layout` puts it; against a corner, a
// side button goes to that row rather than to the other side.

/**
 * Where a button is drawn, which is not always the side it was put on.
 *
 * Draw-only: the stored and offered side is still `EdgeSide`, a contract
 * value, and moving the island back puts every button back where it was asked
 * for.
 */
export type EdgePlacement = "left" | "right" | "bottom" | "top";

/** A button and where it is drawn. */
export interface PlacedEdgeButton {
  button: EdgeButton;
  placement: EdgePlacement;
}

/** The room one button needs beside the island: the gap, then the button. */
export const REACH = GAP + DIAMETER;

/** `IslandEdgeButton.id`: what tells two buttons in one row apart. */
function idOf(button: EdgeButton): string {
  return `${button.side}:${button.action}`;
}

/**
 * The placements with no room for a button: less than `REACH` between the
 * island and the edge of `area`, both in the island's own space, y-down.
 *
 * `area` is what a button can be drawn in and reached — the window and the
 * display's work area, together. Under the middle of the top edge nothing is
 * blocked but the top, where nothing is ever placed, so every button stays
 * where it was.
 */
export function blocked(island: Rect, area: Rect): Set<EdgePlacement> {
  const out = new Set<EdgePlacement>();
  if (island.x - area.x < REACH) out.add("left");
  if (area.x + area.w - (island.x + island.w) < REACH) out.add("right");
  if (area.y + area.h - (island.y + island.h) < REACH) out.add("bottom");
  if (island.y - area.y < REACH) out.add("top");
  return out;
}

/**
 * Where each button is drawn: its own side when there is room, else the row
 * under the island, else the row over it. With nowhere to go it stays put
 * rather than vanish; the window clips what does not fit.
 */
export function placed(
  all: readonly EdgeButton[],
  isBlocked: ReadonlySet<EdgePlacement>,
): PlacedEdgeButton[] {
  return all.map((button) => {
    const own: EdgePlacement = button.side;
    if (!isBlocked.has(own)) return { button, placement: own };
    for (const fallback of ["bottom", "top"] as const) {
      if (fallback !== own && !isBlocked.has(fallback)) return { button, placement: fallback };
    }
    return { button, placement: own };
  });
}

/**
 * Centre of button `index` of `count` in `placement`, island-local. The sides
 * and the row underneath are `IslandEdgeLayout.center(side:…)`, in its order of
 * operations; the row over the top mirrors the one underneath.
 */
export function placementCentre(
  placement: EdgePlacement,
  index: number,
  count: number,
  islandW: number,
  islandH: number,
): { x: number; y: number } {
  const step = DIAMETER + SPACING;
  const offset = (index - (count - 1) / 2) * step;
  switch (placement) {
    case "left":
      return { x: -(GAP + DIAMETER / 2), y: islandH / 2 + offset };
    case "right":
      return { x: islandW + GAP + DIAMETER / 2, y: islandH / 2 + offset };
    case "bottom":
      return { x: islandW / 2 + offset, y: islandH + GAP + DIAMETER / 2 };
    case "top":
      return { x: islandW / 2 + offset, y: -(GAP + DIAMETER / 2) };
  }
}

/**
 * Every placed button's centre, island-local, in list order. A button numbers
 * itself within the row it was moved to, so one joining the row underneath
 * sits beside the ones already there rather than on top of one.
 */
export function placedCentres(
  list: readonly PlacedEdgeButton[],
  islandW: number,
  islandH: number,
): { x: number; y: number }[] {
  return list.map((p) => {
    const row = list.filter((q) => q.placement === p.placement);
    const i = row.findIndex((q) => idOf(q.button) === idOf(p.button));
    return placementCentre(p.placement, Math.max(0, i), row.length, islandW, islandH);
  });
}

const smooth = (a: number, b: number, x: number): number => {
  const v = Math.min(1, Math.max(0, (x - a) / (b - a)));
  return v * v * (3 - 2 * v);
};

/**
 * How much of a button shows while the island is on its way open or shut:
 * `p`, 0 folded to 1 open — `IslandEdgeLayout.reveal`.
 *
 * A button rides the edge it hangs from, so it is there once the edge has got
 * to it: past the end of a card still narrower than the row, it waits. By the
 * end every one of them is in, a run longer than the island included.
 */
export function reveal(
  placement: EdgePlacement, centre: { x: number; y: number }, w: number, h: number, p: number,
): number {
  const along = placement === "bottom" || placement === "top"
    ? Math.min(centre.x, w - centre.x)
    : Math.min(centre.y, h - centre.y);
  const covered = Math.max(Math.min(1, Math.max(0, along / DIAMETER)), smooth(0.9, 1, p));
  return covered * smooth(0.08, 0.55, p);
}

/** The island plus its placed buttons, island-local: `chromeBounds` for `placed`. */
export function placedChromeBounds(
  list: readonly PlacedEdgeButton[],
  islandW: number,
  islandH: number,
): Rect {
  let minX = 0;
  let minY = 0;
  let maxX = islandW;
  let maxY = islandH;
  for (const c of placedCentres(list, islandW, islandH)) {
    const x = c.x - DIAMETER / 2;
    const y = c.y - DIAMETER / 2;
    minX = Math.min(minX, x);
    minY = Math.min(minY, y);
    maxX = Math.max(maxX, x + DIAMETER);
    maxY = Math.max(maxY, y + DIAMETER);
  }
  return { x: minX, y: minY, w: maxX - minX, h: maxY - minY };
}

// ── What a button can be besides a pill ──────────────────────────────────────
//
// Kept apart from the header tabs on purpose: the header is for the views the
// island holds, and the ring is for what you want in sight. The two overlap,
// and collapsing them would mean every tab had to earn a place on the border
// too.

export interface EdgeActionDef {
  id: string;
  title: string;
  color: string;
}

export const EDGE_ACTIONS: readonly EdgeActionDef[] = [
  { id: "clipboard", title: "Clipboard", color: "#8AB4F8" },
  { id: "timer", title: "Focus timer", color: "#F5A524" },
  { id: "settings", title: "Settings", color: "#8E939C" },
  { id: "site", title: "Site", color: "#38BDF8" },
  // Were header tabs. Hydration's colour in Settings; the Agenda card's accent.
  { id: "hydration", title: "Hydration", color: "#22D3EE" },
  { id: "agenda", title: "Agenda", color: "#38BDF8" },
  // The chat tab, as a button: the built-in chat, or ChatGPT's own page when
  // that is what the user asked for. White because it stands for no brand,
  // whichever one is answering behind it.
  { id: "chat", title: "Chat", color: "#F5F6F8" },
  // The headset's light. Only offered while his notices are on.
  { id: "jarvis", title: "Jarvis", color: "#2FD8A5" },
];

export function edgeAction(id: string): EdgeActionDef | null {
  return EDGE_ACTIONS.find((a) => a.id === id) ?? null;
}
