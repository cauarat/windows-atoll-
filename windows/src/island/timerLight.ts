// The light around the island while a timer runs, and what it is saying —
// port of TimerLight.swift. The arithmetic is core/timerLight.ts; this is the
// state and what is drawn from it.
//
// One of it, like the timer: the outline, the ring on the pause button and the
// one in the closed bar are all drawn from it, so they cannot drift apart.
//
// It costs what it moves. Something changing, or the last ten seconds, is
// drawn at the display's own rate; a long timer moves a fraction of a point at
// a time and is drawn a few times a second, which looks the same; paused, or
// with no timer, nothing is drawn at all.

import { AlarmPlayer } from "../core/alarmPlayer";
import { alarmSound } from "../core/alarmSound";
import { reducedMotion } from "../core/motion";
import { State } from "../core/state";
import { FocusTimer, TIMER_COLOR } from "../core/timer";
import {
  AMBER, BLEED, GAUGE, GREEN, OFF, PARTY, PARTY_SPAN, PARTY_TURN_S, SOLID, THANKS_S, TRACK,
  isDark, lighter, litPart, look, mix, outline, pace, sameAim, seams, sparks, turn, white,
  type Aim, type Island, type Look, type Pace, type Point, type RGB, type State as LightState, type Stroke,
} from "../core/timerLight";
import { h } from "../views/dom";

/** The clock every frame is drawn from, and the timer's own, in seconds. */
const clock = (): number => Date.now() / 1000;

/** One moment of it. */
export interface Frame { look: Look; now: number; still: boolean }

class TimerLightStore {
  /** Whether there is anything to draw. */
  isOn = false;
  /** Fired when that changes: the window makes room for it, and takes it back. */
  onSwitch: ((on: boolean) => void) | null = null;
  /** A Christmas alarm throws sparks from when it starts until it stops, and
   *  the last of them finish their fall. */
  party: { from: number; until: number } | null = null;

  private state: LightState = OFF;
  private pace: Pace = "still";
  private thanked: number | null = null;
  private next: number | null = null;
  private frame: number | null = null;
  private wait: number | null = null;
  private drawers = new Set<(f: Frame) => void>();

  constructor() {
    FocusTimer.subscribe(() => this.sync());
    AlarmPlayer.subscribe(() => this.sync());
    FocusTimer.onAnswered = () => this.thank();
  }

  /** Called with every frame of it there is, and once straight away. */
  draws(fn: (f: Frame) => void): () => void {
    this.drawers.add(fn);
    fn(this.now());
    return () => this.drawers.delete(fn);
  }

  /** Where it is at this moment. */
  now(): Frame {
    const now = clock(), still = reducedMotion();
    return { look: look(this.state, now, { loud: AlarmPlayer.level(now), still }), now, still };
  }

  /** Somebody answered the alarm. */
  private thank() {
    this.thanked = clock();
    this.sync();
  }

  /** Looks at the timer and at the alarm, and says what they say. */
  sync() {
    const aim = this.aim();
    if (aim.is !== "thanking") this.thanked = null;
    if (sameAim(aim, this.state.aim)) return;
    const now = clock();
    this.state = turn(this.state, aim, now, { loud: AlarmPlayer.level(now), still: reducedMotion() });
    if (aim.is === "ringing" && aim.christmas) this.party = { from: now, until: Infinity };
    else if (this.party) this.party = { from: this.party.from, until: Math.min(this.party.until, now) };
    this.plan();
  }

  private aim(): Aim {
    const { playing } = AlarmPlayer;
    if (FocusTimer.alarm) {
      const { christmas } = alarmSound(State.settings.alarmSound);
      return { is: playing?.use === "ring" ? "ringing" : "waiting", christmas };
    }
    const ends = FocusTimer.endsAtEpoch;
    if (ends != null) {
      return { is: "counting", ends: ends / 1000, total: FocusTimer.total, tint: rgbOf(TIMER_COLOR[FocusTimer.kind]) };
    }
    if (FocusTimer.isPaused) return { is: "paused", left: FocusTimer.remaining, total: FocusTimer.total };
    if (playing) return { is: "hearing", christmas: alarmSound(playing.id).christmas };
    if (this.thanked != null && clock() - this.thanked < THANKS_S) return { is: "thanking" };
    return { is: "off" };
  }

  /** How often to draw from here on, and a look back when that changes. */
  private plan() {
    if (this.next != null) window.clearTimeout(this.next);
    this.next = null;
    const now = clock(), still = reducedMotion();
    const { pace: rate, until } = pace(this.state, now, still);
    this.pace = rate;
    this.run();
    const on = rate !== "still" || !isDark(look(this.state, now, { still }));
    if (this.isOn !== on) {
      this.isOn = on;
      this.onSwitch?.(on);
    }
    if (until == null) {
      if (this.state.aim.is === "thanking") this.sync();
      return;
    }
    this.next = window.setTimeout(() => this.plan(), Math.max(0, until - now) * 1000 + 10);
  }

  // ── Frames ──────────────────────────────────────────────────────────────────

  /** One frame now, and the ones after it at whatever rate that is. */
  private run() {
    if (this.wait != null) window.clearTimeout(this.wait);
    this.wait = null;
    this.frame ??= requestAnimationFrame(() => {
      this.frame = null;
      const f = this.now();
      for (const fn of this.drawers) fn(f);
      if (this.pace === "live") this.run();
      else if (this.pace !== "still") this.wait = window.setTimeout(() => this.run(), this.pace * 1000);
    });
  }
}

export const TimerLight = new TimerLightStore();

function rgbOf(hex: string): RGB {
  const v = parseInt(hex.slice(1), 16);
  return [(v >> 16) & 255, (v >> 8) & 255, v & 255];
}

const css = ([r, g, b]: RGB, a = 1): string =>
  `rgba(${Math.round(r)},${Math.round(g)},${Math.round(b)},${Math.round(a * 1000) / 1000})`;

// ── Around the island ─────────────────────────────────────────────────────────

/** The island as it stands this frame, and where it is in its window. */
export interface Place extends Island { x: number; y: number }

/** Sharp enough for a glow, and a quarter of the work on a 4K display. */
const DENSITY = 2;

/**
 * The light itself, behind the island and following its edge.
 *
 * The strokes are the Mac's, blurred by the shadow a canvas gives a line drawn
 * out of sight beside it: a canvas filter does the same and WebKit has none.
 */
export class TimerLightLayer {
  readonly el = h("canvas", { class: "timer-light", "aria-hidden": "true" });

  private readonly ctx = this.el.getContext("2d")!;
  private at: Place | null = null;
  private line: Point[] = [];
  private whole = new Path2D();
  /** The canvas's own corner, in the island's coordinates, and its size. */
  private area = { x: 0, y: 0, w: 0, h: 0 };
  private density = 1;
  /** The light that says something does not change its shape, only how lit it
   *  is: its blurs are kept until the outline is another. */
  private kept = new Map<string, HTMLCanvasElement>();
  /** Two spare canvases, for strokes that go down as one. */
  private spare: HTMLCanvasElement | null = null;
  private tinted: HTMLCanvasElement | null = null;
  /** When the island last moved: it draws this too while it does. */
  private moved = 0;

  constructor() {
    this.el.style.display = "none";
    TimerLight.draws((f) => {
      if (performance.now() - this.moved > 24) this.paint(f);
    });
  }

  /** Where the island is this frame. It is on it at every frame of a spring,
   *  and not at the end of it. */
  place(at: Place) {
    const was = this.at;
    if (was && (Object.keys(at) as (keyof Place)[]).every((k) => was[k] === at[k])) return;
    this.at = at;
    this.line = [];
    if (!TimerLight.isOn) return;
    this.moved = performance.now();
    this.paint(TimerLight.now());
  }

  private paint({ look: lit, now, still }: Frame) {
    const { at, ctx } = this;
    const falling = TimerLight.party && !still ? sparks(this.shape(), now - TimerLight.party.from,
      TimerLight.party.until - TimerLight.party.from) : [];
    if (!at || (isDark(lit) && !falling.length)) {
      this.hide();
      return;
    }
    this.shape();
    this.el.style.display = "";
    this.el.style.left = `${at.x + this.area.x}px`;
    this.el.style.top = `${at.y + this.area.y}px`;
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.clearRect(0, 0, this.el.width, this.el.height);

    if (lit.gauge > 0.002) {
      const layer = this.layer("spare");
      this.stroke(layer, this.whole, TRACK, css(lit.glow));
      const part = litPart(this.line, lit.share);
      if (part.length) {
        const path = pathOf(part);
        GAUGE.forEach((s, n) => this.stroke(layer, path, s, css(n === GAUGE.length - 1 ? lit.core : lit.glow)));
      }
      this.put(layer.canvas, lit.gauge);
    }
    this.solid("amber", lit.amber, AMBER);
    this.solid("green", lit.green, GREEN);
    if (lit.party > 0.002) this.colours(lit.party, now, still);
    this.aim(ctx);
    ctx.fillStyle = "#000";
    for (const s of seams(at)) ctx.fillRect(s.x, s.y, s.width, s.height);
    if (falling.length) {
      this.aim(ctx);
      ctx.globalCompositeOperation = "lighter";
      ctx.lineCap = "round";
      for (const s of falling) {
        ctx.beginPath();
        ctx.moveTo(s.tailX, s.tailY);
        ctx.lineTo(s.x, s.y);
        ctx.lineWidth = s.size * 2;
        ctx.strokeStyle = css(PARTY[s.colour], s.opacity);
        ctx.stroke();
      }
      ctx.globalCompositeOperation = "source-over";
    }
  }

  /** The outline, and a canvas big enough for its glow, in steps: one the size
   *  of the outline would be made again at every frame of an opening. */
  private shape(): Point[] {
    const density = Math.min(DENSITY, window.devicePixelRatio || 1);
    if (!this.at || (this.line.length && density === this.density)) return this.line;
    this.density = density;
    this.line = outline(this.at);
    this.whole = pathOf(this.line);
    this.kept.clear();
    const xs = this.line.map((p) => p.x), ys = this.line.map((p) => p.y);
    const x = Math.floor(Math.min(...xs) - BLEED), y = Math.floor(Math.min(...ys) - BLEED);
    const w = Math.ceil((Math.max(...xs) + BLEED - x) / 64) * 64;
    const hh = Math.ceil((Math.max(...ys) + BLEED - y) / 64) * 64;
    this.area = { x, y, w, h: hh };
    const wide = Math.round(w * density), tall = Math.round(hh * density);
    if (this.el.width !== wide || this.el.height !== tall) {
      this.el.width = wide;
      this.el.height = tall;
      this.el.style.width = `${w}px`;
      this.el.style.height = `${hh}px`;
    }
    return this.line;
  }

  /** Dark: nothing is drawn, and nothing is held for it. */
  private hide() {
    if (this.el.style.display === "none") return;
    this.el.style.display = "none";
    this.kept.clear();
    this.spare = this.tinted = null;
  }

  // ── The two kinds that say something ────────────────────────────────────────

  private solid(name: string, lit: number, palette: readonly RGB[]) {
    if (lit <= 0.002) return;
    const [far, mid, near, line] = palette;
    const glow = this.keep(name, (layer) => {
      [far, mid, mid, near].forEach((c, n) => this.stroke(layer, this.whole, SOLID[n], css(c)));
    });
    const layer = this.layer("spare");
    layer.setTransform(1, 0, 0, 1, 0, 0);
    layer.drawImage(glow, 0, 0);
    this.stroke(layer, this.whole, SOLID[4], css(mix(near, line, white(lit))));
    this.put(layer.canvas, lit);
  }

  /** Every colour, going round. Each blur is kept as a shape, and the colours
   *  are laid through it where they have got to. */
  private colours(lit: number, now: number, still: boolean) {
    const layer = this.layer("spare");
    layer.setTransform(1, 0, 0, 1, 0, 0);
    const turns = now / PARTY_TURN_S;
    const x = still ? 0 : (turns - Math.floor(turns)) * PARTY_SPAN;
    const lay = (name: string, strokes: readonly Stroke[], light: number) => {
      const shape = this.keep(name, (to) => {
        for (const s of strokes) this.stroke(to, this.whole, s, "#000");
      });
      const colour = this.layer("tinted");
      colour.setTransform(1, 0, 0, 1, 0, 0);
      colour.drawImage(shape, 0, 0);
      colour.globalCompositeOperation = "source-in";
      this.aim(colour);
      // A canvas gradient does not repeat: as many turns as it takes, in one.
      const { area } = this;
      const first = Math.floor((area.x - x) / PARTY_SPAN), last = Math.ceil((area.x + area.w - x) / PARTY_SPAN);
      const count = last - first;
      const across = colour.createLinearGradient(x + first * PARTY_SPAN, 0, x + last * PARTY_SPAN, 0);
      const all = PARTY.map((c) => css(lighter(c, light)));
      for (let n = 0; n <= count * all.length; n++) {
        across.addColorStop(n / (count * all.length), all[n % all.length]);
      }
      colour.fillStyle = across;
      colour.fillRect(area.x, area.y, area.w, area.h);
      colour.globalCompositeOperation = "source-over";
      layer.drawImage(colour.canvas, 0, 0);
    };
    lay("party glow", SOLID.slice(0, 3), 0);
    lay("party near", [SOLID[3]], 0.45);
    lay("party line", [SOLID[4]], 0.45 + 0.55 * white(lit));
    this.put(layer.canvas, lit);
  }

  // ── Canvases ────────────────────────────────────────────────────────────────

  /** Several strokes as lit as one. */
  private put(what: HTMLCanvasElement, opacity: number) {
    const { ctx } = this;
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.globalAlpha = Math.min(1, opacity);
    ctx.drawImage(what, 0, 0);
    ctx.globalAlpha = 1;
  }

  private layer(which: "spare" | "tinted"): CanvasRenderingContext2D {
    const canvas = (this[which] ??= document.createElement("canvas"));
    return this.clean(canvas);
  }

  private keep(name: string, draw: (to: CanvasRenderingContext2D) => void): HTMLCanvasElement {
    let canvas = this.kept.get(name);
    if (!canvas) {
      canvas = document.createElement("canvas");
      draw(this.clean(canvas));
      this.kept.set(name, canvas);
    }
    return canvas;
  }

  private clean(canvas: HTMLCanvasElement): CanvasRenderingContext2D {
    const to = canvas.getContext("2d")!;
    if (canvas.width !== this.el.width || canvas.height !== this.el.height) {
      canvas.width = this.el.width;
      canvas.height = this.el.height;
    } else {
      to.setTransform(1, 0, 0, 1, 0, 0);
      to.clearRect(0, 0, canvas.width, canvas.height);
    }
    this.aim(to);
    return to;
  }

  /** The island's coordinates from here on. */
  private aim(to: CanvasRenderingContext2D) {
    const d = this.density;
    to.setTransform(d, 0, 0, d, -this.area.x * d, -this.area.y * d);
  }

  private stroke(to: CanvasRenderingContext2D, path: Path2D, s: Stroke, colour: string) {
    // The line itself is drawn past the left of the canvas, and its shadow is
    // cast back onto it. Shadows are in the canvas's own pixels.
    const d = this.density, away = this.area.w + 2 * BLEED;
    this.aim(to);
    to.save();
    to.translate(-away, 0);
    to.lineWidth = s.width;
    to.lineCap = to.lineJoin = "round";
    to.strokeStyle = "#000";
    to.globalAlpha = s.opacity;
    to.shadowColor = colour;
    to.shadowBlur = 2 * s.blur * d;
    to.shadowOffsetX = away * d;
    to.stroke(path);
    to.restore();
  }
}

function pathOf(line: readonly Point[]): Path2D {
  const path = new Path2D();
  line.forEach((p, n) => (n ? path.lineTo(p.x, p.y) : path.moveTo(p.x, p.y)));
  return path;
}

// ── The ring ──────────────────────────────────────────────────────────────────

const SVG_NS = "http://www.w3.org/2000/svg";

/** The same light as a ring: around the pause button, and in the closed bar. */
export class TimerRing {
  readonly el = document.createElementNS(SVG_NS, "svg");
  /** Behind another card, or closed: it keeps still and costs nothing. */
  private live = true;
  private readonly arc: SVGCircleElement;

  constructor(radius: number, line: number) {
    const box = 2 * radius + line;
    this.el.setAttribute("class", "timer-ring");
    this.el.setAttribute("viewBox", `0 0 ${box} ${box}`);
    this.el.setAttribute("width", String(box));
    this.el.setAttribute("height", String(box));
    this.el.setAttribute("aria-hidden", "true");
    const circle = (opacity: number) => {
      const c = document.createElementNS(SVG_NS, "circle");
      const set = { cx: box / 2, cy: box / 2, r: radius, fill: "none", stroke: "currentColor", "stroke-width": line, opacity };
      for (const [k, v] of Object.entries(set)) c.setAttribute(k, String(v));
      this.el.append(c);
      return c;
    };
    circle(0.28);
    this.arc = circle(1);
    this.arc.setAttribute("pathLength", "1");
    this.arc.setAttribute("stroke-linecap", "round");
    this.arc.setAttribute("transform", `rotate(-90 ${box / 2} ${box / 2})`);
    TimerLight.draws((f) => { if (this.live) this.paint(f.look.share); });
  }

  setLive(live: boolean) {
    if (live && !this.live) this.paint(TimerLight.now().look.share);
    this.live = live;
  }

  private paint(share: number) {
    this.arc.setAttribute("opacity", share < 0.002 ? "0" : "1");
    this.arc.setAttribute("stroke-dasharray", `${Math.round(share * 1e5) / 1e5} 2`);
  }
}
