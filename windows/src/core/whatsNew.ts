// Whether this version brought something to show, and whether it has been
// offered. Twin of `WhatsNew` in WhatsNewCardView.swift.
//
// Offered once, by Notchy himself, on the first launch of a version that has
// it. Somebody meeting Notchy for the first time is not told what changed: to
// them all of it is new. Whatever the answer, Settings and the icon by the
// clock can show it again for as long as this version is the one installed.
//
// The stories come from Rust with everything else boot says (whats_new.rs);
// what was answered is kept in localStorage, on this computer.

import { offers, settledAs, storiesOf, type Story } from "./whatsNewRules";

const KEY = "whatsNewSettled";

class WhatsNewStore {
  private version = "";
  /** What this version has to show, in the order it is shown. */
  stories: Story[] = [];

  /** The card is waiting for an answer: opening the island finds it. */
  awaiting = false;
  /** It has been answered — the turn of the year waits for that (island/newYear.ts). */
  onAnswer: (() => void) | null = null;

  load(version: string, stories: readonly string[]): void {
    this.version = version;
    this.stories = storiesOf(version, { [version]: stories });
  }

  /** There is something to show: the ways in are there. */
  get has(): boolean {
    return this.stories.length > 0;
  }

  /** On launch. True when the card should be put up. */
  offer(): boolean {
    let settled: string | null = null;
    try { settled = localStorage.getItem(KEY); } catch { /* private mode */ }
    if (!offers(this.version, settled, { [this.version]: this.stories })) return false;
    this.awaiting = true;
    return true;
  }

  /** Answered, either way, or never needed. It takes nothing away from
   *  Settings or the icon by the clock. */
  settle(): void {
    this.awaiting = false;
    try { localStorage.setItem(KEY, settledAs(this.version, this.stories)); } catch { /* private mode */ }
    this.onAnswer?.();
  }
}

export const WhatsNew = new WhatsNewStore();
