// The app ring's page: the one in the window app_ring/controller.rs puts over
// the display the ring opened on. What it draws is ring.ts's; this wires it
// to Rust and runs its frames.
//
// It asks for nothing and decides nothing. A snapshot arrives when the ring
// opens, a patch for each change after it, and the page says once per opening
// that it has drawn — which is how the time from a press to a ring on screen
// is known rather than guessed. While the ring is closed no frame is asked
// for: nothing here runs.
//
// Under Wayland it also says which keys were typed, which nothing else can
// there, and draws its rehearsal — the ring it is shown as it loads, so that
// the first one asked for is not the first one drawn — all but transparent:
// its window cannot be put off the screen there.

import "../style.css";
import { Bridge, onEvent, onOwnEvent } from "../core/bridge";
import { APP_RING } from "../core/appRing/catalog";
import type { RingPatch, RingPills, RingSnapshot } from "../core/appRing/protocol";
import { RING_WINDOWS } from "../core/appRing/windows";
import { setLanguage } from "../core/i18n";
import { State, type Settings } from "../core/state";
import { AppRingView } from "./ring";
import { RingMenu, type RingMenuShown } from "./menu";

async function main() {
  const root = document.getElementById("root");
  if (!root) return;
  const view = new AppRingView(root);
  // Under Wayland a program is told which keys were typed only while it has
  // the keyboard, and the page is what has it: so the page says. Elsewhere a
  // hook or a grab already knows, and the page keeps quiet. Asked before
  // anything else: its first ring depends on the answer.
  const says = (await Bridge.ringPageSays()) === true;
  const menu = new RingMenu(root, (id) => void Bridge.ringMenu(id));

  let running = false;
  let last = 0;
  const step = (now: number) => {
    // A frame that waited — the window was hidden, the machine was busy —
    // moves the springs one ordinary frame, not a second's worth.
    const dt = Math.min((now - last) / 1000, 0.05);
    last = now;
    if (view.frame(dt)) requestAnimationFrame(step);
    else running = false;
  };
  const run = () => {
    if (running) return;
    running = true;
    last = performance.now();
    requestAnimationFrame(step);
  };

  // Whether the system asks for less motion is the page's to know.
  const calm = window.matchMedia("(prefers-reduced-motion: reduce)");
  await onOwnEvent<RingSnapshot>("ring-show", (snapshot) => {
    // A rehearsal (opening 0) on a window that is on the screen: drawn, and
    // too faint for a screen to show.
    root.style.opacity = says && snapshot.seq === 0 ? "0.001" : "";
    view.open({ ...snapshot, reduceMotion: snapshot.reduceMotion || calm.matches });
    run();
    // Two frames on: the first lays the ring out, the second has it on screen.
    requestAnimationFrame(() => requestAnimationFrame(() => void Bridge.ringPainted(snapshot.seq)));
  });
  await onOwnEvent<RingPatch>("ring-patch", (patch) => {
    view.patch(patch);
    run();
  });
  await onOwnEvent<boolean>("ring-hide", (animated) => {
    menu.show(null);
    view.close(animated);
    run();
  });
  await onOwnEvent<RingMenuShown | null>("ring-menu", (shown) => menu.show(shown));
  await onOwnEvent<string>("ring-menu-key", (key) => menu.key(key));
  await onOwnEvent<RingPills>("ring-pills", (pills) => {
    view.setPills(pills);
    run();
  });
  await onEvent<Settings>("settings-changed", (s) => {
    State.settings = { ...State.settings, ...s };
    setLanguage(State.settings.language);
  });

  const settings = await Bridge.ringBoot();
  if (settings) {
    State.settings = { ...State.settings, ...settings };
    setLanguage(State.settings.language);
  }

  // Where the pointer is comes from the window itself, not from here: a
  // page that comes back on screen is replayed the last position it knew.
  if (says) {
    document.addEventListener("keydown", (e) => {
      e.preventDefault();
      void Bridge.ringKey(e.key, e.ctrlKey, e.altKey, e.metaKey);
    });
  }

  // Where no hook takes the click first (Wayland, the preview), the page
  // reports it; where one does, the page never sees it.
  document.addEventListener("pointerdown", (e) => {
    // A menu is up: a press on it is its own to answer, and one anywhere
    // else puts it away and does no more.
    if (menu.isOpen) {
      if (!menu.holds(e.target)) void Bridge.ringMenu(null);
      return;
    }
    void Bridge.ringClick(e.clientX, e.clientY, e.button === 2);
  });
  document.addEventListener("contextmenu", (e) => e.preventDefault());
  // The wheel scrolls the column of an app's windows, a card at a time, or
  // the Clipboard's phrases, one at a time: a mouse's notch is a line, a
  // touchpad's pixels are a fraction of a card or of a pill.
  document.addEventListener("wheel", (e) => {
    e.preventDefault();
    const row = view.showsPhrases ? APP_RING.phrasePillHeight : RING_WINDOWS.cardHeight;
    const rows = e.deltaMode === WheelEvent.DOM_DELTA_PIXEL ? e.deltaY / row : e.deltaY;
    if (rows !== 0) void Bridge.ringWheel(rows);
  }, { passive: false });
}

void main();
