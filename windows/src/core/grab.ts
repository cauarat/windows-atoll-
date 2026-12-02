// Picking the island up: where a press can start it, and when a press has
// become a drag — IslandGrab.swift, value for value, held to the same cases by
// tests/island-grab.ts.
//
// The island opens the moment the pointer reaches it, so it is almost never
// resting under a hand that could press on it. A hold on the resting island was
// the old way in, and nobody could reach it. The open card is what is under the
// hand, so that is what can be picked up — by the middle of its header, which
// every card leaves empty for the notch.
//
// Pure, and importing nothing, so it is asserted headlessly; island.ts wires it
// to its own events, the way the Mac's window controller wires the Swift one.

/**
 * How far a press travels before it is a drag rather than a click. Small: a
 * press here never meant anything else, so there is nothing to protect.
 */
export const THRESHOLD = 4;

/**
 * The band at the top of every open card: 8 px of padding, then the 34 px
 * header with its tabs on the left and its icons on the right.
 */
export const HEADER_HEIGHT = 42;

/** The header's own buttons reach this far in from each end; the zone stops short of them on a narrow card. */
export const HEADER_BUTTONS = 120;

/**
 * How far past a docked tab's lower end its handle can be caught —
 * `HANDLE_REACH` in core/tab.ts, the band the window keeps for the arc.
 */
export const HANDLE_REACH = 24;

export interface Point {
  x: number;
  y: number;
}

/** Island-local and y-down: the origin is the island's top-left corner. */
export interface Rect {
  x: number;
  y: number;
  w: number;
  h: number;
}

// ── Where a press can pick it up ──────────────────────────────────────────────

/**
 * The middle of the open card's header: as wide as the notch, which is the
 * empty space between the tabs and the icons.
 */
export function headerZone(islandWidth: number, notchWidth: number): Rect {
  const zw = Math.min(notchWidth, Math.max(0, islandWidth - 2 * HEADER_BUTTONS));
  return { x: (islandWidth - zw) / 2, y: 0, w: zw, h: HEADER_HEIGHT };
}

/**
 * The handle under a docked tab: the band just past the tab's bottom tip, as
 * wide as the tab — the arc never leaves its width.
 */
export function handleZone(tab: { w: number; h: number }): Rect {
  return { x: 0, y: tab.h, w: tab.w, h: HANDLE_REACH };
}

// ── When a press becomes a drag ───────────────────────────────────────────────

/**
 * What a step of the gesture amounts to: nothing; a press that went nowhere,
 * which is what the press always did; the press just travelling past the
 * threshold; or letting go while carrying.
 */
export type Outcome = "none" | "click" | "lift" | "drop";

export type Phase =
  | { kind: "idle" }
  | { kind: "pressed"; at: Point }
  | { kind: "carrying" };

export class Gesture {
  private current: Phase = { kind: "idle" };

  get phase(): Phase {
    return this.current;
  }

  get isCarrying(): boolean {
    return this.current.kind === "carrying";
  }

  get isActive(): boolean {
    return this.current.kind !== "idle";
  }

  press(at: Point): void {
    this.current = { kind: "pressed", at };
  }

  /** "lift" the moment a press travels past the threshold, once. */
  move(to: Point): Outcome {
    if (this.current.kind !== "pressed") return "none";
    const start = this.current.at;
    if (!(Math.hypot(to.x - start.x, to.y - start.y) > THRESHOLD)) return "none";
    this.current = { kind: "carrying" };
    return "lift";
  }

  release(): Outcome {
    const was = this.current.kind;
    this.current = { kind: "idle" };
    switch (was) {
      case "idle":
        return "none";
      case "pressed":
        return "click";
      case "carrying":
        return "drop";
    }
  }

  /** Something else took the press — a sheet, the island going away. */
  cancel(): void {
    this.current = { kind: "idle" };
  }
}

// ── After the drop ────────────────────────────────────────────────────────────

/**
 * A dropped island lands under the hand that put it there. Opening it there
 * would undo the drop the moment it happened, so it stays shut until the
 * pointer has left it once.
 *
 * The opposite case lives here too. A card opened by a click can come up away
 * from the pointer: a docked tab's card is centred on the tab, and a tall
 * tab's top and bottom slots are outside it. The first frame then read as the
 * pointer leaving, and the card folded in the same breath as it opened. So a
 * card opened by a click stays until the pointer has been on it once; from
 * then on, leaving is leaving.
 */
export class HoverGate {
  private isQuiet = false;
  private isAwaitingPointer = false;
  /**
   * The wait has not seen the pointer off the card yet. Only a card to write
   * on starts this way — see `afterClickOpen`.
   */
  private awaitingArrival = false;

  get quiet(): boolean {
    return this.isQuiet;
  }

  get awaitingPointer(): boolean {
    return this.isAwaitingPointer;
  }

  afterDrop(): void {
    this.isQuiet = true;
  }

  /**
   * A click opened the card. A click is the hand asking for it, so whatever
   * quiet a drop left is over as well.
   *
   * `untilVisited` is for a card somebody asked for to write on, which stays
   * until the pointer has come to it and gone. Opened under the pointer that
   * picked the person, it has not been come to: the first time the pointer
   * moves off is it getting out of the way, not it leaving. Any other card the
   * pointer is already on is one it is on, and folds when it leaves.
   */
  afterClickOpen(untilVisited = false): void {
    this.isQuiet = false;
    this.isAwaitingPointer = true;
    this.awaitingArrival = untilVisited;
  }

  /**
   * The card went — its X, Escape, a notification's hold, a carry — before the
   * pointer ever reached it: nothing is waiting any more.
   */
  folded(): void {
    this.isAwaitingPointer = false;
    this.awaitingArrival = false;
  }

  /**
   * Whether the pointer counts as over the island: where it is, unless the
   * island was just put down under it, or just opened by a click and not
   * reached yet. Asked every frame, inside or not, because a frame outside is
   * what ends the quiet and a frame inside is what ends the wait —
   * `hovering(inside:)` on the Mac, which once answered "may it open?" with a
   * yes wherever the pointer was.
   *
   * `reshaped` is the grace an island gives a pointer it changed shape under:
   * it keeps a card the pointer was on, and does not stand for the pointer
   * arriving at one it is still waiting for. The Mac used to fold it into
   * `inside`, and the wait then ended on the first frame of every card asked
   * for from the ring.
   */
  hovering(inside: boolean, reshaped = false): boolean {
    if (this.isAwaitingPointer) {
      if (this.awaitingArrival) {
        if (!inside) this.awaitingArrival = false;
      } else if (inside) {
        this.isAwaitingPointer = false;
      }
      return true;
    }
    const over = inside || reshaped;
    if (!this.isQuiet) return over;
    if (!over) this.isQuiet = false;
    return false;
  }
}
