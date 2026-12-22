// The light a sent message leaves on the island: green once it has gone, red
// when it has not.
//
// It comes out of the arrow that was pressed, floods the black, holds, and goes
// out. A card that closes after sending closes still lit, and the light goes out
// on the resting island; a card that stays — Home, or any message that did not
// go — goes dark where it is, and what was typed comes back.
//
// The same arithmetic as SendGlowMotion.swift, checked against
// tests/fixtures/send-glow.tsv. Pure: seconds and sizes in, numbers out.

/** Seconds. Fully lit, before anything else happens. */
export const HOLD_S = 0.9;
/** The light going out. */
export const FADE_S = 0.55;
/** How long after a card starts to close its light starts to go. */
export const AFTER_CLOSING_S = 0.8;
/** Going out at once: somebody started typing again, or sent again. */
export const CUT_S = 0.15;
/** The wave, from the arrow to the far corner. */
export const WAVE_S = 0.4;

/** How much of the black the light covers. */
export const STRENGTH = 0.9;
/** The outer glow, as a share of the light. */
export const HALO = 0.6;
/** The soft edge of the wave, in points. */
export const FEATHER = 120;
/** How far the arrow flies on, the way it points, out of its disc, in points. */
export const FLIGHT = 9;

export type RGB = readonly [number, number, number];
export interface Palette {
  /** At the arrow, and far from it. */
  near: RGB; far: RGB;
  /** The arrow's own disc. */
  disc: RGB;
}
export const GREEN: Palette = { near: [34, 197, 94], far: [21, 128, 61], disc: [22, 163, 74] };
export const RED: Palette = { near: [239, 68, 68], far: [153, 27, 27], disc: [200, 38, 38] };
export const palette = (sent: boolean): Palette => (sent ? GREEN : RED);

export interface Times {
  /** When the answer came back: sent, or not. */
  at: number;
  /** When it starts to go out. Null while nobody knows yet: the card is still
   *  up, and closing it is what decides. */
  fadeFrom: number | null;
  /** When it was put out early. */
  cutAt: number | null;
}

/** Where the pressed arrow was, from the island's bottom right corner. */
export interface Arrow { w: number; h: number }

/** What the island's black is lit with: all a resting copy has to know. */
export interface Glow {
  sent: boolean;
  times: Times;
  arrow: Arrow;
}

/** When there is nothing left to draw, or null while that is not known. */
export function goneAt(times: Times): number | null {
  const ends: number[] = [];
  if (times.fadeFrom !== null) ends.push(times.fadeFrom + FADE_S);
  if (times.cutAt !== null) ends.push(times.cutAt + CUT_S);
  return ends.length ? Math.min(...ends) : null;
}

/** How lit it is, 0…1. */
export function light(now: number, times: Times): number {
  if (now < times.at) return 0;
  let lit = 1;
  if (times.fadeFrom !== null) lit *= 1 - smooth((now - times.fadeFrom) / FADE_S);
  if (times.cutAt !== null) lit *= 1 - smooth((now - times.cutAt) / CUT_S);
  return lit;
}

/** How far the wave has gone, 0…1, `t` seconds after the answer. The same speed
 *  all the way: a wave that eases out looks as if it had stopped half way
 *  across the card. */
export const grow = (t: number): number => clamp(t / WAVE_S);
/** The wave's edge on a card this big: past the far corner at the end, with
 *  FEATHER of soft edge inside it. */
export const reach = (t: number, width: number, height: number): number =>
  grow(t) * (Math.hypot(width, height) + FEATHER);
/** How far from the arrow the near colour has turned into the far one. */
export const span = (width: number): number => Math.max(60, width * 0.75);

/** The disc's turn from white to its colour. */
export const disc = (t: number): number => smooth(t / 0.18);
/** The small swell as it turns. */
export const swell = (t: number): number => 1 + 0.22 * Math.sin(Math.PI * clamp(t / 0.32));
/** How much of the tick, or of the cross, is drawn. */
export const stroke = (t: number): number => out((t - 0.08) / 0.25);

/** What Mochi waits before moving, and how long he moves for. */
export const HOP_DELAY_S = 0.06;
export const HOP_S = 0.77;

export interface Hop {
  /** Down is positive, in units of half his height. */
  y: number;
  sx: number; sy: number;
  /** Radians. */
  tilt: number;
}

/** The hop itself, `u` seconds into it: he crouches, goes up, comes down and
 *  gives a little under his weight. His feet stay where they were. */
export function hop(u: number): Hop {
  const crouch = Math.sin(Math.PI * clamp(u / 0.16));
  const air = clamp((u - 0.13) / 0.42);
  const land = Math.sin(Math.PI * clamp((u - 0.55) / 0.22));
  const stretch = 0.07 * Math.sin(Math.PI * air);
  const up = 0.74 * 4 * air * (1 - air);
  const sy = 1 - 0.15 * crouch + stretch - 0.12 * land;
  const sx = 1 + 0.12 * crouch - 0.8 * stretch + 0.1 * land;
  return { y: 0.91 * (1 - sy) - up, sx, sy, tilt: (-7 * Math.PI) / 180 * Math.sin(2 * Math.PI * air) };
}

export function mix(a: RGB, b: RGB, t: number): RGB {
  const k = clamp(t);
  return [a[0] + (b[0] - a[0]) * k, a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k];
}

function clamp(v: number): number { return Math.min(1, Math.max(0, v)); }
function smooth(v: number): number { const t = clamp(v); return t * t * (3 - 2 * t); }
function out(v: number): number { return 1 - Math.pow(1 - clamp(v), 3); }
