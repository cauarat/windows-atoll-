// Dev harness: the app ring's page (src/appRing/ring.ts), fed what the
// controller would feed it. Not part of the app bundle.
//
//   /dev/app-ring-preview.html                 the mascots at rest, one aimed at
//   /dev/app-ring-preview.html?case=music      Now Playing's fan, a button in focus
//   /dev/app-ring-preview.html?case=people     Mattermost's fan: "New message…" and faces
//   /dev/app-ring-preview.html?case=asleep     every service disconnected
//   /dev/app-ring-preview.html?case=notchy     the Notchy slot's fan
//   /dev/app-ring-preview.html?case=clipboard  the Clipboard slot's fan: the manager, then the Memory's phrases
//   /dev/app-ring-preview.html?case=filter     "ca" typed
//   /dev/app-ring-preview.html?case=windows    an app's windows as cards with no picture, the numbers on the icons
//   /dev/app-ring-preview.html?case=thumbnails the same windows as pictures
//   /dev/app-ring-preview.html?case=column     fourteen windows: the column scrolled
//   …&look=outline  &theme=light  &frames=40  &menu=1
//
// A hidden browser pane runs no animation frames, so the ring is stepped by
// hand, at twenty frames a second, `frames` times (default 40: settled).
// `window.__ring` steps it further.

import "../src/style.css";
import { APP_RING } from "../src/core/appRing/catalog";
import { RADIAL_ACTION_DEFAULTS, RADIAL_ACTION_ICON, RADIAL_ACTION_TITLE } from "../src/core/appRing/actions";
import {
  MASCOT_ACTION_ICON, MASCOT_ACTION_TITLE, MASCOT_CONTEXT, mascotFan, mascotItemId, mascotSeekSymbol,
} from "../src/core/appRing/mascots";
import type { RingFanItem, RingPills, RingSlot, RingSnapshot, RingWindowLayout } from "../src/core/appRing/protocol";
import { AppRingGeometry } from "../src/core/appRing/geometry";
import { RING_WINDOWS } from "../src/core/appRing/windows";
import type { PillPresence } from "../src/core/pillPresence";
import { State } from "../src/core/state";
import { AppRingView } from "../src/appRing/ring";
import { RingMenu } from "../src/appRing/menu";

const query = new URLSearchParams(location.search);
const which = query.get("case") ?? "mascots";
const look = query.get("look") === "outline" ? "outline" : "glass";
const dark = query.get("theme") !== "light";
const frames = Number(query.get("frames") ?? 40);
document.body.classList.toggle("light", !dark);

// The characters the owner's pills wear on the Mac (site/data.ts), so the
// tiles here are the tiles there.
State.settings.pillCharacters = {
  integration_mattermost: "beret:sleepy:fluffy:beanie.-.snowyPines.-",
  integration_whatsapp: "crown:glossy:boxy:antlers.jolly.-.snowfall",
  integration_music: "sprout:sleepy:heart:topHat.treeGlasses.-.-",
  integration_ato: "catEars:dot:pointy:holly.-.gingerbread.lights",
};

/** A stand-in for an app's icon: a rounded tile in a colour, with a letter. */
function tile(letter: string, color: string): string {
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 96 96">`
    + `<rect x="8" y="8" width="80" height="80" rx="19" fill="${color}"/>`
    + `<text x="48" y="62" font-family="system-ui" font-size="40" font-weight="700" text-anchor="middle" fill="#fff">${letter}</text>`
    + `</svg>`;
  return `data:image/svg+xml,${encodeURIComponent(svg)}`;
}

const windowed = ["windows", "thumbnails", "column"].includes(which);
/** A number on every open app, as the windows cases have them. */
let open = 0;
const app = (id: string, title: string, color: string, running = false, frontmost = false): RingSlot => ({
  id, kind: "app", title, icon: tile(title[0], color), running, frontmost, count: 0, pill: null, dimmed: false,
  badge: windowed && running ? String((open++ % 4) + 1) : null,
  notification: windowed && (id === "matter" || id === "claude") ? (id === "matter" ? "11" : "•") : null,
});
const mascot = (pill: string, title: string): RingSlot => ({
  id: mascotItemId(pill), kind: "mascot", title, icon: null, running: false, frontmost: false, count: 0, pill, dimmed: false,
  badge: null, notification: null,
});

const START: RingSlot[] = [
  app("files", "Explorer", "#2F8BE6", true),
  app("voice", "Voice Memos", "#2B63B8", true),
  app("launch", "Launchpad", "#3A3B40"),
  app("safari", "Safari", "#1E9BF0", true),
  app("chrome", "Chrome", "#E2543E", true),
  app("claude", "Claude", "#D97757", true, true),
  app("wave", "Waveform", "#2A2B30", true),
  app("orbit", "Orbit", "#1B1C20"),
];
const MIDDLE: RingSlot[] = [
  app("flow", "Flow", "#26272B", true),
  app("grid", "Grid", "#34353A", true),
  app("matter", "Mattermost", "#1E325C", true),
];
const END: RingSlot[] = [
  mascot("integration_whatsapp", "WhatsApp"),
  mascot("integration_ato", "Ato"),
  mascot("integration_mattermost", "Mattermost"),
  mascot("integration_music", "Tocando agora"),
  { id: "clipboard", kind: "clipboard", title: "Área de transferência", icon: null, running: false, frontmost: false, count: 0, pill: null, dimmed: false, badge: null, notification: null },
  { id: "notchy", kind: "notchy", title: "Notchy", icon: tile("N", "#F0A070"), running: false, frontmost: false, count: 0, pill: null, dimmed: false, badge: null, notification: null },
  { id: "trash", kind: "trash", title: "Lixo", icon: tile("T", "#4A4B50"), running: false, frontmost: false, count: 0, pill: null, dimmed: false, badge: null, notification: null },
];

function compose(): (RingSlot | null)[] {
  const total = START.length + MIDDLE.length + END.length;
  const tier = APP_RING.tiers.find((t) => t >= total) ?? APP_RING.maxSlots;
  const slots: (RingSlot | null)[] = Array.from({ length: tier }, () => null);
  START.forEach((s, k) => { slots[k] = s; });
  END.forEach((s, k) => { slots[tier - END.length + k] = s; });
  MIDDLE.forEach((s, k) => { slots[START.length + k] = s; });
  return slots;
}

const slots = compose();
const slotOf = (id: string) => slots.findIndex((s) => s?.id === id);

const asleep = which === "asleep";
const presence = (pill: string): PillPresence =>
  pill === "integration_whatsapp" || asleep ? (pill === "integration_music" ? "asleep" : "offline") : "awake";

const pills: Pick<RingPills, "pills" | "atoConnection"> = {
  pills: [
    { id: "integration_music", title: "integration_music", color: "#FA2D48", state: "idle", presence: asleep ? "asleep" : "awake", emote: null, miniEye: null },
    { id: "integration_mattermost", title: "integration_mattermost", color: "#1B6FF3", state: "idle", presence: presence("integration_mattermost"), emote: null, miniEye: null },
    { id: "integration_ato", title: "integration_ato", color: "#1B2FEB", state: "idle", presence: presence("integration_ato"), emote: null, miniEye: null },
    { id: "integration_whatsapp", title: "integration_whatsapp", color: "#25D366", state: "idle", presence: "offline", emote: null, miniEye: null },
  ],
  atoConnection: asleep ? "disconnected" : "connected",
};

const button = (id: string, title: string, symbol: string, available = true): RingFanItem =>
  ({ id, title, translatable: true, symbol, icon: null, available, initials: null, accent: null, window: null });
const person = (k: number, name: string, initials: string): RingFanItem =>
  ({ id: `person:${k}`, title: name, translatable: false, symbol: null, icon: null, available: true, initials, accent: "#1B6FF3", window: null });

/** A window drawn in a few strokes: a title bar and lines of text, in one of a few colours. */
function fakeWindow(k: number): string {
  const hues = [210, 30, 130, 280, 0, 180];
  const hue = hues[k % hues.length];
  const lines = [0.8, 0.66, 0.74, 0.5, 0.7, 0.4].map((w, i) =>
    `<rect x="12" y="${52 + i * 14}" width="${w * 200}" height="6" rx="3" fill="#8c8c8c"/>`).join("");
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 232 150" width="232" height="150">`
    + `<rect width="232" height="150" fill="hsl(${hue} 40% 96%)"/><rect width="232" height="18" fill="#dbdbdb"/>`
    + `<circle cx="11" cy="9" r="4" fill="#ff5f57"/><circle cx="22" cy="9" r="4" fill="#febc2e"/><circle cx="33" cy="9" r="4" fill="#28c840"/>`
    + `<rect x="12" y="30" width="116" height="12" rx="3" fill="hsl(${hue} 60% 55%)"/>${lines}</svg>`;
  return `data:image/svg+xml,${encodeURIComponent(svg)}`;
}

const TITLES = ["Quarterly report — draft", "Inbox (12)", "Design review", "notchy — main.swift", "Flight to Lisbon",
  "Recipes", "Untitled", "Budget 2027.xlsx", "Notes from the call", "Release checklist", "Photos — Summer",
  "Terminal — pwsh", "Invoice #4411", "Calendar"];

function windowsFan(count: number, pictures: boolean): RingFanItem[] {
  return TITLES.slice(0, count).map((title, k) => ({
    id: `w${k}`, title, translatable: false, symbol: null, icon: null, available: true, initials: null, accent: null,
    window: { minimized: k === count - 1, preview: pictures && k !== count - 1 ? fakeWindow(k) : null },
  }));
}

// Where the controller would put them (app_ring/windows.rs), worked out the
// same way here: the page is only ever told the result.
function windowLayout(slot: number, count: number): RingWindowLayout {
  const g = new AppRingGeometry(slots.length);
  const W = RING_WINDOWS;
  const anchor = g.angleOfSlot(slot);
  const rows = Math.min(count, W.columnCardsMax);
  const height = rows * W.cardHeight + (rows - 1) * W.cardGap;
  const right = Math.sin(anchor) >= -0.05;
  const x = right ? g.outer + W.columnGap : -g.outer - W.columnGap - W.cardWidth;
  const y = -g.radius * Math.cos(anchor) - height / 2;
  return { frame: { x, y, width: W.cardWidth, height }, rows, onRight: right, scroll: count > rows ? 2 : 0 };
}

const snapshot: RingSnapshot = {
  seq: 1,
  slots,
  endCount: END.length,
  center: { x: window.innerWidth / 2, y: window.innerHeight / 2 },
  look,
  dark,
  accent: null,
  reduceMotion: false,
  target: slotOf(mascotItemId("integration_music")),
  fan: null,
  filter: "",
  hint: "",
  detail: { text: "Gymnopédie No. 1 — Erik Satie", translatable: false },
  artwork: null,
};

switch (which) {
  case "music":
    snapshot.fan = { slot: snapshot.target!, items: musicFan(), target: Number(query.get("target") ?? 3), layout: null };
    snapshot.artwork = tile("♪", "#7B4A2E");
    break;
  case "people":
    snapshot.target = slotOf(mascotItemId("integration_mattermost"));
    snapshot.fan = { slot: snapshot.target, items: peopleFan(), target: Number(query.get("target") ?? 1), layout: null };
    snapshot.detail = null;
    break;
  case "asleep":
    snapshot.target = slotOf(mascotItemId("integration_mattermost"));
    snapshot.detail = { text: "Not connected.", translatable: true };
    break;
  case "notchy":
    snapshot.target = slotOf("notchy");
    snapshot.fan = {
      slot: snapshot.target,
      items: RADIAL_ACTION_DEFAULTS.map((a) => button(a, RADIAL_ACTION_TITLE[a], RADIAL_ACTION_ICON[a], a !== "nextTrack")),
      target: 1,
      layout: null,
    };
    snapshot.detail = null;
    break;
  case "clipboard":
    snapshot.target = slotOf("clipboard");
    snapshot.fan = {
      slot: snapshot.target,
      items: [
        button("clipboard", "Clipboard Manager", "doc.on.clipboard", true),
        ...["Bom dia! Tudo bem? Em que posso ajudar?", "Olá! Seu acesso à Catraca & Sistema está disponível.", "Obrigado pelo contato, tenha um ótimo dia!"]
          .map((text, k) => ({ ...button(`phrase:${k}`, text, "quote.opening", true), translatable: false })),
      ],
      target: Number(query.get("target") ?? 1),
      layout: null,
    };
    snapshot.detail = null;
    break;
  case "filter":
    snapshot.filter = "ca";
    snapshot.target = null;
    snapshot.detail = null;
    snapshot.slots = slots.map((s) => (s ? { ...s, dimmed: !/^c/i.test(s.title) } : s));
    snapshot.hint = "Click to choose";
    break;
  case "windows":
  case "thumbnails":
  case "column": {
    const slot = slotOf("launch");
    const count = which === "column" ? 14 : 3;
    snapshot.slots[slot] = { ...snapshot.slots[slot]!, badge: String(count), running: true };
    snapshot.target = slot;
    snapshot.fan = {
      slot, items: windowsFan(count, which !== "windows"), target: Number(query.get("target") ?? (which === "column" ? 3 : 0)),
      layout: windowLayout(slot, count),
    };
    snapshot.detail = null;
    break;
  }
  default:
    break;
}

const view = new AppRingView(document.getElementById("root")!);
view.setPills(pills);
view.open(snapshot);
for (let i = 0; i < frames; i++) view.frame(1 / 20);

// `&menu=1`: a running app's menu beside the ring, with its row in focus.
if (query.get("menu")) {
  const menu = new RingMenu(document.getElementById("root")!, () => {});
  menu.show({
    x: snapshot.center.x + 150,
    y: snapshot.center.y - 60,
    entries: [
      { id: "open", title: "Show", checked: false, separator: false },
      { id: "hide", title: "Minimize", checked: false, separator: false },
      { id: "quit", title: "Quit", checked: false, separator: false },
      { id: "keep", title: "Keep in Ring", checked: true, separator: true },
      { id: "remove", title: "Remove from Ring", checked: false, separator: false },
      { id: "reveal", title: "Show in File Explorer", checked: false, separator: true },
    ],
  });
  menu.key("down");
  menu.key("down");
}

const measure = document.getElementById("measure")!;
measure.textContent = `${which} · ${look} · ${dark ? "dark" : "light"} · ${frames} frames · ${slots.length} slots`;
(window as unknown as { __ring: unknown }).__ring = {
  view,
  step: (n = 1) => { for (let i = 0; i < n; i++) view.frame(1 / 20); },
  close: () => view.close(true),
};
