// How one island becomes two, and two become one.
//
// Holding Alt while carrying the island splits it there and then: a half pulls
// out of the hand, a neck stretches between them and snaps, and the half springs
// back to where the island was picked up. Letting go of Alt, or of the copy where
// it cannot land, plays the join.
//
// The same arithmetic as IslandMitosisMotion.swift, checked against
// tests/fixtures/island-mitosis.tsv. Pure: a time from 0 to 1 and two rectangles
// in, one rectangle and the thickness of the neck out.

/** A rectangle by its middle: both ports blend middles and sizes. */
export interface Blob { cx: number; cy: number; w: number; h: number }

export interface MitosisFrame {
  /** The half that is flying. */
  half: Blob;
  /** How thick the neck between the two is. Zero once it has snapped. */
  neck: number;
  /** How much of the way home the half is, 0…1. */
  home: number;
}

/** Seconds. */
export const SPLIT_S = 0.76;
export const INTO_HAND_S = 0.3;
export const HOMEWARD_S = 0.38;
/** When the neck snaps, and both halves feel it. */
export const SNAP_AT_S = 0.3;

/** The share of a split spent stretching. */
const STRETCH = 0.42;

/** Alt went down: out of the hand, and home. */
export function split(t: number, hand: Blob, home: Blob): MitosisFrame {
  const dx = home.cx - hand.cx, dy = home.cy - hand.cy;
  const distance = Math.hypot(dx, dy);
  if (distance <= 0.5) return { half: home, neck: 0, home: 1 };
  // It stretches as far as a neck can hold, then the neck goes and the half
  // springs the rest of the way.
  const reach = Math.min(distance, hand.h * 2.1);
  const along = t < STRETCH
    ? reach * easeInOut(t / STRETCH)
    : reach + (distance - reach) * easeOutBack((t - STRETCH) / (1 - STRETCH), distance - reach);
  const k = Math.min(1, along / distance);
  const thin = Math.pow(Math.max(0, 1 - t / (STRETCH + 0.04)), 0.7);
  return {
    half: {
      cx: hand.cx + (dx / distance) * along, cy: hand.cy + (dy / distance) * along,
      w: mix(hand.w, home.w, k), h: mix(hand.h, home.h, k),
    },
    neck: hand.h * 0.9 * thin,
    home: k,
  };
}

/** Alt came up: the half at home flies back into the hand. */
export function intoHand(t: number, hand: Blob, home: Blob): MitosisFrame {
  const k = t * t * t;
  return { half: mixBlob(home, hand, k), neck: joining(t, hand.h), home: 1 - k };
}

/** Let go where it cannot land, or given up on: what was in the hand flies home. */
export function homeward(t: number, from: Blob, home: Blob): MitosisFrame {
  const k = easeInOut(t);
  return { half: mixBlob(from, home, k), neck: joining(t, home.h), home: k };
}

const joining = (t: number, height: number) => height * 0.9 * Math.max(0, (t - 0.55) / 0.45);

export const easeInOut = (t: number) => (t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2);

/** Goes a little past the end and comes back — by about 10 px however far it
 *  came. A plain overshoot is a share of the way: from the bottom of a tall
 *  display it threw the half clean off the top of it. */
export function easeOutBack(t: number, travel: number): number {
  const c = 1.45 * Math.min(1, Math.sqrt(133 / Math.max(travel, 1)));
  return 1 + (c + 1) * Math.pow(t - 1, 3) + c * Math.pow(t - 1, 2);
}

const mix = (a: number, b: number, k: number) => a + (b - a) * k;
const mixBlob = (a: Blob, b: Blob, k: number): Blob =>
  ({ cx: mix(a.cx, b.cx, k), cy: mix(a.cy, b.cy, k), w: mix(a.w, b.w, k), h: mix(a.h, b.h, k) });
