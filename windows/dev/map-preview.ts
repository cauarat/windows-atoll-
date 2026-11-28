// Dev harness: Dynamic Island › Behavior's "Where Notchy sits", with the map
// of the displays — the real Settings window (src/settings/main.ts) in a
// plain browser, fed displays and preferences Rust would feed it. Not part of
// the app bundle.
//
//   /dev/map-preview.html                         every case, light and dark
//   /dev/map-preview.html?case=2&scheme=dark      one of them, as the window
//
// A case can also carry the little island with synthetic pointer events
// (`drag`), stopping with it still in the hand over the point it names, so the
// zones it lights can be looked at. What the map drew goes in
// <pre id="measure">.

import type { AttachedDisplay } from "../src/core/bridge";
import type { Mode } from "../src/core/displays";

interface Case {
  label: string;
  displays: AttachedDisplay[];
  mode: Mode;
  selection?: string[];
  positions?: Record<string, string>;
  /** Carry the first display's little island to this point on the map, as fractions of it. */
  drag?: { x: number; y: number };
}

function display(
  key: string, label: string, x: number, y: number, w: number, h: number, scale: number,
  taskbar = 48, primary = false, live = false,
): AttachedDisplay {
  return {
    key, label, primary, scale, live,
    physical: { x, y, width: w, height: h },
    logical: { x: x / scale, y: y / scale, width: w / scale, height: h / scale },
    work: { x: x / scale, y: y / scale, width: w / scale, height: h / scale - taskbar },
  };
}

const LAPTOP = display("w:laptop", "Integrated display", 0, 0, 2880, 1800, 1.5, 48, true, true);
const MONITOR = display("w:dell", "DELL U2720Q", 2880, -420, 3840, 2160, 1.5);
// This Mac's arrangement, on a PC: two twins stacked, a laptop beside the lower one.
const TWIN_UP = display("w:twin2", "LF24T35 (2)", 0, -1080, 1920, 1080, 1, 0);
const TWIN_DOWN = display("w:twin1", "LF24T35 (1)", 0, 0, 1920, 1080, 1, 48, true, true);
const BUILT_IN = display("w:builtin", "Built-in Display", 1920, 280, 2560, 1600, 2, 48);

const CASES: Case[] = [
  { label: "Following the pointer: the laptop and the monitor beside it, each at the default spot",
    displays: [LAPTOP, MONITOR], mode: "cursor" },
  { label: "Every display, stacked: each name inside its own display, the islands at their spots",
    displays: [TWIN_DOWN, TWIN_UP, BUILT_IN], mode: "all",
    positions: { "w:twin2": "bottom-centre", "w:twin1": "top-centre", "w:builtin": "left:0.5" } },
  { label: "Custom: the monitor ticked, the laptop dimmed, and one ticked display not connected",
    displays: [LAPTOP, MONITOR], mode: "custom", selection: ["w:dell", "w:away"],
    positions: { "w:dell": "free:0.3,0.4" } },
  { label: "Main display: the others dimmed, Reset positions on",
    displays: [TWIN_DOWN, TWIN_UP, BUILT_IN], mode: "main", positions: { "w:builtin": "right:0.25" } },
  { label: "Carrying the laptop's island over the monitor's top right: its zones, that one lit",
    displays: [LAPTOP, MONITOR], mode: "cursor", drag: { x: 0.93, y: 0.03 } },
];

const params = new URLSearchParams(location.search);
const only = params.get("case");

if (only == null) {
  document.documentElement.classList.add("gallery");
  document.body.className = "";
  const list = document.createElement("div");
  list.className = "cases";
  CASES.forEach((c, i) => {
    for (const scheme of ["light", "dark"]) {
      const box = document.createElement("div");
      box.className = "case";
      box.innerHTML = `<p><b>${i}</b> ${c.label} · ${scheme}</p>`;
      const frame = document.createElement("iframe");
      frame.src = `./map-preview.html?case=${i}&scheme=${scheme}&section=island&islandTab=behavior`;
      box.append(frame);
      list.append(box);
    }
  });
  document.body.append(list);
} else {
  const c = CASES[Number(only)] ?? CASES[0];
  const url = new URL(location.href);
  if (!url.searchParams.has("section")) {
    url.searchParams.set("section", "island");
    url.searchParams.set("islandTab", "behavior");
    history.replaceState(null, "", url);
  }
  await import("../src/settings/main");
  const store = await import("../src/settings/store");
  const map = await until(() => document.querySelector<HTMLElement>(".ip-map"));
  store.settings.displayMode = c.mode;
  store.settings.displaySelection = c.selection ?? [];
  store.settings.displayPositions = c.positions ?? {};
  store.displays.list = c.displays;
  store.emit("displays");
  store.emit("settings");
  if (c.drag) carry(map, c.drag);
  const tiles = [...map.querySelectorAll<HTMLElement>(".ip-tile")].map((t) => {
    const r = t.getBoundingClientRect();
    return { key: t.dataset.key, x: r.x, y: r.y, w: r.width, h: r.height, lit: t.classList.contains("lit"),
      label: t.querySelector<HTMLElement>(".ip-tile-label")?.style.fontSize || "10px" };
  });
  document.getElementById("measure")!.textContent = JSON.stringify({ tiles, zones: map.querySelectorAll(".ip-zone").length });
}

/** Waits for the Settings window to have drawn what `find` looks for. */
async function until<T>(find: () => T | null): Promise<T> {
  for (;;) {
    const found = find();
    if (found) return found;
    await new Promise((r) => setTimeout(r, 20));
  }
}

/** Presses the first display's little island and carries it, without letting go. */
function carry(map: HTMLElement, to: { x: number; y: number }) {
  const hit = map.querySelector<HTMLElement>(".ip-tile .ip-mini-hit");
  const target = map.querySelectorAll<HTMLElement>(".ip-tile")[1];
  if (!hit || !target) return;
  const from = hit.getBoundingClientRect();
  const r = target.getBoundingClientRect();
  const init = { bubbles: true, pointerId: 7, button: 0, isPrimary: true };
  hit.dispatchEvent(new PointerEvent("pointerdown", {
    ...init, clientX: from.x + from.width / 2, clientY: from.y + from.height / 2,
  }));
  map.dispatchEvent(new PointerEvent("pointermove", {
    ...init, clientX: r.x + r.width * to.x, clientY: r.y + r.height * to.y,
  }));
}
