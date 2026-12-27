// The TypeScript voice transcript rules, checked against the Swift ones.
//
// `InboxAudio` and `core/voiceTranscript.ts` are a hand-kept pair. A pair that
// drifts is a voice message with nothing under it on one platform.
//
// Run by scripts/test-voice-transcript.sh, which supplies TABLE.

import { readFileSync } from "node:fs";
import {
  mergeAudio, needsWriting, retryDelay, transcriptLine, type TranscriptStatus,
} from "../windows/src/core/voiceTranscript.ts";

let failures = 0;
const check = (ok: boolean, what: string) => {
  console.log(`  ${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failures++;
};

const audio = (status: TranscriptStatus, words: string, durationSeconds: number | null = null) => ({
  attachmentId: "a1", storageFileId: "s1", fileName: "audio.ogg", contentType: "audio/ogg",
  durationSeconds, transcriptStatus: status, transcript: status === "ready" ? words : null,
});

const rows = readFileSync(process.env.TABLE!, "utf8").trim().split("\n").map((line) => line.split("\t"));

console.log("\nWindows and Linux say the same under the player");

for (const [kind, a, b, c] of rows) {
  if (kind === "line") {
    const status = a as TranscriptStatus;
    const mine = `${transcriptLine(status)} ${needsWriting(status)}`;
    check(mine === `${b} ${c}`, `${a} → ${b}` + (mine === `${b} ${c}` ? "" : ` (got ${mine})`));
  } else if (kind === "merge") {
    const merged = mergeAudio(audio(a as TranscriptStatus, "Oi, bom dia"), audio(b as TranscriptStatus, "Do Ato"));
    const mine = merged.transcriptStatus === "ready" ? `ready:${merged.transcript}` : merged.transcriptStatus;
    check(mine === c, `${a}, then the service says ${b} → ${c}` + (mine === c ? "" : ` (got ${mine})`));
  } else if (kind === "retry") {
    const mine = `${retryDelay(Number(a)) ?? "-"}`;
    check(mine === b, `after attempt ${a}, wait ${b}` + (mine === b ? "" : ` (got ${mine})`));
  } else {
    check(false, `a row nobody reads: ${kind}`);
  }
}

check(rows.length >= 6 + 36 + 4, `every answer was compared (${rows.length})`);
check(mergeAudio(audio("pending", "", 9), audio("pending", "")).durationSeconds === 9, "a length once known is kept");
check(mergeAudio(null, audio("none", "")).transcriptStatus === "none", "a first voice note is taken as it comes");

console.log("");
if (failures === 0) console.log("All good.");
else { console.log(`${failures} failed.`); process.exit(1); }
