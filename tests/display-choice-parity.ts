// Choosing the displays from the island itself (windows/src/core/displayChoice.ts):
// what each entry of the map and of the menu does, against what
// IslandDisplayMenu.swift and IslandDisplayChip.swift do, and where both go.

import { anchorFor, METRICS, RULES_PC, restingRect } from "../windows/src/core/anchor.ts";
import { TILE_H, mapSpot, menuRows, menuSpot, mini, picked, tileWidth, type Choice } from "../windows/src/core/displayChoice.ts";

let failed = 0;
function check(what: string, got: unknown, want: unknown) {
  const a = JSON.stringify(got), b = JSON.stringify(want);
  if (a === b) return;
  failed++;
  console.error(`✗ ${what}\n    got  ${a}\n    want ${b}`);
}

const keys = ["A", "B", "C"];
const now = (mode: Choice["mode"], ...selection: string[]): Choice => ({ mode, selection: new Set(selection) });
const plain = (c: Choice | null) => (c ? [c.mode, [...c.selection].sort()] : null);
const pick = (id: string, c: Choice, here = "A", on = keys) => plain(picked(id, here, c, on));

// ── What a click does ─────────────────────────────────────────────────────────
check("one more display", pick("toggle:B", now("custom", "A")), ["custom", ["A", "B"]]);
check("the last to be ticked is every display", pick("toggle:C", now("custom", "A", "B")), ["all", ["A", "B", "C"]]);
check("one out of all of them leaves the others", pick("toggle:B", now("all")), ["custom", ["A", "C"]]);
check("the only one stays", pick("toggle:A", now("custom", "A")), ["custom", ["A"]]);
check("a display that is not there", pick("toggle:Z", now("custom", "A")), null);
check("only here", pick("only", now("all"), "B"), ["custom", ["B"]]);
check("on every one, the choice kept", pick("all", now("custom", "A")), ["all", ["A"]]);
check("after the pointer, the choice kept", pick("follow", now("custom", "A")), ["cursor", ["A"]]);
check("the map's All", pick("every", now("cursor")), ["all", []]);
check("the map's All again: only here", pick("every", now("all"), "C"), ["custom", ["C"]]);
check("more options choose nothing", pick("more", now("all")), null);

// ── The menu ──────────────────────────────────────────────────────────────────
const t = (s: string) => s;
const desk = [{ key: "A", label: "Built-in" }, { key: "B", label: "Studio" }];
const rows = (d: typeof desk, here: string, c: Choice) => menuRows(d, here, c, t)
  .map((r) => `${r.rule ? "— " : ""}${r.checked ? "✓ " : ""}${r.title}${r.badge ? ` (${r.badge})` : ""}${r.disabled ? " [off]" : ""}`);
check("two displays, one of them ticked", rows(desk, "A", now("custom", "A")), [
  "Show Notchy on", "✓ Built-in (this display) [off]", "Studio",
  "— ✓ Only on this display", "On every display", "Follow the pointer (1 Notchy)", "— More display options…",
]);
check("asked for on the other one", rows(desk, "B", now("custom", "A")).slice(1, 4),
      ["✓ Built-in [off]", "Studio (this display)", "— Only on this display"]);
check("on every display", rows(desk, "A", now("all")), [
  "Show Notchy on", "✓ Built-in (this display)", "✓ Studio",
  "— Only on this display", "✓ On every display", "Follow the pointer (1 Notchy)", "— More display options…",
]);
check("one display", rows(desk.slice(0, 1), "A", now("cursor")), [
  "Show Notchy on", "✓ Built-in [off]", "— Connect another display to choose [off]", "— More display options…",
]);

// ── The small Notchy on the map ───────────────────────────────────────────────
const size = { w: 1920, h: 1080 }, work = { x: 0, y: 0, w: 1920, h: 1040 };
check("a display is as wide as it is", tileWidth(size), 82);
for (const p of ["top-centre", "bottom-centre", "top-left", "bottom-right", "left:0.3", "right:0.9", "free:0.5,0.4"]) {
  const m = mini(size, work, p);
  check(`${p}: inside its display`, m.x >= 0 && m.y >= 0 && m.x + m.w <= 82 && m.y + m.h <= TILE_H, true);
  const tab = anchorFor(p, work.w, work.h).dock != null;
  check(`${p}: ${tab ? "standing" : "lying"}`, m.h > m.w, tab);
}
check("at the top it is against it", [mini(size, work, "top-centre").y, mini(size, work, "top-centre").square], [0, "top"]);
check("docked right it is flush", (() => { const m = mini(size, work, "right:0.5"); return [m.x + m.w, m.square]; })(), [82, "right"]);

// ── Where they go ─────────────────────────────────────────────────────────────
const chip = { w: 260, h: 88 };
const rest = (p: string) => restingRect(p, size, work, METRICS, RULES_PC);
const clear = (a: { x: number; y: number; w: number; h: number }, b: typeof a) =>
  a.x + a.w <= b.x || b.x + b.w <= a.x || a.y + a.h <= b.y || b.y + b.h <= a.y;
for (const p of ["top-centre", "bottom-centre", "top-left", "bottom-right", "left:0.02", "right:0.98", "free:0.5,0.4", "free:0.02,0.6"]) {
  const r = mapSpot(chip, rest(p), p, size, work);
  check(`${p}: the map is on the display`, r.x >= 6 && r.y >= 6 && r.x + r.w <= 1914 && r.y + r.h <= 1034, true);
  check(`${p}: and clear of the island`, clear(r, rest(p)), true);
}
check("under an island at the top", mapSpot(chip, rest("top-centre"), "top-centre", size, work).y, rest("top-centre").y + rest("top-centre").h + 10);
check("left of one docked right", (() => { const r = mapSpot(chip, rest("right:0.5"), "right:0.5", size, work); return r.x + r.w; })(), rest("right:0.5").x - 10);

const all = { x: 0, y: 0, ...size }, menu = { w: 220, h: 200 };
check("a menu hangs from the pointer", menuSpot(menu, { x: 900, y: 10 }, all), { x: 900, y: 10, ...menu });
check("to the other side near the corner", menuSpot(menu, { x: 1900, y: 1060 }, all), { x: 1680, y: 860, ...menu });

if (failed) process.exit(1);
console.log("display choice: the map and the menu do and say what the Mac's do");
