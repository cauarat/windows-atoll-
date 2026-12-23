// Everything of Jarvis's the engine does not already know how to draw — port of
// JarvisHeadset.swift, called from the engine's `draw` at the three depths it
// has: behind the body, under a hat, and in front of all of it.
//
// The headset is one solid object. Every point of it lives in the head's own
// space and is turned by the same yaw and pitch as the eyes, then projected, so
// the band, the cups and the microphone can never drift apart. What ends up
// round the back is drawn before the body, and the body covers it.
//
// Only types come from the engine: it imports this file.

import type { BotEngine, EyeSlot } from "./engine";
import { wearsHeadset, type JarvisLook } from "./jarvisLook";
import { anchorRadius } from "./shape";

type Ctx = CanvasRenderingContext2D;
type P2 = readonly [number, number];
interface P3 { x: number; y: number; z: number }

interface Headset {
  yaw: number;
  pitch: number;
  R: number;
  rx: number;
  ry: number;
  /** How far out the body reaches in a direction, in px. */
  outline: (angle: number) => number;
  light: string;
  small: boolean;
  christmas: boolean;
  spin: number;
  beat: number;
}

const TAU = Math.PI * 2;

// ── Colours ───────────────────────────────────────────────────────────────────

interface Palette {
  edge: string;
  band: string;
  pad: string;
  hi: string;
  shell: readonly string[];
  cushion: readonly string[];
  cap: string;
}

const GRAY: Palette = {
  edge: "#565C67", band: "#C6CBD4", pad: "#828995", hi: "rgba(255,255,255,0.75)",
  shell: ["#F1F3F7", "#C3C8D1", "#8B919D"], cushion: ["#4A505B", "#23272E"], cap: "#1B1E24",
};
const RED: Palette = {
  edge: "#7E1526", band: "#FFFFFF", pad: "#D9DEE6", hi: "rgba(255,255,255,0.8)",
  shell: ["#F0586B", "#D22F45", "#8F1B2D"], cushion: ["#FFFFFF", "#CBD5E2"], cap: "#4F0D19",
};
const STRIPE = "#D22F45";

const white = (a: number) => `rgba(255,255,255,${a})`;

/** `#rrggbb` at an opacity. */
export function tint(hex: string, a: number): string {
  const v = parseInt(hex.slice(1), 16);
  return `rgba(${(v >> 16) & 255},${(v >> 8) & 255},${v & 255},${a})`;
}

// ── Space ─────────────────────────────────────────────────────────────────────

/** Head space (x right, y up, z towards you) to the screen, y down. */
function turn(s: Headset, x: number, y: number, z: number): P3 {
  const cp = Math.cos(s.pitch), sp = Math.sin(s.pitch), cy = Math.cos(s.yaw), sy = Math.sin(s.yaw);
  const y1 = y * cp + z * sp, z1 = z * cp - y * sp;
  return { x: x * cy + z1 * sy, y: -y1, z: z1 * cy - x * sy };
}

function smooth(t: number): number {
  const u = Math.min(Math.max(t, 0), 1);
  return u * u * (3 - 2 * u);
}

/**
 * The body turns its face and not its outline. A part that goes just behind
 * the edge is held against it, or the head would swallow half the headset.
 */
function hug(s: Headset, p: P3, out: number): P3 {
  if (p.z >= 0) return p;
  const r = Math.hypot(p.x, p.y), want = s.outline(Math.atan2(p.y, p.x)) + out;
  if (r >= want || r < 1e-4) return p;
  // Eased in with depth too: a part that only just turns away must not jump.
  const k = 1 + (want / r - 1) * smooth((r / want - 0.5) / 0.4) * smooth(-p.z / (s.R * 0.22));
  return { x: p.x * k, y: p.y * k, z: p.z };
}

function hull(all: P2[]): P2[] {
  const pts = [...all].sort((a, b) => a[0] - b[0] || a[1] - b[1]);
  const half = (run: P2[]) => {
    const h: P2[] = [];
    for (const p of run) {
      while (h.length > 1) {
        const a = h[h.length - 2], b = h[h.length - 1];
        if ((b[0] - a[0]) * (p[1] - a[1]) - (b[1] - a[1]) * (p[0] - a[0]) > 0) break;
        h.pop();
      }
      h.push(p);
    }
    h.pop();
    return h;
  };
  return [...half(pts), ...half([...pts].reverse())];
}

function line(pts: readonly P2[]): Path2D {
  const p = new Path2D();
  pts.forEach(([x, y], i) => (i ? p.lineTo(x, y) : p.moveTo(x, y)));
  return p;
}

function polygon(pts: readonly P2[]): Path2D {
  const p = line(pts);
  p.closePath();
  return p;
}

function disc(x: number, y: number, r: number): Path2D {
  const p = new Path2D();
  p.arc(x, y, r, 0, TAU);
  return p;
}

function box(x: number, y: number, w: number, h: number, r: number): Path2D {
  const p = new Path2D();
  p.roundRect(x, y, w, h, r);
  return p;
}

function fill(x: Ctx, path: Path2D, paint: string | CanvasGradient) {
  x.fillStyle = paint;
  x.fill(path);
}

function stroke(x: Ctx, path: Path2D, color: string, width: number, cap: CanvasLineCap = "butt", join: CanvasLineJoin = "miter") {
  x.strokeStyle = color;
  x.lineWidth = width;
  x.lineCap = cap;
  x.lineJoin = join;
  x.stroke(path);
}

let sheet: CanvasRenderingContext2D | null = null;

/**
 * `draw` through `clip`, in one layer. Stroke by stroke, the soft edge of the
 * clip would let an outline show through as a hairline.
 */
function layered(x: Ctx, clip: Path2D, draw: (layer: Ctx) => void) {
  const { width, height } = x.canvas;
  sheet ??= document.createElement("canvas").getContext("2d");
  if (!sheet || !width || !height) return;
  // Shared by every Jarvis on screen, so it only ever grows.
  const { canvas } = sheet;
  if (canvas.width < width) canvas.width = width;
  if (canvas.height < height) canvas.height = height;
  sheet.setTransform(1, 0, 0, 1, 0, 0);
  sheet.clearRect(0, 0, width, height);
  sheet.setTransform(x.getTransform());
  draw(sheet);
  x.save();
  x.clip(clip);
  x.setTransform(1, 0, 0, 1, 0, 0);
  x.drawImage(canvas, 0, 0, width, height, 0, 0, width, height);
  x.restore();
}

// ── Long parts: the band and the microphone's arm ─────────────────────────────

/** Takes the corners out of a run of points; its two ends stay put. */
function relax(pts: P3[], times: number) {
  for (let n = 0; n < times; n++) {
    const was = [...pts];
    for (let i = 1; i < pts.length - 1; i++) {
      const a = was[i - 1], b = was[i], c = was[i + 1];
      pts[i] = { x: (a.x + 2 * b.x + c.x) / 4, y: (a.y + 2 * b.y + c.y) / 4, z: b.z };
    }
  }
}

/**
 * The stretch of a part that faces you, as a shape to clip to.
 *
 * A long part is drawn whole behind the head and then whole again through
 * this, so the place where it goes round has no end, no cap and no outline:
 * there is no seam.
 */
function nearSide(pts: readonly P3[], half: number): Path2D {
  const clip = new Path2D();
  const near = (i: number) => pts[i].z >= -1e-6;
  const cut = (i: number, j: number): P3 => {
    const a = pts[i], b = pts[j], t = a.z / (a.z - b.z);
    return { x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t, z: 0 };
  };
  let run: P3[] = [];
  // A real end keeps its round tip; a cut is square.
  let opens = false;
  const flush = (closes: boolean) => {
    const end = run.length - 1;
    if (end > 0) {
      const left: P2[] = [], right: P2[] = [];
      run.forEach((p, i) => {
        const a = run[Math.max(0, i - 1)], b = run[Math.min(end, i + 1)];
        const d = Math.hypot(b.x - a.x, b.y - a.y) || 1;
        const tx = (b.x - a.x) / d, ty = (b.y - a.y) / d;
        const e = i === 0 && opens ? -half : i === end && closes ? half : 0;
        left.push([p.x + tx * e - ty * half, p.y + ty * e + tx * half]);
        right.push([p.x + tx * e + ty * half, p.y + ty * e - tx * half]);
      });
      clip.addPath(polygon([...left, ...right.reverse()]));
    }
    run = [];
  };
  for (let i = 0; i < pts.length; i++) {
    const was = i > 0 && near(i - 1);
    if (near(i)) {
      if (!run.length) opens = i === 0;
      if (i > 0 && !was) run.push(cut(i - 1, i));
      run.push(pts[i]);
    } else if (was) {
      run.push(cut(i - 1, i));
      flush(false);
    }
  }
  flush(true);
  return clip;
}

const trace = (pts: readonly P3[], from: number, to: number, dy = 0): Path2D =>
  line(pts.slice(from, to + 1).map((p) => [p.x, p.y + dy] as const));

// ── The band ──────────────────────────────────────────────────────────────────

function drawBand(x: Ctx, s: Headset, front: boolean) {
  const n = 72, w = s.R * 0.1 * (s.small ? 1.5 : 1), off = w * 0.5;
  const pts = Array.from({ length: n + 1 }, (_, i) => {
    const a = Math.PI * i / n, ca = Math.cos(a), sa = Math.sin(a);
    const r = s.outline(-a) + off + s.R * 0.035 * sa;
    return hug(s, turn(s, ca * r, sa * r, 0), off);
  });
  relax(pts, 6);
  if (front) layered(x, nearSide(pts, w * 2), (layer) => strokeBand(layer, s, pts, w));
  else strokeBand(x, s, pts, w);
}

function strokeBand(x: Ctx, s: Headset, pts: readonly P3[], w: number) {
  const n = pts.length - 1, c = s.christmas ? RED : GRAY;
  const run = (from: number, to: number, dy: number, color: string, width: number) =>
    stroke(x, trace(pts, from, to, dy), color, width, "round", "round");
  /** Candy cane, the same on both sides of the middle. */
  const stripes = (from: number, to: number, dy: number, width: number) => {
    for (let i = 2; i < n; i += 8) {
      const a = Math.max(i, from), b = Math.min(i + 4, to);
      if (b > a) stroke(x, trace(pts, a, b, dy), STRIPE, width, "butt", "round");
    }
  };

  if (s.small) {
    run(0, n, 0, c.band, Math.max(w, 1.1));
    if (s.christmas) stripes(0, n, 0, Math.max(w, 1.1));
    return;
  }
  const a0 = Math.round(n * 0.2), a1 = n - a0;
  run(0, n, 0, c.edge, w);
  run(0, n, 0, c.band, w * 0.72);
  if (s.christmas) {
    stripes(0, a0, 0, w * 0.74);
    stripes(a1, n, 0, w * 0.74);
  }
  // The padded crown: a thicker shell with its cushion underneath.
  run(a0, a1, 0, c.edge, w * 1.62);
  run(a0, a1, w * 0.16, c.pad, w * 1.2);
  run(a0, a1, -w * 0.14, c.band, w * 1.02);
  if (s.christmas) stripes(a0, a1, -w * 0.14, w * 1.04);
  run(a0 + 3, a1 - 3, -w * 0.38, c.hi, w * 0.2);
}

// ── The cups ──────────────────────────────────────────────────────────────────

/** Outward distance and radius along the cup's axis, in R: it is a lathe. */
const CUSHION: readonly P2[] = [[-0.02, 0.27], [0.03, 0.315], [0.09, 0.32], [0.125, 0.285]];
const SHELL: readonly P2[] = [[0.12, 0.285], [0.15, 0.3], [0.21, 0.297], [0.245, 0.282], [0.258, 0.262]];
/** The radar's glass: where it sits on the axis and how wide it is. */
const GLASS = 0.26, WIDE = 0.25;
/** Both cups lean a little to the front, so the radar shows even face to face. */
const TOE = 0.34;
const RIM = 32, TALL = 1.12;

const cupSize = (s: Headset) => (s.small ? 1.18 : 1);

/** Where a cup sits, and its rings on the screen. */
interface Cup {
  near: boolean;
  cy: number;
  /** How much of the outer face shows: 1 is square on. */
  facing: number;
  /** A point at distance d along the axis, r from it, t round it from the top towards the face. */
  at: (d: number, r: number, t: number) => P2;
  ring: (d: number, r: number) => P2[];
}

function cupOn(s: Headset, side: number): Cup {
  const { R } = s, big = cupSize(s), edge = s.outline(side > 0 ? 0 : Math.PI);
  const mid = turn(s, side * edge, 0, 0);
  const free = turn(s, side * (edge + R * 0.13), 0, 0), held = hug(s, free, R * 0.13);
  const dx = held.x - free.x, dy = held.y - free.y;
  const ct = Math.cos(TOE), st = Math.sin(TOE);
  const at = (d: number, r: number, t: number): P2 => {
    const z = Math.sin(t) * r * R * big;
    const p = turn(s, side * (edge + d * R * ct - z * st), Math.cos(t) * r * R * TALL * big, z * ct + d * R * st);
    return [p.x + dx, p.y + dy];
  };
  return {
    near: mid.z >= -1e-6,
    cy: mid.y + dy,
    facing: st * Math.cos(s.yaw) - side * ct * Math.sin(s.yaw),
    at,
    ring: (d, r) => Array.from({ length: RIM }, (_, i) => at(d, r, i / RIM * TAU)),
  };
}

function drawCup(x: Ctx, s: Headset, side: number, front: boolean) {
  const { R } = s, c = s.christmas ? RED : GRAY, cup = cupOn(s, side);
  if (cup.near !== front) return;

  /** One lathe part, seen from outside: every slice joined to the next. */
  const part = (profile: readonly P2[]) => {
    const p = new Path2D();
    for (let i = 1; i < profile.length; i++) {
      p.addPath(polygon(hull([...cup.ring(...profile[i - 1]), ...cup.ring(...profile[i])])));
    }
    return p;
  };
  const h = R * 0.32 * TALL * cupSize(s);
  const down = (colors: readonly string[]) => {
    const g = x.createLinearGradient(0, cup.cy - h, 0, cup.cy + h);
    colors.forEach((color, i) => g.addColorStop(i / (colors.length - 1), color));
    return g;
  };
  const cushion = () => {
    if (s.christmas && !s.small) {
      // Fleece: a ring of tufts round the cushion.
      cup.ring(0.055, 0.285).forEach(([px, py], i) => {
        if (i % 2 === 0) fill(x, disc(px, py, R * 0.075), down(c.cushion));
      });
    }
    fill(x, part(CUSHION), down(c.cushion));
  };
  const shell = () => {
    const body = part(SHELL);
    stroke(x, body, c.edge, Math.max(R * 0.022, 0.4), "butt", "round");
    fill(x, body, down(c.shell));
  };
  if (cup.facing >= 0) { cushion(); shell(); } else { shell(); cushion(); }

  // A soft light on the shell's edge, under the glass.
  if (front && !s.small) {
    const a = cup.ring(0.2, 0.292);
    const top = [...a.slice(-4), ...a.slice(0, 5)].map(([px, py]) => [px, py + R * 0.035] as const);
    stroke(x, line(top), white(0.55), R * 0.026, "round", "round");
  }
  if (cup.facing > 0.02) drawRadar(x, s, side, cup, c.cap);
}

/**
 * Jarvis's own reactor, from his site, on the glass of the cup.
 *
 * The disc is flat, so one transform puts it in perspective and what follows
 * is the site's drawing: 1 is the radius, x to the right, y down.
 */
function drawRadar(x: Ctx, s: Headset, side: number, cup: Cup, cap: string) {
  const o = cup.at(GLASS, 0, 0), up = cup.at(GLASS, WIDE, 0), fw = cup.at(GLASS, WIDE, Math.PI / 2);
  // Seen from outside, the face is to the right of the left cup and to the
  // left of the right one.
  const k = -side, px = 1 / (s.R * WIDE);
  const circle = (r: number, color: string, w: number) => stroke(x, disc(0, 0, r), color, w);
  x.save();
  x.transform((fw[0] - o[0]) * k, (fw[1] - o[1]) * k, o[0] - up[0], o[1] - up[1], o[0], o[1]);
  fill(x, disc(0, 0, 1), cap);
  fill(x, disc(0, 0, 0.95), "#07090D");

  if (!s.small) {
    const n = s.R > 45 ? 48 : 24, ticks = new Path2D();
    for (let i = 0; i < n; i++) {
      const a = i / n * TAU, r = i % (n / 8) === 0 ? 0.76 : 0.82;
      ticks.moveTo(Math.cos(a) * r, Math.sin(a) * r);
      ticks.lineTo(Math.cos(a) * 0.91, Math.sin(a) * 0.91);
    }
    stroke(x, ticks, white(0.34), Math.max(0.022, px * 0.45));
    circle(0.68, white(0.15), Math.max(0.02, px * 0.4));
    circle(0.54, white(0.12), Math.max(0.02, px * 0.4));
  }

  // The sweep: bright at its head, gone at its tail.
  const from = -0.62, to = 0.72;
  const steps = s.small ? 5 : 14, w = s.small ? 0.4 : 0.13, r = s.small ? 0.66 : 0.87;
  for (let i = 0; i < steps; i++) {
    const a = s.spin + from + (to - from) * i / steps;
    const b = s.spin + from + (to - from) * (i + 1) / steps + (i < steps - 1 ? 0.015 : 0);
    const arc = new Path2D();
    arc.arc(0, 0, r, a, b);
    stroke(x, arc, tint(s.light, Math.pow((i + 1) / steps, 0.8)), w);
  }
  const head = s.spin + to;
  fill(x, disc(Math.cos(head) * r, Math.sin(head) * r, w / 2), s.light);

  if (s.small) {
    fill(x, disc(0, 0, 0.26), tint(s.light, 0.9));
  } else {
    const g = 0.6 * s.beat, glow = x.createRadialGradient(0, 0, 0, 0, 0, g);
    glow.addColorStop(0, tint(s.light, 0.5));
    glow.addColorStop(0.55, tint(s.light, 0.22));
    glow.addColorStop(1, tint(s.light, 0));
    fill(x, disc(0, 0, g), glow);
    circle(0.37 * s.beat, tint(s.light, 0.95), 0.085);
    fill(x, disc(0, 0, 0.11), s.light);
  }
  x.restore();
}

// ── The microphone ────────────────────────────────────────────────────────────

function drawMic(x: Ctx, s: Headset, front: boolean) {
  const { R, rx, ry } = s, m = 22, k = s.small ? 1.5 : 1;
  const pts = Array.from({ length: m + 1 }, (_, i) => {
    const t = i / m;
    const az = (-90 + 58 * Math.pow(t, 1.15)) * Math.PI / 180;
    const el = (-12 - 27 * smooth(t * 1.05)) * Math.PI / 180, r = 1.13 - 0.06 * t;
    return hug(s, turn(s, Math.sin(az) * Math.cos(el) * rx * r, Math.sin(el) * ry * r, Math.cos(az) * Math.cos(el) * rx * r), R * 0.05);
  });
  relax(pts, 4);
  const boom = trace(pts, 0, m);

  const strokes = (on: Ctx) => {
    stroke(on, boom, s.christmas ? RED.edge : "#4A505B", R * 0.075 * k, "round", "round");
    stroke(on, boom, "#D5D9E0", R * 0.047 * k, "round", "round");
  };

  if (front) {
    const arm = () => layered(x, nearSide(pts, R * 0.12 * k), strokes);
    // On the face, with its shadow; past the face, only where the cup is not.
    const face = polygon(Array.from({ length: 72 }, (_, i) => {
      const a = i / 72 * TAU, r = s.outline(a);
      return [Math.cos(a) * r, Math.sin(a) * r] as const;
    }));
    const cup = cupOn(s, -1);
    x.save();
    if (!cup.near) {
      const hole = new Path2D();
      hole.rect(-R * 4, -R * 4, R * 8, R * 8);
      hole.addPath(polygon(hull([...cup.ring(0.03, 0.32), ...cup.ring(0.12, 0.3), ...cup.ring(0.258, 0.262)])));
      x.save();
      x.clip(hole, "evenodd");
      arm();
      x.restore();
      x.clip(face);
    }
    if (!s.small) {
      x.save();
      x.clip(face);
      // Turned right away, the arm behind him casts nothing on his face.
      x.clip(nearSide(pts, R * 0.12));
      stroke(x, trace(pts, 0, m, R * 0.045), "rgba(0,0,0,0.2)", R * 0.075, "round", "round");
      x.restore();
    }
    arm();
    x.restore();
  } else {
    strokes(x);
  }

  const tip = pts[m], prev = pts[m - 3];
  if ((tip.z >= -1e-6) !== front) return;
  x.save();
  x.translate(tip.x, tip.y);
  x.rotate(Math.atan2(tip.y - prev.y, tip.x - prev.x));
  const reach = Math.hypot(tip.x - prev.x, tip.y - prev.y) / (R * 0.12);
  const length = R * 0.2 * k * Math.max(0.55, Math.min(1, reach)), h = R * 0.145 * k;
  const foam = box(-length * 0.35, -h / 2, length, h, Math.min(h, length) / 2);
  fill(x, foam, s.christmas ? STRIPE : "#1B1E24");
  if (!s.small) stroke(x, foam, white(0.35), Math.max(R * 0.018, 0.4));
  fill(x, disc(length * 0.3, 0, h * 0.24), s.light);
  x.restore();
}

// ── Jarvis on the engine ──────────────────────────────────────────────────────

/** A mailbox wears nothing. */
const fadeOf = (e: BotEngine) => Math.min(Math.max(1 - e.morph * 1.6, 0), 1);

function withHeadset(
  e: BotEngine, look: JarvisLook, x: Ctx, R: number, rx: number, ry: number, draw: (s: Headset) => void,
) {
  const fade = fadeOf(e);
  if (!wearsHeadset(look) || fade <= 0.02) return;
  const g = e.geo, n = 2.7;
  x.save();
  x.globalAlpha *= fade;
  draw({
    yaw: e.yaw, pitch: e.pitch + e.roll, R, rx, ry,
    outline: (a) => (g
      ? anchorRadius(a, g) * (rx / g.rxK)
      : Math.pow(Math.pow(Math.abs(Math.cos(a)) / rx, n) + Math.pow(Math.abs(Math.sin(a)) / ry, n), -1 / n)),
    light: look.light, small: e.detail(R) === "silhouette", christmas: look.head === "headsetXmas",
    spin: e.jarvisRadar.spin, beat: e.jarvisRadar.beat,
  });
  x.restore();
}

export function drawJarvisBehind(e: BotEngine, look: JarvisLook, x: Ctx, R: number, rx: number, ry: number) {
  withHeadset(e, look, x, R, rx, ry, (s) => {
    drawBand(x, s, false);
    drawMic(x, s, false);
    drawCup(x, s, -1, false);
    drawCup(x, s, 1, false);
  });
}

/** Under a hat goes the band alone; the cups and the microphone stay out. */
export function drawJarvisUnderHat(e: BotEngine, look: JarvisLook, x: Ctx, R: number, rx: number, ry: number) {
  withHeadset(e, look, x, R, rx, ry, (s) => drawBand(x, s, true));
}

export function drawJarvisFront(e: BotEngine, look: JarvisLook, x: Ctx, R: number, rx: number, ry: number) {
  if (fadeOf(e) <= 0.02) return;
  if (look.chest !== "") drawChest(e, look, x, R, rx, ry);
  if (look.eyes === "monocle" && look.festiveEyes === "") drawMonocle(e, x, R, rx, ry);
  withHeadset(e, look, x, R, rx, ry, (s) => {
    drawMic(x, s, true);
    drawCup(x, s, -1, true);
    drawCup(x, s, 1, true);
  });
}

/**
 * The screen is the visor grown to a whole face plate. Returns it, for the
 * eyes to be clipped to, like any other lens.
 */
export function drawJarvisScreen(e: BotEngine, x: Ctx, a: EyeSlot, b: EyeSlot, R: number, rx: number): Path2D {
  const span = Math.hypot(b.x - a.x, b.y - a.y), k = e.isMini ? 1.15 : 1;
  const w = Math.min(span + R * 0.78 * k, rx * 1.7), h = R * 0.74 * k * a.fy;
  const plate = new Path2D();
  plate.addPath(box(-w / 2, -h / 2, w, h, h * 0.42), new DOMMatrix()
    .translateSelf((a.x + b.x) / 2, (a.y + b.y) / 2)
    .rotateSelf(Math.atan2(b.y - a.y, b.x - a.x) * 180 / Math.PI));
  x.save();
  fill(x, plate, "#0E1116");
  stroke(x, plate, white(0.2), Math.max(R * 0.025, 0.6));
  x.restore();
  return plate;
}

function drawMonocle(e: BotEngine, x: Ctx, R: number, rx: number, ry: number) {
  const slot = e.eyeSlot(1, rx, ry, R);
  if (!slot) return;
  const r = R * (e.isMini ? 0.34 : 0.27), gold = "#E3B85A";
  x.save();
  x.translate(slot.x, slot.y);
  x.scale(slot.fx, slot.fy);
  x.globalAlpha = fadeOf(e);
  if (e.detail(R) !== "silhouette") {
    const cord = new Path2D();
    cord.moveTo(r * 0.75, r * 0.66);
    cord.quadraticCurveTo(r * 1.35, r * 1.5, r * 0.95, r * 2.35);
    stroke(x, cord, gold, Math.max(R * 0.03, 0.7), "round");
  }
  const rim = disc(0, 0, r);
  fill(x, rim, white(0.13));
  stroke(x, rim, gold, Math.max(R * 0.065, 1));
  const shine = new Path2D();
  shine.arc(0, 0, r * 0.7, Math.PI * 1.1, Math.PI * 1.4);
  stroke(x, shine, white(0.6), Math.max(R * 0.03, 0.6), "round");
  x.restore();
}

function drawChest(e: BotEngine, look: JarvisLook, x: Ctx, R: number, rx: number, ry: number) {
  // Saves the context; restored at the end.
  const alpha = e.anchor(x, 0, look.chest === "tie" ? -1.0 : -0.78, rx, ry, -0.05, fadeOf(e), 0);
  if (alpha === null) return;
  x.globalAlpha = alpha;
  const { light } = look, tiny = e.detail(R) === "silhouette", k = tiny ? 1.25 : 1;
  const card = (w: number, h: number, r: number) => box(-w / 2, -h / 2, w, h, r);

  switch (look.chest) {
    case "tie": {
      const edge = white(0.28), width = Math.max(R * 0.02, 0.5);
      for (const sd of [-1, 1]) {
        const wing = new Path2D();
        wing.moveTo(0, -R * 0.05 * k);
        wing.quadraticCurveTo(sd * R * 0.2, -R * 0.2 * k, sd * R * 0.37 * k, -R * 0.17 * k);
        wing.quadraticCurveTo(sd * R * 0.43 * k, 0, sd * R * 0.37 * k, R * 0.17 * k);
        wing.quadraticCurveTo(sd * R * 0.2, R * 0.2 * k, 0, R * 0.05 * k);
        wing.closePath();
        fill(x, wing, "#1B1E24");
        stroke(x, wing, edge, width);
      }
      const knot = card(R * 0.15, R * 0.19, R * 0.05);
      fill(x, knot, "#3B404A");
      stroke(x, knot, edge, width);
      break;
    }
    case "core": {
      const r = R * 0.15 * k;
      const beat = e.festiveStill ? 1 : 0.75 + 0.25 * Math.sin(performance.now() / 1000 / 0.7);
      const glow = x.createRadialGradient(0, 0, r * 0.4, 0, 0, r * 2.4);
      glow.addColorStop(0, tint(light, 0.6));
      glow.addColorStop(1, tint(light, 0));
      x.globalAlpha = alpha * beat;
      fill(x, disc(0, 0, r * 2.4), glow);
      x.globalAlpha = alpha;
      fill(x, disc(0, 0, r * 1.18), "#14171C");
      stroke(x, disc(0, 0, r * 0.86), light, Math.max(r * 0.28, 0.8));
      x.globalAlpha = alpha * beat;
      fill(x, disc(0, 0, r * 0.42), light);
      break;
    }
    case "badge": {
      const plate = card(R * 0.34 * k, R * 0.3 * k, R * 0.08);
      fill(x, plate, "#14171C");
      stroke(x, plate, light, Math.max(R * 0.028, 0.6));
      if (tiny) break;
      const j = new Path2D();
      j.moveTo(-R * 0.03, -R * 0.075);
      j.lineTo(R * 0.045, -R * 0.075);
      j.lineTo(R * 0.045, R * 0.025);
      j.quadraticCurveTo(R * 0.045, R * 0.08, -R * 0.01, R * 0.08);
      j.quadraticCurveTo(-R * 0.05, R * 0.08, -R * 0.055, R * 0.035);
      stroke(x, j, light, Math.max(R * 0.05, 0.9), "round", "round");
      break;
    }
  }
  x.restore();
}
