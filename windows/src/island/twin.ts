// The half that is not in the hand, and everything drawn around it — the
// Mac's IslandCarryOverlay: two shapes parting and joining through a neck, the
// green line round a display that can take the copy, the words under the hand.
//
// Drawn on the surface the island is carried on, under the island itself. What
// the half holds is a resting copy's own drawing (src/replica/replica.ts), so
// it is the island that rests there and nothing changes when the copy's window
// takes over from it.

import { type IslandAnchor, type Rect, form as formOf, radiusCss, squareEdge } from "../core/anchor";
import { clamp } from "../core/anim";
import type { Flight, Hint } from "../core/carryTwin";
import { t } from "../core/i18n";
import { ROUNDED_CORNER } from "../core/layout";
import { type Blob, type MitosisFrame, homeward, intoHand, split } from "../core/mitosis";
import type { ReplicaLayout, RestingState } from "../core/replica";
import { CORNER_RADIUS, EAR_RADIUS, outlinePath } from "../core/tab";
import { Replica } from "../replica/replica";
import { h } from "../views/dom";

const SVG = "http://www.w3.org/2000/svg";

/** 0 until the half is most of the way home, then up to 1. */
const late = (k: number) => clamp((k - 0.75) / 0.25, 0, 1);

export const blobOf = (r: Rect): Blob => ({ cx: r.x + r.w / 2, cy: r.y + r.h / 2, w: r.w, h: r.h });
export const rectOf = (b: Blob): Rect => ({ x: b.cx - b.w / 2, y: b.cy - b.h / 2, w: b.w, h: b.h });

export function flightFrame(f: Flight, k: number, hand: Blob, home: Blob): MitosisFrame {
  return f.kind === "split" ? split(k, hand, home)
    : f.kind === "intoHand" ? intoHand(k, hand, home) : homeward(k, hand, home);
}

/** The island's silhouette in `r`: loose at 0, and at 1 the island at rest there. */
function silhouette(r: Rect, anchor: IslandAnchor, tab: boolean, settled: number): string {
  const corner = Math.min(ROUNDED_CORNER, r.w / 2, r.h / 2);
  if (tab) {
    return outlinePath(r.w, r.h, anchor.dock?.side === "right", EAR_RADIUS * settled,
                       corner + (CORNER_RADIUS - corner) * settled);
  }
  // A rounded rectangle, square on its bezel once it is there.
  const loose = corner * (1 - settled);
  const [tl, tr, br, bl] = cornersOf(anchor, corner, loose);
  const n = (v: number) => Math.round(v * 100) / 100;
  const arc = (rad: number, x: number, y: number) => (rad > 0 ? `A${n(rad)} ${n(rad)} 0 0 1 ${n(x)} ${n(y)}` : "");
  return [`M${n(tl)} 0`, `L${n(r.w - tr)} 0`, arc(tr, r.w, tr), `L${n(r.w)} ${n(r.h - br)}`, arc(br, r.w - br, r.h),
          `L${n(bl)} ${n(r.h)}`, arc(bl, 0, r.h - bl), `L0 ${n(tl)}`, arc(tl, tl, 0), "Z"].filter(Boolean).join(" ");
}

function cornersOf(anchor: IslandAnchor, r: number, b: number): [number, number, number, number] {
  switch (squareEdge(anchor)) {
    case "top": return [b, b, r, r];
    case "bottom": return [r, r, b, b];
    case "left": return [b, r, r, b];
    case "right": return [r, b, b, r];
    default: return [r, r, r, r];
  }
}

export interface TwinHome {
  /** The resting island there, on the surface. */
  rect: Rect;
  anchor: IslandAnchor;
  layout: ReplicaLayout;
}

export class TwinLayer {
  /** Under the island: the goo, then the half and what it holds. */
  readonly el = h("div", { id: "carry-twin" });
  /** Over everything: the display's line, and the words. */
  readonly over = h("div", { id: "carry-over" });
  private readonly ring = h("div", { id: "carry-ring" });
  private readonly pill = h("div", { id: "carry-hint" });
  private readonly half = h("div", { class: "carry-half" });
  private readonly inner = h("div", { class: "carry-half-inner" });
  private readonly goo: SVGSVGElement;
  private readonly bodies: [SVGPathElement, SVGPathElement];
  private readonly neck: SVGLineElement;
  private replica: Replica | null = null;
  private home: TwinHome | null = null;
  private hintShown: Hint | null = null;

  constructor() {
    const make = <K extends keyof SVGElementTagNameMap>(tag: K) => document.createElementNS(SVG, tag);
    this.goo = make("svg");
    this.goo.setAttribute("class", "carry-goo");
    // Two black shapes through a blur and a hard threshold: near enough to each
    // other they share an outline, which is the neck.
    const filter = make("filter");
    filter.id = "carry-goo-filter";
    for (const [k, v] of [["x", "-20%"], ["y", "-20%"], ["width", "140%"], ["height", "140%"]]) filter.setAttribute(k, v);
    const blur = make("feGaussianBlur");
    blur.setAttribute("stdDeviation", "6");
    const cut = make("feColorMatrix");
    cut.setAttribute("values", "0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 0 40 -19.5");
    filter.append(blur, cut);
    const group = make("g");
    group.setAttribute("filter", "url(#carry-goo-filter)");
    this.bodies = [make("path"), make("path")];
    this.neck = make("line");
    this.neck.setAttribute("stroke", "#000");
    this.neck.setAttribute("stroke-linecap", "round");
    group.append(...this.bodies, this.neck);
    this.goo.append(filter, group);
    this.half.append(this.inner);
    this.el.append(this.goo, this.half);
    this.over.append(this.ring, this.pill);
    this.hide();
  }

  /** What it draws from here on: the island that rests at `home`. */
  begin(home: TwinHome, resting: RestingState) {
    this.home = home;
    if (!this.replica) this.replica = new Replica(this.inner, () => {}, true);
    this.inner.style.width = `${home.layout.rest.width}px`;
    this.inner.style.height = `${home.layout.rest.height}px`;
    this.replica.boot(home.layout, resting);
  }

  /** The same island, seen from another display's surface. */
  moveHome(rect: Rect) {
    if (this.home) this.home = { ...this.home, rect };
  }

  setResting(resting: RestingState) {
    if (this.shown) this.replica?.setResting(resting);
  }

  get shown(): boolean {
    return this.half.style.display !== "none";
  }

  /** The half in the air, and the neck between the two. `joins`: something stands at home for it to join. */
  fly(f: Flight, step: MitosisFrame, hand: Rect, joins: boolean) {
    const home = this.home;
    if (!home) return;
    const tab = formOf(home.anchor) === "tab";
    if (f.kind === "homeward") {
      // The island itself is what flies; the copy stands at home and waits.
      if (joins) this.stand();
      else this.half.style.display = "none";
    } else {
      this.place(rectOf(step.half), late(step.home), tab, clamp(step.home * 1.25, 0, 1));
    }
    const other = f.kind === "homeward" ? home.rect : hand;
    if (step.neck <= 0.5 || (f.kind === "homeward" && !joins)) {
      this.goo.style.display = "none";
      return;
    }
    const half = rectOf(step.half);
    const settled = f.kind === "homeward" ? 1 : 0;
    this.goo.style.display = "";
    this.body(0, half, home.anchor, tab, late(step.home));
    this.body(1, other, home.anchor, tab, settled);
    this.neck.setAttribute("x1", String(other.x + other.w / 2));
    this.neck.setAttribute("y1", String(other.y + other.h / 2));
    this.neck.setAttribute("x2", String(step.half.cx));
    this.neck.setAttribute("y2", String(step.half.cy));
    this.neck.setAttribute("stroke-width", String(step.neck));
  }

  /** At rest at home, for as long as the other half is in the hand. */
  stand() {
    const home = this.home;
    if (!home) return;
    this.goo.style.display = "none";
    this.place(home.rect, 1, formOf(home.anchor) === "tab", 1);
  }

  /** Both halves feel the neck snap. */
  jolt(keyframes: Keyframe[], ms: number) {
    if (this.shown) this.half.animate(keyframes, { duration: ms });
  }

  hide() {
    this.goo.style.display = "none";
    this.half.style.display = "none";
  }

  /** The green line round the display, and the words under the hand. */
  mark(can: boolean, hot: boolean, hint: Hint | null, hand: Rect, screen: { width: number; height: number }) {
    this.ring.classList.toggle("on", can);
    this.ring.classList.toggle("hot", hot);
    if (hint !== this.hintShown) {
      this.hintShown = hint;
      if (hint) {
        this.pill.textContent = hint === "hold" ? t("Hold Alt to duplicate")
          : hint === "everywhere" ? t("Already on every display")
          : hint === "here" ? t("Let go to duplicate here") : t("Take it to another display");
        this.pill.classList.toggle("here", hint === "here");
      }
      this.pill.classList.toggle("on", hint != null);
    }
    if (!hint) return;
    // Under the island, or over it where there is nothing under it.
    const below = hand.y + hand.h + 12 + 24 < screen.height;
    const cx = clamp(hand.x + hand.w / 2, 110, Math.max(110, screen.width - 110));
    this.pill.style.left = `${cx}px`;
    this.pill.style.top = `${below ? hand.y + hand.h + 12 : hand.y - 12 - 24}px`;
  }

  end() {
    this.hide();
    this.ring.classList.remove("on", "hot");
    this.pill.classList.remove("on");
    this.hintShown = null;
    this.home = null;
    this.replica?.rest();
  }

  private body(i: 0 | 1, r: Rect, anchor: IslandAnchor, tab: boolean, settled: number) {
    this.bodies[i].setAttribute("d", silhouette(r, anchor, tab, settled));
    this.bodies[i].setAttribute("transform", `translate(${r.x} ${r.y})`);
  }

  private place(r: Rect, settled: number, tab: boolean, content: number) {
    const home = this.home;
    if (!home) return;
    const st = this.half.style;
    st.display = "";
    st.left = `${r.x}px`;
    st.top = `${r.y}px`;
    st.width = `${r.w}px`;
    st.height = `${r.h}px`;
    const whole = settled >= 1;
    // At rest it is exactly the copy that stands there, ears and all: nothing
    // is cut. In the air it is its own shape, and what it holds never leaves it.
    st.clipPath = whole ? "" : `path("${silhouette(r, home.anchor, tab, settled)}")`;
    st.background = whole ? "none" : "#000";
    st.borderRadius = tab || whole ? "" : radiusCss(home.anchor, ROUNDED_CORNER, ROUNDED_CORNER * (1 - settled));
    const rest = home.layout.rest;
    const fit = Math.min(1, r.w / Math.max(1, rest.width), r.h / Math.max(1, rest.height));
    this.inner.style.transform = `translate(-50%, -50%) scale(${fit})`;
    this.inner.style.opacity = String(content);
  }
}
