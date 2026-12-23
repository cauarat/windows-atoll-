// The little map that comes up beside the island once it has been put down:
// every display, with Notchy drawn where it sits on each, and a click to have it
// there or not — IslandDisplayChipView. It draws what it is told and says what
// was clicked; core/displayChoice.ts knows what that means.

import { TILE_H, type Mini } from "../core/displayChoice";
import { h, svg } from "../views/dom";
import { ICONS } from "../views/icons";

export interface MapTile {
  key: string;
  /** What is said under it. */
  name: string;
  /** What it is called to a screen reader, and what a click on it does. */
  label: string;
  hint: string;
  width: number;
  mini: Mini;
  on: boolean;
  /** The display the map is on. */
  here: boolean;
  /** The only one with a Notchy: it stays, and a click makes it shake its head. */
  last: boolean;
}

export interface MapState {
  title: string;
  tiles: MapTile[];
  all: { title: string; hint: string; on: boolean };
}

/** Made up, not the real wallpapers: a picture eighty pixels wide. */
const WALLPAPERS = [["#27406b", "#5b3a78"], ["#1f5450", "#2a3f73"], ["#6b3a4c", "#3b2f66"], ["#3f4a2c", "#1f4a5a"]];

interface Drawn {
  button: HTMLButtonElement;
  picture: HTMLElement;
  mini: HTMLElement;
  name: HTMLElement;
  tile: MapTile;
}

export class DisplayMap {
  readonly el: HTMLElement;
  private readonly title = h("div", { class: "dm-title" });
  private readonly row = h("div", { class: "dm-row" });
  private readonly all: HTMLButtonElement;
  private tiles: Drawn[] = [];

  constructor(private readonly press: (name: string) => void) {
    this.all = h("button", { type: "button", class: "dm-all", onClick: () => press("every") });
    this.el = h("div", { class: "display-map", role: "group" }, this.title, this.row);
    this.el.addEventListener("pointerenter", () => press("in"));
    this.el.addEventListener("pointerleave", () => press("out"));
  }

  show(on: boolean) {
    this.el.classList.toggle("on", on);
  }

  update(s: MapState) {
    this.title.textContent = s.title;
    this.el.setAttribute("aria-label", s.title);
    // The same displays keep the elements they have, so a change is seen to happen.
    if (this.tiles.map((d) => d.tile.key).join("\n") !== s.tiles.map((t) => t.key).join("\n")) {
      this.tiles = s.tiles.map((tile, i) => this.build(tile, i));
      this.row.replaceChildren(...this.tiles.map((d) => d.button), h("div", { class: "dm-rule" }), this.all);
    }
    s.tiles.forEach((tile, i) => this.paint(this.tiles[i]!, tile));
    this.all.title = s.all.hint;
    this.all.setAttribute("aria-label", s.all.hint);
    this.all.setAttribute("aria-pressed", String(s.all.on));
    this.all.classList.toggle("on", s.all.on);
    this.all.replaceChildren(...(s.all.on ? [svg(ICONS.check, 12, { stroke: 3.2 })] : []), s.all.title);
  }

  private build(tile: MapTile, i: number): Drawn {
    const [from, to] = WALLPAPERS[i % WALLPAPERS.length]!;
    const mini = h("div", { class: "dm-mini" });
    const picture = h("div", { class: "dm-picture" },
      h("div", { class: "dm-wall", style: `background:linear-gradient(to bottom right,${from},${to})` }),
      h("div", { class: "dm-bar" }), mini);
    const name = h("div", { class: "dm-name" });
    const button = h("button", { type: "button", class: "dm-tile" }, h("div", { class: "dm-frame" }, picture), name);
    const drawn = { button, picture, mini, name, tile };
    button.addEventListener("click", () => {
      if (drawn.tile.last) this.refuse(picture);
      else this.press(`toggle:${drawn.tile.key}`);
    });
    return drawn;
  }

  private paint(d: Drawn, tile: MapTile) {
    d.tile = tile;
    const { x, y, w, h: tall, square } = tile.mini;
    d.button.title = tile.hint;
    d.button.setAttribute("aria-label", tile.label);
    d.button.setAttribute("aria-pressed", String(tile.on));
    d.button.style.width = `${tile.width}px`;
    d.button.classList.toggle("on", tile.on);
    d.button.classList.toggle("here", tile.here);
    d.picture.style.height = `${TILE_H}px`;
    d.name.textContent = tile.name;
    const r = Math.min(w, tall) / 2;
    const corner = (...sides: (typeof square)[]) => (sides.includes(square) ? "0" : `${r}px`);
    d.mini.style.cssText = `left:${x}px;top:${y}px;width:${w}px;height:${tall}px;border-radius:${
      corner("top", "left")} ${corner("top", "right")} ${corner("bottom", "right")} ${corner("bottom", "left")}`;
  }

  /** Side to side twice. */
  private refuse(el: HTMLElement) {
    const x = (n: number) => ({ transform: `translateX(${3 * Math.sin(n * Math.PI / 4)}px)` });
    el.animate(Array.from({ length: 17 }, (_, i) => x(i)), { duration: 300 });
  }
}
