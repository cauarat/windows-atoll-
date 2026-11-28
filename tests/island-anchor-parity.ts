// The TypeScript anchor rules, checked against the Swift ones.
//
// IslandAnchor.swift and core/anchor.ts are a hand-kept pair, and a third port
// of the same arithmetic lives in Rust (anchor.rs). Where they disagree, Rust
// puts the window in one place and the page draws the island in another — an
// island that is not where it looks, which is an island nobody can click. The
// Swift suite dumps its table to tests/fixtures/island-anchor.tsv and this
// compares every row of it, so drift is a failing build.
//
// Run by scripts/test-island-anchor.sh, which supplies TABLE.

import { readFileSync } from "node:fs";
import {
  RULES_MAC, RULES_PC, alignOf, anchorFor, dropPosition, edgeOf, form, formatDock, formatFree,
  islandX, islandY, metricsFor, panelOrigin, parseDock, parseFree, restingRect, squareEdge, zones,
  type DropZoneKind, type Metrics, type Rect, type Rules, type Size,
} from "../windows/src/core/anchor.ts";

let failures = 0;
const check = (ok: boolean, what: string) => {
  console.log(`  ${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failures++;
};

const rows = readFileSync(process.env.TABLE!, "utf8")
  .trim().split(/\r?\n/).map((line) => line.split("\t"));

/**
 * Swift prints a CGFloat as "580.0", "62.5", "276.05280000000005": the shortest
 * digits that read back as the same double, an integer with ".0" on it, and an
 * exponent below 1e-4 or past 2^53. Written the same way here, the comparison
 * is exact string equality — a last-bit difference is a failure, as it should
 * be when the other two ports are compared against the same table.
 */
function num(v: number): string {
  if (Number.isNaN(v)) return "nan";
  if (!Number.isFinite(v)) return v > 0 ? "inf" : "-inf";
  if (Object.is(v, -0)) return "-0.0";
  const abs = Math.abs(v);
  if (abs !== 0 && (abs < 1e-4 || abs >= 2 ** 53)) {
    return v.toExponential().replace(/e([+-])(\d)$/, (_, sign, digit) => `e${sign}0${digit}`);
  }
  return Number.isInteger(v) ? `${v}.0` : String(v);
}

const same = (got: string, want: string, what: string) =>
  check(got === want, `${what}${got === want ? "" : ` — got ${got}, Swift says ${want}`}`);

// ── The made-up displays and islands the table was written for ───────────────

const metrics = new Map<string, Metrics>();
const rules = new Map<string, Rules>();
const displays = new Map<string, { screen: Size; work: Rect }>();

console.log("\nThe island's sizes and the platforms' rules");

for (const [, name, restW, restH, panelW, panelH, tabW, tabH] of rows.filter((r) => r[0] === "metrics")) {
  const m = metricsFor(Number(restW), Number(restH), Number(panelW), Number(panelH));
  metrics.set(name, m);
  same(`${num(m.tabW)} × ${num(m.tabH)}`, `${tabW} × ${tabH}`, `${name}: the tab is Mochi and the +, 56 × 152`);
}

const OURS: Record<string, Rules> = { pc: RULES_PC, mac: RULES_MAC };
for (const [, name, topOverFrame, bottomGap] of rows.filter((r) => r[0] === "rules")) {
  const r = OURS[name];
  check(r != null, `${name}: a set of rules this side knows`);
  if (r == null) continue;
  rules.set(name, r);
  same(`${r.topOverFrame.join(",")} ${num(r.bottomGap)}`, `${topOverFrame} ${bottomGap}`,
    `${name}: the same spots over the frame, the same gap at the bottom`);
}

for (const [, name, sw, sh, wx, wy, ww, wh] of rows.filter((r) => r[0] === "display")) {
  displays.set(name, {
    screen: { w: Number(sw), h: Number(sh) },
    work: { x: Number(wx), y: Number(wy), w: Number(ww), h: Number(wh) },
  });
}

console.log("\nReading the preference");

for (const [, input, stored] of rows.filter((r) => r[0] === "parse")) {
  const d = parseDock(input);
  const f = d == null ? parseFree(input) : null;
  const mine = d != null
    ? formatDock(d.side, d.fy)
    : f != null ? formatFree(f.fx, f.fy) : `${edgeOf(input)}-${alignOf(input)}`;
  same(mine, stored, `${JSON.stringify(input)} reads as ${stored}`);
}

// ── Every row about one island on one display ────────────────────────────────

function setting(mName: string, rName: string, dName: string) {
  const m = metrics.get(mName);
  const r = rules.get(rName);
  const d = displays.get(dName);
  if (!m || !r || !d) throw new Error(`the table names ${mName}/${rName}/${dName} but never defines it`);
  return { m, r, ...d };
}

const kindName = (k: DropZoneKind) => (k.type === "preset" ? k.name : `dock-${k.side}`);
const rect = (r: Rect) => [r.x, r.y, r.w, r.h].map(num).join(" ");

console.log("\nThe zones a drag lights up");

const zoneRows = rows.filter((r) => r[0] === "zone");
const combos = [...new Set(zoneRows.map((r) => r.slice(1, 4).join("\t")))];
for (const combo of combos) {
  const [mName, rName, dName] = combo.split("\t");
  const { m, r, screen, work } = setting(mName, rName, dName);
  const want = zoneRows.filter((row) => row.slice(1, 4).join("\t") === combo);
  const mine = zones(screen, work, m, r);
  same(String(mine.length), String(want.length), `${mName}/${rName} on ${dName}: as many zones`);
  want.forEach((row, i) => {
    const z = mine[i];
    const [kind, ...nums] = row.slice(4);
    const wantRect = nums.slice(0, 4).join(" ");
    const wantLanding = nums.slice(4, 8).join(" ");
    const got = z ? `${kindName(z.kind)} ${rect(z.rect)} → ${rect(z.landing)}` : "nothing";
    same(got, `${kind} ${wantRect} → ${wantLanding}`, `${mName} on ${dName}: ${kind}`);
  });
}

console.log("\nThe island lands where Swift says it does");

for (const row of rows.filter((r) => r[0] === "case")) {
  const [, mName, rName, dName, label, px, py, cx, cy, stored, ...placed] = row;
  const { m, r, screen, work } = setting(mName, rName, dName);
  const where = `${mName} on ${dName}, ${label}`;

  const mine = dropPosition(
    { x: Number(px), y: Number(py) }, { x: Number(cx), y: Number(cy) }, screen, work, m, r,
  );
  same(mine, stored, `${where} → ${stored}`);

  const a = anchorFor(stored, work.w, work.h, m);
  const o = panelOrigin(stored, screen, work, m, r);
  const rest = restingRect(stored, screen, work, m, r);
  const got = [
    a.edge, a.align, a.hug ?? "-", squareEdge(a) ?? "-", form(a),
    num(o.x), num(o.y), num(rest.x), num(rest.y), num(rest.w), num(rest.h),
    num(islandX(a, 640, m)), num(islandY(a, 160, m)),
  ].join(" ");
  same(got, placed.join(" "), `${where} — placed the same`);
}

const counted = rows.filter((r) => ["parse", "zone", "case"].includes(r[0])).length;
check(counted > 0, `the table has rows to check (${counted})`);

console.log(failures === 0 ? "\nAll good." : `\n${failures} failed.`);
process.exit(failures === 0 ? 0 : 1);
