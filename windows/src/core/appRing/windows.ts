// An app's windows on the ring: the number on its icon and the sizes its
// fan is drawn at — the twin of the numbers in
// NotchBuddy/Sources/App/Radial/AppRingWindows.swift, held to them by
// tests/app-ring-parity.ts over tests/fixtures/app-ring/windows.tsv.
//
// Where each tile or row goes is the controller's to say (app_ring/windows.rs,
// in the fan's `layout`); this side only draws at those places.

export const RING_WINDOWS = {
  /** More than this many, and the fan becomes a list beside the ring. */
  arcMax: 6,
  /** A picture on the arc, or the card that stands in for one. */
  tileWidth: 116,
  tileHeight: 76,
  tileGap: 12,
  tileCorner: 9,
  /** The list beside the ring. */
  columnWidth: 264,
  columnGap: 16,
  columnPad: 6,
  rowHeight: 40,
  rowGap: 2,
  rowPreviewWidth: 48,
  rowPreviewHeight: 30,
  columnRowsMax: 10,
  /** Resting on the first or last row of a longer list scrolls it a row this often. */
  columnScrollInterval: 0.15,
  /** The number on the icon: a capsule at its bottom right. */
  badgeHeight: 16,
  badgeOffset: 18,
  badgeMax: 99,
  /** A minimised window is drawn at this opacity. */
  minimizedOpacity: 0.45,
} as const;

/** The number on an app's icon: null without a window, "99+" past 99. */
export function windowBadge(count: number): string | null {
  if (count <= 0) return null;
  return count > RING_WINDOWS.badgeMax ? `${RING_WINDOWS.badgeMax}+` : String(count);
}

/** A row's top, relative to the list's frame, as the controller hit-tests it. */
export function windowRowTop(visibleIndex: number): number {
  return RING_WINDOWS.columnPad + visibleIndex * (RING_WINDOWS.rowHeight + RING_WINDOWS.rowGap);
}
