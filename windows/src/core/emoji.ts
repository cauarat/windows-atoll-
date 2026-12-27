// Every emoji the reply tray offers, and how typing a word finds one — the twin
// of EmojiCatalog.swift, checked against it by scripts/test-emoji.sh.
//
// The names and keywords come from shared/emojis, one file per language, which
// scripts/generate-emojis.mjs writes and both apps read. No imports, so the
// parity test can run it under Node alone.

export interface Emoji {
  /** Its place in the catalogue, which is what ties are broken by. */
  id: number;
  character: string;
  name: string;
  /** The name with a space before it, folded, so "starts a word" is one search. */
  named: string;
  /** The keywords, folded, each between line breaks: `\nparty\nhappy hour\n`. */
  keyed: string;
}

export interface EmojiGroup {
  /** The file's name for it: `smileys`, `food`. */
  id: string;
  emojis: Emoji[];
}

/** A line of the open tray: a heading, or eleven emoji. */
export type EmojiRow = { title: string } | { emojis: Emoji[] };

/** What shared/emojis/<language>.json holds. The fourth field marks the new ones. */
export type EmojiFile = [group: string, emojis: [character: string, name: string, keywords: string, version?: number][]][];

/**
 * The row that is always there: what a quick answer is most often made of. Ten,
 * so each is an easy target, and the chevron takes the eleventh place.
 */
export const QUICK_EMOJIS = ["👍", "❤️", "😂", "🙏", "😊", "🎉", "👏", "🔥", "👀", "✅"] as const;

/** The quick row's ten columns and the chevron's, which is what lines the open
 *  tray up with it. */
export const EMOJI_COLUMNS = 11;

/** What the tray calls each group, before it is translated. */
export const EMOJI_GROUP_TITLES: Record<string, string> = {
  smileys: "Smileys and emotion",
  people: "People and gestures",
  nature: "Animals and nature",
  food: "Food and drink",
  travel: "Travel and places",
  activities: "Activities",
  objects: "Objects",
  symbols: "Symbols",
  flags: "Flags",
};

/** Without accents or capitals. */
export function foldEmojiWords(text: string): string {
  return text.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
}

/** A country's flag, or a region's: two letters, or a black flag spelled out. */
export function isPlaceFlag(character: string): boolean {
  return /^[\u{1F1E6}-\u{1F1FF}]{2}$/u.test(character) || /^\u{1F3F4}[\u{E0020}-\u{E007F}]+$/u.test(character);
}

export class EmojiCatalog {
  readonly groups: EmojiGroup[] = [];
  readonly all: Emoji[] = [];
  private readonly names = new Map<string, string>();

  /**
   * `canDraw` is asked only about emoji new enough that a system may not have
   * them, so nobody is offered an empty box. `placeFlags` is false where the
   * system has no flags at all and writes "BR" for one, which is Windows.
   */
  constructor(file: EmojiFile, canDraw: (character: string) => boolean = () => true, placeFlags = true) {
    for (const [group, rows] of file) {
      const emojis: Emoji[] = [];
      for (const [character, name, keywords, version] of rows) {
        if (!placeFlags && isPlaceFlag(character)) continue;
        if (version !== undefined && !canDraw(character)) continue;
        const emoji: Emoji = {
          id: this.all.length,
          character,
          name,
          named: ` ${foldEmojiWords(name)}`,
          keyed: `\n${foldEmojiWords(keywords).replaceAll("|", "\n")}\n`,
        };
        emojis.push(emoji);
        this.all.push(emoji);
        if (!this.names.has(character)) this.names.set(character, name);
      }
      this.groups.push({ id: group, emojis });
    }
  }

  nameOf(character: string): string | null {
    return this.names.get(character) ?? null;
  }

  /**
   * The emoji a search means, best first.
   *
   * Every word has to start a word of the name or of a keyword, so two words
   * narrow it down and "cora" already finds the hearts. Accents and capitals
   * never matter. Being the name comes before being a keyword, which comes
   * before starting either; the quick row wins a tie, then the catalogue's own
   * order.
   */
  find(query: string): Emoji[] {
    const words = foldEmojiWords(query).split(/\s+/).filter(Boolean);
    if (words.length === 0) return [];
    const quick = new Set<string>(QUICK_EMOJIS);
    const found: { score: number; emoji: Emoji }[] = [];
    next: for (const emoji of this.all) {
      let score = 0;
      for (const word of words) {
        if (emoji.named === ` ${word}`) continue;
        if (emoji.keyed.includes(`\n${word}\n`)) score += 2;
        else if (emoji.named.includes(` ${word}`)) score += 4;
        else if (emoji.keyed.includes(`\n${word}`) || emoji.keyed.includes(` ${word}`)) score += 6;
        else continue next;
      }
      found.push({ score: quick.has(emoji.character) ? score - 1 : score, emoji });
    }
    return found.sort((a, b) => a.score - b.score || a.emoji.id - b.emoji.id).map((hit) => hit.emoji);
  }

  /** The whole catalogue, laid out in lines. */
  get rows(): EmojiRow[] {
    return this.groups.flatMap((group): EmojiRow[] => group.emojis.length === 0 ? [] : [
      { title: EMOJI_GROUP_TITLES[group.id] ?? group.id },
      ...emojiRows(group.emojis),
    ]);
  }
}

export function emojiRows(emojis: Emoji[]): EmojiRow[] {
  const rows: EmojiRow[] = [];
  for (let at = 0; at < emojis.length; at += EMOJI_COLUMNS) {
    rows.push({ emojis: emojis.slice(at, at + EMOJI_COLUMNS) });
  }
  return rows;
}
