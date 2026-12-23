/**
 * The docked tab's column, drawn — IslandTabContent, and the disc its pinned
 * slots and the ring's buttons are both made of, IslandEdgeDisc. One 34 px
 * slot per entry down the tab's midline (core/tab.ts): a character, a disc,
 * the "+", or nothing where the clock or the glass sits.
 *
 * Shared by the island and its resting copies on the other displays, so both
 * draw the same column from the same list. Draws only: what a click on a slot
 * does is the island's (`tabClick`).
 */

import { DISC, EYE_TRIM, PLUS_GLYPH, slotCenter, slotKey, type Slot } from "../core/tab";
import { edgeAction } from "../core/edgeRing";
import { INTEGRATION_AGENTS, type AgentTask } from "../core/state";
import { tabHasMascot } from "../core/tabPins";
import { jarvisDots, jarvisSlot } from "../mochi/jarvisLive";
import { createMiniBot } from "../mochi/minibots";
import { h, svg } from "../views/dom";
import { ICONS } from "../views/icons";
import { PILL_LOGOS, siteGlyph } from "../views/logos";
import { t } from "../core/i18n";

/**
 * The symbol each pill and built-in wears on a disc — the SF Symbol the Mac
 * draws there (`PillDefinition.icon`, `IslandEdgeAction.icon`). Mattermost
 * and Ato draw their own marks out of `PILL_LOGOS`.
 */
export const RING_MARKS: Record<string, string> = {
  integration_claude: ICONS.code,
  integration_music: ICONS.musicNote,
  integration_notifications: ICONS.bell,
  clipboard: ICONS.clipboard,
  timer: ICONS.timer,
  settings: ICONS.gear,
  hydration: ICONS.drop,
  agenda: ICONS.calendar,
  // The header tab's own mark, so the button and the tab read as one door.
  chat: ICONS.chatSparkle,
};

/** The name a disc goes by: the pill's, or the built-in's title — `IslandEdgeDisc.title`. */
export function discTitle(action: string, tasks: readonly AgentTask[]): string {
  const task = tasks.find((x) => x.id === action) ?? INTEGRATION_AGENTS.find((x) => x.id === action);
  return t(task?.name ?? edgeAction(action)?.title ?? action);
}

/** How wide a worn character's body is: the circle a symbol sits on — `IslandEdgeDisc.characterBody`. */
export const CHARACTER_BODY = 22;

/**
 * A pill's colour and its mark on the island's own black — IslandEdgeDisc,
 * the look `.ring-btn` has, in a `div` that takes no click of its own.
 * `character` is a mascot to wear in place of the mark — the pill's own
 * Mochi in its colour, the timer's or the site's — when Settings says so for
 * this button; with `water`, a level that makes him a glass of water, the
 * water button's. The ring never passes one.
 */
export function buildDisc(
  action: string, tasks: readonly AgentTask[], character: AgentTask | null = null,
  water: (() => number | null) | null = null,
): HTMLElement {
  const task = tasks.find((x) => x.id === action) ?? INTEGRATION_AGENTS.find((x) => x.id === action);
  const built = edgeAction(action);
  const tint = task?.color ?? built?.color ?? "#8E939C";
  // A drawn mark keeps its own colours and gets the Mac's 16 px; a symbol is
  // tinted by the disc and sits a hair smaller, the way it does there. The
  // site draws its own mark, sized against the whole disc, in the disc's tint.
  // A worn character is the mini grid's Mochi, clipped to the disc.
  const logo = PILL_LOGOS[action];
  const site = action === "site" && !task;
  const mark = character
    ? createMiniBot(character, CHARACTER_BODY, { eyeTrim: EYE_TRIM, ...(water ? { water } : {}) })
    : site
      ? siteGlyph(DISC)
      : logo
        ? logo(16)
        : svg(RING_MARKS[action] ?? ICONS.ellipsis, 15);
  if (site) mark.style.flex = "none";
  const el = h("div", { class: character ? "tab-disc wears" : "tab-disc", title: discTitle(action, tasks) }, mark);
  el.style.setProperty("--tint", tint);
  el.style.width = `${DISC}px`;
  el.style.height = `${DISC}px`;
  return el;
}

/** The "+": a thin grey plus with no disc, in a 34 px slot — `IslandTabLayout.plusGlyph`. */
export function buildPlus(): HTMLElement {
  const el = h("div", { class: "tab-plus" });
  const icon = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  icon.setAttribute("viewBox", "0 0 16 16");
  icon.setAttribute("width", String(PLUS_GLYPH + 6));
  icon.setAttribute("height", String(PLUS_GLYPH + 6));
  icon.setAttribute("aria-hidden", "true");
  const path = document.createElementNS("http://www.w3.org/2000/svg", "path");
  path.setAttribute("d", "M8 3 V13 M3 8 H13");
  path.setAttribute("fill", "none");
  path.setAttribute("stroke", "currentColor");
  path.setAttribute("stroke-width", "1.2");
  path.setAttribute("stroke-linecap", "round");
  icon.append(path);
  el.append(icon);
  return el;
}

/**
 * The column's elements, one per slot, each at its slot's place inside a
 * container at the tab's origin. `wearer` is a character chosen for the tab
 * (null for the focused task's, which the island's own Mochi draws); a slot
 * drawing a character asks `taskFor` for it, and so does a pinned button in
 * `mascots` — the ids wearing their mascot (`tabHasMascot` says who can),
 * the water's with today's level from `water`.
 */
export function buildSlots(
  slots: readonly Slot[], wearer: string | null,
  taskFor: (id: string) => AgentTask | null, tasks: readonly AgentTask[],
  mascots: ReadonlySet<string> = new Set(), water: () => number = () => 0,
): HTMLElement[] {
  return slots.map((slot, i) => {
    const c = slotCenter(i);
    const el = h("div", { class: "tab-slot" });
    el.dataset.kind = slot.kind;
    // The slot's identity, for the column to be rearranged without being
    // rebuilt when a dragged button is let go (`IslandTabContent` keys by it).
    el.dataset.key = slotKey(slot);
    el.style.left = `${c.x - DISC / 2}px`;
    el.style.top = `${c.y - DISC / 2}px`;
    switch (slot.kind) {
      case "mochi": {
        const task = wearer ? taskFor(wearer) : null;
        if (task) el.append(createMiniBot(task, DISC, { eyeTrim: EYE_TRIM }));
        break;
      }
      case "cue":
        // The clock or the glass: the island's own elements, placed here.
        break;
      case "character": {
        const task = taskFor(slot.id);
        if (task) el.append(createMiniBot(task, DISC, { eyeTrim: EYE_TRIM }));
        break;
      }
      case "pinned": {
        // Jarvis is somebody, and stands in line with the other characters,
        // with no disc round him.
        if (slot.id === "jarvis") {
          el.append(jarvisSlot(DISC, EYE_TRIM), jarvisDots());
          break;
        }
        const wears = mascots.has(slot.id) && tabHasMascot(slot.id);
        el.append(buildDisc(slot.id, tasks, wears ? taskFor(slot.id) : null,
          wears && slot.id === "hydration" ? water : null));
        break;
      }
      case "add":
        el.append(buildPlus());
        break;
    }
    return el;
  });
}
