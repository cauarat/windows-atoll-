// What the island's window is at any moment — and nothing about what is drawn
// inside it.
//
// There are three sizes. The panel is the window the open island is drawn in:
// large, transparent, click-through everywhere the island is not. The wake
// strip is the six invisible pixels left behind when the island has retracted
// into the screen edge. The bar is the resting island itself, window and all.
//
// The bar is how an island that never folds away still costs nothing. The
// window shrinks to exactly the compact bar, so Rust parks the 60 Hz cursor
// poll on the same condvar a folded island parks it on; what is left on screen
// is Mochi in its corner rather than six invisible pixels. Hovering it is then
// the DOM's job, because the poll is asleep — `wakeFromDom` in island/island.ts.
//
// Free placement got here first, by another road: dropped out in the open there
// is no edge to retract into, so a floating island has always rested as the bar
// where it was put. `alwaysVisible` makes that the rule everywhere rather than
// the exception out in the middle of the screen.
//
// Mirrored by `island::fold_of` in src-tauri/src/island.rs, which sizes the
// window. The two have to agree: this decides where the page draws the island
// inside the window, that decides how big the window is.

import type { Edge } from "./anchor";
import type { IslandMode } from "./layout";

export type Fold = "panel" | "strip" | "bar";

/**
 * Which of the three the window should be.
 *
 * `hug` and `free` describe the placement — the screen edge the island is
 * pressed against, if any, and whether it was dropped rather than named.
 */
export function foldFor(
  mode: IslandMode,
  alwaysVisible: boolean,
  hug: Edge | null,
  free: boolean,
): Fold {
  // Open, or on its way: the island needs the whole panel to unfold into.
  if (mode === "expanded") return "panel";
  if (mode === "hidden") {
    // Off screen entirely, and the master switch beats the preference. With
    // `alwaysVisible` on, `hidden` is the master switch and nothing else — the
    // machine has no other road there — and the switch has to leave the
    // smallest window behind all the same. Rust hides the window outright, but
    // a 288x32 that still takes the mouse would be a switched-off Coucou in the
    // way of the desktop on any compositor that quietly ignores `hide()`, and
    // `wakeFromDom`'s first guard is written for exactly that compositor.
    if (alwaysVisible) return "strip";
    // Otherwise the ordinary fold. Against an edge the island retracts into it
    // and leaves the wake strip; out in the open there is no edge to retract
    // into, so the bar stays where it was dropped — small enough to park the
    // poll, visible enough to find again and pick up.
    return free && hug == null ? "bar" : "strip";
  }
  // Compact. Never folds away, so the window is the bar it rests as, in
  // whichever of the six spots it sits in. Otherwise the bar is drawn inside
  // the panel while the fold is still coming: shrinking here would park the
  // poll a minute before the island actually goes.
  return alwaysVisible ? "bar" : "panel";
}

/**
 * The mode the island *draws* as, which is not always the mode it is in.
 *
 * Hiding means retracting into the screen edge, and out in the open there is no
 * edge to retract into: a free island would fold to nothing in the middle of
 * the screen and leave nobody anything to hover, or to pick up again. So it
 * rests as the compact bar instead, where it was put — in a window `foldFor`
 * has already sized to exactly that bar.
 *
 * A docked island has a side to retract into, which is not a top or a bottom:
 * it folds sideways into the strip along it (`islandSize`, form "tab"), so it
 * is hidden like one against an edge.
 *
 * `alwaysVisible` needs nothing here: it keeps the machine at `compact`, so
 * what is drawn is the compact bar by the ordinary route.
 */
export function drawModeFor(mode: IslandMode, hug: Edge | null, docked = false): IslandMode {
  return mode === "hidden" && hug == null && !docked ? "compact" : mode;
}

/**
 * How far a docked tab's handle reaches under it — `HANDLE_REACH` in
 * core/grab.ts, which the arc's ink stays inside; it never leaves the tab's
 * width, so nothing is kept past its inner side. island.rs sizes the window a
 * docked island rests in by the same two (`DOCK_REST_W`/`_H`).
 */
export const HANDLE_SLOP = 0;
export const HANDLE_BAND = 24;

/** The window a docked island rests in, for a tab this size: the tab and its handle. */
export function dockRestSize(tab: { w: number; h: number }): { w: number; h: number } {
  return { w: tab.w + HANDLE_SLOP, h: tab.h + HANDLE_BAND };
}

/**
 * Whether a collapsed island is deaf to the mouse — the page's half of
 * `PollGate::asleep` in island.rs, less the `collapsed` the caller already knows.
 *
 * Standby is "once folded away, only a message brings Mochi back", so it needs
 * a fold to hold. An always-visible island never folds away — the state machine
 * never lets it reach `hidden` — so there is nothing there for standby to do,
 * and it does nothing. The settings window puts one out when the other goes on;
 * this is the same answer for a settings.json hand-edited to say both.
 *
 * One function because three places used to answer it and they did not agree:
 * Rust handed the resting bar the whole window, the hover refused it, and a
 * click opened it anyway.
 */
export function asleepFor(standby: boolean, alwaysVisible: boolean): boolean {
  return standby && !alwaysVisible;
}

/**
 * Whether a window that is already collapsed has to be asked for again.
 *
 * The page asks Rust for the bar or the strip once, as the island settles, and
 * from then on draws against whichever it got — `windowIsBar` in island.ts. A
 * preference can change which of the two it should be with the island not
 * moving at all: turn "Never" on while Mochi has folded into the edge, and Rust
 * makes the window the bar on the spot while the page, collapsed already and so
 * with nothing to collapse, goes on drawing at the panel's offsets — outside
 * the window. An empty corner, until something happens to hover it.
 *
 * Never for the panel: a collapsed window that should be the panel is growing,
 * and that is the un-collapse's to do.
 */
export function refoldNeeded(collapsed: boolean, windowIsBar: boolean, fold: Fold): boolean {
  return collapsed && fold !== "panel" && windowIsBar !== (fold === "bar");
}
