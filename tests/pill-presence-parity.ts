// Who sleeps, Windows against the Mac.
//
// `PillPresence.swift` and `windows/src/core/pillPresence.ts` are a hand-kept
// pair. Every row the Swift side prints into tests/fixtures/pill-presence.tsv
// is asked again here and has to come back the same: a mascot asleep on one
// platform and awake on the other, for the same connection, is exactly the
// drift this is here to catch.
//
// Run by scripts/test-pill-presence.sh, which supplies TABLE.

import { readFileSync } from "node:fs";
import {
  MESSAGE_SERVICE_PILLS, PRESENCES, bodyHex, presenceDelay, presenceOf, sleeps,
  type PillLink, type PillPresence, type PresenceInputs,
} from "../windows/src/core/pillPresence.ts";

const lines = readFileSync(process.env.TABLE!, "utf8").trimEnd().split("\n");
const wrong: string[] = [];
const counts: Record<string, number> = {};

function inputs(music: string, states: string[]): PresenceInputs {
  const links: Record<string, PillLink> = {};
  const active = new Set<string>();
  MESSAGE_SERVICE_PILLS.forEach((id, k) => {
    const s = states[k];
    if (s === "off") return;
    active.add(id);
    if (s !== "none") links[id] = s as PillLink;
  });
  return { musicPlaying: music === "1", links, active };
}

for (const line of lines) {
  const f = line.split("\t");
  counts[f[0]] = (counts[f[0]] ?? 0) + 1;
  let got: string;
  switch (f[0]) {
    case "presence":
      got = presenceOf(f[1], inputs(f[2], [f[3], f[4], f[5]]), f[6] as PillPresence);
      break;
    case "delay":
      got = presenceDelay(f[1] as PillPresence, f[2] as PillPresence).toFixed(3);
      break;
    case "sleeps":
      got = sleeps(f[1] === "1", f[2] as PillPresence) ? "1" : "0";
      break;
    case "body":
      got = bodyHex(f[1], f[2] as PillPresence);
      break;
    default:
      got = "?";
  }
  if (got !== f[f.length - 1]) wrong.push(`${line} → ${got}`);
}

const complete = (counts.presence ?? 0) > 200 && counts.delay === PRESENCES.length ** 2
  && counts.sleeps === PRESENCES.length * 2 && (counts.body ?? 0) > 0;
const ok = wrong.length === 0 && complete;
console.log(`  ${ok ? "✓" : "✗"} Windows puts the same mascots to sleep as the Mac in all ${lines.length} cases`);
if (!complete) console.log(`      the table is missing rows: ${JSON.stringify(counts)}`);
for (const w of wrong.slice(0, 8)) console.log(`      ${w}`);
process.exit(ok ? 0 : 1);
