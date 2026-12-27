// The time a scene is told in. It only moves when the walkthrough's own frame
// moves it, so a pause holds every wait there is, the made-up answers' too,
// and a step that is left stops wherever it was. Pure, for the tests.

/** The step was left: whoever is waiting stops there. */
export class Stopped extends Error {
  constructor() { super("the step was left"); }
}

/** A part of the step never came up: it can't end as if it had. */
export class Missing extends Error {
  constructor(readonly what: string) { super(`never came up: ${what}`); }
}

interface Wait {
  /** Looked at on every frame. True: it is over. */
  over: () => boolean;
  done: () => void;
  fail: (err: Error) => void;
}

export class Clock {
  /** How long the step has been told for, ms, pauses left out. */
  ms = 0;
  private waits: Wait[] = [];
  private watching: { sees: () => unknown; seen: boolean }[] = [];
  private stopped = false;

  /** One frame. */
  advance(ms: number) {
    if (this.stopped) return;
    this.ms += ms;
    for (const w of this.watching) w.seen ||= !!w.sees();
    for (const w of [...this.waits]) {
      if (this.stopped) return;
      let over = false;
      try {
        over = w.over();
      } catch (err) {
        this.drop(w);
        w.fail(err as Error);
        continue;
      }
      if (over) {
        this.drop(w);
        w.done();
      }
    }
  }

  /** What goes by quickly, a light or a notice, is seen even while it holds. */
  look() {
    for (const w of this.watching) w.seen ||= !!w.sees();
  }

  /** Everyone waiting stops, and so does whoever asks from now on. */
  stop() {
    this.stopped = true;
    this.watching = [];
    for (const w of this.waits.splice(0)) w.fail(new Stopped());
  }

  private drop(w: Wait) {
    const i = this.waits.indexOf(w);
    if (i >= 0) this.waits.splice(i, 1);
  }

  private wait(over: () => boolean): Promise<void> {
    if (this.stopped) return Promise.reject(new Stopped());
    return new Promise((done, fail) => this.waits.push({ over, done, fail }));
  }

  sleep(ms: number): Promise<void> {
    const end = this.ms + ms;
    return this.wait(() => this.ms >= end);
  }

  /** `ms` long, with how far along it is on each frame, 0…1. The last is 1. */
  during(ms: number, each: (k: number) => void): Promise<void> {
    const from = this.ms;
    return this.wait(() => {
      const k = ms > 0 ? Math.min(1, (this.ms - from) / ms) : 1;
      each(k);
      return k >= 1;
    });
  }

  /** Until it is so. Missing, by that name, once `limit` ms have gone by. */
  until(so: () => unknown, what: string, limit = 4000): Promise<void> {
    const end = this.ms + limit;
    return this.wait(() => {
      if (so()) return true;
      if (this.ms >= end) throw new Missing(what);
      return false;
    });
  }

  /** Keeps an eye on something from now on: what it answers waits for it to have been seen. */
  watch(sees: () => unknown): (what: string, limit?: number) => Promise<void> {
    const w = { sees, seen: false };
    this.watching.push(w);
    return (what, limit) => this.until(() => (w.seen ||= !!sees()), what, limit);
  }
}
