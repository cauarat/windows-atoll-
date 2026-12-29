/**
 * Files staged on a reply, before it is sent.
 *
 * The hand-kept twin of `NotchBuddy/Sources/App/ReplyAttachment.swift`. Both
 * sides are dumped and diffed by `scripts/test-reply-attachments.sh`, so a
 * kind, a limit or a MIME type gained on one side and missed on the other is a
 * failing build rather than a file the other platform quietly refuses.
 *
 * Pure over its arguments, exactly as the Swift is: nothing here touches the
 * filesystem or Tauri.
 */

export type AttachmentKind = "image" | "pdf" | "document" | "audio" | "video" | "other";

export interface ReplyAttachment {
  id: string;
  /** Absolute path on disk, as Rust reported it. */
  path: string;
  name: string;
  byteCount: number;
  kind: AttachmentKind;
}

/** A file offered to the reply box, with its size already read. */
export interface AttachmentCandidate {
  path: string;
  byteCount: number;
  /** False for a directory. The caller knows; this module does not look. */
  isRegularFile?: boolean;
}

/** How much one service takes, for one file and for a whole message. */
export interface AttachmentCeiling {
  perFile: number;
  /** Null where the files go up one at a time and nothing adds them up. */
  total: number | null;
}

/**
 * What a reply will carry.
 *
 * The ceiling belongs to the service, not to this app: one number for all three
 * was 20 MB, and turned away a 27 MB video Mattermost would have taken without
 * a word. `maxBytesPerFile` and `maxTotalBytes` are what is left for where
 * nothing better is known. A refusal from the server is still shown as it comes
 * back: a proxy in front of it may stop short of what it says.
 */
export const AttachmentLimits = {
  maxCount: 10,
  maxBytesPerFile: 20 * 1024 * 1024,
  maxTotalBytes: 50 * 1024 * 1024,
  /**
   * What a Mattermost server takes until somebody changes it, and what is
   * assumed until it has said (`Bridge.mattermostMaxFileSize`).
   */
  mattermostBytesPerFile: 100 * 1024 * 1024,
  /**
   * Past this a server's own word is not taken: a file is read whole into
   * memory on its way up, and the ceiling is what keeps that bounded.
   */
  mattermostMostBytesPerFile: 256 * 1024 * 1024,
  /** Ato's storage, `ATO_MAX_UPLOAD_BYTES` in `message_proto.rs`. */
  atoBytesPerFile: 25 * 1024 * 1024,
  /**
   * How long a voice note may run before the recorder stops itself.
   *
   * Derived from `maxBytesPerFile`, not chosen for its own sake: refusing a
   * recording *after* it is made, for a size nobody was shown, is the one
   * outcome worth engineering away. Five minutes is ~9.6 MB of 16 kHz WAV,
   * which is what this platform records when the webview will not give it
   * `audio/mp4` — inside 20 MB, the least any service takes, with the slack
   * that says the cap is the clock and never the scales.
   */
  maxRecordingSeconds: 300,
} as const;

/**
 * What `source` takes. `serverMaximum` is what the Mattermost server said, once
 * it has. `AttachmentLimits.ceiling(for:serverMaximum:)` on the Mac.
 *
 * WhatsApp keeps the careful numbers: its files are handed to the page whole,
 * all in one call.
 */
export function ceilingFor(
  source: string | null,
  serverMaximum: number | null = null,
): AttachmentCeiling {
  switch (source) {
    case "mattermost": {
      const said = serverMaximum !== null && serverMaximum > 0
        ? serverMaximum
        : AttachmentLimits.mattermostBytesPerFile;
      return { perFile: Math.min(said, AttachmentLimits.mattermostMostBytesPerFile), total: null };
    }
    case "ato":
      return { perFile: AttachmentLimits.atoBytesPerFile, total: AttachmentLimits.maxTotalBytes };
    default:
      return { perFile: AttachmentLimits.maxBytesPerFile, total: AttachmentLimits.maxTotalBytes };
  }
}

/** A ceiling the way it is spoken: "100 MB". */
export function limitLabel(bytes: number): string {
  return bytes >= 1024 * 1024
    ? `${Math.floor(bytes / (1024 * 1024))} MB`
    : `${Math.floor(bytes / 1024)} KB`;
}

/**
 * Which services can carry a file on a reply — `MessageSource.supportsAttachments`
 * from `MessageSource.swift`.
 *
 * Here rather than in `state.ts` beside the other per-source tables for one
 * blunt reason: `tests/reply-attachment-parity.ts` can import this file and
 * cannot import that one, so here the Swift dump is checked against the value
 * that actually ships instead of against a copy kept by hand.
 */
export const SUPPORTS_ATTACHMENTS: Record<string, boolean> = {
  mattermost: true,
  // Uploaded to Actuar's storage first, then named in the message.
  ato: true,
  // The page takes the file, pasted or dropped the way a person would.
  whatsapp: true,
};

const IMAGE_EXTENSIONS = [
  "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "tiff", "bmp",
];

/**
 * `webm` is deliberately missing, and this is the comment that keeps it that
 * way: the server reads a file's type from its *name*, and every MIME table
 * resolves `.webm` to `video/webm`. A voice note saved under that extension is
 * delivered to the other person as a video, so the Tauri recorder re-encodes
 * to WAV rather than claiming webm here. Nor is it a video below: it may be the
 * one or the other, and a chip should not guess.
 */
const AUDIO_EXTENSIONS = ["m4a", "mp3", "wav", "aac", "ogg", "opus", "flac", "amr"];

/**
 * A MIME more than a look: a clip declared as bytes arrives as a file to
 * download, where `video/mp4` arrives as something to press play on.
 */
const VIDEO_EXTENSIONS = ["mp4", "m4v", "mov", "avi", "mkv"];

const DOCUMENT_EXTENSIONS = [
  "txt", "md", "csv", "json", "yaml", "yml", "xml", "rtf",
  "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key",
];

/** Every extension either side claims, for the parity dump. */
export const KNOWN_EXTENSIONS = [
  ...IMAGE_EXTENSIONS, "pdf", ...DOCUMENT_EXTENSIONS, ...AUDIO_EXTENSIONS,
  ...VIDEO_EXTENSIONS,
];

export function extensionOf(pathOrName: string): string {
  const leaf = baseName(pathOrName);
  const dot = leaf.lastIndexOf(".");
  return dot <= 0 ? "" : leaf.slice(dot + 1);
}

/** The last path component, for either separator — the app runs on both. */
export function baseName(path: string): string {
  const cut = Math.max(path.lastIndexOf("/"), path.lastIndexOf("\\"));
  return cut < 0 ? path : path.slice(cut + 1);
}

export function kindFor(extension: string): AttachmentKind {
  const ext = extension.toLowerCase();
  if (IMAGE_EXTENSIONS.includes(ext)) return "image";
  if (ext === "pdf") return "pdf";
  if (AUDIO_EXTENSIONS.includes(ext)) return "audio";
  if (VIDEO_EXTENSIONS.includes(ext)) return "video";
  if (DOCUMENT_EXTENSIONS.includes(ext)) return "document";
  return "other";
}

/** The handful worth naming. Anything else is bytes, and says so. */
export function mimeTypeFor(extension: string): string {
  switch (extension.toLowerCase()) {
    case "jpg": case "jpeg": return "image/jpeg";
    case "png":  return "image/png";
    case "gif":  return "image/gif";
    case "webp": return "image/webp";
    case "heic": return "image/heic";
    case "heif": return "image/heif";
    case "tiff": return "image/tiff";
    case "bmp":  return "image/bmp";
    case "pdf":  return "application/pdf";
    case "m4a":  return "audio/mp4";
    case "mp3":  return "audio/mpeg";
    case "wav":  return "audio/wav";
    case "aac":  return "audio/aac";
    // A bare `.opus` file is Opus in an Ogg container, so it is audio/ogg too;
    // `audio/opus` names the codec and no server looks it up.
    case "ogg": case "opus": return "audio/ogg";
    case "flac": return "audio/flac";
    case "amr":  return "audio/amr";
    case "mp4":  return "video/mp4";
    case "m4v":  return "video/x-m4v";
    case "mov":  return "video/quicktime";
    case "avi":  return "video/x-msvideo";
    case "mkv":  return "video/x-matroska";
    case "txt":  return "text/plain";
    case "md":   return "text/markdown";
    case "csv":  return "text/csv";
    case "json": return "application/json";
    case "xml":  return "application/xml";
    case "yaml": case "yml": return "application/yaml";
    case "rtf":  return "application/rtf";
    case "zip":  return "application/zip";
    default:     return "application/octet-stream";
  }
}

/**
 * Rounded the way a file size is spoken rather than computed — the chip has
 * room for "2.4 MB" and none for "2,411,724 bytes".
 */
export function sizeLabel(byteCount: number): string {
  const units = ["B", "KB", "MB", "GB"];
  let value = byteCount;
  let unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit += 1;
  }
  if (unit === 0) return `${byteCount} B`;
  return `${value < 10 ? value.toFixed(1) : value.toFixed(0)} ${units[unit]}`;
}

/**
 * Why a file was turned away. A size carries the ceiling it broke, ready to
 * read: "too big" with no number leaves somebody trimming a video by guesswork.
 */
export type AttachmentRejection =
  | { reason: "tooMany" }
  | { reason: "tooLarge"; name: string; limit: string }
  | { reason: "wouldExceedTotal"; name: string; limit: string }
  | { reason: "duplicate"; name: string }
  | { reason: "notAFile"; name: string };

/**
 * The sentence in English, the one the tests read. The card shows the same one
 * in the user's language — `localizedRejection` in `island/replyAttachments.ts`.
 */
export function rejectionMessage(rejection: AttachmentRejection): string {
  switch (rejection.reason) {
    case "tooMany":
      return `That is more than ${AttachmentLimits.maxCount} files.`;
    case "tooLarge":
      return `${rejection.name} is over ${rejection.limit}.`;
    case "wouldExceedTotal":
      return `${rejection.name} would take the reply over ${rejection.limit}.`;
    case "duplicate":
      return `${rejection.name} is already attached.`;
    case "notAFile":
      return `${rejection.name} is a folder.`;
  }
}

export interface IntakeResult {
  accepted: ReplyAttachment[];
  rejected: AttachmentRejection[];
}

let counter = 0;
function nextId(): string {
  counter += 1;
  return `att-${counter}`;
}

/**
 * Decides which of `candidates` join `existing`.
 *
 * Order matters and is deliberate, and matches the Swift: a file is checked
 * against what is already staged *and* against the ones accepted earlier in
 * the same drop, so dropping the same file twice in one gesture is caught.
 *
 * `ceiling` is what the service they are going to takes.
 */
export function acceptAttachments(
  candidates: AttachmentCandidate[],
  existing: ReplyAttachment[],
  ceiling: AttachmentCeiling = ceilingFor(null),
  ids: string[] = [],
): IntakeResult {
  const result: IntakeResult = { accepted: [], rejected: [] };
  const staged = [...existing];
  let total = existing.reduce((sum, a) => sum + a.byteCount, 0);
  let idIndex = 0;

  for (const candidate of candidates) {
    const name = baseName(candidate.path);

    if (candidate.isRegularFile === false) {
      result.rejected.push({ reason: "notAFile", name });
      continue;
    }
    if (staged.length >= AttachmentLimits.maxCount) {
      // One complaint, however many are left.
      if (!result.rejected.some((r) => r.reason === "tooMany")) {
        result.rejected.push({ reason: "tooMany" });
      }
      continue;
    }
    if (staged.some((a) => a.path === candidate.path)) {
      result.rejected.push({ reason: "duplicate", name });
      continue;
    }
    if (candidate.byteCount > ceiling.perFile) {
      result.rejected.push({ reason: "tooLarge", name, limit: limitLabel(ceiling.perFile) });
      continue;
    }
    if (ceiling.total !== null && total + candidate.byteCount > ceiling.total) {
      result.rejected.push({ reason: "wouldExceedTotal", name, limit: limitLabel(ceiling.total) });
      continue;
    }

    const attachment: ReplyAttachment = {
      id: ids[idIndex++] ?? nextId(),
      path: candidate.path,
      name,
      byteCount: candidate.byteCount,
      kind: kindFor(extensionOf(candidate.path)),
    };
    staged.push(attachment);
    result.accepted.push(attachment);
    total += candidate.byteCount;
  }

  return result;
}
