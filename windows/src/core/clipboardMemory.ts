// The Memory's rules the manager's page needs while you type and drag — the
// Mac's `ClipboardMemory` (NotchBuddy/Sources/App/ClipboardMemory.swift).
//
// What is kept is decided in Rust (clipboard.rs, `memory`), by the same
// rules; this is for showing the pill a nickname will make before it is
// saved, and where a dragged phrase would land. The three answer to
// tests/fixtures/clipboard-memory.json.

/** A nickname is a word or two, short enough for a pill on the ring. */
const NICKNAME_WORDS = 2;
const NICKNAME_MAX_LENGTH = 20;

/** Small words skipped by the initials, so "Segue o link" is "SL". */
const INITIALS_SKIP = new Set([
  "a", "o", "as", "os", "e", "de", "da", "do", "das", "dos", "em", "na", "no", "the", "of", "to", "and", "an",
]);

/** What belongs to the character before it: an accent of its own, a skin tone, what joins two emoji into one. */
const JOINS = /^[\u0300-\u036f\u200d\ufe00-\ufe0f\u{1f3fb}-\u{1f3ff}]$/u;

/** The characters as they are read, so a cut never splits one. */
function characters(text: string): string[] {
  const out: string[] = [];
  for (const c of text) {
    const last = out.length - 1;
    if (last >= 0 && (JOINS.test(c) || out[last].endsWith("\u200d"))) out[last] += c;
    else out.push(c);
  }
  return out;
}

/** What is kept of a typed nickname: its first two words, at most 20 characters. Null when empty. */
export function cleanedNickname(typed: string): string | null {
  const words = typed.split(/\s+/u).filter((w) => w !== "").slice(0, NICKNAME_WORDS);
  const short = characters(words.join(" ")).slice(0, NICKNAME_MAX_LENGTH).join("");
  // "Boa tarde," is "Boa tarde": a comma left from the phrase is noise.
  return short.replace(/^[ ,.;:\-–—]+|[ ,.;:\-–—]+$/gu, "") || null;
}

/** The initials of a phrase with no nickname: "Segue o link" is "SL", "Valeu" is "Va". */
export function initials(text: string): string {
  const words = text
    .split(/[^\p{Alphabetic}\p{N}\u0300-\u036f]+/u)
    .filter((w) => /^\p{Alphabetic}/u.test(w));
  const kept = words.filter((w) => !INITIALS_SKIP.has(w.toLowerCase()));
  const [first, second] = (kept.length > 0 ? kept : words).map(characters);
  if (!first) return "\u201c";
  return first[0].toUpperCase() + (second ? second[0].toUpperCase() : (first[1] ?? "").toLowerCase());
}

/** What the ring shows for a phrase: its nickname, or its initials. */
export function badge(text: string, nickname: string): string {
  return cleanedNickname(nickname) ?? initials(text);
}

/** Whether a search finds the phrase: anywhere in it, or in its nickname. */
export function phraseMatches(phrase: { text: string; nickname?: string | null }, query: string): boolean {
  const q = query.toLowerCase();
  return phrase.text.toLowerCase().includes(q) || (phrase.nickname ?? "").toLowerCase().includes(q);
}

/**
 * Where a row dragged `offset` from its place lands, in the list without it.
 * It takes the next row's place a little past half of it, and gives it back a
 * little past half the other way: held right between the two, a hand's tremble
 * does not send that row back and forth. `now` is where it would have landed a
 * moment ago.
 */
export function landing(from: number, offset: number, rowHeight: number, count: number, now: number): number {
  const place = from + offset / rowHeight;
  const to = Math.abs(place - now) <= 0.5 + LANDING_SLACK ? now : Math.round(place);
  return Math.min(Math.max(to, 0), count - 1);
}
/** Of a row's height. */
const LANDING_SLACK = 0.1;

/**
 * How far the row itself goes: with the pointer all along the list, and past
 * its ends less and less, never as far as END_GIVE.
 */
export function carried(from: number, offset: number, rowHeight: number, count: number): number {
  const inside = Math.min(Math.max(offset, -from * rowHeight), (count - 1 - from) * rowHeight);
  const past = offset - inside;
  return inside + (END_GIVE * past) / (Math.abs(past) + END_GIVE);
}
const END_GIVE = 12;

/** The list with the phrase at `from` moved to `to`, its place in the list without it. */
export function moved<T>(list: readonly T[], from: number, to: number): T[] {
  const out = [...list];
  out.splice(to, 0, ...out.splice(from, 1));
  return out;
}
