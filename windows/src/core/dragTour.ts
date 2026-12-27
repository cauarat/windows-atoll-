// The walkthrough of "take me anywhere", written down: where the pointer goes,
// how long it takes, when it holds and when it lets go.
//
// Pure on purpose, like anchor.ts, and tested the same way: the demo moves the
// real island on whatever displays there are, and a target that fell between
// two zones would teach the wrong thing on that PC alone. The Mac's
// DragTourScript.swift, with y going down and the PC's own zones; what plays
// it is island/dragTour.ts.

import { MAGNET, METRICS, type Point, type Rect } from "./anchor";
import { t } from "./i18n";
import { type Palette, WAVE_S } from "./sendGlow";

/** What it shows, one after the other. */
export const STEPS = [
  /** From the top to the right side, where the bar turns into a tab. */
  "side",
  /** From one side to the other, and back to the top. */
  "sides",
  /** Across to another display. Left out with only one. */
  "display",
  /** Alt in the middle of a carry: it parts in two, and there is one on each
   *  display. Left out with only one, too. */
  "twin",
  /** Escape, with the island in the hand. */
  "escape",
  /** The user's own turn. */
  "yours",
] as const;
export type Step = (typeof STEPS)[number];

/** Where a beat takes the pointer. Worked out as the beat starts, from the
 *  displays and from where the island is by then. */
export type Spot =
  /** The part of the resting island a hand would take: the end of the bar, or
   *  the handle under a tab. */
  | "grip"
  /** Out in the open, on the way to somewhere. */
  | "open" | "low" | "change"
  /** Inside the strip down the right side, and a little deeper in it. */
  | "right" | "rightEnd"
  | "left"
  /** Inside the zone at the top, where Notchy lives. */
  | "topIn"
  /** The far side of the other display. */
  | "far"
  /** Out of the way, for the words to be read. */
  | "rest" | "farRest";

/** What the picture of the key does: Escape, or Alt in `twin`. */
export type Key = "show" | "down" | "up" | "hide";

export interface Beat {
  seconds: number;
  /** Null stays where it is. */
  to: Spot | null;
  /** How far the path bows to one side, in points. */
  arc: number;
  /** Whether the button is held. */
  press: boolean;
  /** The step's second line comes up. */
  says: boolean;
  key: Key | null;
  /** Escape: what is in the hand goes back. */
  cancels: boolean;
  /** Alt is held, which makes two of what is in the hand. */
  option: boolean;
}

function b(seconds: number, to: Spot | null = null, more: Partial<Beat> = {}): Beat {
  return { arc: 0, press: false, says: false, key: null, cancels: false, option: false, ...more, seconds, to };
}

/** The end of each: the hand has let go, and the words wait to be read past. */
const BEATS: Record<Step, readonly Beat[]> = {
  side: [
    b(1.3, "grip", { arc: 10 }), b(0.3), b(0.2, null, { press: true }),
    b(0.9, "open", { arc: -14, press: true }), b(0.8, "right", { press: true }),
    b(1.1, "rightEnd", { press: true }), b(0.05), b(1.0, "rest", { says: true }),
  ],
  sides: [
    b(1.1, "grip"), b(0.25), b(0.2, null, { press: true }),
    b(1.3, "left", { arc: 22, press: true }), b(0.5, null, { press: true }), b(0.05),
    b(0.9, "open"), b(0.7), b(0.8, "grip", { says: true }), b(0.25), b(0.2, null, { press: true }),
    b(1.1, "topIn", { arc: 14, press: true }), b(0.4, null, { press: true }), b(0.05), b(0.9, "rest"),
  ],
  display: [
    b(1.3, "grip"), b(0.25), b(0.2, null, { press: true }),
    b(0.8, "low", { arc: -12, press: true }), b(2.7, "far", { arc: 16, press: true }),
    b(0.6, null, { press: true }), b(0.05), b(1.0, "farRest"),
  ],
  twin: [
    b(1.2, "grip"), b(0.25), b(0.2, null, { press: true }),
    b(0.9, "low", { arc: -12, press: true }), b(0.7, null, { press: true, key: "show" }),
    // It parts here, and the half has gone home before the way on.
    b(1.4, null, { press: true, key: "down", option: true }),
    b(2.7, "far", { arc: 16, press: true, says: true, option: true }),
    b(0.6, null, { press: true, option: true }), b(0.35, null, { option: true }), b(0.35, null, { key: "up" }),
    b(1.0, "farRest", { key: "hide" }),
  ],
  escape: [
    b(1.2, "grip"), b(0.25), b(0.2, null, { press: true }),
    b(1.1, "change", { arc: 14, press: true }), b(0.8, null, { press: true, key: "show" }),
    b(0.18, null, { key: "down", cancels: true }), b(0.5, null, { key: "up" }), b(0.6, null, { key: "hide" }),
    b(0.9, "rest"),
  ],
  yours: [],
};

export const beatsOf = (step: Step): readonly Beat[] => BEATS[step];

/** Where the island has to be before a step begins. */
export const startOf = (step: Step): "top" | "right" => (step === "sides" ? "right" : "top");

/** The position at the top: a PC's island lives at the bottom until it is taken
 *  somewhere else, and the steps begin where there is most to see of it. */
export const TOP = "top-centre";

/** A step that has been shown waits for "Next". False goes on by itself after a
 *  moment, and changes nothing else: DragTourScript.waitsForNext. */
export const WAITS_FOR_NEXT = true;

export function stepsFor(displays: number): Step[] {
  return STEPS.filter((s) => (s !== "display" && s !== "twin") || displays > 1);
}

/** The nominal length of a step, which the bar above the words fills over. */
export const lengthOf = (step: Step): number => BEATS[step].reduce((sum, x) => sum + x.seconds, 0);

/** No faster than a hand: on a wide display the same share of the screen is a
 *  longer way, and it takes longer. */
export const TOP_SPEED = 1700;

export const secondsOf = (beat: Beat, distance: number): number => Math.max(beat.seconds, distance / TOP_SPEED);

// ── The displays ─────────────────────────────────────────────────────────────

/** The words, low on the display it takes place on. */
export const CAPTION = { w: 560, h: 102 } as const;

export interface DeskDisplay {
  frame: Rect;
  work: Rect;
  /** What one of its own logical pixels is on the desk: displays of different
   *  scales share one space, and an offset is as wide as its display draws it. */
  unit: number;
}

/** The desk: every display in one space, in the logical pixels of the one the
 *  walkthrough takes place on. */
export interface Stage {
  home: DeskDisplay;
  /** Where the steps that cross over go. */
  other: DeskDisplay | null;
  /** Every display, the two above included. */
  all: Rect[];
  /** The upper edge of the words, which nothing is shown behind. */
  captionTop: number;
}

const right = (r: Rect) => r.x + r.w;
const bottom = (r: Rect) => r.y + r.h;

/** Above the place to land at the bottom of the display. */
export const captionTop = (home: DeskDisplay): number =>
  bottom(home.work) - METRICS.restH - MAGNET - 14 - CAPTION.h;

/** `others`' nearest to the home display is the one crossed to. */
export function makeStage(home: DeskDisplay, others: readonly DeskDisplay[]): Stage {
  const h = home.frame;
  const gap = (r: Rect) => Math.hypot(
    Math.max(0, r.x - right(h), h.x - right(r)), Math.max(0, r.y - bottom(h), h.y - bottom(r)));
  let other: DeskDisplay | null = null;
  for (const o of others) if (!other || gap(o.frame) < gap(other.frame)) other = o;
  return { home, other, all: [h, ...others.map((o) => o.frame)], captionTop: captionTop(home) };
}

/** Where `spot` is. `island` is the island at rest, on the desk. */
export function pointOf(spot: Spot, island: Rect, isTab: boolean, stage: Stage): Point {
  const f = stage.home.frame, w = stage.home.work;
  // The room above the words, which is what the shares are of.
  const free = stage.captionTop - f.y;
  const at = (fx: number, fy: number): Point => ({ x: f.x + fx * f.w, y: f.y + fy * free });
  switch (spot) {
    case "grip":
      // A tab is carried by its handle: its own buttons change places when
      // they are dragged. A bar is taken near its end.
      if (isTab) return { x: island.x + island.w / 2, y: bottom(island) + 12 };
      return { x: right(island) - Math.min(36, island.w * 0.2), y: island.y + island.h / 2 };
    case "open": return at(0.6, 0.42);
    case "low": return at(0.55, 0.5);
    case "change": return at(0.3, 0.62);
    case "right": return { x: right(w) - 72, y: at(0, 0.6).y };
    case "rightEnd": return { x: right(w) - 58, y: at(0, 0.6).y };
    case "left": return { x: w.x + 62, y: at(0, 0.52).y };
    case "topIn": return { x: f.x + f.w / 2 + 30, y: f.y + 42 };
    case "rest": return at(0.62, 0.72);
    case "far": return farOf(stage);
    case "farRest": {
      const o = stage.other?.frame;
      return o ? { x: o.x + 0.6 * o.w, y: o.y + 0.62 * o.h } : at(0.62, 0.72);
    }
  }
}

/** The side of the other display to dock on: the far one, unless the way there
 *  leaves the desk, as it does over a corner where two displays of different
 *  heights meet. */
function farOf(stage: Stage): Point {
  const o = stage.other;
  const none: Rect = { x: 0, y: 0, w: 0, h: 0 };
  if (!o) return pointOf("open", none, false, stage);
  const start = pointOf("low", none, false, stage);
  const h = stage.home.frame;
  const deep = 64 * o.unit;
  const l = o.work.x + deep, r = right(o.work) - deep;
  const xs = o.frame.x + o.frame.w / 2 < h.x + h.w / 2 ? [l, r] : [r, l];
  const top = Math.max(o.frame.y, h.y), end = Math.min(bottom(o.frame), bottom(h));
  // Clear of the corners, where the strip gives way to them.
  const high = o.work.y + o.work.h * 0.25, low = o.work.y + o.work.h * 0.75;
  const ys = [o.frame.y + o.frame.h / 2];
  if (end > top) ys.push(Math.min(Math.max((top + end) / 2, high), low));
  ys.push(low, high);
  for (const x of xs) {
    for (const y of ys) if (staysOnDesk(start, { x, y }, 16, stage)) return { x, y };
  }
  return { x: xs[0], y: ys[0] };
}

export function staysOnDesk(a: Point, to: Point, arc: number, stage: Stage): boolean {
  for (let i = 0; i <= 60; i++) {
    const p = pathAt(a, to, arc, i / 60);
    const on = stage.all.some((r) => p.x >= r.x - 1 && p.x <= right(r) + 1 && p.y >= r.y - 1 && p.y <= bottom(r) + 1);
    if (!on) return false;
  }
  return true;
}

/** The way there: slow, fast, slow, bowing `arc` points to one side in the middle. */
export function pathAt(a: Point, to: Point, arc: number, at: number): Point {
  const u = Math.min(Math.max(at, 0), 1), q = u * u * (3 - 2 * u);
  const dx = to.x - a.x, dy = to.y - a.y;
  const length = Math.hypot(dx, dy);
  if (length <= 0.5) return { ...to };
  const bow = arc * Math.sin(Math.PI * q);
  return { x: a.x + dx * q - (dy / length) * bow, y: a.y + dy * q + (dx / length) * bow };
}

// ── The words ────────────────────────────────────────────────────────────────

export interface Words {
  title: string;
  text: string;
  /** What the text becomes further into the step. */
  later: string | null;
}

export function wordsOf(step: Step): Words {
  switch (step) {
    case "side": return {
      title: t("Take Notchy to the side"),
      text: t("Hold and drag. The light outline shows where it will dock."),
      later: t("Near the edge it turns into a tab. Let go, and it docks."),
    };
    case "sides": return {
      title: t("Switch sides, or go back to the top"),
      text: t("Hold the handle under the tab and take it to the other side."),
      later: t("To bring it back, just drag it to the top."),
    };
    case "display": return {
      title: t("Move to the other display"),
      text: t("Drag straight from one display to the other. It crosses in one piece."),
      later: null,
    };
    case "twin": return {
      title: t("Duplicate Notchy: one on each display"),
      text: t("With it in your hand, hold the Alt key: it splits in two."),
      later: t("Take the copy to the other display and let go. One stays on each."),
    };
    case "escape": return {
      title: t("Changed your mind? Press Esc"),
      text: t("With Notchy still in your hand, Esc sends it back to where it was."),
      later: null,
    };
    case "yours": return {
      title: t("Now it's up to you"),
      text: t("Pick Notchy up and let go of it on one of the sides."),
      later: t("It can float free too. To dock it, get closer to a side."),
    };
  }
}

export const doneWords = (): Words => ({
  title: t("There, that's it"),
  text: t("It stays where you let go of it. You can see this again anytime."),
  later: null,
});

// ── The light ────────────────────────────────────────────────────────────────

/** The light on the island when it is the user's turn, over and over: the wave
 *  a sent message leaves on it (core/sendGlow.ts), in white. Between two waves
 *  the light around it goes down and never out. */
export const PULSE = {
  /** From one wave to the next. */
  every: 2.4,
  /** Fully lit once the wave is across, and then going out. */
  hold: 0.4,
  fade: 0.8,
  /** The light around the island between two waves, as a share of its most. */
  low: 0.5,
  /** All of it coming on, and going as a hand takes the island. */
  on: 0.3,
  off: 0.3,
} as const;

/** White where it comes from, silver by the time it is at Mochi, who is white
 *  himself and would be lost in it. */
export const WHITE: Palette = { near: [255, 255, 255], far: [160, 167, 184], disc: [255, 255, 255] };

const smooth = (v: number): number => {
  const k = Math.min(1, Math.max(0, v));
  return k * k * (3 - 2 * k);
};

/** Which wave it is `at` seconds in, and how far into it. */
export function pulseWave(at: number): { number: number; at: number } {
  const n = Math.floor(Math.max(0, at) / PULSE.every);
  return { number: n, at: Math.max(0, at) - n * PULSE.every };
}

/** How lit the island's black is, `u` seconds into a wave. */
export const pulseFlood = (u: number): number => 1 - smooth((u - WAVE_S - PULSE.hold) / PULSE.fade);

/** The light around it, 0…1. */
export const pulseHalo = (u: number): number =>
  PULSE.low + (1 - PULSE.low) * smooth(u / WAVE_S) * pulseFlood(u);

/** The whole of it, `at` seconds after it came on and `gone` after it was told to go. */
export const pulseLevel = (at: number, gone: number | null): number =>
  smooth(at / PULSE.on) * (1 - smooth((gone ?? 0) / PULSE.off));

// ── The paper at the end ─────────────────────────────────────────────────────

export const PAPER = { count: 30, w: 7, h: 4, seconds: 2.6 } as const;
export const PAPER_COLOURS = ["#818CF8", "#F0475F", "#FEBC2E", "#4CC38A", "#3B9EFF", "#F5F6F8"] as const;

/** One piece, `at` seconds in: out, then down, turning over as it falls. Its
 *  place comes from its number and the time alone. */
export function paperAt(i: number, at: number): { x: number; y: number; turn: number; flip: number; alpha: number } {
  const frac = (x: number) => x - Math.floor(x);
  const a = -Math.PI / 2 + (frac(0.61803 * i) - 0.5) * 2.7;
  const v = 190 + 300 * frac(0.41421 * i), s = 5 + 9 * frac(0.73205 * i);
  const r = (v * (1 - Math.exp(-2.6 * at))) / 2.6;
  return {
    x: Math.cos(a) * r * 1.5, y: Math.sin(a) * r + 95 * at * at,
    turn: a + at * s * 0.5, flip: Math.cos(at * s), alpha: 1 - smooth((at - 1.7) / 0.8),
  };
}
