// Keeps `State.pillPresence` in step with what each pill is doing — the twin
// of NotchBuddy/Sources/App/PillPresenceWatcher.swift.
//
// It hears the state change (something started or stopped playing, a service
// connected or dropped, a pill was switched on or off) and applies
// core/pillPresence.ts. The one thing it ever schedules is the few seconds a
// mascot is given before it falls asleep.

import { PILL_FOR_SOURCE, State } from "../core/state";
import {
  MESSAGE_SERVICE_PILLS, MUSIC_PILL, NOTIFICATIONS_PILL, linkFor, presenceDelay, presenceOf,
  type PillLink, type PillPresence, type PresenceInputs,
} from "../core/pillPresence";

const WATCHED = [MUSIC_PILL, NOTIFICATIONS_PILL, ...MESSAGE_SERVICE_PILLS];

/** The rule's last answer per pill: what is true, where `State.pillPresence` is what is shown. */
const raw: Record<string, PillPresence> = {};
/** Mascots on their way to sleep. */
const falling = new Map<string, number>();

function inputs(): PresenceInputs {
  const links: Record<string, PillLink | undefined> = {};
  for (const [source, pill] of Object.entries(PILL_FOR_SOURCE)) {
    links[pill] = linkFor(State.messageStatus[source]?.state);
  }
  return {
    musicPlaying: State.media.isPlaying,
    links,
    active: new Set(State.settings.activeIntegrations),
  };
}

function stopFalling(id: string) {
  const timer = falling.get(id);
  if (timer != null) window.clearTimeout(timer);
  falling.delete(id);
}

/** Puts `next` on screen, at once or after the grace. True when the screen changed. */
function show(id: string, next: PillPresence): boolean {
  const shown = State.presenceOf(id);
  if (next === shown) {
    stopFalling(id);
    return false;
  }
  const delay = presenceDelay(shown, next);
  if (delay <= 0) {
    stopFalling(id);
    State.pillPresence[id] = next;
    return true;
  }
  // Already on its way down: the wait is not started over, or a service that
  // keeps retrying would keep its mascot up for ever. What it turns into is
  // read when the wait ends.
  if (falling.has(id)) return false;
  falling.set(id, window.setTimeout(() => {
    falling.delete(id);
    const now = raw[id] ?? "awake";
    if (now === State.presenceOf(id)) return;
    State.pillPresence[id] = now;
    State.notify();
  }, delay * 1000));
  return false;
}

let busy = false;

function recompute() {
  // `State.notify()` below comes back here; once is enough.
  if (busy) return;
  busy = true;
  const now = inputs();
  let changed = false;
  for (const id of WATCHED) {
    const next = presenceOf(id, now, raw[id] ?? "awake");
    raw[id] = next;
    if (show(id, next)) changed = true;
  }
  busy = false;
  if (changed) State.notify();
}

export function startPillPresence() {
  State.subscribe(recompute);
  recompute();
}
