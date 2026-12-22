// The TypeScript light, checked against the Swift one: every row of
// tests/fixtures/send-glow.tsv. Run by scripts/test-send-glow.sh, which
// supplies TABLE.

import { readFileSync } from "node:fs";
import { disc, goneAt, hop, light, reach, span, stroke, swell } from "../windows/src/core/sendGlow.ts";

const kinds: Record<string, { given: number; says(v: number[]): number[] }> = {
  light: {
    given: 3,
    says: ([now, fade, cut]) => {
      const times = { at: 0, fadeFrom: fade < 0 ? null : fade, cutAt: cut < 0 ? null : cut };
      return [light(now, times), goneAt(times) ?? -1];
    },
  },
  wave: { given: 3, says: ([t, w, h]) => [reach(t, w, h), span(w)] },
  arrow: { given: 1, says: ([t]) => [disc(t), swell(t), stroke(t)] },
  hop: { given: 1, says: ([u]) => { const h = hop(u); return [h.y, h.sx, h.sy, h.tilt]; } },
};
const rows = readFileSync(process.env.TABLE!, "utf8").trim().split("\n");
let failures = 0;
for (const row of rows) {
  const [kind, ...rest] = row.split("\t");
  const v = rest.map(Number);
  const { given, says } = kinds[kind];
  const got = says(v.slice(0, given)), want = v.slice(given);
  if (got.length !== want.length || got.some((g, i) => !(Math.abs(g - want[i]) <= 0.001))) {
    failures++;
    console.log(`  ✗ ${kind} ${v.slice(0, given).join(", ")}: got ${got.join(", ")} — Swift says ${want.join(", ")}`);
  }
}
console.log(`  ${failures ? "✗" : "✓"} ${rows.length - failures} of ${rows.length} rows agree with Swift`);
process.exit(failures || rows.length < 100 ? 1 : 0);
