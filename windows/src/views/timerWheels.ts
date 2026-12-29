// Hours, minutes and seconds, as three wheels: scrolled, dragged, clicked on,
// or typed into — port of TimerWheels.swift. How a row looks and where a wheel
// stops are core/timerFace.ts; this is the hand on it.

import { t } from "../core/i18n";
import { reducedMotion } from "../core/motion";
import { FocusTimer, type PickerPart } from "../core/timer";
import { AROUND, ROW, TOPS, TYPING_S, row as rowAt, stop, typed } from "../core/timerFace";
import { h } from "./dom";

/** The row in the middle starts here, and its own middle is there. */
const MIDDLE_TOP = 46;
const MIDDLE = MIDDLE_TOP + ROW / 2;
/** A press that has moved this far is turning the wheel, not clicking on it. */
const DRAG_PX = 3;
/** Nothing more from the trackpad for this long: the scroll is over. */
const SETTLE_MS = 120;
/** A mouse wheel moves in clicks of this much. A trackpad does not. */
const NOTCH = 120;
/** How far back a hand's speed is measured. */
const TRAIL_MS = 90;

export interface Wheels {
  el: HTMLElement;
  /** Turns to what the picker says, by itself if anybody is looking. */
  sync(live: boolean): void;
  /** Lets go of the keyboard. */
  leave(): void;
}

/** `keyboard` asks for the keyboard, and gives it back. */
export function buildWheels(keyboard: (on: boolean) => void): Wheels {
  const el = h("div", { class: "t-wheels" });
  const wheels = [
    new Wheel(0, "hours", t("Hours"), () => FocusTimer.pickerHours, el),
    new Wheel(1, "minutes", t("Minutes"), () => FocusTimer.pickerMinutes, el),
    new Wheel(2, "seconds", t("Seconds"), () => FocusTimer.pickerSeconds, el),
  ];
  const unit = (text: string, x: number) =>
    h("span", { class: "t-unit", "aria-hidden": "true", style: `left:${x}px`, text });
  el.append(...wheels.map((w) => w.el), unit("h", 45), unit("min", 117), unit("s", 190));

  // The keyboard is asked for by a click and not by the focus: the window has
  // to have it before anything in it can hear a key.
  el.addEventListener("pointerup", (e) => {
    if (e.button !== 0) return;
    el.classList.remove("keyed");
    if (el.contains(document.activeElement)) keyboard(true);
  });
  el.addEventListener("focusout", (e) => {
    if (!(e.relatedTarget instanceof Node && el.contains(e.relatedTarget))) keyboard(false);
  });

  return {
    el,
    sync: (live) => { for (const w of wheels) w.sync(live); },
    leave() {
      const { activeElement } = document;
      if (activeElement instanceof HTMLElement && el.contains(activeElement)) activeElement.blur();
      for (const w of wheels) w.rest();
    },
  };
}

class Wheel {
  readonly el: HTMLElement;

  private readonly top: number;
  /** As many as can be seen at once, each showing the number that is there. */
  private readonly rows = Array.from({ length: 2 * AROUND + 1 }, () => h("b"));
  private readonly shows: (number | null)[] = this.rows.map(() => null);

  /** Where the wheel stands, in rows, or where it is going by itself. */
  private offset: number;
  /** Where it is seen to stand: between two rows while it turns. */
  private seen: number;
  /** Turning by itself: from where, how fast, since when, and over how long. */
  private turning: { from: number; speed: number; at: number; span: number } | null = null;
  private frame: number | null = null;

  private grabbed: { y: number; at: number; moved: boolean; trail: { y: number; at: number }[] } | null = null;
  private typing: { number: number; at: number } | null = null;
  private settling: number | null = null;

  constructor(
    index: number, private readonly part: PickerPart, name: string,
    private readonly read: () => number, private readonly wheels: HTMLElement,
  ) {
    this.top = TOPS[index];
    this.offset = this.seen = read();
    this.el = h("div", {
      class: "t-wheel", tabindex: 0, role: "spinbutton", "aria-label": name, "aria-valuemin": 0, "aria-valuemax": this.top,
    }, h("div", { class: "t-rows" }, ...this.rows));
    this.show(this.seen);
    this.el.addEventListener("pointerdown", (e) => this.pressed(e));
    this.el.addEventListener("pointermove", (e) => this.dragged(e));
    this.el.addEventListener("pointerup", (e) => this.released(e));
    this.el.addEventListener("pointercancel", () => {
      if (this.grabbed?.moved) this.roll(Math.round(this.seen));
      this.grabbed = null;
    });
    this.el.addEventListener("wheel", (e) => this.scrolled(e), { passive: false });
    this.el.addEventListener("keydown", (e) => this.keyed(e));
  }

  sync(live: boolean) {
    const value = this.read();
    this.el.setAttribute("aria-valuenow", String(value));
    // A preset, or anything else that is not a hand on this wheel.
    if (Math.round(this.offset) === value) return;
    if (live) this.roll(value, true);
    else this.jump(value);
  }

  /** Nobody is looking any more: straight to where it was going. */
  rest() {
    this.grabbed = null;
    this.stopSettling();
    this.jump(Math.round(this.offset));
  }

  // ── Turning ─────────────────────────────────────────────────────────────────

  /** Turns to a row by itself. */
  private roll(to: number, slowly = false) {
    this.stopSettling();
    const row = Math.min(this.top, Math.max(0, to));
    this.offset = row;
    if (reducedMotion()) {
      this.jump(row);
    } else {
      const now = performance.now();
      const speed = this.turning ? this.motion(now).speed : 0;
      this.turning = { from: this.seen, speed, at: now, span: slowly ? 0.5 : 0.3 };
      this.frame ??= requestAnimationFrame(this.step);
    }
    this.set(row);
  }

  /** Turned by hand, to a place that need not be a row. */
  private turn(to: number) {
    const place = Math.min(this.top, Math.max(0, to));
    this.jump(place);
    this.set(Math.round(place));
  }

  private jump(place: number) {
    this.turning = null;
    if (this.frame != null) cancelAnimationFrame(this.frame);
    this.frame = null;
    this.offset = place;
    this.show(place);
  }

  private set(row: number) {
    if (row !== this.read()) FocusTimer.setPicker(this.part, row);
  }

  private step = () => {
    this.frame = null;
    if (!this.turning) return;
    const { place, speed } = this.motion(performance.now());
    // Too little left to be seen: there.
    if (Math.abs(place - this.offset) < 0.005 && Math.abs(speed) < 0.1) {
      this.jump(this.offset);
      return;
    }
    this.show(place);
    this.frame = requestAnimationFrame(this.step);
  };

  /** SwiftUI's `.smooth(duration:)`: a spring that does not pass by, taken up
   *  from wherever the wheel was and as fast as it was going. */
  private motion(now: number): { place: number; speed: number } {
    const { from, speed, at, span } = this.turning!;
    const w = (2 * Math.PI) / span, time = Math.max(0, now - at) / 1000;
    const a = from - this.offset, b = speed + w * a, fade = Math.exp(-w * time);
    return { place: this.offset + (a + b * time) * fade, speed: (b - w * (a + b * time)) * fade };
  }

  /** The numbers, bent round the wheel. */
  private show(place: number) {
    this.seen = place;
    const middle = Math.round(place), count = this.rows.length;
    for (let n = middle - AROUND; n <= middle + AROUND; n++) {
      const which = ((n % count) + count) % count, el = this.rows[which];
      const number = n >= 0 && n <= this.top ? n : null;
      if (this.shows[which] !== number) {
        this.shows[which] = number;
        el.textContent = number == null ? "" : String(number);
      }
      const { angle, scale, opacity } = rowAt(n - place);
      el.style.transform = `translateY(${MIDDLE_TOP + (n - place) * ROW}px) perspective(260px) rotateX(${angle}deg) scale(${scale})`;
      el.style.opacity = String(opacity);
    }
  }

  // ── By hand ─────────────────────────────────────────────────────────────────

  private pressed(e: PointerEvent) {
    if (e.button !== 0) return;
    this.stopSettling();
    this.grabbed = { y: e.clientY, at: this.seen, moved: false, trail: [{ y: e.clientY, at: e.timeStamp }] };
    try {
      this.el.setPointerCapture(e.pointerId);
    } catch {
      // A pointer the page did not see go down: it turns while it is over it.
    }
  }

  private dragged(e: PointerEvent) {
    const grab = this.grabbed;
    if (!grab) return;
    const by = e.clientY - grab.y;
    if (Math.abs(by) > DRAG_PX) grab.moved = true;
    grab.trail.push({ y: e.clientY, at: e.timeStamp });
    while (grab.trail.length > 2 && e.timeStamp - grab.trail[0].at > TRAIL_MS) grab.trail.shift();
    if (grab.moved) this.turn(grab.at - by / ROW);
  }

  private released(e: PointerEvent) {
    const grab = this.grabbed;
    if (!grab) return;
    this.grabbed = null;
    if (grab.moved) {
      // From where it was a moment ago to where it is let go: a hand that
      // stopped first has no speed left.
      const from = grab.trail[0], time = e.timeStamp - from.at;
      const speed = time > 0 && time <= 2 * TRAIL_MS ? ((e.clientY - from.y) / time) * 1000 : 0;
      this.roll(stop(this.offset, -speed / ROW, this.top));
    } else {
      this.roll(this.read() + Math.round((e.clientY - this.el.getBoundingClientRect().top - MIDDLE) / ROW));
    }
    this.el.focus({ preventScroll: true });
  }

  private scrolled(e: WheelEvent) {
    e.preventDefault();
    if (e.deltaY === 0) return;
    const notches = Math.abs((e as WheelEvent & { wheelDeltaY?: number }).wheelDeltaY ?? 0) / NOTCH;
    if (this.settling == null && (e.deltaMode !== WheelEvent.DOM_DELTA_PIXEL || (notches > 0 && Number.isInteger(notches)))) {
      // A notch is a row, and a quick spin three.
      this.roll(Math.round(this.offset) + Math.min(3, Math.max(1, Math.round(notches))) * Math.sign(e.deltaY));
      return;
    }
    this.turn(this.seen + e.deltaY / ROW);
    // The fingers, and then what they left it rolling with, are over when
    // nothing more arrives.
    this.stopSettling();
    this.settling = window.setTimeout(() => {
      this.settling = null;
      this.roll(Math.round(this.seen));
    }, SETTLE_MS);
  }

  private stopSettling() {
    if (this.settling != null) window.clearTimeout(this.settling);
    this.settling = null;
  }

  // ── By keyboard ─────────────────────────────────────────────────────────────

  private keyed(e: KeyboardEvent) {
    // The keyboard was used last, so it is worth showing where it is.
    this.wheels.classList.add("keyed");
    const value = this.read();
    switch (e.key) {
      case "ArrowUp": this.roll(value - 1); break;
      case "ArrowDown": this.roll(value + 1); break;
      case "PageUp": this.roll(value - 10); break;
      case "PageDown": this.roll(value + 10); break;
      case "Enter": FocusTimer.startFromPicker(); break;
      default: {
        if (e.metaKey || e.ctrlKey || e.altKey || !/^[0-9]$/.test(e.key)) return;
        const now = performance.now();
        const before = this.typing && now - this.typing.at < TYPING_S * 1000 ? this.typing.number : null;
        const number = typed(before, Number(e.key), this.top);
        this.typing = { number, at: now };
        this.roll(number);
      }
    }
    e.preventDefault();
  }
}
