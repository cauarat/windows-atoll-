// What the ring's controller (Rust, `app_ring/`) tells the ring's page, and
// what the island tells the controller about its pills.
//
// One controller owns the gesture and decides everything; the page only
// draws what it is told. A snapshot when the ring opens, a patch for each
// change after it, and nothing while the ring is closed but the pills and
// what is playing, which the page keeps so that opening has nothing to ask.

import type { BotEmoteName, BotStateName } from "../layout";
import type { EyeShape } from "../../mochi/engine";
import type { PillPresence } from "../pillPresence";

export type RingKind = "app" | "folder" | "trash" | "notchy" | "mascot" | "more";

/** One slot of the ring. */
export interface RingSlot {
  id: string;
  kind: RingKind;
  /** In the user's language already, except "+n". */
  title: string;
  /** The icon, as an image address; null for what the page draws itself (a mascot, "+n"). */
  icon: string | null;
  running: boolean;
  frontmost: boolean;
  /** For "+n": how many it stands for. */
  count: number;
  /** For a mascot: its pill's id. */
  pill: string | null;
  /** Typing has narrowed the ring past this one. */
  dimmed: boolean;
}

/** One button of a fan. */
export interface RingFanItem {
  id: string;
  /** An English catalogue key when `translatable`, somebody's or something's name otherwise. */
  title: string;
  translatable: boolean;
  /** The Mac's SF Symbol name, which `appRing/glyphs.ts` draws. */
  symbol: string | null;
  /** An image instead: an app behind "+n", a person's picture. */
  icon: string | null;
  available: boolean;
  /** A person without a picture: their initials on `accent`. */
  initials: string | null;
  accent: string | null;
}

export interface RingFan {
  slot: number;
  items: RingFanItem[];
  target: number | null;
}

/** A line in the centre: a catalogue key, or words that are already the user's. */
export interface RingLine {
  text: string;
  translatable: boolean;
}

/** Everything the ring is, when it opens. */
export interface RingSnapshot {
  /** Counts up with every opening, so the page can say which one it painted. */
  seq: number;
  slots: (RingSlot | null)[];
  /** How many slots the end group holds, for the separator. */
  endCount: number;
  /** The ring's centre in the window, CSS pixels from its top left. */
  center: { x: number; y: number };
  look: "glass" | "outline";
  dark: boolean;
  /** The accent colour as a hex, or null for the system's own. */
  accent: string | null;
  reduceMotion: boolean;
  target: number | null;
  fan: RingFan | null;
  /** What has been typed. */
  filter: string;
  /** A catalogue key under the label ("Click to choose"), or empty. */
  hint: string;
  /** Under a mascot's name: what is playing, why it sleeps, the volume just set. */
  detail: RingLine | null;
  /** The cover of what is playing, while Now Playing has the centre. */
  artwork: string | null;
}

/** What changed since. A key that is absent did not change. */
export type RingPatch = Partial<Omit<RingSnapshot, "seq" | "center" | "look" | "dark" | "accent" | "reduceMotion">>;

/** One pill, as its mascot on the ring is drawn. */
export interface RingPill {
  id: string;
  color: string;
  /** The pill's own state; the page puts it to sleep by `presence`. */
  state: BotStateName;
  presence: PillPresence;
  emote: BotEmoteName | null;
  miniEye: EyeShape | null;
}

/** What the island knows that the ring shows, sent whenever it changes. */
export interface RingPills {
  pills: RingPill[];
  /** Ato's connection, which its own mascot shows. */
  atoConnection: string | null;
}
