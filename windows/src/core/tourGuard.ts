// While the walkthrough shows a made-up message, or a made-up Jarvis, nothing
// leaves this computer and nothing real reaches the screen.
//
// core/bridge.ts is the one door between the page and everything else, so this
// stands in it: a command is answered here, by the made-up day, unless it only
// moves the island's own window about; and what arrives meanwhile waits, in
// order, and is told once the made-up things are gone. No imports, so the
// tests can run it alone.

/** What answers a command while the guard is up. Undefined counts as null. */
export type MadeUp = (cmd: string, args: Record<string, unknown>) => unknown;

/** The island's own window, its caption, the log, that it is listening: nothing of anybody's. */
const PASSES: ReadonlySet<string> = new Set([
  "abandon_island_drag", "aside_boot", "aside_drawn", "aside_hide", "aside_press", "aside_show",
  "cancel_island_drag", "claim_display", "displays", "end_island_drag", "log_line", "messages_heard",
  "move_island_to", "reposition", "resting_state", "set_collapsed", "set_island_rect", "settle_island_drag",
  "stage_island", "stage_island_on",
]);

/** The window and the displays: the walkthrough itself listens to these. */
const HEARD: ReadonlySet<string> = new Set([
  "aside-press", "aside-state", "carry-abandoned", "carry-split", "carry-surface", "cursor",
  "displays-changed", "island-dropped", "replica-layout", "replica-state", "screen-changed",
]);

/** Asking the island to do something at once. Later it would come out of nowhere. */
const DROPPED: ReadonlySet<string> = new Set([
  "close-shortcut", "island-menu", "page-escape", "ring-do", "ring-sound", "ring-warm", "smoke-open-view", "summon",
  "tray",
]);

/** Each one says all there is to say: only the last of them matters. */
const LATEST: ReadonlySet<string> = new Set(["media", "page-state", "settings-changed", "update-state"]);

export class TourGuard {
  private madeUp: MadeUp | null = null;
  private waiting: { run: () => void; as?: string }[] = [];
  private open: (() => void) | null = null;
  private lifted: Promise<void> = Promise.resolve();

  get up(): boolean { return this.madeUp !== null; }

  raise(madeUp: MadeUp) {
    if (!this.up) this.lifted = new Promise((done) => { this.open = done; });
    this.madeUp = madeUp;
  }

  /** What waited happens now, in the order it came. */
  lower() {
    if (!this.up) return;
    this.madeUp = null;
    this.open?.();
    this.open = null;
    for (const { run } of this.waiting.splice(0)) {
      try { run(); } catch (err) { console.error("[tour] what waited failed", err); }
    }
  }

  /** The made-up answer to a command, or null when it is to go out as it is. */
  answer<T>(cmd: string, args: Record<string, unknown> = {}): Promise<T> | null {
    const { madeUp } = this;
    if (!madeUp || PASSES.has(cmd)) return null;
    // One still on its way when the made-up day ends belongs to that day: it
    // never lands, or it would land on the real one.
    return new Promise<T>((resolve, reject) => {
      const mine = <A>(then: (value: A) => void) => (value: A) => { if (this.madeUp === madeUp) then(value); };
      Promise.resolve().then(() => madeUp(cmd, args))
        .then(mine((value) => resolve((value ?? null) as T)), mine(reject));
    });
  }

  /** The answer to something asked before: kept until the made-up day is over. */
  async kept<T>(cmd: string, work: Promise<T>): Promise<T> {
    try {
      return await work;
    } finally {
      if (this.up && !PASSES.has(cmd)) await this.lifted;
    }
  }

  /** Something arrived. `decline` hands a question back to where it was asked. */
  hears<T>(name: string, payload: T, tell: (payload: T) => void, decline: (id: string) => void = () => {}) {
    if (!this.up || HEARD.has(name)) return tell(payload);
    if (DROPPED.has(name)) return;
    // Somebody waits on the answer to this one, and it is worth nothing later.
    const asked = name === "hook" ? (payload as { request_id?: unknown } | null)?.request_id : undefined;
    if (typeof asked === "string" && asked !== "") return decline(asked);
    if (LATEST.has(name)) this.waiting = this.waiting.filter((w) => w.as !== name);
    this.waiting.push({ run: () => tell(payload), as: name });
  }

  /** A clock went off: now, or as soon as the made-up day is over. */
  later(run: () => void) {
    if (this.up) this.waiting.push({ run });
    else run();
  }
}

export const Guard = new TourGuard();
