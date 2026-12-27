// A proof sheet: every material against a list of states, frozen a moment in.
import { BotEngine } from "../../../windows/src/mochi/engine";
import { look, MATERIALS, type Material } from "./mochi3d";
const q = new URLSearchParams(location.search), mats = (q.get("m")?.split(",") ?? MATERIALS) as Material[], states = (q.get("s") ?? "idle").split(","), size = Number(q.get("px") ?? 340), g = document.getElementById("g")!, mini = q.has("mini"), color = q.get("c");
g.style.setProperty("--n", q.get("n") ?? String(states.length > 1 ? states.length : 3));
for (const m of mats) for (const s of states) {
  const e = new BotEngine(), c = document.createElement("canvas"); c.width = size; c.height = Math.round(size * 0.78); g.append(c); const x = c.getContext("2d")!;
  e.isMini = mini; e.hands = 1; if (["love", "proud", "wink", "surprised", "star"].includes(s)) { e.setState("idle", true); e.triggerEmote(s as any, 9); } else e.setState(s as any, true);
  if (color) e.bodyColor = [1, 3, 5].map((i) => parseInt(("#" + color).slice(i, i + 2), 16) / 255) as any; e.lookX = Number(q.get("lx") ?? 0.25); e.lookY = Number(q.get("ly") ?? 0);
  const t0 = performance.now(); const tick = () => { look.material = m; x.clearRect(0, 0, size, size); e.hands = 1; e.update(1 / 60); if (performance.now() - t0 > 700) { e.open = 1; } e.draw(x, size, size * 0.78); if (performance.now() - t0 < 1400) requestAnimationFrame(tick); }; tick();
}
