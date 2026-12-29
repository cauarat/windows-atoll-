// The Clipboard Manager, in a window of its own — port of ClipboardPanel.swift.
//
// Not a tab in the island: a list you search and scroll wants more room than
// the island's 640 × 240, and it wants the keyboard, which the island's window
// refuses by design so it never steals focus from what you are typing in.

import "./clipboard.css";
import { Bridge, onEvent, type ClipEntry, type MemoryPhrase } from "../core/bridge";
import { h, clear, svg } from "../views/dom";
import { ICONS } from "../views/icons";
import { badge, carried, landing, moved, phraseMatches } from "../core/clipboardMemory";
import { t } from "../core/i18n";

const root = document.getElementById("clip-root")!;

let entries: ClipEntry[] = [];
let phrases: MemoryPhrase[] = [];
/** Memory first: what you chose to keep comes before what merely passed through. */
type Tab = "memory" | "history" | "favourites";
let tab: Tab = "memory";
let query = "";
/** The Memory's composer: open, and which phrase it edits (null: a new one). */
let composing = false;
let editing: string | null = null;

/** SF Symbols the shared icon set has no twin for: quote.opening, pencil, line.3.horizontal, tag.fill. */
const QUOTE = "M4 11c0-3.6 2-6 5.5-7l.8 1.8C8 6.7 7.1 8 7 10h3.5v8H4zm9.5 0c0-3.6 2-6 5.5-7l.8 1.8c-2.3.9-3.2 2.2-3.3 4.2H20v8h-6.5z";
const PENCIL = "M16.5 3.5l4 4L8 20H4v-4z";
const GRIP = "M4 5.5h16v2.4H4zM4 10.8h16v2.4H4zM4 16.1h16v2.4H4z";
const TAG = "M3 4.5A1.5 1.5 0 0 1 4.5 3h7.2c.4 0 .8.2 1.1.4l7.8 7.8a1.5 1.5 0 0 1 0 2.1l-7.3 7.3a1.5 1.5 0 0 1-2.1 0L3.4 12.8a1.5 1.5 0 0 1-.4-1.1zm4.2 1a1.7 1.7 0 1 0 0 3.4 1.7 1.7 0 0 0 0-3.4z";
/** The row that was just put back on the clipboard, so it can say so. */
let justCopied: string | null = null;
let justCopiedTimer: number | null = null;

function ago(ms: number): string {
  const s = Math.max(0, Math.round((Date.now() - ms) / 1000));
  // The Mac's keys (ClipEntry.ago), so the time reads in the user's language.
  if (s < 60) return t("just now");
  if (s < 3600) return t("%lldm ago", Math.floor(s / 60));
  if (s < 86_400) return t("%lldh ago", Math.floor(s / 3600));
  return t("%lldd ago", Math.floor(s / 86_400));
}

function sizeLabel(bytes: number): string {
  return bytes >= 1_048_576
    ? `${(bytes / 1_048_576).toFixed(1)} MB`
    : `${Math.max(1, Math.round(bytes / 1024))} KB`;
}

function title(e: ClipEntry): string {
  if (e.kind === "image") return `Image (${sizeLabel(e.bytes)})`;
  const line = e.body.trim().split("\n", 1)[0] ?? "";
  return line === "" ? "Blank" : line;
}

function subtitle(e: ClipEntry): string {
  if (e.kind === "image") return "Image";
  if (/^https?:\/\//.test(e.body)) return "Link";
  const lines = e.body.split("\n").length;
  return lines > 1 ? `Text · ${lines} lines` : "Text";
}

function matches(e: ClipEntry, q: string): boolean {
  if (q === "") return true;
  return (e.kind === "image" ? title(e) : e.body).toLowerCase().includes(q.toLowerCase());
}

/** The thumbnail, drawn from raw RGBA rather than decoded from a PNG. */
function thumb(e: ClipEntry): HTMLElement {
  const canvas = h("canvas", { class: "row-icon" }) as HTMLCanvasElement;
  canvas.width = e.thumbW;
  canvas.height = e.thumbH;
  const ctx = canvas.getContext("2d");
  if (ctx && e.thumb) {
    const bin = atob(e.thumb);
    const data = ctx.createImageData(e.thumbW, e.thumbH);
    for (let i = 0; i < data.data.length && i < bin.length; i++) data.data[i] = bin.charCodeAt(i);
    ctx.putImageData(data, 0, 0);
  }
  return canvas;
}

// ── Chrome ───────────────────────────────────────────────────────────────────

const closeBtn = h("button", { class: "chrome-close", title: t("Close"),
                               onclick: () => void Bridge.closeClipboardWindow() });
const trashBtn = h("button", { class: "chrome-trash", title: t("Forget everything"),
                               onclick: () => void Bridge.clipboardClear().then(refresh) },
                   svg(ICONS.trash, 14));

const pick = (to: Tab) => () => { tab = to; render(); };
const memoryTab = h("button", { class: "tab on", onclick: pick("memory") });
const historyTab = h("button", { class: "tab", onclick: pick("history") });
const favTab = h("button", { class: "tab", onclick: pick("favourites") });

const search = h("input", { class: "search", type: "text", placeholder: t("Search memory…") }) as HTMLInputElement;
search.addEventListener("input", () => { query = search.value; renderList(); });

const list = h("div", { class: "list" });

// The header is the window's title bar: pressed anywhere but its buttons, it
// moves the window, onto another display too.
const chrome = h("div", { class: "chrome" },
    closeBtn,
    h("span", { class: "chrome-icon" }, svg(ICONS.clipboard, 15)),
    h("span", { class: "chrome-title", text: t("Clipboard Manager") }),
    h("span", { class: "spacer" }),
    trashBtn);
chrome.addEventListener("mousedown", (e) => {
  if (e.button === 0 && !(e.target as Element).closest("button")) {
    e.preventDefault();
    void Bridge.dragClipboardWindow();
  }
});

root.append(
  chrome,
  h("div", { class: "tabs" }, memoryTab, historyTab, favTab),
  h("div", { class: "search-wrap" }, h("span", { class: "search-icon" }, svg(ICONS.search, 12)), search),
  h("div", { class: "divider" }),
  list,
);

// ── Rendering ────────────────────────────────────────────────────────────────

function render() {
  if (putBack) {
    stale = true;
    return;
  }
  clear(memoryTab);
  memoryTab.append(svg(QUOTE, 12), h("span", { text: t("Memory") }));

  clear(historyTab);
  historyTab.append(svg(ICONS.timer, 12), h("span", { text: t("History") }));
  const n = entries.length;
  if (n > 0) historyTab.append(h("span", { class: "count", text: String(n) }));

  clear(favTab);
  favTab.append(svg(ICONS.heart, 12), h("span", { text: t("Favorites") }));

  memoryTab.classList.toggle("on", tab === "memory");
  historyTab.classList.toggle("on", tab === "history");
  favTab.classList.toggle("on", tab === "favourites");
  // Forgets what was copied; the Memory is emptied phrase by phrase.
  trashBtn.style.display = tab === "memory" ? "none" : "";
  search.placeholder = tab === "memory" ? t("Search memory…") : t("Search clipboard…");
  renderList();
}

function renderList() {
  if (putBack) {
    stale = true;
    return;
  }
  if (tab === "memory") {
    renderMemory();
    return;
  }
  const showingFavourites = tab === "favourites";
  const shown = entries.filter((e) => (showingFavourites ? e.favourite : true) && matches(e, query));
  clear(list);
  if (shown.length === 0) {
    list.append(h("div", { class: "empty",
      text: query !== "" ? t("Nothing matches.")
          : showingFavourites ? t("Nothing kept yet.")
          : t("Copy something and it shows up here.") }));
    return;
  }
  for (const e of shown) list.append(row(e));
}

function row(e: ClipEntry): HTMLElement {
  const copied = justCopied === e.id;

  const icon = e.kind === "image"
    ? thumb(e)
    : h("span", { class: "row-icon text" },
        svg(/^https?:\/\//.test(e.body) ? ICONS.arrowUpRight : ICONS.doc, 12));

  const acts = h("div", { class: "acts" },
    h("button", { class: `act fav${e.favourite ? " on" : ""}`, title: t("Keep"),
      onclick: (ev: Event) => { ev.stopPropagation(); void Bridge.clipboardToggleFavourite(e.id).then(refresh); } },
      svg(ICONS.heart, 13)),
    h("button", { class: "act copy", title: t("Copy"),
      onclick: (ev: Event) => { ev.stopPropagation(); copy(e); } },
      svg(ICONS.clipboard, 13)),
    h("button", { class: "act del", title: t("Forget"),
      onclick: (ev: Event) => { ev.stopPropagation(); void Bridge.clipboardRemove(e.id).then(refresh); } },
      svg(ICONS.trash, 13)),
  );

  const r = h("div", { class: `row${copied ? " copied" : ""}` },
    icon,
    h("div", { class: "row-text" },
      h("div", { class: "row-title", text: title(e) }),
      h("div", { class: "row-sub", text: copied ? "Copied" : subtitle(e) })),
    h("span", { class: "row-when", text: copied ? "" : ago(e.copiedAt) }),
    acts,
  );
  r.addEventListener("click", () => copy(e));
  return r;
}

/// Puts it back, then says so on the row itself for a moment — the feedback
/// belongs where the eye already is, not in a corner of the window.
function copy(e: ClipEntry) {
  void Bridge.clipboardCopy(e.id).then(() => {
    justCopied = e.id;
    renderList();
    if (justCopiedTimer != null) window.clearTimeout(justCopiedTimer);
    justCopiedTimer = window.setTimeout(() => {
      justCopied = null;
      justCopiedTimer = null;
      void refresh();
    }, 1100);
  });
}

// ── The Memory ───────────────────────────────────────────────────────────────

const draft = h("textarea", { class: "composer-field", rows: "4", id: "memory-draft" }) as HTMLTextAreaElement;
/** A word or two to find the phrase by on the ring; its initials stand in when it is left empty. */
const nickname = h("input", { class: "nickname-field", type: "text", placeholder: t("Nickname (optional)"),
                              "aria-label": t("Nickname (optional)"), "aria-describedby": "nickname-hint",
                              autocomplete: "off", spellcheck: "false" }) as HTMLInputElement;
/** The pill the ring will show for what is typed now. */
const nicknamePreview = h("span", { class: "nickname-pill", title: t("How it shows on the ring") });
const saveBtn = h("button", { class: "composer-save", text: t("Save"), onclick: () => void saveDraft() }) as HTMLButtonElement;
const composer = h("div", { class: "composer" },
  h("label", { class: "composer-label", for: "memory-draft", text: t("Write the phrase you want to keep") }),
  draft,
  h("div", { class: "nickname" },
    h("div", { class: "nickname-box" }, h("span", { class: "nickname-icon" }, svg(TAG, 12)), nickname, nicknamePreview),
    h("div", { class: "nickname-hint", id: "nickname-hint",
      text: t("Up to two words, shown on the ring. Empty, the ring shows the initials.") })),
  h("div", { class: "composer-buttons" },
    h("button", { class: "composer-cancel", text: t("Cancel"), onclick: () => closeComposer() }),
    saveBtn));
// The whole card is the field, as on the Mac: a press on its label or its
// margins puts the cursor at the end of the phrase; the nickname, Cancel and
// Save keep theirs.
composer.addEventListener("mousedown", (e) => {
  const target = e.target as Element;
  if (e.button !== 0 || target === draft || target === nickname || target.closest("button")) return;
  e.preventDefault();
  draft.focus();
  draft.setSelectionRange(draft.value.length, draft.value.length);
});
const showDraft = () => {
  saveBtn.disabled = draft.value.trim() === "";
  nicknamePreview.textContent = badge(draft.value, nickname.value);
};
draft.addEventListener("input", showDraft);
nickname.addEventListener("input", showDraft);
nickname.addEventListener("keydown", (e) => {
  if (e.key === "Enter" && !e.isComposing) { e.preventDefault(); void saveDraft(); }
  if (e.key === "Escape") { e.stopPropagation(); closeComposer(); }
});
draft.addEventListener("keydown", (e) => {
  // Ctrl+Enter saves, Escape puts the composer away rather than the window.
  if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) { e.preventDefault(); void saveDraft(); }
  if (e.key === "Escape") { e.stopPropagation(); closeComposer(); }
});

const newPhrase = h("button", { class: "new-phrase", onclick: () => openComposer(null, "", "") },
  h("span", { class: "new-phrase-icon" }, svg(ICONS.plus, 12)),
  h("span", { text: t("New phrase") }));

function openComposer(id: string | null, text: string, name: string) {
  composing = true;
  editing = id;
  draft.value = text;
  nickname.value = name;
  showDraft();
  renderList();
  draft.focus();
}

function emptyComposer() {
  composing = false;
  editing = null;
  draft.value = "";
  nickname.value = "";
}

function closeComposer() {
  emptyComposer();
  renderList();
}

async function saveDraft() {
  const saved = editing
    ? await Bridge.clipboardEditPhrase(editing, draft.value, nickname.value)
    : await Bridge.clipboardAddPhrase(draft.value, nickname.value);
  if (!saved) return;
  emptyComposer();
  await refresh();
}

function phraseTitle(text: string): string {
  return text.split("\n").map((l) => l.trim()).find((l) => l !== "") ?? "";
}

function renderMemory() {
  clear(list);
  list.append(composing ? composer : newPhrase);
  const shown = phrases.filter((p) => query === "" || phraseMatches(p, query));
  // A search shows some of the phrases: there is no order to change there.
  const movable = query === "" && shown.length > 1;
  const rows = h("div", { class: `phrases${movable ? " movable" : ""}` }, ...shown.map(phraseRow));
  if (movable) shown.forEach((p, k) => makeMovable(rows, k, p.id));
  list.append(rows);
  if (movable) shown.forEach((p, k) => glide(rows.children[k] as HTMLElement, p.id));
  const note = query !== "" && shown.length === 0 ? t("Nothing matches.")
    : phrases.length === 0 ? (composing ? "" : t("Write down a phrase to keep it here, then copy it whenever you need it."))
    : t("Click a phrase to copy it and paste it wherever you want. Drag it to change the order, which the ring follows. Phrases are kept on this computer.");
  if (note) list.append(h("div", { class: "memory-note", text: note }));
}

function phraseRow(p: MemoryPhrase): HTMLElement {
  const copied = justCopied === p.id;
  const lines = p.text.split("\n").length;
  const sub = copied ? t("Copied") : lines > 1 ? t("Phrase · %lld lines", lines) : t("Phrase");
  const acts = h("div", { class: "acts" },
    h("button", { class: "act", title: t("Edit"), "aria-label": t("Edit"),
      onclick: (ev: Event) => { ev.stopPropagation(); openComposer(p.id, p.text, p.nickname ?? ""); } },
      svg(PENCIL, 13)),
    h("button", { class: "act copy", title: t("Copy"), "aria-label": t("Copy"),
      onclick: (ev: Event) => { ev.stopPropagation(); copyPhrase(p); } },
      svg(ICONS.clipboard, 13)),
    h("button", { class: "act del", title: t("Delete"), "aria-label": t("Delete"),
      onclick: (ev: Event) => { ev.stopPropagation(); void Bridge.clipboardRemovePhrase(p.id).then(refresh); } },
      svg(ICONS.trash, 13)),
  );
  const r = h("div", { class: `row${copied ? " copied" : ""}` },
    // Pointed at, the grip that says it can be dragged.
    h("span", { class: "row-icon phrase" },
      h("span", { class: "phrase-quote" }, svg(QUOTE, 12)), h("span", { class: "phrase-grip" }, svg(GRIP, 13))),
    h("div", { class: "row-text" },
      h("div", { class: "row-title", text: phraseTitle(p.text) }),
      h("div", { class: "row-sub" },
        p.nickname && !copied ? h("span", { class: "row-nickname", text: p.nickname }) : null,
        h("span", { text: sub }))),
    h("span", { class: "row-when", text: copied ? "" : ago(p.savedAt) }),
    acts,
  );
  r.addEventListener("click", () => copyPhrase(p));
  return r;
}

// ── Reordering ───────────────────────────────────────────────────────────────

/** `.row`'s height, which a row steps aside by. */
const ROW = 46;
/** Pressed and moved further than this, a row is dragged; less, it is clicked. */
const DRAG_FROM = 4;
/** Puts the held row back. While one is, the list is not drawn again under the pointer. */
let putBack: (() => void) | null = null;
/** Something arrived meanwhile. */
let stale = false;

/** How a row gets to its place, the ones that step aside (clipboard.css) and the one let go alike: the Mac's `.smooth(duration: 0.25)`. */
const GLIDE_MS = 300;
const GLIDE = "cubic-bezier(0.25, 0.3, 0.15, 1)";
/** The rows on their way to their places since one was let go: how far each still was from its own then. */
let gliding: { since: number; dropped: string; from: Map<string, number> } | null = null;

/** Row `from` follows the pointer; the rows it passes step aside, and where it is let go it glides into its place. */
function makeMovable(rows: HTMLElement, from: number, id: string) {
  const row = rows.children[from] as HTMLElement;
  row.addEventListener("pointerdown", (down) => {
    if (down.button !== 0 || putBack || (down.target as Element).closest("button")) return;
    const top = list.scrollTop;
    const count = rows.children.length;
    let to = from;
    /** How far the press had gone when it became a drag. Null: still a click. */
    let grabbed: number | null = null;
    // The pointer is this row's until it is let go, over the others and off
    // the window.
    row.setPointerCapture(down.pointerId);

    const move = (e: PointerEvent) => {
      const gone = e.clientY - down.clientY + list.scrollTop - top;
      if (grabbed === null) {
        if (Math.abs(gone) <= DRAG_FROM) return;
        // From where it became a drag, so the row does not start with a jump.
        grabbed = Math.sign(gone) * DRAG_FROM;
        rows.classList.add("reordering");
        row.classList.add("lifted");
      }
      const by = gone - grabbed;
      row.style.transform = `translateY(${carried(from, by, ROW, count)}px)`;
      const was = to;
      to = landing(from, by, ROW, count, was);
      if (to === was) return;
      [...rows.children].forEach((other, k) => {
        if (k === from) return;
        const aside = from < k && k <= to ? -ROW : to <= k && k < from ? ROW : 0;
        (other as HTMLElement).style.transform = aside === 0 ? "" : `translateY(${aside}px)`;
      });
    };
    const end = (keep: boolean) => {
      row.removeEventListener("pointermove", move);
      row.removeEventListener("pointerup", drop);
      row.removeEventListener("lostpointercapture", cancel);
      putBack = null;
      const redraw = grabbed !== null || stale;
      stale = false;
      if (grabbed !== null) {
        // The click that ends every press is not a choice after a drag.
        row.addEventListener("click", (click) => click.stopImmediatePropagation(), { capture: true, once: true });
        // Drawn in its new place at once, each row from where it is now.
        const before = phrases.map((p, k) => [p.id, topOf(rows, k)] as const);
        if (keep && to !== from) {
          phrases = moved(phrases, from, to);
          void Bridge.clipboardMovePhrase(id, to).then(refresh);
        }
        const place = new Map(phrases.map((p, k) => [p.id, k * ROW]));
        gliding = { since: performance.now(), dropped: id,
                    from: new Map(before.map(([p, y]) => [p, y - (place.get(p) ?? y)])) };
      }
      if (redraw) render();
    };
    const drop = () => end(true);
    const cancel = () => end(false);
    putBack = cancel;
    row.addEventListener("pointermove", move);
    row.addEventListener("pointerup", drop);
    row.addEventListener("lostpointercapture", cancel);
  });
}

/** Where row `k` is seen now, midway to its place or not. */
function topOf(rows: HTMLElement, k: number): number {
  return rows.children[k].getBoundingClientRect().top - rows.getBoundingClientRect().top;
}

/** Takes a row the rest of the way to its place. The list may be drawn again meanwhile: it goes on from where it was. */
function glide(row: HTMLElement, id: string) {
  if (!gliding) return;
  const gone = performance.now() - gliding.since;
  if (gone >= GLIDE_MS) {
    gliding = null;
    return;
  }
  const from = gliding.from.get(id) ?? 0;
  if (id === gliding.dropped) {
    row.classList.add("dropped");
    row.style.animationDelay = `${-gone}ms`;
    window.setTimeout(() => row.classList.remove("dropped"), GLIDE_MS - gone);
  }
  if (Math.abs(from) < 0.5) return;
  row.animate([{ transform: `translateY(${from}px)` }, { transform: "none" }], { duration: GLIDE_MS, easing: GLIDE })
    .currentTime = gone;
}

function copyPhrase(p: MemoryPhrase) {
  void Bridge.clipboardCopyPhrase(p.id).then((ok) => {
    if (!ok) return;
    justCopied = p.id;
    renderList();
    if (justCopiedTimer != null) window.clearTimeout(justCopiedTimer);
    justCopiedTimer = window.setTimeout(() => {
      justCopied = null;
      justCopiedTimer = null;
      renderList();
    }, 1100);
  });
}

async function refresh() {
  const [got, memory] = await Promise.all([Bridge.clipboardEntries(), Bridge.clipboardMemory()]);
  [entries] = got ?? [[]];
  phrases = memory ?? [];
  render();
}

// Escape closes, the way a popover behaves; with a phrase held, it only puts
// it back.
window.addEventListener("keydown", (e) => {
  if (e.key !== "Escape" || e.defaultPrevented) return;
  if (putBack) putBack();
  else void Bridge.closeClipboardWindow();
});

void onEvent("clipboard-changed", () => void refresh());
// The radial menu opens the manager on its Memory, whatever tab it was left on.
void onEvent<string>("clipboard-tab", (to) => {
  if (to === "memory" || to === "history" || to === "favourites") tab = to;
  void refresh();
});
void refresh();
// Opening the manager is the clearest statement that you want the clipboard
// kept, so watching starts here rather than needing a second decision.
void Bridge.clipboardSetWatching(true);
search.focus();
