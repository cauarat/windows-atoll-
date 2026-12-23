// Plays the scenes of the walkthrough on the user's own island: puts what is
// theirs away, hands the island a made-up day, tells one scene at a time, and
// gives everything back exactly as it was.
//
// Asked for by island/dragTour.ts, and only when there is a scene to play, so
// none of this is loaded on an ordinary day. While `core/tourGuard.ts` is up
// nothing the island does leaves this computer: a reply, a click on somebody's
// name or on one of Jarvis's buttons is answered by samples.ts.

import "./tour.css";
import type { Point, Rect } from "../core/anchor";
import type { MessageEvent } from "../core/bridge";
import { NEARLY, SCENES, linesOf, opensRing, readingTime, type SceneId } from "../core/fullTour";
import { emptyReading } from "../core/jarvisRules";
import { Jarvis } from "../core/jarvisStore";
import type { IslandViewName } from "../core/layout";
import { Sound } from "../core/sound";
import { EMPTY_MEDIA, PILL_FOR_SOURCE, SOURCE_LABEL, State, type Settings } from "../core/state";
import { Guard } from "../core/tourGuard";
import { Agenda } from "../island/agenda";
import { Composer } from "../island/composer";
import { SendGlow } from "../island/sendGlow";
import * as VoicePlayer from "../island/voicePlayer";
import { h } from "../views/dom";
import { keep } from "./borrowed";
import { Clock, Missing, Stopped } from "./clock";
import { TourDesk } from "./desk";
import { Hand, alsoByClass } from "./hand";
import { TourRing } from "./ring";
import { answers, meetings } from "./samples";
import { PLAYS, type Kit } from "./scenes";
import voiceUrl from "./voice.m4a?url";

/** What a scene asks of the island: what the user's own click would. */
export interface SceneIsland {
  alert(view: IslandViewName): void;
  setView(view: IslandViewName): void;
  collapse(): void;
  reveal(): void;
  /** The card that writes to somebody, as the ring opens it. */
  sceneWrites(): void;
  /** One of the buttons around the open card. */
  sceneEdge(action: string): Element | null;
  tourPlace(key: string, position: string): Promise<void>;
  readonly tourIsStill: boolean;
  readonly tourSpot: { key: string; position: string };
}

/** The display the scenes are on. Points are the page's own. */
export interface SceneRoom {
  key: string;
  w: number;
  h: number;
  /** What the taskbar leaves of it. */
  work: Rect;
  /** Where the words begin. */
  captionTop: number;
}

export type SceneState =
  | "off"
  | "playing"
  /** All of its parts have been seen. */
  | "shown"
  /** One of them never came up. */
  | "missing";

const MESSAGE_PILLS = ["integration_mattermost", "integration_ato", "integration_whatsapp"];
const PILLS = [...MESSAGE_PILLS, "integration_music"];
/** What the island and the pointer do meanwhile is theirs, not the made-up day's. */
const ISLANDS_OWN = ["mode", "view", "mouse", "mouseInIsland", "lastActivity", "listeners"];
/** A scene's first line is read while its card is still opening. */
const ENTRY_MS = 300;
/** How long the ring's button is held, ms. */
const TAP_MS = 170;

/** The real pointer and the real keys: none of them reach the page while a scene is on. */
const REAL = [
  "pointerdown", "pointerup", "pointermove", "pointerover", "pointerout", "mousedown", "mouseup", "mousemove", "mouseover",
  "mouseout", "click", "dblclick", "auxclick", "contextmenu", "wheel", "dragenter", "dragover", "dragleave", "drop",
  "keydown", "keyup", "beforeinput", "paste",
] as const;

/** What the scenes reach for in stores that keep it to themselves. */
interface JarvisInside {
  poll?: number;
  advance?: number;
  queue: unknown[];
  nextDay: unknown;
  board: unknown[];
  color: unknown;
  reading: ReturnType<typeof emptyReading>;
  settings: { remind: string };
  showNext?: () => void;
  clear(): void;
  emit(): void;
  later(seconds: number): void;
  arm(seconds: number): void;
  onStorage(key: string | null): void;
}
interface AgendaInside {
  loopTimer?: number;
  reminderTimer?: number;
  seeded: boolean;
  enabled: boolean;
  emit(): void;
  scheduleLoop(): void;
  armReminder(): void;
}
interface GlowInside {
  sending: unknown;
  letGo: boolean;
  timer: number | null;
}

const J = Jarvis as unknown as JarvisInside;
const A = Agenda as unknown as AgendaInside;
const G = SendGlow as unknown as GlowInside;

export class TourPlayer {
  state: SceneState = "off";
  /** The line it is on. */
  line = 0;
  /** Which of its parts have been seen, in order. */
  parts: string[] = [];
  /** What never came up, for the log. */
  missed = "";

  private scene: SceneId | null = null;
  private clock = new Clock();
  private readonly glass = h("div", { id: "tour-glass" });
  private readonly desk = new TourDesk();
  private readonly ring = new TourRing();
  private readonly hand = new Hand(this.glass);
  /** What clicking a sender's name does in this scene. */
  private opened: (() => void) | null = null;
  private returns: (() => void)[] = [];
  private bare: () => void = () => {};
  /** The last scene's things are still on the island, which is folding over them. */
  private dirty = false;

  constructor(
    private readonly island: SceneIsland,
    private readonly room: SceneRoom,
    /** The line or the state changed: the words have to say so. */
    private readonly changed: () => void,
  ) {}

  /** The made-up day is up: nothing on the island is the user's. */
  get up(): boolean { return Guard.up; }
  get at(): Point { return this.hand.at; }
  get pressed(): boolean { return this.hand.pressed; }

  /** How far along it is, 0…1. It isn't over before all of it has been seen. */
  get fraction(): number {
    if (this.state === "shown") return 1;
    return this.scene ? Math.min(NEARLY, this.clock.ms / (SCENES[this.scene].seconds * 1000)) : 0;
  }

  // ── One scene ──────────────────────────────────────────────────────────────

  enter(scene: SceneId, from: Point) {
    this.leave();
    if (!this.up) this.begin();
    this.settle();
    this.scene = scene;
    this.state = "playing";
    this.line = 0;
    this.parts = [];
    this.missed = "";
    this.clock = new Clock();
    this.hand.begin(this.clock);
    this.hand.at = { ...from };
    this.glass.classList.add("on");
    void this.tell(scene, this.clock);
  }

  private async tell(scene: SceneId, clock: Clock) {
    const { lines } = linesOf(scene, opensRing(State.settings.appRing));
    let since = -ENTRY_MS;
    const read = () => clock.sleep(Math.max(0, since + readingTime(lines[this.line] ?? "") - clock.ms));
    try {
      const play = PLAYS[scene];
      const kit = this.kit(clock, async (line, now = false) => {
        if (!now) await read();
        this.line = line;
        since = clock.ms;
        this.changed();
      });
      play.set?.(kit);
      await play.play(kit);
      await read();
      const lost = SCENES[scene].parts.filter((p, i) => this.parts[i] !== p);
      if (lost.length) throw new Missing(lost.join(", "));
      this.state = "shown";
    } catch (err) {
      if (clock !== this.clock || err instanceof Stopped) return;
      this.missed = err instanceof Error ? err.message : String(err);
      console.warn(`[tour] ${scene}: ${this.missed}`);
      this.state = "missing";
    }
    this.changed();
  }

  private kit(clock: Clock, say: Kit["say"]): Kit {
    const { island, room, hand, ring, desk } = this;
    const card = () => document.querySelector("#island")!.getBoundingClientRect();
    return {
      clock, hand, ring, desk, say,
      part: async (name, so, limit) => {
        await clock.until(so, name, limit);
        this.parts.push(name);
      },
      tap: async () => {
        hand.pressed = true;
        await clock.sleep(TAP_MS);
        hand.pressed = false;
      },
      opens: (view) => island.alert(view),
      writes: () => island.sceneWrites(),
      folds: () => island.collapse(),
      arrives: (event) => this.arrives(event),
      whenOpened: (show) => { this.opened = show; },
      middle: () => {
        const top = card().bottom + 14, bottom = room.captionTop - 12;
        // Its fan reaches further up than the ring does down.
        const y = top + (bottom - top) / 2 + 24;
        return ring.fits({ x: room.w / 2, y }, { x: 0, y: top, w: room.w, h: Math.max(0, bottom - top) });
      },
      beside: () => {
        const r = card();
        return { x: Math.min(r.right + 70, room.w - 40), y: Math.min(r.top + r.height / 2, room.captionTop - 40) };
      },
      rest: () => ({ x: Math.min(room.w / 2 + 380, room.w - 60), y: room.captionTop * 0.62 }),
      edge: (action) => island.sceneEdge(action),
      dock: async (position) => {
        await island.tourPlace(room.key, position);
        await clock.until(() => island.tourIsStill && island.tourSpot.position === position, "the island on its side", 6000);
      },
    };
  }

  /** As island/messages.ts takes one in. Nothing here is to go quiet by itself in a minute. */
  private arrives(event: MessageEvent) {
    State.ingestMessage(event);
    const pill = PILL_FOR_SOURCE[event.source], task = State.tasks.find((x) => x.id === pill);
    if (task) {
      task.state = "question";
      task.name = event.sender;
      task.steps = [event.channel ?? SOURCE_LABEL[event.source], event.body];
      task.stepIndex = task.steps.length - 1;
      if (State.focusId !== pill) task.pillBadge = "approval";
    }
    Sound.play("question");
    State.answering = null;
    this.island.reveal();
    this.island.setView("message");
    State.notify();
  }

  /** Every frame, whether it is playing or waits for "Next". */
  frame(dt: number, paused: boolean) {
    if (this.up) this.ring.frame(dt);
    if (!this.scene) return;
    if (this.state === "playing") {
      if (paused) this.clock.look();
      else this.clock.advance(dt * 1000);
    }
    this.hand.frame();
  }

  hold(on: boolean) {
    if (this.scene) PLAYS[this.scene].hold?.(on);
  }

  /** What it draws besides the island, for the window to take the pointer there too. */
  get drawn(): Rect | null { return this.scene ? this.ring.area ?? this.desk.area : null; }

  /** The scene is over, or was left halfway: the island folds over what it was
   *  showing. The made-up day stays for the next one. */
  leave() {
    if (!this.scene) return;
    this.scene = null;
    this.state = "off";
    this.clock.stop();
    this.opened = null;
    this.hand.leave();
    this.glass.classList.remove("on");
    VoicePlayer.stop();
    this.ring.close();
    this.desk.leave();
    this.island.collapse();
    this.dirty = true;
  }

  /** …and once it has, the made-up day is as it began. */
  private settle() {
    if (!this.dirty) return;
    this.dirty = false;
    this.hand.unwrite();
    this.ring.gone();
    this.desk.clear();
    this.bare();
    this.cleanComposer();
    this.cleanGlow();
    J.clear();
    J.reading = emptyReading();
    J.board = [];
    J.color = null;
    J.emit();
    State.notify();
  }

  // ── The made-up day ────────────────────────────────────────────────────────

  private begin() {
    alsoByClass();
    this.mount();
    const made = answers(() => this.clock, () => fetch(voiceUrl).then((r) => r.arrayBuffer()));
    Guard.raise((cmd, args) => {
      if (cmd !== "open_conversation") return made(cmd, args);
      this.opened?.();
      this.island.collapse();
      return null;
    });
    // Whatever is taken here is given back, even if the next one can't be.
    this.returns = [this.takeComposer(), this.takeGlow(), this.takeAgenda(), this.takeJarvis(), this.takeState()];
    this.bare = keep(State, ISLANDS_OWN);
    State.notify();
  }

  /** Everything the user had is the user's again, and what arrived meanwhile is told. */
  end() {
    if (!this.up) return;
    this.leave();
    this.settle();
    for (const back of this.returns.reverse()) {
      try { back(); } catch (err) { console.error("[tour] could not give something back", err); }
    }
    this.returns = [];
    this.bare = () => {};
    for (const type of REAL) window.removeEventListener(type, this.swallow, true);
    for (const el of [this.desk.el, this.ring.el, this.glass]) el.remove();
    Guard.lower();
    this.wind();
    State.notify();
  }

  private mount() {
    const island = document.querySelector("#island")!, stage = document.querySelector("#tour-stage")!;
    island.before(this.desk.el);
    stage.before(this.ring.el, this.glass);
    this.desk.room(this.room.work.y + 56, this.room.captionTop - 16);
    for (const type of REAL) window.addEventListener(type, this.swallow, { capture: true, passive: false });
  }

  private readonly swallow = (e: Event) => {
    // The hand's own are made here, and the real one's are not.
    if (!e.isTrusted || !this.scene) return;
    // The words are on this page only in a plain browser.
    if (e.target instanceof Element && e.target.closest(".page-aside")) return;
    // A window can still be closed, or left, from the keyboard.
    if (e instanceof KeyboardEvent && (e.altKey || e.ctrlKey || e.metaKey || e.key === "Tab")) return;
    e.stopImmediatePropagation();
    if (e.cancelable) e.preventDefault();
  };

  private takeState(): () => void {
    const { view } = State, back = keep(State, ISLANDS_OWN);
    const on = new Set([...State.settings.activeIntegrations, ...PILLS]);
    const edge: Settings["islandEdgeButtons"] = [
      ...MESSAGE_PILLS.map((action) => ({ action, side: "left" as const })),
      ...["integration_music", "agenda", ...(Jarvis.allowed ? ["jarvis"] : [])].map((action) => ({ action, side: "right" as const })),
    ];
    State.settings = {
      ...State.settings, activeIntegrations: [...on], agendaEnabled: true, islandEdgeButtons: edge,
      hideCharacters: false, tabShowsAllCharacters: false, tabHidden: [], tabPinned: [], tabOrder: [], messageFullBody: false,
    };
    State.media = { ...EMPTY_MEDIA, hasTrack: true, isPlaying: true, title: "Canção de exemplo", artist: "Banda Modelo", duration: 214, elapsed: 61, sourceName: "Player" };
    State.mediaAvailable = true;
    State.messages = [];
    State.activeMessageId = null;
    State.answering = null;
    State.listSource = null;
    State.lastBySource = {};
    State.lastSource = null;
    State.replyAttachments = [];
    State.replyNotice = null;
    State.replyEmojisOpen = false;
    State.promptContext = null;
    State.isPinned = false;
    State.stateOverride = null;
    State.messageStatus = Object.fromEntries(
      Object.keys(PILL_FOR_SOURCE).map((source) => [source, { state: "connected" as const, detail: null }]));
    State.pillPresence = Object.fromEntries(PILLS.map((pill) => [pill, "awake" as const]));
    State.tasks = [];
    State.loadIntegrationTasks();
    State.focusId = "integration_music";
    return () => {
      back();
      if (State.mode !== "expanded") State.view = view;
    };
  }

  private takeComposer(): () => void {
    const back = keep(Composer);
    this.cleanComposer = back;
    return back;
  }
  private cleanComposer: () => void = () => {};

  private takeGlow(): () => void {
    this.cleanGlow();
    return () => this.cleanGlow();
  }
  /** The light belongs to a message that was never sent: out, with nothing after it. */
  private cleanGlow() {
    if (G.timer != null) window.clearTimeout(G.timer);
    G.timer = null;
    G.sending = null;
    G.letGo = false;
    SendGlow.notice = null;
    SendGlow.fading = false;
  }

  private takeAgenda(): () => void {
    window.clearTimeout(A.loopTimer);
    window.clearTimeout(A.reminderTimer);
    const back = keep(Agenda, ["listeners", "onDue", "loopTimer", "reminderTimer"]);
    A.seeded = true;
    Agenda.snapshot = { status: "ready", detail: null, meetings: meetings(), fetchedAtMs: Date.now() };
    A.emit();
    return () => {
      back();
      A.loopTimer = undefined;
      A.reminderTimer = undefined;
      A.emit();
    };
  }

  private takeJarvis(): () => void {
    // Not on this computer: there is nothing of his to take, or to show.
    if (!Jarvis.allowed) return () => {};
    window.clearTimeout(J.poll);
    window.clearTimeout(J.advance);
    const back = keep(Jarvis, ["listeners", "onDue", "onCollapse", "taken", "poll", "advance"]);
    Jarvis.seedForPreview();
    J.queue = [];
    J.nextDay = null;
    J.settings = { ...J.settings, remind: "never" };
    J.reading = emptyReading();
    J.board = [];
    J.clear();
    // A card of his comes up when a scene asks for it, and never by itself.
    J.showNext = () => {};
    return () => {
      delete J.showNext;
      window.clearTimeout(J.advance);
      back();
    };
  }

  /** Their own clocks again, going by the settings the user has now. */
  private wind() {
    if (A.enabled) {
      A.scheduleLoop();
      A.armReminder();
    }
    // What Settings changed of him meanwhile was only written down.
    J.onStorage(null);
    if (!Jarvis.enabled) return;
    if (J.queue.length || J.nextDay) J.later(1.5);
    J.arm(5);
  }
}
