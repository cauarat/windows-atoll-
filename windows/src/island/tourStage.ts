// What the walkthrough draws besides the island itself: a pointer nobody is
// holding, the key it presses, the paper at the end, and the white light on
// the island when it is the user's turn — DragTourGhost and DragTourLight.
//
// All of it on the surface the island is moved on, in the logical pixels of
// the display that covers.

import type { Point, Rect } from "../core/anchor";
import {
  PAPER, PAPER_COLOURS, WHITE, paperAt, pulseFlood, pulseHalo, pulseLevel, pulseWave, type Key,
} from "../core/dragTour";
import { reducedMotion } from "../core/motion";
import { h } from "../views/dom";
import { rgba, washGradient, type Place } from "./sendGlow";

const SVG = "http://www.w3.org/2000/svg";
const KEY_W = 56;

/** One value on its way to another, the same at any frame rate. */
class Eased {
  constructor(public value: number, private readonly seconds: number) {}
  to = 0;
  step(dt: number) {
    this.value += (this.to - this.value) * (1 - Math.exp(-dt / this.seconds));
    if (Math.abs(this.to - this.value) < 0.002) this.value = this.to;
  }
}

export class TourStage {
  readonly el = h("div", { id: "tour-stage" });
  private readonly pointer = document.createElementNS(SVG, "svg");
  private readonly ring = h("div", { id: "tour-press" });
  private readonly keyEl = h("div", { id: "tour-key" });
  private readonly cap = h("div");
  private readonly shown = new Eased(0, 0.09);
  private readonly press = new Eased(0, 0.07);
  private readonly keyShown = new Eased(0, 0.07);
  private readonly keyDown = new Eased(0, 0.035);
  /** Alt stands beside the hand, clear of the tab it may be carrying. */
  private readonly away = new Eased(26, 0.09);
  private keyOf: "alt" | "escape" = "escape";
  private paper: { els: HTMLElement[]; from: Point; at: number } | null = null;

  constructor() {
    this.pointer.id = "tour-pointer";
    this.pointer.setAttribute("width", "20");
    this.pointer.setAttribute("height", "24");
    const shape = document.createElementNS(SVG, "polygon");
    shape.setAttribute("points", "0,0 0,15 4,11 7,18 9,17 6,10 12,10");
    shape.setAttribute("transform", "scale(1.15)");
    shape.setAttribute("fill", "#fff");
    shape.setAttribute("stroke", "#000");
    shape.setAttribute("stroke-linejoin", "round");
    this.pointer.append(shape);
    this.keyEl.append(this.cap);
    this.el.append(this.ring, this.pointer, this.keyEl);
    this.draw({ x: 0, y: 0 }, 0);
  }

  pointerVisible(on: boolean) {
    this.shown.to = on ? 1 : 0;
  }

  key(what: Key | null, of: "alt" | "escape" = this.keyOf) {
    if (of !== this.keyOf || !this.cap.textContent) {
      this.keyOf = of;
      this.cap.textContent = of === "alt" ? "Alt" : "esc";
    }
    if (what === "show") {
      this.keyShown.to = 1;
      this.keyDown.to = 0;
      this.away.value = this.away.to = 26;
    } else if (what === "down") this.keyDown.to = 1;
    else if (what === "up") this.keyDown.to = 0;
    else {
      this.keyShown.to = 0;
      this.keyDown.to = 0;
    }
  }

  confetti(from: Point) {
    if (reducedMotion()) return;
    this.dropPaper();
    const els = Array.from({ length: PAPER.count }, (_, i) => {
      const el = h("div", { class: "tour-paper" });
      el.style.background = PAPER_COLOURS[i % PAPER_COLOURS.length] ?? "#fff";
      return el;
    });
    this.el.append(...els);
    this.paper = { els, from, at: 0 };
  }

  private dropPaper() {
    for (const el of this.paper?.els ?? []) el.remove();
    this.paper = null;
  }

  /** Everything out, at the pace it came in. */
  fade() {
    this.pointerVisible(false);
    this.key(null);
  }

  /**
   * One frame. `at` is the pointer; `carried` the island in its hand, which the
   * key keeps clear of; `width` the display's.
   */
  frame(dt: number, at: Point, pressed: boolean, carried: { rect: Rect; isTab: boolean } | null, width: number) {
    this.press.to = pressed ? 1 : 0;
    this.shown.step(dt);
    this.press.step(dt);
    this.keyShown.step(dt);
    this.keyDown.step(dt);
    // The key goes with the hand, which on a side is behind the tab. Let go, it
    // stays where it is: the island is under where it would be.
    if (this.keyOf === "alt" && carried) {
      this.away.to = 26;
      if (carried.isTab) {
        const r = carried.rect;
        this.away.to = r.x + r.w - at.x + 12;
        if (at.x + this.away.to + KEY_W > width - 8) this.away.to = r.x - at.x - 12 - KEY_W;
      }
    }
    this.away.step(dt);
    this.draw(at, width);
    if (this.paper) {
      const p = this.paper;
      p.at += dt;
      if (p.at > PAPER.seconds) this.dropPaper();
      else {
        p.els.forEach((el, i) => {
          const f = paperAt(i, p.at);
          el.style.transform = `translate(${p.from.x + f.x}px, ${p.from.y + f.y}px) rotate(${f.turn}rad) scaleY(${f.flip})`;
          el.style.opacity = String(f.alpha);
        });
      }
    }
  }

  private draw(at: Point, width: number) {
    const seen = this.shown.value;
    this.pointer.style.transform = `translate(${at.x}px, ${at.y}px)`;
    this.pointer.style.opacity = String(seen);
    const press = this.press.value;
    this.ring.style.transform = `translate(${at.x}px, ${at.y}px) scale(${0.5 + 0.5 * press})`;
    this.ring.style.opacity = String(seen * press);
    const k = this.keyShown.value;
    this.keyEl.style.display = k > 0.001 ? "" : "none";
    if (k > 0.001) {
      const x = Math.min(Math.max(at.x + this.away.value, 8), Math.max(8, width - KEY_W - 8));
      const y = at.y + 30;
      this.keyEl.style.transform = `translate(${x}px, ${y}px) scale(${1 - 0.05 * this.keyDown.value})`;
      this.keyEl.style.opacity = String(k);
      const d = this.keyDown.value;
      this.cap.style.transform = `translateY(${3 * d}px)`;
      this.cap.style.background = `rgb(${255 - 32 * d},${255 - 28 * d},255)`;
    }
  }
}

/** The user's turn: the light of a sent message, in white, for as long as the
 *  walkthrough waits for the island to be taken. */
export class TourLight {
  /** Straight on the island's black, and around the island, behind it. */
  readonly wash = h("div", { class: "tour-wash" });
  readonly halo = h("div", { class: "tour-halo" });
  private readonly shape = h("div");
  private on: number | null = null;
  private off: number | null = null;
  private hopped = -1;
  private at: Place | null = null;

  constructor() {
    this.halo.append(this.shape);
    this.hide();
  }

  get lit(): boolean {
    return this.on != null && this.off == null;
  }

  set(lit: boolean) {
    if (lit === this.lit) return;
    if (!lit) {
      this.off = performance.now();
      return;
    }
    this.on = performance.now();
    this.off = null;
    this.hopped = -1;
  }

  place(at: Place) {
    this.at = at;
  }

  private hide() {
    this.wash.style.display = "none";
    this.halo.style.display = "none";
  }

  /** One frame. True as a wave reaches Mochi, who hops for it. */
  beat(): boolean {
    if (this.on == null) return false;
    const now = performance.now();
    const t = (now - this.on) / 1000;
    const level = pulseLevel(t, this.off == null ? null : (now - this.off) / 1000);
    if (this.off != null && level <= 0) {
      this.on = this.off = null;
      this.hide();
      return false;
    }
    this.paint(t, level);
    const wave = pulseWave(t).number;
    if (this.off != null || wave === this.hopped) return false;
    this.hopped = wave;
    return true;
  }

  private paint(t: number, level: number) {
    const at = this.at;
    if (!at || at.w < 1 || at.h < 1) return;
    const u = pulseWave(t).at;
    const still = reducedMotion();
    const wash = this.wash.style;
    // Standing still it would only be in the way of what the island says.
    wash.display = still ? "none" : "";
    if (!still) {
      wash.inset = `${-at.pad}px`;
      wash.clipPath = at.clipped ? "" : `path("${at.outline}")`;
      wash.opacity = String(pulseFlood(u) * level);
      // From half way up the far end: a source as tall as the island is.
      wash.background = washGradient(at, { w: 0, h: 1e4 }, u, false, WHITE.near, WHITE.far);
    }
    const lit = level * (still ? 0.85 : pulseHalo(u));
    const halo = this.halo.style, shape = this.shape.style;
    halo.display = "";
    halo.left = `${at.x}px`;
    halo.top = `${at.y}px`;
    halo.width = `${at.w}px`;
    halo.height = `${at.h}px`;
    const glow = (px: number, k: number) => `drop-shadow(0 0 ${px}px ${rgba([255, 255, 255], lit * k)})`;
    // The dark last: on a white window the white would be lost without it.
    halo.filter = `${glow(2, 1)} ${glow(6, 1)} ${glow(13, 0.9)} drop-shadow(0 0 11px ${rgba([0, 0, 0], lit * 0.3)})`;
    shape.inset = `${-at.pad}px`;
    shape.clipPath = `path("${at.outline}")`;
  }
}
