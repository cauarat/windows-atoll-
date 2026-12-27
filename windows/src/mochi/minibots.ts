// Mini Mochis (pills + compact grid) — port of MiniBotCanvasView.
// Each canvas owns a BotEngine; the island's frame loop ticks every live one.

import { BotEngine, hexToRGB } from "./engine";
import { State, type AgentTask } from "../core/state";
import type { BotStateName } from "../core/layout";
import { bodyHex, shownState, type PillPresence } from "../core/pillPresence";
import { ATO_PILL, AtoDriver, atoFestiveFrom, atoStateFor, drawAtoInBotFrame, reactionFrom } from "../ato/view";

interface MiniBot {
  canvas: HTMLCanvasElement;
  engine: BotEngine;
  cssSize: number;
  taskId: string;
  /** Ato wears its own mascot rather than a Mochi in Ato's colour. */
  ato: AtoDriver | null;
  state: BotStateName;
  /** The pill's own colour, before a disconnected service fades it. */
  color: string;
  /** What he was last dressed for, so the colour is mixed on a change and not every frame. */
  presence: PillPresence | null;
  /** A level 0…1 that makes him a glass of water, asked every frame — `MiniBotCanvasView(waterLevel:)`. */
  water: (() => number | null) | null;
  /** Whether it dances, asked every frame — `MiniBotCanvasView(isDancing:)`. */
  dancing: (() => boolean) | null;
}

const live = new Map<HTMLCanvasElement, MiniBot>();

/**
 * Creates a mini Mochi whose **body** is `bodySize` CSS pixels across.
 *
 * The engine draws the body at 60 % of its canvas, so the canvas is
 * `bodySize / 0.6` and is centred in a `bodySize` slot, overflowing it — the
 * same thing SwiftUI does with a `.frame(width: 22/0.6)` inside a
 * `.frame(width: 22)`. Sizing the canvas itself to `bodySize` would shrink the
 * whole drawing to 60 %, which is what used to happen.
 */
export function createMiniBot(
  task: AgentTask,
  bodySize: number,
  opts: { dancing?: () => boolean; water?: () => number | null; eyeTrim?: number } = {},
): HTMLElement {
  const slot = document.createElement("span");
  slot.className = "mini";
  slot.style.width = `${bodySize}px`;
  slot.style.height = `${bodySize}px`;

  const canvas = document.createElement("canvas");
  const engineSize = bodySize / 0.6;
  const dpr = Math.min(2, window.devicePixelRatio || 1);
  canvas.width = Math.round(engineSize * dpr);
  canvas.height = Math.round(engineSize * dpr);
  canvas.style.width = `${engineSize}px`;
  canvas.style.height = `${engineSize}px`;
  slot.append(canvas);

  const engine = new BotEngine();
  engine.isMini = true;
  engine.eyeTrim = opts.eyeTrim ?? 1;
  // Asleep when the pill is not in use and has nothing to say, faded when its
  // service cannot be reached (core/pillPresence.ts) — from the first frame,
  // and again every tick, so every place a mini mascot is drawn sleeps together.
  const presence = State.presenceOf(task.id);
  engine.bodyColor = hexToRGB(bodyHex(task.color, presence));
  engine.setState(shownState(task.state, presence), true);
  if (task.emote) engine.setPermanentEmote(task.emote);
  if (task.miniEye) {
    engine.permanentEye = task.miniEye;
    engine.eyeOverride = task.miniEye;
    engine.eyeOverrideUntil = Number.POSITIVE_INFINITY;
  }
  // Dressed from the start, not only once `syncMiniBotStates` finds the task:
  // the Now Playing card draws one with its pill switched off, which that
  // never finds, and he went out without the character chosen for him.
  engine.character = State.characterFor(task.id);

  live.set(canvas, {
    canvas, engine, cssSize: engineSize, taskId: task.id, state: task.state,
    color: task.color, presence,
    ato: task.id === ATO_PILL ? new AtoDriver(false) : null,
    dancing: opts.dancing ?? null,
    water: opts.water ?? null,
  });
  return slot;
}

export function releaseMiniBot(canvas: HTMLCanvasElement) {
  live.delete(canvas);
}

/** Drops every canvas no longer in the document (views are rebuilt wholesale). */
export function pruneMiniBots() {
  for (const [canvas] of live) {
    if (!canvas.isConnected) live.delete(canvas);
  }
}

export function syncMiniBotStates(tasks: AgentTask[]) {
  for (const mb of live.values()) {
    const task = tasks.find((t) => t.id === mb.taskId);
    if (!task) continue;
    mb.state = task.state;
    if (mb.color !== task.color) {
      mb.color = task.color;
      mb.presence = null;
    }
    // Here rather than in createMiniBot, where the colour is also set once: a
    // mini bot's canvas is only rebuilt when the pill list changes, so a
    // character chosen in Settings would otherwise not show up until something
    // else forced a rebuild.
    mb.engine.character = State.characterFor(task.id);
  }
}

export function tickMiniBots(dt: number) {
  const dpr = Math.min(2, window.devicePixelRatio || 1);
  for (const mb of live.values()) {
    const ctx = mb.canvas.getContext("2d");
    if (!ctx) continue;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, mb.cssSize, mb.cssSize);
    if (mb.dancing) mb.engine.setDancing(mb.dancing());
    if (mb.water) mb.engine.waterLevel = mb.water();
    // `MiniBotCanvasView`: who is asleep is asked every frame — a no-op until
    // it changes — rather than only when the pill list does.
    const presence = State.presenceOf(mb.taskId);
    mb.engine.setState(shownState(mb.state, presence));
    if (mb.presence !== presence) {
      mb.presence = presence;
      mb.engine.bodyColor = hexToRGB(bodyHex(mb.color, presence));
    }
    mb.engine.update(dt);
    if (mb.ato) {
      // Ato's orb, looking around, blinking and reacting as this engine does.
      const asked = atoStateFor(mb.state, State.messageStatus.ato?.state, presence);
      const nowS = performance.now() / 1000;
      drawAtoInBotFrame(ctx, mb.ato.frame(nowS, asked, reactionFrom(mb.engine)), mb.cssSize, mb.cssSize, 0,
        atoFestiveFrom(mb.engine, nowS));
      mb.engine.drawParticlesOnly(ctx, mb.cssSize, mb.cssSize);
      continue;
    }
    mb.engine.draw(ctx, mb.cssSize, mb.cssSize);
  }
}

export const miniBotCount = () => live.size;
