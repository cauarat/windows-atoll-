#!/usr/bin/env node
// Writes shared/emojis/<language>.json: every emoji the reply tray offers, in
// catalogue order, with the name and the keywords its search reads.
//
//   node scripts/generate-emojis.mjs --write          # the version below, from the CDN
//   node scripts/generate-emojis.mjs --write <dir>    # <dir>/{en,es,pt}.json, already downloaded
//   node scripts/generate-emojis.mjs                  # says what would change, writes nothing
//
// The data is emojibase-data (https://emojibase.dev), MIT; see NOTICE. The Mac
// app bundles these files and the Windows and Linux app imports them, so both
// find the same emoji for the same word. Only one language is read at a time.
//
// The shape is flat on purpose, one emoji a line so an update reads as a diff:
//   [["smileys", [["😀", "grinning face", "cheerful|cheery|…"], …]], …]
// A fourth field is the Unicode version, only on emoji new enough that the
// system font may not draw them yet: the apps leave those out when it cannot.

import { readFileSync, writeFileSync, mkdirSync, existsSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const VERSION = "18.0.0";
/** Newer than this is not drawn by any system Notchy runs on yet. */
const NEWEST = 17;
/** Drawn everywhere Notchy runs: Windows 10 is the one that stopped here. */
const SETTLED = 12;

/** emojibase's group numbers. 2 is "component": skin tones on their own. */
const GROUPS = [
  [0, "smileys"], [1, "people"], [3, "nature"], [4, "food"], [5, "travel"],
  [6, "activities"], [7, "objects"], [8, "symbols"], [9, "flags"],
];
const LANGUAGES = { en: "en", es: "es", "pt-BR": "pt" };

/** Words people here look the everyday ones up by, that the data leaves out. */
const ALSO = {
  es: { "👍": ["vale"], "👀": ["mirando"] },
  pt: { "👍": ["joinha"], "🙏": ["amém", "obrigada", "obrigado", "por favor"] },
};

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const write = args.includes("--write");
const dir = args.find((a) => !a.startsWith("--"));

async function source(lang) {
  if (dir) return JSON.parse(readFileSync(join(dir, `${lang}.json`), "utf8"));
  const url = `https://cdn.jsdelivr.net/npm/emojibase-data@${VERSION}/${lang}/data.json`;
  const res = await fetch(url);
  if (!res.ok) throw new Error(`${url}: ${res.status}`);
  return res.json();
}

function render(data, also = {}) {
  const groups = GROUPS.map(([number, id]) => {
    const rows = data
      .filter((e) => e.group === number && e.version <= NEWEST)
      .sort((a, b) => a.order - b.order)
      .map((e) => {
        const keys = [...(e.tags ?? []), ...(also[e.emoji] ?? [])].map((t) => t.replaceAll("|", " ").trim()).filter(Boolean).join("|");
        const row = [e.emoji, e.label, keys];
        if (e.version > SETTLED) row.push(e.version);
        return JSON.stringify(row);
      });
    return `[${JSON.stringify(id)},[\n${rows.join(",\n")}\n]]`;
  });
  return `[\n${groups.join(",\n")}\n]\n`;
}

let stale = false;
for (const [language, lang] of Object.entries(LANGUAGES)) {
  const file = join(root, "shared/emojis", `${language}.json`);
  const text = render(await source(lang), ALSO[lang]);
  const count = JSON.parse(text).reduce((n, [, list]) => n + list.length, 0);
  if (existsSync(file) && readFileSync(file, "utf8") === text) {
    console.log(`  = ${language}: ${count} emoji, unchanged`);
    continue;
  }
  stale = true;
  if (write) {
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, text);
  }
  console.log(`  ${write ? "✓" : "!"} ${language}: ${count} emoji${write ? " written" : " would change"}`);
}
if (stale && !write) process.exitCode = 1;
