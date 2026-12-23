// The TypeScript message-card heights, checked against the Swift ones.
//
// `IslandView.messageHeight` and `core/layout.ts`'s `messageCardHeight` are a
// hand-kept pair, and the cap is worse than hand-kept: ChatGPT is a window of
// its own on Windows rather than a view in the island, so there is no local
// number for `MESSAGE_EXPANDED_CAP` to be derived from. It is the Mac's 650,
// copied. A copy that drifts is a card that stops growing at the wrong place
// on one platform, or grows past the window it is drawn in.
//
// Run by scripts/test-island-owner.sh, which supplies TABLE.

import { readFileSync } from "node:fs";
import { emojiTrayHeight, messageCardHeight, writingOverflow, writingRoom } from "../windows/src/core/layout.ts";

let failures = 0;
const check = (ok: boolean, what: string) => {
  console.log(`  ${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failures++;
};

const rows = readFileSync(process.env.TABLE!, "utf8")
  .trim().split("\n").map((line) => line.split("\t"));

console.log("\nThe message card is as tall here as Swift says it is");

for (const [attachments, notice, overflow, canReply, open, height] of rows) {
  const tray = emojiTrayHeight(canReply === "true", open === "true");
  const mine = messageCardHeight(Number(attachments), notice === "true", Number(overflow) + tray);
  const want = Number(height);
  check(
    mine === want,
    `${attachments} file(s), notice ${notice}, overflow ${overflow}, `
      + `${canReply === "true" ? `emoji ${open === "true" ? "open" : "row"}` : "no reply"} → ${want}`
      + (mine === want ? "" : ` (got ${mine})`),
  );
}

// The card for writing to somebody, which is that card with the words being
// typed where the message would be.
console.log("\nAnd so is the card for writing to somebody");

const writing = readFileSync(process.env.WRITING!, "utf8")
  .trim().split("\n").map((line) => line.split("\t"));
check(writing.length > 30, `${writing.length} cards to compare`);
for (const [attachments, notice, draft, open, height, room] of writing) {
  const files = Number(attachments), words = Number(draft);
  const said = notice === "true", emojis = open === "true";
  const tall = messageCardHeight(files, said, writingOverflow(words, emojis));
  const shown = writingRoom(words, emojis, files, said);
  if (tall === Number(height) && shown === Number(room)) continue;
  check(false, `${files} file(s), notice ${notice}, draft ${draft}, emoji ${open}: `
    + `${tall} and ${shown} for ${height} and ${room}`);
}
check(failures === 0, "as tall, and with as much room for the words, in every one");

console.log("");
if (failures === 0) console.log("All good.");
else { console.log(`${failures} failed.`); process.exit(1); }
