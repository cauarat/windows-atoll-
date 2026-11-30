// Tells the app ring's controller (src-tauri/src/app_ring/controller.rs) what
// the island knows that the ring shows: which pills are switched on and how
// each is doing, what is playing, what is waiting.
//
// The island stays the one owner of all of it. The ring is told, never asks,
// and is told only when something it shows has changed — the island's state
// changes far more often than that, with every tick of a track's clock.

import { Bridge, onEvent } from "../core/bridge";
import { mascotSlots } from "../core/appRing/mascots";
import type { RingPerson, RingPills } from "../core/appRing/protocol";
import { PEOPLE_ON_FAN, initials } from "../core/compose";
import { t } from "../core/i18n";
import { INTEGRATION_AGENTS, SOURCE_COLOR, State, sourceForPill } from "../core/state";
import { Composer } from "./composer";

/** The people each message service's fan would show: who was last written with. */
function people(pills: readonly string[]): Record<string, RingPerson[]> {
  const out: Record<string, RingPerson[]> = {};
  for (const pill of pills) {
    const source = sourceForPill(pill);
    if (!source || !Composer.supports(source)) continue;
    out[pill] = Composer.cachedRecents(source).slice(0, PEOPLE_ON_FAN).map((person) => ({
      id: person.id,
      name: person.name,
      initials: initials(person.name),
      avatar: Composer.avatarFor(person),
      accent: SOURCE_COLOR[source],
    }));
  }
  return out;
}

function describe(): RingPills {
  const on = mascotSlots(INTEGRATION_AGENTS.map((p) => p.id), new Set(State.settings.activeIntegrations));
  const pills = on.map((id) => {
    const listed = INTEGRATION_AGENTS.find((p) => p.id === id)!;
    const task = State.tasks.find((x) => x.id === id) ?? listed;
    return {
      id,
      title: t(listed.name),
      color: task.color,
      state: task.state,
      presence: State.presenceOf(id),
      emote: task.emote ?? null,
      miniEye: task.miniEye ?? null,
    };
  });
  const media = State.media;
  return {
    pills,
    atoConnection: State.messageStatus.ato?.state ?? null,
    music: {
      hasTrack: media.hasTrack,
      playing: media.isPlaying,
      title: media.title || null,
      artist: media.artist || null,
      artwork: media.artwork || null,
      skipBack: State.settings.skipBackSeconds,
      skipForward: State.settings.skipForwardSeconds,
    },
    whatsappNeedsQR: whatsappNeedsQR(),
    unread: State.unreadMessages.length,
    people: people(on),
  };
}

/**
 * WhatsApp waiting for its code has no state of its own here: whatsapp.rs
 * reports it as a failure whose sentence says to scan.
 */
function whatsappNeedsQR(): boolean {
  const status = State.messageStatus.whatsapp;
  return status?.state === "failed" && (status.detail ?? "").startsWith("Scan the QR code");
}

let said = "";

function publish() {
  const pills = describe();
  // Compared without the pictures: the island's state changes with every
  // tick of a track's clock, and a face is too long to spell out each time
  // only to find it is the same face.
  const now = JSON.stringify(pills, (key, value) => (key === "avatar" ? value != null : value));
  if (now === said) return;
  said = now;
  void Bridge.ringPills(pills);
}

export function startRingPills() {
  State.subscribe(publish);
  publish();
  // The pointer arrived on a service's mascot: its people are asked for now,
  // if what is known is old, so they are there when its fan opens. Only for
  // a service that is connected: a mascot that is asleep is asked nothing.
  void onEvent<string>("ring-warm", (pill) => {
    const source = sourceForPill(pill);
    if (source && State.presenceOf(pill) === "awake") Composer.refreshRecentsIfStale(source);
  });
}
