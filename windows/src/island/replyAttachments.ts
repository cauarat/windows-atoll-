/**
 * Staging files on a reply: taking them in, saying why one was refused, and
 * letting them go again.
 *
 * The rules live in `core/attachments.ts`, which is pure and checked against
 * the Swift. This is the half that talks to Rust — it asks for sizes, writes
 * pasted bytes somewhere real, and opens the picker.
 *
 * The twin of `ReplyAttachmentStore.swift`.
 */

import { Bridge } from "../core/bridge";
import { State } from "../core/state";
import { Sound } from "../core/sound";
import {
  acceptAttachments, AttachmentLimits, baseName, ceilingFor, SUPPORTS_ATTACHMENTS,
  type AttachmentCandidate, type AttachmentRejection, type ReplyAttachment,
} from "../core/attachments";
import { t } from "../core/i18n";
import { Composer } from "./composer";

/** The largest file the Mattermost server takes, once it has said so. */
let serverMaximum: number | null = null;

/** The service whoever the card on show writes to is on. */
function targetSource(): string | null {
  if (State.view === "compose" || State.view === "direct") return Composer.source;
  const message = State.view === "message"
    ? State.activeMessage
    : State.view === "overview"
      ? State.homeMessage
      : null;
  return message?.source ?? null;
}

/**
 * Asks what the server takes before a file is measured against it. Rust read it
 * as it signed in, so this is a word across the bridge and not a request; no
 * answer leaves what was known.
 */
async function askCeiling(source: string | null): Promise<void> {
  if (source !== "mattermost") return;
  serverMaximum = await Bridge.mattermostMaxFileSize().catch(() => null) ?? serverMaximum;
}

/** A refusal, in the language the user picked. `AttachmentRejection.localized` on the Mac. */
function localizedRejection(rejection: AttachmentRejection): string {
  switch (rejection.reason) {
    case "tooMany":
      return t("That is more than %lld files.", AttachmentLimits.maxCount);
    case "tooLarge":
      return t("%@ is over %@.", rejection.name, rejection.limit);
    case "wouldExceedTotal":
      return t("%@ would take the reply over %@.", rejection.name, rejection.limit);
    case "duplicate":
      return t("%@ is already attached.", rejection.name);
    case "notAFile":
      return t("%@ is a folder.", rejection.name);
  }
}

/** Stages whatever the rules allow, and says so when some are turned away. */
export function attach(candidates: AttachmentCandidate[], source = targetSource()): void {
  if (candidates.length === 0) return;

  const result = acceptAttachments(
    candidates, State.replyAttachments, ceilingFor(source, serverMaximum));

  if (result.accepted.length > 0) {
    State.replyAttachments = [...State.replyAttachments, ...result.accepted];
    Sound.play("attach");
  }
  // One line, however many were refused: the card has room for a sentence,
  // not a list.
  State.replyNotice = result.rejected.length > 0
    ? localizedRejection(result.rejected[0]!)
    : null;
  State.notify();
}

/**
 * Stages files the OS handed over as paths.
 *
 * Each one goes through `ingestFile` first, which copies it into the inbox and
 * reports its real size — the drop event carries a path and nothing else.
 */
export async function attachPaths(paths: string[]): Promise<void> {
  // Whose card it was let go on, asked before the copying gives it time to go.
  const source = targetSource();
  await askCeiling(source);
  const candidates: AttachmentCandidate[] = [];
  for (const path of paths) {
    try {
      const file = await Bridge.ingestFile(path);
      candidates.push({ path: file.path, byteCount: file.size });
    } catch (err) {
      // A folder is the common case here, and Rust says so in words.
      State.replyNotice = String(err).replace(/^Error:\s*/, "");
      State.notify();
    }
  }
  attach(candidates, source);
}

/**
 * Stages files from a paste.
 *
 * The webview's own `DataTransfer` is the only route: Tauri's drag-drop
 * interception does not cover paste, and the Rust clipboard watcher reads
 * text and 40 px thumbnails only.
 */
export async function attachClipboardFiles(files: FileList | File[]): Promise<void> {
  const source = targetSource();
  // Taken before anything is waited for: the event empties its list after it.
  const pasted = Array.from(files);
  await askCeiling(source);
  const candidates: AttachmentCandidate[] = [];
  for (const file of pasted) {
    try {
      const bytes = [...new Uint8Array(await file.arrayBuffer())];
      // A pasted screenshot arrives unnamed; give it something readable.
      const name = file.name && file.name !== "image.png"
        ? baseName(file.name)
        : `Pasted image ${stamp()}.png`;
      const written = await Bridge.ingestBytes(name, bytes);
      candidates.push({ path: written.path, byteCount: written.size });
    } catch (err) {
      State.replyNotice = String(err).replace(/^Error:\s*/, "");
      State.notify();
    }
  }
  attach(candidates, source);
}

/**
 * Opens the native picker.
 *
 * `pickingFile` holds the card open across it, for the same reason the Mac
 * does: the dialog takes focus, the input blurs, and without the flag the
 * auto-close timer would fold the card away behind the dialog and take the
 * draft with it.
 */
export async function pickFiles(): Promise<void> {
  State.pickingFile = true;
  State.notify();
  try {
    const { open } = await import("@tauri-apps/plugin-dialog");
    const chosen = await open({ multiple: true, title: t("Attach to your reply") });
    if (!chosen) return;
    await attachPaths(Array.isArray(chosen) ? chosen : [chosen]);
  } catch (err) {
    State.replyNotice = String(err).replace(/^Error:\s*/, "");
    State.notify();
  } finally {
    State.pickingFile = false;
    State.notify();
  }
}

export function remove(id: string): void {
  State.replyAttachments = State.replyAttachments.filter((a) => a.id !== id);
  if (State.replyAttachments.length === 0) State.replyNotice = null;
  State.notify();
}

/**
 * The island folded: a refusal with nothing staged beside it was about a drop
 * that is over, and must not be waiting on the card the next time.
 */
export function forgetLoneNotice(): void {
  if (State.replyAttachments.length === 0) State.replyNotice = null;
}

/** Clears everything staged — on send, and on dismissing the card. */
export function clear(): void {
  if (State.replyAttachments.length === 0 && State.replyNotice === null
      && !State.replyDragOver) {
    return;
  }
  State.replyAttachments = [];
  State.replyNotice = null;
  State.replyDragOver = false;
  State.notify();
}

/** Whether a drop landing now should go to the reply rather than the bin. */
export function replyIsCatching(): boolean {
  // A folded island keeps the view it had, and a file staged on a card nobody
  // can see is a file nobody knows is there.
  if (State.mode !== "expanded") return false;
  // The "New message" card once somebody is picked, and the direct card: the
  // file goes to them.
  if (State.view === "compose" || State.view === "direct") {
    return Composer.recipient != null && SUPPORTS_ATTACHMENTS[Composer.source] === true;
  }
  const message = State.view === "message"
    ? State.activeMessage
    : State.view === "overview"
      ? State.homeMessage
      : null;
  if (!message?.conversationId) return false;
  // Both can now, by different routes — asked of the one table rather than
  // spelled out here, so this answer and the Swift one cannot drift.
  return SUPPORTS_ATTACHMENTS[message.source] === true;
}

export function paths(attachments: ReplyAttachment[]): string[] {
  return attachments.map((a) => a.path);
}

/** Seconds included: two pastes in the same minute are two files. */
export function stamp(): string {
  const d = new Date();
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`
    + ` at ${pad(d.getHours())}.${pad(d.getMinutes())}.${pad(d.getSeconds())}`;
}
