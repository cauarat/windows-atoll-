// Settings › Radial menu — AppRingSettingsView.swift, group for group: the
// switch, "Open it with", "On the ring", "In the Notchy slot", "Look", and
// "Show the ring".
//
// Everything is one object in settings.json, `appRing`
// (core/appRing/catalog.ts); Rust starts and stops listening as it is saved
// (app_ring/controller.rs).
//
// Where Windows differs, and why (docs/parity/README.md):
// - No Accessibility row: nothing has to be granted here.
// - No trackpad row and no haptics: three fingers and the Force Touch tick
//   are the Mac's.
// - "Taskbar apps" where the Mac says "Dock apps", and no "Dock folders":
//   the taskbar keeps none.
// - Style has no Liquid Glass, which is macOS 26's.
// - The shortcut's default is Ctrl+Alt+Space: Alt+Space, the Mac's ⌥Space, is
//   Windows's own window menu.
// - "Hide" in an app's menu on the ring is "Minimize", and "Show in Finder"
//   is "Show in File Explorer".

import "./radial.css";
import { Bridge, type RingTriggers } from "../../core/bridge";
import { RADIAL_ACTIONS, RADIAL_ACTION_ICON, RADIAL_ACTION_TITLE, sanitizedRadialActions } from "../../core/appRing/actions";
import {
  APP_RING, APP_RING_ACCENTS, APP_RING_ACCENT_HEX, APP_RING_LOOK_TITLE, APP_RING_SIDE_BUTTONS,
  APP_RING_SIDE_BUTTON_TITLE, type AppRingAccent, type AppRingLook, type AppRingSettings, type AppRingSideButton,
} from "../../core/appRing/catalog";
import { t } from "../../core/i18n";
import { h } from "../../views/dom";
import {
  checkbox, groupBox, hint, iconButton, inlineRow, label, menuButton, popup, pushButton, segmented, shortcutRecorder,
  spacer, stack, type Child, type MenuEntry,
} from "../controls";
import { ringGlyph } from "../../appRing/glyphs";
import { rerenderPane } from "../shell";
import { save, settings } from "../store";

const LABEL_WIDTH = 130;

/**
 * Linux shares this window with Windows. There the pinned apps are the
 * desktop's dock, an app is a launcher entry rather than a program, and the
 * list of apps that keep their middle click does not exist yet.
 */
const ON_LINUX = /\b(Linux|X11)\b/.test(navigator.userAgent);

/**
 * How the ring is opened on this machine. Under Wayland no program hears a
 * mouse button or registers a key: the desktop binds the shortcut, and the
 * rows that depend on a button, or on knowing which app is in front, are not
 * there. Asked once before Settings draws (settings/main.ts).
 */
let triggers: RingTriggers = { mouse: true, desktopShortcut: false, described: null, refused: null };

export function setRingTriggers(now: RingTriggers): void {
  triggers = now;
}

/** The ring's settings, the one object every control here writes into. */
const ring = (): AppRingSettings => settings.appRing;

/** Saves, and draws the pane again where what is shown depends on what changed. */
function changed(redraw = false): void {
  void save();
  if (redraw) rerenderPane();
}

/** The Mac's 12-point semibold line over a list. */
const heading = (text: string): HTMLElement => h("div", { class: "radial-heading", text });

// ── The switch ───────────────────────────────────────────────────────────────

function switchGroup(): HTMLElement {
  return groupBox(null,
    checkbox(t("Use the radial menu"), ring().enabled, (on) => {
      ring().enabled = on;
      changed(true);
    }),
    hint(triggers.mouse
      ? t("Press the middle mouse button to open your apps in a ring around the pointer. Flick toward one and let go, or click quickly and choose with a second click.")
      : t("Hold the shortcut to open your apps in a ring around the pointer. Flick toward one and let go, or press it briefly and choose with a click.")),
  );
}

// ── Open it with ─────────────────────────────────────────────────────────────

function triggerGroup(): HTMLElement {
  if (!triggers.mouse) return groupBox(t("Open it with"), desktopShortcutRow());
  return groupBox(t("Open it with"), stack(12,
    stack(6,
      checkbox(t("Middle button"), ring().middleButton, (on) => {
        ring().middleButton = on;
        changed(true);
      }),
      ring().middleButton && !ON_LINUX ? passThroughRows() : null,
    ),
    inlineRow(
      label(t("Side button"), LABEL_WIDTH),
      popup<AppRingSideButton>(
        APP_RING_SIDE_BUTTONS.map((value) => ({ value, label: t(APP_RING_SIDE_BUTTON_TITLE[value]) })),
        ring().sideButton,
        (value) => {
          ring().sideButton = value;
          changed();
        },
        { ariaLabel: t("Side button") },
      ),
    ),
    shortcutRow(),
    checkbox(t("Press twice to go back to the previous app"), ring().doublePress, (on) => {
      ring().doublePress = on;
      changed();
    }),
  ));
}

/** The apps that keep their middle click: a browser's, to open a link in a new tab. */
function passThroughRows(): HTMLElement {
  const kept = ring().passThrough;
  const head = inlineRow(
    hint(t("Let the middle click through in:")),
    kept.length === 0 ? h("span", { class: "radial-none", text: t("no app") }) : null,
    addAppMenu((id, path, title) => {
      if (!kept.some((app) => app.id === id)) kept.push({ id, path, title });
      changed(true);
    }),
  );
  const rows = kept.map((app, i) => inlineRow(
    h("span", { class: "radial-hidden", text: app.title }),
    iconButton("minus.circle", () => {
      kept.splice(i, 1);
      changed(true);
    }, { title: t("Remove") }),
  ));
  const el = stack(4, head, ...rows);
  el.style.paddingLeft = "20px";
  return el;
}

/** "Keyboard shortcut": held, the ring is up; let go, what is aimed at is chosen. */
function shortcutRow(): HTMLElement {
  const taken = h("div", { class: "radial-taken", text: t("Another app already uses this shortcut.") });
  taken.hidden = true;
  // Asked after the save has registered it, which is when it is known.
  const check = async () => {
    await save();
    const refused = ring().enabled && ring().shortcutEnabled ? await Bridge.ringShortcutError() : null;
    taken.hidden = !refused;
  };
  const recorder = shortcutRecorder(ring().shortcut, (accelerator) => {
    ring().shortcut = accelerator;
    void check();
  }, { disabled: !ring().shortcutEnabled });
  const toggle = checkbox(t("Keyboard shortcut"), ring().shortcutEnabled, (on) => {
    ring().shortcutEnabled = on;
    recorder.setDisabled(!on);
    void check();
  });
  toggle.style.width = "150px";
  void Bridge.ringShortcutError().then((refused) => {
    taken.hidden = !(refused && ring().enabled && ring().shortcutEnabled);
  });
  return stack(6, inlineRow(toggle, recorder), taken);
}

/**
 * The same row where the desktop binds the shortcut: what it bound, in its
 * own words, in place of a recorder — recording one here would change
 * nothing — and where to change it.
 */
function desktopShortcutRow(): HTMLElement {
  const bound = h("span", { class: "radial-hidden" });
  const refused = h("div", { class: "radial-taken", text: t("The desktop did not set this shortcut.") });
  const show = () => {
    const on = ring().enabled && ring().shortcutEnabled;
    bound.textContent = triggers.described || t("Not set");
    bound.hidden = !on;
    refused.hidden = !(on && triggers.refused);
  };
  // The desktop answers in its own time: it may be asking the user.
  const ask = async () => {
    const now = await Bridge.ringTriggers();
    if (now) triggers = now;
    show();
  };
  const toggle = checkbox(t("Keyboard shortcut"), ring().shortcutEnabled, (on) => {
    ring().shortcutEnabled = on;
    show();
    void save().then(() => window.setTimeout(() => void ask(), 1500));
  });
  toggle.style.width = "150px";
  show();
  void ask();
  return stack(6,
    inlineRow(toggle, bound),
    refused,
    hint(t("The desktop keeps this shortcut: change it in the system's keyboard settings.")),
  );
}

// ── On the ring ──────────────────────────────────────────────────────────────

function contentGroup(): HTMLElement {
  const toggle = (text: string, key: "showDock" | "showOtherApps" | "showTrash" | "showNotchy" | "showClipboard" | "showMascots") =>
    checkbox(text, ring()[key], (on) => {
      ring()[key] = on;
      changed();
    });
  const grid = h("div", { class: "radial-grid" },
    toggle(ON_LINUX ? t("Dock apps") : t("Taskbar apps"), "showDock"),
    // Which apps are open is not something a program is told under Wayland.
    triggers.mouse ? toggle(t("Other open apps"), "showOtherApps") : null,
    toggle(t("Trash"), "showTrash"),
    toggle("Notchy", "showNotchy"),
    toggle(t("Clipboard"), "showClipboard"),
    toggle(t("Mascots"), "showMascots"),
  );
  return groupBox(t("On the ring"), stack(12, grid, pinsSection(), hiddenSection()));
}

// ── Windows ──────────────────────────────────────────────────────────────────

/**
 * Each app's windows: AppRingSettingsView's "Windows" box. Its two Mac rows
 * have no twin here — browser tabs are the Mac's only (the owner's choice),
 * and nothing asks for leave to picture a window — and under Wayland, which
 * shows nobody else's windows, there is no box at all (docs/parity).
 */
function windowsGroup(): HTMLElement | null {
  if (!triggers.mouse) return null;
  const on = ring().showWindows;
  return groupBox(t("Windows"), stack(10,
    checkbox(t("Show each app's windows"), on, (value) => {
      ring().showWindows = value;
      changed(true);
    }),
    hint(t("A number on each open app says how many windows it has. Rest the pointer on an app to see its windows, and choose one to bring it forward.")),
    on ? hint(ON_LINUX
      ? t("Only the windows of the current desktop are counted. Their previews need a compositing window manager; without one, each window shows as a card with its title.")
      : t("Only the windows of the current desktop are counted. A minimized window shows as a card with its title.")) : null,
  ));
}

/** "Your apps": kept on the ring even when closed, in an order of one's own. */
function pinsSection(): HTMLElement {
  const pins = ring().pinned;
  const rows = pins.map((pin, i) => inlineRow(
    h("span", { class: "radial-app", text: pin.title }),
    spacer(),
    iconButton("chevron.up", () => {
      if (i === 0) return;
      [pins[i - 1], pins[i]] = [pins[i], pins[i - 1]];
      changed(true);
    }, { disabled: i === 0, title: t("Move up") }),
    iconButton("chevron.down", () => {
      if (i >= pins.length - 1) return;
      [pins[i + 1], pins[i]] = [pins[i], pins[i + 1]];
      changed(true);
    }, { disabled: i === pins.length - 1, title: t("Move down") }),
    iconButton("minus.circle", () => {
      pins.splice(i, 1);
      changed(true);
    }, { title: t("Remove") }),
  ));
  return stack(6,
    heading(t("Your apps")),
    hint(ON_LINUX
      ? t("They stay on the ring even when closed, after the Dock's apps.")
      : t("They stay on the ring even when closed, after the taskbar's apps.")),
    ...rows,
    addAppMenu(pin),
  );
}

/** Keeps an app on the ring, and takes it off the hidden list if it was there. */
function pin(id: string, path: string | null, title: string): void {
  const r = ring();
  r.hidden = r.hidden.filter((x) => x !== id);
  if (!r.pinned.some((p) => p.id === id)) r.pinned.push({ id, path, title });
  changed(true);
}

/** "Add App…": the apps that are open now, or any program on disk, handed to `add`. */
function addAppMenu(add: (id: string, path: string | null, title: string) => void): HTMLElement {
  // Asked for when the menu opens: what is running is whatever it is then.
  let open: { id: string; path: string | null; title: string }[] = [];
  const button = menuButton(t("Add App…"), () => {
    const entries: MenuEntry[] = open
      .sort((a, b) => a.title.localeCompare(b.title))
      .map((app) => ({ label: app.title, onSelect: () => add(app.id, app.path, app.title) }));
    if (entries.length) entries.push("separator");
    entries.push({
      label: t("Choose…"),
      onSelect: () => void chooseApp(add),
    });
    return entries;
  }, { symbol: "plus" });
  void Bridge.ringRunningApps().then((apps) => {
    open = apps ?? [];
  });
  return button;
}

/** Any program on disk, or a shortcut to one. */
async function chooseApp(add: (id: string, path: string | null, title: string) => void): Promise<void> {
  const { open } = await import("@tauri-apps/plugin-dialog");
  const kinds = ON_LINUX ? ["desktop"] : ["exe", "lnk"];
  const picked = await open({ multiple: false, filters: [{ name: kinds.join(", "), extensions: kinds }] });
  if (typeof picked !== "string") return;
  const app = await Bridge.ringDescribeApp(picked);
  if (app) add(app.id, app.path, app.title);
}

/** What "Remove from Ring" took off, each with the way back. */
function hiddenSection(): Child {
  const hidden = ring().hidden;
  // The ring's own menus are what fill this list; until one has, there is
  // nothing to say about it.
  if (hidden.length === 0) return null;
  return stack(6,
    heading(t("Hidden from the ring")),
    ...hidden.map((id) => inlineRow(
      h("span", { class: "radial-hidden", text: hiddenName(id) }),
      pushButton(t("Show again"), () => {
        ring().hidden = ring().hidden.filter((x) => x !== id);
        changed(true);
      }, { small: true }),
    )),
  );
}

/** A removed item's name: a program's file name, a mascot's pill. */
function hiddenName(id: string): string {
  if (id.startsWith("mascot:")) return id.slice("mascot:".length).replace(/^integration_/, "");
  const file = id.split(/[\\/]/).pop() ?? id;
  return file.replace(/\.(exe|lnk)$/i, "");
}

// ── In the Notchy slot ───────────────────────────────────────────────────────

function actionsGroup(): HTMLElement {
  const r = ring();
  // What is stored, cleaned the way the ring cleans it, so the rows are the
  // buttons the fan will have.
  const actions = sanitizedRadialActions(r.notchyActions);
  const write = () => {
    r.notchyActions = [...actions];
    changed(true);
  };
  const rows = actions.map((action, i) => inlineRow(
    // The ring's own drawing of it, so the row shows the button it stands for.
    h("span", { class: "radial-action-icon" }, ringGlyph(RADIAL_ACTION_ICON[action], 11)),
    popup(
      RADIAL_ACTIONS.map((value) => ({ value, label: t(RADIAL_ACTION_TITLE[value]) })),
      action,
      (value) => {
        actions[i] = value;
        write();
      },
      { ariaLabel: t(RADIAL_ACTION_TITLE[action]) },
    ),
    spacer(),
    iconButton("chevron.up", () => {
      if (i === 0) return;
      [actions[i - 1], actions[i]] = [actions[i], actions[i - 1]];
      write();
    }, { disabled: i === 0, title: t("Move up") }),
    iconButton("chevron.down", () => {
      if (i >= actions.length - 1) return;
      [actions[i + 1], actions[i]] = [actions[i], actions[i + 1]];
      write();
    }, { disabled: i === actions.length - 1, title: t("Move down") }),
    iconButton("minus.circle", () => {
      if (actions.length <= APP_RING.notchyActionsMin) return;
      actions.splice(i, 1);
      write();
    }, { disabled: actions.length <= APP_RING.notchyActionsMin, title: t("Remove") }),
  ));
  const add = actions.length < APP_RING.notchyActionsMax
    ? menuButton(t("Add"), () => RADIAL_ACTIONS
      .filter((a) => !actions.includes(a))
      .map((a) => ({
        label: t(RADIAL_ACTION_TITLE[a]),
        onSelect: () => {
          actions.push(a);
          write();
        },
      })), { symbol: "plus" })
    : null;
  return groupBox(t("In the Notchy slot"), stack(6,
    hint(t("From 1 to 9 actions. One that is unavailable greys out in place, so the same flick keeps meaning the same thing.")),
    ...rows,
    add,
  ));
}

// ── Look ─────────────────────────────────────────────────────────────────────

/** The looks there are here: Liquid Glass is macOS 26's. */
const LOOKS: readonly AppRingLook[] = ["auto", "glass", "outline"];

function lookGroup(): HTMLElement {
  const r = ring();
  const swatch = (accent: AppRingAccent) => {
    const el = h("button", {
      type: "button",
      class: r.accent === accent ? "radial-swatch on" : "radial-swatch",
      "aria-label": accent,
      onclick: () => {
        r.accent = accent;
        changed(true);
      },
    });
    el.style.background = APP_RING_ACCENT_HEX[accent] ?? "AccentColor";
    return el;
  };
  return groupBox(t("Look"), stack(12,
    inlineRow(
      label(t("Style"), LABEL_WIDTH),
      segmented(
        LOOKS.map((value) => ({ value, label: t(APP_RING_LOOK_TITLE[value]) })),
        // Chosen on a Mac and carried over: Liquid Glass is drawn as glass here.
        r.look === "liquidGlass" ? "glass" : r.look,
        (value) => {
          r.look = value;
          changed();
        },
        { ariaLabel: t("Style") },
      ),
    ),
    inlineRow(
      label(t("Accent colour"), LABEL_WIDTH),
      h("div", { class: "radial-swatches" }, ...APP_RING_ACCENTS.map(swatch)),
    ),
  ));
}

// ── The pane ─────────────────────────────────────────────────────────────────

export function renderRadial(): Node[] {
  const show = pushButton(t("Show the ring"), () => void Bridge.ringShow(), { disabled: !ring().enabled });
  return [stack(12, switchGroup(), triggerGroup(), contentGroup(), windowsGroup(), actionsGroup(), lookGroup(), inlineRow(show))];
}
