// One mascot, large, on the app's engine: for looking at the material up close.
import { BotEngine } from "../../../windows/src/mochi/engine";
import { look, type Material } from "./mochi3d";
const q = new URLSearchParams(location.search), canvas = document.getElementById("c") as HTMLCanvasElement, ctx = canvas.getContext("2d")!, e = new BotEngine();
const m = q.get("m"); look.material = m === "2d" ? null : ((m as Material) ?? "fur"); e.bodyColor = [0.961, 0.965, 0.973]; e.hands = 1; e.setState((q.get("s") as any) ?? "idle", true);
let last = performance.now(), frames = 0, since = last;
const point = (x: number, y: number) => { e.lookX = Math.max(-1, Math.min(1, (x / innerWidth) * 2 - 1)); e.lookY = Math.max(-1, Math.min(1, 1 - (y / innerHeight) * 2)); };
addEventListener("pointermove", (v) => point(v.clientX, v.clientY)); addEventListener("pointerdown", () => e.slap());
export function act(d: any) {
  if (d.material !== undefined) look.material = d.material === "2d" ? null : d.material;
  if (d.state) e.setState(d.state, true); if (d.emote) e.triggerEmote(d.emote, 2.4); if (d.greet) { e.greet(); } if (d.dance !== undefined) e.setDancing(!!d.dance); if (d.look) point(d.look[0] * innerWidth, d.look[1] * innerHeight);
}
addEventListener("message", (v) => v.data?.type === "mascote" && act(v.data)); Object.assign(window, { act, engine: e });
export function frame(t: number, dt = Math.min(0.05, (t - last) / 1000)) {
  last = t; const s = Math.min(innerWidth, innerHeight / 0.78), d = Math.min(2, devicePixelRatio || 1), w = Math.round(s * d), h = Math.round(s * 0.78 * d); if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; canvas.style.width = `${s}px`; canvas.style.height = `${s * 0.78}px`; }
  ctx.setTransform(d, 0, 0, d, 0, 0); ctx.clearRect(0, 0, s, s); e.hands = 1; e.update(dt); e.applyDance(ctx, s, s * 0.78); e.draw(ctx, s, s * 0.78); frames++;
  if (t - since > 1000) { (window as any).fps = (frames * 1000) / (t - since); frames = 0; since = t; }
}
const loop = (t: number) => { frame(t); requestAnimationFrame(loop); }; requestAnimationFrame(loop); Object.assign(window, { frame });
