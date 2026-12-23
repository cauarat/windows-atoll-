// Everything a version brought, one step after the other: the scenes played on
// the island with made-up people, and then the walkthrough of taking it
// anywhere (core/dragTour.ts), which ends in the user's own hands.
//
// The order, the words and the parts, and nothing that plays them: that is
// src/tour/scenes.ts. Pure, so the tests can hold it to its promises: every
// scene says something, has parts to show, and names a story the table can ask
// for.

import { stepsFor, wordsOf, STEPS, type Step } from "./dragTour";
import { t } from "./i18n";
import type { Story } from "./whatsNewRules";

export type SceneId = Exclude<Story, "drag">;
export type TourStep = SceneId | Step;

/** Who is shown what Jarvis learned: everyone, only who has him connected, or
 *  nobody. One word to change. */
export type JarvisFor = "everyone" | "whoHasHim" | "nobody";
export const JARVIS_FOR: JarvisFor = "everyone";

export interface Scene {
  /** It is about Jarvis. */
  jarvis?: true;
  /** About how long it takes, seconds: what the bar above the words fills over. */
  seconds: number;
  /** What has to be seen, in this order. A step that lost one starts again. */
  parts: readonly string[];
}

export const SCENES: Record<SceneId, Scene> = {
  "jarvis-notice": { jarvis: true, seconds: 26, parts: ["notice", "text", "confirm", "filling", "done"] },
  "jarvis-day": { jarvis: true, seconds: 7, parts: ["arrived", "meetings", "waiting"] },
  "client-stage": { jarvis: true, seconds: 10, parts: ["stage", "reply", "sent"] },
  "ring-phrases": { seconds: 13, parts: ["ring", "phrases", "beginning", "copied", "pasted"] },
  "jarvis-panel": { jarvis: true, seconds: 12, parts: ["colours", "list", "row"] },
  "voice-text": { seconds: 8, parts: ["card", "playing", "transcribing", "words"] },
  "files": { seconds: 5, parts: ["file", "copied"] },
  "loose-mascots": { seconds: 12, parts: ["loose", "each", "tab", "eyes"] },
  "emoji": { seconds: 19, parts: ["emojis", "first", "all", "search", "sent", "conversation"] },
  "write": { seconds: 21, parts: ["ring", "people", "screen", "text", "emoji", "sent"] },
  "buttons": { seconds: 12, parts: ["mattermost", "agenda", "whatsapp", "folded"] },
};

/** As far as the bar goes before all of a scene has been seen. */
export const NEARLY = 0.97;

export const isScene = (step: TourStep): step is SceneId => step in SCENES;

export interface Desk {
  /** How many displays the island can be carried across. */
  displays: number;
  /** Jarvis answers on this computer. */
  hasJarvis: boolean;
}

/** The steps for what a version has to show, in its order. Taking the island
 *  anywhere is always the last of them: it ends with the user trying it. */
export function tourSteps(stories: readonly Story[], desk: Desk, jarvis: JarvisFor = JARVIS_FOR): TourStep[] {
  const shows = (id: SceneId): boolean =>
    !SCENES[id].jarvis || jarvis === "everyone" || (jarvis === "whoHasHim" && desk.hasJarvis);
  const scenes = stories.filter((s): s is SceneId => s !== "drag" && shows(s));
  return [...scenes, ...(stories.includes("drag") ? stepsFor(desk.displays) : [])];
}

export interface Lines {
  title: string;
  /** What it says, one after the other. */
  lines: string[];
}

/** What opens the ring here: the middle button, something else, or nothing yet,
 *  for it is off until somebody turns it on. */
export type Opens = "middle" | "other" | "off";
export const opensRing = (ring: { enabled: boolean; middleButton: boolean }): Opens =>
  !ring.enabled ? "off" : ring.middleButton ? "middle" : "other";

/** The words of a step. What the ring does is shown where it is off too, and
 *  they say where to turn it on. */
export function linesOf(step: TourStep, opens: Opens = "middle"): Lines {
  const middle = opens === "middle";
  const off = opens === "off" ? ` ${t("Turn it on in Settings › Radial menu.")}` : "";
  switch (step) {
    case "jarvis-notice": return {
      title: t("Jarvis tells you, and you settle it right there"),
      lines: [
        t("A client's mask is ready. It is the record of the service."),
        t("1. Click “%@” to check it.", t("Read the text")),
        t("This is the text Jarvis wrote."),
        t("2. Is it right? Click “%@”.", t("Approve and take to the panel")),
        t("3. Nothing has changed yet. Click “%@” to go ahead.", t("Confirm")),
        t("Now it fills in the panel for you."),
        t("Done, without opening the browser."),
      ],
    };
    case "jarvis-day": return {
      title: t("Your day at a glance"),
      lines: [t("At 8:30 and at 17:30 Jarvis sums up who arrived, the meetings and what is waiting for you.")],
    };
    case "client-stage": return {
      title: t("The client's stage, next to the message"),
      lines: [t("A message from Ato? The stage of the contract is next to the name.")],
    };
    case "ring-phrases": return {
      title: t("All your phrases in the radial menu"),
      lines: [
        middle ? t("Open it with the middle mouse button. Every saved phrase is there now, by its nickname.")
          : t("Every saved phrase is in the radial menu now, by its nickname.") + off,
        t("The beginning of the phrase shows in the middle. Click to copy it."),
        t("Copied. Now just paste it anywhere."),
      ],
    };
    case "jarvis-panel": return {
      title: t("The Jarvis panel, sorted by color"),
      lines: [
        t("Red waits for a reply, blue has just arrived, yellow went wrong and green is for you to do."),
        t("Click a color to see its list, and a line to settle it."),
      ],
    };
    case "voice-text": return {
      title: t("Voice messages, written down"),
      lines: [t("Listen without leaving what you are doing."), t("And read what was said, right below.")],
    };
    case "files": return {
      title: t("Files on the card"),
      lines: [t("See which file arrived. One click copies it.")],
    };
    case "loose-mascots": return {
      title: t("Loose mascots, smaller eyes"),
      lines: [
        t("In the radial menu they stand on their own now, with no square, and a little bigger."),
        t("On the side tab the eyes are smaller, and you see more of each face."),
      ],
    };
    case "emoji": return {
      title: t("Reply with emoji"),
      lines: [
        t("The emoji you use most are right below the reply."),
        t("Want another one? Open them all and search by name."),
        t("The green light tells you it was sent."),
        t("Click the name to open the whole conversation."),
      ],
    };
    case "write": return {
      title: t("Write to someone, on the same screen"),
      lines: [
        middle ? t("Want to write first? Open the radial menu with the middle mouse button.")
          : t("Want to write first? Open the radial menu.") + off,
        t("Point at Ato, or at Mattermost, and choose the person."),
        t("It is the same screen as a reply, with files, voice and emoji."),
        t("The green light tells you it was sent."),
      ],
    };
    case "buttons": return {
      title: t("Every button opens smoothly"),
      lines: [
        t("The buttons around it now open at the same pace as Now Playing."),
        t("And they close the same way."),
      ],
    };
    default: {
      const { title, text, later } = wordsOf(step);
      return { title, lines: later ? [text, later] : [text] };
    }
  }
}

/** How long a line stays before the next may take its place, ms. */
export const readingTime = (line: string): number => 800 + 50 * line.length;

/** Every step there is, for the tests. */
export const ALL_STEPS: readonly TourStep[] = [...(Object.keys(SCENES) as SceneId[]), ...STEPS];
