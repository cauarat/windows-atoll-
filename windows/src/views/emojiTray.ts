// The emoji under a reply bar — the twin of EmojiTray.swift.
//
// Ten of them are always there, one click each. The chevron opens the rest —
// every emoji there is, by category, with a search — and the card grows for
// them (`EMOJI_TRAY_OPEN_HEIGHT`), so nothing is ever drawn over the message
// being answered.
//
// It stands on the two axes of the row above it (`.em-row`): the first emoji
// under the paperclip, the chevron under the button that sends, and the open
// list's columns in between, on the ten's.

import { clear, h, svg } from "./dom";
import { ICONS } from "./icons";
import { QUICK_EMOJIS, emojiRows, type EmojiCatalog, type EmojiRow } from "../core/emoji";
import { t } from "../core/i18n";
import * as EmojiLibrary from "../island/emojiLibrary";

const LIST_H = 147;
/** An 11 px heading on a line of 16, 6 above it and 1 below. */
const TITLE_H = 23;
const LINE_H = 32;
/** Past the last line, so it is read clear of the fade at the bottom. */
const FOOT = 22;
/** Drawn beyond what is seen, either way, so a scroll never shows a gap. */
const SPARE = LINE_H * 4;

/** How long the panel takes to go out, and to be taken off a card that folded. */
const LEAVE_MS = 260;
const FOLDED_MS = 600;

export interface EmojiTrayActions {
  insert(character: string): void;
  toggle(): void;
  /** The search is asking for the keyboard: the island never takes it by itself. */
  wantKeyboard(): void;
}

export interface EmojiTray {
  el: HTMLElement;
  search: HTMLInputElement;
  /** `folded` when it is over because the card is: what is on it goes with it. */
  sync(open: boolean, folded?: boolean): void;
  focusSearch(): void;
}

export function buildEmojiTray(actions: EmojiTrayActions): EmojiTray {
  // ── The ten ───────────────────────────────────────────────────────────────

  const quick = QUICK_EMOJIS.map((character) => cell(character, null));
  const more = h("button", { class: "em-more" },
                 h("span", { class: "em-disc" }, svg(ICONS.chevronDown, 11, { stroke: 3.4 })));
  more.addEventListener("click", () => actions.toggle());

  // ── All of them ───────────────────────────────────────────────────────────

  const search = h("input", {
    type: "text",
    class: "chat-input",
    placeholder: t("Search emoji"),
    "aria-label": t("Search emoji"),
    spellcheck: "false",
    autocomplete: "off",
  }) as HTMLInputElement;
  const wipe = h("button", {
    class: "em-wipe", title: t("Clear search"), "aria-label": t("Clear search"), style: "display:none",
  }, h("span", {}, svg(ICONS.xmark, 8)));
  const field = h("div", { class: "em-search" }, svg(ICONS.search, 13), search, wipe);
  /** As tall as every line together; only the ones in view are in it. */
  const sheet = h("div", { class: "em-sheet" });
  const list = h("div", { class: "em-list" }, sheet);
  const panel = h("div", { class: "em-panel", style: "display:none" }, field, list);
  const el = h("div", { class: "em-tray" }, h("div", { class: "em-row" }, ...quick, more), panel);

  let open = false;
  let leaving: number | null = null;
  /** The catalogue the names and the lines on screen came from. */
  let shown: EmojiCatalog | null = null;
  let lines: EmojiRow[] = [];
  let tops: number[] = [];
  const drawn = new Map<number, HTMLElement>();

  function lay(next: EmojiRow[]) {
    lines = next;
    tops = [];
    let y = 0;
    for (const line of lines) {
      tops.push(y);
      y += "title" in line ? TITLE_H : LINE_H;
    }
    drawn.clear();
    clear(sheet);
    sheet.style.height = `${y + FOOT}px`;
    list.scrollTop = 0;
    draw();
  }

  /** Puts in the lines that came into view and takes out the ones that left it. */
  function draw() {
    const from = list.scrollTop - SPARE;
    const to = list.scrollTop + LIST_H + SPARE;
    for (const [i, line] of drawn) {
      if (tops[i] + LINE_H < from || tops[i] > to) {
        line.remove();
        drawn.delete(i);
      }
    }
    for (let i = 0; i < lines.length; i++) {
      if (tops[i] + LINE_H < from || drawn.has(i)) continue;
      if (tops[i] > to) break;
      const line = lines[i];
      const row = "title" in line
        ? h("div", { class: "em-title", text: line.title })
        : h("div", { class: "em-row" }, ...line.emojis.map((e) => cell(e.character, e.name)));
      row.style.top = `${tops[i]}px`;
      drawn.set(i, row);
      sheet.append(row);
    }
  }

  /** The lines for what is in the search, best first; all of them for nothing. */
  function fill() {
    const words = search.value.trim();
    wipe.style.display = search.value ? "" : "none";
    if (!words) {
      lay(EmojiLibrary.rows().map((line) => ("title" in line ? { title: t(line.title) } : line)));
      return;
    }
    const hits = shown?.find(words) ?? [];
    if (hits.length > 0) {
      lay([{ title: hits.length === 1 ? t("1 result") : t("%lld results", hits.length) }, ...emojiRows(hits)]);
      return;
    }
    lay([]);
    sheet.append(h("div", { class: "em-none", text: t("No emoji for “%@”. Try another word.", words) }));
  }

  function clearSearch() {
    if (!search.value) return;
    search.value = "";
    fill();
  }

  /** Off the card, and ready for the next time it is opened. */
  function putAway() {
    leaving = null;
    panel.style.display = "none";
    el.classList.remove("open");
    clearSearch();
  }

  // ── What it does ──────────────────────────────────────────────────────────

  // Pressing anything here leaves the cursor where it is: an emoji goes in at
  // it, and the field never blinks out from under what is being written.
  el.addEventListener("mousedown", (event) => {
    if (event.target === search) return;
    event.preventDefault();
    if (field.contains(event.target as Node)) {
      actions.wantKeyboard();
      search.focus({ preventScroll: true });
    }
  });
  search.addEventListener("mousedown", () => actions.wantKeyboard());

  el.addEventListener("click", (event) => {
    const hit = (event.target as Element | null)?.closest<HTMLElement>(".em-cell");
    if (hit?.dataset.emoji) actions.insert(hit.dataset.emoji);
  });
  wipe.addEventListener("click", clearSearch);
  list.addEventListener("scroll", draw, { passive: true });
  search.addEventListener("input", fill);
  search.addEventListener("keydown", (event) => {
    // The island has keys of its own, and none of them is meant here.
    event.stopPropagation();
    // Return and Escape belong to the words being composed until they are done.
    if (event.isComposing) return;
    if (event.key === "Enter") {
      event.preventDefault();
      // The best match, and out of the way of the next one.
      const first = search.value.trim() ? shown?.find(search.value)[0] : undefined;
      if (!first) return;
      actions.insert(first.character);
      clearSearch();
    } else if (event.key === "Escape") {
      event.preventDefault();
      if (search.value) clearSearch();
      else actions.toggle();
    }
  });

  function name(button: HTMLElement, character: string, called: string | null) {
    button.title = called ?? character;
    button.setAttribute("aria-label", t("Insert %@", called ?? character));
  }

  function cell(character: string, called: string | null): HTMLElement {
    const button = h("button", {
      class: "em-cell", "data-emoji": character,
      // Tab goes through the ten and on; the list is searched, not walked.
      tabindex: called == null ? undefined : -1,
    }, h("span", { text: character }));
    name(button, character, called);
    return button;
  }

  function sayMore() {
    const says = open ? t("Collapse") : t("See all emoji");
    more.title = says;
    more.setAttribute("aria-label", says);
    more.setAttribute("aria-expanded", String(open));
  }
  sayMore();

  return {
    el,
    search,
    sync(next, folded = false) {
      const catalog = EmojiLibrary.catalog();
      const arrived = catalog !== shown;
      if (arrived) {
        shown = catalog;
        quick.forEach((button, i) => name(button, QUICK_EMOJIS[i], catalog?.nameOf(QUICK_EMOJIS[i]) ?? null));
      }
      if (next && !open) {
        open = true;
        if (leaving != null) {
          window.clearTimeout(leaving);
          putAway();
        }
        panel.style.display = "";
        fill();
        // From nothing, so it comes in rather than being there.
        void panel.offsetWidth;
        el.classList.add("open");
        sayMore();
      } else if (!next && open) {
        open = false;
        if (document.activeElement === search) search.blur();
        if (!folded) el.classList.remove("open");
        leaving = window.setTimeout(putAway, folded ? FOLDED_MS : LEAVE_MS);
        sayMore();
      } else if (open && arrived) {
        fill();
      }
    },
    focusSearch() {
      // The card has not grown to it yet, and must not scroll to it instead.
      search.focus({ preventScroll: true });
    },
  };
}
