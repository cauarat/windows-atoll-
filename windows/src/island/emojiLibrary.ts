// The catalogue the emoji tray shows, in the language the island is in — the
// twin of EmojiLibrary.swift.
//
// Each language is a chunk of its own, read the first time a message is on
// screen and kept from then on: a hundred-odd kilobytes nobody pays for before
// there is something to answer, and only one language of it ever in memory.

import { EmojiCatalog, type EmojiFile, type EmojiRow } from "../core/emoji";
import { Bridge } from "../core/bridge";
import { language } from "../core/i18n";
import { State } from "../core/state";

const FILES = {
  en: () => import("../../../shared/emojis/en.json"),
  es: () => import("../../../shared/emojis/es.json"),
  "pt-BR": () => import("../../../shared/emojis/pt-BR.json"),
};

let wanted: keyof typeof FILES | null = null;
let read: EmojiCatalog | null = null;
let lines: EmojiRow[] = [];

/** Null until it has been read. */
export const catalog = (): EmojiCatalog | null => read;
/** The whole catalogue laid out in lines, once, for the open tray. */
export const rows = (): EmojiRow[] => lines;

export function load() {
  const asked = language();
  if (wanted === asked) return;
  wanted = asked;
  void FILES[asked]().then((file) => {
    // The language was changed again while this one was being read.
    if (wanted !== asked) return;
    const draws = painter();
    read = new EmojiCatalog(file.default as unknown as EmojiFile, draws, draws("🇧🇷"));
    lines = read.rows;
    State.notify();
  }).catch((err) => {
    if (wanted !== asked) return;
    wanted = null;
    void Bridge.log(`emoji: no catalogue for ${asked}: ${String(err)}`);
  });
}

/**
 * Whether this system has a picture for an emoji.
 *
 * Drawn in magenta and looked at: a picture brings its own colours, where a
 * letter, an empty box or the two letters Windows writes for a flag come out in
 * the ink they were given. One it only knows the parts of is drawn as those
 * parts side by side, and so is wider than one emoji is.
 */
function painter(): (character: string) => boolean {
  const side = 24;
  const canvas = document.createElement("canvas");
  canvas.width = side;
  canvas.height = side;
  const ctx = canvas.getContext("2d", { willReadFrequently: true });
  // Nothing to look with: offering one too many beats offering none.
  if (!ctx) return () => true;
  ctx.font = '16px "Segoe UI Emoji","Noto Color Emoji","Apple Color Emoji",sans-serif';
  ctx.textBaseline = "middle";
  ctx.fillStyle = "#f0f";
  const one = ctx.measureText("😀").width;
  return (character) => {
    if (ctx.measureText(character).width > one * 1.3) return false;
    ctx.clearRect(0, 0, side, side);
    ctx.fillText(character, 1, side / 2);
    const { data } = ctx.getImageData(0, 0, side, side);
    for (let i = 0; i < data.length; i += 4) {
      if (data[i + 3] > 100 && !(data[i] > 200 && data[i + 1] < 60 && data[i + 2] > 200)) return true;
    }
    return false;
  };
}
