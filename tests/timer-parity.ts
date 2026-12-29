// The timer's TypeScript, checked against its Swift: how a time is written, how
// the wheels turn, the light around the island, the alarm as one recording, and
// the table of sounds. Run by scripts/test-timer.sh, which supplies the tables.

import { readFileSync } from "node:fs";
import * as mix from "../windows/src/core/alarmMix.ts";
import * as sound from "../windows/src/core/alarmSound.ts";
import * as face from "../windows/src/core/timerFace.ts";
import * as light from "../windows/src/core/timerLight.ts";

type Cells = (string | number)[];
/** What a row was given, and what this side makes of it. */
type Says = (v: string[]) => { given: number; got: Cells };

const n = Number;
const flat = (c: light.RGB) => [...c];

// ── The light ─────────────────────────────────────────────────────────────────

function state(story: string, now: number, given: light.Given): light.State {
  let s = light.OFF;
  for (const line of story.split(";")) {
    const [at, is, ...v] = line.split(" ");
    if (n(at) > now) continue;
    const christmas = v[0] === "1";
    const aim: light.Aim = is === "counting"
      ? { is, ends: n(v[0]), total: n(v[1]), tint: [n(v[2]), n(v[3]), n(v[4])] }
      : is === "paused" ? { is, left: n(v[0]), total: n(v[1]) }
      : is === "ringing" || is === "waiting" || is === "hearing" ? { is, christmas }
      : { is: is as "off" | "thanking" };
    s = light.turn(s, aim, n(at), given);
  }
  return s;
}
const given = (v: string[]): light.Given => ({ loud: n(v[2]) < 0 ? null : n(v[2]), still: v[3] === "1" });
const island = (v: string[]): light.Island => ({
  width: n(v[0]), height: n(v[1]), corner: n(v[2]), edge: v[3] as light.Island["edge"], shoulder: n(v[4]), lift: n(v[5]),
});

const CONSTANTS: Record<string, number> = {
  glide: light.GLIDE_S, tinting: light.TINTING_S, crossing: light.CROSSING_S, settling: light.SETTLING_S,
  last: light.LAST_S, thanks: light.THANKS_S, thanksFade: light.THANKS_FADE_S, breathing: light.BREATHING_S,
  reach: light.REACH, sideReach: light.SIDE_REACH, flare: light.FLARE, shoulderFlare: light.SHOULDER_FLARE,
  bleed: light.BLEED, partySpan: light.PARTY_SPAN, partyTurn: light.PARTY_TURN_S,
  firstSparks: light.FIRST_SPARKS, moreSparks: light.MORE_SPARKS, sparkEvery: light.SPARK_EVERY_S, sparkLife: light.SPARK_LIFE_S,
};
const COLOURS: Record<string, readonly light.RGB[]> = {
  gold: [light.GOLD, light.GOLD_CORE], grey: [light.GREY], amber: light.AMBER, green: light.GREEN, party: light.PARTY,
};
const STROKES: Record<string, readonly light.Stroke[]> = { solid: light.SOLID, track: [light.TRACK], gauge: light.GAUGE };

const LIGHT: Record<string, Says> = {
  const: (v) => ({ given: 1, got: [CONSTANTS[v[0]]] }),
  colour: (v) => ({ given: 1, got: COLOURS[v[0]].flatMap(flat) }),
  stroke: (v) => ({ given: 1, got: STROKES[v[0]].flatMap((s) => [s.width, s.blur, s.opacity]) }),
  white: (v) => ({ given: 1, got: [light.white(n(v[0]))] }),
  look: (v) => {
    const l = light.look(state(v[0], n(v[1]), given(v)), n(v[1]), given(v));
    return { given: 4, got: [l.share, l.speed, ...l.glow, ...l.core, l.gauge, l.amber, l.green, l.party] };
  },
  pace: (v) => {
    const p = light.pace(state(v[0], n(v[1]), given(v)), n(v[1]), v[3] === "1");
    return { given: 4, got: [p.pace === "live" ? 0 : p.pace === "still" ? -1 : p.pace, p.until ?? -1] };
  },
  line: (v) => {
    const line = light.outline(island(v));
    return { given: 6, got: [line.length, light.lengthOf(line), ...line.filter((_, i) => i % 3 === 0).flatMap((p) => [p.x, p.y])] };
  },
  seams: (v) => ({ given: 6, got: light.seams(island(v)).flatMap((s) => [s.x, s.y, s.width, s.height]) }),
  lit: (v) => {
    const lit = light.litPart(light.outline(island(v)), n(v[6]));
    const ends = [lit[0], lit[lit.length - 1]].flatMap((p) => [p?.x ?? 0, p?.y ?? 0]);
    return { given: 7, got: [lit.length, light.lengthOf(lit), ...ends] };
  },
  sparks: (v) => {
    const line = light.outline({ width: 640, height: 190, corner: 24, edge: "top" });
    const all = light.sparks(line, n(v[0]), n(v[1]) < 0 ? Infinity : n(v[1]));
    return {
      given: 2,
      got: [all.length, ...all.slice(0, 4).flatMap((s) => [s.x, s.y, s.tailX, s.tailY, s.size, s.colour, s.opacity])],
    };
  },
};

// ── The figures and the wheels ────────────────────────────────────────────────

const FACE: Record<string, Says> = {
  clock: (v) => ({ given: 1, got: [face.clock(n(v[0]))] }),
  tick: (v) => ({ given: 1, got: [face.nextTick(Math.max(0, n(v[0])))] }),
  length: (v) => ({ given: 1, got: [face.length(n(v[0]))] }),
  row: (v) => { const r = face.row(n(v[0])); return { given: 1, got: [r.angle, r.scale, r.opacity] }; },
  stop: (v) => ({ given: 3, got: [face.stop(n(v[0]), n(v[1]), n(v[2]))] }),
  typed: (v) => ({ given: 3, got: [face.typed(n(v[0]) < 0 ? null : n(v[0]), n(v[1]), n(v[2]))] }),
};

// ── The alarm ─────────────────────────────────────────────────────────────────

const noise: mix.Recording = {
  rate: 4000, samples: Int16Array.from({ length: 6000 }, (_, i) => (i * i * 7 + i * 31) % 24001 - 12000),
};
const MIX: Record<string, Says> = {
  mix: (v) => {
    const m = v[0] === "ring" ? mix.ringMix(noise, n(v[1]), v[2] === "1", n(v[3])) : mix.previewMix(noise, n(v[1]), n(v[2]));
    const count = m.samples.length, every = Math.max(1, Math.floor(count / 40)), end = mix.secondsOf(m);
    return {
      given: 4,
      got: [count, m.samples.reduce((sum, s) => sum + Math.abs(s), 0), m.levels.length,
        ...Array.from({ length: 40 }, (_, i) => m.samples[i * every]),
        ...[0, 0.013, 0.5, 1.234, end - 0.03, end + 1].map((t) => mix.levelAt(m, t))],
    };
  },
};

const SOUNDS: Record<string, Says> = {
  standard: () => ({ given: 0, got: [sound.STANDARD_ALARM] }),
  times: () => ({ given: 0, got: [mix.RINGING_S, mix.SOFT_FROM, mix.SOFT_OVER_S, mix.LAST_FADE_S, mix.LEVEL_RATE] }),
  sound: (v) => {
    const s = sound.ALARM_SOUNDS.find((one) => one.id === v[0]);
    return { given: 1, got: s ? [s.name, s.christmas ? 1 : 0, s.loop, s.turns, sound.alarmFile(s)] : [] };
  },
};

// ── The comparison ────────────────────────────────────────────────────────────

let failures = 0;
function compare(what: string, path: string, kinds: Record<string, Says>, atLeast: number) {
  const rows = readFileSync(path, "utf8").trim().split("\n");
  let wrong = 0;
  for (const row of rows) {
    const [kind, ...v] = row.split("\t");
    const { given: skip, got } = kinds[kind](v);
    const want = v.slice(skip);
    const same = got.length === want.length
      && got.every((g, i) => typeof g === "string" ? g === want[i] : Math.abs(g - n(want[i])) <= 0.001);
    if (same) continue;
    if ((wrong += 1) <= 5) console.log(`  ✗ ${kind} ${v.slice(0, skip).join(", ")}:\n      got ${got.join(", ")}\n    Swift ${want.join(", ")}`);
  }
  if (rows.length < atLeast) wrong += 1;
  console.log(`  ${wrong ? "✗" : "✓"} ${what}: ${rows.length - wrong} of ${rows.length} rows agree with Swift`);
  failures += wrong;
}

const { LIGHT_TABLE, FACE_TABLE, MIX_TABLE, SOUND_TABLE } = process.env;
compare("the light", LIGHT_TABLE!, LIGHT, 500);
compare("times and wheels", FACE_TABLE!, FACE, 80);
compare("the alarm", MIX_TABLE!, MIX, 5);
compare("the sounds", SOUND_TABLE!, SOUNDS, 2 + sound.ALARM_SOUNDS.length);

// ── The sheet ─────────────────────────────────────────────────────────────────

// A view that is off is only transparent, and it lies over the one that is on.
// The timer's face asks for the pointer itself, so off it must give it back, or
// it takes the clicks of every other card.
const sheet = readFileSync(new URL("../windows/src/style.css", import.meta.url), "utf8");
for (const holder of [".view", ".home-face"]) {
  const off = [...sheet.matchAll(/([^{}]+)\{([^{}]*)\}/g)].some(([, who, what]) =>
    who.includes(`${holder}:not(.on) .t-face`) && /pointer-events:\s*none/.test(what));
  console.log(`  ${off ? "✓" : "✗"} the timer lets the pointer through when its ${holder} is off`);
  if (!off) failures += 1;
}
process.exit(failures ? 1 : 0);
