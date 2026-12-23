// What Jarvis wears: his two looks, and which of them is on — the twin of
// JarvisLookStore in JarvisLook.swift. localStorage, like hydration's, because
// Settings writes it and the island reads it.

import { CHRISTMAS, EVERYDAY, parseLook, wearsChristmas, type JarvisLook } from "../mochi/jarvisLook";

const EVERYDAY_KEY = "jarvisLookEveryday";
const CHRISTMAS_KEY = "jarvisLookChristmas";
const USES_KEY = "jarvisUsesChristmasLook";

class JarvisLookStore {
  everyday: JarvisLook = { ...EVERYDAY };
  christmas: JarvisLook = { ...CHRISTMAS };
  /** Whether the Christmas look is worn while it is the season. */
  usesChristmas = true;

  constructor() {
    this.read();
    window.addEventListener("storage", (e) => {
      if (e.key === null || [EVERYDAY_KEY, CHRISTMAS_KEY, USES_KEY].includes(e.key)) this.read();
    });
  }

  private read() {
    const look = (key: string, standard: JarvisLook) => {
      try {
        const raw = localStorage.getItem(key);
        return raw === null ? { ...standard } : parseLook(JSON.parse(raw), standard);
      } catch {
        return { ...standard };
      }
    };
    this.everyday = look(EVERYDAY_KEY, EVERYDAY);
    this.christmas = look(CHRISTMAS_KEY, CHRISTMAS);
    try {
      this.usesChristmas = localStorage.getItem(USES_KEY) !== "false";
    } catch {
      this.usesChristmas = true;
    }
  }

  private write(key: string, value: unknown) {
    try {
      localStorage.setItem(key, JSON.stringify(value));
    } catch {
      // Private storage refused: it lasts until the window closes.
    }
  }

  setEveryday(look: JarvisLook) { this.everyday = look; this.write(EVERYDAY_KEY, look); }
  setChristmas(look: JarvisLook) { this.christmas = look; this.write(CHRISTMAS_KEY, look); }
  setUsesChristmas(on: boolean) { this.usesChristmas = on; this.write(USES_KEY, on); }

  wearsChristmas(date = new Date()): boolean { return wearsChristmas(this.usesChristmas, date); }

  /** What he has on now. A property, so it can be handed to a mascot as it is. */
  readonly worn = (): JarvisLook => (this.wearsChristmas() ? this.christmas : this.everyday);
}

export const JarvisLooks = new JarvisLookStore();
