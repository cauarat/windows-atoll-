// The app ring, drawn — the twin of NotchBuddy/Sources/App/Radial/AppRingView.swift.
//
// It decides nothing. The controller says what is on the ring, what is aimed
// at and which fan is open (core/appRing/protocol.ts); this places it by the
// same geometry the Mac draws with (core/appRing/geometry.ts), moves it on the
// Mac's springs, and keeps the mascots alive while — and only while — the
// ring is up.

import "./appRing.css";
import { APP_RING } from "../core/appRing/catalog";
import { AppRingGeometry, type Size, type Vec } from "../core/appRing/geometry";
import type {
  RingFan, RingFanItem, RingPatch, RingPills, RingSlot, RingSnapshot,
} from "../core/appRing/protocol";
import { RING_WINDOWS } from "../core/appRing/windows";
import { Spring } from "../core/anim";
import { t } from "../core/i18n";
import { State, type AgentTask } from "../core/state";
import { createMiniBot, pruneMiniBots, syncMiniBotStates, tickMiniBots } from "../mochi/minibots";
import { h } from "../views/dom";
import { ringGlyph } from "./glyphs";
import { RADIAL_ACTION_ICON } from "../core/appRing/actions";
import { EDGE_ACTIONS } from "../core/edgeRing";

/** The Clipboard's own colour, as the island's edge button wears it. */
const CLIPBOARD_TINT = EDGE_ACTIONS.find((a) => a.id === "clipboard")?.color ?? "#8AB4F8";

/** The part of what the island publishes that is drawn; the rest is the controller's. */
type DrawnPills = Pick<RingPills, "pills" | "atoConnection">;

/** What the page falls back to for a pill it was told nothing about. */
const PILL_GREY = "#8E939C";

interface SlotEl {
  el: HTMLElement;
  /** What is in it, so a patch that changes nothing rebuilds nothing. */
  key: string;
  scale: Spring;
}

interface FanEl {
  el: HTMLElement;
  key: string;
  /** 0 → 1 as the item grows out of the ring. */
  shown: Spring;
  scale: Spring;
}

const FAN_ITEM: Size = { width: APP_RING.fanItemSize, height: APP_RING.fanItemSize };

/** The box a button takes on its fan: a phrase's pill, or the disc every other one is. */
const fanSize = (item: RingFanItem): Size =>
  item.phrase ? { width: item.phrase.width, height: APP_RING.phrasePillHeight } : FAN_ITEM;

const px = (n: number) => `${n}px`;
const aimSpring = (v: number) => new Spring(v, APP_RING.aimResponse, APP_RING.aimDamping);
const clamp01 = (v: number) => Math.min(Math.max(v, 0), 1);

export class AppRingView {
  private readonly root: HTMLElement;
  private readonly ring = h("div", { class: "ring" });
  private readonly band = h("div", { class: "ring-band" });
  private readonly rimOuter = h("div", { class: "ring-rim" });
  private readonly rimInner = h("div", { class: "ring-rim" });
  private readonly separator = h("div", { class: "ring-separator" });
  private readonly glow = h("div", { class: "ring-glow" });
  private readonly marker = h("div", { class: "ring-marker" });
  private readonly dots = h("div", { class: "ring-layer" });
  private readonly slotLayer = h("div", { class: "ring-layer" });
  private readonly fanLayer = h("div", { class: "ring-layer" });
  /** An app's windows: a column of cards beside the ring. */
  private readonly column = h("div", { class: "ring-column" });
  private columnKey = "";
  private readonly centre = h("div", { class: "ring-centre" });
  private readonly slots: SlotEl[] = [];
  private readonly fan: FanEl[] = [];

  private snapshot: RingSnapshot | null = null;
  private geometry = new AppRingGeometry(APP_RING.tiers[0]);
  private pills: DrawnPills = { pills: [], atoConnection: null };
  /** 0 closed, 1 open: the scale and the fade of the whole ring. */
  private readonly opened = new Spring(0, APP_RING.openResponse, APP_RING.openDamping);
  /** With reduced motion the ring only fades, eased over the closing time: from, to, seconds in. */
  private fade = { from: 0, to: 1, t: 0 };
  private closing = false;
  /** Seconds until a closing ring is put away: the Mac orders its panel out on a timer, not on the spring. */
  private closeLeft = 0;
  /** What the fan was last built for, so its items grow once and not on every patch. */
  private fanSlot: number | null = null;
  /** Where the fan's buttons stand, kept after it is gone so they can fold back into the ring. */
  private fanAt: Vec[] | null = null;
  /** The marker and the glow slide from slot to slot on the aim spring, and fade in and out. */
  private readonly markerAt = { x: aimSpring(0), y: aimSpring(0), o: aimSpring(0), slot: null as number | null };
  private readonly glowAt = { x: aimSpring(0), y: aimSpring(0), o: aimSpring(0), slot: null as number | null };
  /** The centre's rows by what they are, so a row that stays is not a row that fades in again. */
  private readonly rows = new Map<string, HTMLElement>();

  constructor(root: HTMLElement) {
    this.root = root;
    this.ring.append(this.band, this.rimOuter, this.rimInner, this.separator, this.glow, this.marker,
      this.dots, this.slotLayer, this.fanLayer, this.column, this.centre);
    this.column.style.display = "none";
    this.ring.style.display = "none";
    root.append(this.ring);
    // Built once: opening must not wait on making elements.
    for (let i = 0; i < APP_RING.maxSlots; i++) {
      const el = h("div", { class: "ring-slot" });
      this.slotLayer.append(el);
      this.slots.push({ el, key: "", scale: new Spring(1, APP_RING.aimResponse, APP_RING.aimDamping) });
    }
    this.fanPool(APP_RING.fanArcMax);
    // The sizes the stylesheet draws with are the catalogue's, not copies of them.
    const vars: Record<string, number> = {
      "--ring-icon": APP_RING.iconSize,
      "--ring-fan": APP_RING.fanItemSize,
      "--ring-tile": APP_RING.mascotTile,
      "--ring-tile-corner": APP_RING.mascotCorner,
      "--ring-badge": APP_RING.mascotBadge,
      // `AppRingCatalog.mascotBadgeOffset`.
      "--ring-badge-offset": APP_RING.mascotBody / 2 - 2,
      "--ring-initials": APP_RING.fanItemSize * 0.42,
      "--ring-card-w": RING_WINDOWS.cardWidth,
      "--ring-card-h": RING_WINDOWS.cardHeight,
      "--ring-card-gap": RING_WINDOWS.cardGap,
      "--ring-card-corner": RING_WINDOWS.cardCorner,
      "--ring-count": RING_WINDOWS.badgeHeight,
      "--ring-count-offset": RING_WINDOWS.badgeOffset,
      "--ring-notification": RING_WINDOWS.notificationHeight,
      "--ring-notification-offset": RING_WINDOWS.notificationOffset,
    };
    this.ring.style.setProperty("--ring-notification-color", RING_WINDOWS.notificationColor);
    for (const [name, value] of Object.entries(vars)) this.ring.style.setProperty(name, px(value));
  }

  /** A fan is as long as what it holds — "+n" has no cap — so the pool grows to it. */
  private fanPool(count: number) {
    while (this.fan.length < count) {
      const el = h("div", { class: "ring-fan-item" });
      el.style.display = "none";
      this.fanLayer.append(el);
      this.fan.push({ el, key: "", shown: aimSpring(0), scale: aimSpring(1) });
    }
  }

  /** Whether there is anything to draw or move: the frame loop runs only while this is true. */
  get active(): boolean {
    return this.snapshot != null;
  }

  // ── What the controller says ───────────────────────────────────────────────

  open(snapshot: RingSnapshot) {
    this.snapshot = snapshot;
    this.closing = false;
    this.fanSlot = null;
    this.fanAt = null;
    this.markerAt.slot = null;
    this.markerAt.o.set(0);
    this.glowAt.slot = null;
    this.glowAt.o.set(0);
    for (const f of this.fan) f.shown.set(0);
    this.geometry = new AppRingGeometry(snapshot.slots.length);
    this.root.dataset.look = snapshot.look;
    this.root.dataset.theme = snapshot.dark ? "dark" : "light";
    this.root.style.setProperty("--ring-accent", snapshot.accent ?? "AccentColor");
    this.layout();
    this.buildSlots(true);
    this.syncFan();
    this.syncCentre();
    this.opened.set(0);
    this.opened.target = 1;
    this.fade = { from: 0, to: 1, t: 0 };
    for (const s of this.slots) s.scale.set(1);
    this.retarget();
    this.ring.style.display = "";
    this.paint();
  }

  patch(p: RingPatch) {
    const s = this.snapshot;
    if (!s || this.closing) return;
    Object.assign(s, p);
    if (p.slots) this.buildSlots(false);
    if ("fan" in p) this.syncFan();
    this.syncCentre();
    this.retarget();
  }

  /** Puts the ring away. The mascots stop with it: nothing of a closed ring draws. */
  close(animated: boolean) {
    if (!this.snapshot) return;
    if (!animated) {
      this.hide();
      return;
    }
    // The way it came, on the same spring; gone a moment after the closing
    // time whatever the spring is still doing, as the Mac's panel is.
    this.closing = true;
    this.closeLeft = APP_RING.closeDuration + 0.04;
    this.opened.target = 0;
    this.fade = { from: this.opacity(), to: 0, t: 0 };
  }

  /** How much of the ring shows: the open spring, or with reduced motion a plain ease. */
  private opacity(): number {
    const s = this.snapshot;
    if (!s?.reduceMotion) return clamp01(this.opened.value);
    const t = clamp01(this.fade.t / APP_RING.closeDuration);
    return this.fade.from + (this.fade.to - this.fade.from) * t * (2 - t);
  }

  /** The pills as the island last described them. Kept while closed, drawn only while open. */
  setPills(pills: DrawnPills) {
    this.pills = pills;
    State.pillPresence = Object.fromEntries(pills.pills.map((p) => [p.id, p.presence]));
    State.messageStatus = pills.atoConnection
      ? { ato: { state: pills.atoConnection as never, detail: null } }
      : {};
    if (!this.snapshot) return;
    syncMiniBotStates(pills.pills.map((p) => this.taskFor(p.id)));
    for (const slot of this.slots) {
      const pill = slot.el.dataset.pill;
      if (pill) this.paintFigure(slot.el, pill);
    }
  }

  /** One frame. Returns false once the ring is closed and has nothing left to
   *  move. `mascots`: false where the page moves its own already, these included. */
  frame(dt: number, mascots = true): boolean {
    if (!this.snapshot) return false;
    this.opened.step(dt);
    this.fade.t += dt;
    for (const s of this.slots) s.scale.step(dt);
    for (const f of this.fan) {
      f.shown.step(dt);
      f.scale.step(dt);
    }
    for (const at of [this.markerAt, this.glowAt]) {
      at.x.step(dt);
      at.y.step(dt);
      at.o.step(dt);
    }
    if (this.closing) {
      this.closeLeft -= dt;
      if (this.closeLeft <= 0) {
        this.hide();
        return false;
      }
    }
    this.paint();
    if (mascots) tickMiniBots(dt);
    return true;
  }

  private hide() {
    this.snapshot = null;
    this.closing = false;
    this.fanSlot = null;
    this.fanAt = null;
    this.rows.clear();
    this.centre.replaceChildren();
    this.column.replaceChildren();
    this.column.style.display = "none";
    this.columnKey = "";
    this.ring.style.display = "none";
    // Unmounted, not just hidden: a mascot left in the page would be ticked.
    for (const slot of this.slots) {
      slot.el.replaceChildren();
      slot.key = "";
      delete slot.el.dataset.pill;
    }
    for (const f of this.fan) {
      f.el.replaceChildren();
      f.el.style.display = "none";
      f.key = "";
    }
    pruneMiniBots();
  }

  // ── Building ───────────────────────────────────────────────────────────────

  private taskFor(pillId: string): AgentTask {
    const pill = this.pills.pills.find((p) => p.id === pillId);
    return {
      id: pillId, name: pillId, color: pill?.color ?? PILL_GREY, state: pill?.state ?? "idle",
      stepIndex: 0, steps: [], source: "n8n", isIntegration: true,
      emote: pill?.emote ?? undefined, miniEye: pill?.miniEye ?? undefined,
    };
  }

  private slotKey(slot: RingSlot | null): string {
    if (!slot) return "";
    return `${slot.kind}|${slot.id}|${slot.icon ?? ""}|${slot.count}|${slot.badge ?? ""}|${slot.notification ?? ""}`;
  }

  private buildSlots(fresh: boolean) {
    const s = this.snapshot!;
    this.slots.forEach((slot, i) => {
      const item = i < s.slots.length ? s.slots[i] : null;
      const key = this.slotKey(item);
      slot.el.style.display = item ? "" : "none";
      if (item) {
        slot.el.classList.toggle("dimmed", item.dimmed);
        slot.el.setAttribute("aria-label", item.title);
      }
      if (key === slot.key && !fresh) return;
      slot.key = key;
      delete slot.el.dataset.pill;
      slot.el.replaceChildren();
      if (!item) return;
      if (item.kind === "mascot" && item.pill) {
        slot.el.dataset.pill = item.pill;
        slot.el.append(this.buildFigure(item.pill));
        this.paintFigure(slot.el, item.pill);
      } else if (item.kind === "clipboard") {
        slot.el.append(this.buildSymbolTile(RADIAL_ACTION_ICON.clipboard, CLIPBOARD_TINT));
      } else if (item.kind === "more") {
        slot.el.append(h("div", { class: "ring-more", text: item.title }));
      } else if (item.icon) {
        const img = h("img", { class: "ring-icon" });
        img.src = item.icon;
        img.alt = "";
        img.draggable = false;
        slot.el.append(img);
      } else {
        slot.el.append(h("div", { class: "ring-placeholder" }));
      }
      slot.el.append(h("div", { class: "ring-outline" }));
      // How many windows it has, on the icon's bottom right; what it has
      // waiting, in red on its top right.
      if (item.badge) slot.el.append(h("div", { class: "ring-count", text: item.badge }));
      if (item.notification) slot.el.append(h("div", { class: "ring-notification", text: item.notification }));
    });
    pruneMiniBots();
    this.paintDots();
  }

  /**
   * A pill's mascot, on nothing: alive, drawn at the size the magnification
   * grows him to and shown smaller, so growing only ever gives pixels back.
   */
  private buildFigure(pillId: string): HTMLElement {
    const over = APP_RING.targetScale;
    const bot = createMiniBot(this.taskFor(pillId), APP_RING.mascotBody * over);
    const scaled = h("div", { class: "ring-mascot" }, bot);
    scaled.style.transform = `scale(${1 / over})`;
    // His shadow is cast after he is shrunk, so it wraps the shrinking: a
    // filter on the shrunk element would be shrunk with it.
    const shaded = h("div", { class: "ring-mascot-shade" }, scaled);
    const badge = h("div", { class: "ring-badge" }, ringGlyph("wifi.slash", 9));
    return h("div", { class: "ring-figure" }, shaded, badge);
  }

  /**
   * One of Notchy's own tools, the Clipboard: its symbol on a dark tile, in the
   * colour the island's edge button gives it (AppRingSymbolTile).
   */
  private buildSymbolTile(symbol: string, tint: string): HTMLElement {
    const tile = h("div", { class: "ring-tile" }, h("div", { class: "ring-tile-glow" }), ringGlyph(symbol, 18));
    tile.style.setProperty("--tint", tint);
    return tile;
  }

  /** His "disconnected" mark, from what the pill is now. */
  private paintFigure(slotEl: HTMLElement, pillId: string) {
    const figure = slotEl.querySelector<HTMLElement>(".ring-figure");
    if (!figure) return;
    figure.dataset.presence = this.pills.pills.find((p) => p.id === pillId)?.presence ?? "awake";
  }

  private fanKey(item: RingFanItem): string {
    const w = item.window ? `|${item.window.minimized}|${item.window.preview ?? ""}` : "";
    const p = item.phrase ? `|${item.phrase.width}|${item.phrase.label}` : "";
    return `${item.id}|${item.symbol ?? ""}|${item.icon ?? ""}|${item.initials ?? ""}|${item.available}${w}${p}`;
  }

  /** The icon of the app whose windows the fan holds: what a window's card wears. */
  private fanAppIcon(fan: RingFan): string | null {
    return this.snapshot?.slots[fan.slot]?.icon ?? null;
  }

  private syncFan() {
    const s = this.snapshot!;
    const fan = s.fan;
    const grows = fan != null && fan.slot !== this.fanSlot;
    this.fanSlot = fan?.slot ?? null;
    // An app's windows go in a column of their own.
    const listed = fan?.layout != null;
    this.syncColumn(listed ? fan : null);
    if (fan && !listed) {
      this.fanPool(fan.items.length);
      this.fanAt = this.fanSpots(fan);
    }
    this.fan.forEach((f, k) => {
      const item = fan && !listed && k < fan.items.length ? fan.items[k] : null;
      if (!item) {
        // Folds back the way it came out; `paint` puts it away once it has.
        f.shown.target = 0;
        if (fan) {
          f.shown.set(0);
          f.el.style.display = "none";
          f.key = "";
        }
        return;
      }
      f.el.style.display = "";
      if (grows) f.shown.set(0);
      f.shown.target = 1;
      const key = this.fanKey(item);
      if (key !== f.key) {
        f.key = key;
        f.el.replaceChildren(this.buildFanItem(item));
        const size = fanSize(item);
        f.el.style.width = px(size.width);
        f.el.style.height = px(size.height);
      }
      f.el.classList.toggle("unavailable", !item.available);
      f.el.classList.toggle("focused", fan!.target === k);
      f.el.setAttribute("aria-label", item.translatable ? t(item.title) : item.title);
    });
  }

  /** Where a fan's buttons go: by their sizes when there are pills, a plain arc of discs otherwise. */
  private fanSpots(fan: RingFan): Vec[] {
    const anchor = this.geometry.angleOfSlot(fan.slot);
    return fan.items.some((i) => i.phrase)
      ? this.geometry.fanSpots(anchor, fan.items.map(fanSize))
      : this.geometry.fanArc(anchor, fan.items.length, FAN_ITEM);
  }

  /** The open fan is the Clipboard's phrases. */
  get showsPhrases(): boolean {
    return this.snapshot?.fan?.items.some((i) => i.phrase) ?? false;
  }

  /**
   * One window as a card: its picture once the controller has one, its
   * app's icon and its title until then — `AppRingWindowCard`.
   */
  private buildCard(item: RingFanItem, appIcon: string | null, focused: boolean): HTMLElement {
    const card = h("div", { class: "ring-card" });
    if (item.window?.preview) {
      const img = h("img", { class: "ring-card-picture" });
      img.src = item.window.preview;
      img.alt = "";
      img.draggable = false;
      card.append(img);
    } else {
      card.classList.add("empty");
      if (appIcon) {
        const icon = h("img", { class: "ring-card-icon" });
        icon.src = appIcon;
        icon.alt = "";
        icon.draggable = false;
        card.append(icon);
      }
      card.append(h("div", { class: "ring-card-title", text: item.title }));
    }
    card.classList.toggle("focused", focused);
    card.classList.toggle("minimized", item.window?.minimized ?? false);
    card.setAttribute("aria-label", item.title);
    return card;
  }

  /** An app's windows beside the ring, scrolled where the controller says. */
  private syncColumn(fan: RingFan | null) {
    const layout = fan?.layout;
    if (!fan || !layout) {
      this.column.style.display = "none";
      this.column.replaceChildren();
      this.columnKey = "";
      return;
    }
    const f = layout.frame;
    const at = this.at({ dx: f.x, dy: f.y });
    this.column.style.display = "";
    this.column.style.left = px(at.x);
    this.column.style.top = px(at.y);
    this.column.style.width = px(f.width);
    this.column.style.height = px(f.height);
    const end = Math.min(layout.scroll + layout.rows, fan.items.length);
    const visible = fan.items.slice(layout.scroll, end);
    const key = `${fan.slot}|${layout.scroll}|${fan.target}|${visible.map((i) => this.fanKey(i)).join(",")}`;
    if (key === this.columnKey) return;
    const fresh = this.columnKey === "";
    this.columnKey = key;
    const appIcon = this.fanAppIcon(fan);
    const cards = visible.map((item, i) => this.buildCard(item, appIcon, fan.target === layout.scroll + i));
    const children: HTMLElement[] = [h("div", { class: "ring-cards" }, ...cards)];
    if (fan.items.length > layout.rows) {
      // Where the cards shown sit among them all, on the column's far side.
      const thumb = Math.max(18, f.height * layout.rows / fan.items.length);
      const bar = h("div", { class: "ring-column-bar" });
      bar.style.height = px(thumb);
      bar.style.top = px((f.height - thumb) * layout.scroll / Math.max(fan.items.length - layout.rows, 1));
      children.push(bar);
    }
    this.column.replaceChildren(...children);
    if (fresh) {
      this.column.classList.remove("ring-row-in");
      void this.column.offsetWidth;
      this.column.classList.add("ring-row-in");
    }
    this.column.classList.toggle("left", !layout.onRight);
  }

  private buildFanItem(item: RingFanItem): HTMLElement {
    if (item.phrase) return h("div", { class: "ring-phrase" }, h("span", { text: item.phrase.label }));
    if (item.initials != null || (item.icon && item.accent)) {
      // A face: the picture when there is one, the initials on the service's colour otherwise.
      const face = h("div", { class: "ring-face" });
      if (item.icon) {
        const img = h("img");
        img.src = item.icon;
        img.alt = "";
        img.draggable = false;
        face.append(img);
      } else {
        // ComposeAvatar's disc: the service's colour, a little let through.
        face.style.background = `color-mix(in srgb, ${item.accent ?? PILL_GREY} 85%, transparent)`;
        face.append(h("span", { text: item.initials ?? "?" }));
      }
      return face;
    }
    if (item.icon) {
      const img = h("img", { class: "ring-fan-icon" });
      img.src = item.icon;
      img.alt = "";
      img.draggable = false;
      return img;
    }
    const disc = h("div", { class: "ring-disc" });
    if (item.symbol) disc.append(ringGlyph(item.symbol, 17));
    return disc;
  }

  /** The label, the same way `AppRingModel.label` picks it. */
  private label(): { text: string; translatable: boolean } | null {
    const s = this.snapshot!;
    if (s.fan && s.fan.slot < s.slots.length) {
      const item = s.fan.target != null ? s.fan.items[s.fan.target] : null;
      if (item) return { text: item.title, translatable: item.translatable };
      const anchor = s.slots[s.fan.slot];
      if (anchor) return { text: anchor.title, translatable: false };
    }
    const target = s.target != null ? s.slots[s.target] : null;
    return target ? { text: target.title, translatable: false } : null;
  }

  private syncCentre() {
    const s = this.snapshot!;
    const label = this.label();
    const wanted: [string, () => HTMLElement, (el: HTMLElement) => void][] = [];
    const text = (cls: string, value: string) => {
      wanted.push([cls, () => h("div", { class: cls }), (el) => { if (el.textContent !== value) el.textContent = value; }]);
    };
    if (s.filter) {
      wanted.push(["ring-filter", () => h("div", { class: "ring-filter" }, h("span"), h("i")),
        (el) => { el.firstElementChild!.textContent = s.filter; }]);
    }
    if (s.artwork) {
      const src = s.artwork;
      wanted.push(["ring-artwork", () => {
        const art = h("img", { class: "ring-artwork" });
        art.alt = "";
        return art;
      }, (el) => { if ((el as HTMLImageElement).src !== src) (el as HTMLImageElement).src = src; }]);
    }
    if (label) text("ring-label", label.translatable ? t(label.text) : label.text);
    if (s.detail) text("ring-detail", s.detail.translatable ? t(s.detail.text) : s.detail.text);
    if (s.hint) text("ring-hint", t(s.hint));
    if (!s.filter && !label && !s.hint) wanted.push(["ring-idle", () => h("div", { class: "ring-idle" }), () => {}]);

    // A row that was already there stays as it is; one that arrives fades in.
    const next: HTMLElement[] = [];
    const kept = new Set<string>();
    for (const [key, make, fill] of wanted) {
      let el = this.rows.get(key);
      if (!el) {
        el = make();
        const made = el;
        made.classList.add("ring-row-in");
        made.addEventListener("animationend", () => made.classList.remove("ring-row-in"), { once: true });
        this.rows.set(key, el);
      }
      fill(el);
      kept.add(key);
      next.push(el);
    }
    for (const [key, el] of [...this.rows]) {
      if (kept.has(key)) continue;
      this.rows.delete(key);
      el.remove();
    }
    // Put in place without taking out what stays: an element taken out and
    // put back starts its fade again.
    next.forEach((el, i) => {
      if (this.centre.children[i] !== el) this.centre.insertBefore(el, this.centre.children[i] ?? null);
    });
  }

  // ── Placing ────────────────────────────────────────────────────────────────

  /** Everything that only depends on the ring's size and where it was opened. */
  private layout() {
    const s = this.snapshot!;
    const g = this.geometry;
    const reach = g.reach;
    this.ring.style.width = px(reach * 2);
    this.ring.style.height = px(reach * 2);
    this.ring.style.left = px(s.center.x - reach);
    this.ring.style.top = px(s.center.y - reach);
    const circle = (el: HTMLElement, radius: number) => {
      el.style.width = px(radius * 2);
      el.style.height = px(radius * 2);
      el.style.left = px(reach - radius);
      el.style.top = px(reach - radius);
    };
    // The band is a ring of border: the hole is the element's own inside.
    circle(this.band, g.outer);
    this.band.style.borderWidth = px(APP_RING.bandWidth);
    circle(this.rimOuter, g.outer);
    // The Mac strokes the inner rim on the radius itself, half in and half out.
    circle(this.rimInner, g.inner + 0.5);
    this.centre.style.setProperty("--centre-width", px(g.inner * 2 - 36));
    this.centre.style.setProperty("--detail-width", px(g.inner * 2 - 30));
    const sep = g.separatorAngle(s.endCount);
    this.separator.style.display = sep == null ? "none" : "";
    if (sep != null) {
      const at = this.at({ dx: Math.sin(sep) * g.radius, dy: -Math.cos(sep) * g.radius });
      this.separator.style.transform = `translate(${at.x}px, ${at.y}px) translate(-50%, -50%) rotate(${sep}rad)`;
    }
    this.centre.style.left = px(reach);
    this.centre.style.top = px(reach);
  }

  private at(v: Vec): { x: number; y: number } {
    return { x: this.geometry.reach + v.dx, y: this.geometry.reach + v.dy };
  }

  /** Where each slot's scale is heading: the Dock's wave, or the fan's anchor alone. */
  private retarget() {
    const s = this.snapshot!;
    const g = this.geometry;
    this.slots.forEach((slot, i) => {
      slot.scale.target = s.fan
        ? (i === s.fan.slot ? APP_RING.fanAnchorScale : 1)
        : g.scale(i, s.target);
      slot.el.classList.toggle("target", s.target === i);
    });
    this.fan.forEach((f, k) => {
      f.scale.target = s.fan?.target === k ? APP_RING.fanAnchorScale : 1;
      f.el.classList.toggle("focused", s.fan?.target === k);
    });
    this.head(this.markerAt, s.target ?? s.fan?.slot ?? null, (i) => this.at(g.marker(i)));
    const aimed = s.fan || s.look === "outline" ? null : s.target;
    this.head(this.glowAt, aimed, (i) => this.at(g.center(i, g.scale(i, i))));
  }

  /** Sends the marker or the glow to a slot: sliding there if it was showing, appearing there if not. */
  private head(at: AppRingView["markerAt"], slot: number | null, where: (slot: number) => { x: number; y: number }) {
    if (slot == null) {
      at.o.target = 0;
      at.slot = null;
      return;
    }
    const p = where(slot);
    if (at.slot == null && at.o.value < 0.02) {
      at.x.set(p.x);
      at.y.set(p.y);
    }
    at.x.target = p.x;
    at.y.target = p.y;
    at.o.target = 1;
    at.slot = slot;
  }

  private paintDots() {
    const s = this.snapshot!;
    const g = this.geometry;
    const dots: HTMLElement[] = [];
    s.slots.forEach((item, i) => {
      if (!item?.running) return;
      const p = this.at(g.runningDot(i));
      const dot = h("div", { class: item.frontmost ? "ring-dot front" : "ring-dot" });
      dot.style.transform = `translate(${p.x}px, ${p.y}px) translate(-50%, -50%)`;
      dots.push(dot);
    });
    this.dots.replaceChildren(...dots);
  }

  /** Everything that moves, placed for this frame. */
  private paint() {
    const s = this.snapshot!;
    const g = this.geometry;
    const whole = s.reduceMotion ? 1 : APP_RING.openScaleFrom + (1 - APP_RING.openScaleFrom) * this.opened.value;
    this.ring.style.opacity = String(this.opacity());
    this.ring.style.transform = `scale(${whole})`;

    this.slots.forEach((slot, i) => {
      if (i >= s.slots.length || !s.slots[i]) return;
      const scale = slot.scale.value;
      const p = this.at(g.center(i, scale));
      slot.el.style.transform = `translate(${p.x}px, ${p.y}px) translate(-50%, -50%) scale(${scale})`;
    });

    // The glow is the size of a slot at the top of the wave, wherever it is.
    const glow = 78 * APP_RING.targetScale;
    this.place(this.glow, this.glowAt, glow);
    this.place(this.marker, this.markerAt, null);

    const spots = s.fan?.layout ? null : this.fanAt;
    if (spots) {
      let showing = false;
      this.fan.forEach((f, k) => {
        if (k >= spots.length || !f.key) return;
        if (!s.fan && f.shown.value < 0.02) {
          // Folded all the way back.
          f.el.style.display = "none";
          f.el.replaceChildren();
          f.key = "";
          return;
        }
        showing = true;
        // The Mac scales the fan about the ring's centre as it arrives: each
        // button flies out from six tenths of the way, at six tenths of its size.
        const grow = 0.6 + 0.4 * f.shown.value;
        const p = this.at({ dx: spots[k].dx * grow, dy: spots[k].dy * grow });
        f.el.style.opacity = String(clamp01(f.shown.value));
        f.el.style.transform = `translate(${p.x}px, ${p.y}px) translate(-50%, -50%) scale(${grow * f.scale.value})`;
      });
      if (!s.fan && !showing) this.fanAt = null;
    }
  }

  private place(el: HTMLElement, at: AppRingView["markerAt"], size: number | null) {
    const o = clamp01(at.o.value);
    el.style.display = o < 0.01 ? "none" : "";
    if (o < 0.01) return;
    if (size != null) {
      el.style.width = px(size);
      el.style.height = px(size);
    }
    el.style.opacity = String(o);
    el.style.transform = `translate(${at.x.value}px, ${at.y.value}px) translate(-50%, -50%)`;
  }
}
