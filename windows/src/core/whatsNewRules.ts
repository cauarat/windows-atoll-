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

/** The stories this app knows how to tell. `drag` is taking Notchy to the
 *  sides, the top and the other display. */
export const STORIES = ["drag"] as const;
export type Story = (typeof STORIES)[number];
export type NewsTable = Readonly<Record<string, readonly string[]>>;

/** What `version` has to show. Empty hides every way in. A story this app has
 *  never heard of is left out rather than offered and not opened. */
export function storiesOf(version: string, table: NewsTable): Story[] {
  const named = Object.hasOwn(table, version) ? table[version] : [];
  return named.filter((s): s is Story => (STORIES as readonly string[]).includes(s));
}

/** Whether Notchy brings the card himself on this launch: once for each version
 *  with something to show. `settled` is the last version answered, or met on a
 *  first launch, when all of it is new anyway. */
export function offers(version: string, settled: string | null, table: NewsTable): boolean {
  return settled !== version && storiesOf(version, table).length > 0;
}
