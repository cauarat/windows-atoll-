// Jarvis, alive: the look chosen in Settings, in the mood he is given — port of
// JarvisMascotView.swift.
//
// No ticker of his own. The island's frame loop calls `draw` like it does every
// other mascot's, so with the island hidden he costs nothing, and his radar
// stands still with him.

import type { BotStateName } from "../core/layout";
import { reducedMotion } from "../core/motion";
import { BotEngine, hexToRGB } from "./engine";
import { lookCharacter, sameLook, type JarvisLook } from "./jarvisLook";

/** Not faster than 60: a card he pinned can stay up all afternoon. */
const FRAME_S = 1 / 60;

/** Dress an engine as Jarvis. Cheap enough to be pushed every frame. */
export function wear(engine: BotEngine, look: JarvisLook) {
  if (engine.jarvis && sameLook(engine.jarvis, look)) return;
  engine.jarvis = { ...look };
  engine.bodyColor = hexToRGB(look.tone);
  engine.character = lookCharacter(look);
}

/** Move his radar by one frame. */
export function turnRadar(engine: BotEngine, dt: number) {
  switch (engine.state) {
    case "working":
    case "thinking":
    case "searching":
      return engine.jarvisRadar.advance(dt, "working");
    case "sleeping":
      return engine.jarvisRadar.advance(dt, "sleeping");
    default:
      return engine.jarvisRadar.advance(dt, "resting");
  }
}

/** Fits `canvas` to a CSS size at this screen's density, cleared and ready to draw on. */
function prepare(canvas: HTMLCanvasElement, w: number, h: number): CanvasRenderingContext2D | null {
  const dpr = Math.min(2, window.devicePixelRatio || 1);
  const pw = Math.round(w * dpr), ph = Math.round(h * dpr);
  if (canvas.width !== pw || canvas.height !== ph) {
    canvas.width = pw;
    canvas.height = ph;
  }
  const ctx = canvas.getContext("2d");
  ctx?.setTransform(dpr, 0, 0, dpr, 0, 0);
  ctx?.clearRect(0, 0, w, h);
  return ctx;
}

function blank(w: number, h: number): HTMLCanvasElement {
  const canvas = document.createElement("canvas");
  canvas.style.display = "block";
  canvas.style.width = `${w}px`;
  canvas.style.height = `${h}px`;
  canvas.setAttribute("aria-hidden", "true");
  return canvas;
}

export interface JarvisMascotOptions {
  /**
   * The canvas's side, like every mascot's: the body takes 60 % of it, and the
   * headset, a hat and the badge need the rest.
   */
  size: number;
  /** Extra room above, for what floats off him (the z's of a sleeping one). */
  overhang?: number;
  /** A slot on the tab: bigger eyes, and a look that wanders. Always so up to 40 px. */
  mini?: boolean;
  /** A mini's eyes brought back down, on the tab (`EYE_TRIM` in core/tab.ts). */
  eyeTrim?: number;
  /** What he has on, asked every frame: Settings and the season can change it while he is up. */
  look: () => JarvisLook;
}

export class JarvisMascot {
  readonly el: HTMLCanvasElement;
  readonly engine = new BotEngine();
  private readonly size: number;
  private readonly height: number;
  private readonly look: () => JarvisLook;
  private greeted = false;
  private gone = false;
  /** Time since the last picture, and how far into the next one's turn we are. */
  private since = 0;
  private phase = FRAME_S;

  constructor({ size, overhang = 0, mini = false, eyeTrim = 1, look }: JarvisMascotOptions) {
    this.size = size;
    this.height = size + overhang;
    this.look = look;
    this.el = blank(size, this.height);
    this.engine.isMini = mini || size <= 40;
    this.engine.eyeTrim = eyeTrim;
    this.engine.particleOverhang = overhang;
  }

  setMood(mood: BotStateName) {
    // The first one plays even when it is `idle`, the state an engine is born in.
    this.engine.setState(mood, !this.greeted);
    this.greeted = true;
  }

  /** For the frame loop: whether another frame would show anything new. */
  get busy(): boolean {
    return !this.gone && (this.engine.busy || !reducedMotion());
  }

  /**
   * One frame of the island's loop.
   *
   * @param dt seconds since the loop's last frame.
   * @param lookX where the pointer is from him, −1…1, to the right.
   * @param lookY the same, upwards. `lookAt` works both out.
   */
  draw(dt: number, lookX = 0, lookY = 0) {
    if (this.gone) return;
    this.since += dt;
    this.phase += dt;
    if (this.phase < FRAME_S - 0.001) return;
    this.phase = Math.min(Math.max(this.phase - FRAME_S, 0), FRAME_S);
    const step = Math.min(0.05, this.since);
    this.since = 0;

    const { engine } = this;
    wear(engine, this.look());
    engine.lookX = lookX;
    engine.lookY = lookY;
    engine.update(step);
    if (!reducedMotion()) turnRadar(engine, step);
    const ctx = prepare(this.el, this.size, this.height);
    if (ctx) engine.draw(ctx, this.size, this.height);
  }

  /** The look towards a point of the window, from wherever he was put. */
  lookAt(x: number, y: number): [lookX: number, lookY: number] {
    const at = this.el.getBoundingClientRect();
    return [
      Math.tanh((x - at.left - at.width / 2) / 260),
      -Math.tanh((y - at.top - at.height / 2) / 200),
    ];
  }

  destroy() {
    this.gone = true;
    this.el.remove();
  }
}

/**
 * Jarvis standing still and facing you: the picture and the tiles in Settings.
 *
 * @param size the canvas's side, not the body's as in `characterPreview`.
 */
export function jarvisStill(look: JarvisLook, size: number): HTMLCanvasElement {
  const canvas = blank(size, size);
  const ctx = prepare(canvas, size, size);
  if (!ctx) return canvas;
  const engine = new BotEngine();
  engine.festiveStill = true;
  wear(engine, look);
  engine.setState("idle", true);
  engine.update(0.6);
  engine.yaw = 0;
  engine.pitch = 0;
  engine.roll = 0;
  engine.tilt = 0;
  engine.open = 1;
  engine.sx = 1;
  engine.sy = 1;
  engine.ox = 0;
  engine.oy = 0;
  engine.draw(ctx, size, size);
  return canvas;
}
