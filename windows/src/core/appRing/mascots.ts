// Which mascots stand on the app ring and what each fans out into — the twin
// of NotchBuddy/Sources/App/Radial/AppRingMascots.swift, held to it by
// tests/app-ring-parity.ts over tests/fixtures/app-ring/mascots.tsv.
//
// Pure. A fan's items never move: one that cannot be used right now greys out
// in place, because the ring is only quick while the same flick keeps meaning
// the same thing.

import type { PillPresence } from "../pillPresence";

export type MascotAction =
  // Now Playing
  | "volumeDown" | "previousTrack" | "seekBack" | "playPause" | "seekForward" | "nextTrack" | "volumeUp"
  // The message services and the queue over them
  | "openInbox" | "reconnect" | "showQR" | "markAllRead"
  // Writing to somebody new, and to one of the recent people
  | "newMessage" | "person";

export const MASCOT_ACTIONS: readonly MascotAction[] = [
  "volumeDown", "previousTrack", "seekBack", "playPause", "seekForward", "nextTrack", "volumeUp",
  "openInbox", "reconnect", "showQR", "markAllRead", "newMessage", "person",
];

/** English: the catalogue key. A person's button is called by their name, so it has none. */
export const MASCOT_ACTION_TITLE: Record<MascotAction, string> = {
  volumeDown: "Volume down",
  previousTrack: "Previous",
  seekBack: "Skip back",
  playPause: "Play / Pause",
  seekForward: "Skip forward",
  nextTrack: "Next",
  volumeUp: "Volume up",
  openInbox: "Open inbox",
  reconnect: "Reconnect",
  showQR: "Show QR code",
  markAllRead: "Mark all as read",
  newMessage: "New message…",
  person: "",
};

/** The Mac's SF Symbol at rest; the page maps the name to its own glyph. */
export const MASCOT_ACTION_ICON: Record<MascotAction, string> = {
  volumeDown: "speaker.minus.fill",
  previousTrack: "backward.fill",
  seekBack: "gobackward",
  playPause: "playpause.fill",
  seekForward: "goforward",
  nextTrack: "forward.fill",
  volumeUp: "speaker.plus.fill",
  openInbox: "tray.full.fill",
  reconnect: "arrow.clockwise",
  showQR: "qrcode",
  markAllRead: "checkmark.circle",
  newMessage: "square.and.pencil",
  person: "person.fill",
};

const KEEPS_OPEN: ReadonlySet<MascotAction> = new Set([
  "volumeDown", "previousTrack", "seekBack", "playPause", "seekForward", "nextTrack", "volumeUp",
]);

/**
 * Whether the ring stays up after it runs: the player's buttons are pressed
 * in runs, and a ring that closed after each would have to be opened again.
 */
export const mascotActionKeepsOpen = (action: MascotAction): boolean => KEEPS_OPEN.has(action);

// Pill ids are contract values.
export const MASCOT_MUSIC = "integration_music";
export const MASCOT_WHATSAPP = "integration_whatsapp";
export const MASCOT_NOTIFICATIONS = "integration_notifications";
export const MASCOT_CLAUDE_CODE = "integration_claude";
export const MASCOT_MESSAGE_SERVICES: readonly string[] =
  ["integration_mattermost", "integration_ato", "integration_whatsapp"];

const ID_PREFIX = "mascot:";

/** A mascot's id on the ring: its own namespace, so it can be removed like an app. */
export const mascotItemId = (pillId: string): string => ID_PREFIX + pillId;

export function pillIdOfItem(id: string): string | null {
  return id.startsWith(ID_PREFIX) ? id.slice(ID_PREFIX.length) : null;
}

/**
 * The pills that get a slot: the ones switched on, in the catalogue's order.
 * Never Claude Code, which is a session and not a pill.
 */
export function mascotSlots(catalog: readonly string[], active: ReadonlySet<string>): string[] {
  return catalog.filter((id) => id !== MASCOT_CLAUDE_CODE && active.has(id));
}

/** What a fan needs to know about its pill, right now. */
export interface MascotContext {
  presence: PillPresence;
  /** Something is loaded, playing or paused. */
  hasTrack: boolean;
  /** The current output has a volume of its own to set. */
  hasVolume: boolean;
  /** WhatsApp is waiting for its QR code to be scanned. */
  needsQR: boolean;
  /** Messages waiting in the inbox. */
  unread: number;
  /** The service can be written to from here: it knows its people. */
  composes: boolean;
  /** How many recent people are known, as of when the fan opened. */
  people: number;
}

export const MASCOT_CONTEXT: MascotContext = {
  presence: "awake", hasTrack: false, hasVolume: false, needsQR: false, unread: 0, composes: false, people: 0,
};

export interface MascotEntry {
  action: MascotAction;
  /** Which of the recent people, for `person`. */
  index: number;
  available: boolean;
}

/** The most people a fan shows. */
export const MASCOT_PEOPLE_ON_FAN = 5;

const entry = (action: MascotAction, available = true, index = 0): MascotEntry => ({ action, index, available });

/** A pill's fan, in arc order — the first entry sits counter-clockwise. Empty for a pill that has none. */
export function mascotFan(pillId: string, c: MascotContext): MascotEntry[] {
  if (pillId === MASCOT_MUSIC) {
    return [
      entry("volumeDown", c.hasVolume),
      entry("previousTrack", c.hasTrack),
      entry("seekBack", c.hasTrack),
      // Always there: with nothing loaded it asks the last player to start.
      entry("playPause"),
      entry("seekForward", c.hasTrack),
      entry("nextTrack", c.hasTrack),
      entry("volumeUp", c.hasVolume),
    ];
  }
  if (MASCOT_MESSAGE_SERVICES.includes(pillId)) {
    const out: MascotEntry[] = [];
    if (c.composes) {
      const reachable = c.presence !== "offline";
      out.push(entry("newMessage", reachable));
      for (let k = 0; k < Math.min(Math.max(c.people, 0), MASCOT_PEOPLE_ON_FAN); k++) {
        out.push(entry("person", reachable, k));
      }
    }
    out.push(entry("openInbox"));
    out.push(pillId === MASCOT_WHATSAPP && c.needsQR
      ? entry("showQR")
      : entry("reconnect", c.presence === "offline"));
    return out;
  }
  if (pillId === MASCOT_NOTIFICATIONS) {
    return [entry("openInbox"), entry("markAllRead", c.unread > 0)];
  }
  return [];
}

/** One press of the system's own volume keys, as the Mac counts them: a sixteenth. */
export const MASCOT_VOLUME_STEPS = 16;

/** `level` moved by `steps` presses, on that grid, so a level between two notches lands on one. */
export function mascotVolume(level: number, steps: number): number {
  const notch = Math.round(Math.min(Math.max(level, 0), 1) * MASCOT_VOLUME_STEPS);
  return Math.min(Math.max(notch + steps, 0), MASCOT_VOLUME_STEPS) / MASCOT_VOLUME_STEPS;
}

/** The distances the Mac has a numbered dial for. */
const DIAL_SECONDS: ReadonlySet<number> = new Set([5, 10, 15, 30, 45, 60, 75, 90]);

/** The dial for a skip of `seconds`: numbered when there is one, plain otherwise. */
export function mascotSeekSymbol(seconds: number, forward: boolean): string {
  const base = forward ? "goforward" : "gobackward";
  return DIAL_SECONDS.has(seconds) ? `${base}.${seconds}` : base;
}
