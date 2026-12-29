// The light around the island that is the time left.
//
// It is as long as what is left of the timer: the whole outline at the start, a
// point under the middle at the end. It never steps. How long it is comes from
// the clock itself, at whatever moment it is asked, and every change to the
// timer — a start, a pause, a minute more, the last ten seconds, the alarm — is
// met from where the light was and as fast as it was moving, so the eye has
// nothing to catch on.
//
// The same arithmetic as TimerLightMotion.swift, checked against
// tests/fixtures/timer-light.tsv. Pure: times and sizes in, numbers out.

// ── Times, in seconds ─────────────────────────────────────────────────────────

/** How quickly the length catches up after a change: the time constant of a
 *  critically damped spring, so it arrives without passing by. */
export const GLIDE_S = 0.16;
/** One colour turning into another. */
export const TINTING_S = 0.3;
/** One kind of light giving way to another. */
export const CROSSING_S = 0.35;
/** After this, a change has finished showing. */
export const SETTLING_S = 1.1;
/** The seconds that are counted one by one, with a light of their own. */
export const LAST_S = 10;
/** The green light of an alarm that was answered… */
export const THANKS_S = 1.3;
/** …which goes out over the end of it. */
export const THANKS_FADE_S = 0.5;
/** How long an alarm nobody answers goes on breathing before it keeps still.
 *  It stays lit until somebody does. */
export const BREATHING_S = 600;

// ── Colours ───────────────────────────────────────────────────────────────────

export type RGB = readonly [number, number, number];

export const GOLD: RGB = [255, 190, 61];
export const GOLD_CORE: RGB = [255, 244, 210];
export const GREY: RGB = [125, 130, 140];
/** From the outer glow to the line itself. */
export const AMBER: readonly RGB[] = [[191, 64, 13], [255, 140, 13], [255, 217, 77], [255, 247, 232]];
export const GREEN: readonly RGB[] = [[26, 128, 77], [51, 209, 122], [102, 235, 153], [242, 255, 247]];
/** The Christmas sounds light every colour, and it travels. */
export const PARTY: readonly RGB[] = [
  [255, 59, 107], [180, 77, 255], [77, 125, 255], [33, 212, 232], [62, 230, 138], [255, 210, 74], [255, 138, 60],
];
/** How far one turn of the colours is, in points, and how long it takes. */
export const PARTY_SPAN = 560;
export const PARTY_TURN_S = 3;
export const lighter = (c: RGB, k: number): RGB => mix(c, [255, 255, 255], k);
/** How white the line itself is: all of it when the light is full. Dimmed as it
 *  is, white would turn grey, so it takes the colour of its glow. */
export const white = (lit: number): number => smooth((lit - 0.35) / 0.6);

// ── Strokes ───────────────────────────────────────────────────────────────────

export interface Stroke { width: number; blur: number; opacity: number }
const stroke = (width: number, blur: number, opacity: number): Stroke => ({ width, blur, opacity });

/** The light when it says something, outermost first: the last is the line. */
export const SOLID: readonly Stroke[] = [
  stroke(40, 21.5, 0.85), stroke(27, 29.6, 0.9), stroke(17.5, 12.1, 1), stroke(12, 4, 1), stroke(5.6, 0.47, 1),
];
/** The light when it counts: where it has been, then the glow, then the line. */
export const TRACK: Stroke = stroke(4, 0.47, 0.25);
export const GAUGE: readonly Stroke[] = [stroke(40, 21.5, 0.85), stroke(16, 6.7, 1), stroke(5.6, 0.47, 1)];
/** The furthest any of it reaches from the outline. */
export const BLEED = 90;

// ── What it is saying ─────────────────────────────────────────────────────────

export type Aim =
  | { is: "off" }
  | { is: "counting"; ends: number; total: number; tint: RGB }
  | { is: "paused"; left: number; total: number }
  /** The time is up, and it can be heard. */
  | { is: "ringing"; christmas: boolean }
  /** The time is up and nobody has answered: silent, still lit. */
  | { is: "waiting"; christmas: boolean }
  /** Somebody is choosing a sound. */
  | { is: "hearing"; christmas: boolean }
  /** It was answered. */
  | { is: "thanking" };

export function sameAim(a: Aim, b: Aim): boolean {
  if (a.is === "counting" && b.is === "counting") {
    return a.ends === b.ends && a.total === b.total && a.tint.every((v, i) => v === b.tint[i]);
  }
  if (a.is === "paused" && b.is === "paused") return a.left === b.left && a.total === b.total;
  if ("christmas" in a && "christmas" in b) return a.is === b.is && a.christmas === b.christmas;
  return a.is === b.is;
}

/** What is drawn at one moment. */
export interface Look {
  /** How much of the outline is lit, 0…1, and how fast that is changing. */
  share: number;
  speed: number;
  glow: RGB;
  core: RGB;
  /** How lit each kind of light is, 0…1. */
  gauge: number;
  amber: number;
  green: number;
  party: number;
}

export const DARK: Look = { share: 0, speed: 0, glow: GOLD, core: GOLD_CORE, gauge: 0, amber: 0, green: 0, party: 0 };

export const isDark = (l: Look): boolean =>
  l.gauge < 0.002 && l.amber < 0.002 && l.green < 0.002 && l.party < 0.002;

export interface State {
  /** Where it was when it was last told something. */
  from: Look;
  at: number;
  aim: Aim;
}

export const OFF: State = { from: DARK, at: 0, aim: { is: "off" } };

/** What it is drawn with besides the clock: how loud the alarm is at this
 *  moment, 0…1, or null when it makes no sound; and whether less motion is
 *  asked for. */
export interface Given { loud?: number | null; still?: boolean }

/** Told something new: whatever is on screen is where it starts from. */
export function turn(s: State, aim: Aim, now: number, given: Given = {}): State {
  let from = look(s, now, given);
  // Nothing was lit, so nothing has to be left: it fills from the middle.
  if (from.gauge < 0.02) from = { ...from, share: 0, speed: 0 };
  return { from, at: now, aim };
}

/** What to draw now. */
export function look(s: State, now: number, given: Given = {}): Look {
  // The last ten seconds start by themselves, half way through whatever was
  // asked for: they are one more change, met like the others.
  if (s.aim.is === "counting" && s.aim.total > LAST_S) {
    const ten = s.aim.ends - LAST_S;
    if (now < ten) return blend(s, now, false, given);
    if (s.at < ten) return blend({ from: blend(s, ten, false, given), at: ten, aim: s.aim }, now, true, given);
    return blend(s, now, true, given);
  }
  if (s.aim.is === "paused") return blend(s, now, s.aim.total > LAST_S && s.aim.left <= LAST_S, given);
  return blend(s, now, false, given);
}

function blend(s: State, now: number, ending: boolean, given: Given): Look {
  const t = Math.max(0, now - s.at);
  const to = goal(s, now, ending, given);

  // The length: what is off the mark dies away, taking its speed with it.
  if (!given.still) {
    const start = goal(s, s.at, ending, given);
    const off = s.from.share - start.share;
    const push = s.from.speed - start.speed + off / GLIDE_S;
    const decay = Math.exp(-t / GLIDE_S);
    to.speed += (push - (off + push * t) / GLIDE_S) * decay;
    to.share = clamp(to.share + (off + push * t) * decay);
  }

  const tint = s.from.gauge < 0.02 ? 1 : smooth(t / TINTING_S);
  to.glow = mix(s.from.glow, to.glow, tint);
  to.core = mix(s.from.core, to.core, tint);
  const cross = smooth(t / CROSSING_S);
  to.gauge = s.from.gauge + (to.gauge - s.from.gauge) * cross;
  to.amber = s.from.amber + (to.amber - s.from.amber) * cross;
  to.green = s.from.green + (to.green - s.from.green) * cross;
  to.party = s.from.party + (to.party - s.from.party) * cross;
  return to;
}

/** Where it is going, as if it were already there. */
function goal(s: State, now: number, ending: boolean, { loud = null, still = false }: Given): Look {
  const g: Look = { ...DARK, share: s.from.share, glow: s.from.glow, core: s.from.core };
  const t = Math.max(0, now - s.at);
  const { aim } = s;
  switch (aim.is) {
    case "off":
      break;
    case "counting": {
      const left = Math.max(0, aim.ends - now);
      const whole = ending ? LAST_S : Math.max(aim.total, 0.001);
      const gilded = ending || aim.total <= LAST_S;
      g.share = clamp(left / whole);
      g.speed = left > 0 ? -1 / whole : 0;
      g.glow = gilded ? GOLD : aim.tint;
      g.core = gilded ? GOLD_CORE : aim.tint;
      g.gauge = 1;
      break;
    }
    case "paused":
      g.share = clamp(aim.left / (ending ? LAST_S : Math.max(aim.total, 0.001)));
      g.glow = GREY;
      g.core = GREY;
      g.gauge = 0.6;
      break;
    case "ringing":
    case "waiting": {
      let lit = 0.9;
      if (!still) {
        lit = aim.is === "ringing" && loud !== null
          ? 0.45 + 0.55 * Math.min(1, loud * 1.7)
          : 0.55 + 0.2 * Math.sin(t / 0.9) * clamp((BREATHING_S - t) / 10);
      }
      g.share = 0;
      if (aim.christmas) g.party = lit;
      else g.amber = lit;
      break;
    }
    case "hearing": {
      const lit = still ? 0.6 : 0.2 + 0.75 * Math.min(1, (loud ?? 0) * 1.7);
      if (aim.christmas) g.party = lit;
      else g.amber = lit;
      break;
    }
    case "thanking":
      g.green = clamp((THANKS_S - t) / THANKS_FADE_S);
      break;
  }
  return g;
}

// ── How often to draw it ──────────────────────────────────────────────────────

/** Every frame; every so many seconds, often enough that no step can be seen;
 *  or not at all, because it is not moving or not there. */
export type Pace = "live" | "still" | number;

/** How often it has to be drawn from now on, and when to ask again. */
export function pace(s: State, now: number, still = false): { pace: Pace; until: number | null } {
  const settled = s.at + SETTLING_S;
  const settling = now < settled;
  switch (s.aim.is) {
    case "off":
    case "paused":
      return settling ? { pace: "live", until: settled } : { pace: "still", until: null };
    case "counting": {
      const ten = s.aim.total > LAST_S ? s.aim.ends - LAST_S : -Infinity;
      if (now >= ten) return { pace: "live", until: null };
      return settling ? { pace: "live", until: Math.min(settled, ten) } : { pace: stepOf(s.aim.total), until: ten };
    }
    case "ringing":
    case "hearing":
      if (!still) return { pace: "live", until: null };
      return settling ? { pace: "live", until: settled } : { pace: "still", until: null };
    case "waiting": {
      if (settling) return { pace: "live", until: settled };
      const ends = s.at + BREATHING_S;
      return still || now >= ends ? { pace: "still", until: null } : { pace: 1 / 15, until: ends };
    }
    case "thanking": {
      const ends = s.at + THANKS_S;
      return now < ends ? { pace: "live", until: ends } : { pace: "still", until: null };
    }
  }
}

/** A quarter of a point at each end of the light, on an open card. */
export function stepOf(total: number): Pace {
  const interval = (0.5 * total) / 1000;
  return interval < 1 / 40 ? "live" : Math.min(0.5, interval);
}

// ── The outline ───────────────────────────────────────────────────────────────

export interface Point { x: number; y: number }

export interface Island {
  width: number;
  height: number;
  /** The two corners away from the edge. */
  corner: number;
  edge: "top" | "bottom" | "left" | "right" | "none";
  /** 1 for a tab resting against a side, whose own shoulders are inside it. */
  shoulder?: number;
  /** 1 once it is in the hand, off its edge. */
  lift?: number;
}

/** How far the light runs along the edge, either side of the middle. The same
 *  whether the island is open or closed, so its ends do not move when it opens. */
export const REACH = 335;
/** The same along a side, past the island's own end. */
export const SIDE_REACH = 40;
/** The curve from the edge down onto the island, and how round a corner is. */
export const FLARE = 14;
export const SHOULDER_FLARE = 17;
const BEND = 0.44;
const BENDS = 12;

/** The line the light follows, from one end to the other, as points close
 *  enough together to be a curve. */
export function outline(i: Island): Point[] {
  const lift = i.lift ?? 0;
  if (i.edge === "none" || lift >= 0.5) return loop(i);
  const side = i.edge === "left" || i.edge === "right";
  const along = side ? i.height : i.width;
  const deep = side ? i.width : i.height;
  const letGo = 1 - 2 * Math.max(0, lift);
  const shoulder = side ? clamp(i.shoulder ?? 0) : 0;
  const half = Math.max(1, along / 2 - SHOULDER_FLARE * shoulder);
  const f = Math.min(FLARE + (SHOULDER_FLARE - FLARE) * shoulder, deep / 2) * letGo;
  const r = Math.max(0, Math.min(i.corner, deep - f, half));
  const far = side ? along / 2 + SIDE_REACH : Math.max(REACH, along / 2 + FLARE + 1);
  const tail = Math.max(0, far - half - f) * letGo;

  // One half, from the end on the edge to the middle of the far side: `x`
  // along the edge, `y` away from it.
  const line: Point[] = [{ x: -(half + f + tail), y: 0 }];
  curve(line, [-(half + f), 0], [-(half + f * BEND), 0], [-half, f * BEND], [-half, f]);
  curve(line, [-half, deep - r], [-half, deep - r * BEND], [-half + r * BEND, deep], [-half + r, deep]);
  const whole = [...line, ...line.slice().reverse().map((p) => ({ x: -p.x, y: p.y }))];
  return whole.map((p) => {
    switch (i.edge) {
      case "bottom": return { x: i.width / 2 + p.x, y: i.height - p.y };
      case "left": return { x: p.y, y: i.height / 2 + p.x };
      case "right": return { x: i.width - p.y, y: i.height / 2 + p.x };
      default: return { x: i.width / 2 + p.x, y: p.y };
    }
  });
}

export interface Box { x: number; y: number; width: number; height: number }

/** Where the island's body meets the two ears beside it. Each is drawn on its
 *  own, and for the frames of a spring that put the join between two pixels, a
 *  hair of light would show through: it is covered there. Not to the ear's tip,
 *  which is thinner than the cover. */
export function seams(i: Island): Box[] {
  const side = i.edge === "left" || i.edge === "right";
  const lift = i.lift ?? 0;
  if (i.edge === "none" || lift >= 0.5 || (side && (i.shoulder ?? 0) >= 0.001)) return [];
  const deep = 0.6 * Math.min(FLARE, (side ? i.width : i.height) / 2) * (1 - 2 * Math.max(0, lift));
  return [0, side ? i.height : i.width].map((at) => {
    switch (i.edge) {
      case "bottom": return { x: at - 1, y: i.height - deep, width: 2, height: deep };
      case "left": return { x: 0, y: at - 1, width: deep, height: 2 };
      case "right": return { x: i.width - deep, y: at - 1, width: deep, height: 2 };
      default: return { x: at - 1, y: 0, width: 2, height: deep };
    }
  });
}

/** All the way round, starting and ending in the middle of the top. */
function loop(i: Island): Point[] {
  const w = i.width, h = i.height;
  const r = Math.max(0, Math.min(i.corner, w / 2, h / 2)), b = r * BEND;
  const line: Point[] = [{ x: w / 2, y: 0 }];
  curve(line, [r, 0], [b, 0], [0, b], [0, r]);
  curve(line, [0, h - r], [0, h - b], [b, h], [r, h]);
  return [...line, ...line.slice().reverse().map((p) => ({ x: w - p.x, y: p.y }))];
}

type Pair = readonly [number, number];
function curve(line: Point[], a: Pair, b: Pair, c: Pair, d: Pair) {
  for (let n = 0; n <= BENDS; n++) {
    const t = n / BENDS, u = 1 - t;
    const k0 = u * u * u, k1 = 3 * u * u * t, k2 = 3 * u * t * t, k3 = t * t * t;
    line.push({
      x: k0 * a[0] + k1 * b[0] + k2 * c[0] + k3 * d[0],
      y: k0 * a[1] + k1 * b[1] + k2 * c[1] + k3 * d[1],
    });
  }
}

export function lengthOf(line: readonly Point[]): number {
  let sum = 0;
  for (let i = 1; i < line.length; i++) sum += Math.hypot(line[i].x - line[i - 1].x, line[i].y - line[i - 1].y);
  return sum;
}

/** The part of a line between two shares of its length. */
export function part(line: readonly Point[], from: number, to: number): Point[] {
  const whole = lengthOf(line);
  const a = clamp(from) * whole, b = clamp(to) * whole;
  if (!(b > a) || line.length < 2) return [];
  const out: Point[] = [];
  let walked = 0;
  for (let i = 1; i < line.length; i++) {
    const p = line[i - 1], q = line[i];
    const d = Math.hypot(q.x - p.x, q.y - p.y);
    if (d > 0 && walked + d >= a && walked <= b) {
      const at = (s: number): Point => ({ x: p.x + ((q.x - p.x) * s) / d, y: p.y + ((q.y - p.y) * s) / d });
      if (!out.length) out.push(at(Math.max(0, a - walked)));
      out.push(at(Math.min(d, b - walked)));
    }
    walked += d;
  }
  return out;
}

/** The lit part: `share` of it, around the middle. */
export const litPart = (line: readonly Point[], share: number): Point[] =>
  share < 0.004 ? [] : part(line, 0.5 - share / 2, 0.5 + share / 2);

// ── Sparks ────────────────────────────────────────────────────────────────────

/** The Christmas sounds throw a few. Each is where it would be by now, so there
 *  is nothing to keep between two frames. */
export interface Spark {
  x: number; y: number;
  /** Where it was a moment ago: it is drawn as a streak. */
  tailX: number; tailY: number;
  size: number;
  colour: number;
  opacity: number;
}

export const FIRST_SPARKS = 40;
export const MORE_SPARKS = 5;
export const SPARK_EVERY_S = 0.42;
export const SPARK_LIFE_S = 1.6;

/** Everything in the air `t` seconds after it started. No new ones after `stop`. */
export function sparks(line: readonly Point[], t: number, stop = Infinity): Spark[] {
  if (!(t >= 0) || line.length < 2) return [];
  const whole = lengthOf(line);
  const out: Spark[] = [];
  const newest = Math.trunc(Math.min(t, stop) / SPARK_EVERY_S);
  const oldest = Math.max(0, Math.ceil((t - SPARK_LIFE_S) / SPARK_EVERY_S));
  for (let batch = oldest; batch <= newest; batch++) {
    const age = t - batch * SPARK_EVERY_S;
    for (let n = 0; n < (batch === 0 ? FIRST_SPARKS : MORE_SPARKS); n++) {
      const seed = batch * 64 + n;
      const life = 0.7 + 0.9 * chance(seed, 0);
      if (age >= life) continue;
      const start = pointAt(line, chance(seed, 1), whole);
      const vx = (chance(seed, 2) - 0.5) * 50, vy = 20 + 70 * chance(seed, 3);
      const fall = vy + 80 * age;
      const x = start.x + vx * age, y = start.y + 2 + vy * age + 40 * age * age;
      out.push({
        x, y, tailX: x - vx * 0.035, tailY: y - fall * 0.035,
        size: 0.7 + 0.9 * chance(seed, 4),
        colour: Math.floor(chance(seed, 5) * PARTY.length),
        opacity: 1 - age / life,
      });
    }
  }
  return out;
}

function pointAt(line: readonly Point[], share: number, whole: number): Point {
  let left = share * whole;
  for (let i = 1; i < line.length; i++) {
    const p = line[i - 1], q = line[i];
    const d = Math.hypot(q.x - p.x, q.y - p.y);
    if (d > 0 && left <= d) return { x: p.x + ((q.x - p.x) * left) / d, y: p.y + ((q.y - p.y) * left) / d };
    left -= d;
  }
  return line[line.length - 1];
}

/** The same number for the same spark, on every platform: 0 up to 1. */
export function chance(seed: number, which: number): number {
  let h = Math.imul((seed * 8 + which) >>> 0, 2_654_435_761) >>> 0;
  h = Math.imul(h ^ (h >>> 15), 2_246_822_519) >>> 0;
  h = Math.imul(h ^ (h >>> 13), 3_266_489_917) >>> 0;
  return ((h ^ (h >>> 16)) >>> 0) / 4_294_967_296;
}

// ── Curves ────────────────────────────────────────────────────────────────────

export function clamp(v: number): number { return Math.min(1, Math.max(0, v)); }
export function smooth(v: number): number { const t = clamp(v); return t * t * (3 - 2 * t); }
export function mix(a: RGB, b: RGB, k: number): RGB {
  return [a[0] + (b[0] - a[0]) * k, a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k];
}
