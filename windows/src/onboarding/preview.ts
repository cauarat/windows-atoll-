// Made-up sign-ins for the welcome's messages screen: nothing leaves the page.
// What a preview or a screenshot shows in place of Rust.

import { MATTERMOST_SERVER } from "../core/state";
import type { Connection, Service, Services } from "./connect";

export interface PreviewServices extends Services {
  /** Puts a service in a state, as if its client had reported it. */
  set(of: Service, to: Connection): void;
  /** What the next sign-in answers: null for a welcome, or the reason it is refused. */
  answer: Partial<Record<Service, string>>;
  /** The code to show, as a picture. */
  code: string;
  /** Who the sign-ins say it is. */
  who: Partial<Record<Service, string>>;
}

export function previewServices(): PreviewServices {
  const state: Record<Service, Connection> = {
    whatsapp: { state: "disconnected" }, ato: { state: "disconnected" }, mattermost: { state: "disconnected" },
  };
  let listener: (() => void) | null = null;
  const timers: Partial<Record<Service, number>> = {};
  const later = (of: Service, ms: number, to: () => Connection) => {
    window.clearTimeout(timers[of]);
    timers[of] = window.setTimeout(() => it.set(of, to()), ms);
  };
  const it: PreviewServices = {
    answer: {}, who: {}, code: "", server: MATTERMOST_SERVER,
    set(of, to) {
      window.clearTimeout(timers[of]);
      state[of] = to;
      listener?.();
    },
    status: (of) => state[of],
    signIn(to) {
      it.set(to, { state: "connecting" });
      later(to, 1500, () => it.answer[to]
        ? { state: "failed", reason: it.answer[to] } : { state: "connected", name: it.who[to] });
    },
    link() {
      it.set("whatsapp", { state: "connecting" });
      later("whatsapp", 1300, () => ({ state: "needsQR", qr: it.code }));
    },
    stopLinking: () => it.set("whatsapp", { state: "disconnected" }),
    onChange(run) { listener = run; },
  };
  return it;
}
