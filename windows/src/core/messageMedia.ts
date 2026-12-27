// What the message card draws in its body, and how it says what a file is —
// the twins of `MessageMedia` in MessageCopy.swift, `InboxAudio.isAudio` and
// `InboxFileRow` on the Mac. No imports, so the parity test can run it under
// Node alone.

export type MessageMediaKind = "voice" | "photo" | "files" | "text";

/** What a message may carry that the card draws. */
export interface MediaCarrier {
  audio?: unknown | null;
  photo?: unknown | null;
  files?: readonly unknown[] | null;
}

/**
 * The voice message's player, the photo, the files, or the words alone — the
 * same order as Copy (`copyKind`), on purpose: what a click copies is what the
 * card shows. A message that carries a file never falls back to
 * "📎 Sent a file" alone. `MessageMedia.of` on the Mac.
 */
export function messageMedia(message: MediaCarrier): MessageMediaKind {
  if (message.audio) return "voice";
  if (message.photo) return "photo";
  if (message.files && message.files.length > 0) return "files";
  return "text";
}

/**
 * Extensions WhatsApp, phones and browsers record voice in, for a file whose
 * content type did not come through. `InboxAudio.audioExtensions`.
 */
const AUDIO_EXTENSIONS = new Set([
  "ogg", "oga", "opus", "mp3", "m4a", "aac", "wav", "amr", "weba", "caf", "flac",
]);

/** The rule every source shares — `InboxAudio.isAudio`, `message_proto::is_audio`. */
export function isAudio(contentType: string | null | undefined, fileName: string | null | undefined): boolean {
  const type = (contentType ?? "").toLowerCase();
  if (type.startsWith("audio/")) return true;
  // A WhatsApp voice note has been seen as `video/ogg`, and some gateways
  // send everything as octet-stream: the name decides then.
  if (type !== "" && !type.endsWith("/ogg") && type !== "application/octet-stream") return false;
  const name = fileName ?? "";
  const dot = name.lastIndexOf(".");
  return dot >= 0 && AUDIO_EXTENSIONS.has(name.slice(dot + 1).toLowerCase());
}

/** A file the row describes — `MessageFile` in bridge.ts, `InboxFile` on the Mac. */
export interface RowFile {
  name: string;
  mimeType: string;
  byteCount: number;
}

/** The last part of a path, as `NSString.lastPathComponent` takes it. */
function lastPathComponent(name: string): string {
  const parts = name.split("/").filter((part) => part !== "");
  return parts.length > 0 ? parts[parts.length - 1] : "";
}

/** `NSString.pathExtension`: after the last dot of the last part, never a leading one. */
function pathExtension(name: string): string {
  const last = lastPathComponent(name);
  const dot = last.lastIndexOf(".");
  return dot > 0 ? last.slice(dot + 1) : "";
}

/**
 * The name it was sent under, without any folder a sender's machine put in
 * front of it. `InboxFileRow.displayName`.
 */
export function fileDisplayName(file: RowFile | null | undefined): string {
  const last = lastPathComponent(file?.name ?? "");
  return last === "" ? "📎" : last;
}

/**
 * A size the way the Mac's `ByteCountFormatter` (`.file`) says it: powers of
 * a thousand, whole kilobytes, one decimal for megabytes, two for more.
 */
export function byteCountLabel(bytes: number): string {
  if (bytes < 1000) return `${bytes} ${bytes === 1 ? "byte" : "bytes"}`;
  const units: Array<[string, number]> = [["KB", 0], ["MB", 1], ["GB", 2], ["TB", 2]];
  let value = bytes / 1000;
  let unit = 0;
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1000;
    unit += 1;
  }
  const [label, digits] = units[unit];
  const shown = new Intl.NumberFormat(undefined, { maximumFractionDigits: digits }).format(value);
  return `${shown} ${label}`;
}

/** "PDF · 1.2 MB", and "+2" when more files came with it. `InboxFileRow.detail`. */
export function fileDetail(file: RowFile | null | undefined, more: number): string {
  const parts: string[] = [];
  if (file) {
    const ext = pathExtension(file.name);
    if (ext !== "") {
      parts.push(ext.toUpperCase());
    } else {
      const sub = file.mimeType.split("/").pop() ?? "";
      if (sub !== "") parts.push(sub.toUpperCase());
    }
    if (file.byteCount > 0) parts.push(byteCountLabel(file.byteCount));
  }
  if (more > 0) parts.push(`+${more}`);
  return parts.join(" · ");
}

export type FileSymbol = "pdf" | "table" | "archive" | "photo" | "film" | "audio" | "doc";

/** What kind of file it is, by its type or its extension. `InboxFileRow.symbol`. */
export function fileSymbol(file: RowFile | null | undefined): FileSymbol {
  if (!file) return "doc";
  const ext = pathExtension(file.name).toLowerCase();
  const mime = file.mimeType.toLowerCase();
  if (ext === "pdf" || mime === "application/pdf") return "pdf";
  if (["xls", "xlsx", "csv", "numbers", "ods"].includes(ext)) return "table";
  if (["zip", "rar", "7z", "gz", "tar"].includes(ext)) return "archive";
  if (mime.startsWith("image/")) return "photo";
  if (mime.startsWith("video/") || ["mp4", "mov", "m4v", "webm", "avi"].includes(ext)) return "film";
  if (isAudio(file.mimeType, file.name)) return "audio";
  return "doc";
}
