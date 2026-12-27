// The Settings sidebar, row for row as SettingsView.swift lists it (the
// `SettingsSidebarRow(...)` lines in its body). A parity test compares this
// table with the Swift, so it stays a plain exported constant: same ids, same
// order, the English title (the catalogue key — translated where it is drawn),
// the SF Symbol name and the tile colour.

export interface SettingsSection {
  /** The id `settingsSection` stores and the deep links name. Stable. */
  id: string;
  /** The English title, which is the catalogue key. */
  title: string;
  /** SF Symbol name; ./icons.ts draws it. */
  symbol: string;
  /** The tile colour. */
  color: string;
}

export const SETTINGS_SECTIONS: readonly SettingsSection[] = [
  { id: "general",      title: "General",        symbol: "gearshape.fill",                    color: "#8E939C" },
  { id: "activepills",  title: "Active pills",   symbol: "square.grid.2x2.fill",              color: "#F5A524" },
  { id: "island",       title: "Dynamic Island", symbol: "capsule.fill",                      color: "#EC4899" },
  { id: "radial",       title: "Radial menu",    symbol: "circle.grid.cross.fill",            color: "#F472B6" },
  { id: "aiagents",     title: "AI Agents",      symbol: "sparkles",                          color: "#E07950" },
  { id: "chat",         title: "Chat",           symbol: "bubble.left.and.bubble.right.fill", color: "#E07950" },
  { id: "integrations", title: "Integrations",   symbol: "puzzlepiece.extension.fill",        color: "#7C5CFF" },
  { id: "jarvis",       title: "Jarvis",         symbol: "bell.fill",                         color: "#5ACBE2" },
  { id: "characters",   title: "Characters",     symbol: "face.smiling.inverse",              color: "#2DD4BF" },
  { id: "hydration",    title: "Hydration",      symbol: "drop.fill",                         color: "#22D3EE" },
];

/** Panes Windows does not have yet: their rows are hidden until they land. */
export const PENDING: ReadonlySet<string> = new Set(["aiagents"]);

const ON_LINUX = typeof navigator !== "undefined" && /\b(Linux|X11)\b/.test(navigator.userAgent);

/**
 * Whether the app ring can be opened on this machine. Always on Windows. On
 * Linux only where there is an X server to listen through — under Wayland
 * nothing can take the middle click or say where the pointer is — so there
 * its pane is kept away until Rust says otherwise (`ring_available`):
 * switches that switch nothing are worse than no pane.
 */
let ringAvailable = !ON_LINUX;

/** What Rust answered. Before the sidebar is drawn. */
export function setRingAvailable(available: boolean): void {
  ringAvailable = available;
}

/** Whether Jarvis is on this computer (jarvis.rs). Until Rust says so, he is not. */
let jarvisHere = false;

/** What Rust answered. Before the sidebar is drawn. */
export function setJarvisHere(here: boolean): void {
  jarvisHere = here;
}

const pending = (id: string): boolean =>
  PENDING.has(id) || (id === "radial" && !ringAvailable) || (id === "jarvis" && !jarvisHere);

/** Where Settings opens when nothing else is asked for. */
export const DEFAULT_SECTION = "general";

/** The rows the sidebar shows, in order. */
export function visibleSections(): SettingsSection[] {
  return SETTINGS_SECTIONS.filter((s) => !pending(s.id));
}

/** `id` if it names a visible section, else null. */
export function sectionId(id: string | null | undefined): string | null {
  return id && SETTINGS_SECTIONS.some((s) => s.id === id) && !pending(id) ? id : null;
}
