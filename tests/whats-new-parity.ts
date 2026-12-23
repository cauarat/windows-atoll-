// The TypeScript rules for what each version has to show, on the cases the
// Swift suite runs, and the store's memory of what was answered. Run by
// scripts/test-whats-new.sh.

import { readFileSync } from "node:fs";
import { offers, storiesOf } from "../windows/src/core/whatsNewRules.ts";

const read = (path: string) => JSON.parse(readFileSync(path, "utf8"));
const { table, cases } = read("tests/fixtures/whats-new.json");
let failures = 0;
const check = (ok: boolean, what: string) => {
  if (!ok) failures++;
  console.log(`  ${ok ? "✓" : "✗"} ${what}`);
};
for (const c of cases) {
  const same = JSON.stringify(storiesOf(c.version, table)) === JSON.stringify(c.stories);
  check(same && offers(c.version, c.settled, table) === c.offers, `TypeScript: ${c.name}`);
}
const shipped = read("shared/whats-new.json");
check(Object.entries(shipped).every(([v, s]) => storiesOf(v, shipped).length === (s as string[]).length),
  "TypeScript: every story shared/whats-new.json names is one the app can tell");
check(storiesOf("constructor", shipped).length === 0, "TypeScript: a version is only ever looked up as a version");
process.exit(failures ? 1 : 0);
