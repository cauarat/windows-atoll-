// Entry point: boot the bridge, wire the island, start the greeting.

import "./style.css";
import {
  Bridge, IS_TAURI, onEvent, type AsideKind, type AttachedDisplay, type Dropped, type PageState, type ScreenInfo,
} from "./core/bridge";
import { setPageState } from "./core/pageState";
import { Sound } from "./core/sound";
import { State, type Settings } from "./core/state";
import { Island } from "./island/island";
import { registerHookHandlers } from "./island/hooks";
import { refreshConfigured } from "./island/integrations";
import { registerMediaHandlers } from "./island/media";
import { keepMessagesQuiet, registerMessageHandlers } from "./island/messages";
import { startPillPresence } from "./island/presence";
import { startRingPills } from "./island/ringPills";
import type { RingDo } from "./core/appRing/protocol";
import { Agenda } from "./island/agenda";
import { Hydration } from "./core/hydrationStore";
import { NewYear } from "./island/newYear";
import { Recap } from "./core/recapStore";
import { Updates } from "./core/updates";
import { WhatsNew } from "./core/whatsNew";
import { Guard } from "./core/tourGuard";
import { Jarvis } from "./core/jarvisStore";
import { resolve, setLanguage } from "./core/i18n";

/** `AppDelegate.offerWhatsNew`: the hello first, then what is new. */
const NEWS_AFTER_LAUNCH_MS = 2500;

async function main() {
  const root = document.getElementById("root");
  if (!root) return;

  void Sound.preload();

  const island = new Island(root);

  const boot = await Bridge.boot();
  if (boot) {
    State.settings = { ...State.settings, ...boot.settings };
    State.mediaAvailable = boot.media;
    State.accountName = boot.accountName ?? null;
    // Before applySettings: a dropped position is a fraction of the work area,
    // so the island cannot place itself until it knows what that area is.
    island.setScreen(boot.screen);
  }
  // Before the first paint, so no card is drawn in English and corrected a
  // frame later. Rust is told too: its tray cannot read the system language on
  // Windows, and navigator.language can.
  //
  // The island was built above, before the settings were read, and a view keeps
  // the words it was built with: anything but English is built again here.
  if (setLanguage(State.settings.language)) island.rebuildViews();
  void Bridge.setLanguage(resolve(State.settings.language));
  island.applySettings();
  State.loadIntegrationTasks();
  if (boot && !boot.cursorPoll) island.followPageCursor();

  await onEvent<{ x: number; y: number }>("cursor", ({ x, y }) => island.onCursor(x, y));

  // The master switch is handled entirely in Rust — it has to work while this
  // window is hidden, which is exactly when an event sent here would be heard
  // by nobody. Only "open" still reaches the island.
  await onEvent<string>("tray", (what) => {
    if (what === "open") island.alert(State.defaultView());
    // "See what's new": from the icon by the clock, or from Settings.
    if (what === "news") island.showNews();
  });

  // The close shortcut, registered by Rust so it works whichever app has the
  // keyboard. The header's X does the same; neither reads the message, and on
  // a screen both put it away as its own X does.
  await onEvent<null>("close-shortcut", () => island.dismiss());

  // ChatGPT and the site: where each page stands, Escape pressed inside one,
  // and — debug builds only — a view to open for the CI screenshot run.
  await onEvent<PageState>("page-state", (state) => setPageState(state));
  await onEvent<{ label: string }>("page-escape", () => island.closeScreen());
  await onEvent<string>("smoke-open-view", (view) => island.openForSmoke(view));

  await onEvent<ScreenInfo>("screen-changed", (screen) => {
    island.setScreen(screen);
    void Bridge.reposition();
  });

  // Carrying the island (island.ts): the surface moved to the display the
  // pointer crossed onto, the island came down — the page's pointer-up or
  // Rust's — or the carry could not finish.
  await onEvent<ScreenInfo>("carry-surface", (screen) => island.onSurface(screen));
  await onEvent<Dropped>("island-dropped", (dropped) => island.land(dropped));
  await onEvent<null>("carry-abandoned", () => island.abandonCarry());
  await onEvent<boolean>("carry-split", (alt) => island.carryAlt(alt));

  // The little window beside the island (src/aside/): what was pressed in it.
  // One left up by a page that was reloaded belongs to nobody.
  await onEvent<{ kind: AsideKind; name: string }>("aside-press", ({ kind, name }) => island.asidePressed(kind, name));
  for (const kind of ["tour", "map", "menu"] as const) void Bridge.asideHide(kind);
  await onEvent<AttachedDisplay[]>("displays-changed", (displays) => {
    island.tour?.displaysChanged(displays);
    island.picker.changed(displays);
  });

  // The island resting on another display was clicked (src/replica/): come
  // over and open there. With the right button, its menu.
  await onEvent<string>("summon", (key) => island.summon(key));
  await onEvent<{ key: string; x: number; y: number }>("island-menu", ({ key, x, y }) => {
    if (!island.tour) void island.picker.showMenu(key, { x, y });
  });
  // The app ring (src-tauri/src/app_ring/): what it chose that is the island's
  // to run, and its two sounds, which play here like every other.
  await onEvent<RingDo>("ring-do", (what) => island.ringDo(what));
  await onEvent<string>("ring-sound", (name) => Sound.play(name));

  // The settings window writes preferences; apply them here without a restart.
  await onEvent<Settings>("settings-changed", (s) => {
    const was = State.settings.enabled;
    State.settings = { ...State.settings, ...s };
    // A view already on screen keeps the words it was built with, so the
    // language has to take effect before the island is asked to redraw.
    if (setLanguage(State.settings.language)) {
      void Bridge.setLanguage(resolve(State.settings.language));
      island.rebuildViews();
    }
    island.applySettings();
    if (was !== State.settings.enabled) {
      // reveal(), not launch(): a compact peek says it is back without
      // replaying the ten-second greeting on every flip.
      if (State.settings.enabled) island.reveal();
      else island.fsm.forceHidden();
    }
    State.loadIntegrationTasks();
    void refreshConfigured();
    Agenda.settingsChanged();
    // Its own settings travel by `storage` events, not this one; this is for
    // the deadline, re-read on the same occasions the Agenda re-reads its own.
    Hydration.wake();
    NewYear.look();
  });

  registerHookHandlers(island);
  void refreshConfigured();
  registerMessageHandlers(island);
  registerMediaHandlers(island);
  // Who is asleep: Now Playing with nothing playing, a service that cannot be
  // reached. After the handlers above, so it starts from what they report.
  startPillPresence();
  // After presence: what the ring is told includes who is asleep.
  startRingPills();

  // A meeting is about to start: open on the Agenda with it marked. The sound
  // plays even when the island will not open, so the heads-up is never silent.
  // This and the next two wait while the walkthrough shows a made-up day.
  Agenda.onDue = () => Guard.later(() => {
    Sound.play("approval");
    island.alert("agenda");
  });
  // `?seed-agenda` in a plain browser fills the tab with meetings around now.
  if (!IS_TAURI && new URLSearchParams(location.search).has("seed-agenda")) Agenda.seedForPreview();
  else Agenda.settingsChanged();

  // Time for water: open on the reminder. The store has already held it back
  // for a focus timer or an approval, and `alert` waits out the greeting.
  Hydration.onDue = () => Guard.later(() => {
    Sound.play("blip");
    island.alert("sip");
  });
  Hydration.load();

  // A new version is out: open on the card that offers it, once per version.
  // Rust's hourly check is what finds it; this only listens.
  Updates.current = boot?.version ?? "";
  Updates.onOffered = () => Guard.later(() => {
    Sound.play("proud");
    island.alert("update");
  });
  void Updates.load();

  // What this version brought, to be offered once and shown whenever asked for.
  WhatsNew.load(boot?.version ?? "", boot?.news ?? []);

  // Something in Jarvis asks for attention. The sound is the store's: it knows
  // a new notice from one that only comes back.
  Jarvis.onDue = () => island.alert("jarvis");
  Jarvis.onCollapse = () => island.collapse();
  Jarvis.taken = () => State.pendingApproval != null || State.isPinned || State.isComposing
    || State.paused || !State.settings.enabled || island.viewHoldsIslandOpen;
  // `?seed-jarvis=<scene>` in a plain browser puts a made-up one up, and asks
  // nothing of the real one (dev/jarvis-samples.ts).
  const scene = new URLSearchParams(location.search).get("seed-jarvis");
  if (import.meta.env.DEV && !IS_TAURI && scene !== null) {
    void import("../dev/jarvis-samples").then((samples) => samples.fill(scene));
  } else Jarvis.load("island", boot?.jarvis ?? false);

  // The crash notice goes out with the first greeting, whenever that is.
  let recoveredNote = boot?.recovered ?? false;
  const launch = () => {
    island.launch();
    // After launch(), not before: launch() puts the island in its greeting
    // state, which would have overridden the notice and folded it away half a
    // second later. The notice no longer cuts the greeting short either —
    // `alert()` holds it back until the animation has played out and delivers
    // it then.
    if (recoveredNote) {
      recoveredNote = false;
      island.noteRecovered();
    }
  };

  // The welcome is over — finished, skipped, or its window closed — so say
  // hello, with the name it just learned. Rust has already brought the window
  // up again if the welcome had it parked. Also how "Show the welcome again…"
  // ends, and the hello is played again then. Not into a switched-off island,
  // which has no window to play it in, and never over a permission request
  // waiting for an answer: the greeting would take its card off the screen.
  await onEvent<null>("onboarding-finished", () => {
    keepMessagesQuiet(false);
    if (State.settings.enabled && !State.pendingApproval) launch();
  });

  // "Show the welcome again…": the island keeps running, but folds out of the
  // way if it was open, as the Mac's does.
  await onEvent<null>("onboarding-start", () => {
    if (State.mode === "expanded" && !State.pendingApproval) island.collapse();
  });

  // A first run opens on the welcome, in a window of its own, with this one
  // parked underneath — Rust decides, and says so in `boot.welcome`. The hello
  // waits for the welcome to end; everything else starts now, so the island
  // is ready under it and has simply not said anything yet.
  if (boot?.welcome) {
    // Somebody meeting Notchy is not told what changed: all of it is new.
    WhatsNew.settle();
    // Somebody signing in there can be sent a message before it ends.
    keepMessagesQuiet(true);
    island.start();
  } else {
    launch();
    // "I'm back! I learned a trick", after the hello — `alert` waits it out.
    window.setTimeout(() => {
      if (State.settings.enabled && WhatsNew.offer()) island.alert("news");
    }, NEWS_AFTER_LAUNCH_MS);
  }
  // Asleep until ten seconds before the turn of the year. It waits out the
  // hello, the welcome and the card above.
  Recap.start();
  NewYear.start(island.yearHost);

  // In a plain browser there is no wake strip behind the cursor: make the whole
  // page wake the island so the visuals can be checked with `npm run dev`.
  if (!IS_TAURI) {
    document.addEventListener("click", () => Sound.resume(), { once: true });
  }
}

void main();
