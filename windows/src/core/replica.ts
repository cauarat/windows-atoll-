// A resting copy of the island on a display the live one is not on — the
// arithmetic half of the Mac's IslandReplicaView (IslandReplica.swift).
//
// Rust builds a window exactly the size of the spot that display keeps — the
// resting island's footprint, `restingRect` — and tells the copy's page where
// it is (`ReplicaLayout`). The live island's page tells every copy how it
// looks (`RestingState`). Everything a copy draws follows from the two, here:
// which mode it rests in, how big it is, and where in its window it sits,
// pressed against the bezel the footprint is pressed to.
//
// Types only from the island's modules, so the copy's page loads none of them.

import { hasCue, type Slot } from "./tab";
import { anchorFor, form as formOf, squareEdge, type Bezel, type Edge, type Form, type IslandAnchor } from "./anchor";
import { drawModeFor } from "./fold";
import type { Glow } from "./sendGlow";
import { islandSize, type BotEmoteName, type BotStateName, type IslandMode, DEFAULT_TAB_SLOTS } from "./layout";
import type { JarvisColor } from "./jarvisBoard";
import type { TimerKind } from "./timer";
import type { ConnectionState } from "./bridge";
import type { PillPresence } from "./pillPresence";
import type { AtoState } from "../ato/bot";
import type { EyeShape } from "../mochi/engine";
import type { Show } from "./newYear";
import type { Tile } from "./recap";

/** A rectangle as Rust describes one: origin and size. */
export interface LayoutRect {
  x: number;
  y: number;
  width: number;
  height: number;
}

/** Where a copy is — `replicas::Layout`, sent with its boot and whenever it moves. */
export interface ReplicaLayout {
  /** The display's key (monitors.rs). */
  key: string;
  /** The spot that display keeps: its own, or the default every display starts from. */
  position: string;
  /** The display's size, and its work area inside it: its own logical px, from its top-left. */
  screen: { width: number; height: number };
  work: LayoutRect;
  /** The resting island's footprint there, in the same space — the copy's window. */
  rest: LayoutRect;
  /** The window an open card has there: the copy's own, for the turn of the year. */
  panel: LayoutRect;
  /**
   * The live island is on this display now: the copy steps aside and draws
   * nothing — Rust has hidden its window — until the island leaves.
   */
  live: boolean;
}

/** One of the faces in the compact bar's mini grid: what a mini Mochi is drawn from. */
export interface RestingTask {
  id: string;
  color: string;
  state: BotStateName;
  emote: BotEmoteName | null;
  miniEye: EyeShape | null;
}

/** A countdown, or its alarm, as another page can count it down too. */
export interface RestingTimer {
  kind: TimerKind;
  /** Seconds, start to end. */
  total: number;
  /** The time is up, and nobody has answered yet. */
  ringing: boolean;
  paused: boolean;
  /** When it ends, ms since the epoch; null while paused. */
  endsAt: number | null;
  /** Seconds left, while paused. */
  remaining: number;
}

/**
 * The live island as its copies draw it — what the Mac's replica reads off the
 * shared `AppState`, sent by the island's page whenever any of it changes.
 */
export interface RestingState {
  /** The live island's mode. A copy rests the way it would. */
  mode: IslandMode;
  /** Mochi's state: the owner's, or what overrides it. */
  botState: BotStateName;
  /** Whose island it is — `characterOwnerId` — and its brand colour, if it has one. */
  owner: string | null;
  ownerColor: string | null;
  /** Dancing to what is playing, by the island's own rule. */
  dancing: boolean;
  /** Ato's orb in Mochi's place, and in what state; null when Ato does not own the island. */
  ato: AtoState | null;
  /** Mochi made of glass, while the live island shows the water: its level, and paused or not. */
  water: { level: number; paused: boolean } | null;
  /** A running or paused countdown. */
  timer: RestingTimer | null;
  /** A reminder waiting for an answer: today's level. */
  sip: number | null;
  /** The first four other pills, for the mini grid. */
  others: RestingTask[];
  /** Ato's connection, which its mini orb shows. */
  atoConnection: ConnectionState | null;
  /** Who is asleep, pill by pill (`State.pillPresence`): the copies' mascots sleep with the island's. */
  presence: Record<string, PillPresence>;
  /**
   * Docked, the column the tab holds — `AppState.tabSlots` — with the task a
   * character slot draws; empty elsewhere. A copy draws the same column.
   */
  tabSlots: RestingSlot[];
  /** A character chosen for the tab, in Mochi's slot; null for the focused task's. */
  tabWearer: string | null;
  /** The pinned buttons wearing their mascot, by id (`AppState.tabMascots`). */
  tabMascots: string[];
  /** Today's hydration level 0…1, which the water button's glass shows. */
  tabWater: number;
  /** The colours of Jarvis's panel with something waiting: his dots. */
  tabJarvis: JarvisColor[];
  /** A message just sent, or not sent, from the live island: the copies light up with it. */
  glow: Glow | null;
}

/**
 * The turn of the year on the live island, for its copies to show it too, each
 * where its display keeps it. Sent as it opens, and again if it is cut short:
 * all of it is worked out from the time, which every page reads off one clock.
 */
export interface YearOn {
  show: Show;
  /** What the card tells after the wish. Only the island's page counts. */
  recap: { tiles: Tile[]; since: number };
}

/** One slot of the docked tab, as the copies hear of it. */
export interface RestingSlot {
  kind: Slot["kind"];
  /** The pill or action, for a character or a pinned disc. */
  id: string | null;
  /** The character a slot draws: Mochi's chosen one, or another task's. */
  task: RestingTask | null;
}

/** What a copy draws before the island has said anything: Mochi, resting. */
export const QUIET: RestingState = {
  tabSlots: [],
  tabWearer: null,
  tabMascots: [],
  tabWater: 0,
  tabJarvis: [],
  glow: null,
  mode: "compact",
  botState: "idle",
  owner: null,
  ownerColor: null,
  dancing: false,
  ato: null,
  water: null,
  timer: null,
  sip: null,
  others: [],
  atoConnection: null,
  presence: {},
};

/** What a copy draws, and how big. */
export interface ReplicaTarget {
  anchor: IslandAnchor;
  form: Form;
  /** The bezel whose corners go square, or null out in the open. */
  square: Bezel | null;
  /** The top or bottom edge a bar is pressed against, or null. */
  hug: Edge | null;
  /** The mode the copy draws as. */
  mode: IslandMode;
  w: number;
  h: number;
}

/**
 * How a copy's island is anchored in the window of an open card. A tab is as
 * tall as what it holds, which this page's metrics do not know: near an end of
 * its side, its middle is the footprint's.
 */
export function replicaAnchor({ position, work, rest, panel }: ReplicaLayout): IslandAnchor {
  const anchor = anchorFor(position, work.width, work.height);
  if (!anchor.dock) return anchor;
  return { ...anchor, dock: { ...anchor.dock, offY: rest.y + rest.height / 2 - panel.y } };
}

/**
 * The island a copy draws: resting the way the live one would — open over
 * there means compact here, which is what it folds back to — at the size that
 * mode has against this display's spot.
 *
 * And, as the live island does on a PC (`drawModeFor`), a bar dropped out in
 * the open does not retract when hidden: there is no edge to retract into.
 */
export function replicaTarget(
  layout: ReplicaLayout, liveMode: IslandMode, tabSlots = DEFAULT_TAB_SLOTS,
): ReplicaTarget {
  const anchor = replicaAnchor(layout);
  const form = formOf(anchor);
  const square = squareEdge(anchor);
  // Stepped aside for the live island itself: nothing at all.
  if (layout.live) return { anchor, form, square, hug: anchor.hug, mode: "hidden", w: 0, h: 0 };
  const resting: IslandMode = liveMode === "expanded" ? "compact" : liveMode;
  const mode = drawModeFor(resting, anchor.hug, anchor.dock != null);
  const { w, h } = islandSize(mode, "overview", 0, "automatic", 0, false, false, 0, undefined, form, tabSlots);
  return { anchor, form, square, hug: anchor.hug, mode, w, h };
}

/**
 * Where an island `w` × `h` sits in a copy's window `W` × `H`: against the
 * bezel the footprint is pressed to — the side a tab stands against, the top
 * or bottom edge a bar hugs — and centred where there is none.
 */
export function replicaOrigin(
  t: Pick<ReplicaTarget, "form" | "square" | "hug">, W: number, H: number, w: number, h: number,
): { x: number; y: number } {
  const x = t.form === "tab" ? (t.square === "left" ? 0 : W - w) : (W - w) / 2;
  const y = t.form === "tab" ? (H - h) / 2
    : t.hug === "top" ? 0 : t.hug === "bottom" ? H - h : (H - h) / 2;
  return { x, y };
}

/** What sits on the right of a compact copy: the clock, the glass, the faces, or nothing. */
export type CompactContent = "timer" | "sip" | "grid" | null;

/**
 * The Mac's order: a running clock first, then a reminder waiting for an
 * answer, then the faces — which go with the characters.
 *
 * Stood up as a tab none of that is the bar's any more: the clock and the
 * glass are the cue slot's own, and the characters have a slot each in the
 * column. The Mac says this by drawing `IslandTabContent` and nothing else
 * for a tab (`IslandRootView`); here it is one answer the island and its
 * resting copies both read, so a cue right-clicked off the tab takes its
 * glass with it rather than leaving one adrift under the "+".
 */
export function compactContent(
  mode: IslandMode, s: RestingState, hideCharacters: boolean, tab = false,
): CompactContent {
  if (mode !== "compact") return null;
  if (tab && !hasCue(s.tabSlots)) return null;
  if (s.timer) return "timer";
  if (s.sip != null) return "sip";
  return tab || hideCharacters ? null : "grid";
}

/**
 * Whether Mochi is drawn: where the mode puts him, and — with the characters
 * off — only on the compact bar, where he is the only thing on it.
 */
export function showsMochi(
  mode: IslandMode, bot: { diameter: number; opacity: number }, hideCharacters: boolean,
): boolean {
  return bot.opacity > 0 && bot.diameter > 0 && (!hideCharacters || mode === "compact");
}
