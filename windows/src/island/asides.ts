// What stands beside the island: the words of the walkthrough, the map of the
// displays, a right click's menu. In the app each is drawn in a small window of
// its own (src-tauri/src/aside.rs, src/aside/main.ts), for the island's has no
// room beside it. A plain browser has it on the page, which is the whole display
// there.
//
// One at a time, as there is one window.

import type { Rect, Size } from "../core/anchor";
import { Bridge, IS_TAURI, type AsideKind } from "../core/bridge";
import { viewOf, type AsideStates, type AsideView } from "../aside/view";
import { h } from "../views/dom";

/** Long enough for any of them to have faded (style.css). */
const GONE_MS = 400;

export class Asides {
  private page: { kind: AsideKind; view: AsideView; el: HTMLElement } | null = null;

  constructor(private readonly press: (kind: AsideKind, name: string) => void) {
    if (IS_TAURI) return;
    // A click anywhere else and Escape, which Rust reads for the app's.
    window.addEventListener("pointerdown", (e) => {
      if (this.page && !(e.target instanceof Node && this.page.el.contains(e.target))) this.away();
    }, true);
    window.addEventListener("keydown", (e) => { if (e.key === "Escape") this.away(); });
  }

  /** Up at `rect`, in the logical px of the display named `key`; or already up, and drawn anew. */
  show<K extends AsideKind>(kind: K, key: string, rect: Rect, state: AsideStates[K]) {
    if (IS_TAURI) {
      const { x, y, w, h: height } = rect;
      void Bridge.asideShow(kind, { key, x, y, width: w, height }, state);
      return;
    }
    if (this.page?.kind !== kind) {
      this.page?.el.remove();
      const view = viewOf(kind, (name) => this.press(kind, name));
      const el = h("div", { class: "page-aside", id: `aside-${kind}` }, view.el);
      document.body.append(el);
      this.page = { kind, view, el };
      el.getBoundingClientRect();
    }
    const { view, el } = this.page;
    el.style.cssText = `left:${rect.x}px;top:${rect.y}px;width:${rect.w}px;height:${rect.h}px`;
    view.update(state);
    view.show(true);
  }

  hide(kind: AsideKind) {
    if (IS_TAURI) {
      void Bridge.asideHide(kind);
      return;
    }
    const gone = this.page;
    if (gone?.kind !== kind) return;
    this.page = null;
    gone.view.show(false);
    window.setTimeout(() => gone.el.remove(), GONE_MS);
  }

  /** How large one is that is the size of what is in it. */
  static measure<K extends AsideKind>(kind: K, state: AsideStates[K]): Size {
    const view = viewOf(kind, () => {});
    view.update(state);
    const el = h("div", { style: "position:fixed;left:0;top:0;visibility:hidden;pointer-events:none" }, view.el);
    document.body.append(el);
    const size = { w: Math.ceil(view.el.offsetWidth), h: Math.ceil(view.el.offsetHeight) };
    el.remove();
    return size;
  }

  private away() {
    if (this.page && this.page.kind !== "tour") this.press(this.page.kind, "away");
  }
}
