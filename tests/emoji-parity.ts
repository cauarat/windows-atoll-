// The reply tray's emoji on Windows and Linux, checked against the Mac.
//
// `EmojiCatalog.swift` and `core/emoji.ts` read the same files, but the search
// is a hand-kept pair. One that drifts is a word that finds an emoji on one
// platform and nothing on the other.
//
// Run by scripts/test-emoji.sh, which supplies TABLE.

import { readFileSync } from "node:fs";
import { EMOJI_COLUMNS, EmojiCatalog, isPlaceFlag, QUICK_EMOJIS, type EmojiFile } from "../windows/src/core/emoji.ts";

let failures = 0;
const check = (ok: boolean, what: string) => {
  console.log(`  ${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failures++;
};

const files = new Map<string, EmojiFile>();
const file = (language: string): EmojiFile => {
  let read = files.get(language);
  if (!read) files.set(language, read = JSON.parse(readFileSync(`shared/emojis/${language}.json`, "utf8")) as EmojiFile);
  return read;
};
const catalogs = new Map(["en", "es", "pt-BR"].map((language) => [language, new EmojiCatalog(file(language))]));

console.log("\nA word finds here what Swift says it finds");
// Not trimmed: a query may end in a space, and one that finds nothing ends the
// line with an empty field.
const rows = readFileSync(process.env.TABLE!, "utf8").split("\n").filter(Boolean).map((line) => line.split("\t"));
check(rows.length > 30, `every query is there (${rows.length})`);
for (const [language, query, want] of rows) {
  const mine = catalogs.get(language)!.find(query).map((emoji) => emoji.character).join(" ");
  const count = want === "" ? 0 : want.split(" ").length;
  check(mine === want, `${language} "${query}" → ${count}` + (mine === want ? "" : ` (got ${mine.slice(0, 60)})`));
}

console.log("\nThe tray");
const pt = catalogs.get("pt-BR")!;
check(QUICK_EMOJIS.length === EMOJI_COLUMNS - 1, "the chevron has the last column of the quick row");
check(QUICK_EMOJIS.every((emoji) => pt.nameOf(emoji) !== null), "the quick row is all in the catalogue");
check(pt.rows.flatMap((row) => "emojis" in row ? row.emojis : []).length === pt.all.length, "every emoji is laid out");

console.log("\nWindows, which draws no country's flag");
const windows = new EmojiCatalog(file("pt-BR"), () => true, false);
check(windows.all.every((emoji) => !isPlaceFlag(emoji.character)), "is offered none");
check(windows.nameOf("🏁") !== null && windows.nameOf("🏴‍☠️") !== null, "and keeps the flags that are nobody's");
check(windows.find("brasil").every((emoji) => emoji.character !== "🇧🇷"), "nor does searching find one");
check(windows.all.every((emoji, at) => emoji.id === at), "without leaving a hole in the order");

console.log("");
if (failures === 0) console.log("All good.");
else { console.log(`${failures} failed.`); process.exit(1); }
