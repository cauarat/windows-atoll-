// The snow on the island's floor, drawn.
//
// `snow.ts` is the arithmetic; this is a canvas and a ticker around it. The
// twin of IslandSnowView.swift.
//
// A detail, and it has to stay one. The canvas is the first thing inside
// `#island-clip`, so every card, canvas and Mochi draws over it and the
// island's own rounded corners clip it; it takes no pointer events — it is
// *told* where the pointer is — so nothing about hovering or clicking the
// island changes; and it keeps inside the 10 px every view leaves above the
// floor.
//
// The ticker is its own, not the island's frame loop, and it runs only while
// there is something to step: every frame while the pointer is in the snow or
// anything is still moving, twice a second while the island is open and the
// bank is getting deeper, and not at all otherwise.
//
// A second canvas, `fall`, is the snow coming down across the whole island.
// It is the one part drawn *over* what the island shows — the last thing in
// the clip — and it is made so that it cannot get in the way: no flake is as
// much as half opaque or wider than 3.4 px, and every flake is pure white,
// which can only lighten (the Mac blends its layer as `screen`, which for
// white is the same arithmetic; see `#island-snowfall`). White text under a
// flake is exactly as white as it was. Thirty frames a second while the island
// is on screen; nothing while it is hidden, switched off or asked for less
// motion.
//
// A third, `foot`, is a resting docked tab's own snow: blown in from the bezel
// and gathering on the tab's floor, above its bottom shoulder (`SnowFoot`).
// While it is up the other two step aside. The twin of IslandSnowFootLayer.

import {
  FOOT, SNOW, SnowField, SnowFoot, snowFalling, snowFallVisibility, snowSmooth, snowVisible,
} from "./snow";
import { CORNER_RADIUS, EAR_RADIUS, TAB_WIDTH, tabHeight } from "../core/tab";

/** Tall enough for the highest heap and the highest flake above it. */
/** The bank's canvas: this many CSS px up from the floor. */
export const BAND = 28;
/** The canvas grows in steps this wide, so a spring does not reallocate it on
 *  every frame. What hangs past the island is clipped. */
const GRAIN = 96;

/** The foot waits for a folding card's outline to reach it, then fades in;
 *  opening, it is gone at once — style.css's `#island-snowfoot`. */
const FOOT_OUT_MS = 120;
/** How long the snow of a whole island takes to step aside for the foot. */
const FALL_OUT_MS = 300;
/** Thirty frames a second for the foot, unless the pointer is in it. */
const FOOT_FRAME_MS = 30;

/** Where the foot's bank catches the light: across, how fast, out of step. */
const GLINTS = [[9, 1.7, 0], [22, 2.3, 2.1], [35, 1.3, 4], [47, 2, 1.2]] as const;
const STAR = [[0, -2.2], [0.5, -0.5], [2.2, 0], [0.5, 0.5], [0, 2.2], [-0.5, 0.5], [-2.2, 0], [-0.5, -0.5]] as const;

/** Soft flakes rather than discs: two plain puffs and four little clumps, each
 *  with a feathered edge. Drawn once — `IslandSnowSprites`. */
let sprites: HTMLCanvasElement[] | null = null;
function flakeSprites(): HTMLCanvasElement[] {
  if (sprites) return sprites;
  sprites = [];
  for (let kind = 0; kind < FOOT.kinds; kind++) {
    // Small: a flake is ten pixels at the most, and a big picture shrunk to
    // that would shimmer as it turns.
    const side = 24;
    const c = document.createElement("canvas");
    c.width = c.height = side;
    const ctx = c.getContext("2d")!;
    ctx.scale(side / 64, side / 64);
    const puffs = kind < 2 ? [[32, 32, 27, 1]] : [[32, 32, 23, 0.9]];
    if (kind >= 2) {
      for (let i = 0; i < 6; i++) {
        const angle = kind + i * 1.05, out = 9 + (i * 5 + kind * 3) % 5;
        puffs.push([32 + out * Math.cos(angle), 32 + out * Math.sin(angle), 11 + (i * 3 + kind) % 5, 0.5]);
      }
    }
    for (const [x, y, radius, a] of puffs) {
      const g = ctx.createRadialGradient(x, y, 0, x, y, radius);
      g.addColorStop(0, `rgba(255,255,255,${a})`);
      g.addColorStop(0.45, `rgba(255,255,255,${a * 0.8})`);
      g.addColorStop(1, "rgba(255,255,255,0)");
      ctx.fillStyle = g;
      ctx.fillRect(0, 0, 64, 64);
    }
    sprites.push(c);
  }
  return sprites;
}

const MID = SNOW.columns / 2;

export class SnowLayer {
  readonly el = document.createElement("canvas");
  /** The snow coming down. Goes last in the clip, over the cards. */
  readonly fall = document.createElement("canvas");

  /** A resting docked tab's. Goes first in the clip, on the island's bottom
   *  corner against the bezel. */
  readonly foot = document.createElement("canvas");

  private field = new SnowField();
  private ctx = this.el.getContext("2d")!;
  private fallCtx = this.fall.getContext("2d")!;
  private dpr = Math.min(2, window.devicePixelRatio || 1);
  private reduced = window.matchMedia?.("(prefers-reduced-motion: reduce)") ?? null;

  /** How far left of the island's edge the canvas starts (an ear), and its clip. */
  private reach = 0;
  private clip = "";
  private width = 0;
  private height = 0;
  private visible = true;
  private fallFrame = 0;
  private fallLast = 0;
  private enabled = false;
  private expanded = false;
  private pointer: { x: number; above: number } | null = null;
  /** As it was told, from the island's own edges: the foot works out its own. */
  private raw: { x: number; above: number } | null = null;

  private frame = 0;
  private timeout = 0;
  private last = 0;

  private footCtx = this.foot.getContext("2d")!;
  /** Kept from one rest to the next: opening a card does not melt it. */
  private footField: SnowFoot | null = null;
  /** The island is a resting docked tab. */
  private footed = false;
  private mirrored = false;
  private footSlots = 0;
  private footFrame = 0;
  private footLast = 0;
  private footUp = false;
  /** Drawn until then, while it fades out. */
  private footUntil = 0;
  private fallUntil = 0;

  constructor() {
    this.el.id = "island-snow";
    this.el.classList.add("off");
    this.el.style.height = `${BAND}px`;
    this.el.height = Math.round(BAND * this.dpr);
    this.fall.id = "island-snowfall";
    this.fall.classList.add("off");
    this.foot.id = "island-snowfoot";
    this.foot.style.width = `${TAB_WIDTH}px`;
    this.reduced?.addEventListener?.("change", () => {
      this.field = new SnowField();
      this.wake();
      this.kickFall();
      this.syncFoot();
    });
  }

  /** In season and switched on. Off, there is no canvas on screen and no ticker. */
  setEnabled(on: boolean) {
    if (on === this.enabled) return;
    this.enabled = on;
    this.el.classList.toggle("off", !on);
    this.fall.classList.toggle("off", !on);
    if (on) this.wake(); else this.stop();
    this.kickFall();
    this.syncFoot();
  }

  /** Whether the island is on screen at all. Hidden, nothing falls. */
  setVisible(on: boolean) {
    if (on === this.visible) return;
    this.visible = on;
    this.kickFall();
    this.syncFoot();
  }

  /**
   * The island is a resting docked tab of `slots` buttons — on the right
   * bezel, `mirrored` — or null while it is anything else. Its snow is at its
   * foot, and one snow is enough: the island's own steps aside until it opens.
   */
  setFoot(tab: { slots: number; mirrored: boolean } | null) {
    const on = tab != null;
    if (tab) {
      this.footSlots = tab.slots;
      if (tab.mirrored !== this.mirrored) {
        this.mirrored = tab.mirrored;
        this.foot.style.left = tab.mirrored ? "auto" : "0";
        this.foot.style.right = tab.mirrored ? "0" : "auto";
        this.foot.style.transform = tab.mirrored ? "scaleX(-1)" : "";
      }
    }
    if (on !== this.footed) {
      this.footed = on;
      this.el.classList.toggle("foot", on);
      this.fall.classList.toggle("foot", on);
      if (on) {
        this.stop();
        this.fallUntil = performance.now() + FALL_OUT_MS;
      } else {
        this.wake();
        this.kickFall();
      }
    }
    this.syncFoot();
  }

  /** How far below the island's bottom edge the foot hangs, while the tab's
   *  shoulders are still growing in under it. */
  setFootDrop(px: number) {
    const bottom = px > 0.05 ? `${-Math.round(px * 100) / 100}px` : "0";
    if (this.foot.style.bottom !== bottom) this.foot.style.bottom = bottom;
  }

  setExpanded(on: boolean) {
    if (on === this.expanded) return;
    this.expanded = on;
    this.wake();
  }

  /** The auto-close hairline is on the same edge: the snow steps aside for it. */
  setCounting(on: boolean) {
    this.el.classList.toggle("aside", on);
  }

  /** Where the pointer is — from the island's left edge, above its floor — or
   *  null once it has left the island. */
  setPointer(p: { x: number; above: number } | null) {
    this.raw = p;
    if (this.footed) return;
    const was = this.touching(this.pointer);
    // Told from the island's edge; the canvas starts `reach` left of it.
    this.pointer = p ? { x: p.x + this.reach, above: p.above } : null;
    if (this.touching(p) || was) this.wake();
  }

  /**
   * The island's size, on every frame of its spring. `reach` is how far the
   * floor runs out past each side onto the ears a bar grows against the
   * bottom bezel; `clip` is the island's outline, ears included, in this
   * canvas's own box (`islandOutlineD`), so the bank stops where the black does.
   */
  resize(width: number, height: number, reach = 0, clip = "") {
    if (reach !== this.reach) {
      this.reach = reach;
      this.el.style.left = `${-reach}px`;
    }
    if (clip !== this.clip) {
      this.clip = clip;
      this.el.style.clipPath = clip ? `path(nonzero, "${clip}")` : "";
    }
    width += 2 * reach;
    if (Math.abs(height - this.height) >= 0.01) {
      const was = this.height;
      this.height = height;
      const css = Math.ceil(Math.max(1, height) / GRAIN) * GRAIN;
      const px = Math.round(css * this.dpr);
      if (this.fall.height !== px) {
        this.fall.height = px;
        this.fall.style.height = `${css}px`;
      }
      if (was <= 0) this.kickFall();
    }
    if (Math.abs(width - this.width) < 0.01) return;
    this.width = width;
    const css = Math.ceil(Math.max(1, width) / GRAIN) * GRAIN;
    const px = Math.round(css * this.dpr);
    if (this.el.width !== px) {
      this.el.width = px;
      this.el.style.width = `${css}px`;
      this.fall.width = px;
      this.fall.style.width = `${css}px`;
    }
    if (this.enabled) this.draw();
  }

  private touching(p: { x: number; above: number } | null): boolean {
    return p != null && p.above >= -2 && p.above <= SNOW.touch + 4
      && p.x >= -4 && p.x <= this.width + 4;
  }

  /** Something changed: run at full rate until it has settled again. */
  private wake() {
    if (!this.enabled || this.footed) return;
    window.clearTimeout(this.timeout);
    this.timeout = 0;
    if (!this.frame) this.frame = requestAnimationFrame(this.tick);
  }

  private stop() {
    cancelAnimationFrame(this.frame);
    window.clearTimeout(this.timeout);
    this.frame = 0;
    this.timeout = 0;
    this.last = 0;
  }

  private tick = (now: number) => {
    this.frame = 0;
    this.timeout = 0;
    if (!this.enabled || this.footed) return;

    // Reduce Motion: the bank as it drifted and nothing else — no growing, no
    // ploughing, no flakes, and so no ticker either.
    if (this.reduced?.matches) {
      this.draw();
      this.last = 0;
      return;
    }

    // A long gap is the ticker having been stopped, not a long frame.
    const elapsed = this.last ? (now - this.last) / 1000 : 1 / 60;
    const dt = elapsed > 1 || elapsed <= 0 ? 1 / 60 : elapsed;
    this.last = now;

    const near = this.touching(this.pointer);
    this.field.step(dt, this.width, this.expanded, near ? this.pointer : null);
    this.draw();

    if (near || !this.field.isSettled) {
      this.frame = requestAnimationFrame(this.tick);
    } else if (this.expanded && this.field.isGrowing) {
      this.timeout = window.setTimeout(() => this.tick(performance.now()), 500);
    } else {
      this.last = 0;
    }
  };

  // ── Falling ────────────────────────────────────────────────────────────────

  private falling(): boolean {
    return this.enabled && this.visible && this.height > 0 && !this.reduced?.matches
      && (!this.footed || performance.now() < this.fallUntil);
  }

  /** Start the fall if it should be running; it stops itself when it should not. */
  private kickFall() {
    if (this.fallFrame) return;
    if (this.falling()) this.fallFrame = requestAnimationFrame(this.fallTick);
    else this.clearFall();
  }

  private clearFall() {
    this.fallCtx.setTransform(1, 0, 0, 1, 0, 0);
    this.fallCtx.clearRect(0, 0, this.fall.width, this.fall.height);
  }

  private fallTick = (now: number) => {
    this.fallFrame = 0;
    if (!this.falling()) { this.clearFall(); return; }
    // Thirty a second is plenty for something that moves a pixel in that time.
    if (now - this.fallLast >= 30 || now < this.fallLast) {
      this.fallLast = now;
      this.drawFall(now / 1000);
    }
    this.fallFrame = requestAnimationFrame(this.fallTick);
  };

  private drawFall(time: number) {
    const ctx = this.fallCtx;
    this.clearFall();
    ctx.setTransform(this.dpr, 0, 0, this.dpr, 0, 0);
    const mid = this.width / 2;
    const height = this.height;
    // The field repeats down the island, for one taller than a period.
    const repeats = Math.max(1, Math.ceil(height / SNOW.fallPeriod));
    ctx.fillStyle = "#FFFFFF";
    for (let i = 0; i < SNOW.fallCount; i++) {
      const f = snowFalling(i, time);
      if (Math.abs(f.x) > mid + 2) continue;
      for (let k = 0; k < repeats; k++) {
        const y = f.y + k * SNOW.fallPeriod;
        const visible = snowFallVisibility(y, height);
        if (visible <= 0) continue;
        ctx.globalAlpha = f.alpha * visible;
        ctx.beginPath();
        ctx.arc(mid + f.x, y, f.radius, 0, Math.PI * 2);
        ctx.fill();
      }
    }
    ctx.globalAlpha = 1;
  }

  // ── A docked tab's foot ─────────────────────────────────────────────────────

  private syncFoot() {
    const up = this.enabled && this.visible && this.footed;
    if (up !== this.footUp) {
      this.footUp = up;
      this.foot.classList.toggle("on", up);
      if (!up) this.footUntil = performance.now() + FOOT_OUT_MS;
      this.footLast = 0;
    }
    if (!this.footFrame && (up || performance.now() < this.footUntil)) {
      this.footFrame = requestAnimationFrame(this.footTick);
    }
  }

  /** The pointer from the bezel and above the foot's floor, when it is near. */
  private footPointer(): { x: number; above: number } | null {
    const p = this.raw;
    if (!p) return null;
    const x = this.mirrored ? TAB_WIDTH - p.x : p.x, above = p.above - EAR_RADIUS;
    return above >= -2 && above <= SNOW.touch + 4 && x >= -4 && x <= TAB_WIDTH + 4 ? { x, above } : null;
  }

  private footTick = (now: number) => {
    this.footFrame = 0;
    if (!this.footUp && now >= this.footUntil) return;
    const height = tabHeight(this.footSlots);
    if (this.reduced?.matches) {
      // Reduce Motion: it only lies there.
      this.drawFoot(SnowFoot.still(TAB_WIDTH, height, EAR_RADIUS, CORNER_RADIUS), null);
      return;
    }
    const pointer = this.footPointer();
    if (pointer || !this.footLast || now - this.footLast >= FOOT_FRAME_MS || now < this.footLast) {
      // A long gap is the tab having been away, not a long frame.
      const dt = this.footLast ? Math.max(0, Math.min(0.05, (now - this.footLast) / 1000)) : 0;
      this.footLast = now;
      this.footField ??= new SnowFoot(TAB_WIDTH, height, EAR_RADIUS, CORNER_RADIUS);
      this.footField.resize(height);
      this.footField.step(dt, pointer);
      this.drawFoot(this.footField, now / 1000);
    }
    this.footFrame = requestAnimationFrame(this.footTick);
  };

  /** One frame of it. No `time`: nothing may move, the glints included. */
  private drawFoot(foot: SnowFoot, time: number | null) {
    const { footCtx: ctx } = this;
    const { width, height } = foot;
    const dpr = Math.min(2, window.devicePixelRatio || 1);
    const pw = Math.round(width * dpr), ph = Math.round(height * dpr);
    if (this.foot.width !== pw || this.foot.height !== ph) {
      this.foot.width = pw;
      this.foot.height = ph;
      this.foot.style.height = `${height}px`;
    }
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, width, height);

    const puffs = flakeSprites();
    const flake = (x: number, y: number, radius: number, turn: number, kind: number, alpha: number) => {
      if (alpha <= 0.01 || radius <= 0) return;
      const d = radius * 1.55, cos = Math.cos(turn) * dpr, sin = Math.sin(turn) * dpr;
      ctx.globalAlpha = Math.min(1, alpha);
      ctx.setTransform(cos, sin, -sin, cos, x * dpr, y * dpr);
      ctx.drawImage(puffs[kind], -d, -d, 2 * d, 2 * d);
    };
    const plain = () => {
      ctx.globalAlpha = 1;
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    };

    for (const f of foot.falling) {
      if (f.x > -4 && f.y > -4) flake(f.x, f.y, f.radius, f.turn, f.kind, foot.alpha(f));
    }
    plain();

    // The bank, down past the shoulder: the outline cuts it, so it fills the
    // corner against the bezel.
    const bottom = height + 24;
    const bank = new Path2D(), under = new Path2D();
    bank.moveTo(-2, foot.surface(0));
    for (let x = 0; x <= width; x++) {
      const y = foot.surface(x);
      bank.lineTo(x, y);
      if (x === 0) under.moveTo(x, y + 2.2); else under.lineTo(x, y + 2.2);
    }
    bank.lineTo(width + 2, foot.surface(width));
    bank.lineTo(width + 2, bottom);
    bank.lineTo(-2, bottom);
    bank.closePath();
    const fill = ctx.createLinearGradient(0, foot.floor - 10, 0, height);
    fill.addColorStop(0, "#FFFFFF");
    fill.addColorStop(1, "#CFDCEC");
    ctx.fillStyle = fill;
    ctx.fill(bank);
    // A cool shade just under the crest, so it reads as a soft heap.
    ctx.save();
    ctx.clip(bank);
    ctx.strokeStyle = "rgba(160,185,215,0.35)";
    ctx.lineWidth = 1.6;
    ctx.stroke(under);
    ctx.restore();

    for (const q of foot.resting) {
      flake(q.x, foot.bed(q.x) - q.radius * 0.3 * q.left, q.radius, q.turn, q.kind, snowSmooth(0, 1, q.left));
    }
    plain();

    if (time != null) {
      ctx.fillStyle = "#FFFFFF";
      for (const [x, speed, phase] of GLINTS) {
        const a = Math.pow(Math.max(0, Math.sin(time * speed + phase)), 6) * foot.grown;
        if (a < 0.02) continue;
        const y = foot.surface(x) + 0.8;
        ctx.globalAlpha = Math.min(1, a);
        ctx.beginPath();
        STAR.forEach(([sx, sy], i) => (i ? ctx.lineTo(x + sx, y + sy) : ctx.moveTo(x + sx, y + sy)));
        ctx.fill();
      }
    }

    // What the pointer kicks up.
    for (const f of foot.bank.flakes) {
      flake(f.x + width / 2, foot.floor - f.y, f.size * Math.min(1, f.life / 0.25), 0, 0, 1);
    }
    plain();
  }

  private draw() {
    const { ctx, field } = this;
    const w = this.width;
    ctx.setTransform(this.dpr, 0, 0, this.dpr, 0, 0);
    ctx.clearRect(0, 0, this.el.width, BAND);
    if (w <= 0) return;

    const mid = w / 2;
    const [first, last] = snowVisible(w);
    const x = (i: number) => mid + (i - MID) * SNOW.pitch;

    ctx.beginPath();
    ctx.moveTo(x(first), BAND);
    for (let i = first; i <= last; i++) ctx.lineTo(x(i), BAND - field.height(i));
    ctx.lineTo(x(last), BAND);
    ctx.closePath();
    const fill = ctx.createLinearGradient(0, BAND - SNOW.capHeight, 0, BAND);
    fill.addColorStop(0, "#FFFFFF");
    fill.addColorStop(1, "#D3E2F2");
    ctx.fillStyle = fill;
    ctx.fill();

    ctx.fillStyle = "#FFFFFF";
    for (const f of field.flakes) {
      ctx.globalAlpha = Math.min(1, f.life / 0.25);
      ctx.beginPath();
      ctx.arc(mid + f.x, BAND - f.y, f.size, 0, Math.PI * 2);
      ctx.fill();
    }
    ctx.globalAlpha = 1;
  }
}
