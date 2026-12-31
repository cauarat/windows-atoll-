// A resting copy of the island on a display the live one is not on — the
// drawing half of the Mac's IslandReplicaView (IslandReplica.swift): the
// shape, a passive Mochi, and what the compact bar keeps on its right. Never a
// card, which belongs to the live island, but for the turn of the year, which
// every display has (year.ts); never a sound, a greeting, a slap or an emote,
// which the live island already plays once (BotCanvasView `passive`); and Mochi
// looks straight ahead, the pointer being somewhere else entirely.
//
// The window is the spot's footprint, which Rust sizes and places
// (replicas.rs); what is drawn in it follows `RestingState`, which the live
// island's page sends whenever it changes, by the rules in core/replica.ts.
//
// Cheap on purpose: twenty frames a second at most while Mochi is on screen —
// a Mochi on screen is a Mochi alive, the island's own rule — and nothing at
// all once nothing is: no frame, no timer, and the window hidden.
//
// Same element ids as the island's compact bar, so style.css draws both.

import {
  CLOSE_MS, OPEN_DAMPING, OPEN_RESPONSE, Spring, TAB_CLOSE_DAMPING, TAB_CLOSE_RESPONSE, Tracked, clamp,
} from "../core/anim";
import { islandOrigin, radiusCss } from "../core/anchor";
import {
  DEFAULT_TAB_SLOTS, EXPANDED_CORNER, EXPANDED_W, ROUNDED_CORNER, TAB_W, botPosition, restingLayout,
  type BotPlacement,
} from "../core/layout";
import { reducedMotion } from "../core/motion";
import { CARD_RESPONSE, YEAR_FADE_OUT_MS } from "../core/newYear";
import {
  BEZEL_EAR, CORNER_RADIUS, EAR_RADIUS, SHOULDER_GONE, islandOutlineD, outlinePath, slotCenter, tabHeight, type Slot,
} from "../core/tab";
import { BAND as SNOW_BAND, SnowLayer } from "../island/snowLayer";
import { buildSlots } from "../island/tabSlots";
import { SendGlowLayer } from "../island/sendGlow";
import { isFestiveSeason } from "../mochi/character";
import {
  compactContent, replicaOrigin, replicaTarget, showsMochi,
  type CompactContent, type ReplicaLayout, type ReplicaTarget, type RestingState, type RestingTask, type YearOn,
} from "../core/replica";
import { State, type AgentTask } from "../core/state";
import { FocusTimer } from "../core/timer";
import { BotEngine, hexToRGB } from "../mochi/engine";
import { pruneJarvis, showJarvisDots, tickJarvis } from "../mochi/jarvisLive";
import { createMiniBot, pruneMiniBots, syncMiniBotStates, tickMiniBots } from "../mochi/minibots";
import { ATO_PILL, AtoDriver, atoFestiveFrom, drawAtoInBotFrame, reactionFrom } from "../ato/view";
import { buildCompactCue } from "../views/glass";
import { h } from "../views/dom";
import { TimerBadge } from "../views/timerBadge";
import { ReplicaYear } from "./year";

/** Twenty frames a second, at most. */
export const FRAME_MS = 50;

/** The water Mochi is made of on the hydration cards — island.ts's, the Mac's. */
const WATER_COLOR = hexToRGB("#22D3EE");
const WATER_PAUSED = hexToRGB("#94A3B8");

/** A face in the mini grid, as the mini Mochis are drawn from a pill. */
function asTask(t: RestingTask): AgentTask {
  return {
    id: t.id, name: "", color: t.color, state: t.state, stepIndex: 0, steps: [],
    source: "agent", isIntegration: true, emote: t.emote, miniEye: t.miniEye,
  };
}

export class Replica {
  private readonly islandEl: HTMLElement;
  private readonly botCanvas: HTMLCanvasElement;
  private readonly miniGrid: HTMLElement;
  private readonly compactTimer = new TimerBadge();
  private readonly cue = buildCompactCue();
  /** The snow the live island wears: a tab's at its foot, a bar's on its floor. */
  private readonly snow = new SnowLayer();
  /** A message sent from the live island lights this one too. No halo: the window is the footprint. */
  private readonly glow = new SendGlowLayer();

  private layout: ReplicaLayout | null = null;
  private resting: RestingState | null = null;
  private target: ReplicaTarget | null = null;
  private bot: BotPlacement = { cx: 0, cy: 0, diameter: 0, opacity: 0 };
  private content: CompactContent = null;
  private mochi = false;

  private readonly width = new Tracked(0);
  private readonly height = new Tracked(0);
  private readonly radius = new Tracked(ROUNDED_CORNER);
  /** How much of its shoulders a tab has: all, but on its way to the year's card and back. */
  private readonly shoulder = new Tracked(0);
  /** The size it was last sent to: the target's, or the year's card's. */
  private aim = { w: 0, h: 0, card: false };
  /** The year's card is up, or the island not yet at rest after it. */
  private settling = false;
  private readonly botCx = new Spring(0);
  private readonly botCy = new Spring(0);
  private readonly botSize = new Spring(0);
  private readonly engine = new BotEngine();
  private readonly ato = new AtoDriver(true);

  /** What Rust was last told: whether anything of the copy is on screen. */
  private shown: boolean | null = null;
  private gridKey = "";
  private canvasKey = "";
  /** The docked tab's column, beside the island like the live one's (island/tabSlots.ts). */
  private readonly tabSlotsEl: HTMLElement;
  private tabKey = "";

  /** The turn of the year. Not in a hand: there is nothing round the island there. */
  private readonly year: ReplicaYear | null = null;

  private running = false;
  private lastFrame = 0;

  /**
   * `onShown` tells Rust whether the window has anything to show. `guest`: drawn
   * on the island's own page, by the half that parts from it (island/twin.ts) —
   * the page keeps its own faces and moves every one of them itself.
   */
  constructor(
    root: HTMLElement, private readonly onShown: (shown: boolean) => void,
    private readonly guest = false,
  ) {
    this.botCanvas = h("canvas", { id: "bot-canvas" });
    this.miniGrid = h("div", { id: "mini-grid" });
    const clip = h("div", { id: "island-clip" }, this.snow.foot, this.snow.fall);
    this.islandEl = h("div", { id: "island" },
      this.glow.wash, this.snow.el, clip,
      this.botCanvas, this.miniGrid, this.compactTimer.el, this.cue.el);
    this.tabSlotsEl = h("div", { id: "tab-slots" });
    if (!guest) this.year = new ReplicaYear(root, clip);
    root.append(this.islandEl, this.tabSlotsEl);
  }

  /**
   * Where it is and how the island looks, at once: drawn where it should be
   * from the first frame, with nothing growing into place — the Mac's copy
   * appears as it is. Mochi takes his state as the copy appears
   * (`.onAppear { setState(force: true) }`).
   */
  boot(layout: ReplicaLayout, resting: RestingState, year: YearOn | null = null) {
    this.layout = layout;
    this.resting = resting;
    if (year) this.year?.tell(year);
    this.year?.relaid(layout);
    this.engine.setState(resting.botState, true);
    this.mirrorTimer();
    this.syncFaces();
    this.retarget(false);
    this.glow.show(resting.glow ?? null);
    this.paint(0);
    this.wake();
  }

  /**
   * Its display's spot moved, or the display did — the window already has —
   * or the live island arrived on its display or left it: the copy steps aside
   * at once, and is back as it is, with nothing growing into place.
   */
  setLayout(layout: ReplicaLayout) {
    // Said again while the year turns, it would cut its motion short.
    if (this.year?.isOn && JSON.stringify(layout) === JSON.stringify(this.layout)) return;
    this.layout = layout;
    this.year?.relaid(layout);
    this.year?.fadeColumn(this.tabSlotsEl);
    this.retarget(false);
    this.paint(0);
    this.wake();
  }

  /** Nothing to draw until the next `boot`, and nothing running meanwhile. */
  rest() {
    this.layout = null;
    this.mochi = false;
    this.content = null;
  }

  /** The live island changed. A change of mode is animated, as the Mac's is. */
  setResting(resting: RestingState) {
    if (!this.layout) return;
    this.resting = resting;
    this.engine.setState(resting.botState);
    this.mirrorTimer();
    this.syncFaces();
    this.retarget(true);
    this.glow.show(resting.glow ?? null);
    this.wake();
  }

  /**
   * The turn of the year is on, or cut short, or over (null). The window is
   * the card's by then, or will be in a moment, and then not again: `resized`.
   */
  setYear(year: YearOn | null) {
    if (!this.year || !this.layout) return;
    this.year.tell(year);
    this.resized();
    this.syncShown();
    this.wake();
  }

  /** Drawn for the window it has now, before anybody sees it in this one. */
  resized() {
    if (!this.year || !this.layout) return;
    this.syncYear();
    this.paint(0);
  }

  /** The characters, or whether there are any: the faces and Mochi follow. */
  settingsChanged() {
    if (!this.layout || !this.resting) return;
    this.syncFaces();
    this.retarget(false);
    this.wake();
  }

  /** One frame by hand, for a harness whose page gets no animation frames. */
  step(now: number) {
    this.frame(now, false);
  }

  // ── What is drawn ───────────────────────────────────────────────────────────

  /** The year's card opens, grows or folds, by the clock. */
  private syncYear() {
    const { year, layout } = this;
    if (!year || !layout) return;
    const was = year.up;
    year.look(layout);
    if (year.up === was) return;
    this.retarget(was != null || year.opens);
    if (was == null || year.up == null) year.fadeColumn(this.tabSlotsEl);
  }

  private retarget(animate: boolean) {
    const layout = this.layout;
    const resting = this.resting;
    if (!layout || !resting) return;
    const was = this.target;
    const t = replicaTarget(layout, resting.mode, resting.tabSlots.length || DEFAULT_TAB_SLOTS);
    this.target = t;
    // Mochi stands wherever the live island's column puts him, which is
    // whatever it last pushed over (`AppState.tabMochiSlot`). Before the
    // first push there is no column to read: the first slot, as ever.
    const mochiAt = resting.tabSlots.length === 0
      ? 0 : resting.tabSlots.findIndex((slot) => slot.kind === "mochi");
    this.bot = botPosition(t.mode, "overview", t.h, 0, "automatic", false, t.form,
                           mochiAt < 0 ? null : mochiAt);
    const hide = State.settings.hideCharacters;
    this.mochi = showsMochi(t.mode, this.bot, hide);
    this.content = compactContent(t.mode, resting, hide, t.form === "tab");
    // At rest, or as the year's card: with Mochi small behind the one it has.
    const up = this.year?.up ?? null;
    const card = up != null;
    const aim = card ? { w: EXPANDED_W, h: up, card } : { w: t.w, h: t.h, card };
    const bot = card ? botPosition("expanded", "newYear", up) : this.bot;
    const size = bot.diameter / 0.6;
    const corner = card ? EXPANDED_CORNER : ROUNDED_CORNER;
    const shoulder = !card && t.form === "tab" && t.mode === "compact" ? 1 : 0;
    const sent = this.aim;
    this.aim = aim;
    if (!animate || !was || was.form !== t.form) {
      this.width.jump(aim.w);
      this.height.jump(aim.h);
      this.radius.jump(corner);
      this.shoulder.jump(shoulder);
      this.botCx.set(bot.cx);
      this.botCy.set(bot.cy);
      this.botSize.set(size);
    } else if (sent.w !== aim.w || sent.h !== aim.h) {
      // Growing springs open; shrinking takes the close curve, as the island's
      // own geometry does (`animateGeometry`). The year's card has one spring
      // for all of it, there and back.
      const now = performance.now(), year = card || sent.card || this.year?.fold != null;
      const drive = (v: Tracked, to: number) => {
        if (year && reducedMotion()) v.jump(to);
        else if (year) v.springTo(to, CARD_RESPONSE, 1, now);
        else if (t.mode === "compact") v.springTo(to, OPEN_RESPONSE, OPEN_DAMPING, now);
        else v.curveTowards(to, CLOSE_MS, now);
      };
      drive(this.width, aim.w);
      drive(this.height, aim.h);
      if (year) {
        drive(this.radius, corner);
        drive(this.shoulder, shoulder);
      } else {
        this.radius.jump(corner);
        this.shoulder.jump(shoulder);
      }
      const docked = year && t.form === "tab";
      for (const spring of [this.botCx, this.botCy, this.botSize]) {
        spring.configure(docked ? TAB_CLOSE_RESPONSE : 0.5, docked ? TAB_CLOSE_DAMPING : 0.72);
      }
      this.botCx.target = bot.cx;
      this.botCy.target = bot.cy;
      this.botSize.target = size;
    }
    this.islandEl.classList.toggle("into-tab", t.form === "tab" && this.year?.fold != null);
    // It counts by itself from here. The light around the island is the live
    // one's alone: this window ends where its island does.
    this.compactTimer.sync(!card && this.content === "timer", t.form === "tab");
    this.syncSnow();
    this.syncShown();
  }

  /** The live island's countdown, for this page's own to read. */
  private mirrorTimer() {
    const timer = this.resting?.timer;
    FocusTimer.mirror(timer ? {
      kind: timer.kind, total: timer.total, endsAt: timer.endsAt,
      paused: timer.paused ? timer.remaining : null, ringing: timer.ringing,
    } : null);
  }

  /** `IslandReplicaView`'s: in season, with the setting on, on whatever is drawn. */
  private syncSnow() {
    const t = this.target;
    if (!t) return;
    this.snow.setEnabled(State.settings.islandSnow && (import.meta.env.DEV || isFestiveSeason()));
    const card = this.year?.up != null;
    this.snow.setExpanded(card);
    this.snow.setVisible(card || (t.mode !== "hidden" && t.w > 0.5 && t.h > 0.5));
    this.snow.setFoot(!card && t.form === "tab" && t.mode === "compact"
      ? { slots: this.resting?.tabSlots.length || DEFAULT_TAB_SLOTS, mirrored: t.square === "right" } : null);
  }

  /**
   * Shown while there is anything to see — and through a fold into the edge,
   * until it is over. Before a growth starts, so the window is there for it,
   * and as long as the year turns.
   */
  private syncShown() {
    const t = this.target;
    if (!t) return;
    const shown = (t.w > 0.5 && t.h > 0.5) || this.width.animating || this.height.animating
      || (this.year?.isOn ?? false);
    if (shown === this.shown) return;
    this.shown = shown;
    this.onShown(shown);
  }

  /** The mini grid's faces: built again when the pills in it change. */
  private syncFaces() {
    const resting = this.resting;
    if (!resting) return;
    if (!this.guest) {
      State.messageStatus = resting.atoConnection
        ? { ato: { state: resting.atoConnection, detail: null } }
        : {};
      // Who is asleep, as the island worked it out: the mini mascots here ask
      // `State.presenceOf` every tick, as the island's do.
      State.pillPresence = resting.presence ?? {};
    }
    const others = resting.others.slice(0, 4).map(asTask);
    // The resolution too: a copy moved onto a display of another scale.
    const key = `${others.map((t) => t.id).join("|")}@${window.devicePixelRatio || 1}`;
    if (key !== this.gridKey) {
      this.gridKey = key;
      this.miniGrid.replaceChildren(...others.map((t) => createMiniBot(t, 13)));
      pruneMiniBots();
    }
    if (!this.guest) syncMiniBotStates(others);
  }

  private paint(dt: number) {
    const layout = this.layout;
    const t = this.target;
    const resting = this.resting;
    if (!layout || !t || !resting) return;
    const w = Math.max(0, this.width.value);
    const hh = Math.max(0, this.height.value);
    const { year } = this;
    const { x, y } = year?.inPanel(layout) ? islandOrigin(t.anchor, false, w, hh)
      : replicaOrigin(t, layout.rest.width, layout.rest.height, w, hh);
    const el = this.islandEl;
    el.style.display = w > 0.5 && hh > 0.5 ? "" : "none";
    el.style.left = `${x}px`;
    el.style.top = `${y}px`;
    el.style.width = `${w}px`;
    el.style.height = `${hh}px`;
    // Never more than half a side: a hidden tab is a strip 4 wide (island.ts).
    const r = Math.min(this.radius.value, w / 2, hh / 2);
    el.style.borderRadius = radiusCss(t.anchor, r);
    // Resting as a docked tab it is OpenBot's dock, as the live island draws
    // it: the shouldered outline as a clip, and the column beside it. A bar
    // against any other bezel grows the ears instead; the hidden strip neither.
    // The year's card opens out of the shoulders and folds back into them.
    const card = year?.up != null;
    const s = clamp(this.shoulder.value, 0, 1);
    const shouldered = t.form === "tab" && s > SHOULDER_GONE;
    const shoulders = shouldered
      ? outlinePath(w, hh, t.square === "right", EAR_RADIUS * s, r + (CORNER_RADIUS - r) * s) : "";
    el.style.clipPath = shouldered ? `path("${shoulders}")` : "";
    this.snow.setFootDrop(EAR_RADIUS * (1 - s));
    const eared = t.square != null && !shouldered && (card || t.mode !== "hidden");
    if (eared) el.dataset.ears = t.square!;
    else delete el.dataset.ears;
    const pad = shouldered ? 0 : BEZEL_EAR;
    this.glow.place({
      w, h: hh, x, y, pad, clipped: shouldered, spill: 0,
      outline: shouldered ? shoulders : islandOutlineD(t.square, w, hh, r, eared, pad, pad),
    });
    // Clipped to the outline it lies in, ears included, as the live island's is.
    const reach = eared && t.square === "bottom" ? BEZEL_EAR : 0;
    this.snow.resize(w, hh, reach,
      shouldered ? "" : islandOutlineD(t.square, w, hh, r, eared, reach, SNOW_BAND - hh));
    year?.paint({
      x, y, width: w, height: hh, corner: r, edge: t.square ?? "none", shoulder: t.form === "tab" ? s : 0, lift: 0,
    }, layout);
    // The column a tab has, and has until the year's card is over it: on its
    // bezel, and at the middle of a card, which is where the tab was and will be.
    const tab = t.form === "tab" && t.mode === "compact" && (!card || year!.columnLeaves);
    this.settling = (year?.isMoving ?? false) || (this.settling && (this.width.animating || this.height.animating));
    const between = tab && this.settling;
    this.tabSlotsEl.style.left = `${between && t.square === "right" ? x + w - TAB_W : x}px`;
    this.tabSlotsEl.style.top = `${between ? y + (hh - tabHeight(resting.tabSlots.length || DEFAULT_TAB_SLOTS)) / 2 : y}px`;
    this.tabWater = resting.tabWater;
    this.syncTabSlots(tab ? resting.tabSlots : [], resting.tabWearer, resting.tabMascots);
    showJarvisDots(resting.tabJarvis);

    // What the bar keeps on its right, where the island's compact bar keeps it
    // (`applyGeometry`): the cue's slot on a tab, 40 in from the end on a bar.
    const content = card ? null : this.content;
    const rest = restingLayout(w, hh);
    const cueAt = tab ? resting.tabSlots.findIndex((s) => s.kind === "cue") : -1;
    const c = cueAt >= 0 ? slotCenter(cueAt) : rest.contentCenter;
    // `compactContent` already withholds the faces from a tab, and the clock
    // and the glass when its cue has been taken off.
    this.miniGrid.style.transitionDelay = year?.fold ? `${YEAR_FADE_OUT_MS - 50}ms` : "";
    this.miniGrid.style.opacity = content === "grid" ? "1" : "0";
    this.miniGrid.style.left = `${c.x - 14.5}px`;
    this.miniGrid.style.top = `${c.y - 14.5}px`;
    this.miniGrid.style.transform = rest.miniGridScale < 1 ? `scale(${rest.miniGridScale})` : "";
    if (!this.guest) {
      if (content === "grid" || tab) tickMiniBots(dt);
      if (tab) tickJarvis(dt);
    }

    if (content === "timer") this.compactTimer.place(w, hh, rest.isVertical ? c : null);

    this.cue.sync(content === "sip", resting.sip ?? 0);
    this.cue.el.style.left = `${c.x - 6}px`;
    this.cue.el.style.top = `${c.y - 7.2}px`;

    // A character chosen for the tab draws in Mochi's slot; Mochi steps aside.
    const wearsOther = tab && resting.tabWearer != null;
    this.botCanvas.style.opacity = this.mochi && this.botSize.value >= 1 && !wearsOther ? String(year?.mochi ?? 1) : "0";
    if (this.mochi) this.drawMochi(dt);
  }

  /** The column the live island sent, built once per change — the island's `syncTabSlots`. */
  /** Today's hydration level, which the water button's glass draws from every frame. */
  private tabWater = 0;

  private syncTabSlots(slots: RestingState["tabSlots"], wearer: string | null, mascots: readonly string[]) {
    const key = `${slots.map((s) => `${s.kind}:${s.id ?? ""}`).join("|")}@${wearer ?? ""}@${mascots.join(",")}@${window.devicePixelRatio || 1}`;
    if (key === this.tabKey) return;
    this.tabKey = key;
    const toSlot = (s: RestingState["tabSlots"][number]): Slot => {
      switch (s.kind) {
        case "character": return { kind: "character", id: s.id ?? "" };
        case "pinned": return { kind: "pinned", id: s.id ?? "" };
        default: return { kind: s.kind };
      }
    };
    const taskFor = (id: string) => {
      const spec = slots.find((s) => s.task?.id === id)?.task;
      return spec ? asTask(spec) : null;
    };
    this.tabSlotsEl.replaceChildren(...buildSlots(slots.map(toSlot), wearer, taskFor, [],
      new Set(mascots), () => this.tabWater));
    pruneMiniBots();
    pruneJarvis();
  }

  /**
   * Mochi, passive: the live island's owner, colour, character, state and
   * dance — Ato's orb in his place while Ato owns the island, a glass while
   * the island shows the water — looking straight ahead, in a canvas his size,
   * with no room kept above him for hearts that never come.
   */
  private drawMochi(dt: number) {
    const resting = this.resting;
    if (!resting) return;
    const side = Math.max(1, Math.round(this.botSize.value));
    const dpr = Math.min(2, window.devicePixelRatio || 1);
    const key = `${side}@${dpr}`;
    if (this.canvasKey !== key) {
      this.canvasKey = key;
      this.botCanvas.width = Math.round(side * dpr);
      this.botCanvas.height = Math.round(side * dpr);
      this.botCanvas.style.width = `${side}px`;
      this.botCanvas.style.height = `${side}px`;
    }
    this.botCanvas.style.left = `${this.botCx.value - side / 2}px`;
    this.botCanvas.style.top = `${this.botCy.value - side / 2}px`;

    const e = this.engine;
    e.bodyColor = resting.ownerColor ? hexToRGB(resting.ownerColor) : null;
    e.character = State.characterFor(resting.owner);
    e.particleOverhang = 0;
    e.lookX = 0;
    e.lookY = 0;
    e.waterLevel = resting.water ? resting.water.level : null;
    e.waterColor = resting.water?.paused ? WATER_PAUSED : WATER_COLOR;
    e.setDancing(resting.dancing);
    e.update(dt);
    const ctx = this.botCanvas.getContext("2d");
    if (!ctx) return;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, side, side);
    e.applyDance(ctx, side, side);
    if (resting.owner === ATO_PILL && resting.ato && e.morph < 0.05 && !resting.water) {
      const nowS = performance.now() / 1000;
      drawAtoInBotFrame(ctx, this.ato.frame(nowS, resting.ato, reactionFrom(e)), side, side, 0,
        atoFestiveFrom(e, nowS));
      e.drawParticlesOnly(ctx, side, side);
      return;
    }
    e.draw(ctx, side, side);
  }

  // ── The frame loop ──────────────────────────────────────────────────────────

  /**
   * The island still growing or folding, or Mochi on screen — a Mochi on
   * screen is a Mochi alive, and his springs only move while he is. The
   * clock and the faces only ever sit beside him on the compact bar.
   */
  private get busy(): boolean {
    return this.width.animating || this.height.animating || this.mochi || this.content != null
      || (this.year?.isOn ?? false);
  }

  private wake() {
    if (this.running) return;
    this.running = true;
    this.lastFrame = performance.now();
    requestAnimationFrame((now) => this.frame(now, true));
  }

  private frame(now: number, schedule: boolean) {
    // Never below zero, and never a leap: a window the OS paused hands the next
    // frame a timestamp from long ago, or from before the last one.
    const dt = Math.max(0, Math.min(0.05, (now - this.lastFrame) / 1000));
    this.lastFrame = now;
    this.syncYear();
    this.width.step(dt, now);
    this.height.step(dt, now);
    this.radius.step(dt, now);
    this.shoulder.step(dt, now);
    this.botCx.step(dt);
    this.botCy.step(dt);
    this.botSize.step(dt);
    this.paint(dt);
    this.syncShown();
    if (!schedule) return;
    if (!this.busy) {
      this.running = false;
      return;
    }
    // The year moves as it does on the island.
    if (this.year?.isOn) {
      requestAnimationFrame((next) => this.frame(next, true));
      return;
    }
    // A timer to the next frame, then the frame itself: at most twenty a
    // second, and drawn when the screen is, never between two of its frames.
    const wait = Math.max(0, now + FRAME_MS - performance.now());
    window.setTimeout(() => requestAnimationFrame((next) => this.frame(next, true)), wait);
  }
}
