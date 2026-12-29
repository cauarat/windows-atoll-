// What each version brought that is worth showing, and when Notchy says so
// himself. Twin of WhatsNewRules.swift, on the same cases
// (tests/fixtures/whats-new.json); whats_new.rs answers the tray from the same
// table.
//
// The versions are in shared/whats-new.json, which the Mac, Windows and Linux
// all read. It ships inside the app, so it works with no network, and only the
// entry of the version that is running is ever looked at: nothing from a newer
// one can be shown.
//
// Imports nothing, so the parity suite can load it on its own.

/** The stories this app knows how to tell: the scenes of core/fullTour.ts, and
 *  `drag`, which is taking Notchy to the sides, the top and the other display. */
export const STORIES = [
  "jarvis-notice", "jarvis-day", "client-stage", "ring-phrases", "jarvis-panel", "voice-text", "files",
  "loose-mascots", "emoji", "write", "buttons", "drag",
] as const;
export type Story = (typeof STORIES)[number];
export type NewsTable = Readonly<Record<string, readonly string[]>>;

/** What `version` has to show. Empty hides every way in. A story this app has
 *  never heard of is left out rather than offered and not opened. */
export function storiesOf(version: string, table: NewsTable): Story[] {
  const named = Object.hasOwn(table, version) ? table[version] : [];
  return named.filter((s): s is Story => (STORIES as readonly string[]).includes(s));
}

/** An answer, as it is kept: the version, and what it had to show by then. */
export const settledAs = (version: string, stories: readonly string[]): string => `${version} ${stories.join(",")}`;

/** What was already answered, for `version` or for one before it: a story told
 *  once is not news again. Before the list was kept with the version, the
 *  version alone was, and `drag` was all there was to answer. */
export function answered(version: string, settled: string | null): string[] {
  const [at, told] = (settled ?? "").split(" ");
  if (told !== undefined) return told.split(",");
  return at === version ? ["drag"] : [];
}

/** Whether Notchy brings the card himself on this launch: once, when `version`
 *  has something to show that was never answered, and again if it has come to
 *  show more. `settled` is the last answer, or what a first launch met, when all of it is
 *  new anyway. */
export function offers(version: string, settled: string | null, table: NewsTable): boolean {
  const known = answered(version, settled);
  return storiesOf(version, table).some((s) => !known.includes(s));
}
