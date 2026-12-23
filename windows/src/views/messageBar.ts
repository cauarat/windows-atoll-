// What a message is written with, on every card that writes one — the twin of
// `MessageBar` in MessageReplySection.swift: the bar with a file, the words and
// a voice in it, the paper plane beside it, and the emoji underneath.
//
// One of it for all of them on purpose. The card for writing to somebody had a
// bar of its own, and when the one under a received message was drawn again it
// stayed as it was, so the same person looked like two different apps. What
// differs is only what stands in the middle of the bar: a reply is typed there
// (views/message.ts), and on the other card, whose words are written above it,
// it says how they are sent (views/direct.ts).

import { h, svg } from "./dom";
import { ICONS } from "./icons";
import { buildEmojiTray } from "./emojiTray";
import { State } from "../core/state";
import { t } from "../core/i18n";
import { PLANE_SIZE, SendArrow, SendField, SendGlow } from "../island/sendGlow";
import * as EmojiLibrary from "../island/emojiLibrary";
import * as ReplyAttachments from "../island/replyAttachments";
import * as VoiceNote from "../island/voiceNote";

export interface MessageBarActions {
  send(): void;
  /** The island never takes the keyboard by itself: something in it asks. */
  wantKeyboard(): void;
  /** Recording started, or is over: a click is not a focus, so a card held by
   *  its cursor alone would fold away mid-sentence. */
  recording?(on: boolean): void;
  /** The emoji are opening, or closing. */
  choosing?(open: boolean): void;
}

export interface MessageBarState {
  /** Something to send: words or files, not necessarily both. */
  ready: boolean;
  /** Who the light that says it went answers for: a message's id, or a person's. */
  key: string | null | undefined;
  busy: boolean;
}

/**
 * @param middle What stands in the bar between the clip and the microphone.
 * @param words Where what is written goes, in the bar or not: an emoji lands at
 *              its cursor, and a click on the bar puts the cursor there.
 */
export function buildMessageBar(
  middle: HTMLElement, words: HTMLInputElement | HTMLTextAreaElement, actions: MessageBarActions,
) {
  // The only thing on the row that ends the message: beside the bar rather than
  // in it, on the same axis as the chevron under it.
  const send = h("button", {
    class: "send-btn plane", title: t("Send"), "aria-label": t("Send"),
  }, svg(ICONS.plane, PLANE_SIZE));
  const arrow = new SendArrow(send, "plane");
  // Inside the bar, one at either end of it: both are "something other than
  // words", and both go away together for a source that cannot carry one.
  const clip = h("button", {
    class: "clip-btn", title: t("Attach files"), "aria-label": t("Attach files"),
  }, svg(ICONS.paperclip, 14));
  const mic = h("button", { class: "clip-btn mic-btn" });
  // What the bar shows in the middle while recording. Nothing is staged yet, so
  // there is no row to grow into.
  const micTime = h("span", { class: "mic-time", text: "0:00" });
  const scrap = h("button", {
    class: "clip-btn", title: t("Discard recording"), "aria-label": t("Discard recording"),
  }, svg(ICONS.xmark, 11));
  const micRow = h("div", { class: "mic-row" },
                   h("i", { class: "mic-level" }), micTime, scrap);
  middle.classList.add("reply-mid");
  // What the whole bar says once it went, or did not.
  const field = new SendField(h("div", { class: "reply-in" }, clip, middle, micRow, mic));
  const bar = h("div", { class: "chat-bar reply-bar" }, field.el);
  const row = h("div", { class: "actions reply-row", style: "flex:0 0 auto" }, bar, send);
  const tray = buildEmojiTray({ insert, toggle, wantKeyboard: actions.wantKeyboard });

  send.addEventListener("click", () => actions.send());
  clip.addEventListener("click", () => void ReplyAttachments.pickFiles());
  mic.addEventListener("click", () => {
    if (VoiceNote.isRecording()) {
      void VoiceNote.stop().then(() => actions.recording?.(false));
      return;
    }
    actions.recording?.(true);
    void VoiceNote.start();
  });
  scrap.addEventListener("click", () => {
    VoiceNote.cancel();
    actions.recording?.(false);
  });

  // `mousedown` rather than `focus`: it runs before the words take the cursor,
  // and the window has to be allowed to take the keyboard before the keystrokes
  // can land. Anywhere on the bar that is not a button of its own is the words.
  bar.addEventListener("mousedown", (e) => {
    if ((e.target as Element).closest("button")) return;
    actions.wantKeyboard();
    if (e.target === words) return;
    e.preventDefault();
    words.focus({ preventScroll: true });
  });
  words.addEventListener("focus", () => bar.classList.add("focused"));
  words.addEventListener("blur", () => bar.classList.remove("focused"));

  /** Puts one in the words where the cursor is, or was. */
  function insert(character: string) {
    if (words.disabled) return;
    if (document.activeElement === words) {
      // The way a keystroke arrives: it takes the place of a selection, and
      // Ctrl+Z takes it back.
      document.execCommand("insertText", false, character);
      return;
    }
    const at = words.selectionEnd ?? words.value.length;
    words.setRangeText(character, at, at, "end");
    words.dispatchEvent(new Event("input"));
    // Picked from a search, the next one may be too.
    if (document.activeElement !== tray.search) backToWords();
  }

  /** The search takes the cursor when the tray opens, and the words get it
   *  back, where it was, when it closes. */
  function toggle() {
    if (words.disabled) return;
    const opening = !State.replyEmojisOpen;
    State.replyEmojisOpen = opening;
    actions.choosing?.(opening);
    actions.wantKeyboard();
    if (opening) {
      tray.sync(true);
      tray.focusSearch();
    } else {
      backToWords();
      tray.sync(false);
    }
    State.notify();
  }

  function backToWords() {
    if (VoiceNote.isRecording()) return;
    actions.wantKeyboard();
    words.focus({ preventScroll: true });
  }

  /** Blue once there is something to send. */
  function paintSend({ ready, key, busy }: MessageBarState) {
    const closing = SendGlow.isClosing(key);
    send.classList.toggle("ready", ready);
    send.disabled = !ready || busy || closing;
    send.style.opacity = busy && !closing ? "0.4" : "";
  }

  return {
    row,
    tray: tray.el,
    /** The emoji's search, for what has to know where the cursor is. */
    search: tray.search,
    /** The arrow a send leaves from. */
    send,
    toggle,
    paintSend,
    /** Whether the cursor is on this card: looking for an emoji is still writing. */
    writing: (at: Element | EventTarget | null = document.activeElement): boolean =>
      at === words || at === tray.search,
    /** What it says once a message went, whether or not there is a card for it. */
    syncGlow(key: string | null | undefined) {
      field.sync(key);
      arrow.sync(key);
    },
    /**
     * @param open Whether this card is the one on screen: only that one has an
     *             open tray, and folding takes it with it.
     * @param canWrite A card nobody can answer has no field for an emoji.
     */
    sync(now: MessageBarState, open: boolean, canWrite = true) {
      paintSend(now);
      if (open) EmojiLibrary.load();
      tray.el.style.display = canWrite ? "" : "none";
      tray.sync(State.replyEmojisOpen && canWrite && open, State.mode !== "expanded");

      // Nothing for a source that cannot carry a file: a button that always
      // fails is worse than no button. Hiding rather than disabling, for the
      // microphone too — a webview with no capture at all offers nothing.
      const catching = ReplyAttachments.replyIsCatching();
      clip.style.display = catching ? "" : "none";
      middle.classList.toggle("alone", !catching);
      mic.style.display = catching && VoiceNote.canRecord() ? "" : "none";

      const recording = VoiceNote.isRecording();
      bar.classList.toggle("recording", recording);
      mic.classList.toggle("on", recording);
      mic.title = recording ? t("Stop recording") : t("Record a voice message");
      mic.setAttribute("aria-label", mic.title);
      if (mic.dataset.recording !== String(recording)) {
        mic.dataset.recording = String(recording);
        mic.replaceChildren(svg(recording ? ICONS.stop : ICONS.mic, recording ? 14 : 15));
      }
      if (recording) {
        const total = Math.floor(VoiceNote.elapsed());
        micTime.textContent = `${Math.floor(total / 60)}:${String(total % 60).padStart(2, "0")}`;
      }

      // A file hovering over the card says so here, rather than by morphing
      // Mochi into a bin and taking the card away.
      bar.classList.toggle("drop-target", State.replyDragOver);
    },
  };
}
