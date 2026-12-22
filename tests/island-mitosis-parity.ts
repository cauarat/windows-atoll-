// The TypeScript split, checked against the Swift one: every frame of
// tests/fixtures/island-mitosis.tsv. Run by scripts/test-island-mitosis.sh,
// which supplies TABLE.

import { readFileSync } from "node:fs";
import { homeward, intoHand, split, type Blob } from "../windows/src/core/mitosis.ts";

const kinds = { split, intoHand, homeward };
const rows = readFileSync(process.env.TABLE!, "utf8").trim().split("\n");
let failures = 0;
for (const row of rows) {
  const [kind, ...rest] = row.split("\t");
  const v = rest.map(Number);
  const blob = (i: number): Blob => ({ cx: v[i], cy: v[i + 1], w: v[i + 2], h: v[i + 3] });
  const f = kinds[kind as keyof typeof kinds](v[0], blob(1), blob(5));
  const got = [f.half.cx, f.half.cy, f.half.w, f.half.h, f.neck, f.home];
  if (got.some((g, i) => Math.abs(g - v[9 + i]) > 0.001)) {
    failures++;
    console.log(`  ✗ ${kind} at ${v[0]}: got ${got.join(", ")} — Swift says ${v.slice(9).join(", ")}`);
  }
}
console.log(`  ${failures ? "✗" : "✓"} ${rows.length - failures} of ${rows.length} frames agree with Swift`);
process.exit(failures || rows.length < 100 ? 1 : 0);
