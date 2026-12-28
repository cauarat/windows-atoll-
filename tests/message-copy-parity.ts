// What Copy copies, on Windows, checked against the Mac.
//
// `MessageCopy.content` and `core/messageCopy.ts`'s `copyKind` and
// `copyFiles` are a hand-kept pair. A pair that drifts is a card that offers
// Copy on one platform and not the other, copies "📎 Sent a file" where the
// other copies the PDF, or one photo of an album where the other copies all.
//
// Run by scripts/test-message-copy.sh, which supplies TABLE.

import { readFileSync } from "node:fs";
import { LINE_MARKS, copyFiles, copyKind, splitMark, type CopyFile } from "../windows/src/core/messageCopy.ts";
import { fileDetail, fileDisplayName, fileSymbol, isAudio, messageMedia } from "../windows/src/core/messageMedia.ts";
import { FILE_ROW_HEIGHT, VOICE_GAP, VOICE_PLAYER_HEIGHT } from "../windows/src/core/layout.ts";

let failures = 0;
const check = (ok: boolean, what: string) => {
  console.log(`  ${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failures++;
};

// The same files MessageCopyTests.swift builds its rows from.
const photoFile: CopyFile = { fileId: "abc", name: "IMG_1.jpg", mimeType: "image/jpeg", byteCount: 1000 };
const audioFile: CopyFile = { fileId: "s1", name: "audio.ogg", mimeType: "audio/ogg", byteCount: 5120 };
const others: CopyFile[] = [
  { fileId: "f1", name: "boleto.pdf", mimeType: "application/pdf", byteCount: 80213 },
  { fileId: "f2", name: "notas.xlsx", mimeType: "application/vnd.ms-excel", byteCount: 9000 },
];

const rows = readFileSync(process.env.TABLE!, "utf8").trim().split("\n").map((line) => line.split("\t"));

console.log("\nA card copies here what Swift says it copies");

for (const [encoded, hasPhoto, hasAudio, extra, expectedKind, expectedCount] of rows) {
  const text = encoded === "<nil>" ? null : encoded.replace(/\\n/g, "\n");
  const photo = hasPhoto === "true";
  const audio = hasAudio === "true";
  const message = {
    text,
    photo: photo ? photoFile : null,
    audio: audio ? { storageFileId: "s1" } : null,
    files: [...(photo ? [photoFile] : []), ...(audio ? [audioFile] : []), ...others.slice(0, Number(extra))],
  };
  const kind = copyKind(message) ?? "none";
  // A voice message is copied as its own audio file, not through copyFiles.
  const count = kind === "voice" ? 1 : copyFiles(message).length;
  const ok = kind === expectedKind && String(count) === expectedCount;
  check(ok,
        `text ${JSON.stringify(text)}, photo ${hasPhoto}, audio ${hasAudio}, ${extra} more → `
        + `${expectedKind}, ${expectedCount} file(s)` + (ok ? "" : ` (got ${kind}, ${count})`));
}

console.log("\nAn album is copied photo first, the rest in the order they were sent");
const album = copyFiles({ photo: photoFile, files: [others[0], photoFile, others[1]] });
check(album.map((file) => file.fileId).join(",") === "abc,f1,f2", album.map((file) => file.fileId).join(","));

// MessageCopyTests.swift's "What the card draws". The card used to say
// "📎 Sent a file" and nothing else for every document and every Mattermost
// voice message: a message with a file must draw it, in the order Copy hands
// it on.
console.log("\nAn emoji the app wrote becomes an icon");
const split = (line: string, written?: string) => {
  const { mark, words } = splitMark(line, written);
  return `${mark ?? "-"}|${words}`;
};
check(split("📎 Sent a file") === "file|Sent a file", "a file");
check(split("📷 boleto", "boleto") === "photo|boleto", "a photo, with what was written beside it");
check(split("🎤 Voice message") === "voice|Voice message", "a voice message");
check(split("⚠ failed") === "failed|failed", "a step that failed");
check(split("📷 olha isso", "📷 olha isso") === "-|📷 olha isso", "the sender's own emoji stays");
check(split("⚠️ urgente") === "-|⚠️ urgente" && split("🎉 oi") === "-|🎉 oi", "so does any other");
const swiftMarks = /case (file = .*)/.exec(readFileSync("NotchBuddy/Sources/App/MessageCopy.swift", "utf8"))?.[1];
check(Object.entries(LINE_MARKS).map(([emoji, mark]) => `${mark} = "${emoji}"`).join(", ") === swiftMarks,
      "the same marks as the Mac");

console.log("\nThe card draws what Swift says it draws");
const voice = { storageFileId: "s1" };
check(messageMedia({ audio: voice, files: [audioFile] }) === "voice", "a voice message draws the player");
check(messageMedia({ photo: photoFile, files: [photoFile, others[0]] }) === "photo", "a photo draws the photo");
check(messageMedia({ files: [others[0]] }) === "files", "a PDF alone draws the file row, not a line of text");
check(messageMedia({ files: [] }) === "text", "words alone are words");
const shapes = [
  { photo: null, audio: null, files: [others[0]] },
  { photo: photoFile, audio: null, files: [photoFile] },
  { photo: null, audio: voice, files: [audioFile] },
  { photo: null, audio: null, files: [] },
];
const agree = ["Oi", null, "  "].every((text) => shapes.every((shape) => {
  const drawn = messageMedia(shape);
  const copied = copyKind({ ...shape, text }) ?? "none";
  return drawn === copied || (drawn === "text" && copied === "none");
}));
check(agree, "the card and Copy always agree");

console.log("\nOne rule for audio, as InboxAudio.isAudio");
check(isAudio("audio/ogg; codecs=opus", "x"), "an audio type is audio");
check(!isAudio("image/jpeg", "a.ogg"), "a photo's type is never audio");
check(isAudio("application/octet-stream", "PTT-2026.opus"), "octet-stream goes by the name");
check(isAudio(null, "nota.mp3") && isAudio(null, "x.ogg") && !isAudio(null, "a.pdf"),
      "nota.mp3 and x.ogg are audio, a.pdf is not");

console.log("\nThe files row says what InboxFileRow says");
check(fileDisplayName({ name: "C:/Users/x/contrato.pdf", mimeType: "", byteCount: 0 }) === "contrato.pdf",
      "a folder in front of the name is dropped");
check(fileDisplayName({ name: "", mimeType: "", byteCount: 0 }) === "📎", "no name is a paperclip");
const detail = fileDetail({ name: "contrato.pdf", mimeType: "application/pdf", byteCount: 1200 }, 2);
// ByteCountFormatter's `.file` style: powers of a thousand, whole kilobytes.
check(detail === "PDF · 1 KB · +2", `type, size and how many more (${detail})`);
check(fileDetail({ name: "scan", mimeType: "image/png", byteCount: 0 }, 0) === "PNG",
      "no extension says the type's own name");
check(fileSymbol(others[0]) === "pdf" && fileSymbol(others[1]) === "table" && fileSymbol(audioFile) === "audio",
      "a PDF, a spreadsheet and audio each get their own icon");

console.log("\nThe body's rows are as tall as MessageBodyMetrics says");
const metrics = readFileSync("NotchBuddy/Sources/App/MessageBodyMetrics.swift", "utf8");
const swiftNumber = (name: string) =>
  Number(new RegExp(`static let ${name}: CGFloat = ([0-9.]+)`).exec(metrics)?.[1] ?? NaN);
check(FILE_ROW_HEIGHT === swiftNumber("fileRowHeight"), `files row ${FILE_ROW_HEIGHT}`);
check(VOICE_PLAYER_HEIGHT === swiftNumber("voicePlayerHeight"), `voice player ${VOICE_PLAYER_HEIGHT}`);
check(VOICE_GAP === swiftNumber("voiceGap"), `gap under it ${VOICE_GAP}`);

console.log("");
if (failures === 0) console.log("All good.");
else { console.log(`${failures} failed.`); process.exit(1); }
