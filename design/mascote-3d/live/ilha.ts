// The app's own island, in the MacBook's notch, wearing the chosen material.
import "../../../windows/site/preflag";
import "../../../windows/src/main";
import { emitLocal } from "../../../windows/site/shim/event";
import { ARRIVING, toEvent } from "../../../windows/site/data";
import { State } from "../../../windows/src/core/state";
import { look, type Material } from "./mochi3d";
const q = new URLSearchParams(location.search), m = q.get("m"); look.material = m === "2d" ? null : ((m as Material) ?? "fur");
const STAGE = 760; const fit = () => { if (innerWidth > 0) (document.documentElement.style as any).zoom = String(Math.min(1.6, innerWidth / STAGE)); }; fit(); addEventListener("resize", fit);
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

/** The visitor's hands on the island: each scene is what the app would really receive. */
const hook = (p: Record<string, unknown>) => emitLocal("hook", { session_id: "demo-session", cwd: "/Users/voce/notchy", ...p });
let it: any, permission = 0;
const calm = () => {
  State.stateOverride = null;
  // Moving on answers a request still waiting, as Allow does.
  if (State.pendingApproval) { State.pendingApproval = null; State.isPinned = false; State.updateTask("integration_claude", "working"); State.setPillBadge("integration_claude", null); }
  it.dropPin();
};
const home = () => { State.setFocus("integration_claude"); it.expand("overview"); };
const scenes: Record<string, () => void | Promise<void>> = {
  fechado: () => { calm(); it.collapse(); },
  trabalhando: () => { calm(); hook({ hook_event_name: "UserPromptSubmit", prompt: "Deixa o mascote com cara de live action" }); hook({ hook_event_name: "PreToolUse", tool_name: "Edit", tool_input: { file_path: "/Users/voce/notchy/Mochi.swift" } }); home(); },
  permissao: () => { calm(); State.setFocus("integration_claude"); hook({ hook_event_name: "PermissionRequest", tool_name: "Bash", tool_input: { command: "npm run build" }, request_id: `mascote-${++permission}` }); },
  pronto: () => { calm(); hook({ hook_event_name: "Stop", message: "Pronto: o mascote está em 3D." }); home(); },
  mensagem: () => { calm(); emitLocal("message", toEvent(ARRIVING.find((s) => s.source === "whatsapp" && s.text) ?? ARRIVING[0])); },
  dormindo: () => { calm(); home(); State.stateOverride = "sleeping"; State.notify(); },
  tonto: () => { calm(); home(); State.stateOverride = "dizzy"; State.notify(); it.engine.doRoll(1500, 2); },
  oi: () => { calm(); home(); it.engine.greet(); },
  amor: () => { calm(); home(); it.engine.triggerEmote("love", 2.6); },
};
const play = async (name: string) => { if (!it || !scenes[name]) return; await scenes[name](); State.notify(); };

(async () => {
  while (!(it = (window as any).__notchyIsland)) await sleep(5);
  // The app says hello at the end of its boot; the greeting is a flat drawing of its own, so start without it.
  const launched = new Promise<void>((ok) => { it.launch = () => { it.start(); it.fsm.launched = true; ok(); }; });
  while (!State.settings.language) await sleep(20);
  // Hats and other bodies are drawn flat today and would hide what is judged.
  // The app starts to listen for its settings at the very end of its boot, so ask until it has heard.
  const plain: Record<string, string> = {}; for (const k of Object.keys(State.settings.pillCharacters ?? {})) plain[k] = "-:-:-";
  const quiet = { pillCharacters: plain, defaultCharacter: "-:-:-", islandSnow: false, christmasMusic: false, soundEnabled: false, hideCharacters: false, autoCloseInterval: 120, islandEdgeButtons: [] };
  while (State.settings.islandSnow) { emitLocal("settings-changed", { ...State.settings, ...quiet }); await sleep(40); }
  await launched;
  for (const source of ["mattermost", "ato", "whatsapp"]) emitLocal("message-status", { source, state: "connected", detail: null });
  hook({ hook_event_name: "SessionStart" }); State.setFocus("integration_claude"); it.reveal({ silent: true });
  Object.assign(window, { look, State, it, emitLocal, play }); parent.postMessage({ type: "ilha-pronta" }, "*"); if (q.get("cena")) { await sleep(500); void play(q.get("cena")!); }
})();
addEventListener("message", (v) => { const d = v.data; if (d?.type !== "mascote") return; if (d.material !== undefined) look.material = d.material === "2d" ? null : d.material; if (d.cena) void play(d.cena); });
// On a display of another density the island keeps its mascot canvas at the old one and draws him twice: have it made again.
let born = devicePixelRatio;
let n = 0, t0 = performance.now(); /** The Mac redraws him on every refresh while the island shows (TimelineView); the web island rests. Follow the Mac. */
const beat = (t: number) => { n++; it?.ensureRunning(); if (it && born !== devicePixelRatio) { born = devicePixelRatio; it.canvasPx = 0; } if (t - t0 > 1000) { (window as any).fps = Math.round((n * 1000) / (t - t0)); parent.postMessage({ type: "ilha-fps", fps: (window as any).fps }, "*"); n = 0; t0 = t; } requestAnimationFrame(beat); }; requestAnimationFrame(beat);
