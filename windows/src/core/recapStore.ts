// The two counts of the recap, on this machine and nowhere else.
//
// In localStorage and not in settings.json: both outlive an update and a
// restart, but that file is written whole by the Settings window, from the copy
// it opened with, and would put an older count back over a newer one.
//
// Only the island counts (main.ts). The other windows are other pages, and two
// clocks would tell the hours twice.

import { STEP_S, awake, counted, recapTiles, type Tile } from "./recap";

const REPLIES = "recapReplies", OPEN = "recapOpen", SINCE = "recapSince";
const clock = (): number => Date.now() / 1000;

class RecapStore {
  /** The time open is written down up to here. */
  private last: number | null = null;

  start() {
    if (this.last != null) return;
    this.last = clock();
    if (read(SINCE) == null) write(SINCE, String(Math.floor(this.last)));
    window.setInterval(() => this.save(), STEP_S * 1000);
    // The way out. A page that is only hidden is counted up to here as well.
    window.addEventListener("pagehide", () => this.save());
    document.addEventListener("visibilitychange", () => this.save());
  }

  /** A reply to a message went out from Notchy, and its server said so. */
  answered() {
    write(REPLIES, String(counted(read(REPLIES)) + 1));
  }

  /** What there is to tell now. */
  tiles(): Tile[] {
    this.save();
    return recapTiles(made() ?? { replies: counted(read(REPLIES)), open: counted(read(OPEN)) });
  }

  /** The first day it counted. */
  get since(): Date {
    return new Date((counted(read(SINCE)) || clock()) * 1000);
  }

  private save() {
    if (this.last == null) return;
    const now = clock(), more = awake(now - this.last);
    this.last = now;
    if (more) write(OPEN, String(Math.round(counted(read(OPEN)) + more)));
  }
}

/** `?recap=<messages>,<hours>` in a plain browser: other numbers for a look at
 *  the card, never stored. Never in a build that ships. */
function made() {
  if (!import.meta.env.DEV) return null;
  const asked = new URLSearchParams(location.search).get("recap")?.split(",").map(Number);
  return asked ? { replies: asked[0] || 0, open: (asked[1] || 0) * 3600 } : null;
}

function read(key: string): string | null {
  try {
    return localStorage.getItem(key);
  } catch {
    return null;
  }
}

function write(key: string, value: string) {
  try {
    localStorage.setItem(key, value);
  } catch {
    // Not counted: a recap is not worth more than that.
  }
}

export const Recap = new RecapStore();
