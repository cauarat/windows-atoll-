// Writing to somebody new, rather than answering — the page's half of
// `ComposeRules` in NotchBuddy/Sources/App/MessageCompose.swift, held to the
// Mac's own assertions by tests/compose-rules.ts.
//
// Until this, the app could only answer: every send needed the conversation
// id of a message that had arrived. A recipient is the other way in — a
// person picked from the recent ones or found by name — and carries whatever
// its service needs to reach them. Rust knows the services
// (src-tauri/src/compose.rs, mattermost.rs, ato.rs); what is here is what
// the card itself decides: a face without a picture, who answers to what was
// typed, the chats WhatsApp can open.
//
// Pure: no state, no bridge.

/** The three services, as bridge.ts names them; here so this file imports nothing. */
export type ComposeSource = "mattermost" | "ato" | "whatsapp";

/** Somebody a new message can be written to — `Recipient` in compose.rs. */
export interface ComposeRecipient {
  source: ComposeSource;
  /** The service's own id for the person: Mattermost's user id, Ato's contact, the chat's name on WhatsApp. */
  id: string;
  name: string;
  /** A second line: "@handle", a phone number. */
  detail: string;
  /** The conversation, when one already exists. Mattermost makes the direct channel on the first send. */
  conversationId: string | null;
  /** What their picture is fetched by, when the service has one. */
  avatarKey: string | null;
  /** False for somebody who can be found but not written to from here; `externalUrl` is then where it can be done. */
  canWrite: boolean;
  externalUrl: string | null;
}

/** How many recent people a mascot's fan shows. */
export const PEOPLE_ON_FAN = 5;
/** A search starts once there is this much to search for… */
export const SEARCH_MIN_CHARS = 2;
/** …and this long after the last keystroke, in seconds. */
export const SEARCH_DEBOUNCE = 0.25;
/** How long a list of recent people is good for before it is asked again, in seconds. */
export const RECENTS_MAX_AGE = 300;

/**
 * Whether writing to somebody picked happens on the direct card — the
 * incoming message's own shape, with the words being written in its middle —
 * rather than on the list's "To" row. Mattermost and Ato, by the owner's
 * choice (2026-11-30); WhatsApp keeps the list's card.
 */
export function writesOnCard(source: ComposeSource): boolean {
  switch (source) {
    case "mattermost":
    case "ato":
      return true;
    case "whatsapp":
      return false;
  }
}

/**
 * Whether what is being written holds the island open.
 *
 * A card opened to write to somebody is held by its words. With none on it the
 * pointer that came and went folds it, like any other card; with some it
 * stays, wherever the pointer is. Having the cursor is no reason: that card
 * has it from the moment it opens, so held by it the card never folded at all.
 * A reply card is held by its cursor, as it always was: nobody puts one there
 * for the user, so it means somebody clicked into it.
 */
export function holdsCard(composing: boolean, hasDraft: boolean, replyFocused: boolean): boolean {
  return composing ? hasDraft : replyFocused;
}

/** Lower case, without accents or width: what two spellings of a name share. */
export function fold(s: string): string {
  return s.normalize("NFKD").replace(/\p{M}+/gu, "").toLowerCase();
}

/**
 * Two letters for a face that has no picture: the first of the first word and
 * the first of the last, or the first two of a single word.
 */
export function initials(name: string): string {
  const words = name.split(/[^\p{L}\p{N}]+/u).filter((w) => w.length > 0);
  if (words.length === 0) return "?";
  const first = [...words[0]];
  if (words.length === 1) return first.slice(0, 2).join("").toUpperCase();
  return (first[0] + [...words[words.length - 1]][0]).toUpperCase();
}

/**
 * How well a person answers to what was typed: 0 for a name that starts with
 * it, 1 for a word in the name that does, 2 for the handle, 3 for anywhere
 * else, null for no match. Case and accents do not count.
 */
export function rank(name: string, detail: string, query: string): number | null {
  const q = fold(query.trim());
  if (!q) return null;
  const n = fold(name);
  if (n.startsWith(q)) return 0;
  if (n.split(/[ \-.]/).some((word) => word.startsWith(q))) return 1;
  const d = fold(detail);
  if (d.startsWith(q) || d.startsWith(`@${q}`)) return 2;
  if (n.includes(q) || d.includes(q)) return 3;
  return null;
}

/** `people`, narrowed to who answers to `query`, best first, the given order kept among equals. */
export function filtered<P extends { name: string; detail: string }>(people: readonly P[], query: string): P[] {
  const matches: { rank: number; at: number; person: P }[] = [];
  people.forEach((person, at) => {
    const r = rank(person.name, person.detail, query);
    if (r != null) matches.push({ rank: r, at, person });
  });
  matches.sort((a, b) => (a.rank !== b.rank ? a.rank - b.rank : a.at - b.at));
  return matches.map((m) => m.person);
}

export interface Arrival {
  chat: string;
  messageId: string;
  timestampMs: number;
}

/**
 * The chats that wrote during this run, newest first, each once, with the
 * message it last arrived by. WhatsApp Web lists nobody: the only chats the
 * app can open with certainty are the ones a notification came from.
 */
export function whatsappRecents(arrivals: readonly Arrival[], limit = PEOPLE_ON_FAN): Arrival[] {
  const seen = new Set<string>();
  const out: Arrival[] = [];
  const newest = [...arrivals].sort((a, b) => b.timestampMs - a.timestampMs);
  for (const a of newest) {
    if (!a.chat || seen.has(a.chat)) continue;
    seen.add(a.chat);
    out.push(a);
    if (out.length === limit) break;
  }
  return out;
}
