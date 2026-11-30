// An app's windows on the ring: the numbers on its icon and the sizes its
// column of cards is drawn at — the twin of the numbers in
// NotchBuddy/Sources/App/Radial/AppRingWindows.swift, held to them by
// tests/app-ring-parity.ts over tests/fixtures/app-ring/windows.tsv.
//
// Where the column goes is the controller's to say (app_ring/windows.rs, in
// the fan's `layout`); this side only draws it there.

export const RING_WINDOWS = {
  /** One window: a card in a column beside the ring, Beckon's way. */
  cardWidth: 128,
  cardHeight: 80,
  cardGap: 8,
  cardCorner: 10,
  /** From the ring's outer edge to the column. */
  columnGap: 18,
  /** The most cards shown at once; the rest scroll. */
  columnCardsMax: 8,
  /** Resting on the first or last card of a longer column scrolls it a card this often. */
  columnScrollInterval: 0.15,
  /** The number of windows: a dark capsule at the icon's bottom right. */
  badgeHeight: 16,
  badgeOffset: 18,
  badgeMax: 99,
  /** The app's notifications: a red capsule at the icon's top right. */
  notificationHeight: 18,
  notificationOffset: 18,
  notificationColor: "#FF3B30",
  /** A minimised window is drawn at this opacity. */
  minimizedOpacity: 0.45,
} as const;

/** The number of windows on an app's icon: null without a window, "99+" past 99. */
export function windowBadge(count: number): string | null {
  if (count <= 0) return null;
  return count > RING_WINDOWS.badgeMax ? `${RING_WINDOWS.badgeMax}+` : String(count);
}

/** An app's own badge as the ring shows it: a count (99+ past 99), a short mark, or a dot for a word. */
export function notificationBadge(label: string | null): string | null {
  const text = label?.trim() ?? "";
  if (!text) return null;
  const digits = text.replace(/[,. ]/g, "");
  if (/^\d+$/.test(digits)) {
    const n = Number(digits);
    if (n <= 0) return null;
    return n > RING_WINDOWS.badgeMax ? `${RING_WINDOWS.badgeMax}+` : String(n);
  }
  return [...text].length > 3 ? "•" : text;
}

/** A card's top, relative to the column's frame, as the controller hit-tests it. */
export function windowRowTop(visibleIndex: number): number {
  return visibleIndex * (RING_WINDOWS.cardHeight + RING_WINDOWS.cardGap);
}
