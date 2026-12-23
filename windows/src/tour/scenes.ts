// What each scene of the walkthrough does, in the order of its own parts. The
// words and the names of the parts are core/fullTour.ts's; what is seen is the
// island itself, opened, written in and answered through its own code.

import type { Point } from "../core/anchor";
import type { MessageEvent } from "../core/bridge";
import type { SceneId } from "../core/fullTour";
import { t } from "../core/i18n";
import type { IslandViewName } from "../core/layout";
import { stageHex, type JarvisReading } from "../core/jarvisRules";
import { Jarvis, type JarvisPhase } from "../core/jarvisStore";
import { State } from "../core/state";
import { Composer } from "../island/composer";
import * as MessageCopy from "../island/messageCopy";
import { SendGlow } from "../island/sendGlow";
import * as VoicePlayer from "../island/voicePlayer";
import { untold } from "../island/voiceText";
import type { Clock } from "./clock";
import type { TourDesk } from "./desk";
import { see, seen, type Hand, type Target } from "./hand";
import { BOX, board, day, sample } from "./jarvisSamples";
import type { TourRing } from "./ring";
import { ANA, CLIENT, FILES, SPOKEN, SPOKEN_SECONDS, message } from "./samples";

/** What a scene is told with. */
export interface Kit {
  readonly clock: Clock;
  readonly hand: Hand;
  readonly ring: TourRing;
  readonly desk: TourDesk;
  /** Takes the line's place, once the one before it has been up long enough to
   *  read. `now`: it says what the hand has just done, and doesn't wait. */
  say(line: number, now?: boolean): Promise<void>;
  /** A part of the step, seen: waits for it, and without it the step starts again. */
  part(name: string, so: () => unknown, limit?: number): Promise<void>;
  /** The button that opens the ring, pressed where the hand is. */
  tap(): Promise<void>;
  /** A card comes up by itself, as when something arrives. */
  opens(view: IslandViewName): void;
  /** The card that writes to somebody. */
  writes(): void;
  folds(): void;
  arrives(event: MessageEvent): void;
  /** What clicking a sender's name does here: no browser is opened. */
  whenOpened(show: () => void): void;
  /** Where the ring opens: all of it clear of the island and of the words. */
  middle(): Point;
  /** Beside the open card, off everything it says. */
  beside(): Point;
  /** Out of the way with no card open. */
  rest(): Point;
  /** An edge button, by what it does. */
  edge(action: string): Element | null;
  /** Takes the resting island to a side of the display. */
  dock(position: string): Promise<void>;
}

export interface Play {
  /** What is up as it begins. */
  set?(k: Kit): void;
  play(k: Kit): Promise<void>;
  /** A pause also stops what keeps its own time. */
  hold?(on: boolean): void;
}

/** What of the store the scenes move, which it keeps to itself. */
interface MadeUpJarvis {
  phase: JarvisPhase;
  reading: JarvisReading;
  color: unknown;
  lastOpened: string | null;
}
const J = Jarvis as unknown as MadeUpJarvis;

const button = (label: string): Target => () =>
  seen("#island button").find((b) => b.textContent?.trim().startsWith(label));
const nth = (selector: string, n: number): Target => () => seen(selector)[n];
const written = (field: string): string => (see(field) as HTMLInputElement | HTMLTextAreaElement | null)?.value ?? "";
const isOpen = () => State.mode === "expanded";

const REPLY = ".reply-in .chat-input", SEND = "#island .send-btn.plane";
const DRAFT = ".direct .direct-draft";

/** The green light goes by quickly: looked for from before the press. */
const goesOut = (k: Kit) => k.clock.watch(() => SendGlow.notice?.sent);

/** The voice message on the card, and whether a pause was what stopped it. */
let voiceId = "", clipId = "", heldBack = false;

export const PLAYS: Record<SceneId, Play> = {
  "jarvis-notice": {
    set: () => Jarvis.preview(sample("mask", BOX, "", "#F5A524")),
    // One line for each press, said before it, and time to read each screen.
    async play({ clock, hand, say, part, beside }) {
      const read = button(t("Read the text")), approve = button(t("Approve and take to the panel")), confirm = button(t("Confirm"));
      const at = (kind: JarvisPhase["kind"]) => () => J.phase.kind === kind;
      const found = (b: Target) => () => see(b);
      await part("notice", found(read));
      await clock.sleep(3200);
      await say(1);
      await clock.sleep(1100);
      await hand.click(read, { ms: 900, before: 900 }, "Read the text");
      await part("text", at("reading"));
      await say(2);
      await hand.go(beside, { ms: 700 });
      await clock.sleep(3800);
      await say(3);
      await clock.sleep(1300);
      await hand.click(approve, { ms: 900, before: 900 }, "Approve");
      await part("confirm", found(confirm));
      await say(4);
      await clock.sleep(2200);
      const works = clock.watch(at("working"));
      await hand.click(confirm, { ms: 800, before: 900 }, "Confirm");
      await part("filling", () => works("filling in", 4000));
      await say(5);
      await part("done", at("said"), 6000);
      await say(6);
      await hand.go(beside, { ms: 700 });
      await clock.sleep(1800);
    },
  },

  "jarvis-day": {
    set: () => Jarvis.preview(null, day(false)),
    async play({ clock, hand, part }) {
      const on = (what: Target) => () => see(what)?.contains(hand.under());
      const arrived = nth(".jv-day-numbers > div", 0), meetings = nth(".jv-day-numbers > div", 3), waiting = nth(".jv-day-col", 3);
      await clock.sleep(1000);
      await hand.go(arrived, {}, "who arrived");
      await part("arrived", on(arrived));
      await clock.sleep(500);
      await hand.go(meetings, { ms: 1300 }, "the meetings");
      await part("meetings", on(meetings));
      await clock.sleep(600);
      await hand.go(waiting, {}, "what is waiting");
      await part("waiting", on(waiting));
      await clock.sleep(900);
    },
  },

  "client-stage": {
    set(k) {
      const reading = board();
      for (const c of reading.cases) if (c.name === CLIENT) c.hex = stageHex(c.stage);
      J.reading = reading;
      k.arrives(message("ato", CLIENT, t("Good afternoon! I have sent the student spreadsheet. Can we book the call?")));
    },
    async play(k) {
      const { clock, hand, part } = k, reply = t("Sure! Tomorrow at 10?");
      await clock.sleep(900);
      await hand.go("#island .jv-chip", {}, "the stage");
      await part("stage", () => see("#island .jv-chip"));
      await clock.sleep(1300);
      await hand.click(REPLY, { px: 0.4 });
      await hand.type(REPLY, reply);
      await part("reply", () => written(REPLY).includes(reply));
      await clock.sleep(350);
      const sent = goesOut(k);
      await hand.click(SEND);
      await part("sent", () => sent("the green light", 4000));
      await clock.sleep(2300);
    },
  },

  "ring-phrases": {
    async play({ clock, hand, ring, desk, say, part, tap, middle, rest }) {
      let copied = "";
      await hand.go(middle);
      await clock.sleep(260);
      await tap();
      ring.show(middle(), { phrase: (text) => { copied = text; } });
      await part("ring", () => see("#tour-ring .ring-slot"));
      await clock.sleep(1100);
      await hand.go(ring.clipboard(), { ms: 700 });
      await part("phrases", () => ring.fan?.of === "phrases");
      await clock.sleep(650);
      // On the corner of the phrase, so the pointer doesn't cover its name.
      const on = (n: number): Point => { const p = ring.phrase(n); return { x: p.x + 18, y: p.y + 9 }; };
      await hand.go(on(6), { ms: 620 });
      await clock.sleep(620);
      await hand.go(on(4), { ms: 620 });
      await part("beginning", () => ring.fan?.target === 5);
      await say(1);
      await clock.sleep(900);
      await hand.go(on(2), { ms: 620 });
      await clock.sleep(1500);
      await hand.click(on(2), { ms: 120 });
      await part("copied", () => copied);
      await say(2, true);
      await clock.sleep(500);
      desk.note(copied);
      await part("pasted", () => see("#tour-desk .td-pasted"));
      await hand.go(rest, { ms: 700 });
      await clock.sleep(1300);
    },
  },

  "jarvis-panel": {
    set: () => Jarvis.previewBoard(board()),
    async play({ clock, hand, say, part }) {
      const heading = (n: number) => nth("#island .jv-heading", n), row = nth("#island .msg-row", 0);
      await part("colours", () => seen("#island .jv-heading").length > 3);
      await clock.sleep(900);
      for (const n of [0, 1, 2, 3]) {
        await hand.go(heading(n), { ms: 480 }, "a colour");
        await clock.sleep(n < 3 ? 700 : 300);
      }
      await say(1);
      await clock.sleep(700);
      await hand.click(heading(3), { ms: 120 }, "the last colour");
      await part("list", () => J.color && see(row));
      await clock.sleep(1300);
      J.lastOpened = null;
      await hand.click(row, {}, "a line of the list");
      await part("row", () => J.lastOpened);
      await clock.sleep(1800);
    },
  },

  "voice-text": {
    set(k) {
      clipId = `tour-voice-${Date.now()}`;
      heldBack = false;
      const event = message("mattermost", ANA, "", {
        body: untold(),
        audio: {
          attachmentId: clipId, storageFileId: clipId, fileName: "audio-da-reuniao.m4a", contentType: "audio/mp4",
          durationSeconds: SPOKEN_SECONDS, transcriptStatus: "pending", transcript: null,
        },
      });
      voiceId = event.id;
      k.arrives(event);
    },
    async play({ clock, hand, say, part }) {
      await part("card", () => see("#island .vn-play"));
      await clock.sleep(1100);
      const plays = clock.watch(() => VoicePlayer.playing(clipId) && VoicePlayer.position() > 0);
      const writes = clock.watch(() => see("#island .vn-transcript.quiet")?.textContent?.trim());
      await hand.click("#island .vn-play");
      await part("playing", () => plays("the recording, playing", 4000));
      await clock.sleep(300);
      // Off the words it is about to write.
      await hand.go("#island .vn-bar", { px: 0.96, ms: 700 });
      await part("transcribing", () => writes("the words, on their way", 4000));
      await clock.sleep(500);
      const audio = State.messages.find((m) => m.id === voiceId)?.audio;
      if (audio) {
        State.updateMessage(
          { id: voiceId, body: SPOKEN, audio: { ...audio, transcriptStatus: "ready", transcript: SPOKEN } }, untold());
      }
      // They stay on the card, the step's end included.
      await part("words", () => see("#island .vn-transcript:not(.quiet)")?.textContent?.includes(SPOKEN));
      await say(1);
      await clock.sleep(3200);
    },
    hold(on) {
      if (on) {
        heldBack = VoicePlayer.playing(clipId);
        if (heldBack) VoicePlayer.toggle(clipId, "mattermost");
      } else if (heldBack) {
        heldBack = false;
        if (VoicePlayer.loaded(clipId)) VoicePlayer.toggle(clipId, "mattermost");
      }
    },
  },

  "files": {
    set: (k) => k.arrives(message("mattermost", ANA, t("Here is the spreadsheet you asked for."), { files: FILES })),
    async play({ clock, hand, part }) {
      await part("file", () => see("#island .fr-row"));
      await clock.sleep(1500);
      const id = State.activeMessageId ?? "";
      const copies = clock.watch(() => MessageCopy.copied(id) && see("#island .copy-status.on:not(.busy)"));
      await hand.click("#island .fr-row", { px: 0.3 });
      await part("copied", () => copies("the file, copied", 4000));
      await clock.sleep(1600);
    },
  },

  "loose-mascots": {
    async play({ clock, hand, ring, say, part, tap, dock, middle, rest }) {
      await hand.go(middle);
      await clock.sleep(260);
      await tap();
      ring.show(middle());
      await part("loose", () => see("#tour-ring .ring-figure"));
      await clock.sleep(1300);
      for (const pill of ["integration_music", "integration_mattermost", "integration_ato", "integration_whatsapp"]) {
        await hand.go(ring.mascot(pill), { ms: 420 });
        await clock.sleep(330);
      }
      await part("each", () => seen("#tour-ring .ring-figure").length > 3);
      await clock.sleep(300);
      ring.close();
      await hand.go(rest, { ms: 500 });
      State.settings.tabShowsAllCharacters = true;
      State.notify();
      await dock("right:0.42");
      await say(1);
      await part("tab", () => seen("#island .tab-slot, #tab-slots > *").length > 2);
      await clock.sleep(700);
      await part("eyes", () => see("#tab-slots .tab-slot canvas"));
      await clock.sleep(2600);
    },
  },

  "emoji": {
    set: (k) => k.arrives(message("mattermost", ANA, t("I uploaded the final version of the contract. Shall we look at it together at 3?"))),
    async play(k) {
      const { clock, hand, desk, say, part } = k;
      const answer = `${t("Deal, at 3!")} `, contract = State.messages[0]?.body ?? "";
      await part("emojis", () => see("#island .em-tray .em-cell"));
      await clock.sleep(800);
      await hand.click(REPLY, { px: 0.3 });
      await hand.type(REPLY, answer);
      await hand.click(nth("#island .em-tray .em-cell", 0), {}, "the first emoji");
      await part("first", () => written(REPLY).trim().length > answer.length);
      await clock.sleep(500);
      await say(1);
      const before = written(REPLY);
      await hand.click("#island .em-more");
      await part("all", () => seen("#island .em-sheet .em-cell").length > 5);
      await clock.sleep(700);
      await hand.type("#island .em-search .chat-input", t("coffee"), 130);
      await clock.sleep(450);
      await hand.click(nth("#island .em-sheet .em-cell", 0), {}, "the coffee");
      await part("search", () => written(REPLY).length > before.length && written(REPLY).includes("☕"));
      await clock.sleep(500);
      const wrote = written(REPLY).trim(), sent = goesOut(k);
      await hand.click(SEND);
      await part("sent", () => sent("the green light", 4000));
      await say(2, true);
      await clock.sleep(2900);
      await say(3);
      const goodbye = t("Perfect, see you soon! 😊");
      k.arrives(message("mattermost", ANA, goodbye));
      k.whenOpened(() => desk.conversation([
        { who: ANA, text: contract }, { who: t("You"), mine: true, text: wrote }, { who: ANA, text: goodbye },
      ]));
      await clock.sleep(1100);
      await hand.click("#island .who-open", { px: 0.3 });
      await part("conversation", () => desk.shows && see("#tour-desk .td-talk"));
      await clock.sleep(1900);
    },
  },

  "write": {
    async play(k) {
      const { clock, hand, ring, say, part, middle } = k;
      const hello = `${t("Hi, Bruno! Your access is ready.")} `;
      await clock.sleep(700);
      await hand.go(middle);
      await clock.sleep(1200);
      await k.tap();
      ring.show(middle(), {
        person: (who) => {
          Composer.begin(who.source, who);
          State.setFocus("integration_ato");
          k.writes();
        },
      });
      await part("ring", () => see("#tour-ring .ring-slot"));
      await clock.sleep(1700);
      await say(1);
      await hand.go(ring.mascot("integration_ato"), { ms: 700 });
      await part("people", () => ring.fan?.of === "people");
      await clock.sleep(900);
      await hand.go(ring.person(1), { ms: 620 });
      await clock.sleep(500);
      await hand.go(ring.person(0), { ms: 620 });
      await clock.sleep(600);
      await hand.click(ring.person(0), { ms: 120 });
      await part("screen", () => see(DRAFT));
      await clock.sleep(400);
      await say(2);
      await clock.sleep(1500);
      await hand.click(DRAFT, { px: 0.3 });
      await hand.type(DRAFT, hello);
      await part("text", () => written(DRAFT).includes(hello.trim()));
      await hand.click(nth(".direct .em-tray .em-cell", 5), {}, "an emoji");
      await part("emoji", () => written(DRAFT).trim().length > hello.length);
      await clock.sleep(700);
      const sent = goesOut(k);
      await hand.click(".direct .send-btn.plane");
      await part("sent", () => sent("the green light", 4000));
      await say(3, true);
      await clock.sleep(2900);
    },
  },

  "buttons": {
    set(k) {
      State.setFocus("integration_music");
      k.opens("overview");
    },
    async play({ clock, hand, say, part, edge }) {
      const messages = (pill: string) => () => isOpen() && State.view === "messages" && State.focusTask?.id === pill;
      const press = (action: string) => hand.click(() => edge(action), {}, `the button for ${action}`);
      await clock.sleep(900);
      await press("integration_mattermost");
      await part("mattermost", messages("integration_mattermost"));
      await clock.sleep(1200);
      await press("agenda");
      await part("agenda", () => isOpen() && State.view === "agenda");
      await clock.sleep(1200);
      await press("integration_whatsapp");
      await part("whatsapp", messages("integration_whatsapp"));
      await clock.sleep(1200);
      await say(1);
      await hand.click("#island .close");
      await part("folded", () => !isOpen());
      await clock.sleep(1200);
    },
  },
};
