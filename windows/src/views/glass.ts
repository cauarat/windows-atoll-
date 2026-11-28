// The glass of water: the tumbler the Hydration card fills, and the little one
// the closed island shows while a reminder waits for an answer.
//
// Apart from views/hydration.ts, which builds the cards around it, because the
// island's resting copies on the other displays (src/replica/) draw the closed
// island's cue too, and they load nothing of the cards.

import { h } from "./dom";
import { reducedMotion } from "../core/motion";

// ── The glass ─────────────────────────────────────────────────────────────────

/** Where the water can be: the tumbler's cavity, a little inside its wall. */
const CAVITY = "M12.6 8 L87.4 8 L77.9 104.6 Q77.2 111.6 70 111.6 L30 111.6 Q22.8 111.6 22.1 104.6 Z";
/** How far down the liquid sits when the glass is empty, and how far it rises. */
const LEVEL_EMPTY = 107.6;
const LEVEL_TRAVEL = 93.6;
/** The wave runs this long after a change, then lies down over the rest. */
const STIR_MS = 1500;
const SETTLE_MS = 3300;

let glassSerial = 0;

export interface Glass {
  el: HTMLElement;
  /** `pulse` is the store's log counter: when it moves, a drop falls. */
  set(level: number, pulse?: number): void;
  setColor(color: string): void;
}

/**
 * A tapered tumbler, with the liquid clipped to its cavity.
 *
 * The wave is a CSS animation that is paused whenever the water is not
 * moving: it runs for a second and a half after a change, lies flat over the
 * next two, and stops. A glass nobody is touching costs nothing.
 *
 * `mini` is the 12 px one on the closed island: a thicker wall, no shine and
 * no motion at all.
 */
export function buildGlass(width: number, mini = false): Glass {
  // Every instance needs ids of its own, or the second glass on the page would
  // be clipped by the first one's cavity.
  const id = `hy-glass-${++glassSerial}`;
  const wall = mini ? 8 : 2.4;
  const el = h("div", { class: mini ? "hy-glass hy-mini" : "hy-glass", "aria-hidden": "true" });
  el.style.width = `${width}px`;
  el.innerHTML = `
<svg viewBox="0 0 100 120" width="100%" height="100%">
  <defs>
    <clipPath id="${id}-c"><path d="${CAVITY}"/></clipPath>
    <linearGradient id="${id}-g" x1="0" y1="0" x2="0" y2="1">
      <stop class="hy-liquid-stop" offset="0" stop-opacity=".95"/>
      <stop class="hy-liquid-stop" offset="1" stop-opacity=".6"/>
    </linearGradient>
  </defs>
  <path d="${CAVITY}" fill="#fff" fill-opacity=".05"/>
  <g clip-path="url(#${id}-c)">
    <g class="hy-level hy-move">
      <rect x="-10" y="4" width="120" height="150" fill="url(#${id}-g)"/>
      <rect x="-10" y="4" width="120" height="1.3" fill="#fff" fill-opacity=".3"/>
      <g transform="translate(0 4)">
        <g class="hy-amp hy-move">
          <g class="hy-wave back hy-move"><path class="hy-liquid" fill-opacity=".45" d="M-50 -6.5 q12.5 -3.4 25 0 t25 0 t25 0 t25 0 t25 0 t25 0 t25 0 t25 0 t25 0 V0.5 H-50 Z"/></g>
          <g class="hy-wave hy-move"><path class="hy-liquid" fill-opacity=".96" d="M-50 -4 q12.5 -3.2 25 0 t25 0 t25 0 t25 0 t25 0 t25 0 t25 0 t25 0 t25 0 V0.5 H-50 Z"/></g>
        </g>
      </g>
      <g class="hy-bubbles hy-move" fill="#fff">
        <circle class="hy-move" cx="36" cy="52" r="2.2" fill-opacity=".55"/>
        <circle class="hy-move" cx="54" cy="64" r="1.6" fill-opacity=".5"/>
        <circle class="hy-move" cx="66" cy="48" r="1.3" fill-opacity=".5"/>
      </g>
      <g transform="translate(50 4)">
        <ellipse class="hy-ripple hy-move" cx="0" cy="0" rx="15" ry="2.6" fill="none" stroke="#fff" stroke-opacity=".75" stroke-width="1.2"/>
      </g>
    </g>
  </g>
  <path d="M9 6 L19.6 105.5 Q20.7 115 30.5 115 L69.5 115 Q79.3 115 80.4 105.5 L91 6" fill="none" stroke="#fff" stroke-opacity=".36" stroke-width="${wall}" stroke-linecap="round" stroke-linejoin="round"/>
  <path d="M9 6 L91 6" fill="none" stroke="#fff" stroke-opacity=".16" stroke-width="${wall}" stroke-linecap="round"/>
  ${mini ? "" : `<path d="M19.5 18 L25.8 82" fill="none" stroke="#fff" stroke-opacity=".24" stroke-width="3.2" stroke-linecap="round"/>
  <path d="M83.2 15 L81.6 31" fill="none" stroke="#fff" stroke-opacity=".14" stroke-width="2.4" stroke-linecap="round"/>
  <path class="hy-drop hy-liquid hy-move" d="M50 -7 C54 -1 56.5 2.5 56.5 6 A6.5 6.5 0 0 1 43.5 6 C43.5 2.5 46 -1 50 -7 Z"/>`}
</svg>`;

  let shown: number | null = null;
  let seen = 0;
  let stirring: number | undefined;
  let settling: number | undefined;

  function place(level: number) {
    el.style.setProperty("--hy-y", `${(LEVEL_EMPTY - LEVEL_TRAVEL * level).toFixed(2)}px`);
  }

  /** The water moved: wave, then calm — and a drop, if a glass was logged. */
  function stir(dropped: boolean, wet: boolean) {
    window.clearTimeout(stirring);
    window.clearTimeout(settling);
    // With nothing in the glass there is no surface to make a wave on.
    el.classList.toggle("agitated", wet);
    el.classList.add("settling");
    if (dropped) {
      // Off, a reflow, on again: the only way to run a finished animation twice.
      el.classList.remove("dropping");
      void el.offsetWidth;
      el.classList.add("dropping");
    }
    stirring = window.setTimeout(() => el.classList.remove("agitated"), STIR_MS);
    settling = window.setTimeout(() => el.classList.remove("settling", "dropping"), SETTLE_MS);
  }

  return {
    el,
    set(level: number, pulse = 0) {
      const next = Math.min(1, Math.max(0, Number.isFinite(level) ? level : 0));
      if (shown === null) {
        // The first level is where the glass starts, not a change to animate:
        // without this it would fill from empty the first time its tab opened.
        el.classList.add("still");
        place(next);
        void el.offsetWidth;
        el.classList.remove("still");
        shown = next;
        seen = pulse;
        return;
      }
      if (next === shown && pulse === seen) return;
      const dropped = pulse > seen;
      shown = next;
      seen = pulse;
      place(next);
      // Reduced motion: the level changes at once (the stylesheet drops the
      // transition) and nothing else moves. The number confirms the log.
      if (mini || reducedMotion()) return;
      stir(dropped, next > 0);
    },
    setColor(color: string) {
      el.style.setProperty("--hy-liquid", color);
    },
  };
}

// ── The closed island ─────────────────────────────────────────────────────────

/**
 * What the compact bar shows on its right while a reminder waits for an
 * answer: a 12 px glass at `level`, and a slow ring around it. The ring is the
 * stylesheet's, and only runs while `on` is set.
 */
export function buildCompactCue(): { el: HTMLElement; sync(on: boolean, level: number): void } {
  const glass = buildGlass(12, true);
  const el = h("div", { id: "compact-sip", "aria-hidden": "true" }, glass.el);
  return {
    el,
    sync(on: boolean, level: number) {
      el.classList.toggle("on", on);
      if (on) glass.set(level);
    },
  };
}
