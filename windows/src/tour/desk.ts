// What a scene needs around the island: somewhere to paste a phrase, and the
// conversation a card opens. Drawn on the surface, under the island, because
// the user's own windows are not to be written in and no browser is opened.

import { t } from "../core/i18n";
import { h } from "../views/dom";
import { ANA } from "./samples";

export class TourDesk {
  readonly el = h("div", { id: "tour-desk" });
  private up: HTMLElement | null = null;

  /** Low enough to clear the bar at the top, high enough to clear the words. */
  room(top: number, bottom: number) {
    this.el.style.top = `${top}px`;
    this.el.style.height = `${Math.max(0, bottom - top)}px`;
  }

  /** A page of notes with the phrase pasted on it. */
  note(text: string) {
    this.put(h("div", { class: "td-window td-note" },
      this.bar(t("Notes")),
      h("div", { class: "td-page" },
        h("i", { style: "width:46%" }), h("i", { style: "width:82%" }), h("i", { style: "width:64%" }),
        h("p", { class: "td-pasted", text }))));
  }

  /** The whole conversation behind Ana's card. */
  conversation(lines: readonly { who: string; mine?: boolean; text: string }[]) {
    this.put(h("div", { class: "td-window td-talk" },
      this.bar(t("Mattermost, conversation with %@", ANA)),
      h("div", { class: "td-lines" }, ...lines.map((l) =>
        h("div", { class: l.mine ? "td-line mine" : "td-line" },
          h("i", { text: l.who[0] ?? "" }), h("b", { text: l.who }), h("p", { text: l.text }))))));
  }

  get shows(): boolean { return this.up !== null; }

  /** Where the window is, on the page. */
  get area(): { x: number; y: number; w: number; h: number } | null {
    const r = this.up?.getBoundingClientRect();
    return r ? { x: r.left, y: r.top, w: r.width, h: r.height } : null;
  }

  /** Off the screen, while the island folds. */
  leave() { this.up?.classList.add("out"); }

  clear() {
    this.up?.remove();
    this.up = null;
  }

  private put(el: HTMLElement) {
    this.clear();
    this.up = el;
    this.el.append(el);
  }

  private bar(title: string) {
    return h("div", { class: "td-bar" }, h("span", { text: title }), h("u", { class: "min" }), h("u", { class: "max" }), h("u", { class: "x" }));
  }
}
