// Jarvis's own mark, from his site: the radar, its sweep turning round the lit
// core. The one on his headset, seen straight on and small — port of
// JarvisMark.swift.
//
// Drawn on its own dark glass, so it reads the same on the island and on a
// light Settings window.

import { reducedMotion } from "../core/motion";
import { State } from "../core/state";
import { tint } from "./jarvisHeadset";
import { EVERYDAY } from "./jarvisLook";

const TAU = Math.PI * 2;
/** Where the sweep stands when it does not turn. */
const RESTING = -Math.PI * 0.45;
/** The pace of the radar on his headset, at rest. */
const PACE = 1.6;
const FRAME_MS = 1000 / 30;
/** How long to wait for a mark that is not in the page yet. */
const PATIENCE = 30;

interface Mark {
  side: number;
  turns: boolean;
  light: () => string;
  /** What it was last drawn as, to leave a still one alone. */
  drawn: string;
}

const marks = new WeakMap<HTMLCanvasElement, Mark>();
/** Held weakly: a view that is rebuilt drops its marks without a word. */
const all = new Set<WeakRef<HTMLCanvasElement>>();
let timer: ReturnType<typeof setTimeout> | null = null;
let unseen = 0;
let listening = false;

function paint(canvas: HTMLCanvasElement, mark: Mark, spin: number) {
  const light = mark.light(), dpr = Math.min(2, window.devicePixelRatio || 1);
  const drawn = `${light} ${spin} ${dpr}`;
  if (drawn === mark.drawn) return;
  mark.drawn = drawn;

  const px = Math.round(mark.side * dpr);
  if (canvas.width !== px) canvas.width = canvas.height = px;
  const x = canvas.getContext("2d");
  if (!x) return;
  const r = mark.side / 2;
  x.setTransform(dpr, 0, 0, dpr, 0, 0);
  x.clearRect(0, 0, mark.side, mark.side);
  x.translate(r, r);
  const circle = (k: number) => {
    x.beginPath();
    x.arc(0, 0, r * k, 0, TAU);
  };
  circle(1);
  x.fillStyle = "#07090D";
  x.fill();
  circle(0.8);
  x.strokeStyle = "rgba(255,255,255,0.2)";
  x.lineWidth = Math.max(r * 0.09, 0.6);
  x.stroke();

  // Bright at its head, gone at its tail.
  const length = 2.3, steps = 12;
  x.lineWidth = r * 0.24;
  for (let i = 0; i < steps; i++) {
    x.beginPath();
    x.arc(0, 0, r * 0.8, spin + length * i / steps, spin + length * (i + 1) / steps + (i < steps - 1 ? 0.03 : 0));
    x.strokeStyle = tint(light, Math.pow((i + 1) / steps, 0.8));
    x.stroke();
  }
  circle(0.4);
  x.strokeStyle = light;
  x.lineWidth = Math.max(r * 0.12, 0.8);
  x.stroke();
  circle(0.17);
  x.fillStyle = light;
  x.fill();
}

const spinNow = () => (performance.now() / 1000 * PACE) % TAU;

/** Draws every mark in the page, and says whether any of them is turning. */
function frame(): boolean {
  const open = State.mode === "expanded", calm = reducedMotion(), spin = spinNow();
  let turning = false;
  for (const ref of all) {
    const canvas = ref.deref(), mark = canvas && marks.get(canvas);
    if (!canvas || !mark) {
      all.delete(ref);
      continue;
    }
    if (!canvas.isConnected) continue;
    if (!mark.turns || calm) paint(canvas, mark, RESTING);
    else if (open) {
      paint(canvas, mark, spin);
      turning = true;
    }
  }
  return turning;
}

/**
 * Runs only while the island is open and there is a mark in it: closed, the
 * timer is gone, and the island's next change starts it again.
 */
function tick() {
  timer = null;
  const turning = frame();
  unseen = turning ? 0 : unseen + 1;
  if (State.mode === "expanded" && !reducedMotion() && all.size && unseen < PATIENCE) {
    timer = setTimeout(tick, FRAME_MS);
  }
}

function wake() {
  unseen = 0;
  if (timer === null) tick();
}

/**
 * @param side in CSS px.
 * @param turns whether the sweep turns. It only does so on an open island: at
 *   rest it stands still, and costs nothing.
 * @param light the colour he lights up in, asked again whenever it is drawn.
 */
export function jarvisMark(
  side: number, turns = false, light: () => string = () => EVERYDAY.light,
): HTMLCanvasElement {
  const canvas = document.createElement("canvas");
  canvas.style.display = "block";
  canvas.style.width = `${side}px`;
  canvas.style.height = `${side}px`;
  canvas.setAttribute("aria-hidden", "true");
  const mark: Mark = { side, turns, light, drawn: "" };
  marks.set(canvas, mark);
  all.add(new WeakRef(canvas));
  paint(canvas, mark, turns && !reducedMotion() ? spinNow() : RESTING);
  if (!listening) {
    listening = true;
    State.subscribe(wake);
    window.matchMedia?.("(prefers-reduced-motion: reduce)").addEventListener?.("change", wake);
  }
  wake();
  return canvas;
}
