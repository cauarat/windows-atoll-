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

export type RingKind = "app" | "folder" | "trash" | "notchy" | "clipboard" | "mascot" | "more";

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
  /** How many windows the app has, as its icon says it; null without any. */
  badge: string | null;
  /** The app's own badge — its notifications — red on the icon's top right. */
  notification: string | null;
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
  /** One of an app's windows. */
  window: RingWindow | null;
  /** A phrase of the Memory: a pill with its name on it, not a disc. */
  phrase: RingPhrase | null;
}

/** A phrase's pill on the Clipboard's fan. */
export interface RingPhrase {
  /** Its nickname, or its initials. */
  label: string;
  /** The pill's, the same for every phrase of the fan: drawn this wide, because the pointer is held to it. */
  width: number;
}

/** A window on its app's fan. */
export interface RingWindow {
  minimized: boolean;
  /** Its picture, once taken; until then, and where none can be, a card with its title. */
  preview: string | null;
}

/** Where an app's windows go: a column of cards beside the ring. */
export interface RingWindowLayout {
  /** The column, from the ring's centre. */
  frame: { x: number; y: number; width: number; height: number };
  /** How many cards show at once, which side it is on, and how far down it is scrolled. */
  rows: number;
  onRight: boolean;
  scroll: number;
}

export interface RingFan {
  slot: number;
  items: RingFanItem[];
  target: number | null;
  /** For an app's windows, where they go; null for a fan of buttons. */
  layout: RingWindowLayout | null;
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
  /** Its name in the user's language: what the centre shows and what typing matches. */
  title: string;
  color: string;
  /** The pill's own state; the page puts it to sleep by `presence`. */
  state: BotStateName;
  presence: PillPresence;
  emote: BotEmoteName | null;
  miniEye: EyeShape | null;
}

/** What is loaded in the player, for Now Playing's fan and the centre. */
export interface RingMusic {
  hasTrack: boolean;
  playing: boolean;
  title: string | null;
  artist: string | null;
  /** The cover, as an image address. */
  artwork: string | null;
  /** How far the two skips go, in seconds. */
  skipBack: number;
  skipForward: number;
}

/**
 * What the island knows that the ring shows, sent whenever it changes: the
 * pills that are switched on, in the order their mascots stand in.
 */
export interface RingPills {
  pills: RingPill[];
  /** Ato's connection, which its own mascot shows. */
  atoConnection: string | null;
  music: RingMusic;
  /** WhatsApp is waiting for its QR code to be scanned. */
  whatsappNeedsQR: boolean;
  /** Messages waiting in the inbox. */
  unread: number;
  /**
   * For each pill that can be written to: the people recently written with,
   * as the island knows them now. A pill that is here with nobody still
   * offers "New message…".
   */
  people: Record<string, RingPerson[]>;
}

/** Somebody on a fan: who they are, and their face. */
export interface RingPerson {
  /** Their id on their service, which is what choosing them hands back. */
  id: string;
  name: string;
  /** For a face without a picture. */
  initials: string;
  /** Their picture, as an image address, when the service has one. */
  avatar: string | null;
  accent: string;
}

/**
 * Something the ring chose that is the island's to run: one of the Notchy
 * slot's actions, one of a mascot's buttons, a mascot's own card, Settings.
 */
export type RingDo =
  | { action: string }
  | { pill: string; mascot: string; /** For a face: the person's id on their service. */ person: string | null; kept?: boolean }
  | { card: string }
  | { settings: string };
