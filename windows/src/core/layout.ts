// Island geometry — ported from IslandTypes.swift + IslandWindowController.islandSize
// + IslandRootView.botPosition. All values are logical pixels, identical to the
// macOS app's points.

// Type-only, so nothing is imported at runtime and the two modules stay
// acyclic: state.ts already imports this one.
import type { HomeContent } from "./state";
import type { Form } from "./anchor";

export type IslandMode = "hidden" | "compact" | "expanded";

export type IslandViewName =
  | "overview"
  | "empty"
  | "approval"
  | "question"
  | "error"
  | "finished"
  | "confused"
  | "upload"
  | "uploading"
  | "choose"
  | "mail"
  | "prompt"
  | "searching"
  | "result"
  | "note"
  | "message"
  | "greeting"
  | "integrations"
  | "messages"
  /** "New message": pick somebody, then write — from a mascot's fan on the app ring. */
  | "compose"
  /**
   * Writing to one person on the message card's own shape — where a person on
   * the ring's Mattermost or Ato fan leads (`writesOnCard`). `.direct` on the Mac.
   */
  | "direct"
  | "timer"
  | "media"
  | "agenda"
  | "hydration"
  | "sip"
  /** A notice from Jarvis, his summary of the day, or the list of what waits. */
  | "jarvis"
  /** "A new version is here" — the updater's notification card. */
  | "update"
  /** "I'm back! I learned a trick" — what this version brought (views/news.ts). */
  | "news" | "newYear"
  // The two screens: ChatGPT's own page, from the chat tab, and the site, from
  // its tab and its disc on the ring. The page itself is a native webview Rust
  // lays over the card these views draw (island/pageHost.ts).
  | "webchat"
  | "web";

export type BotStateName =
  | "idle"
  | "working"
  | "thinking"
  | "searching"
  | "approval"
  | "question"
  | "error"
  | "finished"
  | "ratelimit"
  | "sleeping"
  | "dizzy";

export type BotEmoteName = "love" | "surprised" | "proud" | "wink" | "yawn" | "happy" | "annoyed";

export type AgentLayoutMode = "none" | "grid" | "pills" | "column";

/** Whether a view is a card or a screen — `IslandSizeClass`. */
export type IslandSizeClass = "standard" | "large";

export interface ViewLayout {
  height: number;
  botX: number;
  botY: number | null; // null = auto-centred
  botDiameter: number;
  agentMode: AgentLayoutMode;
  /**
   * How wide this view wants the island: `EXPANDED_W`, the width every card
   * is laid out against, unless a view says otherwise — which is why every
   * card is silent here, as on the Mac.
   */
  width?: number;
  /**
   * `"large"` makes the numbers above floors: the island takes the size of a
   * screen rather than a card (`DEFAULT_LARGE_SIZE`), and holds itself open
   * while it is on one — see `isScreen`.
   */
  sizeClass?: IslandSizeClass;
}

// The window is a fixed size, like the macOS panel; the island is
// drawn inside it, against whichever edge and corner the `position` preference
// picks — see core/anchor.ts, which owns that arithmetic.
// 640 of island and 60 either side, which is what a column of edge buttons
// needs: 34 of disc and 10 of clear air, with a little left over. A centred
// island is the tight case — against a corner the whole 120 is on one side.
export const PANEL_W = 760;
// Tall enough to hold the tallest thing the island draws plus the ring of
// buttons hanging off it: a message card let out to `MESSAGE_EXPANDED_CAP`
// (650) with a bottom row of edge buttons reaching `islandH + GAP + DIAMETER/2
// + DIAMETER/2` = 44 below it. The window is transparent and click-through
// everywhere the island is not, so the extra height costs nothing and is never
// seen; what it buys is a card that is not cut off at the knees. Rust holds the
// same two numbers — src-tauri/src/island.rs — and so does
// tests/IslandAnchorTests.swift, which is what checks that they agree.
export const PANEL_H = 700;

// No notch on a PC: these are the hidden/compact sizes from docs/SPEC.md.
export const NOTCH_W = 184;
export const NOTCH_H = 32;
export const COMPACT_W = 288; // NOTCH_W + 104
export const EXPANDED_W = 640;

export const ROUNDED_CORNER = 14; // hidden / compact
export const EXPANDED_CORNER = 22;

/**
 * What a screen gets when nobody has said otherwise — the Mac's
 * `IslandConst.defaultLargeSize`. Its "Big screen" preference (WC-20) is not
 * on this platform yet, so this is the size every screen takes here: ChatGPT
 * and the site are both `max(their layout, this)`, 600 × 650, as they are on
 * a Mac that never touched the sliders.
 */
export const DEFAULT_LARGE_SIZE = { w: 600, h: 650 } as const;

/** Invisible hover strip that wakes the island when hidden. */
export const WAKE_STRIP_W = 240;
export const WAKE_STRIP_H = 6;

/**
 * A docked island hidden: a strip this wide along the side, as long as the tab
 * — the Mac's `islandSize` for a hidden tab. Unlike the wake strip it is drawn.
 */
export const DOCK_STRIP_W = 4;

/**
 * The docked tab: 56 wide, and as tall as the column of 34 px slots it holds
 * between its two 37 px shoulders — `tabHeight` in core/tab.ts, written out
 * because this file imports nothing at run time (the parity suites load it on
 * its own); tests/island-tab.ts holds the two to each other. `TAB_H` is the
 * tab with nothing pinned, Mochi and the "+", which `DEFAULT_TAB` in
 * core/anchor.ts and `tab::DEFAULT_TAB` in Rust repeat.
 */
export const TAB_W = 56;
export const DEFAULT_TAB_SLOTS = 2;
export function tabHeight(slots: number): number {
  const n = Math.min(Math.max(slots, 1), 12);
  return 47 + 54 * (n - 1) + 14 + 37;
}
export const TAB_H = tabHeight(DEFAULT_TAB_SLOTS);

/**
 * The resting island laid out — `IslandRestingLayout`: a bar lying along an
 * edge, or the same bar stood up as a docked tab. Taller than it is wide means
 * standing up: Mochi goes to the top of the tab and what the bar keeps on its
 * right goes under him.
 */
export function restingLayout(w: number, h: number) {
  const isVertical = h > w;
  const thickness = isVertical ? w : h;
  return {
    isVertical,
    thickness,
    /** 20 at the bar's 32, as it has always been. */
    botDiameter: Math.min(Math.max(20, thickness - 18), Math.max(0, thickness - 6)),
    miniGridScale: Math.min(1, Math.max(0, thickness - 4) / 28),
    /** Where Mochi sits: 40 in from the bar's left end, or near the top of a tab. */
    botCenter: isVertical ? { x: w / 2, y: thickness / 2 + 6 } : { x: 40, y: h / 2 },
    /**
     * Where the bar's right-hand side goes — the mini grid, the timer, the
     * glass of water: 40 in from the right end, or near the bottom of a tab.
     */
    contentCenter: isVertical
      ? { x: w / 2, y: h - thickness / 2 - 6 }
      : { x: w - 40, y: h / 2 },
  };
}

export const VIEW_LAYOUTS: Record<IslandViewName, ViewLayout> = {
  overview: { height: 160, botX: 68, botY: null, botDiameter: 58, agentMode: "pills" },
  empty: { height: 160, botX: 70, botY: null, botDiameter: 62, agentMode: "none" },
  approval: { height: 160, botX: 62, botY: null, botDiameter: 56, agentMode: "column" },
  question: { height: 160, botX: 62, botY: null, botDiameter: 56, agentMode: "column" },
  error: { height: 160, botX: 62, botY: null, botDiameter: 58, agentMode: "column" },
  finished: { height: 160, botX: 62, botY: null, botDiameter: 58, agentMode: "column" },
  confused: { height: 160, botX: 76, botY: null, botDiameter: 66, agentMode: "column" },
  upload: { height: 176, botX: 140, botY: 104, botDiameter: 62, agentMode: "column" },
  // botY 103 = bar top (42 + 58) + 3, so the dot really rides the bar. The Swift
  // layout says 118 while its own comment says 103; the comment matches the spec.
  uploading: { height: 176, botX: 46, botY: 103, botDiameter: 20, agentMode: "none" },
  choose: { height: 176, botX: 60, botY: 101, botDiameter: 52, agentMode: "column" },
  mail: { height: 240, botX: 56, botY: null, botDiameter: 46, agentMode: "column" },
  prompt: { height: 160, botX: 52, botY: null, botDiameter: 44, agentMode: "column" },
  searching: { height: 160, botX: 52, botY: null, botDiameter: 44, agentMode: "column" },
  result: { height: 160, botX: 52, botY: null, botDiameter: 44, agentMode: "column" },
  note: { height: 160, botX: 60, botY: null, botDiameter: 50, agentMode: "column" },
  // The message pop-up: same body as approval/question, because it is the same
  // shape — someone is waiting on you and the card has a field to answer in.
  message: { height: 160, botX: 62, botY: null, botDiameter: 56, agentMode: "column" },
  // The pills, moved off the overview so it shows one thing. Taller than 160
  // because they get the full width here instead of a 278 px column.
  integrations: { height: 176, botX: 54, botY: null, botDiameter: 44, agentMode: "none" },
  // Timer: presets or a running countdown, inside the same 160 as the other
  // non-chat views.
  // Taller than the 160 law: the tiles, their labels and the buttons do not fit
  // in it, and the presets sit beside them.
  timer: { height: 190, botX: 54, botY: null, botDiameter: 46, agentMode: "none" },
  // Not a tab: what Home measures itself by while the player is on it — see
  // `layoutTwin`. `botDiameter: 0` steps Mochi out of the gutter, which is
  // exactly where the album artwork goes; his mini self sits on its corner
  // instead. Taller than the 160 law because the card is artwork, two lines, a
  // scrubber and transport.
  media: { height: 190, botX: 0, botY: null, botDiameter: 0, agentMode: "none" },
  // The one view that is a stack rather than a card, at mail's height: a list
  // nobody can scroll through is only the card again.
  //
  // The only card with no gutter. A list is read down a column of names and
  // times, and 108 px of margin on every row buys nothing — so Mochi leaves the
  // margin and rides the header line instead, beside the service's name. x 72
  // is the slot the header opens for him after the back chevron; y 62 is that
  // row's centre. Not the Swift view's 65: `.tab` is 30 wide here against
  // SwiftUI's 24, so the slot lands 7 further right. Measured, not ported.
  messages: { height: 240, botX: 72, botY: 62, botDiameter: 24, agentMode: "column" },
  // "New message": the list's geometry, Mochi on the header line after the
  // back chevron, for the same reason and at the same measured x.
  compose: { height: 240, botX: 72, botY: 62, botDiameter: 24, agentMode: "column" },
  // Writing to one person is the message card's geometry exactly, so the two
  // read as one card going either way. `islandSize` grows it by what is typed
  // through `messageCardHeight`, as it does a long message.
  direct: { height: 160, botX: 62, botY: null, botDiameter: 56, agentMode: "column" },
  // Today's meetings from the commercial panel: the list's geometry, Mochi on
  // the header line. x 36, not the list's 72: a tab has no back chevron in
  // front of his seat (the 30 px button and its 6 px gap).
  agenda: { height: 240, botX: 36, botY: 62, botDiameter: 24, agentMode: "column" },
  // Jarvis is his own mascot, drawn by the card, so Mochi steps out as he does
  // for the player. The height is the least of them; `jarvisExtraHeight` adds
  // the reasons, the texts, the day and the list.
  jarvis: { height: 160, botX: 62, botY: null, botDiameter: 0, agentMode: "none" },
  // Hydration: the glass, today's count and the portions, at the lists' height
  // because the card has five rows to hold. Mochi keeps a gutter here — he is
  // the glass that fills — and x 64 is the middle of it: the card's 10 px inset
  // and half of the 108 px the gutter is wide.
  hydration: { height: 240, botX: 64, botY: null, botDiameter: 54, agentMode: "none" },
  // The reminder itself: one question and two buttons, so only a little taller
  // than the 160 law — the buttons sit under two lines rather than beside them.
  sip: { height: 170, botX: 64, botY: null, botDiameter: 54, agentMode: "none" },
  // The update card: the reminder's shape — two lines and a row of buttons, or
  // the download bar — so the reminder's numbers.
  update: { height: 170, botX: 64, botY: null, botDiameter: 54, agentMode: "none" },
  // What this version brought: the update card's shape, with two buttons and
  // nothing on the right.
  news: { height: 160, botX: 62, botY: null, botDiameter: 56, agentMode: "none" },
  // The turn of the year: ten numbers, then the year, and taller by the recap
  // under it when there is one. No Mochi seat: the card draws him itself, in
  // his party hat.
  newYear: { height: 150, botX: 82, botY: 78, botDiameter: 0, agentMode: "none" },
  greeting: { height: 150, botX: 320, botY: 90, botDiameter: 0, agentMode: "none" },
  // ChatGPT: a screen, not a card. 600 × 650 on the Mac's table, and the Mac's
  // placement: the island's Mochi steps out (`botDiameter: 0`), shrinking to
  // nothing on his springs as he heads for the corner, while a Mochi of the
  // row's own — a 34 × 34 canvas in views/screens.ts — arrives with the view.
  webchat: {
    height: 650, botX: 0, botY: 0, botDiameter: 0, agentMode: "none",
    width: 600, sizeClass: "large",
  },
  // The site: a screen that draws its own header over the island's, so Mochi
  // steps out of it altogether, the way greeting and media already do.
  web: {
    height: 600, botX: 0, botY: 0, botDiameter: 0, agentMode: "none",
    width: 600, sizeClass: "large",
  },
};

/**
 * A screen rather than a card: somewhere the user went, which takes the size
 * of a screen and stays until they leave it — `IslandView.isScreen`. The island
 * holds itself open while one is up, and no card or alert replaces it.
 */
export function isScreen(view: IslandViewName): boolean {
  return VIEW_LAYOUTS[view].sizeClass === "large";
}

// The upload views above are only the fallback geometry. Once a file is actually
// dropped the whole sequence — Mochi included — is drawn by src/upload, which
// owns its own constants (USC) straight from UploadSequenceEngine.swift.

/** Chat view grows with the conversation — IslandContainer.chatPromptHeight. */
export function chatPromptHeight(messageCount: number): number {
  return Math.min(300, 240 + messageCount * 40);
}

/** A 26 px row of chips plus the 6 px the card puts between its rows. */
export const CHIP_ROW_HEIGHT = 32;
/** One line of small red text, when a file was turned away. */
export const CHIP_NOTICE_HEIGHT = 14;
/**
 * That line with no chips over it, for the only file dropped: the line, and the
 * 6 px the card puts between its rows. `IslandView.loneNoticeHeight`.
 */
export const LONE_NOTICE_HEIGHT = 20;

/** The two lines the card already keeps for the body: 2 × 13 px × 1.35. */
export const MESSAGE_BODY_TWO_LINES = 36;

/**
 * The emoji under a message card's reply bar, and what they add to the card —
 * the twin of `IslandView.emojiTrayHeight(canReply:open:)`. The row of ten is
 * 36 with the 8 above it; open on all of them it is 190 more: a line, the
 * search and the list. Nothing for a message that cannot be answered.
 */
export const EMOJI_TRAY_HEIGHT = 44;
export const EMOJI_TRAY_OPEN_HEIGHT = 190;

export function emojiTrayHeight(canReply: boolean, open: boolean): number {
  if (!canReply) return 0;
  return EMOJI_TRAY_HEIGHT + (open ? EMOJI_TRAY_OPEN_HEIGHT : 0);
}

/**
 * A received voice message's player — a 28 px play button and the bar with
 * its times under it — and the gap to the transcript below. The Mac's
 * `MessageBodyMetrics.voicePlayerHeight` and `voiceGap`.
 */
export const VOICE_PLAYER_HEIGHT = 34;
export const VOICE_GAP = 6;
/** The room the transcript keeps clear of its scrollbar. */
export const VOICE_SCROLLER_ROOM = 12;
/**
 * The files row on the message card: a 28 px icon, and the name over the type
 * and size. The Mac's `MessageBodyMetrics.fileRowHeight`.
 */
export const FILE_ROW_HEIGHT = 34;

/**
 * A received photo on the message card — the twin of `InboxPhoto`'s layout
 * on the Mac. The tallest it gets, the shortest, the gap to what was written
 * with it, and the shape assumed when the server gave no size.
 */
export const PHOTO_MAX_HEIGHT = 300;
export const PHOTO_MIN_HEIGHT = 72;
export const PHOTO_CAPTION_GAP = 6;
export const PHOTO_FALLBACK_ASPECT = 4 / 3;

/** Whether a photo's size is known. Until it is, the card assumes a shape. `InboxPhoto.isMeasured`. */
export function photoMeasured(photo: { pixelWidth: number; pixelHeight: number }): boolean {
  return photo.pixelWidth > 0 && photo.pixelHeight > 0;
}

/**
 * The box a photo is drawn in on a card `maxWidth` wide — the twin of
 * `InboxPhoto.displaySize`, checked against it by tests/inbox-photo-parity.ts.
 *
 * Whole pixels, so the window, the card and Mochi agree. Never larger than the
 * photo itself: a small image blown up to fill the card looks broken.
 */
export function photoDisplaySize(
  pixelWidth: number,
  pixelHeight: number,
  maxWidth: number,
): { w: number; h: number } {
  const known = photoMeasured({ pixelWidth, pixelHeight });
  const aspect = known ? pixelWidth / pixelHeight : PHOTO_FALLBACK_ASPECT;
  let height = Math.min(PHOTO_MAX_HEIGHT, maxWidth / aspect);
  if (known) height = Math.min(height, pixelHeight);
  height = Math.max(height, PHOTO_MIN_HEIGHT);
  const width = Math.min(maxWidth, height * aspect);
  return { w: Math.round(width), h: Math.round(height) };
}

/**
 * The column a photo and its caption are laid out in — the twin of
 * `MessageBodyMetrics.photoWidth`. `messageBodyWidth` takes the gutters off
 * the island's width, but the card sits 10 px in from each side of the island,
 * so the column inside it is 20 px narrower; a photo frame as wide as
 * `messageBodyWidth` would poke out past the reply bar.
 */
export function photoColumnWidth(hideCharacters: boolean): number {
  return messageBodyWidth(hideCharacters) - 2 * 10;
}

/**
 * How tall the message card may get with the whole message on it.
 *
 * The Mac's `IslandView.fullBodyCap` — the height its ChatGPT view takes,
 * `IslandConst.defaultLargeSize.height`, which is `DEFAULT_LARGE_SIZE` here now
 * that ChatGPT is a view in this island too. `PANEL_H` is sized to hold it.
 */
export const MESSAGE_EXPANDED_CAP = DEFAULT_LARGE_SIZE.h;

/**
 * The width the message body wraps in: the island, less the Mochi gutter — or
 * the card's own inset when there is no character to leave room for — and the
 * 16 the card keeps on the right. The twin of
 * `MessageBodyMetrics.contentWidth`.
 */
export function messageBodyWidth(hideCharacters: boolean): number {
  return EXPANDED_W - (hideCharacters ? 16 : 116) - 16;
}

/**
 * How tall a reply card has to be to show what is attached to it, and what was
 * written in it — the twin of `IslandView.messageHeight`.
 *
 * 160 with nothing staged and a body inside its two lines, which is the height
 * the card has always had. A chip row is only ever one row — the chips scroll
 * sideways rather than wrapping — so that is a single step, not a per-file sum.
 * `bodyOverflow` is how far past those two lines the message runs, zero
 * whenever the preference that allows it is off.
 */
export function messageCardHeight(
  attachmentCount: number,
  notice: boolean,
  bodyOverflow = 0,
): number {
  const base = VIEW_LAYOUTS.message.height;
  const chips = attachmentCount > 0
    ? CHIP_ROW_HEIGHT + (notice ? CHIP_NOTICE_HEIGHT : 0)
    : (notice ? LONE_NOTICE_HEIGHT : 0);
  return Math.min(base + chips + Math.max(0, bodyOverflow), MESSAGE_EXPANDED_CAP);
}

/**
 * What the card for writing to somebody holds past its three rows: the words
 * being written, past their two lines, and the emoji, which it always has — it
 * is opened to write, so there is always a field for one to go in.
 * `IslandView.writingOverflow` on the Mac.
 */
export function writingOverflow(draft: number, emojisOpen: boolean): number {
  return Math.max(0, draft) + emojiTrayHeight(true, emojisOpen);
}

/**
 * How far past two lines the words themselves go: what they asked for, up to
 * what the cap leaves them, past which they scroll. `IslandView.writingRoom`.
 */
export function writingRoom(
  draft: number, emojisOpen: boolean, attachmentCount: number, notice: boolean,
): number {
  const height = (words: number) =>
    messageCardHeight(attachmentCount, notice, writingOverflow(words, emojisOpen));
  return height(draft) - height(0);
}

/**
 * Which view's layout a view is measured by — port of `IslandView.layoutTwin`.
 *
 * Home is the only one that varies: it can be holding the timer, and the timer
 * needs the room its own tab gets. Expressed as a twin rather than a second
 * height table so geometry and the Mochi placement agree without each
 * remembering the exception.
 */
export function layoutTwin(
  view: IslandViewName,
  home: HomeContent,
  player = false,
): IslandViewName {
  if (view !== "overview") return view;
  if (home === "timer") return "timer";
  // Home holding the player takes the player's geometry, the same way.
  if (player) return "media";
  return view;
}

export function islandSize(
  mode: IslandMode,
  view: IslandViewName,
  chatCount = 0,
  home: HomeContent = "automatic",
  attachments = 0,
  notice = false,
  player = false,
  bodyOverflow = 0,
  large: { w: number; h: number } = DEFAULT_LARGE_SIZE,
  form: Form = "bar",
  tabSlots = DEFAULT_TAB_SLOTS,
): { w: number; h: number } {
  // Docked against a side, the resting island stands up as a tab as tall as
  // what it holds, and hides as a strip along the edge — the Mac's own rule,
  // the notch's idea of folding into the bezel turned on its side.
  if (form === "tab" && mode !== "expanded") {
    const h = tabHeight(tabSlots);
    return mode === "hidden" ? { w: DOCK_STRIP_W, h } : { w: TAB_W, h };
  }
  switch (mode) {
    case "hidden":
      // No notch to hide inside on a PC: the island retracts to zero height and
      // slides into the screen edge it is anchored to, instead of sitting there
      // as a bar. Which edge that is only changes where the zero-height line is.
      return { w: NOTCH_W, h: 0 };
    case "compact":
      return { w: COMPACT_W, h: NOTCH_H };
    case "expanded": {
      const twin = layoutTwin(view, home, player);
      // A reply card with files on it, or with a message too long for its two
      // lines, is the one non-chat view that is not its table height. Asked
      // here so every caller gets the same answer. Home counts: it holds the
      // same card, and `bodyOverflow` is already zero unless it is actually
      // showing a message.
      // Writing to one person is the same card going the other way, grown by
      // what is typed rather than by what arrived.
      if (twin === "message" || twin === "direct"
          || (twin === "overview" && (attachments > 0 || bodyOverflow > 0))) {
        return { w: EXPANDED_W, h: messageCardHeight(attachments, notice, bodyOverflow) };
      }
      const layout = VIEW_LAYOUTS[twin];
      const w = layout.width ?? EXPANDED_W;
      // A screen's numbers are floors: it takes the size screens take.
      if (layout.sizeClass === "large") {
        return { w: Math.max(w, large.w), h: Math.max(layout.height, large.h) };
      }
      // A Jarvis card is as tall as what it says: `bodyOverflow` is over the 160.
      // The year's is what its recap takes.
      if (twin === "jarvis" || twin === "newYear") return { w, h: layout.height + bodyOverflow };
      const h = view === "prompt"
        ? chatPromptHeight(chatCount)
        : layout.height;
      return { w, h };
    }
  }
}

export interface BotPlacement {
  cx: number;
  cy: number;
  diameter: number;
  opacity: number;
}

/**
 * IslandRootView.botPosition — cy is measured from the island's top edge.
 *
 * `tabMochi` is which slot of a docked tab Mochi stands in — he can be
 * dragged down the column like any other button — or null when he has been
 * right-clicked off it, where there is nothing of him to draw.
 */
export function botPosition(
  mode: IslandMode,
  rawView: IslandViewName,
  islandH: number,
  uploadProgress = 0,
  home: HomeContent = "automatic",
  player = false,
  form: Form = "bar",
  tabMochi: number | null = 0,
): BotPlacement {
  const view = layoutTwin(rawView, home, player);
  // Stood up as a docked tab: Mochi in his slot of the column, a 34 px disc
  // 47 down the midline and 54 apart (`slotCenter` and `DISC` in core/tab.ts,
  // written out for the same reason as `tabHeight`), and nowhere at all in
  // the strip a hidden tab folds into — there is no room for him there.
  if (form === "tab" && mode !== "expanded") {
    if (mode === "hidden" || tabMochi == null) {
      return { cx: (mode === "hidden" ? DOCK_STRIP_W : TAB_W) / 2, cy: islandH / 2, diameter: 0, opacity: 0 };
    }
    return { cx: TAB_W / 2, cy: 47 + 54 * tabMochi, diameter: 34, opacity: 1 };
  }
  switch (mode) {
    case "hidden":
      return { cx: 46, cy: 16, diameter: 6, opacity: 0 };
    case "compact":
      return { cx: 40, cy: 16, diameter: 20, opacity: 1 };
    case "expanded": {
      const layout = VIEW_LAYOUTS[view];
      if (view === "uploading") {
        return {
          cx: 36 + uploadProgress * 526,
          cy: layout.botY ?? 103,
          diameter: layout.botDiameter,
          opacity: 1,
        };
      }
      if (layout.botY != null) {
        return { cx: layout.botX, cy: layout.botY, diameter: layout.botDiameter, opacity: 1 };
      }
      // Centre of the fixed 84 pt card (8 pt top inset + 34 pt header → content at y = 42)
      const headerBottom = 42;
      const cardH = 84;
      // A message card that grew to hold its text grows downwards, and Mochi
      // follows it half way.
      //
      // Not all the way: centring him in the whole 650 puts him level with the
      // middle of a paragraph, a long way under the name he belongs to. Not at
      // all either, which is where he was — pinned at the top of a card three
      // times his height, looking like he had been left behind by it. Half of
      // the growth reads as him sitting with the message rather than above it,
      // and still keeps him nearer the top than the bottom.
      const grown = Math.max(0, islandH - layout.height);
      const centreIn = Math.min(islandH, layout.height + grown / 2);
      const cy = headerBottom + (centreIn - headerBottom - cardH) / 2 + cardH / 2;
      return { cx: layout.botX, cy, diameter: layout.botDiameter, opacity: 1 };
    }
  }
}

export function botGlowColor(s: BotStateName): string {
  switch (s) {
    case "working":
      return "#3B9EFF";
    case "thinking":
      return "#A78BFA";
    case "searching":
      return "#6366F1";
    case "approval":
      return "#F5A524";
    case "error":
      return "#F4505E";
    case "finished":
      return "#34D399";
    case "ratelimit":
      return "#F59E0B";
    default:
      return "#FFFFFF";
  }
}

export function botGlowOpacity(s: BotStateName): number {
  switch (s) {
    case "idle":
    case "sleeping":
      return 0.15;
    case "dizzy":
      return 0;
    default:
      return 0.65;
  }
}

// Project colours (IslandConst.projectColors)
const PROJECT_COLORS: Record<string, string> = {
  korus: "#FF5A4E",
  "sbe hub": "#2EC4A0",
  "morning ai brief": "#F29B38",
  "publication ig": "#7C5CFF",
  "ig post": "#7C5CFF",
  "louisraille.fr": "#38BDF8",
  louisraille: "#38BDF8",
  "notch buddy": "#EC4899",
  "notch-buddy": "#EC4899",
  notchbuddy: "#EC4899",
};

const FALLBACK_COLORS = ["#22C55E", "#EAB308", "#60A5FA", "#E879F9"];

export function colorForProject(name: string): string {
  const key = name.toLowerCase().trim();
  const exact = PROJECT_COLORS[key];
  if (exact) return exact;
  for (const [k, c] of Object.entries(PROJECT_COLORS)) {
    if (key.startsWith(k) || key.includes(k)) return c;
  }
  let hash = 0;
  for (let i = 0; i < name.length; i++) hash = (hash * 31 + name.charCodeAt(i)) | 0;
  return FALLBACK_COLORS[Math.abs(hash) % FALLBACK_COLORS.length];
}

// Card wash colours (CardBackground.washColor)
export type Wash = "red" | "green" | "pink" | "amber" | "cyan" | "indigo" | "soft" | null;

export function washRGBA(wash: Wash): string {
  switch (wash) {
    case "red":
      return "rgba(244,80,94,0.55)";
    case "green":
      return "rgba(52,211,153,0.5)";
    case "pink":
      return "rgba(244,114,182,0.55)";
    case "amber":
      return "rgba(245,165,36,0.42)";
    case "cyan":
      return "rgba(34,211,238,0.38)";
    case "indigo":
      return "rgba(99,102,241,0.5)";
    case "soft":
      return "rgba(255,255,255,0.08)";
    default:
      return "rgba(0,0,0,0)";
  }
}
