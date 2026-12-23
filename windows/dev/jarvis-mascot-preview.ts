// Dev harness: Jarvis on one still sheet, drawn by the real code (src/mochi/
// jarvisMascot.ts, jarvisMark.ts) — both looks at the sizes the island uses,
// every mood, every option of every part, and his mark. Not part of the app
// bundle.
//
// `?tile=120` draws the parts bigger, to look at one closely;
// `?only=eyes` (or sizes, moods, mark, or any part) keeps one row.

import type { BotStateName } from "../src/core/layout";
import {
  CHRISTMAS, EVERYDAY, PART_OPTIONS, PART_TITLE, everydayParts, festiveParts, isWearing, summary, wearing,
  type JarvisLook,
} from "../src/mochi/jarvisLook";
import { jarvisMark } from "../src/mochi/jarvisMark";
import { JarvisMascot, jarvisStill } from "../src/mochi/jarvisMascot";

const query = new URLSearchParams(location.search);
const TILE = Number(query.get("tile")) || 84;
const only = query.get("only");

const stages = document.getElementById("stages")!;
function row(name: string, title: string): HTMLElement | null {
  if (only && only !== name) return null;
  for (const [className, text] of [["label", title], ["row", ""]]) {
    stages.append(Object.assign(document.createElement("div"), { className, textContent: text }));
  }
  return stages.lastElementChild as HTMLElement;
}
function cell(parent: HTMLElement | null, picture: HTMLElement, caption: string, worn = false) {
  const box = document.createElement("div");
  box.className = worn ? "cell worn" : "cell";
  box.append(picture, Object.assign(document.createElement("span"), { textContent: caption }));
  parent?.append(box);
}

/** Alive for a moment, then left as he stands: a mood takes a while to show. */
function settled(look: JarvisLook, mood: BotStateName, size: number, options: { mini?: boolean; overhang?: number } = {}) {
  const jarvis = new JarvisMascot({ size, look: () => look, ...options });
  jarvis.setMood(mood);
  for (let i = 0; i < 70; i++) jarvis.draw(1 / 60);
  return jarvis.el;
}

const LOOKS: [string, JarvisLook][] = [["Everyday", EVERYDAY], ["Christmas", CHRISTMAS]];

const sizes = row("sizes", "Both looks: the open card, a list, the tab");
for (const [name, look] of LOOKS) {
  for (const size of [122, 74]) cell(sizes, settled(look, "idle", size), `${name}, ${size}`);
  cell(sizes, settled(look, "idle", 40, { mini: true }), `${name}, 40 mini`);
}

const MOODS: BotStateName[] = [
  "idle", "working", "thinking", "searching", "approval", "question", "error", "finished", "ratelimit", "sleeping", "dizzy",
];
for (const [name, look] of LOOKS) {
  const moods = row("moods", `Moods — ${name}: ${summary(look, (key) => key)}`);
  for (const mood of MOODS) cell(moods, settled(look, mood, 122, { overhang: 14 }), mood);
}

// Each on the look it belongs to, the way the tiles in Settings show it.
for (const [parts, base] of [[everydayParts, EVERYDAY], [festiveParts, CHRISTMAS]] as const) {
  for (const part of parts) {
    const options = row(part, PART_TITLE[part]);
    for (const { id, tile } of PART_OPTIONS[part]) {
      // The light needs something that shines.
      const on: JarvisLook = part === "light" ? { ...base, eyes: "screen", chest: "core" } : base;
      cell(options, jarvisStill(wearing(on, part, id), TILE), tile, isWearing(base, part, id));
    }
  }
}

const mark = row("mark", "His mark, still: the button and the row");
for (const side of [20, 14]) {
  cell(mark, jarvisMark(side), `${side}`);
  cell(mark, jarvisMark(side, false, () => "#F7B32B"), `${side}, amber`);
}
