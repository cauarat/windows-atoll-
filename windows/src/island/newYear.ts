// The turn of the year on the island: ten numbers, the wish, the recap, and
// fireworks round the card — port of NewYear.swift. The arithmetic is core/newYear.ts.
//
// One timer, set for ten seconds before the turn, and nothing at all once both
// turns are behind. What is drawn is worked out from the time alone, so between
// the two there is nothing to keep up to date.
//
// Light and fireworks are drawn in the window the open island is already in,
// behind the island, on two canvases the pointer goes through. What the window
// takes the mouse over (`clickRect` in island.ts) knows nothing of them.

import { Bridge, IS_TAURI } from "../core/bridge";
import { EXPANDED_W, PANEL_H, PANEL_W } from "../core/layout";
import { reducedMotion } from "../core/motion";
import type { Tile } from "../core/recap";
import { Recap } from "../core/recapStore";
import type { YearOn } from "../core/replica";
import { State } from "../core/state";
import { WhatsNew } from "../core/whatsNew";
import {
  ANSWER_S, BREATH_S, CARD_H, GILT, GILT_SPEED, GROW_S, MOMENTS, OPENING_S, RECAP_H, RECHECK_S, RETRY_S,
  RETRY_TOURED_S, SETTLE_S, TIPS, cutFade, ease, endOf, goneAt, lamps, lightLine, litEnds, mayOpen, plan, seasonOpen, shownKey, sky, streak,
  trimmed, turned, windows,
  type Box, type Busy, type Lamp, type Line, type Moment, type Particle, type Show, type Stage, type Window as Turn,
} from "../core/newYear";
import {
  BLEED, GAUGE, GOLD_CORE, PARTY, PARTY_SPAN, PARTY_TURN_S, SOLID, lighter, part, seams,
  type RGB, type Stroke,
} from "../core/timerLight";
import type { Place } from "./timerLight";
import { h } from "../views/dom";

const clock = (): number => Date.now() / 1000;
/** The copies keep their room this long after it is over, for one that is still folding. */
const COPIES_FOLD_MS = 600;

/** What the show asks of the island. */
export interface NewYearHost {
  busy(): Busy;
  /** The card is on screen, open. */
  isUp(): boolean;
  open(): void;
  /** It has been up for its time, or was taken away before. */
  over(): void;
  /** Where the card is, and where it will be once it has grown to `grown`. */
  stage(grown: number | null): Stage;
}

class NewYearStore {
  /** The showing on now, or the last one while its card is still open. */
  show: Show | null = null;
  /** Something of it is moving: the window keeps its room, and frames are drawn. */
  isMoving = false;
  particles: Particle[] = [];
  /** What the card tells after the wish, as it was when the card opened. */
  recap: { tiles: Tile[]; since: Date } = { tiles: [], since: new Date() };
  /** The card this frame, which what is on it is drawn to — island.ts. */
  size = { w: EXPANDED_W, h: CARD_H };
  /** Fired when that changes. */
  onSwitch: ((on: boolean) => void) | null = null;
  /** Draws the frames of it. */
  drawer: (() => void) | null = null;

  private host: NewYearHost | null = null;
  private moment: Moment | null = null;
  private timer: number | null = null;
  /** Nothing is said before this: the app has only just started. */
  private settled = 0;
  /** A made-up turn, for looking at it on any day. Shown however often. */
  private made: Turn | null = null;
  private seenNow = new Set<Moment>();
  /** The walkthrough of what is new has just ended: this is the end of it. */
  private toured = false;
  /** The recap is on the card, or on its way. */
  private grown = false;
  /** The copies are about to be told that it is over. */
  private leaving: number | null = null;

  /** What the card takes on top of its height, for the recap. */
  get extraHeight(): number {
    return this.grown ? RECAP_H - CARD_H : 0;
  }

  start(host: NewYearHost) {
    if (this.host) return;
    this.host = host;
    this.settled = clock() + SETTLE_S;
    // Whatever a page before this one had on, nobody would end it now.
    void Bridge.yearShow(null);
    // `?new-year=<seconds>` in a plain browser, `newYearIn` in local storage in
    // the app: the year turns that long after the launch, whatever the date.
    // Below zero it is already behind. Never in a build that ships.
    if (import.meta.env.DEV) {
      const asked = IS_TAURI ? read("newYearIn") : new URLSearchParams(location.search).get("new-year");
      const away = asked == null || asked === "" ? NaN : Number(asked);
      if (Number.isFinite(away)) this.made = { moment: "together", at: clock() + away, until: clock() + away + 3600 };
    }
    WhatsNew.onAnswer = () => this.newsAnswered();
    document.addEventListener("visibilitychange", () => this.look());
    this.look();
  }

  /** The card is not folded by a pointer that leaves before the end. */
  get holdsCard(): boolean {
    return this.isMoving && this.show?.cut == null && this.left > 0;
  }

  /** Seconds since the card opened. */
  get age(): number {
    return this.show ? clock() - this.show.opened : Infinity;
  }

  /** Seconds the card still has. */
  get left(): number {
    return this.show ? endOf(this.show) - clock() : 0;
  }

  /** It plays right after the walkthrough, if there is one. */
  get followsTour(): boolean {
    return this.host != null && State.settings.newYearShow && seasonOpen(clock());
  }

  /** The walkthrough of what is new is over, and somebody was there for it. */
  tourOver() {
    if (!this.followsTour) return;
    this.toured = true;
    this.settled = Math.max(this.settled, clock() + BREATH_S);
    this.look();
  }

  /** The card that offers the walkthrough has its answer, which a greeting waits
   *  for. A moment later: the answer may have been to begin it. */
  private newsAnswered() {
    this.settled = Math.max(this.settled, clock() + ANSWER_S);
    this.look();
  }

  /** Looks at the clock, and does what it is time for or sets the timer. */
  look() {
    if (this.isMoving) return;
    this.arm(null);
    const now = clock();
    if (!this.host || !State.settings.newYearShow || (!this.made && !seasonOpen(now))) return;
    // What is new comes first, and the greeting at the end of it.
    const seen = WhatsNew.awaiting ? new Set<Moment>([...this.seen, "together"]) : this.seen;
    const next = plan(now, this.made ? [this.made] : windows(), seen, this.toured);
    if (next.is === "wait") this.arm(next.until - now);
    else if (next.is === "count") {
      if (!this.open(next.moment, next.turn)) this.arm(0.5);
    } else if (next.is === "greet") {
      if (now < this.settled) this.arm(this.settled - now);
      else if (!this.open(next.moment, null, true)) this.arm(this.toured ? RETRY_TOURED_S : RETRY_S);
    }
  }

  /** The island opened, folded, or put another card up. */
  check() {
    const { show, moment, host } = this;
    if (!this.isMoving || !show || show.cut != null || !moment || !host || host.isUp()) return;
    const now = clock();
    if (now >= endOf(show) - 0.2) return;
    show.cut = now;
    this.tell(now);
    // Closed by hand, that was the answer. Taken by another card before the
    // turn, the wish is still to come.
    if (State.mode !== "expanded") this.mark(moment);
    host.over();
    this.next();
  }

  /** In the hand, there is nothing round the island. */
  picked() {
    if (!this.isMoving || !this.show) return;
    if (this.moment) this.mark(this.moment);
    this.tell(this.show.cut ?? clock());
    this.finish();
  }

  /** The island is on another display, or somewhere else on this one: what has
   *  not flown yet flies there. */
  restage() {
    if (this.isMoving && this.show && this.host) this.throwFrom((grown) => this.host!.stage(grown));
  }

  // ── The copies on the other displays ────────────────────────────────────────

  /** Tells them what is on, and when it was cut short. */
  private tell(cut: number | null = null) {
    if (!this.show) return;
    const { tiles, since } = this.recap;
    void Bridge.yearShow({ show: { ...this.show, cut }, recap: { tiles, since: since.getTime() } });
  }

  /** On a copy's own page: the showing it was told of, on the stage it has. */
  mirror({ show, recap }: YearOn, stage: (grown: number | null) => Stage, seed: number) {
    // The same one, cut short: what is on the card stays on it.
    if (this.show?.opened === show.opened) Object.assign(this.show, show);
    else this.show = { ...show };
    this.recap = { tiles: recap.tiles, since: new Date(recap.since) };
    this.isMoving = true;
    this.throwFrom(stage, seed);
    this.drawer?.();
  }

  /** And it is over there. */
  still() {
    this.isMoving = false;
    this.particles = [];
    this.drawer?.();
  }

  private throwFrom(stage: (grown: number | null) => Stage, seed?: number) {
    this.particles = reducedMotion() ? [] : sky(stage(this.show?.grows ? RECAP_H : null), seed);
  }

  private arm(seconds: number | null) {
    if (this.timer != null) window.clearTimeout(this.timer);
    this.timer = seconds == null ? null
      : window.setTimeout(() => this.look(), Math.max(0, Math.min(seconds, RECHECK_S)) * 1000 + 5);
  }

  /** Puts the card up, `turn` null for a year that has already turned. False
   *  when the island has something better to do. `waits`: it can come later, and
   *  takes no other card's place. */
  private open(moment: Moment, turn: number | null, waits = false): boolean {
    const host = this.host!;
    if (!mayOpen(host.busy(), !waits)) return false;
    const now = clock();
    this.moment = moment;
    this.recap = { tiles: Recap.tiles(), since: Recap.since };
    this.grown = false;
    this.show = {
      opened: now, turn: turn ?? now + OPENING_S, counts: turn != null, grows: this.recap.tiles.length > 0, cut: null,
    };
    this.isMoving = true;
    host.open();
    if (!host.isUp()) {
      this.show = null;
      this.isMoving = false;
      return false;
    }
    this.restage();
    if (this.leaving != null) window.clearTimeout(this.leaving);
    this.leaving = null;
    this.tell();
    this.onSwitch?.(true);
    this.drawer?.();
    this.next();
    return true;
  }

  /** To the turn, to the recap, to the end of the card, then to the end of the light. */
  private next() {
    const { show, moment } = this;
    if (!show || !this.isMoving) return;
    const now = clock();
    if (show.cut == null && moment && turned(show, now)) this.mark(moment);
    if (now >= goneAt(show)) return this.finish();
    const up = show.cut == null, grows = show.turn + GROW_S;
    if (up && show.grows && !this.grown && now >= grows) {
      this.grown = true;
      State.notify();
    }
    if (up && now >= endOf(show)) this.host?.over();
    const until = !up ? goneAt(show)
      : [show.turn, ...(show.grows ? [grows] : []), endOf(show), goneAt(show)].find((at) => at > now)!;
    if (this.timer != null) window.clearTimeout(this.timer);
    this.timer = window.setTimeout(() => this.next(), Math.max(0, until - now) * 1000 + 20);
  }

  private finish() {
    this.isMoving = false;
    this.particles = [];
    if (!this.host?.isUp()) this.show = null;
    this.leaving = window.setTimeout(() => {
      this.leaving = null;
      void Bridge.yearShow(null);
    }, COPIES_FOLD_MS);
    this.drawer?.();
    this.onSwitch?.(false);
    this.look();
  }

  private get seen(): Set<Moment> {
    if (this.made) return this.seenNow;
    // Both: written down, or seen in this run by a page that may not write.
    return new Set(MOMENTS.filter((m) => this.seenNow.has(m) || read(shownKey(m)) != null));
  }

  private mark(moment: Moment) {
    this.toured = false;
    if (this.seenNow.has(moment)) return;
    this.seenNow.add(moment);
    if (this.made) return;
    try {
      localStorage.setItem(shownKey(moment), "1");
    } catch {
      // It is remembered until the app closes.
    }
  }
}

function read(key: string): string | null {
  try {
    return localStorage.getItem(key);
  } catch {
    return null;
  }
}

export const NewYear = new NewYearStore();

// ── Around the island ─────────────────────────────────────────────────────────

/** Glows and sparks: more than this is not seen, and is paid for on 4K. */
const DENSITY = 1.5;
/** Where the window ends and the display does not, it all fades out first. The
 *  light is whole again by the card, however near that is. */
const FADE_LIGHT = 60, FADE_SKY = 48;

const css = ([r, g, b]: RGB, a = 1): string => `rgba(${Math.round(r)},${Math.round(g)},${Math.round(b)},${a.toFixed(3)})`;

type Ctx = CanvasRenderingContext2D;

export class NewYearLayer {
  /** Behind the island, the fireworks behind the light. */
  readonly sky = h("canvas", { class: "timer-light", "aria-hidden": "true" });
  readonly el = h("canvas", { class: "timer-light", "aria-hidden": "true" });

  private readonly skyCtx = this.sky.getContext("2d")!;
  private readonly ctx = this.el.getContext("2d")!;
  private at: Place | null = null;
  /** What of the window is on the display, in the window's own space. */
  private area: Box = { x: 0, y: 0, w: PANEL_W, h: PANEL_H };
  private drawn: Place | null = null;
  private line: Line = { points: [], middle: 0.5, closed: false };
  /** The light canvas, in the window. */
  private box: Box = { x: 0, y: 0, w: 0, h: 0 };
  private density = 1;
  private frame: number | null = null;

  constructor() {
    this.hide();
    NewYear.drawer = () => this.run();
  }

  /** Where the island is this frame, and what of its window is on the display. */
  place(at: Place, area: () => Box) {
    this.at = at;
    if (NewYear.isMoving) this.area = area();
  }

  private run() {
    this.frame ??= requestAnimationFrame(() => {
      this.frame = null;
      if (this.draw()) this.run();
    });
  }

  /** One frame of it. False, and nothing left on screen, when it is not on. */
  draw(): boolean {
    if (!NewYear.isMoving || !NewYear.show || !this.at) {
      this.hide();
      return false;
    }
    this.paint(NewYear.show, clock());
    return true;
  }

  /** Nothing is drawn, and nothing is held for it. */
  private hide() {
    this.sky.style.display = this.el.style.display = "none";
    this.sky.width = this.sky.height = this.el.width = this.el.height = 0;
    this.spares.clear();
    this.masks.clear();
    this.drawn = null;
  }

  private paint(show: Show, now: number) {
    const still = reducedMotion();
    this.density = Math.min(DENSITY, window.devicePixelRatio || 1);
    this.paintLight(show, now, still);
    if (still || !NewYear.particles.length || !turned(show, now)) {
      this.sky.style.display = "none";
      return;
    }
    const { skyCtx: c, density: d } = this;
    size(this.sky, { x: 0, y: 0, w: PANEL_W, h: PANEL_H }, d);
    c.setTransform(d, 0, 0, d, 0, 0);
    c.clearRect(0, 0, PANEL_W, PANEL_H);
    c.globalCompositeOperation = "lighter";
    c.lineCap = "round";
    // Taken away, they go out with the light.
    const lit = cutFade(show, now);
    for (const p of NewYear.particles) {
      if (p.at > now - show.turn) break;
      const s = streak(p, now - show.turn);
      if (!s) continue;
      c.strokeStyle = css(p.colour < 0 ? [255, 255, 255] : PARTY[p.colour], s.opacity * lit);
      c.lineWidth = p.r * 2;
      c.beginPath();
      c.moveTo(s.fromX, s.fromY);
      c.lineTo(s.x, s.y);
      c.stroke();
    }
    this.fade(c, { x: 0, y: 0, w: PANEL_W, h: PANEL_H }, FADE_SKY);
  }

  // ── The light ───────────────────────────────────────────────────────────────

  /** The gold over the colours, each as long and as lit as `lamps` has it. */
  private paintLight(show: Show, now: number, still: boolean) {
    const { gold, party } = lamps(show, now, still);
    if (Math.max(gold.opacity, party.opacity) <= 0.002) {
      this.el.style.display = "none";
      return;
    }
    this.shape();
    const { ctx, box, at } = this, place = at!;
    this.clean(ctx);
    this.lay(party, () => {
      const run = still ? 0 : (now / PARTY_TURN_S) * PARTY_SPAN;
      const all = this.tint("party", "glow", SOLID.slice(0, 3), party.share, PARTY, run);
      const near = this.tint("near", "near", SOLID.slice(3, 4), party.share, PARTY.map((c) => lighter(c, 0.45)), run, 2);
      this.put(all, near.canvas);
      return this.tips(all, party.share, [255, 255, 255]);
    });
    this.lay(gold, () => {
      const run = still ? 0 : now * GILT_SPEED;
      return this.tips(this.tint("gold", "gilt", GAUGE.slice(0, 2), gold.share, GILT, run), gold.share, GOLD_CORE);
    });
    this.fade(ctx, box, FADE_LIGHT, place);
    this.aim(ctx);
    ctx.fillStyle = "#000";
    for (const s of seams(place)) ctx.fillRect(place.x + s.x, place.y + s.y, s.width, s.height);
  }

  /** One light, whole, at its own strength. */
  private lay({ opacity }: Lamp, draw: () => Ctx) {
    if (opacity <= 0.002) return;
    const { canvas } = draw();
    this.ctx.globalAlpha = opacity;
    this.put(this.ctx, canvas);
    this.ctx.globalAlpha = 1;
  }

  /** The glow of a light, in colours that run along the line. */
  private tint(name: string, mask: string, strokes: readonly Stroke[], share: number, colours: readonly RGB[], run: number, shorter = 0): Ctx {
    const { box } = this, c = this.spare(name);
    this.put(c, this.mask(mask, strokes, trimmed(share, shorter)));
    this.aim(c);
    const down = this.at!.edge === "left" || this.at!.edge === "right";
    const from = down ? box.y : box.x, to = from + (down ? box.h : box.w), x = run % PARTY_SPAN;
    // A canvas gradient does not repeat: as many turns as it takes, in one.
    const first = Math.floor((from - x) / PARTY_SPAN), last = Math.ceil((to - x) / PARTY_SPAN);
    const a = x + first * PARTY_SPAN, b = x + last * PARTY_SPAN;
    const across = down ? c.createLinearGradient(0, a, 0, b) : c.createLinearGradient(a, 0, b, 0);
    const count = (last - first) * colours.length;
    for (let n = 0; n <= count; n++) across.addColorStop(n / count, css(colours[n % colours.length]));
    c.globalCompositeOperation = "source-in";
    c.fillStyle = across;
    c.fillRect(box.x, box.y, box.w, box.h);
    c.globalCompositeOperation = "source-over";
    return c;
  }

  /** The line itself, thinner and thinner towards its ends. */
  private tips(c: Ctx, share: number, colour: RGB): Ctx {
    this.aim(c);
    c.lineCap = c.lineJoin = "round";
    c.strokeStyle = css(colour);
    for (const tip of TIPS) {
      const path = this.trace(trimmed(share, tip.shorter));
      if (!path) continue;
      c.globalAlpha = tip.opacity;
      c.lineWidth = tip.width;
      c.stroke(path);
    }
    c.globalAlpha = 1;
    return c;
  }

  /** `share` of the line, round the middle of the card. */
  private trace(share: number): Path2D | null {
    const { points, middle, closed } = this.line, whole = share >= 0.999;
    const line = whole ? points : part(points, ...litEnds(middle, share));
    if (share < 0.003 || line.length < 2) return null;
    const path = new Path2D();
    line.forEach((p, n) => (n ? path.lineTo(p.x, p.y) : path.moveTo(p.x, p.y)));
    // Its two ends have met: no seam where they did.
    if (whole && closed) path.closePath();
    return path;
  }

  /** The line, and a canvas as big as its glow, no further than the window. */
  private shape() {
    const at = this.at!, was = this.drawn;
    this.el.style.display = "";
    if (was && (Object.keys(at) as (keyof Place)[]).every((k) => was[k] === at[k])
        && this.el.width === Math.round(this.box.w * this.density)) return;
    this.drawn = { ...at };
    this.masks.forEach((m) => (m.share = -1));
    this.line = lightLine(at, { x: -at.x, y: -at.y, w: PANEL_W, h: PANEL_H });
    const points = this.line.points = this.line.points.map((p) => ({ x: p.x + at.x, y: p.y + at.y }));
    // In steps: a canvas the size of the outline would be made again at every
    // frame of an opening.
    const step = (v: number, up: boolean) => (up ? Math.ceil(v / 64) : Math.floor(v / 64)) * 64;
    const xs = points.map((p) => p.x), ys = points.map((p) => p.y);
    const x = Math.max(0, step(Math.min(...xs) - BLEED, false)), y = Math.max(0, step(Math.min(...ys) - BLEED, false));
    this.box = {
      x, y, w: Math.max(1, Math.min(PANEL_W, step(Math.max(...xs) + BLEED, true)) - x),
      h: Math.max(1, Math.min(PANEL_H, step(Math.max(...ys) + BLEED, true)) - y),
    };
    size(this.el, this.box, this.density);
  }

  // ── Canvases ────────────────────────────────────────────────────────────────

  /** Out before the window ends, on the sides where the display goes on. Not
   *  over `whole`, if there is something that has to be seen all of. */
  private fade(c: Ctx, box: Box, over: number, whole?: Place) {
    const { area } = this;
    const room = (free: number) => (whole ? Math.min(over, Math.max(1, free)) : over);
    const left = room(whole?.x ?? 0), top = room(whole?.y ?? 0);
    const right = room(whole ? PANEL_W - whole.x - whole.width : 0);
    const foot = room(whole ? PANEL_H - whole.y - whole.height : 0);
    const sides: [boolean, number, number, number, number][] = [
      [area.x < -1, 0, 0, left, 0], [area.x + area.w > PANEL_W + 1, PANEL_W, 0, PANEL_W - right, 0],
      [area.y < -1, 0, 0, 0, top], [area.y + area.h > PANEL_H + 1, 0, PANEL_H, 0, PANEL_H - foot],
    ];
    for (const [on, x0, y0, x1, y1] of sides) {
      if (!on) continue;
      const g = c.createLinearGradient(x0, y0, x1, y1);
      for (let n = 0; n <= 8; n++) g.addColorStop(n / 8, `rgba(0,0,0,${ease(n / 8).toFixed(3)})`);
      c.globalCompositeOperation = "destination-in";
      c.fillStyle = g;
      const d = this.density;
      c.setTransform(d, 0, 0, d, -box.x * d, -box.y * d);
      c.fillRect(box.x, box.y, box.w, box.h);
    }
    c.globalCompositeOperation = "source-over";
  }

  private put(to: Ctx, what: HTMLCanvasElement) {
    to.setTransform(1, 0, 0, 1, 0, 0);
    to.drawImage(what, 0, 0);
  }

  private spares = new Map<string, HTMLCanvasElement>();
  private spare(name: string): Ctx {
    let canvas = this.spares.get(name);
    if (!canvas) this.spares.set(name, (canvas = document.createElement("canvas")));
    return this.clean(canvas.getContext("2d")!);
  }

  /** The blurred strokes, kept for as long as the light keeps its length. */
  private masks = new Map<string, { share: number; canvas: HTMLCanvasElement }>();
  private mask(name: string, strokes: readonly Stroke[], share: number): HTMLCanvasElement {
    let mask = this.masks.get(name);
    if (!mask) this.masks.set(name, (mask = { share: -1, canvas: document.createElement("canvas") }));
    if (mask.share !== share) {
      mask.share = share;
      const c = this.clean(mask.canvas.getContext("2d")!), path = this.trace(share);
      if (path) strokes.forEach((s) => this.stroke(c, s, path));
    }
    return mask.canvas;
  }

  private clean(to: Ctx): Ctx {
    const { canvas } = to;
    if (canvas.width !== this.el.width || canvas.height !== this.el.height) {
      canvas.width = this.el.width;
      canvas.height = this.el.height;
    }
    to.setTransform(1, 0, 0, 1, 0, 0);
    to.clearRect(0, 0, canvas.width, canvas.height);
    this.aim(to);
    return to;
  }

  /** The window's coordinates from here on. */
  private aim(to: Ctx) {
    const d = this.density;
    to.setTransform(d, 0, 0, d, -this.box.x * d, -this.box.y * d);
  }

  /** Blurred by the shadow of a line drawn out of sight beside the canvas, as
   *  the timer's light is: WebKit has no canvas filter. */
  private stroke(to: Ctx, s: Stroke, path: Path2D) {
    const d = this.density, away = PANEL_W + 4 * BLEED;
    this.aim(to);
    to.save();
    to.translate(-away, 0);
    to.lineWidth = s.width;
    to.lineCap = to.lineJoin = "round";
    to.strokeStyle = "#000";
    to.globalAlpha = s.opacity;
    to.shadowColor = "#000";
    to.shadowBlur = 2 * s.blur * d;
    to.shadowOffsetX = away * d;
    to.stroke(path);
    to.restore();
  }
}

function size(el: HTMLCanvasElement, box: Box, density: number) {
  const w = Math.round(box.w * density), tall = Math.round(box.h * density);
  if (el.width !== w || el.height !== tall) {
    el.width = w;
    el.height = tall;
  }
  Object.assign(el.style, { display: "", left: `${box.x}px`, top: `${box.y}px`, width: `${box.w}px`, height: `${box.h}px` });
}
