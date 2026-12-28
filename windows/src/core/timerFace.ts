// What the timer shows: how a time is written, and how its wheels turn.
//
// The same arithmetic as TimerFace.swift, checked against
// tests/fixtures/timer-face.tsv.

// ── Times ─────────────────────────────────────────────────────────────────────

const two = (v: number): string => (v < 10 ? `0${v}` : `${v}`);

/** `m:ss`, or `h:mm:ss` once there is an hour to show. A second that has begun
 *  counts, so it reads zero only when the time is up. */
export function clock(left: number): string {
  const t = Math.ceil(Math.max(0, left));
  const h = Math.floor(t / 3600), m = Math.floor((t % 3600) / 60), s = t % 60;
  return h > 0 ? `${h}:${two(m)}:${two(s)}` : `${m}:${two(s)}`;
}

/** How long a timer was: `45 s`, `25 min`, `1 h 05`. The units are the same in
 *  every language the app speaks. */
export function length(total: number): string {
  const t = Math.round(total);
  const h = Math.floor(t / 3600), m = Math.floor((t % 3600) / 60), s = t % 60;
  if (h > 0) return m > 0 ? `${h} h ${two(m)}` : `${h} h`;
  if (m > 0) return s > 0 ? `${m} min ${s} s` : `${m} min`;
  return `${s} s`;
}

/** When the figures next change, `left` seconds from the end: in how long.
 *  Figures drawn then, and only then, change on the second and not near it. */
export function nextTick(left: number): number {
  const part = left - Math.floor(left);
  return part > 0.0005 ? part : 1;
}

// ── The wheels ────────────────────────────────────────────────────────────────

/** Hours, minutes, seconds: the highest number on each. */
export const TOPS = [23, 59, 59] as const;
export const ROW = 30;
/** Rows either side of the middle that can be seen at all. */
export const AROUND = 4;

export interface Row {
  /** Degrees, away from the reader above and below the middle. */
  angle: number;
  scale: number;
  opacity: number;
}

/** How a row looks `d` rows from the middle, below it being positive. */
export function row(d: number): Row {
  const far = Math.abs(d);
  return {
    angle: Math.min(80, Math.max(-80, -d * 24)),
    scale: 1 - Math.min(0.24, far * 0.1),
    opacity: Math.min(1, Math.max(0.12, 1 - far * 0.55)),
  };
}

/** The row the wheel stops on when it is let go at `offset`, still moving at
 *  `speed` rows a second. */
export function stop(offset: number, speed: number, top: number): number {
  return Math.min(top, Math.max(0, Math.round(offset + Math.min(12, Math.max(-12, speed * 0.18)))));
}

/** Typing on a wheel: two figures close together are one number, and one that
 *  would be too big starts again from the second. */
export function typed(before: number | null, digit: number, top: number): number {
  if (before === null) return digit;
  const both = (before % 10) * 10 + digit;
  return both > top ? digit : both;
}
/** How close together, in seconds. */
export const TYPING_S = 1.2;
