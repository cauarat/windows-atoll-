// The time left, in the compact bar, while the island is closed: the ring and
// the figures, or a bell once the time is up — port of `CompactTimerBadge` in
// FocusTimerView.swift.
//
// The island's own bar and its resting copies on the other displays both draw
// this one, so they cannot say different things.

import { clamp } from "../core/anim";
import { reducedMotion } from "../core/motion";
import { FocusTimer, TIMER_COLOR } from "../core/timer";
import { clock, nextTick } from "../core/timerFace";
import { LAST_S } from "../core/timerLight";
import { TimerRing } from "../island/timerLight";
import { h, svg } from "./dom";
import { ICONS } from "./icons";

/** How much of the bar's right end is its own: what is right of the notch on a
 *  Mac, and as much here. A click there is a click on the timer. */
export const BADGE_REACH = 80;
/** Over an hour, there are more figures and less room. */
const HOUR_S = 3599;

const GREY = "#8E939C";
const ALARM = "#FF9F0A";
const LAST = "#FFE2A0";

/** Each of the last ten numbers lands a little big and settles. */
export function pop(el: HTMLElement) {
  if (reducedMotion()) return;
  el.animate([{ transform: "scale(1.12)" }, { transform: "none" }], { duration: 500, easing: "ease" });
}

export class TimerBadge {
  readonly el = h("div", { id: "compact-timer" });

  private readonly ring = new TimerRing(7, 2.4);
  private readonly ringBox = h("span", { class: "ring" }, this.ring.el);
  private readonly bell = h("span", { class: "bell" }, svg(ICONS.bell, 15));
  private readonly figures = h("span", { class: "figures" });

  private on = false;
  /** Only the figures: a docked bar has no room for more. */
  private narrow = false;
  /** The number last popped, or 0 when it is not one of the last ten. */
  private popped = 0;
  private next: number | null = null;

  constructor() {
    this.el.append(this.ringBox, this.bell, this.figures);
    this.ring.setLive(false);
  }

  /** Whether it is there, and what the timer says now. */
  sync(on: boolean, narrow: boolean) {
    this.on = on;
    this.narrow = narrow;
    this.el.style.opacity = on ? "1" : "0";
    this.draw();
  }

  /** `w` × `h` is the bar; a docked one says where the badge's own slot is. */
  place(w: number, h: number, slot: { x: number; y: number } | null) {
    const { style } = this.el;
    if (slot) {
      // A tab is narrower than the clock: it shrinks to fit, down to six
      // tenths — the Mac's `minimumScaleFactor`.
      const fit = clamp((w - 4) / (this.el.offsetWidth || 1), 0.6, 1);
      style.left = `${slot.x}px`;
      style.top = `${slot.y}px`;
      style.transform = `translate(-50%, -50%) scale(${fit})`;
    } else {
      style.left = `${w - BADGE_REACH}px`;
      style.top = `${h / 2 - 16}px`;
      style.transform = "";
    }
  }

  private draw() {
    if (this.next != null) window.clearTimeout(this.next);
    this.next = null;
    if (!this.on) {
      this.popped = 0;
      this.ring.setLive(false);
      return;
    }
    const { isActive, isRinging, isPaused } = FocusTimer;
    const left = FocusTimer.shown, last = left <= LAST_S && isActive;
    const number = Math.ceil(left);
    const text = last ? String(number) : clock(left);
    if (this.figures.textContent !== text) this.figures.textContent = text;

    const ringed = !this.narrow && isActive && !last;
    this.ringBox.style.display = ringed ? "" : "none";
    this.ring.setLive(ringed);
    this.bell.style.display = isRinging ? "" : "none";
    this.figures.style.display = this.narrow && isRinging ? "none" : "";
    this.el.classList.toggle("narrow", this.narrow);
    this.el.classList.toggle("hours", !this.narrow && left > HOUR_S);
    this.el.classList.toggle("last", !this.narrow && last);
    this.el.style.color = isRinging ? ALARM : isPaused ? GREY : last ? LAST : TIMER_COLOR[FocusTimer.kind];

    const popping = last && !this.narrow ? number : 0;
    if (popping && popping !== this.popped) pop(this.figures);
    this.popped = popping;
    if (FocusTimer.isRunning) this.next = window.setTimeout(() => this.draw(), nextTick(FocusTimer.remaining) * 1000);
  }
}
