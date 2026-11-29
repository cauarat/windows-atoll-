// What the docked tab can hold, and which of its buttons can wear a mascot —
// `AppState.tabCanPin`, `AppState.tabHasMascot`, `IslandEdgeAction.tabMascot`.
// Its own module: state.ts and edgeRing.ts both feed it, and the island, its
// copies and the Settings pane all ask.

import { edgeAction } from "./edgeRing";
import { INTEGRATION_AGENTS, type AgentTask } from "./state";

/** The pill the tab never offers; the agents panel, the Mac's other exclusion, has no pill here. */
const NOT_ON_TAB = new Set(["integration_claude"]);

/**
 * The built-ins that can wear a mascot in place of their symbol: Mochi in the
 * timer's or the site's colour, Mochi as a glass of water for Hydration.
 * Settings, the Agenda and the Clipboard keep their symbols — the owner's call
 * (2026-11-29).
 */
const MASCOT_ACTIONS = new Set(["timer", "site", "hydration"]);

/** What the tab can hold: every pill but Claude Code, every built-in. */
export function tabCanPin(id: string): boolean {
  return !NOT_ON_TAB.has(id) && (edgeAction(id) != null || INTEGRATION_AGENTS.some((p) => p.id === id));
}

/** Whether a pinned button can wear a mascot: every pill, and the built-ins that say so. */
export function tabHasMascot(id: string): boolean {
  return edgeAction(id) != null ? MASCOT_ACTIONS.has(id) : INTEGRATION_AGENTS.some((p) => p.id === id);
}

/** The stand-in a built-in's mascot is drawn from, in its colour — `AppState.tabTask` for a built-in. */
export function builtInTask(id: string): AgentTask | null {
  const a = edgeAction(id);
  if (!a) return null;
  return { id, name: a.title, color: a.color, state: "idle", stepIndex: 0, steps: [], source: "n8n", isIntegration: true };
}
