// "Take me anywhere", shown on the user's own displays with the real island —
// DragTour.swift.
//
// A made-up pointer picks the island up and carries it through what
// core/dragTour.ts says, by the same calls a hand makes: the zones, the tab a
// side turns the island into and the landings are the ones the user gets, not a
// film of them. While a step is being shown the island is the walkthrough's,
// and neither a click nor a pointer passing over it cuts it short; once all of
// it has been shown the island is there to be tried, and the words wait for
// "Next". The last step is the user's own.
//
// Nothing it does is stored: the island moves on a surface Rust makes of its
// window, and goes back to where it was at the end. What is stored is a place
// the user put it themselves, and only the last word on that counts.

import { METRICS, RULES_PC, dropPosition, isDock, isFree, parseDock, type Point, type Rect } from "../core/anchor";
import type { AttachedDisplay } from "../core/bridge";
import { Bridge } from "../core/bridge";
import {
  CAPTION, TOP, WAITS_FOR_NEXT, beatsOf, doneWords, lengthOf, makeStage, pathAt, pointOf, secondsOf, startOf, stepsFor, wordsOf,
  type Beat, type DeskDisplay, type Stage, type Step,
} from "../core/dragTour";
import { t } from "../core/i18n";
import { Sound } from "../core/sound";
import { State } from "../core/state";
import type { CaptionButton, CaptionState } from "../aside/caption";
import type { TourLight, TourStage } from "./tourStage";

/** What the walkthrough asks of the island. Points are in physical pixels, the
 *  one space every display shares. */
export interface TourIsland {
  tour: DragTour | null;
  readonly tourMayStart: boolean;
  /** Whether the island can be taken from one display to the next in one go. */
  readonly tourCrosses: boolean;
  readonly tourStage: TourStage;
  readonly tourLight: TourLight;
  tourDisplays(): Promise<AttachedDisplay[] | null>;
  /** The island's window becomes the surface it is moved on: the display that covers, or null. */
  takeStage(): Promise<string | null>;
  /** …and is the island's own again, where it rests now. */
  leaveStage(): void;
  /** Every frame it is on the stage: nothing folds it away or opens it. */
  tourKeep(look: Point | null): void;
  tourPlace(key: string, position: string): Promise<void>;
  tourPress(at: Point): void;
  tourMove(at: Point, key: string): void;
  tourOption(down: boolean): void;
  tourRelease(): Promise<void>;
  tourEscape(): Promise<void>;
  /** Everything back at once, with no flight. */
  tourGiveUp(): void;
  readonly tourSpot: { key: string; position: string };
  /** On the stage and at rest. */
  readonly tourIsStill: boolean;
  /** On its way somewhere: nothing can be asked of it yet. */
  readonly tourIsFlying: boolean;
  /** In a real hand. */
  readonly tourIsCarrying: boolean;
  readonly tourIsTab: boolean;
  readonly tourIsTwinned: boolean;
  readonly tourBody: Rect;
  /** Mochi hops: a wave of the light has reached him. */
  tourHop(): void;
  tourCaption(at: { key: string; rect: Rect } | null, state: CaptionState | null): void;
  /** The pointer and its key, drawn on the display the surface covers. */
  tourDraw(dt: number, at: Point, pressed: boolean): void;
  tourPaper(): void;
}

type Phase =
  /** The island is on its way to where the step begins. */
  | "placing"
  | "playing"
  /** All of the step has been shown: it waits for "Next". */
  | "shown"
  /** The last step: waiting for the user to do it. */
  | "waiting"
  | "done"
  /** On its way home, with the words already gone. */
  | "closing";

/** How long the island has to have been still, seconds: before a step begins, and before it is reached for. */
const STILL = 0.25;
const REACH = 0.12;
/** Walked away from: not left standing over the screen all day. */
const IDLE = 90;
const IDLE_PAUSED = 180;

export class DragTour {
  phase: Phase = "placing";
  step: Step;
  readonly steps: Step[];
  /** The island is on the stage, and its window with it. */
  holdsStage = true;

  private paused = false;
  /** The step's second line is up. */
  private says = false;
  private alive = true;
  private last = 0;

  private beats: readonly Beat[] = [];
  private beat = 0;
  private begun = false;
  private elapsed = 0;
  private duration = 0;
  private pointer: Point;
  private from: Point = { x: 0, y: 0 };
  private target: Point = { x: 0, y: 0 };
  private pressing = false;
  /** Whether this step has asked for the island to be put where it begins. */
  private placed = false;
  private stillFor = 0;
  private idleFor = 0;
  private since = 0;
  private fraction = 0;
  private toldCaption = "";

  /** The settings as they were, for what the user's own drops change of them. */
  private readonly borrowed = {
    displayMode: State.settings.displayMode,
    displaySelection: [...(State.settings.displaySelection ?? [])],
    displayPositions: { ...State.settings.displayPositions },
  };
  /** They put it somewhere themselves, and nothing has moved it since. */
  private kept = false;

  private constructor(
    private readonly island: TourIsland,
    private readonly displays: AttachedDisplay[],
    private readonly home: AttachedDisplay,
    /** Where it was, which it goes back to. */
    private readonly origin: string,
    private readonly stage: Stage,
  ) {
    this.steps = stepsFor(island.tourCrosses ? displays.length : 1);
    this.step = this.steps[0]!;
    this.pointer = this.at("rest");
  }

  /** Begins on the display the island is on. Does nothing while a card has
   *  something half-written on it, or the island is switched off. */
  static async start(island: TourIsland): Promise<boolean> {
    if (island.tour || !island.tourMayStart) return false;
    const displays = await island.tourDisplays();
    if (!displays?.length || island.tour || !island.tourMayStart) return false;
    const origin = island.tourSpot.position;
    const key = await island.takeStage();
    if (key == null) return false;
    const home = displays.find((d) => d.key === key);
    if (!home) {
      island.leaveStage();
      return false;
    }
    const desk = (d: AttachedDisplay): DeskDisplay => {
      const unit = d.scale / home.scale;
      const on = (r: { x: number; y: number; width: number; height: number }, k: number): Rect =>
        ({ x: r.x * k, y: r.y * k, w: r.width * k, h: r.height * k });
      return { frame: on(d.physical, 1 / home.scale), work: on(d.work, unit), unit };
    };
    const stage = makeStage(desk(home), displays.filter((d) => d !== home).map(desk));
    const tour = new DragTour(island, displays, home, origin, stage);
    island.tour = tour;
    tour.go(tour.step);
    requestAnimationFrame(tour.tick);
    return true;
  }

  /** Whether a real press may take the island: not while it is being shown around. */
  get takes(): boolean {
    return this.phase === "shown" || this.phase === "waiting" || this.phase === "done";
  }

  // ── The buttons ────────────────────────────────────────────────────────────

  press(button: CaptionButton) {
    if (!this.alive || this.phase === "closing") return;
    this.idleFor = 0;
    const i = this.steps.indexOf(this.step);
    if (button === "skip") this.end();
    else if (button === "next") {
      const next = this.steps[i + 1];
      if (next) this.go(next);
      else this.end();
    } else if (button === "back") {
      const back = this.steps[i - 1];
      if (back) this.go(back);
    } else if (this.phase === "playing" || this.phase === "placing") {
      this.paused = !this.paused;
      this.tell(this.paused ? this.fraction : null);
    } else if (this.phase === "shown") this.go(this.step);
    // From the end it is the whole of it again.
    else if (this.phase === "done") this.go(this.steps[0]!);
  }

  private go(step: Step) {
    if (!this.holdsStage) {
      void this.again(step);
      return;
    }
    this.step = step;
    this.phase = "placing";
    this.paused = false;
    this.says = false;
    this.beats = beatsOf(step);
    this.beat = 0;
    this.begun = false;
    this.pressing = false;
    this.placed = false;
    this.stillFor = 0;
    this.idleFor = 0;
    this.since = 0;
    this.fraction = 0;
    this.island.tourStage.key(null);
    this.island.tourLight.set(false);
    this.island.tourStage.pointerVisible(step !== "yours");
    this.tell(0);
  }

  /** From the end, once the island has its own window back. */
  private async again(step: Step) {
    if (!this.island.tourMayStart) return;
    this.phase = "placing";
    const key = await this.island.takeStage();
    if (!this.alive) return;
    if (key == null) {
      this.close();
      return;
    }
    this.holdsStage = true;
    this.go(step);
  }

  // ── Beginning and ending ───────────────────────────────────────────────────

  /** Finish, Skip all, or nobody there any more: the island goes back to where
   *  it was, unless the user has put it somewhere since. */
  end() {
    if (!this.alive || this.phase === "closing") return;
    this.phase = "closing";
    this.paused = false;
    this.placed = false;
    this.stillFor = 0;
    this.pressing = false;
    this.island.tourCaption(null, null);
    this.island.tourStage.fade();
    this.island.tourLight.set(false);
    if (!this.holdsStage) this.close();
  }

  /** The island was switched off, or the displays are not the ones this began
   *  on: everything back at once. */
  abort() {
    if (!this.alive) return;
    this.close(true);
  }

  private close(givenUp = false) {
    if (!this.alive) return;
    this.alive = false;
    this.phase = "closing";
    const { island } = this;
    island.tourCaption(null, null);
    island.tourStage.fade();
    island.tourLight.set(false);
    island.tour = null;
    if (!this.kept) this.putBack();
    if (givenUp) island.tourGiveUp();
    else if (this.holdsStage) island.leaveStage();
    this.holdsStage = false;
    // What is still going out goes on by itself.
    const fade = (from: number) => requestAnimationFrame((now) => {
      if (island.tour) return;
      island.tourDraw(0.016, this.pointer, false);
      island.tourLight.beat();
      if (now - from < 1000) fade(from);
    });
    fade(performance.now());
  }

  /** What a real drop changed of the settings, as it was before it. */
  private putBack() {
    const s = State.settings, b = this.borrowed;
    const same = s.displayMode === b.displayMode
      && JSON.stringify(s.displaySelection ?? []) === JSON.stringify(b.displaySelection)
      && JSON.stringify(s.displayPositions ?? {}) === JSON.stringify(b.displayPositions);
    if (same) return;
    State.settings = {
      ...s, displayMode: b.displayMode, displaySelection: [...b.displaySelection], displayPositions: { ...b.displayPositions },
    };
    void Bridge.saveSettings(State.settings);
  }

  displaysChanged(displays: readonly AttachedDisplay[]) {
    const shape = (list: readonly AttachedDisplay[]) =>
      list.map((d) => `${d.key} ${d.scale} ${JSON.stringify(d.physical)}`).sort().join("|");
    if (shape(displays) !== shape(this.displays)) this.abort();
  }

  // ── What the island says ───────────────────────────────────────────────────

  /** A real hand has lifted it. */
  handTook() {
    this.idleFor = 0;
    this.island.tourLight.set(false);
    this.tell();
  }

  /** …and put it down, on `key`. `copied`: they held Alt and made two of it. */
  dropped(_key: string, position: string, copied: boolean) {
    if (!this.holdsStage) return;
    this.kept = true;
    this.idleFor = 0;
    if (this.phase !== "waiting") return;
    if (isDock(position) || copied) {
      this.phase = "done";
      this.since = 0;
      this.fraction = 1;
    } else {
      this.says = isFree(position);
      this.island.tourLight.set(true);
    }
    this.tell();
  }

  /** It went back to where it was: still theirs to do. */
  returned() {
    if (this.phase !== "waiting") return;
    this.island.tourLight.set(true);
    this.tell();
  }

  // ── Every frame ────────────────────────────────────────────────────────────

  private tick = (now: number) => {
    if (!this.alive) return;
    const dt = this.last === 0 ? 0 : Math.min(Math.max((now - this.last) / 1000, 0), 0.05);
    this.last = now;
    const { island } = this;
    this.stillFor = island.tourIsStill ? this.stillFor + dt : 0;
    const shows = this.phase === "playing" || this.phase === "placing";
    if (this.holdsStage) island.tourKeep(shows ? this.physical(this.pointer) : null);
    if (shows && !this.paused) {
      this.idleFor = 0;
      if (this.phase === "placing") this.place();
      else this.play(dt);
    } else if (this.phase === "closing") this.goHome();
    else if (this.phase === "done") this.finish(dt);
    else {
      this.since += dt;
      this.idleFor = island.tourIsCarrying ? 0 : this.idleFor + dt;
      if (this.phase === "shown" && !WAITS_FOR_NEXT && this.since > 1.2 && !island.tourIsCarrying) this.press("next");
      else if (this.idleFor > (this.paused || this.phase === "shown" ? IDLE_PAUSED : IDLE)) this.end();
    }
    if (!this.alive) return;
    island.tourDraw(dt, this.physical(this.pointer), this.pressing);
    if (island.tourLight.beat()) island.tourHop();
    requestAnimationFrame(this.tick);
  };

  /** Puts the island where the step begins, and waits for it to be there. */
  private place() {
    const { island } = this;
    if (island.tourIsFlying || island.tourIsCarrying) return;
    const want = this.startPosition();
    if (!this.placed) {
      this.stillFor = 0;
      this.placed = true;
      if (this.kept) {
        // Moved on past it: what the user has is what they had.
        this.kept = false;
        this.putBack();
      }
      // A pointer left on the other display begins again at rest.
      const f = this.stage.home.frame, p = this.pointer;
      if (p.x < f.x || p.x > f.x + f.w || p.y < f.y || p.y > f.y + f.h) this.pointer = this.at("rest");
      void island.tourPlace(this.home.key, want);
      return;
    }
    if (this.stillFor <= STILL) return;
    // Two of it are one again first, wherever that leaves it.
    if (!this.isAt(want)) {
      this.placed = false;
      return;
    }
    if (this.step === "yours") {
      this.phase = "waiting";
      island.tourLight.set(true);
    } else {
      this.phase = "playing";
    }
    this.tell();
  }

  private isAt(position: string): boolean {
    const spot = this.island.tourSpot;
    return !this.island.tourIsTwinned && spot.key === this.home.key && spot.position === position;
  }

  private startPosition(): string {
    if (startOf(this.step) === "top") return TOP;
    const spot = this.island.tourSpot;
    if (spot.key === this.home.key && parseDock(spot.position)?.side === "right") return spot.position;
    const { frame, work } = this.stage.home;
    const p = this.at("rightEnd");
    const local = { x: p.x - frame.x, y: p.y - frame.y };
    return dropPosition(local, local, { w: frame.w, h: frame.h },
                        { x: work.x - frame.x, y: work.y - frame.y, w: work.w, h: work.h }, METRICS, RULES_PC);
  }

  private play(dt: number) {
    const b = this.beats[this.beat];
    if (!b) {
      this.phase = "shown";
      this.since = 0;
      this.pressing = false;
      this.fraction = 1;
      this.island.tourStage.pointerVisible(false);
      this.island.tourStage.key(null);
      this.tell();
      return;
    }
    if (!this.begun) {
      // Nothing is reached for before it has come to rest.
      if (b.press && !this.pressing && this.stillFor < REACH) return;
      this.begin(b);
      if (!this.alive) return;
    }
    this.elapsed += dt;
    const at = this.duration > 0 ? Math.min(1, this.elapsed / this.duration) : 1;
    this.pointer = pathAt(this.from, this.target, b.arc, at);
    if (this.pressing) this.island.tourMove(this.physical(this.pointer), this.displayAt(this.pointer));
    this.fraction = this.share(this.beat, b.seconds * at);
    if (at >= 1) {
      this.beat += 1;
      this.begun = false;
    }
  }

  private begin(b: Beat) {
    const { island } = this;
    this.begun = true;
    this.elapsed = 0;
    this.from = { ...this.pointer };
    this.target = b.to ? this.at(b.to) : { ...this.pointer };
    this.duration = secondsOf(b, Math.hypot(this.target.x - this.from.x, this.target.y - this.from.y));
    if (b.says) this.says = true;
    if (b.key) island.tourStage.key(b.key, this.step === "twin" ? "alt" : "escape");
    if (b.cancels) {
      this.pressing = false;
      void island.tourEscape();
    } else if (b.press && !this.pressing) {
      this.pressing = true;
      island.tourPress(this.physical(this.pointer));
    } else if (!b.press && this.pressing) {
      this.pressing = false;
      void island.tourRelease();
    }
    // After the press, which begins with nothing else held.
    if (this.pressing) island.tourOption(b.option);
    this.tell();
  }

  private share(beat: number, more: number): number {
    const before = this.beats.slice(0, beat).reduce((sum, x) => sum + x.seconds, 0);
    return Math.min(1, (before + more) / lengthOf(this.step));
  }

  /** The island is where the user put it. Its window is its own again as it
   *  settles, with the words still up; the words go on their own. */
  private finish(dt: number) {
    const before = this.since;
    this.since += dt;
    if (before < 0.18 && this.since >= 0.18) {
      Sound.play("proud");
      this.island.tourPaper();
    }
    // Once the paper has come down: it falls on the stage.
    if (this.holdsStage && this.since > 2.9 && this.island.tourIsStill) {
      this.holdsStage = false;
      this.island.leaveStage();
    }
    if (this.since > 10) this.end();
  }

  private goHome() {
    const { island } = this;
    // The user has it: their drop decides.
    if (island.tourIsCarrying) {
      this.placed = false;
      return;
    }
    if (this.kept) {
      if (island.tourIsStill) this.close();
      return;
    }
    if (island.tourIsFlying) return;
    if (!this.placed) {
      this.stillFor = 0;
      this.placed = true;
      void island.tourPlace(this.home.key, this.origin);
      return;
    }
    if (this.stillFor <= 0.1) return;
    if (this.isAt(this.origin)) this.close();
    else this.placed = false;
  }

  // ── The desk ───────────────────────────────────────────────────────────────

  private physical(p: Point): Point {
    return { x: p.x * this.home.scale, y: p.y * this.home.scale };
  }

  private at(spot: Parameters<typeof pointOf>[0]): Point {
    const k = 1 / this.home.scale;
    const b = this.island.tourBody;
    return pointOf(spot, { x: b.x * k, y: b.y * k, w: b.w * k, h: b.h * k }, this.island.tourIsTab, this.stage);
  }

  /** The display `p` is on, or the one it was nearest to a moment ago. */
  private displayAt(p: Point): string {
    const q = this.physical(p);
    const on = this.displays.find(({ physical: r }) =>
      q.x >= r.x && q.x < r.x + r.width && q.y >= r.y && q.y < r.y + r.height);
    return on?.key ?? this.island.tourSpot.key;
  }

  // ── The words ──────────────────────────────────────────────────────────────

  /** Tells the words where the step has got to. `held`: the bar stops there;
   *  with nothing, it goes on to the end of the beat under way. */
  private tell(held: number | null = null) {
    const { frame } = this.stage.home;
    const w = Math.min(CAPTION.w, frame.w - 40);
    const i = this.steps.indexOf(this.step);
    const words = this.phase === "done" ? doneWords() : wordsOf(this.step);
    const b = this.phase === "playing" && this.begun && !this.paused ? this.beats[this.beat] : undefined;
    const state: CaptionState = {
      title: words.title,
      text: this.says && words.later ? words.later : words.text,
      steps: this.steps.length,
      index: i,
      to: held ?? (b ? this.share(this.beat, b.seconds) : this.fraction),
      ms: held == null && b ? Math.round((this.duration - this.elapsed) * 1000) : 0,
      first: i === 0,
      last: i === this.steps.length - 1,
      hold: this.phase === "shown" || this.phase === "done" ? "again"
        : this.step === "yours" ? null : this.paused ? "play" : "pause",
      calls: this.takes,
      lit: this.island.tourLight.lit,
      labels: {
        back: t("Back"), pause: t("Pause"), play: t("Continue"), again: t("Watch again"),
        next: t("Next"), finish: t("Finish"), skip: t("Skip all"),
      },
    };
    const said = JSON.stringify(state);
    if (said === this.toldCaption) return;
    this.toldCaption = said;
    this.island.tourCaption({
      key: this.home.key,
      rect: { x: frame.x + Math.round((frame.w - w) / 2), y: Math.round(this.stage.captionTop), w, h: CAPTION.h },
    }, state);
  }
}
