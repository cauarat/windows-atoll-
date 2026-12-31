// A resting copy of the island: the page in each of the windows replicas.rs
// puts on the displays the live island is not on, in "Every display" and
// "Custom". What it draws is replica.ts's; this wires it to Rust.

import "../style.css";
import { Bridge, onEvent, onOwnEvent } from "../core/bridge";
import { setLanguage } from "../core/i18n";
import { Jarvis } from "../core/jarvisStore";
import { QUIET, type ReplicaLayout, type RestingState, type YearOn } from "../core/replica";
import { Sound } from "../core/sound";
import { State, type Settings } from "../core/state";
import { Replica } from "./replica";

async function main() {
  const root = document.getElementById("root");
  if (!root) return;
  // Passive: the live island already plays every sound once.
  Sound.setEnabled(false);
  const replica = new Replica(root, (shown) => void Bridge.replicaShown(shown));
  let booted = false;
  let rest = { x: 0, y: 0 };

  // Listened to before asking where it is, so nothing sent in between is
  // missed; what arrives before the answer is drawn again from the answer.
  await onOwnEvent<ReplicaLayout>("replica-layout", (layout) => {
    rest = layout.rest;
    if (booted) replica.setLayout(layout);
  });
  await onOwnEvent<RestingState>("replica-state", (resting) => {
    if (booted) replica.setResting(resting);
  });
  await onOwnEvent<YearOn | null>("replica-year", (year) => {
    if (booted) replica.setYear(year);
  });
  window.addEventListener("resize", () => {
    if (booted) replica.resized();
  });
  await onEvent<Settings>("settings-changed", (s) => {
    State.settings = { ...State.settings, ...s };
    setLanguage(State.settings.language);
    if (booted) replica.settingsChanged();
  });

  const boot = await Bridge.replicaBoot();
  // Not wanted any more: destroyed while it loaded.
  if (!boot) return;
  State.settings = { ...State.settings, ...boot.settings };
  setLanguage(State.settings.language);
  // Read, never asked: his mascot sleeps on this tab too while he is away.
  Jarvis.load("settings", boot.jarvis);
  rest = boot.layout.rest;
  replica.boot(boot.layout, boot.resting ?? QUIET, boot.year);
  booted = true;

  // A click anywhere on it brings the live island over and opens it there —
  // the left button, as IslandReplicaClickView takes `mouseDown`. The right one
  // asks which displays it is on, where it was clicked. No keyboard: the window
  // never takes it.
  document.addEventListener("pointerdown", (e) => {
    if (e.button === 0) void Bridge.claimDisplay();
  });
  document.addEventListener("contextmenu", (e) => {
    e.preventDefault();
    void Bridge.replicaMenu(rest.x + e.clientX, rest.y + e.clientY);
  });
}

void main();
