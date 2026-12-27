// The whole of the walkthrough, without the island: its steps and what they
// say (windows/src/core/fullTour.ts), and the guard that keeps the made-up day
// apart from the real one (windows/src/core/tourGuard.ts).

import { readFileSync } from "node:fs";
import { ALL_STEPS, linesOf, opensRing, readingTime, SCENES, tourSteps, type Opens, type SceneId } from "../windows/src/core/fullTour.ts";
import { STEPS, stepsFor } from "../windows/src/core/dragTour.ts";
import { STORIES } from "../windows/src/core/whatsNewRules.ts";
import { TourGuard } from "../windows/src/core/tourGuard.ts";
import { setLanguage } from "../windows/src/core/i18n.ts";

let failed = 0;
function check(what: string, ok: boolean, more = "") {
  if (!ok) failed++;
  console.log(`  ${ok ? "✓" : "✗"} ${what}${ok || !more ? "" : ` (${more})`}`);
}
const same = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b);
const root = new URL("..", import.meta.url).pathname;

console.log("\nThe steps");
const desk = { displays: 2, hasJarvis: true };
const scenes = Object.keys(SCENES) as SceneId[];
check("every story but the last is a scene, in one order", same(scenes, STORIES.filter((s) => s !== "drag")));
check("everything is told, and it ends with taking him anywhere",
  same(tourSteps(STORIES, desk), [...scenes, ...STEPS]));
check("a version tells only what it brought", same(tourSteps(["emoji", "drag"], desk), ["emoji", ...STEPS]));
check("a version with nothing about dragging doesn't tell it", same(tourSteps(["emoji"], desk), ["emoji"]));
check("the table's order is the walkthrough's", same(tourSteps(["files", "emoji"], desk), ["files", "emoji"]));
check("one display: no other display, no twin",
  same(tourSteps(STORIES, { ...desk, displays: 1 }), [...scenes, ...stepsFor(1)]) && !stepsFor(1).includes("twin"));
const about = scenes.filter((s) => SCENES[s].jarvis);
check("four of them are about Jarvis", about.length === 4, about.join());
const noJarvis = scenes.filter((s) => !SCENES[s].jarvis);
check("where he is not, nobody sees a thing of his",
  same(tourSteps(STORIES, { ...desk, hasJarvis: false }), [...noJarvis, ...STEPS]));
check("on one display: fifteen steps with him, eleven without",
  tourSteps(STORIES, { displays: 1, hasJarvis: true }).length === 15 && tourSteps(STORIES, { displays: 1, hasJarvis: false }).length === 11);
const rust = readFileSync(`${root}windows/src-tauri/src/whats_new.rs`, "utf8").match(/ABOUT_JARVIS: \[&str; \d+\] = \[([^\]]*)\]/)?.[1] ?? "";
check("and whats_new.rs leaves the same ones out", same([...rust.matchAll(/"([^"]+)"/g)].map((m) => m[1]), about), rust);
check("every step has parts to show and a length", scenes.every((s) => SCENES[s].parts.length > 0 && SCENES[s].seconds > 3));
check("no part is named twice", scenes.every((s) => new Set(SCENES[s].parts).size === SCENES[s].parts.length));

console.log("\nThe words");
const catalog = JSON.parse(readFileSync(`${root}i18n/catalog.json`, "utf8")) as Record<string, unknown>;
setLanguage("en");
const ways: Opens[] = ["middle", "other", "off"];
const english = new Map(ALL_STEPS.flatMap((s) => ways.map((m) => [`${s} ${m}`, linesOf(s, m)] as const)));
check("every step says something", [...english.values()].every((w) => w.title && w.lines.length && w.lines.every(Boolean)));
for (const lang of ["pt-BR", "es"] as const) {
  setLanguage(lang);
  const untold = ALL_STEPS.flatMap((s) => ways.flatMap((m) => {
    const before = english.get(`${s} ${m}`)!, now = linesOf(s, m);
    return [now.title, ...now.lines].filter((line, i) => line === [before.title, ...before.lines][i]);
  }));
  check(`all of it in ${lang}`, untold.length === 0, untold.join(" | "));
  const odd = ALL_STEPS.flatMap((s) => linesOf(s).lines).filter((line) => /%@|[—–]/.test(line));
  check(`no hole left in it, ${lang}`, odd.length === 0, odd.join(" | "));
  // Two lines at 13 px across 512 px: what the caption has room for.
  const long = ALL_STEPS.flatMap((s) => ways.flatMap((m) => linesOf(s, m).lines)).filter((line) => line.length > 130);
  check(`every line fits the caption, ${lang}`, long.length === 0, long.join(" | "));
}
setLanguage("pt-BR");
check("without the middle button nobody is told to press it",
  ALL_STEPS.every((s) => (["other", "off"] as const).every((o) => !/bot[ãa]o do meio/.test(linesOf(s, o).lines.join()))));
check("where the menu is off, they say where to turn it on, and nowhere else",
  (["ring-phrases", "write"] as const).every((s) => /Ligue em Configurações/.test(linesOf(s, "off").lines[0]!))
  && ALL_STEPS.every((s) => (["middle", "other"] as const).every((o) => !/Ligue em/.test(linesOf(s, o).lines.join()))));
check("what opens it is read from the settings", same(
  [{ enabled: false, middleButton: true }, { enabled: true, middleButton: true }, { enabled: true, middleButton: false }].map(opensRing),
  ["off", "middle", "other"]));
check("this is the menu's own name, not a drawing's", ALL_STEPS.every((s) => !/anel|roda/.test(linesOf(s).lines.join())));
check("the walkthrough's words are in the catalog", "I'll show you all of them, one by one. Want to see?" in catalog);
check("a longer line stays longer", readingTime("a".repeat(80)) > readingTime("a".repeat(20)) && readingTime("") === 800);
setLanguage("en");

console.log("\nNothing leaves, nothing real comes in");
const tick = () => new Promise((r) => setTimeout(r, 0));
{
  const g = new TourGuard();
  check("down: every command goes out as it is", g.answer("ato_send_reply") === null && !g.up);
  const asked: string[] = [];
  g.raise((cmd) => { asked.push(cmd); return cmd === "clipboard_copy" ? true : undefined; });
  const out = ["mattermost_send_reply", "ato_send_reply", "whatsapp_send_reply", "compose_send", "jarvis_post", "open_url",
    "save_settings", "clipboard_copy", "media_command", "anything_new"];
  const answers = await Promise.all(out.map((cmd) => g.answer(cmd)));
  check("up: a reply, a send, Jarvis, a site, the settings: all answered here", same(asked, out));
  check("with what was made up, or nothing", same(answers, out.map((cmd) => (cmd === "clipboard_copy" ? true : null))));
  const window = ["move_island_to", "stage_island", "set_island_rect", "aside_show", "log_line", "displays"];
  check("up: the island's own window still moves", window.every((cmd) => g.answer(cmd) === null));

  // Every command the bridge knows either is the window's own, or stops here.
  const bridge = readFileSync(`${root}windows/src/core/bridge.ts`, "utf8");
  const all = [...new Set([...bridge.matchAll(/(?:call|callOrThrow)(?:<[^()]*?>)?\(\s*"([a-z_]+)"/g)].map((m) => m[1]))];
  const passing = all.filter((cmd) => g.answer(cmd) === null).sort();
  check("the bridge was read", all.length > 60, String(all.length));
  check("nothing that reads or sends is let past",
    passing.every((cmd) => !/send|reply|open|jarvis|ato|mattermost|whatsapp|compose|clip|media|save|secret|agenda|volume|update/.test(cmd)), passing.join());
  g.lower();
}
{
  const g = new TourGuard();
  const told: string[] = [];
  const tell = (what: unknown) => void told.push(String(what));
  g.hears("ato-message", "before", tell);
  g.raise(() => null);
  g.hears("ato-message", "one", tell);
  g.hears("media", "song 1", tell);
  g.hears("ato-message", "two", tell);
  g.hears("media", "song 2", tell);
  g.hears("cursor", "cursor", tell);
  g.hears("page-escape", "never", tell);
  g.later(() => told.push("clock"));
  check("a real message waits, the window is still heard", same(told, ["before", "cursor"]));
  const sentBack: string[] = [];
  g.hears("hook", { request_id: "q1" }, tell, (id) => sentBack.push(id));
  check("a question somebody waits on is handed back at once", same(sentBack, ["q1"]) && told.length === 2);
  g.hears("hook", { event: "stop" }, () => told.push("hook"), (id) => sentBack.push(id));
  g.lower();
  check("then it all comes, in order, once, and only the last song",
    same(told, ["before", "cursor", "one", "two", "song 2", "clock", "hook"]), told.join());
  g.lower();
  g.hears("ato-message", "after", tell);
  check("and from then on at once", told.at(-1) === "after" && told.length === 8);
}
{
  const g = new TourGuard();
  g.raise(() => new Promise((r) => setTimeout(() => r("late"), 5)));
  let landed = "";
  void g.answer<string>("ato_send_reply")!.then((v) => { landed = v; });
  g.lower();
  await new Promise((r) => setTimeout(r, 15));
  check("a made-up answer never lands on the real day", landed === "");
  let real = "";
  let arrive = (_: string) => {};
  void g.kept("ato_messages", new Promise<string>((r) => { arrive = r; })).then((v) => { real = v; });
  g.raise(() => null);
  arrive("real");
  await tick();
  check("a real answer never lands on the made-up one", real === "");
  g.lower();
  await tick();
  check("it lands when that is over", real === "real");
  g.raise(() => { throw new Error("no"); });
  let refused = false;
  await g.answer("anything")!.catch(() => { refused = true; });
  check("a made-up answer that fails, fails like a real one", refused);
  let broke = true;
  g.later(() => { throw new Error("on purpose"); });
  g.later(() => { broke = false; });
  const { error } = console;
  console.error = () => {};
  g.lower();
  console.error = error;
  check("one that fails doesn't take the rest with it", !broke);
}

console.log(failed ? `\n${failed} failed` : "\nThe whole of the walkthrough: all good");
process.exit(failed ? 1 : 0);
