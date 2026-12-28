// "Let's connect your messages": WhatsApp, Ato and Mattermost, signed in to from
// the welcome — the twin of NotchBuddy/Sources/App/OnboardingConnect.swift.
//
// Three rows, one open at a time. A row says what it will ask for before anyone
// presses it, and where it stands afterwards; signing in switches the pill on,
// as Settings does. Nothing here is required: Continue works from every state.
//
// The nodes are built once and painted in place, so a status that arrives while
// somebody is typing never takes the field, or what is in it, away.

import { t } from "../core/i18n";
import { MATTERMOST_SERVER } from "../core/state";
import { boxedSymbol } from "../settings/icons";
import { h, clear, svg } from "../views/dom";
import { ICONS } from "../views/icons";
import { atoMark, mattermostMark } from "../views/logos";

export type Service = "whatsapp" | "ato" | "mattermost";

/** Where a service stands — the clients' own states, and the code WhatsApp asks to have scanned. */
export type Connection =
  | { state: "disconnected" }
  | { state: "connecting" }
  | { state: "needsQR"; qr: string }
  | { state: "connected"; name?: string }
  | { state: "failed"; reason: string };

export interface SignIn { url: string; login: string; password: string }

/** What signs in, behind the screen: Rust in the app, made-up answers in a preview. */
export interface Services {
  /** The Mattermost address in force: what its field starts from. */
  server: string;
  status(of: Service): Connection;
  signIn(to: "ato" | "mattermost", as: SignIn): void;
  /** Loads WhatsApp Web out of sight, for the code it shows. */
  link(): void;
  /** The row was closed before the code was scanned: the page can go. */
  stopLinking(): void;
  /** Called on every change of status; one listener, the screen that is up. */
  onChange(run: (() => void) | null): void;
}

export interface ConnectHost {
  services: Services;
  /** The pills that are on. */
  active(): string[];
  /** Switches `id` on. */
  turnOn(id: string): void;
  /** The row that opened, or null once none is: Mochi dresses as it. */
  opened(id: string | null): void;
  /** Somebody is in: Mochi likes it. */
  connected(): void;
}

/** In the order they are offered. */
const SERVICES: Service[] = ["whatsapp", "ato", "mattermost"];
const NAME: Record<Service, string> = { whatsapp: "WhatsApp", ato: "Ato", mattermost: "Mattermost" };
const ASKS: Record<Service, string> = {
  whatsapp: "Scan a code with your phone",
  ato: "The email and password you use on novo.actuar.com",
  mattermost: "The username and password you use on %@",
};
const pillOf = (s: Service) => `integration_${s}`;

// What was typed and which row is open outlive the nodes: picking a language
// rebuilds the screen, and going back and forth should not empty a field.
let open: Service | null = null;
let draft: Record<"ato" | "mattermost", SignIn> = blank();
/** Signed in to from here, and still waiting to hear how it went. */
const asked = new Set<Service>();
function blank(server = MATTERMOST_SERVER) {
  return { ato: { url: "", login: "", password: "" }, mattermost: { url: server, login: "", password: "" } };
}

/** Back to three closed rows and empty fields: a welcome starting over, or over. */
export function resetConnect(row: Service | null = null, server = MATTERMOST_SERVER) {
  open = row;
  draft = blank(server);
  asked.clear();
}

/**
 * The screen is being left. A sign-in goes on without it; a code to scan has
 * nobody to scan it.
 */
export function leaveConnect(services: Services) {
  services.stopLinking();
  if (open === "whatsapp") open = null;
}

/** An address the way a person would say it. */
function hostOf(server: string): string {
  try {
    return new URL(server).host || server;
  } catch {
    return server;
  }
}

/** For a preview: what is typed in a row. */
export function fillConnect(to: "ato" | "mattermost", as: Partial<SignIn>) {
  Object.assign(draft[to], as);
}

interface Row { el: HTMLElement; paint(): void; focus(): void }

export function connectScreen(by: ConnectHost): HTMLElement {
  const last = new Map<Service, Connection["state"]>();
  const rows = new Map<Service, Row>();

  const paint = () => {
    for (const s of SERVICES) {
      const now = by.services.status(s).state;
      const was = last.get(s);
      last.set(s, now);
      // Just signed in: the row has done its job.
      if (now === "connected" && was !== undefined && was !== "connected") {
        if (open === s) setOpen(null);
        by.connected();
      }
    }
    for (const row of rows.values()) row.paint();
  };

  function setOpen(next: Service | null) {
    if (open === "whatsapp" && next !== "whatsapp" && by.services.status("whatsapp").state !== "connected") {
      by.services.stopLinking();
    }
    open = next;
    by.opened(next && pillOf(next));
  }

  const toggle = (s: Service) => {
    if (by.services.status(s).state === "connected") return;
    setOpen(open === s ? null : s);
    if (open === "whatsapp") link();
    paint();
    if (open) rows.get(open)!.focus();
  };

  /** A pill has to be on for its service to run. */
  const turnOn = (s: Service) => {
    if (!by.active().includes(pillOf(s))) by.turnOn(pillOf(s));
  };

  const link = () => {
    turnOn("whatsapp");
    if (by.services.status("whatsapp").state !== "needsQR") by.services.link();
  };

  // ── A row ──────────────────────────────────────────────────────────────────

  function buildRow(s: Service, logo: Node, body: { el: HTMLElement; paint(c: Connection): void; focus(): void }): Row {
    const line = h("span", { class: "ob-svc-line" });
    const action = h("span", { class: "ob-svc-do" });
    const head = h("button", { type: "button", class: "ob-svc-head", onclick: () => toggle(s) },
      h("span", { class: "ob-svc-logo" }, logo),
      h("span", { class: "ob-svc-text" }, h("span", { class: "ob-svc-name", text: NAME[s] }), line),
      action,
    );
    const inner = h("div", { class: "ob-svc-inner" }, body.el);
    const el = h("div", { class: "ob-svc" }, head, h("div", { class: "ob-svc-body" }, inner));
    return {
      el,
      focus: () => body.focus(),
      paint() {
        const c = by.services.status(s);
        const isOpen = open === s;
        el.classList.toggle("open", isOpen);
        el.classList.toggle("done", c.state === "connected");
        head.setAttribute("aria-expanded", String(isOpen));
        inner.toggleAttribute("inert", !isOpen);
        const { text, tone } = says(s, c, isOpen);
        line.textContent = text;
        line.className = `ob-svc-line ${tone}`;
        clear(action);
        if (c.state === "connected") action.append(svg(ICONS.check, 12, { stroke: 3 }));
        else if (isOpen) action.append(svg("M6 15l6-6 6 6", 12, { stroke: 2.6 }));
        else action.append(h("span", { class: "ob-svc-connect", text: t("Connect") }));
        action.className = `ob-svc-do${c.state === "connected" ? " done" : ""}`;
        body.paint(c);
      },
    };
  }

  /** The line under a name: what it will ask for, then where it stands. */
  function says(s: Service, c: Connection, isOpen: boolean): { text: string; tone: string } {
    switch (c.state) {
      case "connected": return { text: c.name ? t("Connected as %@", c.name) : t("Connected"), tone: "good" };
      case "connecting": return { text: s === "whatsapp" ? t("Opening WhatsApp…") : t("Connecting…"), tone: "busy" };
      case "needsQR": return { text: t("Waiting for the QR code to be scanned"), tone: "busy" };
      // Open, the reason is said beside the fields, where it can be put right.
      case "failed": if (!isOpen || s === "whatsapp") return { text: c.reason, tone: "bad" };
    }
    return { text: t(ASKS[s], hostOf(by.services.server)), tone: "" };
  }

  // ── WhatsApp: a code for the phone ─────────────────────────────────────────

  function whatsappBody() {
    const code = h("div", { class: "ob-qr" });
    let shown = "";
    const step = (n: number, text: string) => h("li", {}, h("b", { text: String(n) }), h("span", { text }));
    const el = h("div", { class: "ob-svc-qr" }, code,
      h("div", { class: "ob-svc-how" },
        h("ol", {},
          step(1, t("Open WhatsApp on your phone")),
          step(2, t("Go to Settings › Linked devices")),
          step(3, t("Tap Link a device and point it at this code"))),
        h("p", { text: t("It works like WhatsApp Web: you can unlink it from your phone whenever you want.") })));
    return {
      el,
      focus() {},
      paint(c: Connection) {
        const want = c.state === "needsQR" ? c.qr : c.state;
        if (want === shown) return;
        shown = want;
        clear(code);
        code.classList.toggle("ready", c.state === "needsQR");
        if (c.state === "needsQR") code.append(h("img", { src: c.qr, alt: t("WhatsApp's QR code") }));
        else if (c.state === "failed") code.append(h("button", { type: "button", class: "ob-svc-go", text: t("Try again"), onclick: () => by.services.link() }));
        else code.append(h("i", { class: "ob-spin" }));
      },
    };
  }

  // ── Ato and Mattermost: fields ─────────────────────────────────────────────

  function formBody(s: "ato" | "mattermost") {
    const d = draft[s];
    const field = (key: keyof SignIn, label: string, type: string, auto: string) => h("input", {
      type, class: "ob-svc-field", value: d[key], placeholder: label, "aria-label": label,
      autocomplete: auto, autocapitalize: "off", spellcheck: "false",
      oninput: (e: Event) => { d[key] = (e.target as HTMLInputElement).value; enable(); },
      onkeydown: (e: Event) => {
        const k = e as KeyboardEvent;
        if (k.key !== "Enter" || k.isComposing) return;
        // Enter signs in from here; from anywhere else it is Continue's.
        k.preventDefault();
        k.stopPropagation();
        submit();
      },
    });
    const url = s === "mattermost" ? field("url", t("Server URL  (https://chat.example.com)"), "url", "url") : null;
    const login = field("login", s === "ato" ? t("Email") : t("Username or email"), s === "ato" ? "email" : "text", "username");
    const password = field("password", t("Password"), "password", "current-password");
    const inputs = [url, login, password].filter((x): x is HTMLInputElement => x !== null);
    const note = h("p", { class: "ob-svc-note" });
    const go = h("button", { type: "button", class: "ob-svc-go", onclick: () => submit() });
    let busy = false;
    const ready = () => !busy && inputs.every((i) => i.value.trim() !== "");
    const enable = () => { go.disabled = !ready(); };
    const submit = () => {
      if (!ready()) { inputs.find((i) => i.value.trim() === "")?.focus(); return; }
      turnOn(s);
      asked.add(s);
      by.services.signIn(s, { ...d });
      paint();
    };
    const el = h("div", { class: "ob-svc-form" }, url,
      h("div", { class: "ob-svc-pair" }, login, password),
      h("div", { class: "ob-svc-end" }, note, go));
    return {
      el,
      focus: () => (inputs.find((i) => i.value.trim() === "") ?? login).focus({ preventScroll: true }),
      paint(c: Connection) {
        // Only the try that was asked for: a client that goes on trying by
        // itself must not take the fields from whoever is putting them right,
        // nor the reason from under them.
        busy = c.state === "connecting" && asked.has(s);
        for (const i of inputs) i.disabled = busy;
        const failed = c.state === "failed";
        if (failed || busy || c.state !== "connecting" || note.textContent === "") {
          note.textContent = failed ? c.reason : t("The password stays on this computer, in the system's vault.");
          note.classList.toggle("bad", failed);
        }
        if (c.state === "connected") {
          // In the vault by now, and of no more use here.
          asked.delete(s);
          d.password = password.value = "";
        }
        // Refused: most likely the password, so that is where to type.
        if (failed && asked.delete(s) && open === s) password.focus({ preventScroll: true });
        clear(go);
        if (busy) go.append(h("i", { class: "ob-spin small" }), t("Signing in…"));
        else go.append(t("Sign in"));
        go.classList.toggle("busy", busy);
        enable();
      },
    };
  }

  const whatsappLogo = h("span", { class: "ob-svc-wa" }, boxedSymbol("phone.bubble.fill", 18));
  rows.set("whatsapp", buildRow("whatsapp", whatsappLogo, whatsappBody()));
  rows.set("ato", buildRow("ato", atoMark(24), formBody("ato")));
  rows.set("mattermost", buildRow("mattermost", mattermostMark(21), formBody("mattermost")));

  by.services.onChange(paint);
  by.opened(open && pillOf(open));
  paint();
  return h("div", { class: "ob-svcs" }, ...SERVICES.map((s) => rows.get(s)!.el));
}
