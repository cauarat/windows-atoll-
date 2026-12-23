// The app ring's numbers, names and defaults — the twin of
// NotchBuddy/Sources/App/Radial/AppRingCatalog.swift.
//
// One table per platform, held to each other by tests/app-ring-parity.ts over
// tests/fixtures/app-ring/catalog.tsv, so the Mac, this port and the design
// canvas ("Notchy — Menu radial") cannot drift. English on purpose, like every
// parity table: these are keys and numbers, translated only where they are
// drawn.

export const APP_RING = {
  // Geometry (CSS pixels, the Mac's points)
  iconSize: 48,
  iconGap: 14,
  slotPitch: 62,
  /** The ring takes the smallest tier that fits, so the slots only move when the count crosses one. */
  tiers: [8, 12, 16, 20, 24] as readonly number[],
  maxSlots: 24,
  minRadius: 112,
  bandWidth: 68,
  /** How far the pointer has to travel from where it was pressed before a direction counts. */
  deadZone: 24,
  /** Past the ring's outer edge by this much, a flick cancels instead. */
  cancelBeyond: 120,
  /** In click mode, how far past the ring a hover or a click still counts. */
  stickyReach: 60,
  screenMargin: 12,
  runningDotInset: 29.5,
  markerInset: 9,

  // Magnification
  targetScale: 1.35,
  waveWidth: 1.1,
  fanAnchorScale: 1.18,

  // Fans
  fanGap: 22,
  fanItemSize: 44,
  fanItemGap: 12,
  fanArcMax: 9,
  /** The least left between two phrases of the Clipboard's fan for both to stand round the ring. */
  fanClearance: 4,
  /** A phrase on the Clipboard's fan is a pill with its nickname or initials, as wide as the longest one needs within these bounds. */
  phrasePillHeight: 30,
  phrasePillMinWidth: 52,
  phrasePillMaxWidth: 104,
  phrasePillPadding: 26,

  // Timing (seconds)
  /** A press released this fast without aiming leaves the ring open for a click. */
  quickPress: 0.3,
  /** A second press this soon after the first, still in the dead zone, goes back to the previous app. */
  doublePress: 0.45,
  fanDwell: 0.25,

  // Motion
  openResponse: 0.22,
  openDamping: 0.82,
  aimResponse: 0.18,
  aimDamping: 0.86,
  openScaleFrom: 0.88,
  closeDuration: 0.12,

  // The Notchy slot
  notchyActionsMin: 1,
  notchyActionsMax: 9,

  // Mascots stand on nothing, in the room a Dock icon's artwork takes; the
  // Clipboard's symbol has a dark tile that size, with this corner.
  mascotTile: 40,
  mascotCorner: 9,
  mascotBody: 30,
  mascotBadge: 14,
} as const;

/** How the ring is drawn. `liquidGlass` is the Mac's (macOS 26); here it resolves to `glass`. */
export type AppRingLook = "auto" | "liquidGlass" | "glass" | "outline";

export const APP_RING_LOOKS: readonly AppRingLook[] = ["auto", "liquidGlass", "glass", "outline"];

export const APP_RING_LOOK_TITLE: Record<AppRingLook, string> = {
  auto: "Automatic",
  liquidGlass: "Liquid Glass",
  glass: "Glass",
  outline: "Outline",
};

/**
 * The look actually drawn — `AppRingLook.resolve`. Reduced transparency and
 * forced contrast win over any choice. Liquid Glass does not exist outside
 * macOS 26, so it is the frosted glass, as on an older Mac.
 */
export function resolveLook(
  requested: AppRingLook, reduceTransparency: boolean, increaseContrast: boolean,
): "glass" | "outline" {
  if (reduceTransparency || increaseContrast) return "outline";
  return requested === "outline" ? "outline" : "glass";
}

/** The colour of the target's glow and the marker that points at it. */
export type AppRingAccent = "system" | "blue" | "purple" | "pink" | "orange" | "green" | "graphite";

export const APP_RING_ACCENTS: readonly AppRingAccent[] =
  ["system", "blue", "purple", "pink", "orange", "green", "graphite"];

/** Null follows the system's own accent colour. */
export const APP_RING_ACCENT_HEX: Record<AppRingAccent, string | null> = {
  system: null,
  blue: "#0A84FF",
  purple: "#BF5AF2",
  pink: "#FF375F",
  orange: "#FF9F0A",
  green: "#30D158",
  graphite: "#8E8E93",
};

/** The mouse's side buttons, as the second way in. */
export type AppRingSideButton = "off" | "back" | "forward";

export const APP_RING_SIDE_BUTTONS: readonly AppRingSideButton[] = ["off", "back", "forward"];

/** The Mac's CGEvent button number: 3 and 4 are XBUTTON1 and XBUTTON2 here. */
export const APP_RING_SIDE_BUTTON_NUMBER: Record<AppRingSideButton, number | null> = {
  off: null,
  back: 3,
  forward: 4,
};

export const APP_RING_SIDE_BUTTON_TITLE: Record<AppRingSideButton, string> = {
  off: "Not used",
  back: "Back button",
  forward: "Forward button",
};

/** `AppRingCatalog.Defaults`. Three fingers and haptics are the Mac's alone. */
/** An app the user kept on the ring with "Keep in Ring". */
export interface AppRingPin {
  id: string;
  path: string | null;
  title: string;
}

/**
 * Every setting of the app ring, as settings.json keeps it under `appRing` —
 * `AppRingPreferences.swift`, and `RingSettings` in app_ring/prefs.rs.
 */
export interface AppRingSettings {
  enabled: boolean;
  /** The middle button opens the ring. */
  middleButton: boolean;
  /** The apps that keep their middle click: the trigger is let through to whichever is under the pointer. */
  passThrough: AppRingPin[];
  /** A side button that opens it too. */
  sideButton: AppRingSideButton;
  shortcutEnabled: boolean;
  /** Held to open the ring, let go to choose. */
  shortcut: string;
  /** A second press where the first was goes back to the previous app. */
  doublePress: boolean;
  /** The taskbar's apps — the Dock's, on the Mac. */
  showDock: boolean;
  showOtherApps: boolean;
  showTrash: boolean;
  showNotchy: boolean;
  /** The Clipboard Manager as a slot of its own, beside Notchy. */
  showClipboard: boolean;
  showMascots: boolean;
  /** Each open app's window count on its icon, and its windows fanned out when the pointer rests on it. */
  showWindows: boolean;
  pinned: AppRingPin[];
  /** Ids of what the user removed from the ring. */
  hidden: string[];
  notchyActions: string[];
  look: AppRingLook;
  accent: AppRingAccent;
}

/**
 * Alt+Space is the Mac's default and is Windows's own window menu, so the
 * default here adds Control: a platform-forced difference (docs/parity).
 */
export const APP_RING_DEFAULT_SHORTCUT = "Ctrl+Alt+Space";

export const APP_RING_DEFAULTS = {
  enabled: false,
  middleButton: true,
  sideButton: "off" as AppRingSideButton,
  shortcutEnabled: true,
  doublePress: true,
  showDock: true,
  showOtherApps: true,
  showDockFolders: true,
  showTrash: true,
  showNotchy: true,
  showClipboard: true,
  showMascots: true,
  showWindows: true,
  look: "auto" as AppRingLook,
  accent: "system" as AppRingAccent,
} as const;

/** Where a fresh install starts: the Mac's defaults, and the six actions the old wheel shipped with. */
export const APP_RING_SETTINGS: AppRingSettings = {
  enabled: APP_RING_DEFAULTS.enabled,
  middleButton: APP_RING_DEFAULTS.middleButton,
  passThrough: [],
  sideButton: APP_RING_DEFAULTS.sideButton,
  shortcutEnabled: APP_RING_DEFAULTS.shortcutEnabled,
  shortcut: APP_RING_DEFAULT_SHORTCUT,
  doublePress: APP_RING_DEFAULTS.doublePress,
  showDock: APP_RING_DEFAULTS.showDock,
  showOtherApps: APP_RING_DEFAULTS.showOtherApps,
  showTrash: APP_RING_DEFAULTS.showTrash,
  showNotchy: APP_RING_DEFAULTS.showNotchy,
  showClipboard: APP_RING_DEFAULTS.showClipboard,
  showMascots: APP_RING_DEFAULTS.showMascots,
  showWindows: APP_RING_DEFAULTS.showWindows,
  pinned: [],
  hidden: [],
  notchyActions: ["openIsland", "clipboard", "playPause", "nextTrack", "timer", "settings"],
  look: APP_RING_DEFAULTS.look,
  accent: APP_RING_DEFAULTS.accent,
};
