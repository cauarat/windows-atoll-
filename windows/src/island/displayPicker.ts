// Choosing the displays from the island itself: the map that comes up beside it
// once it has been put down, and the menu of a right click on it or on a resting
// copy. IslandDisplayChip.swift and IslandDisplayMenu.swift.
//
// What each choice does is core/displayChoice.ts's; what they look like is in
// src/aside/.

import type { Point, Rect } from "../core/anchor";
import type { AttachedDisplay, AsideKind } from "../core/bridge";
import { mapSpot, menuRows, menuSpot, mini, picked, tileWidth, type Choice } from "../core/displayChoice";
import { migratedMode, position as positionOn, shown } from "../core/displays";
import { t } from "../core/i18n";
import { State } from "../core/state";
import type { MapState } from "../aside/map";
import type { MenuState } from "../aside/menu";
import { Asides } from "./asides";

/** How long the map stays when nobody goes near it, and once they have left it. */
const STAY_MS = 5000;
const LINGER_MS = 1800;
/** A click that puts the menu away does nothing else, whichever of the two is heard first. */
const SPENT_MS = 150;

export interface PickerHost {
  displays(): Promise<AttachedDisplay[] | null>;
  /** The island at rest at `position` on `d`, in that display's logical px. */
  restOn(d: AttachedDisplay, position: string): Rect;
  /** The map may come up: nothing is in the hand, and no card is open. */
  mapFits(): boolean;
  choose(choice: Choice): void;
  /** The tab of Settings that has the displays. */
  moreOptions(): void;
  /** Whether a click elsewhere is heard of at all: on Wayland it is not. */
  hearsElsewhere(): boolean;
}

export class DisplayPicker {
  private up: { kind: "map" | "menu"; key: string; rect: Rect; displays: AttachedDisplay[] } | null = null;
  private timer: number | null = null;
  /** The last asked for: the displays are read before either is drawn. */
  private turn = 0;
  private menuGoneAt = -Infinity;

  constructor(private readonly asides: Asides, private readonly host: PickerHost) {}

  /** While the menu is up the island opens under no pointer, and stays on its display. */
  get menuIsUp(): boolean {
    return this.up?.kind === "menu";
  }

  /** A press that only put the menu away, as one outside any menu does. */
  spendsPress(): boolean {
    if (!this.menuIsUp && performance.now() - this.menuGoneAt > SPENT_MS) return false;
    this.hide();
    return true;
  }

  /** Beside the island resting on display `key`. Nothing with one display: there is nothing to choose. */
  async showMap(key: string) {
    this.hide();
    const turn = ++this.turn;
    const displays = await this.host.displays() ?? [];
    const here = displays.find((d) => d.key === key);
    if (turn !== this.turn || !here || displays.length < 2 || !this.host.mapFits()) return;
    const state = this.mapState(displays, key);
    const position = this.position(key);
    const rect = mapSpot(Asides.measure("map", state), this.host.restOn(here, position), position,
                         sizeOf(here), workOf(here));
    this.up = { kind: "map", key, rect, displays };
    this.asides.show("map", key, rect, state);
    this.arm(STAY_MS);
  }

  /** At `at`, in the logical px of display `key`, whose island was clicked. */
  async showMenu(key: string, at: Point) {
    this.hide();
    const turn = ++this.turn;
    const displays = await this.host.displays() ?? [];
    const here = displays.find((d) => d.key === key);
    if (turn !== this.turn || !here) return;
    const state = this.menuState(displays, key);
    const size = sizeOf(here);
    const rect = menuSpot(Asides.measure("menu", state), at, { x: 0, y: 0, ...size });
    this.up = { kind: "menu", key, rect, displays };
    this.asides.show("menu", key, rect, state);
    if (!this.host.hearsElsewhere()) this.arm(STAY_MS);
  }

  hide() {
    this.turn++;
    this.disarm();
    const up = this.up;
    if (!up) return;
    this.up = null;
    if (up.kind === "menu") this.menuGoneAt = performance.now();
    this.asides.hide(up.kind);
  }

  /** What was clicked in either, or that a click fell elsewhere. */
  press(kind: AsideKind, name: string) {
    const up = this.up;
    if (!up || up.kind !== kind) return;
    if (name === "in") {
      this.disarm();
      return;
    }
    if (name === "out") {
      if (kind === "map" || !this.host.hearsElsewhere()) this.arm(LINGER_MS);
      return;
    }
    if (kind === "menu" || name === "away") this.hide();
    if (name === "more") this.host.moreOptions();
    const choice = picked(name, up.key, choiceNow(), up.displays.map((d) => d.key));
    if (choice) this.host.choose(choice);
  }

  /** The displays or the choice changed: beside an island that is no longer
   *  there the map has nothing to belong to. */
  changed(displays?: AttachedDisplay[]) {
    const up = this.up;
    if (!up) return;
    if (displays) {
      // The menu says which displays there are.
      if (up.kind === "menu") return this.hide();
      up.displays = displays;
    }
    if (up.kind !== "map") return;
    const { mode, selection } = choiceNow();
    const keys = up.displays.map((d) => d.key);
    if (keys.length < 2 || !State.settings.enabled || !shown(keys, mode, selection).has(up.key)) {
      this.hide();
      return;
    }
    this.asides.show("map", up.key, up.rect, this.mapState(up.displays, up.key));
  }

  private arm(ms: number) {
    this.disarm();
    this.timer = window.setTimeout(() => this.hide(), ms);
  }

  private disarm() {
    if (this.timer != null) window.clearTimeout(this.timer);
    this.timer = null;
  }

  private position(key: string): string {
    return positionOn(key, State.settings.displayPositions ?? {}, State.settings.position);
  }

  private mapState(displays: AttachedDisplay[], here: string): MapState {
    const { mode, selection } = choiceNow();
    const on = shown(displays.map((d) => d.key), mode, selection);
    return {
      title: t("Notchy on your displays"),
      tiles: displays.map((d) => {
        const last = on.has(d.key) && on.size === 1;
        return {
          key: d.key, label: d.label, name: d.key === here ? t("this one") : d.label,
          hint: t(last ? "Notchy needs to be on at least one display"
            : on.has(d.key) ? "Hide on this display" : "Show on this display"),
          width: tileWidth(sizeOf(d)), mini: mini(sizeOf(d), workOf(d), this.position(d.key)),
          on: on.has(d.key), here: d.key === here, last,
        };
      }),
      all: { title: t("All"), hint: t("On every display"), on: mode === "all" },
    };
  }

  private menuState(displays: AttachedDisplay[], here: string): MenuState {
    return { rows: menuRows(displays, here, choiceNow(), t) };
  }
}

function choiceNow(): Choice {
  const selection = new Set(State.settings.displaySelection ?? []);
  return { mode: migratedMode(State.settings.displayMode ?? null, selection), selection };
}

const sizeOf = (d: AttachedDisplay) => ({ w: d.logical.width, h: d.logical.height });

/** What a taskbar leaves of it, from the display's own corner. */
const workOf = (d: AttachedDisplay): Rect => ({
  x: d.work.x - d.logical.x, y: d.work.y - d.logical.y, w: d.work.width, h: d.work.height,
});
