// A slot's menu on the app ring: the list a right click puts up — Show, Quit,
// Keep in Ring, Remove from Ring… — where the Mac shows an NSMenu.
//
// Drawn in the ring's own page rather than asked of the system. The ring's
// window never takes the foreground, and a system menu wants a foreground
// window of its owner to be put away properly; a page that draws it has no
// such need, and the menu looks the same on Windows and Linux.
//
// It decides nothing: the controller says what the menu offers
// (app_ring/controller.rs, `menu_for`), and hears which entry was clicked or
// that the menu was put away.

import { h } from "../views/dom";

export interface RingMenuEntry {
  id: string;
  /** In the user's language already. */
  title: string;
  checked: boolean;
  /** A rule above this entry. */
  separator: boolean;
}

export interface RingMenuShown {
  /** Where the pointer was, in the page's own pixels. */
  x: number;
  y: number;
  entries: RingMenuEntry[];
}

/** How far the menu keeps from the window's edges. */
const MARGIN = 6;

export class RingMenu {
  private readonly el = h("div", { class: "ring-menu", role: "menu" });
  private rows: HTMLElement[] = [];
  private entries: RingMenuEntry[] = [];
  private at = -1;

  /** `choose` hears an entry's id, or null when the menu is put away without one. */
  constructor(root: HTMLElement, private readonly choose: (id: string | null) => void) {
    this.el.style.display = "none";
    root.append(this.el);
  }

  get isOpen(): boolean {
    return this.el.style.display !== "none";
  }

  /** Whether an event happened on the menu itself. */
  holds(target: EventTarget | null): boolean {
    return target instanceof Node && this.el.contains(target);
  }

  show(menu: RingMenuShown | null) {
    if (!menu || menu.entries.length === 0) {
      this.el.style.display = "none";
      this.el.replaceChildren();
      this.rows = [];
      this.entries = [];
      this.at = -1;
      return;
    }
    this.entries = menu.entries;
    this.at = -1;
    const children: HTMLElement[] = [];
    this.rows = menu.entries.map((entry, i) => {
      if (entry.separator) children.push(h("div", { class: "ring-menu-rule" }));
      const row = h("div", { class: "ring-menu-item", role: "menuitem" },
        h("span", { class: "ring-menu-check", text: entry.checked ? "✓" : "" }),
        h("span", { text: entry.title }));
      row.addEventListener("pointerenter", () => this.highlight(i));
      row.addEventListener("pointerleave", () => this.highlight(-1));
      // On the way down, like a ring click: nothing here waits for a release.
      row.addEventListener("pointerdown", (e) => {
        e.preventDefault();
        e.stopPropagation();
        if (e.button === 0) this.choose(entry.id);
      });
      children.push(row);
      return row;
    });
    this.el.replaceChildren(...children);
    this.el.style.display = "";
    // Under the pointer's corner, and moved in from an edge it would cross.
    const box = this.el.getBoundingClientRect();
    const x = Math.min(Math.max(menu.x, MARGIN), window.innerWidth - box.width - MARGIN);
    const y = Math.min(Math.max(menu.y, MARGIN), window.innerHeight - box.height - MARGIN);
    this.el.style.left = `${x}px`;
    this.el.style.top = `${y}px`;
  }

  private highlight(i: number) {
    this.at = i;
    this.rows.forEach((row, k) => row.classList.toggle("on", k === i));
  }

  /** An arrow or Return, from the keyboard the ring holds. */
  key(key: string) {
    if (!this.isOpen || this.rows.length === 0) return;
    const n = this.rows.length;
    if (key === "down") this.highlight(this.at < 0 ? 0 : (this.at + 1) % n);
    else if (key === "up") this.highlight(this.at < 0 ? n - 1 : (this.at + n - 1) % n);
    else if (key === "enter" && this.at >= 0) this.choose(this.entries[this.at].id);
  }
}
