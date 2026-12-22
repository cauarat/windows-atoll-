// The TypeScript display rules, checked against the Swift ones.
//
// IslandDisplays.swift and core/displays.ts are a hand-kept pair, and Rust has
// a third (displays.rs). Which display the live island goes to, which get a
// resting one, and what a drop does to the choice are decisions a user sees as
// "Mochi went somewhere else": the Swift suite dumps every combination it can
// think of to tests/fixtures/island-displays.tsv, and this answers each one.
//
// The named cases first, for what the table does not hold — the twins' keys
// and labels, the migration, and a display's own position.
//
// Run by scripts/test-island-displays.sh, which supplies TABLE.

import { readFileSync } from "node:fs";
import {
  MODES, afterDrop, duplicating, labels, matches, migratedMode, occupied, plan, pointerIsOn, position,
  toggling,
  type DisplayInfo, type Mode, type Point,
} from "../windows/src/core/displays.ts";

let failures = 0;
const check = (ok: boolean, what: string) => {
  console.log(`  ${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failures++;
};
const same = (got: string, want: string, what: string) =>
  check(got === want, `${what}${got === want ? "" : ` — got ${got}, Swift says ${want}`}`);

// ── The named cases, as IslandDisplaysTests.swift words them ─────────────────

console.log("\nTelling displays apart");

check(matches("samsung", "samsung#2"), "a bare UUID from an older build means both twins");
check(!matches("samsung#1", "samsung#2"), "…a key means exactly one");
check(!matches("sam", "samsung#1"), "…and a UUID is not a prefix of another");

/** This Mac: a notched laptop, and two identical Samsungs to its right. */
const named: DisplayInfo[] = [
  { id: "builtin", frame: { x: 0, y: 0, w: 1512, h: 982 }, name: "Built-in Retina Display" },
  { id: "samsung", frame: { x: 1512, y: 0, w: 1920, h: 1080 }, name: "LF24T35" },
  { id: "samsung", frame: { x: 3432, y: 0, w: 1920, h: 1080 }, name: "LF24T35" },
];
same(labels(named).join(" | "), "Built-in Retina Display | LF24T35 (1) | LF24T35 (2)",
  "Settings numbers the twins");
same(labels([named[0], named[2], named[1]]).join(" | "),
  "Built-in Retina Display | LF24T35 (2) | LF24T35 (1)", "…left to right, however they are listed");
same(labels([{ id: null, frame: { x: 0, y: 0, w: 800, h: 600 }, name: "" }]).join(""), "Display",
  "a display with no name is still called something");

console.log("\nThe four modes");

same(migratedMode(null, new Set()), "cursor",
  "before there were modes, nothing selected meant following the pointer");
same(migratedMode(null, new Set(["samsung"])), "custom", "…and a selection meant those displays");
same(migratedMode("all", new Set(["samsung"])), "all", "a stored mode wins");
same(migratedMode("everywhere", new Set()), "cursor", "a mode from a newer build falls back");
same(JSON.stringify(plan([], [], "all", new Set(), { x: 0, y: 0 }, null, false)),
  JSON.stringify({ live: null, resting: [] }), "no displays at all is nothing, not a crash");
check(pointerIsOn({ x: 700, y: 982 }, named[0].frame), "the very top row of a screen is on it");
check(!pointerIsOn({ x: 700, y: 0 }, named[0].frame), "…and the bottom row of the one above is not");

console.log("\nWhere on each");

same(position("samsung#2", { "samsung#2": "right:0.4" }, "top-centre"), "right:0.4",
  "a display with a position of its own");
same(position("samsung#1", { "samsung#2": "right:0.4" }, "top-centre"), "top-centre",
  "…its twin keeps the default");
same(position("constructor", {}, "top-centre"), "top-centre",
  "…and so does a key that happens to name something every object has");

// ── The table ─────────────────────────────────────────────────────────────────

const rows = readFileSync(process.env.TABLE!, "utf8")
  .trim().split(/\r?\n/).map((line) => line.split("\t"));

const displays: DisplayInfo[] = [];
const keys: string[] = [];
for (const [, key, x, y, w, h] of rows.filter((r) => r[0] === "display")) {
  keys.push(key);
  displays.push({ id: null, frame: { x: Number(x), y: Number(y), w: Number(w), h: Number(h) }, name: "" });
}

/** The pointers the table names, as IslandDisplaysTests.dump() places them. */
const CURSORS: Record<string, Point | null> = {
  laptop: { x: 700, y: 500 },
  twinA: { x: 2000, y: 500 },
  twinB: { x: 4000, y: 500 },
  nowhere: { x: -500, y: -500 },
  none: null,
  "top-of-laptop": { x: 700, y: 982 },
};

const modeOf = (s: string): Mode => {
  const m = MODES.find((x) => x === s);
  if (m == null) throw new Error(`the table names a mode this side does not have: ${s}`);
  return m;
};
const setOf = (s: string) => new Set(s === "-" ? [] : s.split(","));
const listOf = (xs: readonly (number | string)[]) => (xs.length === 0 ? "-" : xs.join(","));
const sorted = (s: ReadonlySet<string>) => listOf([...s].sort());

console.log("\nWhich island is where — every combination Swift wrote down");

let planned = 0;
let planWrong = 0;
for (const [, mode, sel, cursor, liveOn, locked, live, resting] of rows.filter((r) => r[0] === "plan")) {
  if (!(cursor in CURSORS)) throw new Error(`the table names a cursor this side does not know: ${cursor}`);
  const p = plan(displays, keys, modeOf(mode), setOf(sel), CURSORS[cursor],
    liveOn === "-" ? null : Number(liveOn), locked === "1");
  const got = `${p.live ?? "-"} ${listOf(p.resting)}`;
  planned++;
  if (got !== `${live} ${resting}`) {
    planWrong++;
    check(false, `${mode}, ${sel}, pointer ${cursor}, live on ${liveOn}${locked === "1" ? ", locked" : ""}`
      + ` — got ${got}, Swift says ${live} ${resting}`);
  }
}
check(planned > 0 && planWrong === 0, `${planned} plans, the same as Swift's`);

console.log("\nWhat a drop does to the choice of displays");

let dropped = 0;
let dropWrong = 0;
for (const [, mode, sel, origin, target, newMode, newSel] of rows.filter((r) => r[0] === "drop")) {
  const r = afterDrop(modeOf(mode), setOf(sel), keys, origin === "-" ? null : origin, target);
  const got = `${r.mode} ${sorted(r.selection)}`;
  dropped++;
  if (got !== `${newMode} ${newSel}`) {
    dropWrong++;
    check(false, `${mode}, ${sel}, from ${origin} to ${target} — got ${got}, Swift says ${newMode} ${newSel}`);
  }
}
check(dropped > 0 && dropWrong === 0, `${dropped} drops, the same as Swift's`);

console.log("\nWhat the island itself changes: a tick, and a duplicate put down");

let ticks = 0;
let tickWrong = 0;
for (const [, mode, sel, key, newMode, newSel] of rows.filter((r) => r[0] === "toggle")) {
  const r = toggling(key, modeOf(mode), setOf(sel), keys);
  const got = `${r.mode} ${sorted(r.selection)}`;
  ticks++;
  if (got !== `${newMode} ${newSel}`) {
    tickWrong++;
    check(false, `${mode}, ${sel}, ${key} — got ${got}, Swift says ${newMode} ${newSel}`);
  }
}
check(ticks > 0 && tickWrong === 0, `${ticks} ticks, the same as Swift's`);

let copies = 0;
let copyWrong = 0;
for (const [, mode, sel, origin, target, had, newMode, newSel] of rows.filter((r) => r[0] === "duplicate")) {
  const from = origin === "-" ? null : origin;
  const r = duplicating(target, from, modeOf(mode), setOf(sel), keys);
  const got = `${sorted(occupied(keys, modeOf(mode), setOf(sel), from))} ${r.mode} ${sorted(r.selection)}`;
  copies++;
  if (got !== `${had} ${newMode} ${newSel}`) {
    copyWrong++;
    check(false, `${mode}, ${sel}, from ${origin} to ${target} — got ${got}, Swift says ${had} ${newMode} ${newSel}`);
  }
}
check(copies > 0 && copyWrong === 0, `${copies} duplicates, the same as Swift's`);

console.log(failures === 0 ? "\nAll good." : `\n${failures} failed.`);
process.exit(failures === 0 ? 0 : 1);
