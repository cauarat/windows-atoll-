// The welcome's sign-ins, for real: what Rust's clients say about WhatsApp, Ato
// and Mattermost, and what they are asked to do — `OnboardingServices.goLive`
// on the Mac. The screen itself is connect.ts.

import { Bridge, onOwnEvent, type ConnectionStatus } from "../core/bridge";
import { t } from "../core/i18n";
import { MATTERMOST_SERVER } from "../core/state";
import type { Connection, Service, Services, SignIn } from "./connect";

/** Where each field is kept, in the order they are written. */
const KEYS: Record<"ato" | "mattermost", [key: string, field: keyof SignIn][]> = {
  ato: [["ato-email", "login"], ["ato-password", "password"]],
  mattermost: [["mattermost-url", "url"], ["mattermost-login", "login"], ["mattermost-password", "password"]],
};

/**
 * Failures that are nobody having signed in yet: a row still to be pressed, not
 * one that went wrong. WhatsApp's sends people to Settings for the very code
 * this screen shows.
 */
const NOT_YET = ["Scan the QR code in Settings to connect WhatsApp.", "Add your Actuar email and password"];

const said: Partial<Record<Service, ConnectionStatus>> = {};
/** WhatsApp Web is being asked for a code, and the last one it gave. */
let linking = false;
let code: string | null = null;
let listener: (() => void) | null = null;

function hear(status: ConnectionStatus) {
  said[status.source] = status;
  if (status.source === "whatsapp" && status.state === "connected") {
    linking = false;
    code = null;
  }
}

/** Says it from here, ahead of the client: it was just asked. */
function say(source: Service, state: ConnectionStatus["state"], detail: string | null = null) {
  hear({ source, state, detail });
  listener?.();
}

function status(of: Service): Connection {
  const { state, detail } = said[of] ?? { state: "disconnected", detail: null };
  const notYet = state === "failed" && detail !== null && NOT_YET.includes(detail);
  if (state === "connected") return { state, name: detail ?? undefined };
  if (state === "failed" && !notYet) return { state, reason: detail ? t(detail) : t("Connection failed") };
  if (of === "whatsapp" && linking) return code ? { state: "needsQR", qr: code } : { state: "connecting" };
  return { state: state === "connecting" ? state : "disconnected" };
}

async function signIn(to: "ato" | "mattermost", as: SignIn) {
  say(to, "connecting");
  try {
    // Written before the client is woken, or it tries the old ones first.
    for (const [key, field] of KEYS[to]) await Bridge.secretSet(key, as[field].trim());
    await (to === "ato" ? Bridge.atoSignIn() : Bridge.mattermostSignIn());
  } catch (err) {
    say(to, "failed", t("Could not sign in: %@", String(err)));
  }
}

const live: Services = {
  server: MATTERMOST_SERVER,
  status,
  signIn: (to, as) => void signIn(to, as),
  link() {
    linking = true;
    code = null;
    // A failure from the last try is not this one's.
    if (said.whatsapp?.state === "failed") say("whatsapp", "connecting");
    else listener?.();
    Bridge.whatsappLink().catch((err: unknown) => say("whatsapp", "failed", String(err)));
  },
  stopLinking() {
    if (!linking) return;
    linking = false;
    code = null;
    if (said.whatsapp?.state !== "connected") say("whatsapp", "disconnected");
    void Bridge.whatsappStopLinking();
  },
  onChange(run) { listener = run; },
};

let following: Promise<unknown> | null = null;

/** Rust's sign-ins, with where each stands now. Asked again by every welcome. */
export async function liveServices(): Promise<Services> {
  following ??= Promise.all([
    onOwnEvent<ConnectionStatus>("message-status", (now) => {
      hear(now);
      listener?.();
    }),
    onOwnEvent<string | null>("whatsapp-code", (image) => {
      if (!linking) return;
      code = image;
      listener?.();
    }),
  ]);
  await following;
  linking = false;
  code = null;
  const [standing, server] = await Promise.all([Bridge.messageStanding(), Bridge.mattermostServer()]);
  standing?.forEach(hear);
  live.server = server || MATTERMOST_SERVER;
  return live;
}
