// Thin wrapper over the Tauri commands/events. Every call is a no-op when the
// page is opened in a plain browser, so the island can be iterated on with
// `npm run dev` alone.

import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { getCurrentWebview } from "@tauri-apps/api/webview";
import type { Settings } from "./state";
import type { RingPills } from "./appRing/protocol";
import type { AppRingPin } from "./appRing/catalog";
import type { ComposeRecipient } from "./compose";
import { Guard } from "./tourGuard";

/** An app as the ring knows it: by its program's path, with where to open it from and its name. */
export type RingApp = AppRingPin;

/** How the ring is opened on this machine: `RingTriggers` in app_ring/controller.rs. */
export interface RingTriggers {
  /** A mouse button can open it, and the app in front can be told apart. */
  mouse: boolean;
  /** The shortcut is the desktop's to bind (Wayland): Settings shows it, the system changes it. */
  desktopShortcut: boolean;
  /** The keys the desktop bound, in its own words. */
  described: string | null;
  /** Why it bound none. */
  refused: string | null;
}
import type { AgendaSnapshot } from "./agendaRules";
import type { Heard } from "./voiceQueue";
import type { ReplicaLayout, RestingState, YearOn } from "./replica";

export const IS_TAURI =
  typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;

/**
 * The arguments for a reply.
 *
 * Both commands take the same two, whichever source they address: Tauri matches
 * parameters by name, so a command whose Rust signature says `channel_id` while
 * this sends `ticketId` fails at the one moment nobody is watching — after the
 * reply has been typed. One spelling on both sides is what keeps that honest.
 */
function replyArgs(
  conversationId: string,
  body: string,
  attachments: string[] = [],
): Record<string, unknown> {
  return { conversationId, body, attachments };
}

async function call<T>(cmd: string, args?: Record<string, unknown>): Promise<T | null> {
  try {
    const madeUp = Guard.answer<T>(cmd, args);
    if (madeUp) return await madeUp;
    if (!IS_TAURI) return null;
    return await Guard.kept(cmd, invoke<T>(cmd, args));
  } catch (err) {
    console.error(`[coucou] ${cmd} failed`, err);
    return null;
  }
}


/**
 * The display the island lives on, in logical pixels.
 *
 * `work*` is the display less whatever the taskbar keeps. A dropped point is a
 * fraction of *that*, so the island cannot draw itself at one without it.
 */
export interface ScreenInfo {
  /**
   * The display's key (monitors.rs): which entry of `displayPositions` is its
   * own spot. Empty before Rust has seen a display at all.
   */
  key: string;
  x: number;
  y: number;
  width: number;
  height: number;
  scale: number;
  workX: number;
  workY: number;
  workWidth: number;
  workHeight: number;
}

/** A rectangle as Rust describes a display's: origin and size. */
export interface DisplayRect {
  x: number;
  y: number;
  width: number;
  height: number;
}

/** One attached display — the `displays` command, and `displays-changed`. */
export interface AttachedDisplay {
  key: string;
  /** Its own name, numbered when two share one; "Display" when it has none. */
  label: string;
  primary: boolean;
  scale: number;
  /** In physical pixels, the one space every display shares. */
  physical: DisplayRect;
  /** The same, in this display's own logical pixels. */
  logical: DisplayRect;
  /** Its work area, logical. */
  work: DisplayRect;
  /** Whether the live island is on it now. */
  live: boolean;
}

/** What a resting copy's page boots from — `replicas::Boot`. */
export interface ReplicaBoot {
  layout: ReplicaLayout;
  /** The island as the island's page last described it; null before it has. */
  resting: RestingState | null;
  /** The turn of the year, while it is on. */
  year: YearOn | null;
  settings: Settings;
  /** Whether Jarvis is on this computer at all (jarvis.rs). */
  jarvis: boolean;
}

/** What the little window beside the island can be (src/aside/view.ts). */
export type AsideKind = "tour" | "map" | "menu";
/** Where it goes, in the logical px of the display named `key`, from its top-left. */
export interface AsideSpot {
  key: string;
  x: number;
  y: number;
  width: number;
  height: number;
}
export interface AsideShown {
  kind: AsideKind;
  state: unknown;
  /** On its way out: it fades, and the window goes after it. */
  on: boolean;
}

/** The island has lifted: the display its surface covers, and the pointer on it. */
export interface CarryStart {
  screen: ScreenInfo;
  pointer: { x: number; y: number };
  /** The display it was picked up on, and every display's key, the main one first. */
  from: string | null;
  keys: string[];
}

/**
 * Where a carry came down: the spot stored for that display, the display, and
 * whether it can glide there on the surface it was drawn on.
 */
export interface Dropped {
  position: string;
  screen: ScreenInfo;
  glide: boolean;
  /** Not put down: on its way back to where it was picked up. Nothing was stored. */
  home: boolean;
  /** A duplicate was put down, and the other half stayed where it was. */
  copied: boolean;
}

export interface BootInfo {
  settings: Settings;
  /** Logical screen rect of the monitor the island lives on. */
  screen: ScreenInfo;
  version: string;
  hookPath: string;
  /** False where the OS has no global cursor (Wayland): see Island.followPageCursor. */
  cursorPoll: boolean;
  /** Whether this build can read what is playing — false on Linux, for now. */
  media: boolean;
  /** The last run crashed and Windows started this one. See lib.rs RECOVERED_ARG. */
  recovered: boolean;
  /**
   * The name on the account, raw — the sign-in name on Windows, the passwd
   * entry's full name on Linux, null when there is none. Run it through
   * `firstNameFromFullName` (core/greetingName.ts) before saying it: a login
   * handle like "cauat" gives no name, the same rule as the Mac.
   */
  accountName: string | null;
  /**
   * The screen the welcome opened on while its window is up — "welcome", or
   * the one `NOTCHY_ONBOARDING` asks for — and null the rest of the time. The
   * island boots under a first-run welcome when this is set, and holds its
   * greeting until "onboarding-finished".
   */
  welcome: string | null;
  /** What this version brought that can be shown (core/whatsNew.ts). */
  news: string[];
  /** Whether Jarvis is on this computer at all (jarvis.rs). */
  jarvis: boolean;
}

/** A phrase kept in the Memory tab. Mirrors `clipboard::MemoryPhrase`. */
export interface MemoryPhrase {
  id: string;
  text: string;
  /** What the ring shows for it. Missing: none was given, and the ring shows its initials. */
  nickname?: string | null;
  /** Unix milliseconds. */
  savedAt: number;
}

/** One thing that was copied. Mirrors `clipboard::ClipEntry`. */
export interface ClipEntry {
  id: string;
  kind: "text" | "image";
  /** The text. Empty for an image. */
  body: string;
  /** An image's thumbnail, raw RGBA base64'd — drawn onto a canvas, because
   *  sending a PNG would mean carrying an encoder in Rust. */
  thumb: string;
  thumbW: number;
  thumbH: number;
  bytes: number;
  copiedAt: number;
  favourite: boolean;
}

export const Bridge = {
  boot: () => call<BootInfo>("boot"),

  saveSettings: (settings: Settings) => call<void>("save_settings", { settings }),
  /**
   * Why the close shortcut is not registered, when it was asked for and the
   * system refused it; null when it took. Read after a save, which is when
   * Rust registers it.
   */
  closeShortcutError: () => call<string | null>("close_shortcut_error"),
  /**
   * Why the last change to "Launch at startup" did not reach the system; null
   * when it went through. Read after a save that changed it: Rust has already
   * put the stored value back to what the system has, and broadcast it.
   */
  autostartError: () => call<string | null>("autostart_error"),

  /**
   * Shrink the window down to the invisible wake strip (hidden) or back to
   * full. `tabSlots` is how many slots the docked tab is drawn with, which
   * Rust sizes the dock windows from (tab.rs).
   */
  setCollapsed: (collapsed: boolean, tabSlots?: number) =>
    call<void>("set_collapsed", { collapsed, tabSlots: tabSlots ?? null }),
  /**
   * Tells Rust which language the tray should draw itself in.
   *
   * The webview is the only half that can read the system language on Windows,
   * so it is the one that resolves "system" -- see core/i18n.ts.
   */
  setLanguage: (language: string) => call<void>("set_language", { language }),

  /**
   * Pushes the island shape in window coordinates. Rust flips click-through from
   * its own cursor poll, so the flag is never a frame behind a click.
   */
  setIslandRect: (x: number, y: number, width: number, height: number) =>
    call<void>("set_island_rect", { x, y, width, height }),

  /**
   * Give the window keyboard focus (chat field) and take it away again. Taking
   * it away does not move the foreground: the island keeps it until it folds,
   * as the Mac's panel stays key until then, and the fold's `pageHideAll` gives
   * it back to the window that had it — the Mac's `resignKey`.
   */
  focusWindow: (focused: boolean) => call<void>("focus_window", { focused }),

  toggleClipboardWindow: () => call<void>("toggle_clipboard_window"),
  /** From the radial menu: the manager, up on its Memory. */
  openClipboardMemory: () => call<void>("open_clipboard_memory"),
  /** The manager's header, pressed: the window follows the pointer. */
  dragClipboardWindow: () => call<void>("drag_clipboard_window"),
  closeClipboardWindow: () => call<void>("close_clipboard_window"),
  clipboardEntries: () => call<[ClipEntry[], boolean]>("clipboard_entries"),
  clipboardSetWatching: (on: boolean) => call<void>("clipboard_set_watching", { on }),
  clipboardCopy: (id: string) => call<boolean>("clipboard_copy", { id }),
  clipboardToggleFavourite: (id: string) => call<void>("clipboard_toggle_favourite", { id }),
  clipboardRemove: (id: string) => call<void>("clipboard_remove", { id }),
  clipboardClear: () => call<void>("clipboard_clear"),
  clipboardMemory: () => call<MemoryPhrase[]>("clipboard_memory"),
  clipboardAddPhrase: (text: string, nickname: string) =>
    call<boolean>("clipboard_add_phrase", { text, nickname }),
  clipboardEditPhrase: (id: string, text: string, nickname: string) =>
    call<boolean>("clipboard_edit_phrase", { id, text, nickname }),
  /** `to` is its place in the list without it. The ring's fan follows. */
  clipboardMovePhrase: (id: string, to: number) => call<boolean>("clipboard_move_phrase", { id, to }),
  clipboardRemovePhrase: (id: string) => call<void>("clipboard_remove_phrase", { id }),
  clipboardCopyPhrase: (id: string) => call<boolean>("clipboard_copy_phrase", { id }),

  /** Play, pause, skip or seek whatever the system is playing. */
  mediaCommand: (action: MediaAction, position?: number) =>
    call<void>("media_command", { action, position: position ?? null }),
  /** Brings up the application that is playing — the pill's second click. */
  mediaOpenSource: (sourceId: string, title: string) =>
    call<void>("media_open_source", { sourceId, title }),
  /** The default output's volume, or null where there is none to set (and on
   *  Linux, which has no reader yet). */
  volumeGet: () => call<VolumeState | null>("volume_get"),
  volumeSet: (level: number) => call<void>("volume_set", { level }),
  volumeSetMuted: (muted: boolean) => call<void>("volume_set_muted", { muted }),
  reposition: () => call<void>("reposition"),

  /**
   * The press went far enough and the island lifts: the window becomes a
   * surface over the display under the pointer, letting every click through
   * (island.rs, "Carrying the island"). `offset` is the carried island's centre
   * from the pointer, `pointer` the press inside the window — logical px. Null
   * when it cannot be picked up.
   */
  startIslandDrag: (offsetX: number, offsetY: number, pointerX: number, pointerY: number) =>
    call<CarryStart | null>("start_island_drag", { offsetX, offsetY, pointerX, pointerY }),

  /**
   * Let go. `point` is the pointer on the surface, which only matters where
   * Rust cannot read the cursor itself (Linux). Rust stores where it landed and
   * says so with "island-dropped" as well; null if it was not in the hand.
   */
  endIslandDrag: (point: { x: number; y: number } | null) =>
    call<Dropped | null>("end_island_drag", { x: point?.x ?? null, y: point?.y ?? null }),

  /** The landing's glide is over: the window is the island's again. */
  settleIslandDrag: (collapsed: boolean) => call<void>("settle_island_drag", { collapsed }),

  /** A carry that cannot finish: the island goes back where it was. */
  abandonIslandDrag: () => call<void>("abandon_island_drag"),

  /**
   * Escape with the island in the hand: back to where it was picked up, with
   * nothing stored. Windows reads the key itself; this is for a page that has
   * the keyboard. The answer comes as "island-dropped" too, like a drop's.
   */
  cancelIslandDrag: () => call<Dropped | null>("cancel_island_drag"),

  /**
   * Alt split the island in the hand in two, or joined it again: the half that
   * stays is a resting copy on the display it came from, at `position` — or
   * wherever that display keeps the island, given null.
   */
  splitIslandDrag: (split: boolean, position: string | null) =>
    call<void>("split_island_drag", { split, position }),

  // The walkthrough (island/dragTour.ts): the window is a surface over the
  // display, as a carry's is, for as long as the page moves the island on it by
  // itself. Nothing it does there is stored. `settleIslandDrag` ends it.
  /** Null while the island cannot be shown moving. `alone`: its copies on other displays are put away for it. */
  stageIsland: (alone: boolean) => call<CarryStart | null>("stage_island", { alone }),
  /** The same surface over another display. */
  stageIslandOn: (key: string) => call<ScreenInfo | null>("stage_island_on", { key }),

  // The little window beside the island (src/aside/): the walkthrough's words,
  // the map of the displays after a drop, the menu of a right click.
  asideShow: (kind: AsideKind, spot: AsideSpot, state: unknown) =>
    call<void>("aside_show", { kind, spot, state }),
  asideHide: (kind: AsideKind) => call<void>("aside_hide", { kind }),
  /** What the window itself asks: what to draw, and to say what was pressed. */
  asideBoot: () => call<AsideShown | null>("aside_boot"),
  asideDrawn: () => call<void>("aside_drawn"),
  asidePress: (kind: AsideKind, name: string) => call<void>("aside_press", { kind, name }),

  /** The displays attached right now, the main one first. */
  displays: () => call<AttachedDisplay[]>("displays"),

  // ── Resting copies ────────────────────────────────────────────────────────
  //
  // The island at rest on the displays it is not on, in "Every display" and
  // "Custom" — src-tauri/src/replicas.rs, and src/replica/ for the page.
  /** A copy's page: where it is, how the island looks, the settings. Null once it is not wanted. */
  replicaBoot: () => call<ReplicaBoot>("replica_boot"),
  // The app ring's page (src/appRing/, src-tauri/src/app_ring/controller.rs).
  /** The settings, for the language and the pills' characters. */
  ringBoot: () => call<Settings>("ring_boot"),
  /** The island's page: its pills and what is playing, whenever they change. */
  ringPills: (pills: RingPills) => call<void>("ring_pills", { pills }),
  // Writing to somebody new (src-tauri/src/compose.rs, island/composer.ts).
  /** The people recently written with on a service, newest first. */
  composeRecents: (source: MessageSource) => callOrThrow<ComposeRecipient[]>("compose_recents", { source }),
  /** The people a name finds on a service. */
  composeSearch: (source: MessageSource, query: string) =>
    callOrThrow<ComposeRecipient[]>("compose_search", { source, query }),
  /** A message to somebody picked on the card. Only ever from its Send button. */
  composeSend: (recipient: ComposeRecipient, body: string, attachments: string[] = []) =>
    callOrThrow<void>("compose_send", { recipient, body, attachments }),
  /** Somebody's picture, as an image address any of the app's pages can show. Null when there is none. */
  composeAvatar: async (source: MessageSource, key: string): Promise<string | null> => {
    const bytes = await callOrThrow<ArrayBuffer>("compose_avatar", { source, key });
    if (!bytes || bytes.byteLength === 0) return null;
    return new Promise((resolve) => {
      const reader = new FileReader();
      reader.onload = () => resolve(typeof reader.result === "string" ? reader.result : null);
      reader.onerror = () => resolve(null);
      // Named for what it is, by its first bytes: a picture with no type is
      // not one every page will draw.
      const head = new Uint8Array(bytes.slice(0, 4));
      const type = head[0] === 0xff && head[1] === 0xd8 ? "image/jpeg"
        : head[0] === 0x47 && head[1] === 0x49 ? "image/gif"
        : head[0] === 0x52 && head[1] === 0x49 ? "image/webp"
        : "image/png";
      reader.readAsDataURL(new Blob([bytes], { type }));
    });
  },
  // Settings › Radial menu.
  /** The apps that are open now, to be kept on the ring. */
  ringRunningApps: () => call<RingApp[]>("ring_running_apps"),
  /** A program or a shortcut on disk, as the ring would know it. */
  ringDescribeApp: (path: string) => call<RingApp>("ring_describe_app", { path }),
  /** Why the ring's shortcut is not registered, if it was asked for and refused. */
  ringShortcutError: () => call<string | null>("ring_shortcut_error"),
  /** Whether the ring can be opened on this machine: always on Windows, under X on Linux. */
  ringAvailable: () => call<boolean>("ring_available"),
  /** Opens the ring in the middle of the main display, for clicking. */
  ringShow: () => call<void>("ring_show"),
  /** An entry of a slot's menu was clicked, by its id; null when the menu is put away without one. */
  ringMenu: (id: string | null) => call<void>("ring_menu", { id }),
  /** The ring it was last shown is on screen: opening `seq`. */
  ringPainted: (seq: number) => call<void>("ring_painted", { seq }),
  /** A button went down on the ring's page, in its own pixels. */
  ringClick: (x: number, y: number, right: boolean) => call<void>("ring_click", { x, y, right }),
  /** The wheel over the ring: the list of an app's windows scrolls, by rows. */
  ringWheel: (rows: number) => call<void>("ring_wheel", { rows }),
  /** Whether the ring's page is what says which keys were typed (Wayland). */
  ringPageSays: () => call<boolean>("ring_page_says"),
  ringKey: (key: string, ctrl: boolean, alt: boolean, meta: boolean) => call<void>("ring_key", { key, ctrl, alt, meta }),
  /** How the ring is opened on this machine, for Settings › Radial menu. */
  ringTriggers: () => call<RingTriggers>("ring_triggers"),
  /** Whether a copy has anything on screen: Rust shows its window, or hides it. */
  replicaShown: (shown: boolean) => call<void>("replica_shown", { shown }),
  /** A copy was clicked: Rust asks the island to come over ("summon"). */
  claimDisplay: () => call<void>("claim_display"),
  /** And with the right button, at a point of its display's logical px: the menu of the displays. */
  replicaMenu: (x: number, y: number) => call<void>("replica_menu", { x, y }),
  /** The island's page: how the copies should draw it, whenever that changes. */
  restingState: (resting: RestingState) => call<void>("resting_state", { resting }),
  /** The island's page: the turn of the year is on, or cut short, or over (null). */
  yearShow: (year: YearOn | null) => call<void>("year_show", { year }),
  /**
   * The island's page, asked to come over to a copy's display, has put away
   * what it could: the island goes there, and this says where it is now. Null
   * when it cannot — switched off, in the hand, a display it may not be on.
   */
  moveIslandTo: (key: string) => call<ScreenInfo>("move_island_to", { key }),

  openUrl: (url: string) => call<void>("open_url", { url }),
  /** This computer's own Jarvis (src-tauri/src/jarvis.rs). Its answers come as
   *  they are, and a Jarvis that is not there throws, for the store to say so. */
  jarvisAddress: () => call<string>("jarvis_address"),
  jarvisGet: (path: string) => callOrThrow<string>("jarvis_get", { path }),
  jarvisPost: (path: string, body: Record<string, unknown>) => callOrThrow<string>("jarvis_post", { path, body }),
  /** Today's meetings from the commercial panel; the island hands in the day. */
  agendaRefresh: (dayStartMs: number, dayEndMs: number) =>
    call<AgendaSnapshot>("agenda_refresh", { dayStartMs, dayEndMs }),
  /** The panel's agenda for one process, in the browser. */
  agendaOpen: (department: string) => call<void>("agenda_open", { department }),

  /** t("Open terminal") → opens the folder in VS Code when `code` is on PATH. */
  openInVSCode: (path: string | null) => call<boolean>("open_in_vscode", { path }),
  /** Launch an application by absolute path — the pill whose second click
   *  opens a desktop app rather than a web page. False if it is not there. */
  openApplication: (path: string) => call<boolean>("open_application", { path }),
  /** Open a message service the way the user reaches it — its page, or the
   *  app they chose. Resolved in Rust: the server address lives in the secret
   *  store, which the front end cannot read. */
  openMessageService: (source: MessageSource) =>
    call<void>("open_message_service", { source }),
  /** Open the conversation a message belongs to, in the service it came from:
   *  its page or its app at that post, and for WhatsApp, which gives a chat no
   *  address, the page Notchy is linked with. */
  openConversation: (message: { id: string; source: MessageSource; link: string | null; conversationId: string | null }) =>
    call<void>("open_conversation", {
      source: message.source, link: message.link, conversationId: message.conversationId, messageId: message.id,
    }),

  quit: () => call<void>("quit_app"),

  /**
   * Opens Settings — folding the island first and placing the window under it,
   * as the Mac does — on `section` when one is named (an id from
   * settings/sections.ts: "island", "integrations", "hydration", …), otherwise
   * on the pane it last showed.
   */
  openSettingsWindow: (section?: string) =>
    call<void>("open_settings_window", { section: section ?? null }),

  /**
   * The welcome is over — Open Notchy, Skip, or its red button. Rust stamps
   * `onboardingVersion`, hides the welcome's window and sends
   * "onboarding-finished" to it and to the island, which says hello.
   */
  finishOnboarding: () => call<void>("finish_onboarding"),
  /**
   * Settings' "Show the welcome again…": the welcome's window, from its first
   * screen, over an island that keeps running.
   */
  showOnboarding: () => call<void>("show_onboarding"),
  /** The welcome's background, pressed: the window follows the pointer. */
  dragOnboardingWindow: () => call<void>("drag_onboarding_window"),

  /** Writes to %LOCALAPPDATA%\Coucou\coucou.log, next to the Rust lines. */
  log: (message: string) => call<void>("log_line", { message }),


  approvalDecision: (requestId: string, decision: "allow" | "deny") =>
    call<void>("approval_decision", { requestId, decision }),
  /** t("The card is up") — until this lands the relay only waits a moment. */
  approvalAck: (requestId: string) => call<void>("approval_ack", { requestId }),
  /** t("Nobody can act on this") — Claude Code asks in the terminal right away. */
  approvalDecline: (requestId: string) => call<void>("approval_decline", { requestId }),

  // ── Chat, files, secrets ──────────────────────────────────────────────────
  /**
   * One chat turn. The API key and any file bytes never leave Rust. `name` is
   * what Mochi calls the user (`greetingName`), for the system prompt.
   */
  chatSend: (query: string, context: ChatContext | null, name: string | null = null) =>
    callOrThrow<{ text: string }>("chat_send", { query, context, name }),
  chatReset: () => call<void>("chat_reset"),
  /** Copies a dropped file into the inbox. */
  ingestFile: (path: string) => callOrThrow<DroppedFile>("ingest_file", { path }),
  /**
   * Writes pasted bytes into the inbox and hands back a real path.
   *
   * A pasted *file* already has one; a pasted *image* does not, and the
   * clipboard watcher cannot help — it keeps a 40 px thumbnail and throws the
   * original pixels away.
   */
  ingestBytes: (name: string, bytes: number[]) =>
    callOrThrow<DroppedFile>("ingest_bytes", { name, bytes }),
  /** Only ever tells you whether a key exists — never its value. */
  secretPresent: (key: string) => call<boolean>("secret_present", { key }),
  secretSet: (key: string, value: string) => callOrThrow<void>("secret_set", { key, value }),
  secretClear: (key: string) => callOrThrow<void>("secret_clear", { key }),
  /** The island hears messages from now on — `messages::island_listens`. */
  messagesHeard: () => call<void>("messages_heard"),

  // ── Messages (Mattermost, Ato) ─────────────────────────────────────
  /**
   * Posts a reply into a Mattermost channel. Throws, unlike most of this file:
   * a reply that silently went nowhere is worse than a card saying why.
   */
  mattermostSendReply: (conversationId: string, body: string, attachments: string[] = []) =>
    callOrThrow<void>("mattermost_send_reply", replyArgs(conversationId, body, attachments)),
  /** The largest file the Mattermost server takes, in bytes, once it has said so. */
  mattermostMaxFileSize: () => callOrThrow<number | null>("mattermost_max_file_size"),
  /** Posts a reply into an Ato conversation, files uploaded first. */
  atoSendReply: (conversationId: string, body: string, attachments: string[] = []) =>
    callOrThrow<void>("ato_send_reply", replyArgs(conversationId, body, attachments)),
  /**
   * Signs in again, now, throwing the stored session away first.
   *
   * A supervisor that has been refused waits for the credentials to change
   * rather than retrying on a timer, and notices within a few seconds by
   * itself. This is for the person who has just typed a password and is
   * watching the dot.
   */
  mattermostSignIn: () => callOrThrow<void>("mattermost_sign_in"),
  /** The same, for Ato: the stored session is thrown away and it signs in now. */
  atoSignIn: () => callOrThrow<void>("ato_sign_in"),
  /**
   * The one the card calls. Both sources take the same two arguments, so the
   * pop-up never switches on a source string — it just hands the message back.
   */
  sendReply: (
    source: MessageSource,
    conversationId: string,
    body: string,
    attachments: string[] = [],
  ) =>
    // All that differs is the command name. Mattermost uploads files first
    // and posts ids, as Ato does through Actuar's storage; WhatsApp hands them
    // to the page — but that is the Rust side's business, not this one's.
    callOrThrow<void>(SEND_REPLY_COMMAND[source], replyArgs(conversationId, body, attachments)),
  /**
   * A received Ato voice message's audio, as raw bytes — Rust fetches it
   * through Actuar's storage, which answers a short-lived address for it.
   */
  atoVoiceNote: (storageFileId: string) =>
    callOrThrow<ArrayBuffer>("ato_voice_note", { storageFileId }),
  /**
   * A received Mattermost voice message's audio, as raw bytes — the file
   * itself, which Rust fetches with the session. `MattermostClient.voiceNoteData`.
   */
  mattermostVoiceNote: (fileId: string) =>
    callOrThrow<ArrayBuffer>("mattermost_voice_note", { fileId }),
  /**
   * A received WhatsApp voice message's audio, as raw bytes — the hidden page
   * fetches and opens it. `WhatsAppWebController.voiceNoteData`.
   */
  whatsappVoiceNote: (messageId: string) =>
    callOrThrow<ArrayBuffer>("whatsapp_voice_note", { messageId }),
  /**
   * What is said in a voice message, written down on this machine: 16-bit
   * sound, one channel, 16 kHz, in and the words out. The sound goes as the
   * request's body, since minutes of it as a list of numbers would take
   * longer to pass on than to listen to.
   */
  writeDownVoice: async (sound: Uint8Array, language: string): Promise<Heard> => {
    if (!IS_TAURI) return { kind: "unavailable" };
    return invoke<Heard>("write_down_voice", sound, { headers: { "x-language": language } });
  },
  /**
   * When you last read each of these conversations in the console — asked
   * every so often while something from Ato is waiting, because nothing on
   * the hub says. Empty when Ato is not signed in or did not answer.
   */
  atoReadStates: async (conversationIds: string[]): Promise<AtoReadState[]> =>
    (await call<AtoReadState[]>("ato_read_states", { conversationIds })) ?? [],
  /**
   * A received Mattermost photo, as raw bytes — the server's preview, or the
   * file itself when it made none. Rust holds the session; the card makes a
   * blob of what comes back.
   */
  mattermostPhoto: (fileId: string, hasPreview: boolean, remoteUrl: string | null = null) =>
    callOrThrow<ArrayBuffer>("mattermost_photo", { fileId, hasPreview, remoteUrl }),
  /** Opens a received Mattermost photo whole, in the system's image viewer. */
  mattermostOpenPhoto: (fileId: string, name: string, mimeType: string, remoteUrl: string | null = null) =>
    callOrThrow<void>("mattermost_open_photo", { fileId, name, mimeType, remoteUrl }),
  /**
   * A received Ato photo, as raw bytes — always the file itself: the storage
   * service keeps no smaller copy.
   */
  atoPhoto: (fileId: string) => callOrThrow<ArrayBuffer>("ato_photo", { fileId }),
  /** Opens a received Ato photo whole, in the system's image viewer. */
  atoOpenPhoto: (fileId: string, name: string, mimeType: string) =>
    callOrThrow<void>("ato_open_photo", { fileId, name, mimeType }),
  /** Copy on a message card: the sender's words, on the clipboard. */
  copyMessageText: (text: string) => callOrThrow<void>("copy_message_text", { text }),
  /** Copy on a message card: a photo's original, as the image, fetched from `source`. */
  copyMessagePhoto: (
    source: MessageSource, fileId: string, name: string, mimeType: string, remoteUrl: string | null = null,
  ) => callOrThrow<void>("copy_message_photo", { source, fileId, name, mimeType, remoteUrl }),
  /** Copy on a message card: a voice message, as the audio file, fetched from `source`. */
  copyMessageVoice: (source: MessageSource, storageFileId: string, fileName: string) =>
    callOrThrow<void>("copy_message_voice", { source, storageFileId, fileName }),
  /**
   * Copy on a message card: files the card does not draw — or a post's several
   * photos — each as a file under its own name, fetched from `source`.
   */
  copyMessageFiles: (source: MessageSource, files: MessageFile[]) =>
    callOrThrow<void>("copy_message_files", { source, files }),
  /** Shows WhatsApp Web for the QR code. Linking a phone is the sign-in. */
  whatsappShowLogin: () => callOrThrow<void>("whatsapp_show_login"),
  /**
   * Links a phone from the welcome instead: the page loads out of sight, and
   * each QR code it shows arrives as "whatsapp-code".
   */
  whatsappLink: () => callOrThrow<void>("whatsapp_link"),
  /** The welcome's screen with the code has gone. */
  whatsappStopLinking: () => call<void>("whatsapp_stop_linking"),
  /** Where each message service stands, for a page that was not there to hear it. */
  messageStanding: () => call<ConnectionStatus[]>("message_standing"),
  /** The Mattermost address in force: the one typed, or the default. */
  mattermostServer: () => call<string>("mattermost_server"),
  /** Unlinks this machine and clears the page's profile. */
  whatsappSignOut: () => callOrThrow<void>("whatsapp_sign_out"),

  // ── The pages the island draws ────────────────────────────────────────────
  //
  // ChatGPT ("webchat") and the site ("site") are native webviews Rust lays
  // over the card the island draws for them — a child of the island's own
  // window on Windows, a borderless window glued over the same rect on Linux.
  // island/pageHost.ts is what drives these; nothing else should.
  /**
   * Puts the page over `x, y, width, height` — the card's rect in the island
   * page's CSS px, inset by its 1 px stroke — loading it first if it is cold.
   * Rust shows it once it is "ready", on its own if it is still loading, unless
   * `pageHide` comes first. Answers with where the page stands.
   */
  pageShow: (label: PageLabel, x: number, y: number, width: number, height: number) =>
    call<PageState>("page_show", { label, x, y, width, height }),
  /**
   * Hides it at once — before any shrink starts, because a native page cannot
   * follow the island's spring — and starts its cold timer.
   *
   * `away`: the user left this screen for another island view, which is not
   * the island moving under it. The site goes cold at once then, as the Mac
   * blanks NotchSiteView the moment it disappears; ChatGPT keeps its 600 s.
   * The keyboard stays with the island either way: it is still open, and in
   * use. False for the island's own hides while it moves or settles.
   */
  pageHide: (label: PageLabel, away = false) => call<void>("page_hide", { label, away }),
  /**
   * Every page: the screen closed — the island folding, the close shortcut,
   * Escape, either X. The site goes cold at once, ChatGPT starts its 600 s,
   * and the keyboard goes back to the window that had it before the island.
   */
  pageHideAll: () => call<void>("page_hide_all"),
  pageReload: (label: PageLabel) => call<void>("page_reload", { label }),
  /** The site only; nothing when it cannot go back. */
  pageBack: (label: PageLabel) => call<void>("page_back", { label }),
  /** The page's current address, in the default browser. */
  pageOpenInBrowser: (label: PageLabel) => call<void>("page_open_in_browser", { label }),

  // ── AI Agents ─────────────────────────────────────────────────────────────
  /**
   * What Claude Code has been doing, and what it cost.
   *
   * Read off disk every time rather than pushed: the dashboard asks while it is
   * on screen and nothing reads the transcripts when it is not.
   */

  // ── Updates ───────────────────────────────────────────────────────────────
  /** Where things stand, for a settings window that has just opened. */
  updateState: () => call<UpdateState>("update_state"),
  /** Check now — runs whether or not the hourly check is switched on. */
  updateCheck: () => call<void>("update_check"),
  /** Download, verify the signature, install, restart. Only ever from a click. */
  updateInstall: () => call<void>("update_install"),

  /** Asks the island for the card about what this version brought. */
  whatsNewShow: () => call<void>("whats_new_show"),

  /** Tray → Pause. Stops the integration pollers, not just the island. */
};

/** Which page: ChatGPT, or the site. Contract values, matching web.rs. */
export type PageLabel = "webchat" | "site";

/**
 * Where a page stands — the "page-state" event, and what `pageShow` answers.
 *
 * - `cold`: nothing loaded and nothing talking to anyone (about:blank).
 * - `loading`: on its way; the island draws its dots under it.
 * - `ready`: loaded, and on screen whenever it has been asked to be.
 * - `blocked`: the main frame came back 403 or 503 — `status` says which.
 * - `failed`: it could not load at all — `error` is WebView2's name for why.
 */
export interface PageState {
  label: PageLabel;
  state: "cold" | "loading" | "ready" | "blocked" | "failed";
  status?: number;
  error?: string;
  url?: string;
  title?: string;
  canGoBack: boolean;
}

/**
 * `update::UpdateState`. The "update-state" event carries the same shape, so a
 * window that was open while something changed and one that just opened and
 * called `updateState()` draw from exactly the same object.
 */
export interface UpdateState {
  phase: "idle" | "checking" | "upToDate" | "available" | "downloading" | "ready" | "error";
  /** The version on offer, once there is one. */
  version: string | null;
  notes: string | null;
  /** 0…1 while the package is coming down. */
  progress: number;
  error: string | null;
  /** False for the portable .zip and for .deb/.rpm: those get `releaseUrl` instead. */
  installable: boolean;
  /**
   * The release is signed with a key this build does not carry, so it could
   * never install it. `installable` is false too; this says which of the two
   * reasons it is, because they need different sentences.
   */
  keyMismatch: boolean;
  releaseUrl: string;
}

// ── Messages ─────────────────────────────────────────────────────────────────
// These three mirror `src-tauri/src/messages.rs` exactly. Both structs carry
// `#[serde(rename_all = "camelCase")]`, so `conversation_id` arrives as
// `conversationId` and `timestamp_ms` as `timestampMs`.

// ── Now Playing ──────────────────────────────────────────────────────────────
// Mirrors `src-tauri/src/media.rs::MediaState`, which carries
// `#[serde(rename_all = "camelCase")]`.

/** The "media" event. */
export interface MediaState {
  hasTrack: boolean;
  isPlaying: boolean;
  title: string;
  artist: string;
  album: string;
  /**
   * Where playback had got to when Rust sampled it, not now.
   *
   * The card advances it against its own clock while `isPlaying`, the way
   * `PlaybackState.estimatedTime` does on the Mac — which is why one event a
   * second would be wasteful and none arrives unless something changed.
   */
  elapsed: number;
  duration: number;
  /** The application it is coming from, in words. */
  sourceName: string;
  /** Its raw id — an AUMID on Windows. */
  sourceId: string;
  /** A complete `data:` URL, or empty when the player sent no art. */
  artwork: string;
  /**
   * How fast it plays — 1, or 1.5 for a sped-up podcast. The card advances the
   * clock by it, as `PlaybackState.estimatedTime` does on the Mac. 0 from an
   * empty sample, which counts as 1.
   */
  rate: number;
  /** The application's own icon as a PNG `data:` URL, or empty for the note. */
  sourceIcon: string;
}

/** The default output's volume — `SystemVolume` on the Mac. */
export interface VolumeState {
  /** 0…1. */
  level: number;
  muted: boolean;
}

/** The Tauri command each source replies through. */
const SEND_REPLY_COMMAND: Record<MessageSource, string> = {
  mattermost: "mattermost_send_reply",
  ato: "ato_send_reply",
  whatsapp: "whatsapp_send_reply",
};

export type MediaAction = "play" | "pause" | "playpause" | "next" | "previous" | "seek";

export type MessageSource = "mattermost" | "ato" | "whatsapp";

/** `message_proto::KIND_*`, plus the fallback the clients use. */
export type MessageKind = "directMessage" | "mention" | "channel" | "generic";

export type ConnectionState = "disconnected" | "connecting" | "connected" | "failed";

/** The "message" event — `messages::MessageEvent`. */
export interface MessageEvent {
  /** The source's own id, which is what makes a replayed history harmless. */
  id: string;
  source: MessageSource;
  kind: MessageKind;
  sender: string;
  /** Null for a direct message, where the sender is the conversation. */
  channel: string | null;
  /** What a reply is addressed to: a Mattermost channel, an Ato conversation. */
  conversationId: string | null;
  body: string;
  /** Milliseconds since the epoch — straight into `new Date()`. */
  timestampMs: number;
  link: string | null;
  /**
   * A voice message, when that is what this was — Ato only. `body` then holds
   * its transcript, or says it is a voice message until there is one.
   */
  audio?: AtoAudio | null;
  /**
   * A photo, when one came — from Mattermost or Ato. `body` then says so, with
   * what was written beside it; the card draws the photo itself.
   */
  photo?: MessagePhoto | null;
  /**
   * What the sender wrote, exactly — absent when they wrote nothing: a voice
   * message, a photo alone, a file. What Copy puts on the clipboard; `body`
   * cannot, being what the card *says* ("📷 Photo", "📎 Sent a file").
   */
  text?: string | null;
  /**
   * Every file that came with it, in the order the service lists them — the
   * photo and the voice note among them when there is one. The card draws only
   * those two; Copy hands on all of them. Absent when nothing came, or when
   * the service has not said yet.
   */
  files?: MessageFile[] | null;
  /**
   * True for all but the last message of one post that carried several voice
   * messages, and of the ones that came while nobody was listening: they are
   * all taken in, and the sound and the card say it once.
   * `announcing` in `MessageInbox.ingest` on the Mac.
   */
  quiet?: boolean;
}

/** `message_proto::MessageFile`: a file that came with a message — `InboxFile` on the Mac. */
export interface MessageFile {
  /** What the service is asked for: a Mattermost file id, an Ato storage file id. */
  fileId: string;
  /** As the sender's machine named it. Possibly empty. */
  name: string;
  mimeType: string;
  /** Zero when the service did not say. */
  byteCount: number;
}

/** `message_proto::MessagePhoto`: a received photo — `InboxPhoto` on the Mac. */
export interface MessagePhoto {
  /** What `mattermostPhoto` or `atoPhoto` is asked for. */
  fileId: string;
  name: string;
  mimeType: string;
  /**
   * Zero when the server did not say — Ato never does. Measured once the photo
   * is here, then (`State.measurePhoto`).
   */
  pixelWidth: number;
  pixelHeight: number;
  hasPreview: boolean;
  byteCount: number;
  /** A tiny JPEG, base64, drawn blurred while the photo is on its way. */
  miniPreview: string | null;
  /** What was written with it; null when the photo came alone. */
  caption: string | null;
  /** Other photos on the same post. */
  more: number;
  /**
   * Where the picture lives when it is not one of the post's files — one
   * written into the message, as the GIF picker sends it. Fetched through the
   * server's image route; `fileId` is then only the card's key for it.
   */
  remoteUrl?: string | null;
}

/** `message_proto::AtoAudio`: a received voice message. */
export interface AtoAudio {
  attachmentId: string;
  /** What `atoVoiceNote` is asked for. */
  storageFileId: string;
  fileName: string;
  contentType: string;
  durationSeconds: number | null;
  /** What the service says, or — "noSpeech" only — what this machine heard. */
  transcriptStatus: "none" | "pending" | "ready" | "failed" | "skipped" | "noSpeech";
  /** Set only when the status is "ready". */
  transcript: string | null;
}

/** The "message-updated" event — a transcript landing on a message already shown. */
export interface MessageUpdate {
  id: string;
  body: string;
  audio: AtoAudio | null;
  /** Only present when the update is the photo arriving. */
  photo?: MessagePhoto | null;
  /** Only present when the update is the post's files arriving. */
  files?: MessageFile[] | null;
}

/**
 * The "message-settled" event — `messages::MessageSettled`: a conversation
 * answered or read somewhere other than Notchy, so what is waiting here from
 * it is done with. The island marks those read.
 */
export interface MessageSettled {
  source: MessageSource;
  conversationId: string;
}

/** One answer of `ato_read_states`: when you last read a conversation in the console. */
export interface AtoReadState {
  conversationId: string;
  lastReadMs: number;
}

/** The "message-status" event — `messages::ConnectionStatus`. */
export interface ConnectionStatus {
  source: MessageSource;
  state: ConnectionState;
  /** The username when connected, the reason when failed. */
  detail: string | null;
}

export type ChatContext =
  | { kind: "file"; name: string; path: string }
  | { kind: "window"; appName: string; title: string; url?: string };

export interface DroppedFile {
  name: string;
  path: string;
  size: number;
}

/** Same as `call`, but surfaces the error so the UI can show what went wrong. */
async function callOrThrow<T>(cmd: string, args?: Record<string, unknown>): Promise<T> {
  const madeUp = Guard.answer<T>(cmd, args);
  if (madeUp) return madeUp;
  if (!IS_TAURI) throw new Error("not running inside Notchy");
  return Guard.kept(cmd, invoke<T>(cmd, args));
}

/** Everything Rust says goes through the walkthrough's guard first. */
const hears = <T>(name: string, payload: T, handler: (payload: T) => void) =>
  Guard.hears(name, payload, handler, (id) => void invoke("approval_decline", { requestId: id }).catch(() => {}));

export type BridgeEvent =
  | { name: "cursor"; payload: { x: number; y: number } }
  | { name: "tray"; payload: string }
  | { name: "hook"; payload: Record<string, unknown> }
  | { name: "message"; payload: MessageEvent }
  | { name: "message-status"; payload: ConnectionStatus }
  /** The QR code to scan, as a data URL, or null once it is not the one. The welcome's. */
  | { name: "whatsapp-code"; payload: string | null }
  | { name: "message-updated"; payload: MessageUpdate }
  | { name: "message-settled"; payload: MessageSettled }
  | { name: "update-state"; payload: UpdateState }
  | { name: "screen-changed"; payload: ScreenInfo }
  /** The displays themselves changed: plugged, unplugged, moved, rescaled. */
  | { name: "displays-changed"; payload: AttachedDisplay[] }
  /** Mid-carry, the surface moved to the display the pointer crossed onto. */
  | { name: "carry-surface"; payload: ScreenInfo }
  /** The carry came down — the page's pointer-up, or the poll's button. */
  | { name: "island-dropped"; payload: Dropped }
  /** A carry that could not finish: switched off, or the displays changed. */
  | { name: "carry-abandoned"; payload: null }
  /** Alt went down, or came up, with the island in the hand. */
  | { name: "carry-split"; payload: boolean }
  /** A resting copy on this display was clicked: come over and open there. */
  | { name: "summon"; payload: string }
  /** A right click on it, at a point of that display in its logical px. */
  | { name: "island-menu"; payload: { key: string; x: number; y: number } }
  /** To the island: what was clicked in the window beside it, or "away" for a click elsewhere. */
  | { name: "aside-press"; payload: { kind: AsideKind; name: string } }
  /** To that window alone: what to draw, or that it is over. */
  | { name: "aside-state"; payload: AsideShown }
  /** To a copy alone: where it is now. */
  | { name: "replica-layout"; payload: ReplicaLayout }
  /** To every copy: how the island looks now. */
  | { name: "replica-state"; payload: RestingState }
  /** To every copy: the turn of the year is on, or cut short, or over. */
  | { name: "replica-year"; payload: YearOn | null }
  | { name: "page-state"; payload: PageState }
  /** Escape, pressed while a page has the keyboard: the island's own Escape. */
  | { name: "page-escape"; payload: { label: PageLabel } }
  /** Debug builds, `NOTCHY_SMOKE_VIEW` set: open this view as its control would. */
  | { name: "smoke-open-view"; payload: string };

export interface DragDropPayload {
  type: "enter" | "over" | "drop" | "leave";
  paths?: string[];
}

/** Files dragged onto the island. Only reaches us when the window takes the mouse. */
export async function onDragDrop(handler: (e: DragDropPayload) => void) {
  if (!IS_TAURI) return () => {};
  return getCurrentWebview().onDragDropEvent((event) => {
    if (!Guard.up) handler(event.payload as DragDropPayload);
  });
}

export async function onEvent<T>(name: string, handler: (payload: T) => void) {
  if (!IS_TAURI) return () => {};
  return listen<T>(name, (e) => hears(name, e.payload, handler));
}

/**
 * An event Rust sends this page alone, with `emit_to` and its label.
 *
 * `onEvent` hears every event of its name, whoever it was sent to: Tauri hands
 * a listener with no target of its own everything, targeted or not. Each
 * resting copy is told where it is with the same event, so each listens on its
 * own label.
 */
export async function onOwnEvent<T>(name: string, handler: (payload: T) => void) {
  if (!IS_TAURI) return () => {};
  return getCurrentWebview().listen<T>(name, (e) => hears(name, e.payload, handler));
}
