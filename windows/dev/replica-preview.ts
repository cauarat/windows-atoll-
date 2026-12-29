// Dev harness: the island resting on a display it is not on — the real
// `Replica` (src/replica/replica.ts), fed what Rust and the live island would
// feed it. Not part of the app bundle.
//
// Outside Tauri nothing sizes the window, so each case is an iframe the size
// Rust would give the copy: the resting island's footprint at that display's
// spot (`restingRect`), on a 1920 × 1080 display with a 40 px taskbar.
//
//   /dev/replica-preview.html            every case, three times as big
//   /dev/replica-preview.html?zoom=1     every case, as big as it is
//   /dev/replica-preview.html?case=3     one of them, as its window
//
// A hidden browser pane runs no animation frames, so each case is stepped by
// hand, at twenty frames a second, for as long as it says (`steps`); `fold`
// then folds the live island away mid-way and keeps stepping, to catch the
// copy retracting. What it measured goes in <pre id="measure">, and on
// `window.__replica` to step further by hand.

import "../src/style.css";
import { METRICS, RULES_PC, restingRect } from "../src/core/anchor";
import { QUIET, type ReplicaLayout, type RestingState } from "../src/core/replica";
import { State } from "../src/core/state";
import { FRAME_MS, Replica } from "../src/replica/replica";

const SCREEN = { w: 1920, h: 1080 };
const WORK = { x: 0, y: 0, w: 1920, h: 1040 };

const OTHERS: RestingState["others"] = [
  { id: "integration_mattermost", color: "#1B6FF3", state: "idle", emote: null, miniEye: null },
  { id: "integration_ato", color: "#1B2FEB", state: "idle", emote: null, miniEye: null },
  { id: "integration_music", color: "#FA2D48", state: "working", emote: null, miniEye: null },
];

interface Case {
  label: string;
  position: string;
  /** The live island is on this display: the copy steps aside. */
  live?: boolean;
  resting: RestingState;
  /** Frames to step before the picture. */
  steps?: number;
  /** Fold the live island away after this many frames, and keep stepping. */
  fold?: number;
}

const CASES: Case[] = [
  { label: "Bottom right, the live island open on another display: Mochi and the faces",
    position: "bottom-right", resting: { ...QUIET, mode: "expanded", others: OTHERS } },
  { label: "Top centre, a focus timer running", position: "top-centre",
    resting: { ...QUIET, timer: { kind: "focus", total: 1501, ringing: false, paused: false, endsAt: Date.now() + 1501_000, remaining: 0 } } },
  { label: "Docked left: Mochi on top, the faces under him", position: "left:0.5",
    resting: { ...QUIET, others: OTHERS } },
  { label: "Docked right, a reminder to drink waiting", position: "right:0.3",
    resting: { ...QUIET, sip: 0.45 } },
  { label: "Dropped out in the open, the live island folded away: it stays the bar",
    position: "free:0.4,0.5", resting: { ...QUIET, mode: "hidden", others: OTHERS } },
  { label: "Bottom centre, the live island folded away: nothing left, the window hidden",
    position: "bottom-centre", resting: { ...QUIET, mode: "hidden" } },
  { label: "Docked left, the live island folded away: the strip on the edge",
    position: "left:0.5", resting: { ...QUIET, mode: "hidden" } },
  { label: "Ato owns the island: its orb in Mochi's place", position: "bottom-left",
    resting: { ...QUIET, owner: "integration_ato", ownerColor: "#1B2FEB", ato: "notify", botState: "approval",
      others: OTHERS.filter((o) => o.id !== "integration_ato") } },
  { label: "Mattermost's, a paused break timer", position: "top-left",
    resting: { ...QUIET, owner: "integration_mattermost", ownerColor: "#1B6FF3",
      timer: { kind: "rest", total: 300, ringing: false, paused: true, endsAt: null, remaining: 272 } } },
  { label: "Bottom right, folding away: three frames into the close", position: "bottom-right",
    resting: { ...QUIET, others: OTHERS }, steps: 11, fold: 8 },
  { label: "Bottom right, folded away: over, and the window hidden", position: "bottom-right",
    resting: { ...QUIET, others: OTHERS }, steps: 20, fold: 8 },
  { label: "The live island is on this display: the copy steps aside", position: "bottom-right",
    live: true, resting: { ...QUIET, others: OTHERS } },
];

/** The copy's window, as replicas.rs sizes it. */
function layoutFor(position: string, live = false): ReplicaLayout {
  const rest = restingRect(position, SCREEN, WORK, METRICS, RULES_PC);
  return {
    key: "w:preview",
    position,
    screen: { width: SCREEN.w, height: SCREEN.h },
    work: { x: WORK.x, y: WORK.y, width: WORK.w, height: WORK.h },
    rest: { x: rest.x, y: rest.y, width: rest.w, height: rest.h },
    live,
  };
}

const params = new URLSearchParams(location.search);
const only = params.get("case");

if (only == null) {
  document.documentElement.classList.add("gallery");
  const list = document.createElement("div");
  list.className = "cases";
  CASES.forEach((c, i) => {
    const { rest } = layoutFor(c.position);
    const zoom = Number(params.get("zoom")) || 3;
    const box = document.createElement("div");
    box.className = "case";
    box.innerHTML = `<p class="label"><b>${i}</b> ${c.label} — ${c.position}, ${rest.width} × ${rest.height}</p>`;
    const holder = document.createElement("div");
    holder.className = "holder";
    holder.style.width = `${rest.width * zoom}px`;
    holder.style.height = `${rest.height * zoom}px`;
    const frame = document.createElement("iframe");
    frame.src = `./replica-preview.html?case=${i}`;
    frame.width = String(rest.width);
    frame.height = String(rest.height);
    frame.style.transform = `scale(${zoom})`;
    holder.append(frame);
    box.append(holder);
    list.append(box);
  });
  document.body.append(list);
} else {
  const c = CASES[Number(only)] ?? CASES[0];
  const measure = document.getElementById("measure")!;
  const said: boolean[] = [];
  const replica = new Replica(document.getElementById("root")!, (shown) => said.push(shown));
  replica.boot(layoutFor(c.position, c.live), c.resting);
  let t = performance.now();
  const steps = c.steps ?? 12;
  for (let i = 0; i < steps; i++) {
    if (i === c.fold) {
      replica.setResting({ ...c.resting, mode: "hidden" });
      // The fold starts on the real clock: the frames count from there.
      t = performance.now();
    }
    t += FRAME_MS;
    replica.step(t);
  }
  const island = document.getElementById("island")!;
  const r = island.getBoundingClientRect();
  measure.textContent = JSON.stringify({
    shown: said,
    island: { x: r.x, y: r.y, w: r.width, h: r.height, radius: island.style.borderRadius, display: island.style.display },
    characters: State.settings.hideCharacters,
  });
  (window as unknown as { __replica: Replica }).__replica = replica;
}
