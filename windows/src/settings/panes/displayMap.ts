// Where Notchy sits, on a map of the displays as they are arranged — the Mac's
// IslandDisplayMapView.
//
// Each display is drawn where the OS has it, with a small island at the spot
// that display keeps. The little island can be dragged — within a display to
// put it somewhere else on it, with the same zones a carry of the real one
// lights up, or onto another display to send it there. In Custom, a click on a
// display ticks it. Each display also has a menu with every spot by name — a
// right click, or Enter, the menu key or Shift+F10 on a display that has the
// keyboard — which is the way in for the keyboard and a screen reader: a drag
// is never the only way.
//
// The displays are arranged by their physical pixels, the one space Windows
// and GDK lay every display out in, so a display at 150 % is drawn as the
// larger panel it is; what is on each is worked out in that display's own
// logical pixels, as the island itself places it.

import { t } from "../../core/i18n";
import {
  DOCKS, METRICS, POSITIONS, RULES_PC, alignOf, dropPosition, edgeOf, formatDock, isDock, isFree,
  parseDock, restingRect, zoneAt, zones,
  type DropZone, type Point, type Rect, type Size,
} from "../../core/anchor";
import { afterDrop, allowed, matches, migratedMode, position as positionOn, type Mode } from "../../core/displays";
import type { AttachedDisplay } from "../../core/bridge";
import { clear, h } from "../../views/dom";
import { contextMenu, type MenuEntry } from "../controls";
import { displays, emit, save, settings, subscribe } from "../store";

/** The map's height at most; it is as wide as the pane lets it be. */
export const MAP_HEIGHT = 170;

/** The mode, read the way Rust reads it: a stored mode it knows, or what the selection describes. */
export function displayMode(): Mode {
  return migratedMode(settings.displayMode ?? null, new Set(settings.displaySelection ?? []));
}

/** One attached display, measured the way the island measures it. */
interface Tile {
  key: string;
  label: string;
  /** Its size and work area in its own logical px, from its own top-left. */
  size: Size;
  work: Rect;
  position: string;
  /** Where it is on the map. */
  rect: Rect;
  /** Map px to one of its logical px. */
  k: number;
}

/** The displays scaled into the width there is, as the OS arranges them. */
function layout(list: readonly AttachedDisplay[], width: number): Tile[] {
  if (list.length === 0) return [];
  const frames = list.map((d) => d.physical);
  const minX = Math.min(...frames.map((f) => f.x));
  const minY = Math.min(...frames.map((f) => f.y));
  const maxX = Math.max(...frames.map((f) => f.x + f.width));
  const maxY = Math.max(...frames.map((f) => f.y + f.height));
  const box = { w: maxX - minX, h: maxY - minY };
  const scale = Math.min(width / Math.max(box.w, 1), MAP_HEIGHT / Math.max(box.h, 1));
  const inset = { x: (width - box.w * scale) / 2, y: (MAP_HEIGHT - box.h * scale) / 2 };
  return list.map((d) => {
    const f = d.physical;
    return {
      key: d.key,
      label: d.label,
      size: { w: d.logical.width, h: d.logical.height },
      // Rust sends the work area in the same logical px as the display's own
      // rectangle; from the display's own top-left is what anchor.ts takes.
      work: { x: d.work.x - d.logical.x, y: d.work.y - d.logical.y, w: d.work.width, h: d.work.height },
      position: positionOn(d.key, settings.displayPositions ?? {}, settings.position),
      // Two in from each side, as the Mac's `insetBy(dx: 2, dy: 2)`.
      rect: {
        x: inset.x + (f.x - minX) * scale + 2,
        y: inset.y + (f.y - minY) * scale + 2,
        w: f.width * scale - 4,
        h: f.height * scale - 4,
      },
      k: scale * d.scale,
    };
  });
}

/** `CGRect.contains`: the right and bottom edges are outside. */
function contains(r: Rect, p: Point): boolean {
  return p.x >= r.x && p.x < r.x + r.w && p.y >= r.y && p.y < r.y + r.h;
}

/** What to call a position — the Mac's `IslandDisplayMapView.title(of:)`, untranslated. */
export function positionTitle(position: string): string {
  const dock = parseDock(position);
  if (dock) return DOCKS.find(([side]) => side === dock.side)?.[1] ?? "Right edge";
  if (isFree(position)) return "Where you dropped it";
  const name = `${edgeOf(position)}-${alignOf(position)}`;
  return POSITIONS.find(([value]) => value === name)?.[1] ?? "Top centre";
}

// ── Choosing ──────────────────────────────────────────────────────────────────

/**
 * A change made here: everything drawn from the settings follows it now, and
 * again — to the same — when Rust says it has kept it.
 */
function commit() {
  emit("settings");
  void save();
}

/** Gives a display a spot of its own, or takes it away (`null`): `AppState.setPosition`. */
function setPosition(position: string | null, key: string) {
  const next = { ...(settings.displayPositions ?? {}) };
  if (position == null) delete next[key];
  else next[key] = position;
  settings.displayPositions = next;
  commit();
}

function isTicked(key: string): boolean {
  return (settings.displaySelection ?? []).some((entry) => matches(entry, key));
}

/**
 * Ticks or unticks a display in Custom. Never the last one attached: an island
 * with no display to live on just looks broken.
 */
function toggle(key: string, keys: readonly string[]) {
  // Bare keys from before displays were told apart become one key per display
  // first, so unticking one twin leaves the other ticked.
  const set = new Set<string>();
  for (const entry of settings.displaySelection ?? []) {
    const hits = keys.filter((k) => matches(entry, k));
    if (hits.length === 0) set.add(entry);
    else for (const k of hits) set.add(k);
  }
  if (set.has(key)) {
    if ([...set].filter((k) => keys.includes(k)).length <= 1) return;
    set.delete(key);
  } else {
    set.add(key);
  }
  settings.displaySelection = [...set];
  commit();
}

/**
 * A display's menu: every spot by name, the default, and in Custom whether it
 * has the island. `after` runs once a choice has been made and drawn.
 */
function menuFor(tile: Tile, keys: readonly string[], after: () => void): MenuEntry[] {
  const entry = (label: string, choose: () => void): MenuEntry => ({
    label, onSelect: () => { choose(); after(); },
  });
  const entries: MenuEntry[] = POSITIONS.map(([value, label]) =>
    entry(t(label), () => setPosition(value, tile.key)));
  for (const [side, label] of DOCKS) {
    entries.push(entry(t(label), () => setPosition(formatDock(side, 0.5), tile.key)));
  }
  entries.push("separator", entry(t("Use the default"), () => setPosition(null, tile.key)));
  if (displayMode() === "custom") {
    entries.push("separator", entry(
      t(isTicked(tile.key) ? "Hide on this display" : "Show on this display"),
      () => toggle(tile.key, keys),
    ));
  }
  return entries;
}

// ── The map ───────────────────────────────────────────────────────────────────

/** The little island being dragged: the display it came from, and where it is on the map. */
interface Drag {
  from: string;
  at: Point;
}

/** A press on a little island that has not moved far enough to be a drag yet. */
interface Press {
  from: string;
  start: Point;
  pointer: number;
}

let serial = 0;

/** IslandDisplayMapView. Drawn again whenever the settings, the displays or the width change. */
export function displayMap(): HTMLElement {
  const map = h("div", { class: "ip-map", role: "group", "aria-label": t("Where Notchy sits") });
  const id = `ip-map-${++serial}`;
  let tiles: Tile[] = [];
  let drag: Drag | null = null;
  let press: Press | null = null;
  let width = 0;
  /**
   * The press began on a little island. Its pointer-up decides what it was —
   * a drag, or a click on its display — so the click the browser makes of it
   * too is not counted twice. Cleared by the next press anywhere on the map.
   */
  let pressedIsland = false;
  map.addEventListener("pointerdown", () => { pressedIsland = false; }, true);

  const local = (e: PointerEvent): Point => {
    const r = map.getBoundingClientRect();
    return { x: e.clientX - r.left, y: e.clientY - r.top };
  };

  function paint() {
    // A rebuilt display would take the keyboard away from the one that had it.
    const focused = (document.activeElement as HTMLElement | null)?.closest<HTMLElement>(".ip-tile")?.dataset.key;
    tiles = layout(displays.list, width);
    const keys = tiles.map((tile) => tile.key);
    const mode = displayMode();
    const custom = mode === "custom";
    const shown = new Set(allowed(keys, mode, new Set(settings.displaySelection ?? [])).map((i) => keys[i]));
    clear(map);
    tiles.forEach((tile, i) => map.append(tileView(tile, i, keys, shown.has(tile.key), custom)));
    if (drag) {
      // The island in the hand, over whatever display it is on.
      const capsule = h("div", { class: "ip-drag" });
      capsule.style.left = `${drag.at.x}px`;
      capsule.style.top = `${drag.at.y}px`;
      map.append(capsule);
    }
    if (focused) map.querySelector<HTMLElement>(`.ip-tile[data-key="${CSS.escape(focused)}"]`)?.focus();
    for (const name of map.querySelectorAll<HTMLElement>(".ip-tile-label")) fit(name);
  }

  /**
   * One line, shrinking to seven tenths before it gives up and is cut short —
   * the Mac's `.lineLimit(1).minimumScaleFactor(0.7)`.
   */
  function fit(name: HTMLElement) {
    name.style.fontSize = "";
    const room = name.clientWidth;
    const needs = name.scrollWidth;
    if (room > 0 && needs > room) name.style.fontSize = `${Math.max(7, (10 * room) / needs)}px`;
  }

  function tileView(tile: Tile, index: number, keys: readonly string[], shown: boolean, custom: boolean): HTMLElement {
    const { rect } = tile;
    const dragging = drag != null && contains(rect, drag.at);
    const el = h("div", {
      class: "ip-tile",
      role: "button",
      tabindex: "0",
      "aria-haspopup": "menu",
      "aria-label": tile.label,
      "aria-describedby": `${id}-${index}`,
    });
    el.dataset.key = tile.key;
    el.classList.toggle("shown", shown);
    el.classList.toggle("lit", dragging || (custom && shown));
    if (custom) el.setAttribute("aria-pressed", String(shown));
    el.style.left = `${rect.x}px`;
    el.style.top = `${rect.y}px`;
    el.style.width = `${rect.w}px`;
    el.style.height = `${rect.h}px`;

    // Its name, inside it and under everything else on it.
    const name = h("span", { class: "ip-tile-label", text: tile.label, "aria-hidden": "true" });
    el.append(name);
    // What it is set to, for a screen reader: the Mac's accessibility value.
    el.append(h("span", { id: `${id}-${index}`, class: "ip-sr", text: t(positionTitle(tile.position)) }));

    // The zones, while the little island is over this display.
    if (dragging && drag) {
      const at = { x: (drag.at.x - rect.x) / tile.k, y: (drag.at.y - rect.y) / tile.k };
      const list = zones(tile.size, tile.work, METRICS, RULES_PC);
      const hot = zoneAt(at, list);
      for (const zone of list) el.append(zoneView(zone, zone === hot, tile.k));
    }

    if (drag?.from !== tile.key) el.append(miniIsland(tile, shown));

    // The display drawn again has the keyboard back, as the Mac's view does
    // when its menu closes.
    const refocus = () => map.querySelector<HTMLElement>(`.ip-tile[data-key="${CSS.escape(tile.key)}"]`)?.focus();
    const openMenu = (x: number, y: number) => contextMenu(el, menuFor(tile, keys, refocus), x, y);
    el.addEventListener("click", () => {
      if (pressedIsland) return;
      if (displayMode() === "custom") toggle(tile.key, keys);
    });
    el.addEventListener("contextmenu", (e) => {
      e.preventDefault();
      openMenu(e.clientX, e.clientY);
    });
    el.addEventListener("keydown", (e) => {
      const underIt = () => {
        const r = el.getBoundingClientRect();
        openMenu(r.left, r.bottom + 4);
      };
      if (e.key === "ContextMenu" || (e.key === "F10" && e.shiftKey)) {
        e.preventDefault();
        underIt();
      } else if (e.key === "Enter" || e.key === " ") {
        e.preventDefault();
        // What a click does in Custom; anywhere else a click does nothing, and
        // the keyboard gets the menu instead.
        if (displayMode() === "custom") toggle(tile.key, keys);
        else underIt();
      }
    });
    return el;
  }

  function zoneView(zone: DropZone, hot: boolean, k: number): HTMLElement {
    const el = h("div", { class: hot ? "ip-zone hot" : "ip-zone" });
    el.style.left = `${zone.rect.x * k}px`;
    el.style.top = `${zone.rect.y * k}px`;
    el.style.width = `${zone.rect.w * k}px`;
    el.style.height = `${zone.rect.h * k}px`;
    return el;
  }

  /**
   * The island where this display keeps it, at the map's scale — never so
   * small it disappears — with six more pixels around it to catch the press.
   */
  function miniIsland(tile: Tile, shown: boolean): HTMLElement {
    const r = restingRect(tile.position, tile.size, tile.work, METRICS, RULES_PC);
    const tab = isDock(tile.position);
    const w = Math.max(r.w * tile.k, tab ? 5 : 18);
    const hh = Math.max(r.h * tile.k, tab ? 14 : 5);
    const cx = Math.min(Math.max((r.x + r.w / 2) * tile.k, w / 2), tile.size.w * tile.k - w / 2);
    const cy = Math.min(Math.max((r.y + r.h / 2) * tile.k, hh / 2), tile.size.h * tile.k - hh / 2);
    const island = h("div", { class: "ip-mini" });
    island.style.width = `${w}px`;
    island.style.height = `${hh}px`;
    island.style.borderRadius = `${Math.min(w, hh) / 2}px`;
    const hit = h("div", { class: "ip-mini-hit", title: t("Drag to move it, or onto another display.") }, island);
    hit.style.left = `${cx - w / 2 - 6}px`;
    hit.style.top = `${cy - hh / 2 - 6}px`;
    hit.style.width = `${w + 12}px`;
    hit.style.height = `${hh + 12}px`;
    hit.style.opacity = shown ? "1" : "0.35";
    hit.addEventListener("pointerdown", (e) => {
      if (e.button !== 0) return;
      pressedIsland = true;
      // The map follows the pointer from here: the display under it is drawn
      // again as it moves, this element with it.
      press = { from: tile.key, start: local(e), pointer: e.pointerId };
      try {
        map.setPointerCapture(e.pointerId);
      } catch {
        // A pointer the browser no longer has: it is let go of at once anyway.
      }
    });
    return hit;
  }

  map.addEventListener("pointermove", (e) => {
    if (!press || e.pointerId !== press.pointer) return;
    const at = local(e);
    // Two pixels before it is a drag: a press that goes nowhere is a click on
    // the display, as SwiftUI's drag gesture lets a tap through to it.
    if (!drag && Math.hypot(at.x - press.start.x, at.y - press.start.y) < 2) return;
    drag = { from: press.from, at };
    paint();
  });

  map.addEventListener("pointerup", (e) => {
    if (!press || e.pointerId !== press.pointer) return;
    const from = press.from;
    press = null;
    const was = drag;
    drag = null;
    if (!was) {
      // A click on the little island is a click on its display.
      if (displayMode() === "custom") toggle(from, tiles.map((tile) => tile.key));
      return;
    }
    finishDrag(from, local(e));
  });

  // The press taken away before it was let go — the window went to the
  // background, say: the little island goes back where it was. After a
  // pointer-up there is no press left, and nothing to undo.
  const cancel = () => {
    press = null;
    if (drag) {
      drag = null;
      paint();
    }
  };
  map.addEventListener("pointercancel", cancel);
  map.addEventListener("lostpointercapture", cancel);

  /**
   * Let go of the little island: on a display, it lands where the real one
   * would — and on another display, the choice of displays follows it.
   */
  function finishDrag(origin: string, at: Point) {
    const tile = tiles.find((x) => contains(x.rect, at));
    if (!tile) {
      paint();
      return;
    }
    const pointer = { x: (at.x - tile.rect.x) / tile.k, y: (at.y - tile.rect.y) / tile.k };
    const position = dropPosition(pointer, pointer, tile.size, tile.work, METRICS, RULES_PC);
    settings.displayPositions = { ...(settings.displayPositions ?? {}), [tile.key]: position };
    if (tile.key !== origin) {
      const keys = tiles.map((x) => x.key);
      const next = afterDrop(displayMode(), new Set(settings.displaySelection ?? []), keys, origin, tile.key);
      settings.displaySelection = [...next.selection];
      settings.displayMode = next.mode;
    }
    commit();
  }

  // As wide as the pane: measured, and drawn again when that changes.
  const observer = new ResizeObserver(() => {
    if (!map.isConnected) {
      observer.disconnect();
      return;
    }
    const next = map.clientWidth;
    if (next === width) return;
    width = next;
    paint();
  });
  observer.observe(map);
  subscribe("settings", () => { if (!drag) paint(); });
  subscribe("displays", () => {
    // A carry on a display that has just gone has nowhere to land.
    drag = null;
    press = null;
    paint();
  });
  return map;
}
