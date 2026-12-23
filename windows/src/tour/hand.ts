// The hand the walkthrough tells its scenes with. Not a drawing over a film:
// each of its moves and presses reaches the page as the mouse's would, so the
// island opens, copies and answers by the same path the user's own hand takes.
//
// The page can't be made to believe a pointer is somewhere, so what `:hover`,
// `:active` and `:focus` paint is painted by classes instead: `alsoByClass`
// teaches every stylesheet to look for either.

import type { Point } from "../core/anchor";
import type { Clock } from "./clock";

export interface Aim {
  /** Where on it, 0…1 across and down. */
  px?: number;
  py?: number;
  /** How long it takes to get there; without it, as long as the way is. */
  ms?: number;
  /** How long it rests there before it presses. */
  before?: number;
}

/** Something on the page, looked for again whenever it is needed: a repaint may have changed it for another. */
export type Target = string | (() => Element | null | undefined);

const HOVERED = "gh", PRESSED = "ga", FOCUSED = "gf", WITHIN = "gw";
const STATES: readonly [RegExp, string][] = [
  [/:hover\b/g, `:is(:hover,.${HOVERED})`],
  [/:active\b/g, `:is(:active,.${PRESSED})`],
  [/:focus-within\b/g, `:is(:focus-within,.${WITHIN})`],
  [/:focus-visible\b/g, `:is(:focus-visible,.${FOCUSED})`],
  [/:focus(?![-\w])/g, `:is(:focus,.${FOCUSED})`],
];

/** What a selector is once it also takes the classes. The same again when there is nothing in it to take. */
export const byClassToo = (selector: string): string =>
  STATES.reduce((s, [state, either]) => (s.includes(either) ? s : s.replace(state, either)), selector);

const taught = new WeakSet<CSSStyleSheet>();

export function alsoByClass() {
  const walk = (rules: CSSRuleList) => {
    for (const rule of Array.from(rules)) {
      if ("selectorText" in rule) {
        const r = rule as CSSStyleRule, next = byClassToo(r.selectorText);
        if (next !== r.selectorText) r.selectorText = next;
      }
      if ("cssRules" in rule) walk((rule as CSSGroupingRule).cssRules);
    }
  };
  for (const sheet of Array.from(document.styleSheets)) {
    if (taught.has(sheet)) continue;
    taught.add(sheet);
    // One from somewhere else can't be read, and has nothing of the island's.
    try { walk(sheet.cssRules); } catch { /* not ours */ }
  }
}

/** Where a hand is on its way, `k` of the time gone: it leaves and arrives at rest, along a slight arc. */
export function along(from: Point, to: Point, k: number): Point {
  const e = k < 0.5 ? 4 * k ** 3 : 1 - (-2 * k + 2) ** 3 / 2;
  const arc = Math.sin(Math.PI * e) * Math.min(34, Math.hypot(to.x - from.x, to.y - from.y) * 0.07);
  return { x: from.x + (to.x - from.x) * e, y: from.y + (to.y - from.y) * e + arc };
}

export const reachFor = (distance: number): number => Math.min(1150, 320 + distance * 1.05);

/** How long after the `i`th letter the next one is typed, ms: a hand's rhythm, the same every time. */
export const keystroke = (letter: string, i: number, each = 42): number =>
  each * (letter === " " ? 1.6 : 0.7 + 0.6 * (((i * 7919 + letter.charCodeAt(0) * 31) % 97) / 97));

const family = (el: Element | null): Element[] => {
  const all: Element[] = [];
  for (let e = el; e && e !== document.body && e !== document.documentElement; e = e.parentElement) all.push(e);
  return all;
};

export class Hand {
  /** Where it is, in the page. */
  at: Point = { x: 0, y: 0 };
  pressed = false;
  private clock!: Clock;
  private over: Element | null = null;
  private chain: Element[] = [];
  private focused: Element | null = null;
  /** The fields it has typed in: a step left halfway leaves words in them. */
  private readonly wrote = new Set<HTMLInputElement | HTMLTextAreaElement>();

  constructor(
    /** What it reaches through: the glass that keeps the real pointer out. */
    private readonly glass: Element,
  ) {}

  /** The clock of the step it is telling now. */
  begin(clock: Clock) {
    this.clock = clock;
  }

  // ── What it does ───────────────────────────────────────────────────────────

  /** To a place, or to where something is, wherever that moves to meanwhile. */
  async go(to: Target | Point | (() => Point), { px = 0.5, py = 0.5, ms }: Aim = {}, what = nameOf(to)) {
    let where: () => Point;
    if (typeof to === "object") where = () => to;
    else if (typeof to === "function" && isPoint(to())) where = to as () => Point;
    else {
      let el = await this.find(to as Target, what);
      where = () => {
        el = see(to as Target) ?? el;
        const r = el.getBoundingClientRect();
        return { x: r.left + r.width * px, y: r.top + r.height * py };
      };
    }
    const from = { ...this.at }, first = where();
    await this.clock.during(ms ?? reachFor(Math.hypot(first.x - from.x, first.y - from.y)), (k) => {
      this.at = along(from, where(), k);
      this.feel(true);
    });
  }

  async click(to: Target | Point | (() => Point), aim: Aim = {}, what = nameOf(to)) {
    await this.go(to, aim, what);
    await this.clock.sleep(aim.before ?? 220);
    // Something still over it, or it moved off: it is not pressed through that.
    if (typeof to === "string" || (typeof to === "function" && !isPoint(to()))) {
      const { px = 0.5, py = 0.5 } = aim;
      await this.clock.until(() => {
        const el = see(to as Target);
        if (!el) return false;
        const r = el.getBoundingClientRect();
        this.at = { x: r.left + r.width * px, y: r.top + r.height * py };
        return el.contains(this.under());
      }, `${what}, with nothing over it`, 2500);
    }
    const began = this.press();
    await this.clock.sleep(110);
    this.release(began);
    await this.clock.sleep(60);
    this.feel();
  }

  press(): Element {
    this.feel();
    const el = this.under();
    this.pressed = true;
    for (const e of family(el)) e.classList.add(PRESSED);
    this.tell("pointerdown", el);
    this.tell("mousedown", el);
    const field = el.closest<HTMLElement>("input, textarea");
    if (field) this.focus(field);
    return el;
  }

  release(began?: Element) {
    this.pressed = false;
    const el = this.under();
    for (const e of Array.from(document.querySelectorAll(`.${PRESSED}`))) e.classList.remove(PRESSED);
    this.tell("pointerup", el);
    this.tell("mouseup", el);
    // A click is on what holds both ends of it.
    const both = !began ? null : !began.isConnected ? el : family(began).find((e) => e.contains(el));
    if (both) this.tell("click", both);
  }

  /** Letter by letter, where the caret is. */
  async type(into: Target, text: string, each?: number) {
    const field = await this.find(into, nameOf(into)) as HTMLInputElement | HTMLTextAreaElement;
    this.focus(field);
    this.wrote.add(field);
    let i = 0;
    for (const letter of text) {
      const from = field.selectionStart ?? field.value.length;
      field.setRangeText(letter, from, field.selectionEnd ?? from, "end");
      field.dispatchEvent(new Event("input", { bubbles: true }));
      await this.clock.sleep(keystroke(letter, i++, each));
    }
  }

  async find(target: Target, what = nameOf(target)): Promise<Element> {
    let el: Element | null = null;
    await this.clock.until(() => (el = see(target)), what, 3500);
    return el!;
  }

  /** Its words out of wherever it typed them, and the caret with them. */
  unwrite() {
    for (const field of this.wrote) {
      if (field.value !== "") {
        field.value = "";
        field.dispatchEvent(new Event("input", { bubbles: true }));
      }
      if (document.activeElement === field) field.blur();
    }
    this.wrote.clear();
  }

  // ── Every frame ────────────────────────────────────────────────────────────

  /** What is under it now may not be what was: a card grows, a menu comes up. */
  frame() {
    this.feel();
    this.holdFocus();
  }

  /** Off the page: what it was over is left. */
  leave() {
    if (this.pressed) this.release();
    for (const e of this.chain) {
      e.classList.remove(HOVERED);
      if (e.isConnected) this.leaves(e, null);
    }
    this.over = null;
    this.chain = [];
    this.focused = null;
    for (const cls of [HOVERED, PRESSED, FOCUSED, WITHIN]) {
      for (const e of Array.from(document.querySelectorAll(`.${cls}`))) e.classList.remove(cls);
    }
  }

  under(): Element {
    const all = document.elementsFromPoint(this.at.x, this.at.y);
    return all.find((e) => e !== this.glass) ?? document.documentElement;
  }

  private feel(moved = false) {
    const el = this.under();
    if (el !== this.over) {
      const was = this.over, chain = family(el);
      if (was?.isConnected) {
        this.tell("pointerout", was, el);
        this.tell("mouseout", was, el);
      }
      for (const e of this.chain) {
        if (chain.includes(e)) continue;
        e.classList.remove(HOVERED);
        if (e.isConnected) this.leaves(e, el);
      }
      this.tell("pointerover", el, was);
      this.tell("mouseover", el, was);
      for (const e of [...chain].reverse()) {
        if (this.chain.includes(e)) continue;
        this.tell("pointerenter", e, was);
        this.tell("mouseenter", e, was);
      }
      this.over = el;
      this.chain = chain;
      moved = true;
    }
    // A repaint may have written the classes over.
    for (const e of this.chain) if (!e.classList.contains(HOVERED)) e.classList.add(HOVERED);
    if (!moved) return;
    this.tell("pointermove", el);
    this.tell("mousemove", el);
  }

  private leaves(e: Element, to: Element | null) {
    this.tell("pointerleave", e, to);
    this.tell("mouseleave", e, to);
  }

  private tell(type: string, el: Element, related: Element | null = null) {
    const init = {
      bubbles: !/enter|leave/.test(type), cancelable: true, composed: true, view: window,
      clientX: this.at.x, clientY: this.at.y, screenX: this.at.x, screenY: this.at.y,
      button: 0, buttons: this.pressed ? 1 : 0, relatedTarget: related, detail: /down|up|click/.test(type) ? 1 : 0,
    };
    el.dispatchEvent(type.startsWith("pointer")
      ? new PointerEvent(type, { ...init, pointerId: 77, pointerType: "mouse", isPrimary: true })
      : new MouseEvent(type, init));
  }

  // ── The caret ──────────────────────────────────────────────────────────────
  // The island's window is seldom the one the keyboard is with, and then the
  // page is told nothing about focus and paints nothing for it.

  private focus(field: HTMLElement) {
    field.focus({ preventScroll: true });
    this.holdFocus();
  }

  private holdFocus() {
    const now = document.activeElement === document.body ? null : document.activeElement;
    if (now !== this.focused) {
      const was = this.focused;
      if (!document.hasFocus()) {
        if (was?.isConnected) {
          was.dispatchEvent(new FocusEvent("blur", { relatedTarget: now }));
          was.dispatchEvent(new FocusEvent("focusout", { bubbles: true, relatedTarget: now }));
        }
        if (now) {
          now.dispatchEvent(new FocusEvent("focus", { relatedTarget: was }));
          now.dispatchEvent(new FocusEvent("focusin", { bubbles: true, relatedTarget: was }));
        }
      }
      was?.classList.remove(FOCUSED);
      for (const e of Array.from(document.querySelectorAll(`.${WITHIN}`))) e.classList.remove(WITHIN);
      this.focused = now;
    }
    if (!now) return;
    if (!now.classList.contains(FOCUSED)) now.classList.add(FOCUSED);
    for (const e of family(now)) if (!e.classList.contains(WITHIN)) e.classList.add(WITHIN);
  }
}

const isPoint = (x: unknown): x is Point => typeof (x as Point | null)?.x === "number" && !(x instanceof Element);
const nameOf = (to: Target | Point | (() => Point)): string => (typeof to === "string" ? to : "something on the page");

/** The first of them that is there to be seen. */
export function see(target: Target): Element | null {
  const all = typeof target === "string" ? Array.from(document.querySelectorAll(target)) : [target()];
  return all.find((e): e is Element => !!e && isSeen(e)) ?? null;
}

export const seen = (selector: string): Element[] => Array.from(document.querySelectorAll(selector)).filter(isSeen);

function isSeen(e: Element): boolean {
  if (!e.isConnected) return false;
  const r = e.getBoundingClientRect();
  return r.width > 0 && r.height > 0 && r.right > 0 && r.bottom > 0 && r.left < innerWidth && r.top < innerHeight
    && getComputedStyle(e).visibility !== "hidden";
}
