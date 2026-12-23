// The words of the walkthrough, low on the display it takes place on, and the
// buttons that take it on, back, or away — DragTourCaption.swift.
//
// A class that draws what it is told and says which button was pressed: in the
// app it is the page of a window of its own (src-tauri/src/aside.rs), since the
// island's is a surface the mouse goes through; in a plain browser it is on the
// island's page.

import { h, svg } from "../views/dom";
import { ICONS } from "../views/icons";

export type CaptionButton = "back" | "hold" | "next" | "skip";

export interface CaptionState {
  title: string;
  text: string;
  steps: number;
  index: number;
  /** How far the step gets, 0…1, and how long it takes to get there. */
  to: number;
  ms: number;
  first: boolean;
  last: boolean;
  /** What the middle button does; null leaves it out. */
  hold: "pause" | "play" | "again" | null;
  /** The step has shown all of it and waits: the button that goes on says so. */
  calls: boolean;
  /** The white light is on the island: the same on the edge of the words. */
  lit: boolean;
  /** Said in the user's language by whoever has it. */
  labels: Record<"back" | "pause" | "play" | "again" | "next" | "finish" | "skip", string>;
}

export class Caption {
  readonly el: HTMLElement;
  private readonly title = h("div", { class: "tc-title" });
  private readonly text = h("div", { class: "tc-text" });
  private readonly bars = h("div", { class: "tc-bars" });
  private readonly back: HTMLButtonElement;
  private readonly hold: HTMLButtonElement;
  private readonly next: HTMLButtonElement;
  private readonly skip: HTMLButtonElement;
  private holds: CaptionState["hold"] = null;
  private drawn = -1;

  constructor(press: (button: CaptionButton) => void) {
    const button = (name: CaptionButton, cls: string, icon: SVGSVGElement | null = null) =>
      h("button", { class: cls, type: "button", onClick: () => press(name) }, icon);
    this.back = button("back", "tc-icon", svg(ICONS.chevronLeft, 17, { stroke: 2.4 }));
    this.hold = button("hold", "tc-icon");
    this.next = button("next", "tc-next");
    this.skip = button("skip", "tc-skip");
    this.el = h("div", { class: "tour-caption", role: "group" },
      h("div", { class: "tc-edge" }),
      this.bars,
      h("div", { class: "tc-row" },
        h("div", { class: "tc-words", "aria-live": "polite" }, this.title, this.text),
        h("div", { class: "tc-buttons" }, this.back, this.hold, this.next)),
      this.skip);
  }

  /** In from below, or out where it is. */
  show(on: boolean) {
    this.el.classList.toggle("on", on);
  }

  update(s: CaptionState) {
    this.title.textContent = s.title;
    this.text.textContent = s.text;
    if (this.drawn !== s.steps) {
      this.drawn = s.steps;
      this.bars.replaceChildren(...Array.from({ length: s.steps }, () => h("div", { class: "tc-bar" }, h("i"))));
    }
    [...this.bars.children].forEach((bar, i) => {
      const fill = bar.firstElementChild as HTMLElement;
      const to = i < s.index ? 1 : i > s.index ? 0 : s.to;
      fill.style.transition = i === s.index && s.ms > 0 ? `transform ${s.ms}ms linear` : "none";
      fill.style.transform = `scaleX(${to})`;
    });
    this.name(this.back, s.labels.back);
    this.back.disabled = s.first;
    if (s.hold !== this.holds) {
      this.holds = s.hold;
      this.hold.style.display = s.hold ? "" : "none";
      if (s.hold) this.hold.replaceChildren(HOLD_ICONS[s.hold]());
    }
    if (s.hold) this.name(this.hold, s.labels[s.hold]);
    this.next.textContent = s.last ? s.labels.finish : s.labels.next;
    this.next.classList.toggle("calls", s.calls);
    this.skip.textContent = s.labels.skip;
    this.skip.style.display = s.last ? "none" : "";
    this.el.classList.toggle("lit", s.lit);
  }

  private name(el: HTMLElement, label: string) {
    el.title = label;
    el.setAttribute("aria-label", label);
  }
}

const HOLD_ICONS = {
  pause: () => svg(ICONS.pause, 16),
  play: () => svg(ICONS.play, 16),
  again: () => {
    const icon = svg(ICONS.refresh, 17, { stroke: 2.2 });
    // Counter-clockwise: the same arrow, the other way round.
    icon.style.transform = "scaleX(-1)";
    return icon;
  },
};
