// Whether a pill's mascot is awake — the twin of NotchBuddy/Sources/App/PillPresence.swift.
//
// A mascot nobody is using sleeps: Now Playing with nothing playing, a message
// service that cannot be reached, the Notifications queue when nothing feeds
// it. It never touches a pill's own state; sleeping is only how an *idle* pill
// is drawn.
//
// Pure, so tests/pill-presence-parity.ts can hold it to the Swift answers in
// tests/fixtures/pill-presence.tsv, row for row.

import type { BotStateName } from "./layout";

export type PillPresence = "awake" | "asleep" | "offline";

/** A service's connection, as far as its mascot cares. `down`: disconnected or failed. */
export type PillLink = "connected" | "connecting" | "down";

export const PRESENCES: readonly PillPresence[] = ["awake", "asleep", "offline"];

export const MUSIC_PILL = "integration_music";
export const NOTIFICATIONS_PILL = "integration_notifications";
export const MESSAGE_SERVICE_PILLS: readonly string[] = [
  "integration_mattermost", "integration_ato", "integration_whatsapp",
];

/**
 * Seconds a mascot stays up after its reason to be awake goes away: a track
 * change is a moment of nothing playing, and a socket that drops usually comes
 * back within a second or two.
 */
export const SLEEP_GRACE = 3;

/** How far a disconnected mascot's body goes towards grey. */
export const OFFLINE_FADE = 0.55;
export const OFFLINE_GREY = "#6B7079";

export interface PresenceInputs {
  musicPlaying: boolean;
  /** Pill id → its service's connection. A message pill with no entry has none at all. */
  links: Readonly<Record<string, PillLink | undefined>>;
  /** The pills that are switched on. */
  active: ReadonlySet<string>;
}

/**
 * `previous` is what this rule answered last time for the same pill: a service
 * that is reconnecting stays as it was, because the clients alternate "failed"
 * and "connecting" while they back off.
 */
export function presenceOf(pillId: string, inputs: PresenceInputs, previous: PillPresence): PillPresence {
  if (pillId === MUSIC_PILL) return inputs.musicPlaying ? "awake" : "asleep";
  if (MESSAGE_SERVICE_PILLS.includes(pillId)) {
    switch (inputs.links[pillId] ?? "down") {
      case "connected": return "awake";
      case "connecting": return previous === "awake" ? "awake" : "offline";
      case "down": return "offline";
    }
  }
  if (pillId === NOTIFICATIONS_PILL) {
    // Everyone's queue: awake while any service that feeds it is.
    const feeding = MESSAGE_SERVICE_PILLS.filter((id) => inputs.active.has(id));
    if (feeding.some((id) => inputs.links[id] === "connected")) return "awake";
    if (feeding.some((id) => inputs.links[id] === "connecting")) return previous === "awake" ? "awake" : "asleep";
    return "asleep";
  }
  // Agent sessions, the timer's, the site's and the water's mascots: their
  // state already says everything.
  return "awake";
}

/** A pill with something to say — a message waiting, an error — says it, connected or not. */
export function sleeps(ownIsIdle: boolean, presence: PillPresence): boolean {
  return ownIsIdle && presence !== "awake";
}

/** What a mascot shows for its pill's state: asleep only when it had nothing to say. */
export function shownState(state: BotStateName, presence: PillPresence): BotStateName {
  return sleeps(state === "idle", presence) ? "sleeping" : state;
}

/** Seconds to wait before showing `raw`. Only falling asleep waits. */
export function presenceDelay(shown: PillPresence, raw: PillPresence): number {
  return shown === "awake" && raw !== "awake" ? SLEEP_GRACE : 0;
}

function rgb(hex: string): [number, number, number] | null {
  const h = hex.startsWith("#") ? hex.slice(1) : hex;
  if (!/^[0-9a-fA-F]{6}$/.test(h)) return null;
  const v = parseInt(h, 16);
  return [(v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff];
}

/**
 * The body colour a pill's mascot wears: its own, faded towards grey while it
 * is disconnected. Asleep keeps the colour — closed eyes and "z"s say that.
 */
export function bodyHex(brand: string, presence: PillPresence): string {
  if (presence !== "offline") return brand;
  const from = rgb(brand);
  const to = rgb(OFFLINE_GREY);
  if (!from || !to) return brand;
  const mix = (a: number, b: number) => Math.round(a + (b - a) * OFFLINE_FADE);
  const hex = (n: number) => n.toString(16).toUpperCase().padStart(2, "0");
  return `#${hex(mix(from[0], to[0]))}${hex(mix(from[1], to[1]))}${hex(mix(from[2], to[2]))}`;
}

/** A source's reported connection as a link. Windows reports a QR code still to scan as "failed". */
export function linkFor(state: string | undefined): PillLink | undefined {
  switch (state) {
    case undefined: return undefined;
    case "connected": return "connected";
    case "connecting": return "connecting";
    default: return "down";
  }
}
