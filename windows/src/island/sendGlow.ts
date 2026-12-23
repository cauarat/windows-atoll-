// Whether the message just sent went, for everything that shows it: the
// island's black, the arrow that was pressed, the field, and Mochi.
//
// The arithmetic is core/sendGlow.ts; this is the state and the elements
// around it. The twin of SendGlow.swift.
//
// One of it, because there is one island: the resting copies on the other
// displays light up with it (`RestingState.glow`). Nothing ticks unless there
// is something to say — `notice` is null the moment the light is out, and
// every loop here ends with it.

import { t } from "../core/i18n";
import { EXPANDED_W } from "../core/layout";
import {
  AFTER_CLOSING_S, FEATHER, FLIGHT, HALO, HOLD_S, STRENGTH,
  disc, goneAt, grow, light, mix, palette, reach, span, stroke, swell, type Arrow, type Glow, type RGB,
} from "../core/sendGlow";
import { State } from "../core/state";
import { h, svg } from "../views/dom";
import { ICONS } from "../views/icons";

export interface Notice extends Glow {
  /** What was being answered: a message's id, or a person's. */
  key: string;
  name: string;
  /** The card closes once this has been read. */
  closes: boolean;
}

/** The clock every frame is drawn from: the copies' windows share it. */
const now = (): number => Date.now() / 1000;

class SendGlowState {
  notice: Notice | null = null;
  /** The light is going out over a card that stays: what it covered is coming back. */
  fading = false;
  /** A message went, or did not: Mochi hops. */
  onReact: ((sent: boolean) => void) | null = null;

  /** A message is on its way, and from which kind of card. */
  private sending: { closes: boolean } | null = null;
  /** Somebody closed the card by hand: nothing here holds it any more. */
  private letGo = false;
  private arrows = new Map<string, Arrow>();
  private timer: number | null = null;

  // ── What the cards say ──────────────────────────────────────────────────────

  /** The arrow was pressed. A light still on goes out first. */
  begin(key: string, closes: boolean, button: HTMLElement) {
    this.cut();
    this.letGo = false;
    this.sending = { closes };
    const island = button.closest("#island")?.getBoundingClientRect();
    const mine = button.getBoundingClientRect();
    this.arrows.clear();
    if (island && mine.width > 0) {
      this.arrows.set(key, {
        w: island.right - (mine.left + mine.right) / 2,
        h: island.bottom - (mine.top + mine.bottom) / 2,
      });
    }
  }

  /** It went. */
  sent(key: string, name: string, closes: boolean) {
    this.show(key, name, true, closes);
  }

  /** It did not. The card stays, whatever it would have done. */
  failed(key: string, name: string) {
    this.show(key, name, false, false);
  }

  /**
   * Waits until a sent message has been seen to go. False when the card was
   * closed in the meantime, or shows something else: it is not ours to close.
   */
  async held(key: string): Promise<boolean> {
    await new Promise((done) => window.setTimeout(done, HOLD_S * 1000));
    const n = this.notice;
    return n != null && n.key === key && n.closes && !this.letGo
      && n.times.fadeFrom === null && State.mode === "expanded";
  }

  /** The card has something else to show instead of closing. */
  handOn() {
    this.letGo = true;
    const n = this.notice;
    if (!n || n.times.fadeFrom !== null) return;
    n.times.fadeFrom = now();
    this.schedule();
  }

  /** The card is closing, by itself or by hand. */
  release() {
    this.letGo = true;
  }

  /** Something was typed. It is worth more than the light is. */
  typed(key: string | null | undefined, words: string) {
    const n = this.notice;
    if (!n || n.key !== key || (!words && n.sent)) return;
    this.cut();
  }

  // ── What the island asks ────────────────────────────────────────────────────

  /** A card that closes itself, not done yet: neither a timer nor another message takes it away. */
  holdsCard(): boolean {
    if (this.letGo || State.mode !== "expanded") return false;
    if (this.sending) return this.sending.closes;
    const n = this.notice;
    if (!n) return false;
    if (!n.sent) return State.view !== "overview";
    return n.closes && n.times.fadeFrom === null;
  }

  /** Home, while a message is on its way from it or is being said not to have gone. */
  holdsHome(): boolean {
    if (this.letGo || State.mode !== "expanded") return false;
    return this.sending != null || this.notice?.sent === false;
  }

  /** The card folded, whoever folded it: the light goes with it, a moment behind. */
  cardClosed() {
    this.sending = null;
    const n = this.notice;
    if (!n || !n.closes || n.times.fadeFrom !== null) return;
    n.times.fadeFrom = now() + AFTER_CLOSING_S;
    this.schedule();
  }

  /** How long the light still has, ms: the window waits for it before it shrinks to the bar. */
  get left(): number {
    const gone = this.notice ? goneAt(this.notice.times) : null;
    return gone === null ? 0 : Math.max(0, (gone - now()) * 1000);
  }

  /** What the resting copies draw. */
  get glow(): Glow | null {
    const n = this.notice;
    return n ? { sent: n.sent, times: { ...n.times }, arrow: n.arrow } : null;
  }

  // ── What the views ask ──────────────────────────────────────────────────────

  /** The notice standing in for this field's words. */
  covering(key: string | null | undefined): Notice | null {
    const n = this.notice;
    return n && n.key === key && !this.fading ? n : null;
  }

  /** A message from this field is gone and its card is about to close. */
  isClosing(key: string | null | undefined): boolean {
    const n = this.notice;
    return n != null && n.key === key && n.sent && n.closes;
  }

  // ── Phases ──────────────────────────────────────────────────────────────────

  private show(key: string, name: string, sent: boolean, closes: boolean) {
    this.sending = null;
    const at = now();
    const waits = sent && closes && State.mode === "expanded" && !this.letGo;
    this.notice = {
      key, name, sent, closes,
      times: { at, fadeFrom: waits ? null : at + HOLD_S, cutAt: null },
      arrow: this.arrows.get(key) ?? { w: 40, h: 40 },
    };
    this.fading = false;
    this.schedule();
    State.notify();
    this.onReact?.(sent);
  }

  private cut() {
    const n = this.notice;
    if (!n || n.times.cutAt !== null) return;
    n.times.cutAt = now();
    this.fading = true;
    this.schedule();
    State.notify();
  }

  private schedule() {
    if (this.timer != null) window.clearTimeout(this.timer);
    this.timer = null;
    const n = this.notice;
    const gone = n ? goneAt(n.times) : null;
    if (!n || gone === null) return;
    const wait = (until: number, then: () => void) => {
      this.timer = window.setTimeout(then, Math.max(0, until - now()) * 1000);
    };
    // A frame past the end, so the last one drawn is dark.
    const out = () => wait(gone + 0.03, () => this.end());
    if (n.closes || this.fading || n.times.fadeFrom === null) out();
    else wait(n.times.fadeFrom, () => {
      this.fading = true;
      State.notify();
      out();
    });
  }

  private end() {
    this.timer = null;
    this.notice = null;
    this.fading = false;
    if (!this.sending) State.answering = null;
    State.notify();
  }
}

export const SendGlow = new SendGlowState();

// ── The island ────────────────────────────────────────────────────────────────

const stillQuery = typeof matchMedia === "function" ? matchMedia("(prefers-reduced-motion: reduce)") : null;

/** Draws on every frame while `step` says there is more to draw. */
class Loop {
  private on = false;
  constructor(private readonly step: () => boolean) {}
  start() {
    if (this.on) return;
    this.on = true;
    const frame = () => {
      this.on = this.step();
      if (this.on) requestAnimationFrame(frame);
    };
    frame();
  }
}

/** The island as it stands this frame, for the light to lie on. */
export interface Place {
  w: number;
  h: number;
  /** Where it is in its window. */
  x: number;
  y: number;
  /** Its silhouette, and how far outside the rectangle that was drawn from. */
  outline: string;
  pad: number;
  /** The island's own clip already is this silhouette. */
  clipped: boolean;
  /** The outer glow's blur in CSS px, or 0 where it has no room to spill. */
  spill: number;
}

/**
 * The colour over the island's black, and the light spilling out around it.
 *
 * `wash` is the first thing in the island, so everything it draws lies over
 * it; `halo` goes behind the island, so only what falls outside the black is
 * seen. Both are out of the page altogether while there is nothing to say.
 */
export class SendGlowLayer {
  readonly wash = h("div", { class: "send-wash" });
  readonly halo = h("div", { class: "send-halo" });
  private readonly shape = h("div");
  private glow: Glow | null = null;
  private at: Place | null = null;
  private readonly loop = new Loop(() => this.paint());

  constructor() {
    this.halo.append(this.shape);
    this.hide();
  }

  get lit(): boolean {
    return this.glow != null;
  }

  show(glow: Glow | null) {
    this.glow = glow;
    if (glow) this.loop.start();
    else this.hide();
  }

  place(at: Place) {
    this.at = at;
    if (this.glow) this.paint();
  }

  private hide() {
    this.wash.style.display = "none";
    this.halo.style.display = "none";
  }

  /** One frame. True while there will be another. */
  private paint(): boolean {
    const { glow, at } = this;
    if (!glow) return false;
    const clock = now();
    const gone = goneAt(glow.times);
    if (gone !== null && clock >= gone) {
      // Out: whoever lit it says so in a moment, and a copy may be told late.
      this.hide();
      return false;
    }
    if (!at || at.w < 1 || at.h < 1) {
      this.hide();
      return true;
    }
    const lit = light(clock, glow.times);
    const since = clock - glow.times.at;
    const colours = palette(glow.sent);

    const wash = this.wash.style;
    wash.display = "";
    wash.inset = `${-at.pad}px`;
    wash.clipPath = at.clipped ? "" : `path("${at.outline}")`;
    // Nothing travels when less motion is asked for: the light comes up where it is.
    const still = stillQuery?.matches === true;
    wash.opacity = String(lit * STRENGTH * (still ? disc(since) : 1));
    wash.background = washGradient(at, glow.arrow, since, still, colours.near, colours.far);

    const halo = this.halo.style;
    if (at.spill > 0) {
      const shape = this.shape.style;
      halo.display = "";
      halo.left = `${at.x}px`;
      halo.top = `${at.y}px`;
      halo.width = `${at.w}px`;
      halo.height = `${at.h}px`;
      // A filter's blur is the deviation itself, half of what a box-shadow's is.
      halo.filter = `drop-shadow(0 0 ${at.spill / 2}px ${rgba(colours.near, lit * grow(since) * HALO * STRENGTH)})`;
      shape.inset = `${-at.pad}px`;
      shape.clipPath = `path("${at.outline}")`;
    } else {
      halo.display = "none";
    }
    return true;
  }
}

export function rgba([r, g, b]: RGB, a: number): string {
  return `rgba(${Math.round(r)},${Math.round(g)},${Math.round(b)},${Math.round(a * 1000) / 1000})`;
}

export function washGradient(at: Place, arrow: Arrow, since: number, still: boolean, near: RGB, far: RGB): string {
  // The arrow's place, drawn in with the card as it folds.
  const k = Math.min(1, at.w / EXPANDED_W);
  const x = at.pad + at.w - arrow.w * k;
  const y = at.pad + at.h - Math.min(arrow.h * k, at.h / 2);
  const wide = span(at.w);
  const arrived = still || grow(since) >= 1;
  const out = arrived ? wide : reach(since, at.w, at.h);
  const edge = arrived ? out : Math.max(0, out - FEATHER);
  const stops: string[] = [];
  const stop = (distance: number, a: number) =>
    stops.push(`${rgba(mix(near, far, distance / wide), a)} ${Math.round(distance * 10) / 10}px`);
  stop(0, edge > 0 ? 1 : out / FEATHER);
  if (wide < edge) stop(wide, 1);
  if (edge > 0) stop(edge, 1);
  if (!arrived) stop(out, 0);
  return `radial-gradient(circle at ${Math.round(x * 10) / 10}px ${Math.round(y * 10) / 10}px, ${stops.join(", ")})`;
}

// ── The row it was sent from ──────────────────────────────────────────────────

const SVG_NS = "http://www.w3.org/2000/svg";
/** The paper plane, in px: its box, a little wider than the plane itself. */
export const PLANE_SIZE = 18;
/**
 * The two ways the button that sends is drawn — `SendButtonLook` on the Mac: a
 * small white disc with an arrow inside the field, and on a message card a
 * paper plane beside the bar, blue. The disc is what the tick takes over from,
 * and the last number how far the icon climbs for each point it flies on.
 */
const LOOKS: Record<"arrow" | "plane", { disc: RGB; icon: string; size: number; climb: number }> = {
  arrow: { disc: [245, 246, 248], icon: ICONS.arrowRight, size: 11, climb: 0 },
  plane: { disc: [27, 141, 248], icon: ICONS.plane, size: PLANE_SIZE, climb: 1 },
};
/** A tick, or a cross, in a 24-point box. */
const TICK = "M7.6 12.4 L10.6 15.4 L16.4 9.2";
const CROSS = ["M8.3 8.3 L15.7 15.7", "M15.7 8.3 L8.3 15.7"];

/** The arrow every message is sent with, which turns into a tick or a cross. */
export class SendArrow {
  private readonly mark = document.createElementNS(SVG_NS, "svg");
  private readonly dot = part("circle", { cx: 12, cy: 12, r: 12 });
  private readonly ring = part("circle", { cx: 12, cy: 12, r: 12, fill: "none", stroke: "rgba(255,255,255,0.9)" });
  private readonly strokes = [0, 1].map(() => part("path", {
    fill: "none", stroke: "#fff", "stroke-width": 2.4, "stroke-linecap": "round", "stroke-linejoin": "round",
    pathLength: 1,
  }));
  private readonly look: (typeof LOOKS)["arrow"];
  private readonly arrow: SVGSVGElement;
  private readonly el: HTMLElement;
  private key: string | null = null;
  private readonly loop = new Loop(() => this.paint());

  constructor(button: HTMLElement, look: keyof typeof LOOKS = "arrow") {
    this.look = LOOKS[look];
    this.arrow = svg(this.look.icon, this.look.size);
    this.mark.setAttribute("viewBox", "0 0 24 24");
    this.mark.append(this.dot, ...this.strokes, this.ring);
    this.el = h("span", { class: "send-mark", "aria-hidden": "true" }, this.mark, this.arrow);
    this.el.style.display = "none";
    button.append(this.el);
  }

  sync(key: string | null | undefined) {
    this.key = key ?? null;
    const n = SendGlow.notice;
    if (n && n.key === this.key) this.loop.start();
    else this.el.style.display = "none";
  }

  private paint(): boolean {
    const n = SendGlow.notice;
    if (!n || n.key !== this.key) {
      this.el.style.display = "none";
      return false;
    }
    const clock = now();
    const since = clock - n.times.at;
    // On a card that closes, the tick goes with it.
    const lit = n.closes && n.times.cutAt === null ? 1 : light(clock, n.times);
    const ok = disc(since) * lit;
    this.el.style.display = "";
    this.el.style.transform = `scale(${swell(since)})`;
    this.dot.setAttribute("fill", rgba(mix(this.look.disc, palette(n.sent).disc, ok), 1));
    this.ring.setAttribute("stroke-width", String(1.5 * ok));
    this.arrow.style.transform = `translate(${FLIGHT * ok}px, ${-FLIGHT * ok * this.look.climb}px)`;
    this.arrow.style.opacity = String(1 - ok);
    // One line drawn for the tick; for the cross, one after the other.
    const paths = n.sent ? [TICK] : CROSS;
    const drawn = stroke(since) * paths.length;
    this.strokes.forEach((el, i) => {
      const here = Math.min(1, Math.max(0, drawn - i));
      el.setAttribute("d", paths[i] ?? "");
      el.setAttribute("stroke-dasharray", `${here} 2`);
      // A round cap shows even on a line with no length.
      el.setAttribute("opacity", String(here > 0 ? ok : 0));
    });
    return true;
  }
}

function part(name: "circle" | "path", attrs: Record<string, string | number>): SVGElement {
  const el = document.createElementNS(SVG_NS, name);
  for (const [k, v] of Object.entries(attrs)) el.setAttribute(k, String(v));
  return el;
}

/**
 * The field, with "Sent to Ana" standing in for its words. What was typed
 * waits underneath, cursor and all, and comes back with the dark.
 */
export class SendField {
  readonly el: HTMLElement;
  private readonly said = h("span", { class: "send-said" });

  constructor(field: HTMLElement) {
    this.el = h("div", { class: "send-field" }, field, this.said);
  }

  sync(key: string | null | undefined) {
    const n = SendGlow.covering(key);
    // The words are left as they were, for the label to go out on.
    if (n) this.said.textContent = n.sent ? t("Sent to %@", n.name) : t("Not sent to %@", n.name);
    this.el.classList.toggle("covered", n != null);
    this.el.classList.toggle("gone", n?.sent === true);
  }
}
