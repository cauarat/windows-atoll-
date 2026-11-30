// Tells the app ring's controller (src-tauri/src/app_ring/controller.rs) what
// the island knows that the ring shows: which pills are switched on and how
// each is doing, what is playing, what is waiting.
//
// The island stays the one owner of all of it. The ring is told, never asks,
// and is told only when something it shows has changed — the island's state
// changes far more often than that, with every tick of a track's clock.

import { Bridge } from "../core/bridge";
import { mascotSlots } from "../core/appRing/mascots";
import type { RingPills } from "../core/appRing/protocol";
import { t } from "../core/i18n";
import { INTEGRATION_AGENTS, State } from "../core/state";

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
  const now = JSON.stringify(describe());
  if (now === said) return;
  said = now;
  void Bridge.ringPills(JSON.parse(now) as RingPills);
}

export function startRingPills() {
  State.subscribe(publish);
  publish();
}
