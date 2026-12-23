// The walkthrough on a PC: the same steps as the Mac's, beat for beat, and
// every place the pointer goes to teaches what the words beside it say, on
// whatever displays there are.

import { readFileSync } from "node:fs";
import { METRICS, RULES_PC, type Rect, restingRect, zoneAt, zones } from "../windows/src/core/anchor.ts";
import {
  CAPTION, PULSE, STEPS, type Beat, type DeskDisplay, type Spot, type Step, beatsOf, lengthOf, makeStage, paperAt,
  pathAt, pointOf, pulseFlood, pulseHalo, pulseLevel, pulseWave, startOf, staysOnDesk, stepsFor, wordsOf,
} from "../windows/src/core/dragTour.ts";
import { WAVE_S } from "../windows/src/core/sendGlow.ts";

let failures = 0;
function check(label: string, got: unknown, expected: unknown) {
  const g = JSON.stringify(got), e = JSON.stringify(expected);
  if (g === e) console.log(`  ✓ ${label}`);
  else {
    console.log(`  ✗ ${label}\n    got:      ${g}\n    expected: ${e}`);
    failures++;
  }
}

/** A display in physical pixels, with its taskbar, seen from the home display's scale. */
interface Screen { name: string; x: number; y: number; w: number; h: number; scale: number; work: Rect }
function screen(name: string, x: number, y: number, w: number, h: number, scale = 1,
                bar: Partial<Record<"top" | "bottom" | "left" | "right", number>> = { bottom: 48 }): Screen {
  const s = (v = 0) => v * scale;
  return { name, x, y, w, h, scale, work: {
    x: x + s(bar.left), y: y + s(bar.top), w: w - s(bar.left) - s(bar.right), h: h - s(bar.top) - s(bar.bottom),
  } };
}
const over = (r: Rect, k: number): Rect => ({ x: r.x / k, y: r.y / k, w: r.w / k, h: r.h / k });
const onDesk = (s: Screen, home: Screen): DeskDisplay =>
  ({ frame: over(s, home.scale), work: over(s.work, home.scale), unit: s.scale / home.scale });

const desks: [string, Screen[]][] = [
  ["1080p", [screen("a", 0, 0, 1920, 1080)]],
  ["a small laptop at 150%", [screen("a", 0, 0, 1920, 1080, 1.5)]],
  ["768 lines", [screen("a", 0, 0, 1366, 768)]],
  ["taskbar on the left", [screen("a", 0, 0, 1920, 1080, 1, { left: 62 })]],
  ["taskbar along the top", [screen("a", 0, 0, 1920, 1080, 1, { top: 48 })]],
  ["taskbar that hides", [screen("a", 0, 0, 1920, 1080, 1, {})]],
  ["two of a kind", [screen("a", 0, 0, 1920, 1080), screen("b", 1920, 0, 1920, 1080)]],
  ["the other on the left", [screen("a", 0, 0, 1920, 1080), screen("b", -2560, -200, 2560, 1440)]],
  ["a laptop at 150% beside a 4K at 200%",
   [screen("a", 0, 0, 1920, 1200, 1.5), screen("b", 1920, -400, 3840, 2160, 2)]],
  ["from the 4K back to the laptop",
   [screen("a", 1920, -400, 3840, 2160, 2), screen("b", 0, 0, 1920, 1200, 1.5)]],
  ["ultrawide", [screen("a", 0, 0, 3440, 1440), screen("b", 3440, 200, 1920, 1080)]],
  ["one above", [screen("a", 0, 0, 1920, 1080), screen("b", -300, -1440, 2560, 1440)]],
  ["upright on the right", [screen("a", 0, 0, 1920, 1080), screen("b", 1920, -500, 1080, 1920)]],
  ["three in a row", [screen("a", 0, 0, 1920, 1080), screen("b", -1920, 0, 1920, 1080), screen("c", 1920, 0, 1920, 1080)]],
];

for (const [name, desk] of desks) {
  console.log(name);
  const [home, ...rest] = desk;
  const stage = makeStage(onDesk(home, home), rest.map((s) => onDesk(s, home)));
  /** `p` in a display's own logical pixels, and the zone it is over there. */
  const zoneOn = (s: Screen, p: { x: number; y: number }): string => {
    const size = { w: s.w / s.scale, h: s.h / s.scale };
    const work: Rect = over({ x: s.work.x - s.x, y: s.work.y - s.y, w: s.work.w, h: s.work.h }, s.scale);
    const at = { x: (p.x * home.scale - s.x) / s.scale, y: (p.y * home.scale - s.y) / s.scale };
    const kind = zoneAt(at, zones(size, work, METRICS, RULES_PC))?.kind;
    return kind == null ? "none" : kind.type === "dock" ? kind.side : kind.name;
  };
  const f = stage.home.frame;
  const island = (position: string): Rect => {
    const w = stage.home.work;
    const r = restingRect(position, { w: f.w, h: f.h }, { ...w, x: w.x - f.x, y: w.y - f.y }, METRICS, RULES_PC);
    return { ...r, x: r.x + f.x, y: r.y + f.y };
  };
  const inside = (p: { x: number; y: number }, r: Rect, by = 0) =>
    p.x >= r.x - by && p.x <= r.x + r.w + by && p.y >= r.y - by && p.y <= r.y + r.h + by;
  const top = island("top-centre"), tab = island("right:0.4");
  const at = (spot: Spot, r = top, isTab = false) => pointOf(spot, r, isTab, stage);

  check("the grip is on the bar", inside(at("grip"), top), true);
  const handle = at("grip", tab, true);
  check("and on the handle under a tab", handle.y > tab.y + tab.h && handle.y < tab.y + tab.h + 24, true);
  check("the right side docks", zoneOn(home, at("right")), "right");
  check("and deeper in", zoneOn(home, at("rightEnd")), "right");
  check("the left side docks", zoneOn(home, at("left")), "left");
  check("the top takes it back", zoneOn(home, at("topIn")), "top-centre");
  check("the open is the open", (["open", "low", "change"] as Spot[]).map((s) => zoneOn(home, at(s))), ["none", "none", "none"]);
  const caption: Rect = { x: f.x + f.w / 2 - CAPTION.w / 2, y: stage.captionTop, w: CAPTION.w, h: CAPTION.h };
  const shown: Spot[] = ["open", "low", "change", "right", "rightEnd", "left", "topIn", "rest"];
  check("nothing goes behind the words", shown.filter((s) => inside(at(s), caption, 8)), []);
  check("nothing leaves the display", shown.filter((s) => !inside(at(s), f)), []);
  const steps = stepsFor(desk.length);
  check("two of the steps are for two displays or more", ["display", "twin"].map((s) => steps.includes(s as Step)),
        [desk.length > 1, desk.length > 1]);
  if (!stage.other) continue;
  const there = rest.find((s) => JSON.stringify(onDesk(s, home)) === JSON.stringify(stage.other))!;
  check("it docks on the other display", ["left", "right"].includes(zoneOn(there, at("far"))), true);
  check("it never leaves the desk on the way", staysOnDesk(at("low"), at("far"), 16, stage), true);
  check("and rests there", inside(at("farRest"), stage.other.frame), true);
}

console.log("the script");
// Read out of the Mac's own, so neither can change without the other.
const swift = readFileSync(new URL("../NotchBuddy/Sources/App/DragTourScript.swift", import.meta.url), "utf8");
const body = swift.slice(swift.indexOf("static func beats(of step"), swift.indexOf("static func length(of step"));
for (const step of STEPS) {
  const mac: Beat[] = [];
  const part = body.split(`case .${step}: [`)[1]?.split("]")[0] ?? "";
  for (const [, args] of part.matchAll(/Beat\(([^)]*)\)/g)) {
    const [seconds, ...more] = args.split(",").map((a) => a.trim());
    const beat: Beat = { arc: 0, press: false, says: false, key: null, cancels: false, option: false, seconds: Number(seconds), to: null };
    for (const m of more) {
      const [k, v] = m.includes(":") ? m.split(":").map((x) => x.trim()) : ["to", m];
      (beat as unknown as Record<string, unknown>)[k] = v.startsWith(".") ? v.slice(1) : v === "true" ? true : Number(v);
    }
    mac.push(beat);
  }
  const sorted = (x: Beat) => Object.fromEntries(Object.entries(x).sort(([a], [z]) => a.localeCompare(z)));
  check(`${step} is the Mac's, beat for beat`, beatsOf(step).map(sorted), mac.map(sorted));
  if (step === "yours") continue;
  const beats = beatsOf(step);
  check(`${step} ends with the hand open`, beats[beats.length - 1].press, false);
  check(`${step} says its second line if it has one`, beats.some((x) => x.says), wordsOf(step).later != null);
  check(`${step} is neither a blink nor a film`, lengthOf(step) > 5 && lengthOf(step) < 16, true);
}
check("one side to the other begins on a side", STEPS.map(startOf), ["top", "right", "top", "top", "top", "top"]);
check("the key is named as a PC names it", /\bAlt\b/.test(wordsOf("twin").text) && !/Option|⌥/.test(wordsOf("twin").text), true);
const a = { x: 100, y: 100 }, z = { x: 900, y: 500 };
check("the path begins and ends where it says", [pathAt(a, z, 20, 0), pathAt(a, z, 20, 1)].map((p) => [Math.round(p.x), Math.round(p.y)]),
      [[100, 100], [900, 500]]);
// On the Mac a positive bow goes to the right of the way there; so it does here.
const mid = pathAt({ x: 0, y: 0 }, { x: 100, y: 0 }, 10, 0.5);
check("and bows to the same side", [Math.round(mid.x), Math.round(mid.y)], [50, 10]);

console.log("your turn");
check("a wave is across, lit and out before the next", WAVE_S + PULSE.hold + PULSE.fade < PULSE.every, true);
check("they are numbered", [0, 0.99, 1.01, 5.5].map((k) => pulseWave(PULSE.every * k).number), [0, 0, 1, 5]);
check("the black is dark when a wave comes", pulseFlood(PULSE.every) < 0.001, true);
const halo = Array.from({ length: 145 }, (_, i) => pulseHalo(i / 60));
check("the light around it never goes out", halo.every((v) => v >= PULSE.low - 0.001 && v <= 1.001), true);
check("with no jump from one frame to the next", halo.slice(1).every((v, i) => Math.abs(v - halo[i]) < 0.12), true);
check("it comes on and goes", [pulseLevel(0, null), pulseLevel(1, null), pulseLevel(1, 1)], [0, 1, 0]);
check("the paper goes up, comes down and is gone",
      [paperAt(0, 0.3).y < 0, paperAt(0, 2.5).y > 0, paperAt(0, 2.6).alpha === 0], [true, true, true]);

console.log(failures ? `\n${failures} check(s) failed` : "\nall good");
process.exit(failures ? 1 : 0);
