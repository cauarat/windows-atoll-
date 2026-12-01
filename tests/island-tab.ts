// The docked tab's geometry — the TypeScript half of
// tests/IslandTabLayoutTests.swift. The Swift suite dumps its answers to
// tests/fixtures/island-tab.tsv and this file asks windows/src/core/tab.ts the
// same questions, row by row, then holds core/layout.ts and core/anchor.ts to
// the sizes they repeat.
//
// Run by scripts/test-island-tab.sh.

import { readFileSync } from "node:fs";
import * as tab from "../windows/src/core/tab.ts";
import { TAB_W, botPosition, tabHeight } from "../windows/src/core/layout.ts";
import { DEFAULT_TAB } from "../windows/src/core/anchor.ts";
import { HANDLE_REACH, handleZone } from "../windows/src/core/grab.ts";
import { compactContent } from "../windows/src/core/replica.ts";

const table = process.env.TABLE;
if (!table) throw new Error("TABLE=tests/fixtures/island-tab.tsv must point at the Swift dump");
const rows = readFileSync(table, "utf8").split("\n").filter((l) => l.length > 0).map((l) => l.split("\t"));

let failures = 0;
let counted = 0;
function check(ok: boolean, what: string) {
  counted++;
  if (!ok) { failures++; console.log(`  ✗ ${what}`); }
}
const near = (a: number, b: number) => Math.abs(a - b) < 1e-6;
const num = (s: string) => Number(s);

const CONSTS: Record<string, number> = {
  width: tab.TAB_WIDTH, disc: tab.DISC, gap: tab.GAP, pitch: tab.PITCH, ear: tab.EAR_RADIUS,
  corner: tab.CORNER_RADIUS, shoulder: tab.SHOULDER, first: tab.FIRST_SLOT, tail: tab.TAIL,
  plus: tab.PLUS_GLYPH, handleRadius: tab.HANDLE_RADIUS, handleDrop: tab.HANDLE_DROP,
  handleReach: tab.HANDLE_REACH, handleStroke: tab.HANDLE_STROKE, hoverScale: tab.HOVER_SCALE,
  pickerWidth: tab.PICKER_WIDTH, pickerRow: tab.PICKER_ROW, pickerHeader: tab.PICKER_HEADER,
  pickerInset: tab.PICKER_INSET, pickerDivider: tab.PICKER_DIVIDER, pickerGap: tab.PICKER_GAP,
};
const COUNTS: Record<string, number> = {
  defaultSlots: tab.DEFAULT_SLOTS, maxSlots: tab.MAX_SLOTS, maxCharacters: tab.MAX_CHARACTERS,
};

console.log("IslandTabLayout — tab.ts against the Swift table");
for (const r of rows) {
  const [kind] = r;
  switch (kind) {
    case "const": {
      const v = CONSTS[r[1]];
      check(v !== undefined && near(v, num(r[2])), `${r[1]} is ${r[2]} (got ${v})`);
      break;
    }
    case "count": {
      const v = COUNTS[r[1]];
      check(v === num(r[2]), `${r[1]} is ${r[2]} (got ${v})`);
      break;
    }
    case "height":
      check(near(tab.tabHeight(num(r[1])), num(r[2])), `${r[1]} slots stand ${r[2]} tall (got ${tab.tabHeight(num(r[1]))})`);
      check(near(tabHeight(num(r[1])), num(r[2])), `layout.ts agrees ${r[1]} slots stand ${r[2]} tall`);
      break;
    case "slot": {
      const c = tab.slotCenter(num(r[1]));
      check(near(c.x, num(r[2])) && near(c.y, num(r[3])), `slot ${r[1]} is at ${r[2]},${r[3]} (got ${c.x},${c.y})`);
      break;
    }
    case "hit": {
      const got = tab.slotAt({ x: num(r[1]), y: num(r[2]) }, num(r[3]));
      const want = r[4] === "-" ? null : num(r[4]);
      check(got === want, `(${r[1]},${r[2]}) on a ${r[3]}-slot tab is slot ${r[4]} (got ${got})`);
      break;
    }
    case "handle": {
      const a = tab.handleArc(num(r[2]), r[1] === "right");
      const ok = near(a.cx, num(r[3])) && near(a.cy, num(r[4])) && near(a.r, num(r[5]))
        && near(a.startDegrees, num(r[6])) && near(a.endDegrees, num(r[7])) && a.clockwise === (r[8] === "1");
      check(ok, `${r[1]} handle at ${r[2]}: ${JSON.stringify(a)} vs ${r.slice(3).join(" ")}`);
      break;
    }
    case "ink":
      check(near(tab.handleInkBottom(num(r[2])), num(r[3])), `${r[1]} handle ink ends at ${r[3]}`);
      break;
    case "outline": {
      const pts = tab.outlinePoints(tab.TAB_WIDTH, num(r[2]), r[1] === "right", num(r[3]), num(r[4]));
      let ok = pts.length === 8;
      for (let i = 0; i < 8 && ok; i++) {
        ok = near(pts[i].x, num(r[5 + 2 * i])) && near(pts[i].y, num(r[6 + 2 * i]));
      }
      check(ok, `${r[1]} outline at ${r[2]} (ear ${r[3]}, corner ${r[4]}): ${JSON.stringify(pts)}`);
      // The SVG path visits the same points: each is spelt out in it, in order.
      // With no ear the ear's ends are not visited, and with no corner the
      // corner's are not — a radius-0 arc is skipped, not drawn.
      const d = tab.outlinePath(tab.TAB_WIDTH, num(r[2]), r[1] === "right", num(r[3]), num(r[4]));
      const spelt = (p: { x: number; y: number }) => `${Math.round(p.x * 100) / 100} ${Math.round(p.y * 100) / 100}`;
      const expectedVisits = pts.filter((_, i) => !((num(r[3]) === 0 && (i === 1 || i === 6)) || (num(r[4]) === 0 && (i === 3 || i === 4))));
      let at = 0, inOrder = true;
      for (const p of expectedVisits) {
        const k = d.indexOf(spelt(p), at);
        if (k < 0) { inOrder = false; break; }
        at = k + 1;
      }
      check(inOrder, `${r[1]} outline path at ${r[2]} visits its turning points in order: ${d}`);
      break;
    }
    case "picker": {
      const s = tab.pickerSize(num(r[1]), num(r[2]));
      check(near(s.w, num(r[3])) && near(s.h, num(r[4])), `a picker of ${r[1]} rows, ${r[2]} dividers is ${r[3]}×${r[4]} (got ${s.w}×${s.h})`);
      break;
    }
    case "origin": {
      const size = tab.pickerSize(13, 1);
      const p = tab.pickerOrigin(num(r[2]), size, r[1] === "right",
        { x: num(r[3]), y: num(r[4]), w: num(r[5]), h: num(r[6]) });
      check(near(p.x, num(r[7])) && near(p.y, num(r[8])), `${r[1]} picker for slot ${r[2]} opens at ${r[7]},${r[8]} (got ${p.x},${p.y})`);
      break;
    }
    case "maxfit":
      check(tab.maxSlotsFitting(num(r[1])) === num(r[2]), `${r[1]} tall fits ${r[2]} slots (got ${tab.maxSlotsFitting(num(r[1]))})`);
      break;
    case "slots": {
      const pinned = r[1] === "-" ? [] : r[1].split(",");
      const chars = r[2] === "-" ? [] : r[2].split(",");
      const got = tab.slotsFor(pinned, chars, r[3] === "1").map(tab.slotKey).join(",");
      check(got === r[4], `slots(${r[1]}; ${r[2]}; cue ${r[3]}) = ${r[4]} (got ${got})`);
      break;
    }
    case "arranged": {
      const pinned = r[1] === "-" ? [] : r[1].split(",");
      const chars = r[2] === "-" ? [] : r[2].split(",");
      const hidden = r[4] === "-" ? [] : r[4].split(",");
      const order = r[5] === "-" ? [] : r[5].split(",");
      const got = tab.slotsFor(pinned, chars, r[3] === "1", hidden, order).map(tab.slotKey).join(",");
      check(got === r[6], `slots(${r[1]}; ${r[2]}; cue ${r[3]}; away ${r[4]}; order ${r[5]}) = ${r[6]} (got ${got})`);
      break;
    }
    default:
      throw new Error(`the table has a row kind this test does not know: ${kind}`);
  }
}

console.log("\nIslandTabLayout — the sizes the other files repeat");
check(TAB_W === tab.TAB_WIDTH, "layout.ts TAB_W is the tab's width");
const mochi = botPosition("compact", "overview", tab.tabHeight(2), 0, "automatic", false, "tab");
check(mochi.cx === tab.slotCenter(0).x && mochi.cy === tab.slotCenter(0).y && mochi.diameter === tab.DISC,
  "layout.ts puts Mochi in the first slot, a disc wide");
// Dragged down the column he goes with his slot; taken off it, he is not drawn.
const moved = botPosition("compact", "overview", tab.tabHeight(4), 0, "automatic", false, "tab", 2);
check(moved.cx === tab.slotCenter(2).x && moved.cy === tab.slotCenter(2).y && moved.diameter === tab.DISC,
  "layout.ts follows Mochi down the column");
const gone = botPosition("compact", "overview", tab.tabHeight(3), 0, "automatic", false, "tab", null);
check(gone.opacity === 0 && gone.diameter === 0, "layout.ts draws nothing where Mochi was taken off the tab");
check(DEFAULT_TAB.w === tab.TAB_WIDTH && near(DEFAULT_TAB.h, tab.tabHeight(tab.DEFAULT_SLOTS)),
  "anchor.ts DEFAULT_TAB is Mochi and the +");
check(HANDLE_REACH === tab.HANDLE_REACH, "grab.ts reaches as far under the tab as the handle");
const zone = handleZone(tab.tabSize(5));
check(zone.x === 0 && zone.y === 314 && zone.w === 56 && zone.h === 24, "the handle band is the tab's own width");
check(counted > 0, `the table has rows to check (${counted})`);

console.log("\nThe ears outside a bar or a card against its bezel");
check(tab.BEZEL_EAR === 14, "the ear is the prototype's 14");

console.log("\nMoving a button along the column");
// Mochi, the cue, a, b, c, the "+": everything above the "+" moves, so the
// run is slots 0 to 4.
const column = tab.slotsFor(["a", "b", "c"], [], true);
const whole = { lo: 0, hi: 5 };
const r = { lo: 2, hi: 5 };
const runText = (run: tab.Run | null) => (run ? `${run.lo}..<${run.hi}` : "nil");
check(runText(tab.movableRange(column)) === "0..<5", "a column of five under the + is the run 0..<5");
check(tab.movableRange(tab.slotsFor([], [], false)) === null, "Mochi and the + alone is no run at all");
check(runText(tab.movableRange(tab.slotsFor(["a"], [], false))) === "0..<2", "Mochi and one button is a run of two");
check(tab.removable({ kind: "add" }) === false, "the + is never in it");
check(tab.removable({ kind: "cue" }) && tab.removable({ kind: "mochi" }), "every other slot is");
const y2 = tab.slotCenter(2).y;
check(tab.dropIndex(-100, whole) === 0, "over the whole column a button can reach Mochi's slot");
check(tab.dropIndex(y2, r) === 2, "at its own centre a button lands where it was");
check(tab.dropIndex(y2 + 26.9, r) === 2, "just under half a pitch down it is still slot 2");
check(tab.dropIndex(y2 + 27.1, r) === 3, "…and just over, slot 3");
check(tab.dropIndex(1000, r) === 4, "it cannot pass the +");
check(tab.dropIndex(-100, r) === 2, "it cannot pass the cue");
check(tab.dragY(1000, r) === tab.slotCenter(4).y + 27, "the dragged centre stops half a pitch under the run");
check(tab.dragY(-100, r) === y2 - 27, "…and half a pitch above it");
check(tab.dragY(y2 + 40, r) === y2 + 40, "…and is the pointer's in between");
const down: tab.Drag = { from: 2, y: 0, to: 4 };
check(tab.drawnIndex(3, down) === 2, "a dragged to the end: b steps up");
check(tab.drawnIndex(4, down) === 3, "…c steps up");
check(tab.drawnIndex(2, down) === 4, "…a answers where it would land");
check(tab.drawnIndex(5, down) === 5, "…the + stays");
const up: tab.Drag = { from: 4, y: 0, to: 2 };
check(tab.drawnIndex(2, up) === 3, "c dragged to the top: a steps down");
check(tab.drawnIndex(3, up) === 4, "…b steps down");
check(tab.drawnIndex(0, up) === 0, "…Mochi stays");
check(tab.reordered(["a", "b", "c"], 2, 4, r).join() === "b,c,a", "a dropped at the end");
check(tab.reordered(["a", "b", "c"], 4, 2, r).join() === "c,a,b", "c dropped at the top");
check(tab.reordered(["a", "b", "c"], 3, 3, r).join() === "a,b,c", "b dropped where it was");
check(tab.reordered(["a", "b", "c"], 2, 9, r).join() === "a,b,c", "a drop outside the list changes nothing");
check(tab.reordered(column.slice(0, 5).map(tab.slotKey), 0, 4, whole).join()
  === "cue,pinned:a,pinned:b,pinned:c,mochi", "a column's keys reorder the same way");
check(tab.pinnedID("pinned:integration_ato") === "integration_ato" && tab.pinnedID("mochi") === null,
  "only a pinned key carries an id");

console.log("\nWhat the cue slot takes with it when it goes");
// The clock and the glass are drawn in the cue's slot on a tab. Right-click
// the cue off and `compactContent` must withhold both: placed anyway, they
// fall back to the bar's content centre, which on a tab is a glass adrift
// under the "+" — what shipped in 0.1.38.
const withCue = tab.slotsFor(["a"], [], true);
const noCue = tab.slotsFor(["a"], [], true, ["cue"]);
check(tab.hasCue(withCue), "a waiting cue is a slot in the column");
check(!tab.hasCue(noCue), "…and right-clicked off, it is not");
const resting = (over: Record<string, unknown>) =>
  ({ timer: null, sip: null, tabSlots: [], ...over }) as unknown as Parameters<typeof compactContent>[1];
const sip = { sip: 0.5 };
const clock = { timer: { kind: "focus", remaining: 60, endsAt: null, paused: false } };
// A bar keeps every one of them, as it always did.
check(compactContent("compact", resting(sip), false) === "sip", "a bar shows the glass");
check(compactContent("compact", resting(clock), false) === "timer", "…the clock before it");
check(compactContent("compact", resting({}), false) === "grid", "…and the faces otherwise");
check(compactContent("compact", resting({}), true) === null, "…none with the characters off");
// A tab shows them only while it has a cue to show them in, and never the faces.
const onTab = (over: Record<string, unknown>, slots: tab.Slot[]) =>
  compactContent("compact", resting({ ...over, tabSlots: slots }), false, true);
check(onTab(sip, withCue) === "sip", "a tab with a cue shows the glass in it");
check(onTab(clock, withCue) === "timer", "…and the clock");
check(onTab(sip, noCue) === null, "a tab whose cue was taken off shows no glass");
check(onTab(clock, noCue) === null, "…and no clock");
check(onTab({}, withCue) === null, "the faces have a slot each: never the bar's corner");

if (failures > 0) {
  console.log(`\n${failures} check(s) failed`);
  process.exit(1);
}
console.log(`\nIsland tab layout (TypeScript): ${counted} checks passed`);
