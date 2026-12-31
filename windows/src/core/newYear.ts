// The turn of the year, without a screen: when it is shown, and what is on it
// at any instant — port of NewYearRules.swift.
//
// Everything here is a function of the time it is handed, in seconds, so the
// tests can stand at any second of it and the drawing keeps nothing between two
// frames. The one thing that is not the Mac's is where the fireworks go: the
// Mac has a sheet over the display for them, this one the window the open island
// is already in, so `sky` puts them in the part of it that is free.

import { islandOrigin, squareEdge, type IslandAnchor } from "./anchor";
import { EXPANDED_CORNER, EXPANDED_W, PANEL_H, PANEL_W, VIEW_LAYOUTS } from "./layout";
import {
  PARTY, clamp, lengthOf, outline, smooth, type Island, type Point, type RGB,
} from "./timerLight";

export const YEAR = 2027;
/** Verbatim: a number would be grouped into 2.027 by half the languages. */
export const YEAR_TITLE = String(YEAR);
/** The turn everybody sees together, in seconds since 1970: 21:00 UTC, which is
 *  18:00 in Brasília, on the 30th of December. The one place it is written. */
export const TOGETHER_AT = Date.UTC(YEAR - 1, 11, 30, 21) / 1000;

// ── When ──────────────────────────────────────────────────────────────────────

/** The two turns: everybody at once, at `TOGETHER_AT`, and the clock's own
 *  midnight. */
export type Moment = "together" | "midnight";
export const MOMENTS: readonly Moment[] = ["together", "midnight"];
/** Where it is written down that this machine has seen it. The first has a name
 *  of its own since 0.1.48: before, it played on one display only, and whoever
 *  saw that sees all of it once after the update. */
export const shownKey = (m: Moment): string => `newYearShown.${YEAR}.${m === "together" ? "everywhere" : m}`;

export interface Window { moment: Moment; at: number; /** Past it, nobody is wished anything. */ until: number }

/** The card opens this long before the turn, for the ten numbers. */
export const LEAD_S = 10;
/** And stays this long after it, or this long when it has a recap to tell. */
export const STAY_S = 10.4;
export const STAY_RECAP_S = 12.5;
/** This long after the turn it grows for the recap, and the light blinks. */
export const GROW_S = 2.3;
/** Fewer seconds than this left and there is no count worth starting. */
export const SHORTEST_S = 3;
/** Opened after the turn, the year changes as soon as the card is there. */
export const OPENING_S = 0.45;
/** After a launch, for the greeting and what else has something to say. */
export const SETTLE_S = 7;
/** How often a busy island is asked again. */
export const RETRY_S = 3;
/** The same, right after the walkthrough of what is new, which it follows. */
export const RETRY_TOURED_S = 0.5;
/** From the walkthrough's end to the card: the islands are back by then. */
export const BREATH_S = 0.8;
/** From the answer to the card that offers it, for it to have begun. */
export const ANSWER_S = 1.5;
/** How long the walkthrough's last words stay when this comes after them. */
export const LAST_WORDS_S = 4.5;
/** The longest it sleeps: a machine that was asleep, or whose clock or time
 *  zone was changed, is found out this soon. */
export const RECHECK_S = 60;

const local = (y: number, m: number, d: number, h = 0): number => new Date(y, m - 1, d, h).getTime() / 1000;

/** Asked again every time: the clock's own midnight moves with the time zone. */
export function windows(): Window[] {
  const midnight = local(YEAR, 1, 1);
  return [
    { moment: "together", at: TOGETHER_AT, until: midnight },
    { moment: "midnight", at: midnight, until: local(YEAR, 1, 1, 12) },
  ];
}

/** The setting is there until the 6th of January, like the snow's. */
export const seasonOpen = (now: number): boolean => now < local(YEAR, 1, 7);

export type Plan =
  | { is: "nothing" }
  | { is: "wait"; until: number }
  /** The numbers, then the year at `turn`. */
  | { is: "count"; moment: Moment; turn: number }
  /** The turn is behind, or it follows the walkthrough: no numbers, only the
   *  year, whenever the island has the time. */
  | { is: "greet"; moment: Moment };

/** `toured`: they have just been shown what is new, which ends with it, whatever
 *  was seen before and until the season is over. */
export function plan(now: number, all: readonly Window[], seen: ReadonlySet<Moment>, toured = false): Plan {
  const left = all.filter((w) => (toured && w.at <= now) || (!seen.has(w.moment) && now < w.until))
    .sort((a, b) => a.at - b.at);
  const late = left.filter((w) => w.at <= now);
  // The nearer turn first: a greeting left over from the one before does not
  // talk over its numbers.
  const next = left.find((w) => now < w.at);
  if (next) {
    const away = next.at - now;
    if (away <= LEAD_S) {
      return away >= SHORTEST_S ? { is: "count", moment: next.moment, turn: next.at } : { is: "wait", until: next.at };
    }
    // The year, and the island folded again before the numbers.
    if (away > LEAD_S + STAY_RECAP_S + 5 && late.length) return { is: "greet", moment: late[0].moment };
    return { is: "wait", until: next.at - LEAD_S };
  }
  return late.length ? { is: "greet", moment: late[late.length - 1].moment } : { is: "nothing" };
}

/** What the island is doing when its card is asked for. */
export interface Busy {
  /** Switched off, saying hello, on a screen of its own, in the hand, showing
   *  somebody round, or with somebody writing in it. */
  held: boolean;
  /** An approval or a question on its way or on screen, or an alarm. */
  asks: boolean;
  /** Another card is on it, or about to be. */
  card: boolean;
  /** What's new is on it, which comes up by itself after an update. */
  news: boolean;
}

/** Whether the card may open. The numbers cannot wait and take the place of a
 *  card that only tells something; a greeting has all day. */
export const mayOpen = (b: Busy, counting: boolean): boolean =>
  !(b.held || b.asks || b.news) && (counting || !b.card);

// ── One showing ──────────────────────────────────────────────────────────────

export interface Show {
  opened: number;
  turn: number;
  /** The numbers come first. Without them the year is what the card opens on. */
  counts: boolean;
  /** There is a recap to tell, and the card grows for it. */
  grows: boolean;
  /** When the card was taken away before its end. */
  cut: number | null;
}

/** The light goes out over the fold, or at once when the card was taken away. */
const FADE_S = 0.9;
const CUT_FADE_S = 0.5;

export const endOf = (s: Show): number => s.turn + (s.grows ? STAY_RECAP_S : STAY_S);
/** When there is nothing left to draw. */
export function goneAt(s: Show): number {
  const last = endOf(s) + FADE_S;
  return s.cut == null ? last : Math.min(s.cut + CUT_FADE_S, last);
}
export const turned = (s: Show, now: number): boolean => now >= s.turn;
/** What is left of a show that was taken away: the sparks go with the light. */
export const cutFade = (s: Show, now: number): number =>
  s.cut == null ? 1 : 1 - smooth((now - s.cut) / CUT_FADE_S);

/** How tall the card is to be, or null once it is to go: all a copy of the
 *  island has to go by, which is told of the showing once. */
export function cardAt(s: Show, now: number): number | null {
  if (now >= endOf(s) || (s.cut != null && now >= s.cut)) return null;
  return s.grows && now >= s.turn + GROW_S ? RECAP_H : CARD_H;
}

/** Softer than `smooth` at both ends, for what moves and grows. */
export function ease(v: number): number { const t = clamp(v); return t * t * t * (t * (6 * t - 15) + 10); }
/** Quick, then settling: how a number rolls into its place. */
const settle = (v: number): number => 1 - (1 - clamp(v)) ** 4;

// ── The card ─────────────────────────────────────────────────────────────────

/** Its two heights: the numbers and the wish, and with the recap under them. */
export const CARD_H = VIEW_LAYOUTS.newYear.height;
export const RECAP_H = 262;
/** The spring it opens, grows and folds on: critically damped, so it arrives
 *  without passing by (SwiftUI's response, stiffness 130). */
export const CARD_RESPONSE = 0.551;
/** What is on the card goes this fast, as it folds. */
export const YEAR_FADE_OUT_MS = 300;

/** The numbers are one strip, and the year is the last thing on it: 10, 9 … 1,
 *  2027. A number is this tall on it, and takes this long to roll into place. */
export const ROW = 62;
export const ROLL_S = 0.5;
/** Between the word and the year. */
export const WORD_GAP = 15;
/** What the year shrinks to when it makes room for the recap. */
const HEAD_SCALE = 0.53;
const HEAD_Y = 42;
/** Mochi's side of the card, and the other one's margin. */
const SIDE = 150, MARGIN = 24;
const TILE_GAP = 12, TILE_Y = 98, TILE_FOOT = 20;
/** With less motion everything changes in place, one thing through the other. */
const STILL_S = 0.2;

/** Where the middle of something is on the card, and how much of it is seen. */
export interface Spot { x: number; y: number; opacity: number; scale: number; blur: number }
export interface TileSpot extends Spot {
  w: number; h: number;
  /** How much of its number it has counted up to, 0…1. */
  told: number;
}
export interface Face {
  /** All of it is laid out on the whole card and drawn this much smaller, about
   *  the middle, while the card is on its way: nothing moves on it by itself. */
  scale: number; left: number; top: number; height: number;
  /** 10 down to 1. */
  numbers: Spot[];
  happy: Spot; year: Spot;
  until: Spot; wish: Spot; title: Spot;
  tiles: TileSpot[];
  mochi: Spot;
  glad: boolean;
}
export interface Given {
  /** The card as it is this frame. */
  size: { w: number; h: number };
  /** How wide the word and the year are written. */
  words: { happy: number; year: number };
  /** Characters are on. */
  mochi: boolean;
  /** How many numbers the recap has. */
  tiles: number;
  still: boolean;
}

/** Everything on the card at one instant. */
export function face(s: Show, now: number, { size, words, mochi, tiles, still }: Given): Face {
  const w = EXPANDED_W, height = Math.max(CARD_H, size.h);
  const scale = Math.max(0, Math.min(1, size.w / w, size.h / height));
  const u = now - s.turn;
  const open = smooth((now - s.opened - 0.12) / 0.4);
  const left = mochi ? SIDE : MARGIN, cx = (w + left - MARGIN) / 2, middle = height / 2;
  const grown = s.grows ? u - GROW_S : -Infinity;

  // The headline, on its way up to make room.
  const g = still ? (grown >= 0 ? 1 : 0) : ease(grown / 0.75);
  const y = middle - 9 + (HEAD_Y - middle + 9) * g, k = 1 - (1 - HEAD_SCALE) * g;
  // The year moves aside for the word, and shrinks if the two are too wide.
  const j = still ? 1 : ease((u - 0.1) / 0.7);
  const both = words.happy + WORD_GAP + words.year;
  const fit = Math.min(1, (w - left - MARGIN - 8) / Math.max(1, both)), kk = k * (1 - (1 - fit) * j);
  // The card is simply taller: what is on it goes out before and comes in after.
  const swap = !still || !s.grows ? 1 : grown < 0 ? 1 - smooth((grown + 0.3) / 0.3) : smooth(grown / 0.3);

  const spot = (x: number, at: number, opacity: number, size = 1, blur = 0): Spot =>
    ({ x, y: at, opacity: clamp(opacity), scale: size, blur: still ? 0 : blur });
  /** What rolled in at second `i` of the strip: how far off its place, how lit. */
  const reel = (i: number, last: boolean): [number, number] => {
    const t = u + LEAD_S - i;
    if (still) return [0, (i ? smooth(t / STILL_S) : 1) * (last ? 1 : 1 - smooth((t - 1) / STILL_S))];
    const come = i ? settle(t / ROLL_S) : 1, gone = last ? 0 : settle((t - 1) / ROLL_S);
    // Seen once it is near its place, so nothing crosses the line under it.
    const seen = i ? smooth((come - 0.4) / 0.55) : 1;
    return [(1 - come - gone) * ROW, seen * (last ? 1 : 1 - smooth((t - 1 - ROLL_S * 0.12) / (ROLL_S * 0.6)))];
  };
  const numbers = Array.from({ length: LEAD_S }, (_, i) => {
    const [off, seen] = reel(i, false);
    return spot(cx, y + off, s.counts ? seen * open : 0, 1, (Math.abs(off) / ROW) * 3);
  });
  const [off, seen] = reel(LEAD_S, true);
  const aside = ((words.happy + WORD_GAP) / 2) * j;
  const inTile = (w - left - MARGIN - (tiles > 1 ? TILE_GAP : 0)) / Math.max(1, Math.min(2, tiles));
  const tall = RECAP_H - TILE_Y - TILE_FOOT;
  const leap = clamp(u / 1.1);

  return {
    scale, left: (size.w - w * scale) / 2, top: (size.h - height * scale) / 2, height,
    numbers,
    year: spot(cx + aside * kk, y + off, seen * open * swap, kk, (Math.abs(off) / ROW) * 3),
    // One gap between the two from the first instant to the last.
    happy: spot(cx + (aside - (words.happy + words.year) / 2 - WORD_GAP) * kk - 10 * (1 - j), y,
      smooth((u - (still ? 0 : 0.18)) / (still ? STILL_S : 0.5)) * open * swap, kk, (1 - j) * 4),
    until: spot(cx, middle + 37, s.counts ? open * (1 - smooth((u + 0.22) / 0.24)) : 0),
    wish: spot(cx, middle + 37, open * smooth((u - 0.35) / 0.4) * (1 - smooth((grown + 0.15) / 0.3))),
    title: spot(cx, HEAD_Y + 29, smooth((grown - 0.35) / 0.5)),
    tiles: Array.from({ length: tiles }, (_, i) => {
      const a = ease((grown - 0.28 - i * 0.12) / 0.6);
      return {
        ...spot(left + inTile / 2 + i * (inTile + TILE_GAP), TILE_Y + tall / 2 + (still ? 0 : (1 - a) * 18), a),
        w: inTile, h: tall, told: still ? 1 : settle((grown - 0.45 - i * 0.12) / 1.7),
      };
    }),
    // Two small hops at the turn.
    mochi: spot(82, middle + 3 - (still ? 0 : Math.abs(Math.sin(leap * 2 * Math.PI)) * 9 * (1 - leap)), mochi ? open * swap : 0),
    glad: u >= 0.12,
  };
}

// ── The light ────────────────────────────────────────────────────────────────

/** The flowing gold of the numbers, along the line like the colours of `PARTY`. */
export const GILT: readonly RGB[] = [
  [255, 176, 46], [255, 206, 92], [255, 190, 61], [255, 150, 38], [255, 190, 61], [255, 222, 130],
];
/** How fast it flows, in points a second. */
export const GILT_SPEED = 150;
/** The least of the line that is ever lit: it never goes out. */
export const LOW = 0.045;
/** How long the light takes to run from that to the whole of it. */
export const SPREAD_S = 1.25;
/** One blink, as when a message waits. */
const BLINK_S = 1.1;

/** How much of the line a light has, 0…1, and how lit it is. */
export interface Lamp { share: number; opacity: number }

/** The gold is as long as what is left. At the turn it grows back out of the
 *  same place, and is every colour before it gets to the ends. */
export function lamps(s: Show, now: number, still: boolean): { gold: Lamp; party: Lamp } {
  const u = now - s.turn;
  // With less motion the card is simply taller at once, and the light with it:
  // out as it changes, and in again round the new one.
  const swap = still && s.grows ? smooth(Math.abs(u - GROW_S) / 0.35) : 1;
  const on = smooth((now - s.opened - 0.1) / 0.5) * (1 - smooth((now - endOf(s)) / FADE_S)) * cutFade(s, now) * swap;
  if (u < 0) {
    const f = u - Math.floor(u);
    const beat = still ? 0 : Math.exp(-4 * f) * (1 - Math.exp(-30 * f));
    return { gold: { share: still ? 1 : Math.max(LOW, clamp(-u / LEAD_S)), opacity: on * (0.86 + 0.14 * beat) }, party: { share: LOW, opacity: 0 } };
  }
  const share = LOW + (1 - LOW) * ease(u / SPREAD_S), b = u - GROW_S;
  const blink = still || b < 0 ? 1 : 1 - (0.46 - 0.46 * Math.cos((2 * Math.PI * b) / BLINK_S)) * smooth(b / 0.4);
  return {
    gold: { share: still ? 1 : share, opacity: on * (1 - 0.14 * Math.exp(-30 * u)) * (1 - smooth((u - 0.3) / 0.8)) },
    party: { share: still ? 1 : share, opacity: on * smooth(u / 0.4) * blink },
  };
}

/** The ends of the light are drawn out of strokes one shorter than the other:
 *  the `n`th of them, for a light that has `share` of the line. */
export function trimmed(share: number, n: number): number {
  if (share >= 0.999) return 1;
  return Math.max(0, share - n * 0.0075 * Math.min(1, share * 5) * (share > 0.94 ? (1 - share) / 0.06 : 1));
}
/** Those strokes: how much shorter each is, how wide, and how lit. */
export const TIPS = Array.from({ length: 9 }, (_, i) =>
  ({ shorter: i + 1, width: 1.4 + 4.2 * (i / 8) ** 0.7, opacity: i === 8 ? 1 : 0.3 }));

export type Edge = Island["edge"];
export interface Box { x: number; y: number; w: number; h: number }
/** The line the light lies on. `middle` is the share of it that is the middle of
 *  the card: where the light shrinks to, and spreads from. */
export interface Line { points: Point[]; middle: number; closed: boolean }

/** The island's outline, and the edge of the screen on both sides of it as far
 *  as the window goes. Out in the open it is a ring, from the top all the way
 *  round. `win` is the window, in the island's own space. */
export function lightLine(island: Island, win: Box): Line {
  const points = outline(island).map((p) => ({ ...p }));
  if (island.edge === "none" || (island.lift ?? 0) > 0) {
    return { points, middle: 0.5, closed: island.edge === "none" || (island.lift ?? 0) >= 0.5 };
  }
  const own = lengthOf(points), side = island.edge === "left" || island.edge === "right";
  const first = points[0], last = points[points.length - 1], was = side ? first.y : first.x;
  if (side) {
    first.y = Math.min(first.y, win.y - 60);
    last.y = Math.max(last.y, win.y + win.h + 60);
  } else {
    first.x = Math.min(first.x, win.x - 60);
    last.x = Math.max(last.x, win.x + win.w + 60);
  }
  const before = was - (side ? first.y : first.x);
  return { points, middle: (before + own / 2) / lengthOf(points), closed: false };
}

/** The two ends of a light that has `share` of the line, as shares of it. Both
 *  get to theirs together, wherever on it the card is. */
export const litEnds = (middle: number, share: number): [number, number] =>
  [middle - share * middle, middle + share * (1 - middle)];

// ── Fireworks ────────────────────────────────────────────────────────────────

/** From the turn to the first of them. */
export const FIRST_S = 0.1;
/** The last one opens this long before the card goes. */
export const LAST_BEFORE_END_S = 1.4;
/** From the card's edge to the nearest burst, and the farthest. */
const NEAR = 55, FAR = 235;
/** The room a burst at its full size asks for, over the card or under it. */
const ROOM = 300;
const RAYS = 40;

export interface Particle {
  /** Seconds after the turn. */
  at: number;
  x: number; y: number;
  vx: number; vy: number;
  gx: number; gy: number;
  drag: number;
  life: number;
  r: number;
  /** In `PARTY`, or −1 for white. */
  colour: number;
}
export interface Streak { fromX: number; fromY: number; x: number; y: number; opacity: number }

/** The open card, and the light around it. */
export interface Seat { card: Box; line: Line }
/** Where the sky is, all of it in the window's space: `area` is what of the
 *  window is on the display, `grown` the card once it has a recap on it. */
export interface Stage { area: Box; edge: Edge; seat: Seat; grown: Seat | null }

/** The stage of an island anchored at `anchor`, open in its panel: the live one,
 *  and every copy on the display it is on. `work` is the display's work area in
 *  the panel's space, `grown` how tall the card gets, if it does. */
export function stageFor(anchor: IslandAnchor, work: Box, grown: number | null): Stage {
  const edge = squareEdge(anchor) ?? "none", w = EXPANDED_W;
  const seat = (h: number): Seat => {
    const { x, y } = islandOrigin(anchor, false, w, h);
    const line = lightLine({ width: w, height: h, corner: EXPANDED_CORNER, edge }, { x: -x, y: -y, w: PANEL_W, h: PANEL_H });
    return { card: { x, y, w, h }, line: { ...line, points: line.points.map((p) => ({ x: p.x + x, y: p.y + y })) } };
  };
  const x = Math.max(0, work.x), y = Math.max(0, work.y);
  const area = {
    x, y, w: Math.max(0, Math.min(PANEL_W, work.x + work.w) - x), h: Math.max(0, Math.min(PANEL_H, work.y + work.h) - y),
  };
  return { area, edge, seat: seat(CARD_H), grown: grown == null ? null : seat(grown) };
}

/** Everything that flies in a showing. The light throws sparks as it spreads,
 *  each from where it has got to, and the bursts open wherever the card is not. */
export function sky({ area, edge, seat, grown }: Stage, seed = 7): Particle[] {
  let s = seed;
  const random = () => (s = (s * 16807) % 2147483647) / 2147483647;
  const pick = () => Math.floor(random() * PARTY.length);
  const all: Particle[] = [];
  const until = (grown ? STAY_RECAP_S : STAY_S) - LAST_BEFORE_END_S;
  const docked = edge === "top" || edge === "bottom";
  // A burst lives a second and a half: the ones just before the card grows
  // already keep clear of what it will cover.
  const clear = (at: number): Box => (grown && at > GROW_S - 0.8 ? grown : seat).card;

  const burst = (at: number) => {
    const card = clear(at);
    let x = 0, y = 0, scale = 1;
    if (docked) {
      const room = edge === "top" ? area.y + area.h - card.y - card.h : card.y - area.y;
      scale = Math.min(1, Math.max(0.35, room / ROOM));
      const away = scale * (NEAR + random() * (FAR - NEAR));
      x = area.x + 60 + random() * Math.max(0, area.w - 120);
      y = edge === "top" ? card.y + card.h + away : card.y - away;
    } else {
      for (let i = 0; i < 30; i++) {
        x = area.x + 60 + random() * Math.max(0, area.w - 120);
        y = area.y + 60 + random() * Math.max(0, area.h - 120);
        if (x < card.x - 24 || x > card.x + card.w + 24 || y < card.y - 18 || y > card.y + card.h + 18) break;
      }
    }
    const colour = pick(), v = (70 + random() * 65) * scale;
    for (let i = 0; i < RAYS; i++) {
      const a = (i / RAYS) * 2 * Math.PI + random() * 0.1, k = v * (0.75 + random() * 0.3);
      all.push({
        at, x, y, vx: Math.cos(a) * k, vy: Math.sin(a) * k, gx: 0, gy: 34, drag: 1.7,
        life: 1 + random() * 0.6, r: 1.5, colour: random() < 0.2 ? -1 : colour,
      });
    }
  };

  const spark = (at: number, power: number, near: number) => {
    const { card, line } = grown && at > GROW_S + 0.35 ? grown : seat;
    const [from, to] = litEnds(line.middle, 0.8 * near);
    const p = pointAt(line.points, from + random() * (to - from), lengthOf(line.points));
    const go = (20 + random() * 70) * power, stray = (random() - 0.5) * 60 * power;
    const dx = p.x - card.x - card.w / 2, dy = p.y - card.y - card.h / 2;
    let vx = 0, vy = 0, gy = 46;
    if (docked) {
      const down = edge === "top" ? 1 : -1;
      [vx, vy, gy] = [dx * 0.18 * power + stray, go * down, 80 * down];
    } else if (edge === "none") {
      // Straight out of the ring, whichever side of it this is.
      const nx = dx / (card.w / 2), ny = dy / (card.h / 2), n = Math.hypot(nx, ny) || 1;
      [vx, vy] = [(nx / n) * go * 1.3 + stray * 0.6, (ny / n) * go * 1.3 + stray * 0.6];
    } else {
      [vx, vy] = [edge === "left" ? go : -go, dy * 0.18 * power + stray];
    }
    all.push({ at, x: p.x, y: p.y, vx, vy, gx: 0, gy, drag: 0, life: 0.7 + random() * 0.9, r: 0.7 + random() * 0.9, colour: pick() });
  };

  burst(FIRST_S);
  burst(FIRST_S);
  for (let at = 0.2; at < until; at += 0.28 + random() * 0.5) burst(at);
  for (let n = 0; n < 70; n++) spark(FIRST_S, 1.7, 0.3);
  // Thick while the light runs, then one now and then.
  for (let at = 0.2; at < 1.2; at += 1 / 120) spark(at, 1.4, 0.3 + (0.7 * at) / 1.2);
  for (let at = 1.2; at < until; at += 1 / 24) spark(at, 1, 1);
  return all.sort((a, b) => a.at - b.at);
}

/** One of them `t` seconds after the turn. Solved rather than stepped: a
 *  dropped frame moves nothing off its path. */
export function streak(p: Particle, t: number): Streak | null {
  const age = t - p.at;
  if (age < 0 || age >= p.life) return null;
  const left = Math.exp(-p.drag * age), gone = p.drag ? (1 - left) / p.drag : age;
  const fell = p.drag ? (age - gone) / p.drag : (age * age) / 2;
  const x = p.x + p.vx * gone + p.gx * fell, y = p.y + p.vy * gone + p.gy * fell;
  return {
    x, y, opacity: 1 - age / p.life,
    fromX: x - (p.vx * left + p.gx * gone) * 0.035, fromY: y - (p.vy * left + p.gy * gone) * 0.035,
  };
}

function pointAt(line: readonly Point[], share: number, whole: number): Point {
  let left = share * whole;
  for (let i = 1; i < line.length; i++) {
    const p = line[i - 1], q = line[i], d = Math.hypot(q.x - p.x, q.y - p.y);
    if (d > 0 && left <= d) return { x: p.x + ((q.x - p.x) * left) / d, y: p.y + ((q.y - p.y) * left) / d };
    left -= d;
  }
  return line[line.length - 1];
}
