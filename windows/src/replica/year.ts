// The turn of the year on a copy of the island — the Mac's NewYearCopy.swift.
//
// The live island's page says it is on (`YearOn`), and Rust gives the copy the
// window an open card has. From there everything is worked out from the time, as
// on the island itself: the same card, light and fireworks at the same instant,
// where this display keeps its own island. Replica draws the island they are
// on, which opens to `up` and folds back.

import { TAB_CONTENT_DELAY_MS, TAB_CONTENT_FADE_MS, TAB_CONTENT_LEAVE_MS, TAB_MORPH_MS, clamp } from "../core/anim";
import { EXPANDED_W } from "../core/layout";
import { reducedMotion } from "../core/motion";
import { YEAR_FADE_OUT_MS, cardAt, goneAt, stageFor, type Box } from "../core/newYear";
import { replicaAnchor, type ReplicaLayout, type YearOn } from "../core/replica";
import { NewYear, NewYearLayer } from "../island/newYear";
import type { Place } from "../island/timerLight";
import { h } from "../views/dom";
import { buildNewYear } from "../views/newYear";
import type { ViewHost } from "../views/views";

const clock = (): number => Date.now() / 1000;
/** How long after the news of it the copy stands where its new window will have
 *  it: out of sight in the old one, rather than somewhere else in the new. */
const WINDOW_MS = 400;
/** Opened longer ago than this, a copy that has only now got to it does not
 *  open: it is open. */
const OPENING_S = 1;

export class ReplicaYear {
  /** The card's height, or null with the island at rest. */
  up: number | null = null;
  /** The card is folding: how tall it was, and since when. */
  fold: { height: number; at: number } | null = null;
  /** The card came up on its own spring, not halfway through. */
  opens = false;

  private readonly layer = new NewYearLayer();
  private readonly views = h("div", { id: "views" });
  private readonly content = h("div", { id: "content", class: "bare" }, this.views);
  private card: ViewHost | null = null;
  private on: YearOn | null = null;
  /** The island is somewhere else, or it is not the same showing: its fireworks are to be thrown again. */
  private moved = true;
  private toldAt = -Infinity;
  private openedAt = -Infinity;
  private lit = false;
  /** The live island is on this display. */
  private aside = false;

  constructor(root: HTMLElement, clip: HTMLElement) {
    // Drawn with the island, frame by frame, not on a loop of its own.
    NewYear.drawer = null;
    root.append(this.layer.sky, this.layer.el);
    clip.append(this.content);
    Object.assign(this.content.style, { transition: "none", display: "none", right: "auto", bottom: "auto" });
  }

  /** Frames are wanted, and the window with them. Not under the live island. */
  get isOn(): boolean {
    return this.fold != null || (this.on != null && !this.aside && clock() < goneAt(this.on.show) + OPENING_S);
  }

  /** The card is up, or the island is on its way back from it. */
  get isMoving(): boolean {
    return this.up != null || this.fold != null;
  }

  tell(on: YearOn | null) {
    if (on && !this.on) this.toldAt = performance.now();
    this.on = on;
    this.moved = true;
  }

  /** Its display keeps it somewhere else, or the live island came or went: as
   *  it is now, with nothing on its way. */
  relaid(layout: ReplicaLayout) {
    this.moved = true;
    this.look(layout);
    this.fold = null;
  }

  /** The window is the one an open card has, or is about to be. */
  inPanel(layout: ReplicaLayout): boolean {
    return this.hasPanel(layout) || (this.on != null && performance.now() - this.toldAt < WINDOW_MS);
  }

  private hasPanel({ rest, panel }: ReplicaLayout): boolean {
    return window.innerWidth > (rest.width + panel.width) / 2;
  }

  /** What there is to be now: `up`, and what goes with it. */
  look(layout: ReplicaLayout) {
    const { on } = this, now = performance.now();
    this.aside = layout.live;
    if (this.fold && now - this.fold.at >= TAB_MORPH_MS) this.fold = null;
    const plays = on != null && !layout.live && this.hasPanel(layout) && clock() < goneAt(on.show);
    if (plays && this.moved) {
      const anchor = replicaAnchor(layout), work = workIn(layout);
      NewYear.mirror(on, (grown) => stageFor(anchor, work, grown), seedOf(layout.key));
    } else if (!plays && NewYear.isMoving) NewYear.still();
    this.moved = !plays;

    const up = plays ? cardAt(on.show, clock()) : null;
    if (up === this.up) return;
    if (this.up == null && on) {
      this.opens = clock() - on.show.opened < OPENING_S;
      this.openedAt = this.opens ? now : -Infinity;
      this.fold = null;
      // Its words are measured and translated as it is built.
      this.card = buildNewYear({ collapse: () => {} });
      this.card.el.classList.add("on");
      this.views.replaceChildren(this.card.el);
    } else if (up == null && this.up != null && !reducedMotion()) {
      this.fold = { height: this.up, at: now };
    }
    this.up = up;
  }

  /** The card, the light and the fireworks, on the island as it is this frame. */
  paint(at: Place, layout: ReplicaLayout) {
    const { up, fold } = this, st = this.content.style, now = performance.now();
    const seen = up != null ? 1 : fold ? clamp(1 - (now - fold.at) / YEAR_FADE_OUT_MS, 0, 1) : 0;
    st.display = seen > 0 ? "" : "none";
    if (seen > 0) {
      // Folding it keeps the size it had, and shrinks as one with the island.
      const w = fold ? EXPANDED_W : at.width, tall = fold?.height ?? at.height;
      NewYear.size = { w, h: tall };
      st.width = `${w}px`;
      st.height = `${tall}px`;
      st.left = `${(at.width - w) / 2}px`;
      st.top = `${(at.height - tall) / 2}px`;
      st.transform = fold ? `scale(${Math.min(1, at.width / w, at.height / tall)})` : "";
      st.opacity = String(seen * seen * (3 - 2 * seen));
      this.card?.tick?.(now);
    }
    this.layer.place(at, () => workIn(layout));
    if (NewYear.isMoving || this.lit) this.lit = this.layer.draw();
  }

  /** How much of Mochi is seen: the card has its own, in a hat. */
  get mochi(): number {
    const now = performance.now();
    if (this.up != null) return clamp(1 - (now - this.openedAt) / 150, 0, 1);
    return this.fold ? clamp((now - this.fold.at - YEAR_FADE_OUT_MS + 100) / 200, 0, 1) : 1;
  }

  /** The tab's column is on its way out from under the card. */
  get columnLeaves(): boolean {
    return this.up != null && performance.now() - this.openedAt < TAB_CONTENT_LEAVE_MS;
  }

  /** Out as the card opens, and back once it has nearly folded. */
  fadeColumn(el: HTMLElement) {
    if (this.up != null) {
      el.style.transition = `opacity ${TAB_CONTENT_LEAVE_MS}ms ease-out`;
      el.style.opacity = "0";
      return;
    }
    el.style.transition = "none";
    if (this.fold) {
      el.style.opacity = "0";
      void el.offsetWidth;
      el.style.transition = `opacity ${TAB_CONTENT_FADE_MS}ms ease-out ${TAB_CONTENT_DELAY_MS}ms`;
    }
    el.style.opacity = "1";
  }
}

/** The display's work area, in the space of an open card's window. */
function workIn({ work, panel }: ReplicaLayout): Box {
  return { x: work.x - panel.x, y: work.y - panel.y, w: work.width, h: work.height };
}

/** No two displays throw the same fireworks, and one always the same. */
function seedOf(key: string): number {
  let seed = 7;
  for (const c of key) seed = (seed * 31 + c.charCodeAt(0)) % 2147483646;
  return seed + 1;
}
