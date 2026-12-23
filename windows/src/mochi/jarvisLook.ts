// What Jarvis looks like, and the rules between his parts — port of
// JarvisLook.swift. Data only: no DOM and no storage, so a test can load it
// under bare Node. Kept in step by scripts/test-jarvis-look-parity.sh.

import {
  ACCESSORIES, EYES, SHAPES, isFestiveSeason, type MochiCharacter, type MochiFestive,
} from "./character";

/** Ids, and `""` is nothing. The keys are the stored ones. */
export interface JarvisLook {
  body: string;
  tone: string;
  eyes: string;
  head: string;
  chest: string;
  light: string;
  festiveHead: string;
  festiveEyes: string;
  festiveTexture: string;
  festiveExtra: string;
}

export type JarvisPart = keyof JarvisLook;

export interface JarvisOption {
  id: string;
  /** A catalogue key, like every name here: translated where it is drawn. */
  name: string;
  /** What fits under a tile, where the whole name does not. */
  tile: string;
}

export const EVERYDAY: Readonly<JarvisLook> = {
  body: "", tone: "#6E747E", eyes: "glossy", head: "headset", chest: "", light: "#2fd8a5",
  festiveHead: "", festiveEyes: "", festiveTexture: "", festiveExtra: "",
};

/** Sleepy behind the tree glasses. */
export const CHRISTMAS: Readonly<JarvisLook> = { ...EVERYDAY, eyes: "sleepy", festiveEyes: "treeGlasses" };

// ── Parts ─────────────────────────────────────────────────────────────────────

export const everydayParts: readonly JarvisPart[] = ["eyes", "head", "chest", "body", "tone", "light"];
export const festiveParts: readonly JarvisPart[] = ["festiveEyes", "festiveHead", "festiveTexture", "festiveExtra"];

export const PART_TITLE: Record<JarvisPart, string> = {
  eyes: "Eyes",
  head: "On the head",
  chest: "On the chest",
  body: "Body",
  tone: "Shade of gray",
  light: "Light color",
  festiveEyes: "Christmas glasses and eyes",
  festiveHead: "Hats and ornaments",
  festiveTexture: "Christmas pattern",
  festiveExtra: "Christmas extras",
};

const list = (...rows: [id: string, name: string, tile?: string][]): readonly JarvisOption[] =>
  rows.map(([id, name, tile]) => ({ id, name, tile: tile ?? name }));

/** In picker order. */
export const PART_OPTIONS: Record<JarvisPart, readonly JarvisOption[]> = {
  eyes: list(["", "Standard"], ["dot", "Dotted"], ["glossy", "Big"], ["pixel", "Pixels"], ["sleepy", "Sleepy"],
    ["visor", "Visor band"], ["shades", "Sunglasses"], ["screen", "Face screen"], ["monocle", "Monocle"]),
  head: list(["", "Nothing"], ["antenna", "Antenna"], ["headset", "Operator headset"],
    ["headsetXmas", "Christmas headset"], ["catEars", "Ears"], ["horns", "Horns"], ["sprout", "Sprout"],
    ["sparkles", "Sparkles"], ["bow", "Bow"], ["crown", "Crown"], ["beret", "Beret"]),
  chest: list(["", "Nothing"], ["tie", "Bow tie"], ["core", "Chest light"], ["badge", "J badge"]),
  body: list(["", "Classic"], ["round", "Round"], ["boxy", "Square"], ["fluffy", "Fuzzy"], ["pointy", "Pointy"],
    ["heart", "Heart"], ["frog", "Frog"]),
  tone: list(["#6E747E", "Dark gray"], ["#5C626C", "Darker"], ["#4C525C", "Graphite"], ["#5F6B7D", "Bluish dark"],
    ["#77716B", "Warm dark"]),
  light: list(["#2fd8a5", "Green"], ["#5ACBE2", "Cyan"], ["#7CC7FF", "Blue"], ["#F7B32B", "Amber"],
    ["#EAF2FF", "White"], ["#9D8CFF", "Violet"], ["#FF4D6D", "Coral"]),
  festiveEyes: list(["", "Nothing"], ["starEye", "Stars"], ["snowflake", "Flakes"], ["coal", "Coal"],
    ["bauble", "Baubles"], ["peppermint", "Mint"], ["bulb", "Bulbs"], ["jolly", "Jolly"],
    ["treeGlasses", "Little tree glasses", "Tree specs"], ["wreathGlasses", "Wreath glasses", "Wreath specs"]),
  festiveHead: list(["", "Nothing"], ["topHat", "Top hat"], ["santaHat", "Christmas hat"], ["elfHat", "Elf hat"],
    ["elfEars", "Elf ears"], ["antlers", "Antlers"], ["beanie", "Beanie"], ["treeStar", "Star"],
    ["holly", "Holly"], ["halo", "Halo"], ["earmuffs", "Earmuffs (no headset)"], ["giftBow", "Gift bow"]),
  festiveTexture: list(["", "Nothing"], ["sweater", "Sweater"], ["candyCane", "Candy cane"], ["snowCap", "Snow"],
    ["gingerbread", "Cookie"], ["giftWrap", "Gift"], ["frost", "Ice"], ["snowyPines", "Pines"]),
  festiveExtra: list(["", "Nothing"], ["scarf", "Scarf"], ["beard", "Beard"], ["lights", "String lights"],
    ["snowfall", "Falling snow"], ["redNose", "Red nose"], ["wreath", "Wreath"], ["bell", "Jingle bell"],
    ["carrot", "Carrot nose"]),
};

export const sameLook = (a: JarvisLook, b: JarvisLook): boolean =>
  (Object.keys(EVERYDAY) as JarvisPart[]).every((part) => a[part] === b[part]);

/**
 * A stored look, part by part: a missing or unknown part never costs the
 * others. What is not a look at all is `fallback`.
 */
export function parseLook(raw: unknown, fallback: JarvisLook = EVERYDAY): JarvisLook {
  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) return { ...fallback };
  const look: JarvisLook = { ...EVERYDAY };
  for (const part of [...everydayParts, ...festiveParts]) {
    const id = (raw as Record<string, unknown>)[part];
    if (typeof id === "string" && PART_OPTIONS[part].some((option) => option.id === id)) look[part] = id;
  }
  return look;
}

// ── The rules ─────────────────────────────────────────────────────────────────

const isHeadset = (id: string) => id.startsWith("headset");
/** Glasses go over the eyes; the other Christmas eyes take their place. */
const goesOverEyes = (id: string) => id === "" || id === "treeGlasses" || id === "wreathGlasses";

/** A hat goes over the headset; only the earmuffs take its place. */
export const wearsHeadset = (look: JarvisLook): boolean =>
  isHeadset(look.head) && look.festiveHead !== "earmuffs";

/** The light only shows on parts that shine. */
export const usesLight = (look: JarvisLook): boolean =>
  (["visor", "shades", "screen"].includes(look.eyes) && look.festiveEyes === "")
  || (look.head === "antenna" && look.festiveHead === "")
  || wearsHeadset(look)
  || (look.chest !== "" && look.chest !== "tie");

/** One part changed, and off comes whatever it cannot be worn with. */
export function wearing(look: JarvisLook, part: JarvisPart, id: string): JarvisLook {
  const next = { ...look, [part]: id };
  const alone = (head: string) => head !== "" && !isHeadset(head);
  if (part === "head" && alone(id)) next.festiveHead = "";
  if (part === "festiveHead" && id !== "" && alone(next.head)) next.head = "";
  if (part === "eyes" && !goesOverEyes(next.festiveEyes)) next.festiveEyes = "";
  return next;
}

export const isWearing = (look: JarvisLook, part: JarvisPart, id: string): boolean =>
  look[part] === id && !(part === "eyes" && !goesOverEyes(look.festiveEyes));

/** The Mochi underneath: his own parts are drawn over this one. */
export function lookCharacter(look: JarvisLook): MochiCharacter {
  const eye = look.eyes === "screen" ? "visor" : look.eyes === "monocle" ? "dot" : look.eyes;
  const character: MochiCharacter = {
    accessory: ACCESSORIES.find((a) => a === look.head) ?? null,
    eye: EYES.find((e) => e === eye) ?? null,
    shape: SHAPES.find((s) => s === look.body) ?? null,
  };
  const festive: MochiFestive = {};
  if (look.festiveHead) festive.head = look.festiveHead;
  if (look.festiveEyes) festive.eyes = look.festiveEyes;
  if (look.festiveTexture) festive.texture = look.festiveTexture;
  if (look.festiveExtra) festive.extra = look.festiveExtra;
  return Object.keys(festive).length ? { ...character, festive } : character;
}

/** "Classic body, dark gray, eyes: big, operator headset, green light." */
export function summary(look: JarvisLook, translate: (key: string) => string): string {
  const christmas = translate("Christmas");
  const name = (part: JarvisPart) => {
    const text = translate(PART_OPTIONS[part].find((option) => option.id === look[part])?.name ?? "");
    const [first = "", second = ""] = text;
    // "J badge" keeps its J, and Christmas its C.
    if (!/\p{Lowercase}/u.test(second) || text.startsWith(christmas)) return text;
    return first.toLowerCase() + text.slice(first.length);
  };
  const put = (key: string, value: string) => translate(key).split("%@").join(value);

  const parts = [put("%@ body", name("body")), name("tone")];
  parts.push(["visor", "shades", "screen", "monocle"].includes(look.eyes)
    ? name("eyes") : put("eyes: %@", name("eyes")));
  if (look.head !== "" && (!isHeadset(look.head) || wearsHeadset(look))) parts.push(name("head"));
  if (look.chest !== "") parts.push(name("chest"));
  for (const part of ["festiveHead", "festiveEyes", "festiveTexture", "festiveExtra"] as const) {
    if (look[part] === "") continue;
    const text = name(part);
    parts.push(text.toLowerCase().includes(christmas.toLowerCase()) ? text : put("%@ (Christmas)", text));
  }
  if (usesLight(look)) parts.push(put("%@ light", name("light")));
  const line = `${parts.join(", ")}.`;
  const [first = ""] = line;
  return first.toUpperCase() + line.slice(first.length);
}

// ── The season ────────────────────────────────────────────────────────────────

/** 15 November to 6 January, both included. */
export const isChristmas = (date: Date = new Date()): boolean => isFestiveSeason(date);

/** Whether the Christmas look is the one he has on. */
export const wearsChristmas = (usesChristmas: boolean, date: Date = new Date()): boolean =>
  usesChristmas && isChristmas(date);

// ── The radar ─────────────────────────────────────────────────────────────────

export type JarvisPace = "resting" | "working" | "sleeping";

/**
 * How far the radar on his headset has swept, and its breath.
 *
 * No clock of its own: whoever draws the frame moves it by that frame's time,
 * so a mascot that is not being drawn has a radar that is not turning.
 */
export class JarvisRadar {
  spin = Math.PI;
  beat = 0.99;
  private clock = 0;

  /** Calm at rest, quicker at work. */
  advance(dt: number, pace: JarvisPace) {
    this.clock += dt;
    const speed = pace === "working" ? 3.5 : pace === "sleeping" ? 0.5 : 1.6;
    this.spin = (this.spin + dt * speed) % (Math.PI * 2);
    this.beat = pace === "working"
      ? 0.88 + Math.sin(this.clock * 6) * 0.12
      : 0.94 + Math.sin(this.clock * 1.4) * 0.05;
  }
}
