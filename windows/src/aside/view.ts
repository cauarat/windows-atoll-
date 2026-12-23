// What can be drawn beside the island, by the name it is asked for with.

import type { AsideKind } from "../core/bridge";
import { Caption, type CaptionState } from "./caption";
import { DisplayMap, type MapState } from "./map";
import { DisplayMenu, type MenuState } from "./menu";

export interface AsideStates {
  tour: CaptionState;
  map: MapState;
  menu: MenuState;
}

export interface AsideView {
  readonly el: HTMLElement;
  update(state: unknown): void;
  /** On screen or off it, at the pace style.css gives it. */
  show(on: boolean): void;
}

/** `press` hears the name of what was clicked, and "in" and "out" for the pointer. */
export function viewOf(kind: AsideKind, press: (name: string) => void): AsideView {
  switch (kind) {
    case "tour": return new Caption(press) as AsideView;
    case "map": return new DisplayMap(press) as AsideView;
    case "menu": return new DisplayMenu(press) as AsideView;
  }
}
