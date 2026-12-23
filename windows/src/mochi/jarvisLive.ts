// Every Jarvis on screen, moved by the island's own frame loop — what
// minibots.ts is for the pills. He keeps no ticker, so a hidden island draws
// none of him, and a card that is not the one up costs nothing either.

import { JARVIS_COLOR_HEX, type JarvisColor } from "../core/jarvisBoard";
import { Jarvis } from "../core/jarvisStore";
import { JarvisLooks } from "../core/jarvisLooks";
import type { BotStateName } from "../core/layout";
import { JarvisMascot } from "./jarvisMascot";

interface Live {
  mascot: JarvisMascot;
  mood: () => BotStateName;
  shown: () => boolean;
  /** A view's own: it keeps him while another of its pages is up, and he is
   *  not in the document. */
  kept: boolean;
}

const live = new Map<HTMLCanvasElement, Live>();

/**
 * @param size the canvas's side; his body takes 60 % of it.
 * @param mood asked every frame, as what he has on is.
 * @param shown whether anybody can see him: one inside a view is not drawn
 *   while another view is up.
 */
export function createJarvis(
  size: number, mood: () => BotStateName,
  { mini = false, eyeTrim = 1, shown }: { mini?: boolean; eyeTrim?: number; shown?: () => boolean } = {},
): HTMLCanvasElement {
  const mascot = new JarvisMascot({ size, mini, eyeTrim, look: JarvisLooks.worn });
  mascot.el.style.pointerEvents = "none";
  live.set(mascot.el, { mascot, mood, shown: shown ?? (() => true), kept: shown != null });
  return mascot.el;
}

/** A little smaller than the others, so the cups of his headset stay as clear
 *  of the tab's edges as their bodies do — `JarvisTabMascot.headsetRoom`. */
const HEADSET_ROOM = 0.9;

/** Him in a slot of the tab, or on his row of the "+" card: `body` px of him in
 *  a `body` px box, his canvas over its edges — `JarvisTabMascot`. */
export function jarvisSlot(body: number, eyeTrim = 1): HTMLElement {
  const slot = document.createElement("span");
  slot.className = "jv-slot";
  slot.style.width = slot.style.height = `${body}px`;
  slot.append(createJarvis((body / 0.6) * HEADSET_ROOM,
    () => (Jarvis.busy ? "working" : Jarvis.link === "down" ? "sleeping" : "idle"), { mini: true, eyeTrim }));
  return slot;
}

let waiting: readonly JarvisColor[] = [];

function fillDots(el: Element) {
  el.replaceChildren(...waiting.map((c) => {
    const spot = document.createElement("i");
    spot.style.background = JARVIS_COLOR_HEX[c];
    return spot;
  }));
}

/** Under him in the tab: a dot for each colour with something waiting — `JarvisDots`. */
export function jarvisDots(): HTMLElement {
  const el = document.createElement("span");
  el.className = "jv-dots";
  fillDots(el);
  return el;
}

/** Which colours those are, asked at every paint of the tab. A resting copy is told. */
export function showJarvisDots(colors: readonly JarvisColor[]) {
  if (colors.join() === waiting.join()) return;
  waiting = colors;
  for (const el of document.querySelectorAll(".jv-dots")) fillDots(el);
}

/** Forgets every one no longer in the page: tabs and lists are rebuilt wholesale. */
export function pruneJarvis() {
  for (const [el, { kept }] of live) if (!kept && !el.isConnected) live.delete(el);
}

/** One frame of the island's loop. The pointer in window coordinates, or none:
 *  a resting copy on another display looks straight ahead. */
export function tickJarvis(dt: number, pointer: { x: number; y: number } | null = null) {
  for (const { mascot, mood, shown } of live.values()) {
    if (!mascot.el.isConnected || !shown()) continue;
    mascot.setMood(mood());
    const [x, y] = pointer ? mascot.lookAt(pointer.x, pointer.y) : [0, 0];
    mascot.draw(dt, x, y);
  }
}

/** Whether another frame would move any of them. */
export function jarvisMoves(): boolean {
  for (const { mascot, shown } of live.values()) if (mascot.el.isConnected && shown() && mascot.busy) return true;
  return false;
}
