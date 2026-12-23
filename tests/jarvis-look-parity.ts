// Jarvis's look in TypeScript, checked against the Swift one.
//
// JarvisLook.swift and mochi/jarvisLook.ts are a hand-kept pair: the parts, the
// rules between them, the season and the pace of the radar. The Swift half says
// all it decides, one line each; this walks the same cases in the same order.
//
// Run by scripts/test-jarvis-look-parity.sh, which supplies the dump.

import { readFileSync } from "node:fs";
import {
  CHRISTMAS, EVERYDAY, JarvisRadar, PART_OPTIONS, PART_TITLE, everydayParts, festiveParts,
  isWearing, lookCharacter, parseLook, sameLook, summary, usesLight, wearing, wearsChristmas, wearsHeadset,
  type JarvisLook, type JarvisPace,
} from "../windows/src/mochi/jarvisLook.ts";

let failures = 0;
const check = (ok: boolean, what: string) => {
  console.log(`  ${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failures++;
};

const parts = [...everydayParts, ...festiveParts];
const mine: string[] = [];
const say = (...fields: string[]) => mine.push(fields.join("\t"));
const ids = (look: JarvisLook) => parts.map((part) => `${part}=${look[part]}`).join(" ");

for (const part of parts) {
  say("part", part, festiveParts.includes(part) ? "festive" : "everyday", PART_TITLE[part]);
  for (const option of PART_OPTIONS[part]) say("option", part, option.id, option.name, option.tile);
}
say("default", "everyday", ids(EVERYDAY));
say("default", "christmas", ids(CHRISTMAS));

const every = (base: JarvisLook) =>
  parts.flatMap((part) => PART_OPTIONS[part].map((option) => ({ ...base, [part]: option.id })));
const singles = [EVERYDAY, CHRISTMAS].flatMap(every);
for (const look of singles.flatMap(every)) {
  const c = lookCharacter(look), f = c.festive;
  say("rules", ids(look), `${usesLight(look)} ${wearsHeadset(look)}`,
    parts.map((part) => PART_OPTIONS[part].map((o) => (isWearing(look, part, o.id) ? "1" : "0")).join("")).join(" "),
    [c.accessory, c.eye, c.shape, f?.head, f?.eyes, f?.texture, f?.extra].map((id) => id ?? "-").join(":"),
    summary(look, (key) => key));
}
for (const look of singles) {
  for (const part of parts) {
    for (const option of PART_OPTIONS[part]) {
      say("wearing", ids(look), part, option.id, ids(wearing(look, part, option.id)));
    }
  }
}

const catalog = JSON.parse(readFileSync("i18n/catalog.json", "utf8")) as Record<string, Record<string, string>>;
const languages = [...new Set(Object.values(catalog).flatMap((entry) => (typeof entry === "object" ? Object.keys(entry) : [])))].sort();
for (const language of languages) {
  for (const look of singles) {
    say("summary", language, ids(look), summary(look, (key) => catalog[key]?.[language] ?? key));
  }
}

for (const json of readFileSync(process.env.STORED!, "utf8").trim().split("\n")) {
  const raw: unknown = JSON.parse(json);
  say("decode", json, ids(parseLook(raw)), ids(parseLook(raw, CHRISTMAS)));
}

for (const year of [2026, 2028]) {
  for (let month = 1; month <= 12; month++) {
    for (let day = 1; day <= new Date(year, month, 0).getDate(); day++) {
      for (const [hour, minute] of [[0, 0], [23, 59]]) {
        const date = new Date(year, month - 1, day, hour, minute);
        say("season", `${year} ${month} ${day} ${hour} ${minute}`, `${wearsChristmas(true, date)}`);
      }
    }
  }
}

for (const pace of ["resting", "working", "sleeping"] as JarvisPace[]) {
  const radar = new JarvisRadar();
  const now = () => say("radar", pace, `${radar.spin.toFixed(9)} ${radar.beat.toFixed(9)}`);
  now();
  for (let i = 1; i <= 300; i++) {
    radar.advance((i % 4) / 100, pace);
    now();
  }
}

// ── Compared, one kind of line at a time ──────────────────────────────────────

console.log("\nJarvis's look matches Swift");

const swift = readFileSync(process.env.SWIFT_DUMP!, "utf8").trimEnd().split("\n");
const of = (lines: string[], kind: string) => lines.filter((line) => line.startsWith(`${kind}\t`));
const WHAT: Record<string, string> = {
  part: "the parts, their order and titles", option: "every option: id, name and tile",
  default: "both default looks", rules: "what each look wears, lights and is called",
  wearing: "what comes off when a part changes", summary: `the summary, in ${languages.length} languages`,
  decode: "a stored look, whole or broken", season: "the season, day by day", radar: "the radar's pace",
};
for (const [kind, what] of Object.entries(WHAT)) {
  const theirs = of(swift, kind), ours = of(mine, kind);
  const off = theirs.findIndex((line, i) => line !== ours[i]);
  check(theirs.length > 0 && theirs.length === ours.length && off < 0, `${what} (${theirs.length})`);
  if (off >= 0) console.log(`      Swift       ${theirs[off]}\n      TypeScript  ${ours[off] ?? "nothing"}`);
  else if (theirs.length !== ours.length) console.log(`      Swift has ${theirs.length} lines, TypeScript ${ours.length}`);
}
check(swift.every((line) => line.split("\t")[0] in WHAT), "nothing Swift says goes unread");

// ── What the dump cannot say ──────────────────────────────────────────────────

const source = (path: string) => readFileSync(path, "utf8").replace(/\/\/.*$/gm, "").replace(/\/\*[\s\S]*?\*\//g, "");
const colours = (path: string) => (source(path).match(/#[0-9A-Fa-f]{6}\b/g) ?? []).join(" ");
for (const [theirs, ours] of [["JarvisHeadset.swift", "jarvisHeadset.ts"], ["JarvisMark.swift", "jarvisMark.ts"]]) {
  const want = colours(`NotchBuddy/Sources/App/${theirs}`), have = colours(`windows/src/mochi/${ours}`);
  check(want !== "" && want === have, `${ours} is drawn in the colours of ${theirs}`);
  if (want !== have) console.log(`      Swift       ${want}\n      TypeScript  ${have}`);
}

const christmasDay = new Date(2026, 11, 25), summer = new Date(2026, 6, 1);
check(wearsChristmas(true, christmasDay) && !wearsChristmas(false, christmasDay) && !wearsChristmas(true, summer),
  "the Christmas look is worn in season, and only when asked for");
check(sameLook(EVERYDAY, { ...EVERYDAY }) && !sameLook(EVERYDAY, CHRISTMAS), "two looks are the same part by part");
const fresh = parseLook(null, CHRISTMAS);
fresh.eyes = "dot";
check(CHRISTMAS.eyes === "sleepy", "a default handed out is a copy");
for (const part of parts) for (const { name, tile } of PART_OPTIONS[part]) {
  if (!catalog[name] || !catalog[tile]) check(false, `"${name}" / "${tile}" is in i18n/catalog.json`);
}
for (const key of [...Object.values(PART_TITLE), "%@ body", "eyes: %@", "%@ (Christmas)", "%@ light", "Christmas"]) {
  if (!catalog[key]) check(false, `"${key}" is in i18n/catalog.json`);
}

if (failures) {
  console.log(`\n${failures} check(s) failed.\n`);
  process.exit(1);
}
console.log("\nAll Jarvis look parity checks passed.\n");
