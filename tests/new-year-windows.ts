// The turn of the year on Windows and Linux: when it is shown, what is on it at
// any instant, and where its fireworks fly. The Mac's half is NewYearTests.swift.
//
// Run by scripts/test-new-year-windows.sh, in the owner's time zone.

import {
  CARD_H, FIRST_S, GROW_S, LAST_BEFORE_END_S, LEAD_S, LOW, MOMENTS, RECAP_H, SHORTEST_S, SPREAD_S, STAY_RECAP_S,
  STAY_S, TOGETHER_AT, WORD_GAP, YEAR_TITLE,
  cardAt, endOf, face, goneAt, lamps, lightLine, litEnds, mayOpen, plan, seasonOpen, shownKey, sky, stageFor, streak, trimmed,
  turned, windows, type Busy, type Edge, type Given, type Moment, type Seat, type Show, type Stage,
} from "../windows/src/core/newYear.ts";
import { STEP_S, awake, counted, recapTiles } from "../windows/src/core/recap.ts";
import { PARTY, lengthOf } from "../windows/src/core/timerLight.ts";
import { EXPANDED_W, PANEL_H, PANEL_W, VIEW_LAYOUTS } from "../windows/src/core/layout.ts";
import { replicaAnchor, type LayoutRect } from "../windows/src/core/replica.ts";
import { METRICS, RULES_PC, anchorFor, form, islandOrigin, panelOrigin, restingRect, squareEdge } from "../windows/src/core/anchor.ts";

let failures = 0;
const check = (ok: boolean, what: string) => {
  console.log(`  ${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failures++;
};
const near = (a: number, b: number, by = 1e-6) => Math.abs(a - b) <= by;
const at = (iso: string) => Date.parse(iso) / 1000;

console.log("When");
const all = windows(), [together, midnight] = all;
const none = new Set<Moment>();
const say = (now: number, seen: ReadonlySet<Moment> = none) => plan(now, all, seen);
check(YEAR_TITLE === "2027", "the year is written without a separator");
check(together.at === TOGETHER_AT && TOGETHER_AT === at("2026-12-30T18:00:00-03:00"),
  "everybody's turn is 18:00 in Brasília on the 30th");
check(midnight.at === at("2027-01-01T00:00:00-03:00"), "the other is the clock's own midnight");
check(together.until === midnight.at && midnight.until === at("2027-01-01T12:00:00-03:00"),
  "one is kept until the other, and that one until noon");
let p = say(together.at - 3600);
check(p.is === "wait" && p.until === together.at - LEAD_S, "an hour before, it sleeps until ten seconds before");
p = say(together.at - LEAD_S);
check(p.is === "count" && p.moment === "together" && p.turn === together.at, "at ten seconds it counts");
p = say(together.at - SHORTEST_S);
check(p.is === "count", "with three left it still counts");
p = say(together.at - SHORTEST_S + 0.1);
check(p.is === "wait" && p.until === together.at, "with fewer it waits for the turn");
p = say(together.at);
check(p.is === "greet" && p.moment === "together", "at the turn, without the numbers, straight to the year");
p = say(at("2026-12-31T20:00:00-03:00"));
check(p.is === "greet" && p.moment === "together", "opened a day late, still the year");
p = say(at("2026-12-31T20:00:00-03:00"), new Set<Moment>(["together"]));
check(p.is === "wait" && p.until === midnight.at - LEAD_S, "seen once, it is not shown again before midnight");
p = say(midnight.at - 20);
check(p.is === "wait", "a leftover greeting does not talk over midnight's numbers");
p = say(midnight.at - 5);
check(p.is === "count" && p.moment === "midnight", "midnight counts whether the first was seen or not");
p = say(midnight.at + 60);
check(p.is === "greet" && p.moment === "midnight", "after midnight, only midnight's");
check(say(midnight.until).is === "nothing", "from noon on, nothing");
check(say(midnight.at + 60, new Set(MOMENTS)).is === "nothing", "both seen, nothing");
check(new Set(MOMENTS.map(shownKey)).size === 2, "each is remembered by itself");
check(shownKey("together") !== "newYearShown.2027.together" && shownKey("midnight") === "newYearShown.2027.midnight",
  "the first is seen once more after 0.1.47, midnight is not");
// The end of the walkthrough of what is new.
const toured = (now: number, seen: ReadonlySet<Moment> = new Set(MOMENTS)) => plan(now, all, seen, true);
const greets = (q: ReturnType<typeof plan>, m: Moment) => q.is === "greet" && q.moment === m;
check(greets(toured(together.at + 3600), "together") && greets(toured(together.at + 3600, none), "together"),
  "after the walkthrough it plays, seen or not");
check(greets(toured(midnight.at + 3 * 86400), "midnight"), "in January too");
const early = new Set<Moment>(["together"]);
p = toured(midnight.at - 27, early);
check(p.is === "wait" && p.until === midnight.at - LEAD_S, "the real numbers are too near");
check(greets(toured(midnight.at - 28, early), "together") && 28 - LEAD_S > STAY_RECAP_S + 2, "before that it is over in time for them");
p = toured(midnight.at - 5, early);
check(p.is === "count" && p.moment === "midnight", "and they are never missed for it");
check(seasonOpen(at("2027-01-06T23:59:00-03:00")) && !seasonOpen(at("2027-01-07T00:00:00-03:00")),
  "the switch is there until the 6th of January");

console.log("Whose island it is");
const free: Busy = { held: false, asks: false, card: false, news: false };
check(mayOpen(free, true) && mayOpen(free, false), "a free island takes it");
for (const what of ["held", "asks", "news"] as const) {
  check(!mayOpen({ ...free, [what]: true }, true) && !mayOpen({ ...free, [what]: true }, false),
    `never over what ${what === "held" ? "somebody is doing" : what === "asks" ? "asks something" : "is new"}`);
}
check(mayOpen({ ...free, card: true }, true) && !mayOpen({ ...free, card: true }, false),
  "the numbers take the place of a card that only tells, the greeting waits for it");

console.log("How long");
const TURN = 110;
const plain: Show = { opened: 100, turn: TURN, counts: true, grows: false, cut: null }, show: Show = { ...plain, grows: true };
/** Every instant from `from` to `to` after the turn. */
const through = (from: number, to: number, step = 1 / 60) =>
  Array.from({ length: Math.round((to - from) / step) + 1 }, (_, i) => TURN + from + i * step);
check(!turned(show, TURN - 0.001) && turned(show, TURN), "the year is there on the second");
check(near(endOf(plain), TURN + STAY_S) && STAY_S === 10.4, "without a recap the card stays 10.4 s");
check(near(endOf(show), TURN + STAY_RECAP_S) && STAY_RECAP_S === 12.5, "with one, 12.5 s");
check(goneAt(show) - endOf(show) < 1 && near(goneAt({ ...show, cut: TURN + 3 }), TURN + 3.5),
  "the light is out within a second of the card, half of one when it was taken away");

console.log("The numbers");
const words = { happy: 160, year: 150 };
const given: Given = { size: { w: EXPANDED_W, h: CARD_H }, words, mochi: true, tiles: 0, still: false };
const tall: Given = { ...given, size: { w: EXPANDED_W, h: RECAP_H }, tiles: 2 };
const f = (u: number, s = plain, g = given) => face(s, TURN + u, g);
const lit = (u: number, g = given) => f(u, plain, g).numbers.flatMap((n, i) => (n.opacity > 0.5 ? [LEAD_S - i] : []));
check([-9.4, -8.4, -5.5, -1.5, -0.5].map((u) => lit(u).join("+")).join() === "10,9,6,2,1", "ten down to one, one at a time");
const strip = through(-9.5, 1).map((t) => face(plain, t, given));
const middle = f(5).year.y;
check(strip.every((c) => [...c.numbers, c.year].filter((n) => n.opacity > 0.02).length <= 2),
  "never more than two on the strip");
check(strip.slice(1).every((c, i) => c.numbers.concat(c.year).every((n, k) => {
  const was = strip[i].numbers.concat(strip[i].year)[k];
  return n.y <= was.y + 1e-9 && Math.abs(n.opacity - was.opacity) < 0.3;
})), "it only rolls up, and nothing jumps in or out");
check(f(-0.01).numbers[9].opacity === 1 && f(-0.01).year.opacity === 0 && f(0.35).year.opacity > 0.9 && f(0.35).numbers[9].opacity < 0.01
  && near(f(0.6).year.y, middle, 0.01), "the year is the next number of the same strip");
check(strip.every((c) => [...c.numbers, c.year].every((n) => n.y < middle + 26 || n.opacity < 0.3)),
  "a number is only seen once it is near its place, clear of the line under it");
check(strip.every((c) => near(c.year.x - words.year / 2 * c.year.scale - (c.happy.x + words.happy / 2 * c.happy.scale), WORD_GAP * c.year.scale, 11))
  && through(0.8, 2).every((t) => {
    const c = face(plain, t, given);
    return near(c.year.x - words.year / 2 * c.year.scale - c.happy.x - words.happy / 2 * c.happy.scale, WORD_GAP * c.year.scale, 0.01);
  }), "the word travels with the year, one gap from it");
check(strip.every((c) => c.happy.x + words.happy / 2 * c.happy.scale <= c.year.x - words.year / 2 * c.year.scale),
  "and the two never overlap");
check(f(5).happy.x - words.happy / 2 * f(5).happy.scale >= 150 && f(5).year.x + words.year / 2 * f(5).year.scale <= EXPANDED_W - 24,
  "they fit beside him");
check(f(-0.5).until.opacity === 1 && f(0.02).until.opacity === 0 && f(0.35).wish.opacity === 0 && f(1).wish.opacity === 1,
  "\"until\" is gone by the turn, the wish comes after it");
check(f(0.5, { ...plain, opened: TURN - 0.45, counts: false }).numbers.every((n) => n.opacity === 0)
  && f(-0.2, { ...plain, opened: TURN - 0.45, counts: false }).until.opacity === 0, "opened after the turn, no numbers at all");
check(!f(0).glad && f(0.2).glad && f(0.2).mochi.y < f(-1).mochi.y - 3 && near(f(3).mochi.y, f(-1).mochi.y), "he hops at the turn, then stands still");
const alone = f(1, plain, { ...given, mochi: false });
check(near((alone.happy.x - words.happy / 2 * alone.happy.scale + alone.year.x + words.year / 2 * alone.year.scale) / 2, EXPANDED_W / 2, 0.01),
  "without characters it is in the middle of the card");

console.log("The recap");
const r = (u: number, g = tall) => f(u, show, g);
check(r(GROW_S - 0.01, { ...given, tiles: 2 }).tiles.every((t) => t.opacity === 0) && near(r(8).year.scale / r(2, { ...given, tiles: 2 }).year.scale, 0.53)
  && r(8).year.y === 42, "the headline goes up and to 53 %");
check(r(8).wish.opacity === 0 && r(8).title.opacity === 1 && f(8).wish.opacity === 1 && f(8).title.opacity === 0,
  "its title takes the place of the wish, which stays when there is none");
const [one, two] = r(8).tiles;
check(near(one.w, 227) && near(two.w, 227) && near(two.x - two.w / 2 - one.x - one.w / 2, 12) && near(two.x + two.w / 2, EXPANDED_W - 24)
  && near(one.x - one.w / 2, 150) && one.y + one.h / 2 <= RECAP_H - 20 + 1e-9, "two tiles side by side, inside the card");
check(near(r(8, { ...tall, tiles: 1 }).tiles[0].w, 466), "one takes the whole width");
const told = through(GROW_S, 6).map((t) => face(show, t, tall).tiles);
check(told[0][0].told === 0 && told[told.length - 1].every((t) => t.told === 1)
  && told.slice(1).every((t, i) => t[0].told >= told[i][0].told && t[1].told <= t[0].told), "they count up, one after the other");
check([[320, 75], [EXPANDED_W, 200], [200, 150], [24, 60]].every(([w, h]) => {
  const c = r(3, { ...tall, size: { w, h } });
  return c.scale <= 1 && c.left >= -1e-9 && c.top >= -1e-9 && near(c.left * 2 + EXPANDED_W * c.scale, w) && near(c.top * 2 + c.height * c.scale, h);
}), "at any size it is the whole card, smaller, in its middle");
check([1, 20, 60, 90].every((d) => {
  const a = r(GROW_S + 0.2, { ...tall, size: { w: EXPANDED_W, h: CARD_H + d } });
  return near(a.height, CARD_H + d) && a.scale === 1;
}), "while it grows it is laid out at the height it has got to");

check(through(-9.5, 12).every((t) => f(t, show, { ...given, mochi: false }).mochi.opacity === 0) && f(1).mochi.opacity === 1,
  "with the characters off, he is not on it");

console.log("With less motion");
const calm = { ...given, still: true };
check(through(-9.5, 8).every((t) => {
  const c = face(plain, t, calm);
  return [...c.numbers, c.year].every((n) => n.blur === 0) && c.numbers.every((n) => n.y === middle) && c.mochi.y === f(-1).mochi.y;
}), "nothing rolls, blurs or hops");
check(lit(-5.5, calm).join() === "6" && f(0.5, plain, calm).year.opacity === 1 && f(0.5, plain, calm).numbers[9].opacity === 0,
  "one number gives way to the next, and the last to the year");

console.log("The light");
const lamp = (u: number, s = show, still = false) => lamps(s, TURN + u, still);
const count = through(-9, -0.01).map((t) => lamps(show, t, false).gold);
check(count.every((g, i) => !i || g.share <= count[i - 1].share) && near(lamp(-5).gold.share, 0.5) && near(lamp(-0.1).gold.share, LOW)
  && lamp(-0.1).gold.share > 0, "the gold is as long as what is left, and never nothing");
const turning = through(-0.5, 2).map((t) => lamps(show, t, false));
check(turning.every((l, i) => !i || (["gold", "party"] as const).every((k) =>
  Math.abs(l[k].share - turning[i - 1][k].share) < 0.04 && Math.abs(l[k].opacity - turning[i - 1][k].opacity) < 0.12)),
  "at the turn nothing jumps");
check(turning.every((l) => 1 - (1 - l.gold.opacity) * (1 - l.party.opacity) > 0.8), "and it never goes out");
check(turning.every((l) => l.party.opacity < 0.01 || near(l.gold.share, l.party.share, 0.01)), "the colours are where the gold is");
check(lamp(SPREAD_S).party.share === 1 && lamp(SPREAD_S).gold.opacity < 0.02 && lamp(0.02).party.opacity < 0.1,
  "by the ends of the line the gold is every colour");
const blink = through(GROW_S + 0.5, 11).map((t) => lamps(show, t, false).party.opacity);
check(near(Math.min(...blink), 0.08, 0.01) && near(Math.max(...blink), 1, 0.01) && near(lamp(GROW_S + 1.1).party.opacity, 1, 0.01)
  && near(lamp(GROW_S + 1.65).party.opacity, 0.08, 0.01) && lamp(GROW_S).party.opacity === 1, "from the recap on it blinks as for a message, every 1.1 s");
check(goneAt(show) === endOf(show) + 0.9 && lamp(goneAt(show) - TURN).party.opacity < 1e-9, "it fades with the card");
const cut: Show = { ...show, cut: TURN + 2 };
check(lamps(cut, TURN + 2.1, false).party.opacity > 0.3 && lamps(cut, goneAt(cut), false).party.opacity === 0,
  "taken away, it goes out in half a second");
check(through(2.7, 11).every((t) => { const l = lamps(show, t, true).party; return l.share === 1 && l.opacity === 1; })
  && lamp(GROW_S, show, true).party.opacity < 1e-6 && lamp(-5, show, true).gold.share === 1 && lamp(0.3, show, true).gold.share === 1
  && lamp(-3.95, show, true).gold.opacity === lamp(-3.4, show, true).gold.opacity, "with less motion it neither beats, spreads nor blinks");
check([0.045, 0.2, 0.5, 0.95, 0.99].every((v) => trimmed(v, 9) > 0 && trimmed(v, 9) < trimmed(v, 1) && trimmed(v, 1) < v)
  && trimmed(1, 9) === 1, "its ends are soft for as long as it has ends");

console.log("Where it is");
const W = 760, H = 700, w = EXPANDED_W;
const card = VIEW_LAYOUTS.newYear;
check(card.height === 150 && CARD_H === 150 && RECAP_H === 262 && card.botDiameter === 0, "the card is 150 tall, 262 with the recap");
/** Where the island puts a card of this height, and the light round it. */
const seat = (edge: Edge, h: number): Seat => {
  const [x, y] = { top: [60, 0], bottom: [60, H - h], left: [0, 350 - h / 2], right: [W - w, 350 - h / 2], none: [60, 200] }[edge];
  const line = lightLine({ x, y, width: w, height: h, corner: 26, edge }, { x: -x, y: -y, w: W, h: H });
  return { card: { x, y, w, h }, line: { ...line, points: line.points.map((q) => ({ x: q.x + x, y: q.y + y })) } };
};
/** The point of a line at this share of its length. */
const pointOn = (line: readonly { x: number; y: number }[], share: number) => {
  let left = share * lengthOf(line);
  for (let i = 1; i < line.length; i++) {
    const p = line[i - 1], q = line[i], d = Math.hypot(q.x - p.x, q.y - p.y);
    if (d > 0 && left <= d) return { x: p.x + (q.x - p.x) * left / d, y: p.y + (q.y - p.y) * left / d };
    left -= d;
  }
  return line[line.length - 1];
};
for (const edge of ["top", "bottom", "left", "right", "none"] as Edge[]) {
  const seats = [seat(edge, CARD_H), seat(edge, RECAP_H)];
  check(seats.every(({ card: c, line }) => {
    const m = pointOn(line.points, line.middle);
    const [x, y] = { top: [c.x + w / 2, c.y + c.h], bottom: [c.x + w / 2, c.y], left: [w, c.y + c.h / 2], right: [c.x, c.y + c.h / 2], none: [c.x + w / 2, c.y + c.h] }[edge];
    return near(m.x, x, 1) && near(m.y, y, 1);
  }), `${edge}: it shrinks to the middle of the ${edge === "none" ? "foot" : "free side"} and spreads from there`);
  check(seats.every(({ line }) => {
    const [a, b] = litEnds(line.middle, 1), first = line.points[0], last = line.points[line.points.length - 1];
    if (near(a, 0) && near(b, 1) === false) return false;
    if (edge === "none") return line.closed && near(first.x, last.x, 0.01) && near(first.y, last.y, 0.01) && near(first.x, 60 + w / 2, 1);
    return !line.closed && (edge === "top" || edge === "bottom" ? first.x < 0 && last.x > W || first.x > W && last.x < 0
      : Math.min(first.y, last.y) < 0 && Math.max(first.y, last.y) > H);
  }), edge === "none" ? "none: a ring, closed at the top" : `${edge}: out along the edge as far as the window goes`);

  for (const grown of [null, seats[1]]) {
    const stage: Stage = { area: { x: 0, y: 0, w: W, h: H }, edge, seat: seats[0], grown };
    const name = `${edge}${grown ? ", with the recap" : ""}`, stay = grown ? STAY_RECAP_S : STAY_S;
    const all = sky(stage), rays = all.filter((q) => q.drag > 0), sparks = all.filter((q) => q.drag === 0);
    const bursts = new Map<string, number>();
    for (const q of rays) bursts.set(`${q.at} ${q.x} ${q.y}`, (bursts.get(`${q.at} ${q.x} ${q.y}`) ?? 0) + 1);
    const times = [...bursts.keys()].map((k) => Number(k.split(" ")[0])).sort((a, b) => a - b);
    check(times[0] === FIRST_S && times[1] === FIRST_S && times[2] > FIRST_S && [...bursts.values()].every((n) => n === 40)
      && times.slice(3).every((t, i) => { const d = t - times[i + 2]; return d >= 0.28 - 1e-9 && d <= 0.78 + 1e-9; }),
      `${name}: two bursts at the turn, then one every 0.28 to 0.78 s (${times.length})`);
    check(all.every((q) => q.at <= stay - LAST_BEFORE_END_S) && all.every((q) => q.at + q.life <= stay + 0.9),
      `${name}: the last leaves 1.4 s before the card does, and is out with it`);
    check([...bursts.keys()].every((k) => {
      const [t, bx, by] = k.split(" ").map(Number), c = (grown && t > GROW_S ? grown : seats[0]).card;
      return bx >= 0 && bx <= W && by >= 0 && by <= H && !(bx > c.x && bx < c.x + c.w && by > c.y && by < c.y + c.h);
    }), `${name}: they open in the window, and not behind the card`);
    check(sparks.length > 250 && sparks.every((q) => {
      const c = (grown && q.at > GROW_S + 0.35 ? grown : seats[0]).card;
      return q.x >= c.x - 121 && q.x <= c.x + c.w + 121 && (edge === "top" ? q.vy > 0 && q.gy > 0 : edge === "bottom" ? q.vy < 0 && q.gy < 0
        : edge === "left" ? q.vx > 0 : edge === "right" ? q.vx < 0 : true);
    }), `${name}: the sparks leave the light${edge === "none" ? "" : ", away from the edge"}`);
    if (edge === "none") {
      const out = sparks.filter((q) => {
        const c = (grown && q.at > GROW_S + 0.35 ? grown : seats[0]).card;
        return (q.x - c.x - c.w / 2) * q.vx / c.w + (q.y - c.y - c.h / 2) * q.vy / c.h > 0;
      });
      check(out.length > sparks.length * 0.9, `${name}: outwards, all round`);
    }
    const first = sparks.filter((q) => q.at === FIRST_S), m = pointOn(seats[0].line.points, seats[0].line.middle);
    check(first.length === 70 && first.every((q) => Math.hypot(q.x - m.x, q.y - m.y) < 0.25 * lengthOf(seats[0].line.points)),
      `${name}: the first of them from the middle of the light`);
    check(all.every((q) => q.colour >= -1 && q.colour < PARTY.length) && all.every((q, i) => !i || all[i - 1].at <= q.at)
      && JSON.stringify(sky(stage)) === JSON.stringify(all), `${name}: in the party's colours, in order, the same every time`);
  }
}

console.log("On every other display");
check(cardAt(show, 100) === CARD_H && cardAt(show, TURN + GROW_S - 0.01) === CARD_H && cardAt(show, TURN + GROW_S) === RECAP_H
  && cardAt(plain, TURN + GROW_S) === CARD_H, "the card has the height the live one has, at the same instant");
check(cardAt(show, endOf(show) - 0.01) === RECAP_H && cardAt(show, endOf(show)) === null && cardAt(plain, endOf(plain)) === null,
  "and goes when it goes");
check(cardAt({ ...show, cut: TURN + 1 }, TURN + 0.9) === CARD_H && cardAt({ ...show, cut: TURN + 1 }, TURN + 1) === null,
  "at once if it is cut short");
const displays = [
  { screen: { w: 1920, h: 1080 }, work: { x: 0, y: 0, w: 1920, h: 1040 } },
  { screen: { w: 1280, h: 720 }, work: { x: 0, y: 40, w: 1280, h: 680 } },
  { screen: { w: 3440, h: 1440 }, work: { x: 48, y: 0, w: 3392, h: 1440 } },
];
for (const p of ["top-left", "top-centre", "top-right", "bottom-left", "bottom-centre", "bottom-right",
  "left:0.02", "left:0.5", "right:0.551", "right:0.98", "free:0.1,0.3", "free:0.5,0.5", "free:0.93,0.7"]) {
  let placed = true, held = true, flies = true;
  for (const { screen, work } of displays) {
    const a = anchorFor(p, work.w, work.h), o = panelOrigin(p, screen, work, METRICS, RULES_PC), rest = restingRect(p, screen, work, METRICS, RULES_PC);
    const box = { x: work.x - o.x, y: work.y - o.y, w: work.w, h: work.h }, s = stageFor(a, box, RECAP_H);
    // The resting island is where it was, in the bigger window.
    const was = islandOrigin(a, false, rest.w, rest.h);
    placed &&= near(o.x + was.x, rest.x) && near(o.y + was.y, rest.y) && (form(a) === "tab") === (rest.w === METRICS.tabW);
    for (const { card } of [s.seat, s.grown!]) {
      const x = o.x + card.x, y = o.y + card.y, edge = squareEdge(a);
      placed &&= x < rest.x + rest.w && rest.x < x + card.w && y < rest.y + rest.h && rest.y < y + card.h;
      held &&= edge === "top" ? near(y, rest.y) : edge === "bottom" ? near(y + card.h, rest.y + rest.h)
        : edge === "left" ? near(x, rest.x) : edge === "right" ? near(x + card.w, rest.x + rest.w)
          : x >= work.x && x + card.w <= work.x + work.w && y >= work.y && y + card.h <= work.y + work.h;
    }
    flies &&= s.edge === (squareEdge(a) ?? "none") && s.area.w > EXPANDED_W && s.area.h > 300
      && s.area.x + s.area.w <= PANEL_W && s.area.y + s.area.h <= PANEL_H && sky(s).length > 500;
  }
  check(placed, `${p}: it opens out of the island resting there`);
  check(held, `${p}: and stays on its edge as it grows`);
  check(flies, `${p}: with its light and its fireworks`);
}
// Rust makes a tab as tall as its column, whose middle an end of the side moves.
for (const p of ["left:0", "right:0.4", "right:1"]) {
  const { screen, work } = displays[0], m = { ...METRICS, tabH: 366 };
  const box = (r: { x: number; y: number; w: number; h: number }): LayoutRect => ({ x: r.x, y: r.y, width: r.w, height: r.h });
  const rest = restingRect(p, screen, work, m, RULES_PC), o = panelOrigin(p, screen, work, m, RULES_PC);
  const a = replicaAnchor({
    key: "", position: p, screen: { width: screen.w, height: screen.h }, work: box(work), rest: box(rest),
    panel: box({ ...o, w: PANEL_W, h: PANEL_H }), live: false,
  });
  const at = islandOrigin(a, false, rest.w, rest.h);
  check(near(o.x + at.x, rest.x) && near(o.y + at.y, rest.y), `${p}: a tab with a long column stays where it is too`);
}

console.log("What is counted");
check(recapTiles({ replies: 0, open: 3599 }).length === 0, "nothing answered and less than an hour: no recap");
check(JSON.stringify(recapTiles({ replies: 1, open: 60 })) === '[{"what":"replies","value":1}]', "one answer is worth a tile");
check(JSON.stringify(recapTiles({ replies: 0, open: 3600 })) === '[{"what":"open","value":1}]', "so is one hour, by itself");
check(recapTiles({ replies: 128, open: 214 * 3600 + 3000 }).map((t) => t.value).join() === "128,214", "whole hours, messages first");
check(awake(STEP_S) === STEP_S && awake(STEP_S + 30) > 0 && awake(8 * 3600) === 0 && awake(-50) === 0,
  "a night asleep and a clock put back are not time open");
check(counted(null) === 0 && counted("x") === 0 && counted("-3") === 0 && counted("12") === 12, "whatever is stored, it is a number");

console.log("One streak");
const ray = { at: 1, x: 10, y: 20, vx: 100, vy: 0, gx: 0, gy: 0, drag: 0, life: 2, r: 1, colour: 0 };
check(streak(ray, 0.99) === null && streak(ray, 3) === null, "nothing before its time or after its life");
const half = streak(ray, 2)!;
check(near(half.x, 110) && near(half.fromX, 106.5) && near(half.y, 20) && near(half.opacity, 0.5),
  "a line as long as 35 ms of its way, fading evenly");
// The two solved forms against the steps the preview takes.
for (const q of [{ ...ray, vy: -60, gy: 34, drag: 1.7 }, { ...ray, vy: 40, gy: 80 }]) {
  let { x, y, vx, vy } = q;
  const dt = 1 / 20000;
  for (let i = 0; i < 20000; i++) {
    vx += (q.gx - q.drag * vx) * dt; vy += (q.gy - q.drag * vy) * dt;
    x += vx * dt; y += vy * dt;
  }
  const s = streak(q, 2)!;
  check(near(s.x, x, 0.05) && near(s.y, y, 0.05), `drag ${q.drag}: where stepping through it ends up`);
}

console.log(failures ? `\n${failures} failed` : "\nAll passed");
process.exit(failures ? 1 : 0);
