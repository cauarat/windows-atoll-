// Alt held while the island is carried makes a second one, there and then.
//
// The island in the hand parts in two: one half goes back to where it was
// picked up, the other stays under the pointer, to be put down on a display
// that has none. Let Alt go and the half at home flies back into the hand.
// There is never more than one on a display, so a copy let go where there is
// one already goes home too — IslandMitosis.swift.
//
// This is what is true of one carry: whether it is split, where a copy may
// land, which motion is under way and which line belongs under the hand. Pure,
// with the clock handed in; island/twin.ts draws it, and Rust, which reads Alt
// with the pointer, keeps the copy on the display it came from.

import type { Mode } from "./displays";
import { occupied } from "./displays";
import { HOMEWARD_S, INTO_HAND_S, SNAP_AT_S, SPLIT_S } from "./mitosis";

/** The line under the hand. */
export type Hint = "hold" | "everywhere" | "here" | "elsewhere";

export interface Flight {
  kind: "split" | "intoHand" | "homeward";
  /** When it began, in the clock's milliseconds. */
  start: number;
  seconds: number;
}

/** What a frame has to answer for: a sound, a jolt, a word to Rust. */
export type TwinEvent = "split" | "joined" | "kick";

export class CarryTwin {
  /** The displays with no Notchy on them. */
  readonly targets: ReadonlySet<string>;
  readonly origin: string | null;
  isSplit = false;
  flight: Flight | null = null;
  private snapped = true;
  /** Less motion was asked for: nothing flies, it is simply there. */
  private readonly still: () => boolean;

  constructor(
    keys: readonly string[], origin: string | null, mode: Mode, selection: ReadonlySet<string>,
    still: () => boolean = () => false,
  ) {
    this.still = still;
    // With one display there is nowhere for a second one to be.
    const several = keys.length > 1 && origin != null && keys.includes(origin);
    this.origin = several ? origin : null;
    const taken = several ? occupied(keys, mode, selection, origin) : new Set(keys);
    this.targets = new Set(keys.filter((k) => !taken.has(k)));
  }

  /** Alt pressed or let go. */
  alt(down: boolean, now: number): TwinEvent | null {
    if (this.origin == null) return null;
    if (down && !this.isSplit && this.targets.size > 0) {
      this.isSplit = true;
      this.snapped = false;
      this.fly("split", SPLIT_S, now);
      return "split";
    }
    if (!down && this.isSplit) {
      this.isSplit = false;
      this.snapped = true;
      this.fly("intoHand", INTO_HAND_S, now);
      return "joined";
    }
    return null;
  }

  /** On its way home from a drop that could not land, or from Escape. */
  goHome(now: number) {
    this.isSplit = false;
    this.snapped = true;
    this.fly("homeward", HOMEWARD_S, now);
  }

  private fly(kind: Flight["kind"], seconds: number, now: number) {
    this.flight = this.still() ? null : { kind, start: now, seconds };
  }

  /** How far the motion under way has got, 0…1; null with none. */
  progress(now: number): number | null {
    const f = this.flight;
    return f ? Math.min(1, Math.max(0, (now - f.start) / 1000 / f.seconds)) : null;
  }

  /** Every frame: both halves feel the neck snap, and the hand the join. */
  tick(now: number): TwinEvent[] {
    const f = this.flight;
    if (!f) return [];
    const out: TwinEvent[] = [];
    if (f.kind === "split" && !this.snapped && now - f.start >= SNAP_AT_S * 1000) {
      this.snapped = true;
      out.push("kick");
    }
    if (now - f.start >= f.seconds * 1000) {
      this.flight = null;
      if (f.kind === "intoHand") out.push("kick");
    }
    return out;
  }

  /** Whether the island can be put down on `over`: whether its drop zones show. */
  lands(over: string): boolean {
    return !this.isSplit || this.targets.has(over);
  }

  /** The copy is over a display that cannot take it: it is drawn faded. */
  stray(over: string): boolean {
    return !this.lands(over) && this.flight == null;
  }

  /** `quiet`: the walkthrough is up, with words of its own. */
  hint(over: string, alt: boolean, quiet: boolean): Hint | null {
    // Out of the way of the halves, which part right where it is.
    if (this.origin == null || quiet || this.flight) return null;
    if (this.isSplit) return this.targets.has(over) ? "here" : "elsewhere";
    if (this.targets.size === 0) return alt ? "everywhere" : null;
    return "hold";
  }
}
