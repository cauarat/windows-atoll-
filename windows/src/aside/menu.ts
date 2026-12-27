// The menu a right click on the island puts up — IslandDisplayMenu.swift.
//
// Drawn, not asked of the system, for the reasons the ring's menu is
// (appRing/menu.ts): the island's window never takes the foreground, which a
// system menu needs of its owner to be put away properly.

import type { MenuRow } from "../core/displayChoice";
import { h } from "../views/dom";

export interface MenuState {
  rows: MenuRow[];
}

export class DisplayMenu {
  readonly el = h("div", { class: "display-menu", role: "menu" });

  constructor(private readonly press: (name: string) => void) {
    this.el.addEventListener("pointerenter", () => press("in"));
    this.el.addEventListener("pointerleave", () => press("out"));
  }

  show(on: boolean) {
    this.el.classList.toggle("on", on);
  }

  update(s: MenuState) {
    this.el.replaceChildren(...s.rows.flatMap((row) => [
      ...(row.rule ? [h("div", { class: "dn-rule" })] : []),
      this.line(row),
    ]));
  }

  private line({ id, title, badge, checked, disabled }: MenuRow): HTMLElement {
    if (id == null) return h("div", { class: disabled ? "dn-item off" : "dn-head", text: title });
    return h("button", {
      type: "button", class: disabled ? "dn-item off" : "dn-item", disabled: disabled ?? false,
      role: checked == null ? "menuitem" : "menuitemcheckbox",
      "aria-checked": checked == null ? undefined : String(checked),
      onClick: () => this.press(id),
    }, h("span", { class: "dn-tick", text: checked ? "✓" : "" }), h("span", { class: "dn-title", text: title }),
      badge ? h("span", { class: "dn-badge", text: badge }) : null);
  }
}
