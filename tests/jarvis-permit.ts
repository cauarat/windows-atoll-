// Jarvis is only on the computers that have his file (windows/src-tauri/src/
// jarvis.rs). What the page does with that answer: where he is not, not one
// question leaves, whatever was switched on before; where he is, he is on until
// somebody switches him off, and quiet while he does not answer.
//
// The store is the real one, with the app's bridge under it. Only the last step,
// Tauri's own `invoke`, is a stand-in here, and it writes down what was asked.
//
// Run by scripts/test-jarvis-rules.sh.

import { register } from "node:module";

let failures = 0;
function check(what: string, ok: boolean, more = "") {
  if (!ok) failures++;
  console.log(`  ${ok ? "✓" : "✗"} ${what}${ok || !more ? "" : ` (${more})`}`);
}

// ── A page of Notchy's, without the window ───────────────────────────────────

const tauri = `export const invoke = (cmd, args) => globalThis.asked(cmd, args);
export const listen = async () => () => {};
export const getCurrentWebview = () => ({});`;
register(`data:text/javascript,${encodeURIComponent(`
  const stand = ${JSON.stringify(`data:text/javascript,${encodeURIComponent(tauri)}`)};
  export const resolve = (name, context, next) =>
    name.startsWith("@tauri-apps/") ? { url: stand, shortCircuit: true } : next(name, context);
`)}`);

type Timer = { at: number; run: () => void };
let clock = 0, serial = 0;
let timers = new Map<number, Timer>();
let heard = new Map<string, ((e: unknown) => void)[]>();
let saved = new Map<string, string>();
let commands: string[] = [];
let questions: string[] = [];
let answers: (path: string) => unknown = () => { throw new Error("unreachable"); };

const listen = (type: string, fn: (e: unknown) => void) => void heard.set(type, [...(heard.get(type) ?? []), fn]);
Object.assign(globalThis, {
  window: {
    __TAURI_INTERNALS__: {},
    addEventListener: listen,
    setTimeout: (run: () => void, ms = 0) => (timers.set(++serial, { at: clock + ms, run }), serial),
    clearTimeout: (id: number) => void timers.delete(id),
  },
  document: { hidden: false, addEventListener: listen },
  localStorage: {
    getItem: (key: string) => saved.get(key) ?? null,
    setItem: (key: string, value: string) => void saved.set(key, value),
    removeItem: (key: string) => void saved.delete(key),
  },
  asked: async (cmd: string, args: { path?: string } = {}) => {
    commands.push(cmd);
    if (cmd !== "jarvis_get" && cmd !== "jarvis_post") return null;
    questions.push(args.path ?? "");
    return JSON.stringify(answers(args.path ?? ""));
  },
});
console.error = () => {};  // the bridge logs a question nobody answers

const breath = () => new Promise((done) => setImmediate(done));
/** So many of the page's own minutes, in no time. */
async function pass(minutes: number) {
  for (const end = clock + minutes * 60_000; ;) {
    for (let i = 0; i < 8; i++) await breath();
    const [next] = [...timers].filter(([, t]) => t.at <= end).sort((a, b) => a[1].at - b[1].at);
    if (!next) { clock = end; return; }
    timers.delete(next[0]);
    clock = Math.max(clock, next[1].at);
    next[1].run();
  }
}

/** The same page, opened again with what was saved. */
interface Inside {
  allowed: boolean; enabled: boolean; missing(action: string): boolean; link: string; current: unknown; day: unknown;
  onDue: (() => void) | null; onCollapse: (() => void) | null;
  load(role: "island" | "settings", allowed: boolean): void;
  setEnabled(on: boolean): void; askSettings(): Promise<void>; setSearchesAlone(on: boolean): Promise<void>;
  openByHand(): void; close(): void; stageFor(message: unknown): unknown;
  arm(seconds: number): void; ask(): Promise<void>; onStorage(key: string | null): void;
  get(path: string): Promise<unknown>; post(path: string, body: object): Promise<unknown>;
}
let opened = 0;
async function open(before: Record<string, unknown>): Promise<Inside> {
  timers = new Map(); heard = new Map(); commands = []; questions = [];
  saved = new Map(Object.entries(before).map(([key, value]) => [key, JSON.stringify(value)]));
  const store = await import(`../windows/src/core/jarvisStore.ts?${++opened}`) as { Jarvis: Inside };
  commands = []; timers = new Map();
  return store.Jarvis;
}
const { State } = await import("../windows/src/core/state.ts");

console.log("\nWithout the file");
{
  const before = { jarvisEnabled: true, jarvisInbox: [{ id: "n1", kind: "arrival" }], jarvisLink: "up", jarvisSearchesAlone: true };
  for (const role of ["island", "settings"] as const) {
    const him = await open(before);
    let cards = 0;
    him.onDue = () => { cards += 1; };
    him.load(role, false);
    check(`${role}: he is off, though he had been switched on`, !him.enabled && him.link === "off");
    check(`${role}: it waits for nothing and listens to nothing`, timers.size === 0 && heard.size === 0);
    // Every way there is of asking him, pushed by hand.
    him.setEnabled(true);
    him.onStorage(null);
    him.onStorage("jarvisEnabled");
    him.arm(0);
    await him.ask();
    await him.askSettings();
    await him.setSearchesAlone(true);
    him.openByHand();
    him.close();
    await him.get("/api/graph");
    await him.post("/api/tool", { name: "comentarios_pendentes", acao: "listar" });
    await pass(24 * 60);
    check(`${role}: a day goes by and not one question leaves`, questions.length === 0, questions.join());
    check(`${role}: no card, no stage beside a name`,
      !him.enabled && cards === 0 && him.day === null && him.current === null && him.stageFor({ source: "ato", id: "m1", sender: "Ana" }) === null);
    check(`${role}: no button of his is put on the island`, !State.edgeButtons.some((b: { action: string }) => b.action === "jarvis")
      && !commands.includes("save_settings"), commands.join());
    check(`${role}: a button of his saved before is not listed, and the others are`, him.missing("jarvis") && !him.missing("timer"));
    check(`${role}: what was saved is still there`, saved.get("jarvisEnabled") === "true" && saved.get("jarvisInbox") === JSON.stringify(before.jarvisInbox));
  }
}

console.log("\nWith the file");
{
  const him = await open({});
  let cards = 0;
  him.onDue = () => { cards += 1; };
  him.load("island", true);
  check("he is on before anybody touches the switch", him.enabled);
  check("and his button is on the island", State.edgeButtons.some((b: { action: string }) => b.action === "jarvis") && !him.missing("jarvis"));
  await pass(1);
  check("he is asked", questions.length > 0 && questions[0] === "/api/pulso", questions[0]);
  await pass(8 * 60);
  check("eight hours without an answer: he is away, and nothing was said of it", him.link === "down" && cards === 0 && him.current === null);
  him.setEnabled(false);
  await pass(1);
  questions = [];
  await pass(60);
  check("switched off, nothing is asked any more", !him.enabled && saved.get("jarvisEnabled") === "false" && questions.length === 0, questions.join());

  const again = await open({ jarvisEnabled: false });
  again.load("island", true);
  await pass(60);
  check("switched off before, he stays off", !again.enabled && questions.length === 0, questions.join());
  saved.set("jarvisEnabled", "true");
  for (const fn of heard.get("storage") ?? []) fn({ key: "jarvisEnabled" });
  await pass(1);
  check("until Settings switches him on", again.enabled && questions.length > 0);

  const settings = await open({});
  settings.load("settings", true);
  await pass(60);
  check("Settings shows him on, and asks nothing by itself", settings.enabled && questions.length === 0, questions.join());
}

console.log(failures ? `\n${failures} failed` : "\nJarvis, only where his file is: all good");
process.exit(failures ? 1 : 0);
