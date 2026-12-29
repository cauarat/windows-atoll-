// The speeds of a received voice message on Windows and Linux, checked against
// the Mac's: same three, same order, same words on the button, and the same
// answer to whatever was kept from last time.
//
// Run by scripts/test-voice-speed.sh, which supplies TABLE.

import { readFileSync } from "node:fs";
import { VOICE_SPEEDS, savedSpeed, speedAfter, speedLabel } from "../windows/src/core/voiceSpeed.ts";

let failures = 0;
const check = (ok: boolean, what: string) => {
  console.log(`  ${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failures++;
};

const rows = readFileSync(process.env.TABLE!, "utf8").trim().split("\n").map((line) => line.split("\t"));
const speeds = rows.filter((row) => row[0] === "speed");
const saved = rows.filter((row) => row[0] === "saved");

console.log("\nThe speeds match Swift");
check(speeds.length > 0 && speeds.map((row) => Number(row[1])).join() === VOICE_SPEEDS.join(),
      `the same ones, in the same order (${VOICE_SPEEDS.join(", ")})`);
for (const [, speed, label, after] of speeds) {
  check(speedLabel(Number(speed)) === label && speedAfter(Number(speed)) === Number(after),
        `${label}, then ${speedLabel(Number(after))}`);
}
for (const [, found, speed] of saved) {
  check(savedSpeed(found === "none" ? null : String(Number(found))) === Number(speed), `kept ${found} plays at ${speedLabel(Number(speed))}`);
}
check(savedSpeed("") === 1 && savedSpeed("fast") === 1, "words where a speed should be are 1x");

if (failures > 0) { console.log(`${failures} failed.`); process.exit(1); }
console.log("All good.");
