// What the Notchy slot on the app ring offers — the twin of
// NotchBuddy/Sources/App/Radial/RadialAction.swift, held to it by
// tests/app-ring-parity.ts over tests/fixtures/app-ring/actions.tsv.
//
// The table alone: ids, English titles (the catalogue key, translated where
// drawn), the Mac's SF Symbol names (which the page maps to its own glyphs)
// and the defaults.

import { APP_RING } from "./catalog";

export type RadialAction =
  | "openIsland" | "clipboard" | "timer" | "playPause" | "nextTrack" | "previousTrack"
  | "muteSounds" | "settings" | "agents";

export const RADIAL_ACTIONS: readonly RadialAction[] = [
  "openIsland", "clipboard", "timer", "playPause", "nextTrack", "previousTrack",
  "muteSounds", "settings", "agents",
];

export const RADIAL_ACTION_TITLE: Record<RadialAction, string> = {
  openIsland: "Open Notchy",
  clipboard: "Clipboard",
  timer: "Focus timer",
  playPause: "Play / Pause",
  nextTrack: "Next",
  previousTrack: "Previous",
  muteSounds: "Sounds",
  settings: "Settings",
  agents: "AI Agents",
};

export const RADIAL_ACTION_ICON: Record<RadialAction, string> = {
  openIsland: "capsule.fill",
  clipboard: "doc.on.clipboard",
  timer: "timer",
  playPause: "playpause.fill",
  nextTrack: "forward.fill",
  previousTrack: "backward.fill",
  muteSounds: "speaker.wave.2",
  settings: "gearshape",
  agents: "sparkles",
};

/** What the Notchy slot holds on a first run: the six the old wheel shipped with. */
export const RADIAL_ACTION_DEFAULTS: readonly RadialAction[] =
  ["openIsland", "clipboard", "playPause", "nextTrack", "timer", "settings"];

/**
 * The stored list, cleaned: unknown names dropped (an action removed in a
 * later version must not leave a slot that cannot open), duplicates dropped,
 * at most `notchyActionsMax`, and the defaults when nothing usable is left.
 */
export function sanitizedRadialActions(stored: readonly string[] | null | undefined): RadialAction[] {
  const out: RadialAction[] = [];
  for (const raw of stored ?? []) {
    const action = RADIAL_ACTIONS.find((a) => a === raw);
    if (!action || out.includes(action)) continue;
    out.push(action);
    if (out.length === APP_RING.notchyActionsMax) break;
  }
  return out.length ? out : [...RADIAL_ACTION_DEFAULTS];
}
