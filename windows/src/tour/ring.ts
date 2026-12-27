// The ring around the pointer, on the island's own page. In the app it is a
// window of its own, which opens where the real mouse is and offers what is
// really on this computer; here the same view draws it, with made-up apps,
// people and phrases, under the walkthrough's hand.

import "../appRing/appRing.css";
import { AppRingView } from "../appRing/ring";
import type { Point } from "../core/anchor";
import { APP_RING } from "../core/appRing/catalog";
import { AppRingGeometry, clampCenter, type Size, type Vec } from "../core/appRing/geometry";
import { MASCOT_ACTION_ICON, MASCOT_ACTION_TITLE, MASCOT_CONTEXT, mascotFan, mascotItemId } from "../core/appRing/mascots";
import type { RingFanItem, RingPatch, RingPill, RingSlot, RingSnapshot } from "../core/appRing/protocol";
import { initials, type ComposeRecipient } from "../core/compose";
import { t } from "../core/i18n";
import { reducedMotion } from "../core/motion";
import { Sound } from "../core/sound";
import { State } from "../core/state";
import { h } from "../views/dom";
import { PEOPLE, phrases } from "./samples";

const ATO = "integration_ato";
const COLOURS: Record<string, string> = {
  integration_music: "#FA2D48", integration_mattermost: "#1B6FF3", integration_ato: "#1B2FEB", integration_whatsapp: "#25D366",
};

const NOTHING = {
  count: 0, dimmed: false, badge: null, notification: null, running: false, frontmost: false, pill: null, icon: null,
} as const;

const tile = (letter: string, colour: string) => `data:image/svg+xml,${encodeURIComponent(
  `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 96 96"><rect x="8" y="8" width="80" height="80" rx="19" fill="${colour}"/>`
  + `<text x="48" y="62" font-family="system-ui" font-size="40" font-weight="700" text-anchor="middle" fill="#fff">${letter}</text></svg>`)}`;

function madeUpSlots(): { slots: (RingSlot | null)[]; endCount: number } {
  const app = (id: string, title: string, colour: string, running = false, frontmost = false): RingSlot =>
    ({ ...NOTHING, id, kind: "app", title, icon: tile(title[0] ?? "", colour), running, frontmost });
  const mascot = (pill: string, title: string): RingSlot =>
    ({ ...NOTHING, id: mascotItemId(pill), kind: "mascot", title, pill });
  const start = [
    app("tour-files", t("Files"), "#2F8BE6", true), app("tour-browser", t("Browser"), "#1E9BF0", true, true),
    app("tour-calendar", t("Calendar"), "#E2543E"), app("tour-notes", t("Notes"), "#D9A527", true),
    app("tour-mail", t("Mail"), "#2B63B8", true), app("tour-camera", t("Camera"), "#3A3B40"),
    app("tour-music", t("Music"), "#FA2D48", true),
  ];
  const end = [
    mascot("integration_whatsapp", "WhatsApp"), mascot(ATO, "Ato"), mascot("integration_mattermost", "Mattermost"),
    mascot("integration_music", t("Now Playing")),
    { ...NOTHING, id: "clipboard", kind: "clipboard" as const, title: t("Clipboard") },
  ];
  const total = APP_RING.tiers.find((n) => n >= start.length + end.length) ?? start.length + end.length;
  const slots: (RingSlot | null)[] = Array.from({ length: total }, () => null);
  start.forEach((s, k) => { slots[k] = s; });
  end.forEach((s, k) => { slots[total - end.length + k] = s; });
  return { slots, endCount: end.length };
}

const BUTTON = { translatable: false, symbol: null, icon: null, available: true, initials: null, accent: null, window: null, phrase: null } as const;

/** As wide as the longest name needs, the same for all: `app_ring` measures the same way. */
function pillWidth(names: readonly string[]): number {
  const pen = document.createElement("canvas").getContext("2d");
  if (!pen) return APP_RING.phrasePillMaxWidth;
  pen.font = '600 13px "Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif';
  const widest = Math.max(0, ...names.map((n) => pen.measureText(n).width));
  return Math.min(APP_RING.phrasePillMaxWidth, Math.max(APP_RING.phrasePillMinWidth, Math.ceil(widest) + APP_RING.phrasePillPadding));
}

function phraseItems(): RingFanItem[] {
  const all = phrases(), width = pillWidth(all.map(([name]) => name));
  return [
    { ...BUTTON, id: "clipboard", title: "Clipboard Manager", translatable: true, symbol: "doc.on.clipboard" },
    ...all.map(([label, text], k): RingFanItem => ({ ...BUTTON, id: `phrase:${k}`, title: text, phrase: { label, width } })),
  ];
}

const peopleItems = (): RingFanItem[] =>
  mascotFan(ATO, { ...MASCOT_CONTEXT, composes: true, people: PEOPLE.length }).map((e): RingFanItem => {
    const who = e.action === "person" ? PEOPLE[e.index] : undefined;
    return who
      ? { ...BUTTON, id: who.id, title: who.name, available: e.available, initials: initials(who.name), accent: COLOURS[ATO] ?? null }
      : { ...BUTTON, id: e.action, title: MASCOT_ACTION_TITLE[e.action], translatable: true, symbol: MASCOT_ACTION_ICON[e.action], available: e.available };
  });

const sizesOf = (items: readonly RingFanItem[]): Size[] => items.map((i) => (i.phrase
  ? { width: i.phrase.width, height: APP_RING.phrasePillHeight }
  : { width: APP_RING.fanItemSize, height: APP_RING.fanItemSize }));

/** What choosing something does. Without `person`, Ato's people don't come up. */
export interface Chosen {
  phrase?: (text: string) => void;
  person?: (who: ComposeRecipient) => void;
}

export class TourRing {
  readonly el = h("div", { id: "tour-ring" });
  private readonly made = madeUpSlots();
  private readonly geometry = new AppRingGeometry(this.made.slots.length);
  private readonly clip = this.made.slots.findIndex((s) => s?.kind === "clipboard");
  private readonly ato = this.made.slots.findIndex((s) => s?.pill === ATO);
  private readonly said = phraseItems();
  private readonly people = peopleItems();
  private readonly view: AppRingView;
  private now: RingSnapshot | null = null;
  private chosen: Chosen = {};
  private centre: Point = { x: 0, y: 0 };
  private times = 0;

  constructor() {
    this.el.dataset.theme = "dark";
    this.el.dataset.look = "glass";
    this.view = new AppRingView(this.el);
    this.el.addEventListener("mousemove", (e) => this.pointAt(e.clientX, e.clientY));
    this.el.addEventListener("click", () => this.choose());
  }

  get open(): boolean { return this.now !== null; }

  /** What it covers of the page, a fan included. */
  get area(): { x: number; y: number; w: number; h: number } | null {
    if (!this.now) return null;
    const r = this.geometry.outer * 1.5;
    return { x: this.centre.x - r, y: this.centre.y - r, w: r * 2, h: r * 2 };
  }

  /** Where it would stand to be around `at` with all of it inside `room`. */
  fits(at: Point, room: { x: number; y: number; w: number; h: number }): Point {
    return clampCenter(at, this.geometry.outer, { x: room.x, y: room.y, width: room.w, height: room.h });
  }

  show(centre: Point, chosen: Chosen = {}) {
    this.gone();
    this.centre = centre;
    this.chosen = chosen;
    // The view paints its mascots from what the app knows of its pills, which
    // is the same record the island's own are painted from.
    const { pillPresence, messageStatus } = State;
    const pill = (id: string, title: string): RingPill =>
      ({ id, title, color: COLOURS[id] ?? "#fff", state: "idle", presence: "awake", emote: null, miniEye: null });
    this.view.setPills({
      pills: this.made.slots.flatMap((s) => (s?.pill ? [pill(s.pill, s.title)] : [])), atoConnection: "connected",
    });
    State.pillPresence = pillPresence;
    State.messageStatus = messageStatus;
    this.now = {
      seq: ++this.times, slots: this.made.slots, endCount: this.made.endCount, center: centre, look: "glass", dark: true,
      accent: "#A9ADB6", reduceMotion: reducedMotion(), target: null, fan: null, filter: "", hint: "", detail: null, artwork: null,
    };
    this.view.open(this.now);
    this.el.classList.add("on");
    Sound.play("open");
  }

  /** The way it came. What is under it is the hand's again from now on. */
  close() {
    if (!this.now) return;
    this.now = null;
    this.el.classList.remove("on");
    this.view.close(true);
  }

  /** At once. */
  gone() {
    this.now = null;
    this.el.classList.remove("on");
    this.view.close(false);
  }

  frame(dt: number) {
    // The island moves every mascot of its page, and these are on it.
    this.view.frame(dt, false);
  }

  // ── Where things are, on the page ──────────────────────────────────────────

  private at(v: Vec | undefined): Point {
    return { x: this.centre.x + (v?.dx ?? 0), y: this.centre.y + (v?.dy ?? 0) };
  }
  private spots(slot: number, items: readonly RingFanItem[]): Vec[] {
    return this.geometry.fanSpots(this.geometry.angleOfSlot(slot), sizesOf(items));
  }
  mascot(pill: string): Point {
    return this.at(this.geometry.center(this.made.slots.findIndex((s) => s?.pill === pill)));
  }
  clipboard(): Point { return this.at(this.geometry.center(this.clip)); }
  /** Before the first of them comes the clipboard itself, and "New message" before the people. */
  phrase(k: number): Point { return this.at(this.spots(this.clip, this.said)[k + 1]); }
  person(k: number): Point { return this.at(this.spots(this.ato, this.people)[k + 1]); }

  /** The fan that is open, and which of it the hand is on: 1 is the first phrase, or the first person. */
  get fan(): { of: "phrases" | "people"; target: number | null } | null {
    const f = this.now?.fan;
    return f ? { of: f.slot === this.clip ? "phrases" : "people", target: f.target } : null;
  }

  // ── What app_ring does with the pointer ────────────────────────────────────

  private patch(p: RingPatch) {
    if (!this.now) return;
    this.now = { ...this.now, ...p };
    this.view.patch(p);
  }

  private pointAt(x: number, y: number) {
    const { now } = this;
    if (!now) return;
    const v = { dx: x - this.centre.x, dy: y - this.centre.y };
    if (now.fan) {
      const k = this.geometry.fanSpotHover(v, this.geometry.angleOfSlot(now.fan.slot), sizesOf(now.fan.items));
      if (k !== null) {
        if (k !== now.fan.target) this.patch({ fan: { ...now.fan, target: k } });
        return;
      }
      if (Math.hypot(v.dx, v.dy) > this.geometry.outer && now.fan.target !== null) return;
    }
    const target = this.geometry.hover(v, now.slots.map(Boolean));
    const slot = target === this.clip || (target === this.ato && this.chosen.person) ? target : null;
    const same = target === now.target && slot === (now.fan?.slot ?? null) && (now.fan?.target ?? null) === null;
    if (same) return;
    if (target !== now.target) Sound.play("hover");
    this.patch({
      target,
      fan: slot === null ? null : { slot, items: slot === this.clip ? this.said : this.people, target: null, layout: null },
    });
  }

  private choose() {
    const { now, chosen } = this;
    if (!now) return;
    const item = now.fan && now.fan.target !== null ? now.fan.items[now.fan.target] : undefined;
    this.close();
    const who = PEOPLE.find((p) => p.id === item?.id);
    if (who) chosen.person?.(who);
    else if (item?.phrase) {
      Sound.play("blip");
      chosen.phrase?.(item.title);
    }
  }
}
