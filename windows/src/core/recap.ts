// What the recap says at the turn of the year: how many messages were answered
// from Notchy on this machine, and for how long it was open — the rules only.
// The counting itself is core/recapStore.ts.

export interface Counted {
  replies: number;
  /** Seconds the app was running on a machine that was awake. */
  open: number;
}

/** How often the time open is written down. */
export const STEP_S = 600;

/** What of the time since the last look counts. A machine that slept, or whose
 *  clock was changed, comes back to a jump: that was not Notchy open. */
export const awake = (elapsed: number): number =>
  elapsed > 0 && elapsed <= STEP_S * 1.5 ? elapsed : 0;

export interface Tile {
  what: "replies" | "open";
  /** Messages, or whole hours. */
  value: number;
}

/** The numbers worth telling: a zero is not one. None, and there is no recap. */
export function recapTiles({ replies, open }: Counted): Tile[] {
  const tiles: Tile[] = [
    { what: "replies", value: Math.floor(replies) }, { what: "open", value: Math.floor(open / 3600) },
  ];
  return tiles.filter((t) => t.value >= 1);
}

/** A stored number, whatever is in its place. */
export function counted(raw: string | null): number {
  const n = Number(raw);
  return raw != null && Number.isFinite(n) && n > 0 ? n : 0;
}
