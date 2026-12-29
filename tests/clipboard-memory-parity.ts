// The manager's page previews a nickname and a drag by the rules the Mac and
// Rust keep them by. Same fixture as tests/ClipboardMemoryTests.swift and
// windows/src-tauri/src/clipboard.rs.

import { readFileSync } from "node:fs";
import { badge, carried, cleanedNickname, initials, landing, moved, phraseMatches } from "../windows/src/core/clipboardMemory.ts";

const cases = JSON.parse(readFileSync("tests/fixtures/clipboard-memory.json", "utf8"));
let checks = 0;
let failures = 0;
function equal(got: unknown, expected: unknown, what: string) {
  checks += 1;
  if (JSON.stringify(got) === JSON.stringify(expected)) return;
  failures += 1;
  console.error(`  ✗ ${what}: ${JSON.stringify(got)}, not ${JSON.stringify(expected)}`);
}

for (const c of cases.nicknames) equal(cleanedNickname(c.typed), c.expect, `nickname of ${JSON.stringify(c.typed)}`);
for (const c of cases.initials) equal(initials(c.text), c.expect, `initials of ${JSON.stringify(c.text)}`);
for (const c of cases.moving) {
  const to = Math.min(c.to, c.list.length - 1);
  equal(to === c.at ? null : moved(c.list, c.at, to), c.expect, `${c.list} with ${c.at} moved to ${c.to}`);
}

equal(badge("Segue o link", ""), "SL", "no nickname, the initials");
equal(badge("Segue o link", " Link  da reunião "), "Link da", "a nickname, cleaned");
equal(cleanedNickname("🙏🏼".repeat(21)), "🙏🏼".repeat(20), "a cut splits no emoji");
equal(phraseMatches({ text: "Segue o link", nickname: "Reunião" }, "reuni"), true, "found by its nickname");
equal(phraseMatches({ text: "Segue o link" }, "LINK"), true, "found by its words");
equal(phraseMatches({ text: "Segue o link", nickname: null }, "ata"), false, "not found");
for (const c of cases.dragging) {
  const what = `#${c.from} of ${c.count} dragged ${c.by}`;
  equal(landing(c.from, c.by, 46, c.count, c.now), c.to, `${what}, about to land at ${c.now}, lands`);
  equal(carried(c.from, c.by, 46, c.count), c.carried, `${what} goes`);
}

if (failures > 0) {
  console.error(`\n${failures} of ${checks} failed`);
  process.exit(1);
}
console.log(`  ✓ the manager's page: ${checks} checks`);
