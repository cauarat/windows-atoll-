// The TypeScript rules for what each version has to show, on the cases the
// Swift suite runs, and the store's memory of what was answered. Run by
// scripts/test-whats-new.sh.

import { readFileSync } from "node:fs";
import { WhatsNew } from "../windows/src/core/whatsNew.ts";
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

// The store, on a computer of its own: who is offered it, and that the way back
// to it is there whatever was answered.
const kept = new Map<string, string>();
Object.assign(globalThis, {
  localStorage: { getItem: (k: string) => kept.get(k) ?? null, setItem: (k: string, v: string) => void kept.set(k, v) },
});
const launch = (version: string, news: string[]) => {
  WhatsNew.awaiting = false;
  WhatsNew.load(version, news);
  return WhatsNew.offer();
};
check(launch("0.1.44", ["drag"]) && WhatsNew.awaiting && WhatsNew.has, "store: after an update the card is put up");
check(launch("0.1.44", ["drag"]), "store: closed before an answer, it is put up again next time");
WhatsNew.settle();
check(!WhatsNew.awaiting && WhatsNew.has, "store: after \"Show me\" or \"Not now\" the option is still there");
check(!launch("0.1.44", ["drag"]) && !WhatsNew.awaiting && WhatsNew.has, "store: … and the card does not come back by itself");
WhatsNew.settle();
check(!launch("0.1.44", ["drag"]), "store: … nor after it was watched again from Settings");
check(!launch("0.1.45", []) && !WhatsNew.has, "store: a version with nothing to show has no option");
check(!launch("0.1.46", ["drag"]) && WhatsNew.has, "store: the next version with only that is not offered again, and has the option");
check(launch("0.1.46", ["emoji", "drag"]), "store: … and with something else to show, it is");
kept.set("whatsNewSettled", "0.1.44");
check(launch("0.1.44", shipped["0.1.44"]), "store: answered when there was only the drag, the whole of it is offered");
WhatsNew.settle();
check(!launch("0.1.44", shipped["0.1.44"]) && !launch("0.1.44", ["drag"]), "store: … once, and never less than it again");
kept.clear();
WhatsNew.load("0.1.44", ["drag"]);
WhatsNew.settle();
check(!launch("0.1.44", ["drag"]) && WhatsNew.has, "store: a fresh install is not offered it, and has the option");
process.exit(failures ? 1 : 0);
