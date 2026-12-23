// The message pop-up — the card Mattermost and Ato messages land in.
//
// Who it is from on the first line, which is also the way to their conversation;
// the message under it; then the reply — a bar with what goes into the message,
// the paper plane that sends it, and a row of emoji. Return sends and the card
// goes; Escape waves it away. While a field has the cursor the island is
// pinned, because a card that slid away on its own timer would take a
// half-written sentence with it.
//
// One card for every source, like MessageEvent is one shape for all of them:
// the only thing that varies is the accent colour and where the name leads.

import { h, svg, clear, dot, measureBodyHeight } from "./dom";
import { ICONS } from "./icons";
import { messageAgo } from "./integrations";
import { stageChip } from "./jarvis";
import { buildEmojiTray } from "./emojiTray";
import { card, stack, type ViewActions, type ViewHost } from "./views";
import { State, SOURCE_COLOR, SOURCE_LABEL, homeSource, type InboxMessage } from "../core/state";
import { replyToMessage } from "../island/messages";
import { PLANE_SIZE, SendArrow, SendField, SendGlow } from "../island/sendGlow";
import * as EmojiLibrary from "../island/emojiLibrary";
import * as ReplyAttachments from "../island/replyAttachments";
import * as VoiceNote from "../island/voiceNote";
import * as VoicePlayer from "../island/voicePlayer";
import * as VoiceText from "../island/voiceText";
import { skipIcon } from "./nowplaying";
import { sizeLabel } from "../core/attachments";
import { Bridge } from "../core/bridge";
import {
  FILE_ROW_HEIGHT, MESSAGE_BODY_TWO_LINES, MESSAGE_EXPANDED_CAP, PHOTO_CAPTION_GAP, VOICE_GAP,
  VOICE_PLAYER_HEIGHT, emojiTrayHeight, messageCardHeight, photoColumnWidth, photoDisplaySize,
} from "../core/layout";
import { fileDetail, fileDisplayName, fileSymbol, messageMedia, type FileSymbol } from "../core/messageMedia";
import type { AtoAudio, MessageSource } from "../core/bridge";
import { transcriptLine } from "../core/voiceTranscript";
import * as InboxPhoto from "../island/inboxPhoto";
import * as MessageCopy from "../island/messageCopy";
import { t } from "../core/i18n";
import { Jarvis } from "../core/jarvisStore";

/**
 * `text` on one line, cut in the middle when it does not fit — SwiftUI's
 * `.truncationMode(.middle)`: what is left of the start gives way to an
 * ellipsis, and the end, where a file's name says what it is, stays.
 */
function middleEllipsis(text: string, cls: string): HTMLElement {
  const keep = Math.min(10, Math.floor(text.length / 2));
  return h("span", { class: `mid-ellipsis ${cls}`, title: text },
           h("span", { class: "mid-head", text: text.slice(0, text.length - keep) }),
           h("span", { class: "mid-tail", text: keep > 0 ? text.slice(-keep) : "" }));
}

/** The icon for a kind of file — the SF Symbols `InboxFileRow.symbol` picks. */
function fileIcon(kind: FileSymbol): SVGSVGElement {
  switch (kind) {
    case "photo": return svg(ICONS.photo, 14);
    case "table": return svg(ICONS.tableCells, 14, { stroke: 1.6 });
    case "archive": return svg(ICONS.docZipper, 14, { stroke: 1.6 });
    case "film": return svg(ICONS.film, 14, { stroke: 1.6 });
    case "audio": return svg(ICONS.waveform, 14, { stroke: 1.8 });
    default: return svg(ICONS.doc, 14);
  }
}

/** Who a card says it is from: the service itself when nobody is named. */
const senderName = (message: InboxMessage): string => message.sender || SOURCE_LABEL[message.source];

/**
 * Whether there is one place to go. A WhatsApp notice about several chats at
 * once has none, and neither has a message with no address.
 * `MessageConversation.canOpen` on the Mac.
 */
function canOpen(message: InboxMessage): boolean {
  return message.source === "whatsapp" ? message.conversationId != null : message.link != null;
}

/**
 * Who a message is from and where, at the head of its card — and the way to
 * the conversation it belongs to: a click opens that person's, not just the
 * app it is in. `MessageOriginButton` on the Mac.
 *
 * Kept from one sync to the next rather than drawn again: a press on it would
 * otherwise be let go over another button, and be no click at all.
 */
function buildOrigin(open: () => void) {
  const mark = dot("", 8);
  const name = h("span", { class: "n" });
  const where = h("span", { class: "w" });
  const el = h("button", { class: "who-open" }, mark, name, where, svg(ICONS.arrowUpRight, 11));
  el.addEventListener("click", open);
  return {
    el,
    sync(message: InboxMessage) {
      const service = SOURCE_LABEL[message.source];
      mark.style.background = SOURCE_COLOR[message.source];
      name.textContent = senderName(message);
      // Somebody Jarvis knows: the stage of their contract, in place of where
      // the message came from.
      const stage = Jarvis.stageFor(message);
      if (stage) where.replaceChildren(stageChip(stage));
      else where.textContent = message.channel ? t("in %@", message.channel) : t("%@ · direct", service);
      const opens = canOpen(message);
      el.disabled = !opens;
      el.title = opens ? t("Open the conversation in %@", service) : "";
      if (opens) el.setAttribute("aria-label", t("Open the conversation with %@ in %@", senderName(message), service));
      else el.removeAttribute("aria-label");
    },
  };
}

/**
 * @param home Built for the Home tab rather than as the notification pop-up.
 *
 * The difference is which message, and that is the point. The pop-up shows
 * `State.activeMessage` — the newest **unread** — so it empties the moment you
 * answer. Home shows the newest from its source whether or not it has been
 * read, so the notification is still here when you come back to it after the
 * card has folded away. Home also never takes itself off screen: you opened it.
 */
export function buildMessage(actions: ViewActions, home = false): ViewHost {
  const origin = buildOrigin(() => openCurrent());
  const aside = h("span", { class: "who-aside" });
  const nothing = h("span");
  const who = h("div", { class: "who-row glow-ink", style: "flex:0 0 auto" });
  // Two lines, then an ellipsis. The rows fill the card exactly, so each one
  // refuses to be squeezed: letting the body shrink instead clipped its second
  // line in half. Only the emoji give way, and only on a card that is on its
  // way to being as tall as they need it.
  const CLAMPED =
    "flex:0 0 auto;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;"
    + "overflow:hidden;line-height:1.35;height:36px;white-space:pre-wrap;word-break:break-word";
  // The whole message, in the shape `.msg-list` already uses to scroll inside
  // the island. The card has been sized to hold this exactly — by the same
  // measurement, in `island.bodyOverflow` — so the body takes the room the text
  // needs and no more, up to `room`, which is what is left for it once the card
  // has stopped growing at `MESSAGE_EXPANDED_CAP`. Said as a height rather than
  // left to flex, so that nothing of the message moves while the card grows for
  // the emoji. The floor is the two lines the card has always kept, so one line
  // draws the card it draws with the preference off.
  const full = (room: number) =>
    `flex:0 0 auto;min-height:${MESSAGE_BODY_TWO_LINES}px;max-height:${room}px;overflow-y:auto;line-height:1.35;`
    + "white-space:pre-wrap;word-break:break-word;"
    + "scrollbar-width:thin;scrollbar-color:rgba(255,255,255,0.18) transparent";
  const body = h("div", { class: "sub msg-words glow-ink", style: CLAMPED });
  // A photo's caption at rest: up to two lines, and only as tall as it is —
  // the card was grown by its measured height, not by a fixed two lines.
  const CLAMPED_CAPTION =
    "flex:0 0 auto;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;"
    + `overflow:hidden;line-height:1.35;max-height:${MESSAGE_BODY_TWO_LINES}px;`
    + "white-space:pre-wrap;word-break:break-word";

  // ── A received voice message ──────────────────────────────────────────────
  //
  // Takes the body's place: the player held still in a row of its own, and
  // what was said under it in a box that scrolls — so a long transcript is
  // read by scrolling rather than by pushing the player and the reply bar
  // off the card. The Now Playing card's controls, at card-row size.
  const voiceBack = h("button", { class: "np-btn vn-skip" });
  const voiceFwd = h("button", { class: "np-btn vn-skip" });
  const voicePlay = h("button", { class: "vn-play" });
  const voiceFill = h("div", { class: "np-fill" });
  const voiceThumb = h("div", { class: "vn-thumb" });
  const voiceBar = h("div", { class: "np-bar vn-bar" }, voiceFill, voiceThumb);
  const voiceNow = h("span", { class: "vn-time" });
  const voiceLabel = h("span", { class: "vn-label" });
  const voiceTotal = h("span", { class: "vn-time" });
  const voiceTimes = h("div", { class: "vn-times" }, voiceNow, voiceLabel, voiceTotal);
  const voiceTrack = h("div", { class: "vn-track" }, voiceBar, voiceTimes);
  const voicePlayer = h("div", {
    class: "vn-player", style: `height:${VOICE_PLAYER_HEIGHT}px`,
  }, voiceBack, voicePlay, voiceFwd, voiceTrack);
  const transcript = h("div", { class: "sub vn-transcript msg-words" });
  const voice = h("div", {
    class: "vn glow-ink", style: `display:none;gap:${VOICE_GAP}px`,
  }, voicePlayer, transcript);

  /** The way back from a transcript that could not be written. */
  const voiceAgain = h("button", { class: "vn-again", text: t("Try again") });
  voiceAgain.addEventListener("click", () => {
    const message = current();
    if (message) VoiceText.retry(message);
  });

  /** The clip on the card, by its storage id. */
  let voiceId: string | null = null;
  /** Where the clip comes from: Ato's storage, or a file on a Mattermost post. */
  let voiceSource: MessageSource = "ato";
  /** Ato's own measure, until the clip itself is here. */
  let voiceDuration = 0;
  /** Where the thumb is while being dragged, as a fraction of the clip. */
  let scrubbing: number | null = null;
  /** Whether listening was holding the card at the last sync. */
  let wasListening = false;

  voicePlay.addEventListener("click", () => {
    if (voiceId) VoicePlayer.toggle(voiceId, voiceSource);
  });
  voiceBack.addEventListener("click", () => {
    if (voiceId) VoicePlayer.skip(voiceId, -State.settings.skipBackSeconds, voiceSource);
  });
  voiceFwd.addEventListener("click", () => {
    if (voiceId) VoicePlayer.skip(voiceId, State.settings.skipForwardSeconds, voiceSource);
  });

  function fractionAt(event: PointerEvent): number {
    const box = voiceBar.getBoundingClientRect();
    if (box.width <= 0) return 0;
    return Math.min(Math.max((event.clientX - box.left) / box.width, 0), 1);
  }
  // Dragging the bar: the thumb follows the pointer and the clip is told
  // where to go on release — the Now Playing card's scrubber.
  voiceBar.addEventListener("pointerdown", (event) => {
    try {
      voiceBar.setPointerCapture(event.pointerId);
    } catch {
      /* not capturable — dragging still works while the pointer is over it */
    }
    scrubbing = fractionAt(event);
    paintVoiceClock();
  });
  voiceBar.addEventListener("pointermove", (event) => {
    if (scrubbing == null) return;
    scrubbing = fractionAt(event);
    paintVoiceClock();
  });
  const releaseBar = (event: PointerEvent) => {
    if (scrubbing == null || !voiceId) return;
    VoicePlayer.seek(voiceId, fractionAt(event), voiceSource);
    // A clip still loading takes the position when it arrives; until then
    // the thumb stays where it was let go.
    if (VoicePlayer.loaded(voiceId)) scrubbing = null;
    paintVoiceClock();
  };
  voiceBar.addEventListener("pointerup", releaseBar);
  voiceBar.addEventListener("pointercancel", releaseBar);

  function voiceLength(): number {
    if (voiceId && VoicePlayer.loaded(voiceId)) {
      const own = VoicePlayer.length();
      if (Number.isFinite(own) && own > 0) return own;
    }
    return voiceDuration;
  }

  /** The bar and the left-hand time: the only things a frame can move. */
  function paintVoiceClock() {
    if (!voiceId) return;
    const total = voiceLength();
    const at = VoicePlayer.loaded(voiceId) ? VoicePlayer.position() : 0;
    const fraction = scrubbing ?? (total > 0 ? Math.min(Math.max(at / total, 0), 1) : 0);
    voiceFill.style.width = `${fraction * 100}%`;
    voiceThumb.style.left = `${fraction * 100}%`;
    voiceThumb.style.opacity = VoicePlayer.loaded(voiceId) || scrubbing != null ? "1" : "0";
    voiceNow.textContent = clock(scrubbing != null ? scrubbing * total : at);
    voiceTotal.textContent = total > 0 ? clock(total) : "–:––";
  }

  /** What the box under the player says at the moment, so it is only redrawn
   *  when that changes: a redraw takes a selection, and the scroll, with it. */
  let transcriptShown = "";

  /** Always something to read: the words, that they are coming, that there
   *  are none, or a way to ask again. */
  function paintTranscript(audio: AtoAudio) {
    const line = transcriptLine(audio.transcriptStatus);
    const said =
      line === "words" ? audio.transcript ?? ""
      : line === "noSpeech" ? t("Nothing is said in this audio")
      : line === "retry" ? t("Couldn't transcribe it just now.")
      : t("Transcribing…");
    const shown = `${audio.attachmentId}|${line}|${said}`;
    if (shown === transcriptShown) return;
    transcriptShown = shown;
    transcript.classList.toggle("quiet", line !== "words");
    transcript.replaceChildren(said);
    if (line === "retry") transcript.append(" ", voiceAgain);
    transcript.scrollTop = 0;
  }

  function syncVoice(message: InboxMessage, problem: string | null, room: number): boolean {
    const audio = message.audio;
    if (!audio || problem) {
      voice.style.display = "none";
      voiceId = null;
      return false;
    }
    voice.style.display = "flex";
    if (voiceId !== audio.storageFileId) scrubbing = null;
    voiceId = audio.storageFileId;
    voiceSource = message.source;
    voiceDuration = audio.durationSeconds ?? 0;

    // All of what was said, whatever the preference says about long messages:
    // the card grows for it as far as the island allows, past which it
    // scrolls under the player.
    voice.style.flex = "0 0 auto";
    voice.style.maxHeight = `${room}px`;
    transcript.style.flex = "0 1 auto";
    transcript.style.minHeight = `${MESSAGE_BODY_TWO_LINES}px`;

    const isPlaying = VoicePlayer.playing(voiceId);
    const isLoading = VoicePlayer.loading(voiceId);
    clear(voicePlay);
    voicePlay.append(isLoading
      ? h("i", { class: "vn-spinner" })
      : svg(isPlaying ? ICONS.pause : ICONS.play, 14));
    voicePlay.classList.toggle("on", isPlaying);
    voicePlay.title = isPlaying ? t("Pause") : t("Play");

    const back = State.settings.skipBackSeconds;
    const fwd = State.settings.skipForwardSeconds;
    clear(voiceBack);
    voiceBack.append(skipIcon(back, false, 16));
    voiceBack.title = `Back ${back}s`;
    clear(voiceFwd);
    voiceFwd.append(skipIcon(fwd, true, 16));
    voiceFwd.title = `Forward ${fwd}s`;

    const broken = VoicePlayer.failed(voiceId);
    voiceLabel.classList.toggle("bad", broken);
    voiceLabel.textContent = broken ? t("Couldn't load the audio") : t("Voice message");

    copyable(voiceTimes);
    paintTranscript(audio);
    paintVoiceClock();
    return true;
  }

  // ── A received photo ──────────────────────────────────────────────────────
  //
  // Takes the body's place, at the size `island.bodyOverflow` grew the card
  // by: the photo, and what was written with it under it. A click opens the
  // original in the system's viewer — `InboxPhotoView` on the Mac. The frame
  // spans the card's whole width, so its edges line up with the caption and
  // the reply bar; a narrower photo sits in the middle over a blurred copy.
  const photoImg = h("img", { class: "ph-img", alt: "", draggable: "false" }) as HTMLImageElement;
  // What fills the frame either side of a photo narrower than the card: the
  // photo itself, or the server's thumbnail until it is here, blurred.
  const photoBack = h("img", { class: "ph-back", alt: "", draggable: "false" }) as HTMLImageElement;
  const photoNote = h("div", { class: "ph-note" });
  const photoSpin = h("i", { class: "vn-spinner ph-spin" });
  const photoZoom = h("span", { class: "ph-badge ph-zoom", title: t("See it full size") });
  const photoMore = h("span", { class: "ph-badge ph-more" });
  const photoFoot = h("div", { class: "ph-foot" });
  const photoFrame = h("button", { class: "ph-frame", title: t("Click to see it full size") },
                       photoBack, photoImg, photoNote, photoSpin, photoZoom, photoMore, photoFoot);
  const photoCaption = h("div", { class: "sub ph-caption msg-words glow-ink" });
  const photoBox = h("div", {
    class: "ph", style: `display:none;gap:${PHOTO_CAPTION_GAP}px`,
  }, photoFrame, photoCaption);

  /** The photo on the card, so a click and a broken image know which. */
  let shownPhoto: InboxMessage["photo"] = null;

  // A click on the photo copies the message when there is something to copy,
  // and seeing it whole moves to the enlarge mark in its corner — the Mac's
  // `InboxPhotoView` with `onCopy`. With nothing to copy it opens, as before.
  photoFrame.addEventListener("click", (event) => {
    if (!shownPhoto) return;
    const onMark = (event.target as Element | null)?.closest(".ph-zoom") != null;
    if (copyOnClick && !onMark) copyCurrent();
    else InboxPhoto.open(shownPhoto);
  });
  photoImg.addEventListener("error", () => {
    if (shownPhoto && photoImg.getAttribute("src")) InboxPhoto.markBroken(shownPhoto.fileId);
  });

  function syncPhoto(message: InboxMessage, problem: string | null, room: number): boolean {
    const photo = message.photo ?? null;
    shownPhoto = photo;
    if (!photo) {
      photoBox.style.display = "none";
      return false;
    }
    photoBox.style.display = "flex";
    const width = photoColumnWidth(State.settings.hideCharacters);
    const size = photoDisplaySize(photo.pixelWidth, photo.pixelHeight, width);
    photoFrame.style.width = `${width}px`;
    photoFrame.style.height = `${size.h}px`;
    photoImg.style.width = `${size.w}px`;
    photoImg.style.height = `${size.h}px`;

    const url = InboxPhoto.url(photo.fileId);
    if (url) {
      if (photoImg.getAttribute("src") !== url) photoImg.src = url;
      photoImg.style.display = "";
    } else {
      photoImg.removeAttribute("src");
      photoImg.style.display = "none";
    }
    const mini = photo.miniPreview ? `data:image/jpeg;base64,${photo.miniPreview}` : null;
    // Behind a photo that fills the width there is nothing to fill.
    const back = url ? (size.w < width ? InboxPhoto.stillUrl(photo.fileId) : null) : mini;
    if (back) {
      if (photoBack.getAttribute("src") !== back) photoBack.src = back;
      photoBack.style.display = "";
      photoBack.classList.toggle("mini", !url);
    } else {
      photoBack.removeAttribute("src");
      photoBack.style.display = "none";
    }

    const broken = InboxPhoto.failed(photo.fileId);
    const placeholder = !url && (broken || !InboxPhoto.canShowInline(photo));
    photoNote.style.display = placeholder ? "" : "none";
    if (placeholder) {
      clear(photoNote);
      photoNote.append(svg(ICONS.photo, 20),
                       h("span", {
                         text: broken ? t("Couldn't load the photo")
                           : copyOnClick ? t("Click to copy") : t("Click to see it full size"),
                       }));
    }
    photoFrame.title = copyOnClick ? t("Click to copy") : t("Click to see it full size");
    // With nothing drawn to copy from, the way to see it whole stays in view.
    photoZoom.classList.toggle("shown", copyOnClick && placeholder);
    photoSpin.style.display = !url && !placeholder ? "" : "none";

    const opening = InboxPhoto.isOpening(photo.fileId);
    photoZoom.classList.toggle("busy", opening);
    clear(photoZoom);
    photoZoom.append(opening ? h("i", { class: "vn-spinner light" }) : svg(ICONS.expand, 10));
    photoMore.style.display = photo.more > 0 ? "" : "none";
    photoMore.textContent = `+${photo.more}`;

    // A failed reply is said over the foot of the photo, so the card does not
    // change height to say it.
    const foot = problem ?? InboxPhoto.openFailure(photo.fileId);
    photoFoot.style.display = foot ? "" : "none";
    photoFoot.textContent = foot ?? "";

    // Two lines at rest, all of it when the card may grow — and then it only
    // scrolls once the card has hit its cap. The photo is never what gives way.
    const whole = State.settings.messageFullBody;
    photoCaption.textContent = photo.caption ?? "";
    if (!photo.caption) photoCaption.setAttribute("style", "display:none");
    else if (!whole) photoCaption.setAttribute("style", CLAMPED_CAPTION);
    else {
      const tall = measureBodyHeight(photo.caption, width);
      const left = Math.max(room - size.h - PHOTO_CAPTION_GAP, Math.min(tall, MESSAGE_BODY_TWO_LINES));
      photoCaption.setAttribute("style", `${full(Math.min(tall, left))};min-height:0`);
    }
    return true;
  }

  // ── The files a message came with ─────────────────────────────────────────
  //
  // What used to be the one line "📎 Sent a file": an icon for what the first
  // file is, its name, its type and size and how many more came with it — and
  // what was written with them under it, two lines at rest. Exactly the
  // heights `island.bodyOverflow` grew the card by. A click copies the files.
  // `InboxFileRow` and `MessageBody.filesNote` on the Mac.
  const fileIconBox = h("span", { class: "fr-icon" });
  const fileNameLine = h("div", { class: "fr-name" });
  const fileDetailLine = h("div", { class: "fr-detail" });
  const fileRow = h("div", {
    class: "fr-row", style: `height:${FILE_ROW_HEIGHT}px`,
  }, fileIconBox, h("div", { class: "fr-text" }, fileNameLine, fileDetailLine));
  const fileCaption = h("div", { class: "sub fr-caption msg-words" });
  const filesBox = h("div", {
    class: "fr glow-ink", style: `display:none;gap:${VOICE_GAP}px`,
  }, fileRow, fileCaption);

  function syncFiles(message: InboxMessage, problem: string | null, room: number): boolean {
    const files = message.files ?? [];
    // A failure is said in the body's place, as for words.
    if (problem || messageMedia(message) !== "files") {
      filesBox.style.display = "none";
      return false;
    }
    filesBox.style.display = "flex";
    const first = files[0] ?? null;
    fileIconBox.replaceChildren(fileIcon(fileSymbol(first)));
    fileNameLine.replaceChildren(middleEllipsis(fileDisplayName(first), "fr-name-text"));
    fileDetailLine.textContent = fileDetail(first, Math.max(0, files.length - 1));
    fileRow.classList.toggle("copyable", copyOnClick);
    if (copyOnClick) fileRow.title = t("Click to copy");
    else fileRow.removeAttribute("title");

    const caption = message.text ?? "";
    fileCaption.textContent = caption;
    fileCaption.setAttribute(
      "style",
      !caption ? "display:none"
        : State.settings.messageFullBody
          ? `${full(Math.max(room - FILE_ROW_HEIGHT - VOICE_GAP, MESSAGE_BODY_TWO_LINES))};min-height:0`
          : CLAMPED_CAPTION,
    );
    return true;
  }

  // ── Click to copy ─────────────────────────────────────────────────────────
  //
  // A click on the message's photo, its files' row or its voice message's
  // labels copies it: "clicou, copiou". Not while the body is saying what went
  // wrong, which is not the message. The Mac's `copiesOnClick`. The words are
  // not in it: they are selected like text anywhere (`.msg-words`), so any
  // part of them can be copied.

  /** Whether a click on the message copies it, as of the last sync. */
  let copyOnClick = false;

  function copyCurrent() {
    const message = current();
    if (message && copyOnClick) MessageCopy.copy(message);
  }

  /** Marks `el` as a place a click copies — or not — and says so on hover. */
  function copyable(el: HTMLElement) {
    el.classList.toggle("copyable", copyOnClick);
    if (copyOnClick) el.title = t("Click to copy");
    else el.removeAttribute("title");
  }

  fileRow.addEventListener("click", copyCurrent);
  voiceTimes.addEventListener("click", copyCurrent);
  // The island only takes the keyboard when something in it asks, so a press
  // on the words asks — otherwise Ctrl+C would go to the app behind and the
  // selection could not be copied. It is given back when the island folds,
  // as the Mac's panel stays key until then.
  for (const words of [body, photoCaption, fileCaption, transcript]) {
    words.addEventListener("mousedown", () => void actions.focusField(true));
  }

  const input = h("input", {
    type: "text",
    class: "chat-input",
    placeholder: t("Reply…"),
    spellcheck: "false",
    autocomplete: "off",
  }) as HTMLInputElement;
  // The only thing on the row that ends the message: beside the bar rather than
  // in it, on the same axis as the chevron under it.
  const send = h("button", {
    class: "send-btn plane", title: t("Send"), "aria-label": t("Send"),
  }, svg(ICONS.plane, PLANE_SIZE));
  const arrow = new SendArrow(send, "plane");
  // Inside the bar, one at either end of the field: both are "something other
  // than words", and both go away together for a source that cannot carry one.
  const clip = h("button", {
    class: "clip-btn", title: t("Attach files"), "aria-label": t("Attach files"),
  }, svg(ICONS.paperclip, 14));
  const mic = h("button", { class: "clip-btn mic-btn" });
  // What the bar shows instead of the field while recording. Nothing is staged
  // yet, so there is no row to grow into.
  const micTime = h("span", { class: "mic-time", text: "0:00" });
  const scrap = h("button", {
    class: "clip-btn", title: t("Discard recording"), "aria-label": t("Discard recording"),
  }, svg(ICONS.xmark, 11));
  const micRow = h("div", { class: "mic-row" },
                   h("i", { class: "mic-level" }), micTime, scrap);
  // What the whole bar says once it went, or did not.
  const field = new SendField(h("div", { class: "reply-in" }, clip, input, micRow, mic));
  const bar = h("div", { class: "chat-bar reply-bar" }, field.el);

  mic.addEventListener("click", () => {
    if (VoiceNote.isRecording()) {
      void VoiceNote.stop().then(() => actions.setPinned(false));
      return;
    }
    // Pinned the way the field pins on focus, and for the same reason: a
    // click is not a focus, so without this the card folds away mid-sentence.
    actions.setPinned(true);
    void VoiceNote.start();
  });
  scrap.addEventListener("click", () => {
    VoiceNote.cancel();
    actions.setPinned(false);
  });
  const row = h("div", { class: "actions reply-row", style: "flex:0 0 auto" }, bar, send);
  const tray = buildEmojiTray({
    insert: insertEmoji,
    toggle: toggleEmojis,
    wantKeyboard: () => void actions.focusField(true),
  });

  // Only shown once something is staged, so a text-only reply is the card at
  // its plain height.
  const chips = h("div", { class: "chip-row", style: "flex:0 0 auto;display:none" });
  const notice = h("div", { class: "chip-notice", style: "flex:0 0 auto;display:none" });

  // The pop-up is tinted by whoever wrote; Home draws its own background, like
  // every other thing Home can hold.
  const rows = stack(116, 16, who, body, voice, photoBox, filesBox, chips, notice, row, tray.el);
  const cardEl = card(home ? null : "indigo", rows);
  const el = h("div", { class: "view" }, cardEl);

  // ── Where copying stands, beside what was clicked ─────────────────────────
  //
  // "✓ Copied" at the right of the words, the photo or the voice message's
  // transcript for a moment after a copy, and a spinner while the photo or
  // the audio is still coming — `CopyStatusBadge` on the Mac. One badge for
  // the card, laid over it where the thing clicked is.
  const statusSpin = h("i", { class: "vn-spinner light cs-spin" });
  const statusCheck = h("span", { class: "cs-check" }, svg(ICONS.check, 10, { stroke: 2.8 }));
  const statusText = h("span", { class: "cs-text" });
  const copyStatus = h("div", { class: "copy-status" }, statusSpin, statusCheck, statusText);
  cardEl.append(copyStatus);

  /** Between the end of the words and the badge — `CopyStatusBadge.gap`. */
  const STATUS_GAP = 8;

  /**
   * Puts the badge over `target`'s top right corner, `inset` in from it and
   * `lift` up — half of what the badge is taller than a line of text, so
   * beside words it sits level with the first line. Null puts it away.
   *
   * With `words`, the badge goes right after them instead when they are one
   * line with room left on it — next to "Oi" rather than across the card from
   * it — the Mac's `copyStatus(_:beside:lift:)`.
   */
  function placeCopyStatus(message: InboxMessage, target: HTMLElement | null, inset: number, lift: number,
                           words = false) {
    const busy = MessageCopy.copying(message.id);
    const done = !busy && MessageCopy.copied(message.id);
    const on = target != null && (busy || done);
    copyStatus.classList.toggle("on", on);
    photoZoom.classList.toggle("hold", on && target === photoFrame);
    if (!on || !target) return;
    copyStatus.classList.toggle("busy", busy);
    statusText.textContent = t("Copied");
    const frame = cardEl.getBoundingClientRect();
    const box = target.getBoundingClientRect();
    copyStatus.style.top = `${box.top - frame.top - cardEl.clientTop + inset - lift}px`;
    const end = words ? oneLineEnd(target) : null;
    if (end != null && end + STATUS_GAP + copyStatus.offsetWidth <= box.right) {
      copyStatus.style.left = `${end + STATUS_GAP - frame.left - cardEl.clientLeft}px`;
      copyStatus.style.right = "";
      copyStatus.style.transformOrigin = "left center";
    } else {
      copyStatus.style.left = "";
      copyStatus.style.right = `${frame.right - box.right - cardEl.clientLeft + inset}px`;
      copyStatus.style.transformOrigin = "";
    }
  }

  /** Where `el`'s words end on screen, when they are a single line; null otherwise. */
  function oneLineEnd(el: HTMLElement): number | null {
    const text = el.textContent ?? "";
    if (!text || /\n/.test(text)) return null;
    const range = document.createRange();
    range.selectNodeContents(el);
    const lines = new Set([...range.getClientRects()].map((r) => Math.round(r.top)));
    if (lines.size !== 1) return null;
    return Math.ceil(range.getBoundingClientRect().right);
  }

  /** The id the fields were last reset for, so typing survives a re-sync. */
  let shownId: string | null = null;
  /** The message whose reply is on its way. */
  let sendingId: string | null = null;
  let error: string | null = null;

  function current(): InboxMessage | null {
    return home ? State.homeMessage : State.activeMessage;
  }

  /**
   * Done with `message`: mark it read and show the next one, or go home.
   *
   * Handed the message rather than reading the card again. A reply takes a
   * moment to go, and in that moment another can take the card — one that
   * arrives while the field is disabled, or Home's newest from the same
   * source — and reading it then marked that one read and left the one
   * answered unread. The Mac marks the message it replied to
   * (`MessageInbox.reply(to:)`).
   *
   * `reply` is how it was answered from here, when it was: a card that has
   * said its reply went closes, where one waved away goes Home; and one the
   * user closed in the meantime moves nothing.
   */
  function dismiss(message: InboxMessage | null, reply: "seen" | "gone" | null = null) {
    VoicePlayer.stop();
    VoiceNote.cancel();
    VoiceNote.releaseClips();
    ReplyAttachments.clear();
    if (!message || message.id === shownId) State.replyEmojisOpen = false;
    if (message) State.dismissMessage(message.id);
    // Unless another message has taken the card, and these are words for it.
    if (!reply || !message || message.id === shownId) {
      input.value = "";
      error = null;
    }
    // Home stays. Taking the tab away after a reply would undo the whole reason
    // Home holds the last message in the first place.
    if (home) return;

    // Where this goes next is the card's to say only while it is still the
    // card on screen. A reply takes a moment to go, and in that moment the user
    // may have gone somewhere else — a tab, ChatGPT, the site — and whatever
    // they went to stays: the Mac's `.islandCollapse` is refused the same way
    // while a screen holds the island. The bookkeeping above, and the list's
    // below, happen either way.
    const onScreen = reply !== "gone" && State.mode === "expanded" && State.view === "message";
    /** The card has something else to show: the light goes out over that. */
    const handOn = () => {
      State.answering = null;
      SendGlow.handOn();
    };
    /** Nothing else to show here. */
    const finish = () => {
      if (reply) {
        SendGlow.release();
        actions.collapse();
      } else actions.setView(State.defaultView());
    };

    // Answered from a list: that list owns where this goes next. Falling
    // through would hand on to whatever else is unread, which for someone
    // working through Ato means a Mattermost card out of nowhere.
    const source = State.listSource;
    if (source) {
      input.blur();
      // "all" is the Notifications queue: it owns both services, so what
      // decides whether to go back to it is everything still unanswered.
      const left = source === "all" ? State.unreadAllList() : State.unreadList(source);
      if (left.length > 0) {
        if (onScreen) {
          handOn();
          actions.setView("messages");
        }
      } else {
        State.closeMessageList();
        if (onScreen) finish();
      }
      return;
    }

    const more = State.unreadMessages.length > 0;
    // Keep the cursor — and with it the pin — only while there is another card
    // to answer here. Letting go anywhere else would leave the island pinned
    // open on a field nobody can see.
    if (!more || !onScreen) input.blur();
    if (!onScreen) return;
    if (!more) return finish();
    handOn();
    actions.setView("message");
  }

  /** Whose message it is was clicked: their conversation, in the app it is in. */
  function openCurrent() {
    const message = current();
    if (!message || !canOpen(message)) return;
    void Bridge.openConversation(message);
    // Home stays, with the message still to be answered; the notification has
    // been taken where it is answered.
    if (!home) dismiss(message);
  }

  // ── Emoji ─────────────────────────────────────────────────────────────────

  /** Whether the cursor is on this card: looking for an emoji is still writing the reply. */
  const writing = (at: Element | EventTarget | null = document.activeElement): boolean =>
    at === input || at === tray.search;

  /** Puts one in the reply where the cursor is, or was. */
  function insertEmoji(character: string) {
    if (!current()?.conversationId || input.disabled) return;
    if (document.activeElement === input) {
      // The way a keystroke arrives: it takes the place of a selection, and
      // Ctrl+Z takes it back.
      document.execCommand("insertText", false, character);
      return;
    }
    const at = input.selectionEnd ?? input.value.length;
    input.setRangeText(character, at, at, "end");
    typed();
    // Picked from a search, the next one may be too.
    if (document.activeElement !== tray.search) backToReply();
  }

  /** The search takes the cursor when the tray opens, and the reply gets it
   *  back, where it was, when it closes. */
  function toggleEmojis() {
    if (input.disabled) return;
    const opening = !State.replyEmojisOpen;
    State.replyEmojisOpen = opening;
    void actions.focusField(true);
    if (opening) {
      tray.sync(true);
      tray.focusSearch();
    } else {
      backToReply();
      tray.sync(false);
    }
    State.notify();
  }

  function backToReply() {
    if (VoiceNote.isRecording()) return;
    void actions.focusField(true);
    input.focus({ preventScroll: true });
  }

  /** What is being written is worth more than what is being said over it. */
  function typed() {
    SendGlow.typed(shownId, input.value);
    paintSend();
  }

  /** Blue once there is something to send: words or files, not necessarily both. */
  function paintSend() {
    const ready = input.value.trim() !== "" || State.replyAttachments.length > 0;
    const busy = sendingId != null && sendingId === shownId;
    const closing = SendGlow.isClosing(shownId);
    send.classList.toggle("ready", ready);
    send.disabled = !ready || busy || closing;
    send.style.opacity = busy && !closing ? "0.4" : "";
  }

  async function submit() {
    const message = current();
    const text = input.value.trim();
    const attachments = State.replyAttachments;
    // Words or files; neither alone is required, but one of them is.
    if (!message || (!text && attachments.length === 0)) return;
    if (sendingId === message.id || SendGlow.isClosing(message.id)) return;
    if (!message.conversationId) {
      error = t("There is nowhere to reply to this one.");
      State.notify();
      return;
    }
    const { id } = message;
    const name = senderName(message);
    const typing = writing();
    sendingId = id;
    error = null;
    State.replyEmojisOpen = false;
    SendGlow.begin(id, !home, send);
    // Read or not, it is this card's until the card has said how it went.
    if (!home) State.answering = id;
    State.notify();
    let problem: string | null = null;
    try {
      await replyToMessage(message, text, ReplyAttachments.paths(attachments));
    } catch (err) {
      problem = String(err).replace(/^Error:\s*/, "");
    }
    if (sendingId === id) sendingId = null;

    if (problem != null) {
      // The card says what went wrong and keeps what was typed: a reply that
      // vanished with the error would have to be written twice.
      State.answering = null;
      // Whatever arrived meanwhile waits its turn: these words are for this one.
      if (!home && isOpen()) State.activeMessageId = id;
      if (shownId === id) error = problem;
      SendGlow.failed(id, name);
      State.notify();
      // The field gave the cursor up while it sent. It comes back, to try again.
      if (typing && isOpen() && current()?.id === id) {
        refocus();
      } else letGo(typing);
      return;
    }

    SendGlow.sent(id, name, !home);
    // Home stays where it is, and says so over what comes next.
    if (home) {
      dismiss(message, "seen");
      letGo(typing);
      State.notify();
      return;
    }
    State.notify();
    // Long enough to be read, then the card goes. The clips and the chips go
    // in `dismiss()`.
    const ours = await SendGlow.held(id) && State.view === "message";
    dismiss(message, ours ? "seen" : "gone");
    // Another card to answer here keeps the cursor, as ever.
    if (typing && isOpen() && ours && current() != null) {
      refocus();
    } else letGo(typing);
  }

  /** The field again, at once: it is only enabled with the next frame. */
  function refocus() {
    void actions.focusField(true);
    input.disabled = false;
    input.focus({ preventScroll: true });
  }

  /** Whether this card is the one on screen. */
  const isOpen = () => State.mode === "expanded" && State.view === (home ? "overview" : "message");

  /**
   * Gives back the keyboard and the pin the field had when it was sent from.
   * A field disabled under the cursor loses it without saying so, and the
   * island would stay pinned open on a field nobody is in.
   */
  function letGo(had: boolean) {
    if (!had || writing()) return;
    actions.setPinned(false);
    void actions.focusField(false);
  }

  /** What an empty card says — named by its source when Home has one. */
  function emptyLine(): string {
    if (!home) return t("Nothing waiting.");
    const source = homeSource(State.settings.homeContent, State.lastSource);
    if (source === "ato") return t("Nothing from Ato yet.");
    if (source === "mattermost") return t("Nothing from Mattermost yet.");
    if (source === "whatsapp") return t("Nothing from WhatsApp yet.");
    return t("No messages yet.");
  }

  send.addEventListener("click", () => void submit());
  clip.addEventListener("click", () => void ReplyAttachments.pickFiles());

  // Tauri intercepts OS *drops* before the webview sees them, but not pastes —
  // so this is the one route a pasted screenshot can take. Plain text is left
  // alone and still reaches the field.
  input.addEventListener("paste", (e) => {
    const files = (e as ClipboardEvent).clipboardData?.files;
    if (!files || files.length === 0) return;
    if (!ReplyAttachments.replyIsCatching()) return;
    e.preventDefault();
    void ReplyAttachments.attachClipboardFiles(files);
  });

  input.addEventListener("keydown", (e) => {
    if (e.key === "Enter") {
      e.preventDefault();
      void submit();
    } else if (e.key === "Escape") {
      e.preventDefault();
      // One thing at a time: the emoji first, then the card.
      if (State.replyEmojisOpen) toggleEmojis();
      else {
        input.blur();
        if (!home) dismiss(current());
      }
    }
    // The island closes on Escape too; handling it here means it closes once.
    e.stopPropagation();
  });

  input.addEventListener("input", typed);

  // Clicking into the field is a request for the keyboard, and the window has to
  // be allowed to take it before the keystrokes can land — the island is created
  // non-activating precisely so a card arriving never does this on its own.
  // `mousedown` rather than `focus`: it runs before the field takes the caret.
  // Anywhere on the bar that is not a button of its own is the field.
  bar.addEventListener("mousedown", (e) => {
    if ((e.target as Element).closest("button")) return;
    void actions.focusField(true);
    if (e.target === input) return;
    e.preventDefault();
    input.focus({ preventScroll: true });
  });
  for (const mine of [input, tray.search]) {
    mine.addEventListener("focus", () => {
      actions.setPinned(true);
      paintFocus();
    });
    // Letting go of the caret is not yet letting go of the keyboard: the island
    // waits out the press that took it, and keeps the keyboard if that press
    // brought up ChatGPT, the site or the chat (`letFieldGo`). From the reply to
    // the search and back, nothing is let go of at all.
    mine.addEventListener("blur", (e) => {
      paintFocus(e.relatedTarget);
      if (writing(e.relatedTarget)) return;
      actions.setPinned(false);
      void actions.focusField(false);
    });
  }

  /** `at` is where the cursor is going, while it is on its way. */
  function paintFocus(at: Element | EventTarget | null = document.activeElement) {
    bar.classList.toggle("focused", at === input);
  }

  return {
    el,
    sync() {
      const message = current();
      field.sync(message?.id);
      arrow.sync(message?.id);
      if (!message) {
        copyOnClick = false;
        copyStatus.classList.remove("on");
        nothing.textContent = emptyLine();
        who.replaceChildren(nothing);
        body.textContent = "";
        voice.style.display = "none";
        voiceId = null;
        photoBox.style.display = "none";
        shownPhoto = null;
        filesBox.style.display = "none";
        row.style.display = "none";
        tray.el.style.display = "none";
        rows.classList.remove("reply-stack");
        return;
      }
      row.style.display = "";
      rows.classList.add("reply-stack");

      if (message.id !== shownId) {
        // The clip belonged to the last card: nothing should go on playing
        // under someone else's message.
        if (shownId != null && voiceId && VoicePlayer.loaded(voiceId)) VoicePlayer.stop();
        shownId = message.id;
        input.value = "";
        error = null;
        State.replyEmojisOpen = false;
      }

      if (!home) cardEl.style.setProperty("--wash", `${SOURCE_COLOR[message.source]}8c`);

      const others = State.unreadMessages.filter((m) => m.id !== message.id).length;
      const age = messageAgo(message.timestampMs);
      origin.sync(message);
      aside.textContent = others > 0 ? `${others} more waiting · ${age}` : age;
      if (origin.el.parentElement !== who) who.replaceChildren(origin.el, aside);

      // A copy that failed says so where a failed reply does, for the same
      // reason: there is no room for a row of its own.
      // Not while the field is saying that it did not go: why comes after.
      const problem = (SendGlow.covering(message.id) ? null : error) ?? MessageCopy.failureFor(message.id);
      copyOnClick = problem == null && MessageCopy.canCopy(message);
      const canReply = message.conversationId != null;
      const emojis = State.replyEmojisOpen;
      // What the message may take of a card that has grown as far as it goes.
      const room = MESSAGE_EXPANDED_CAP + MESSAGE_BODY_TWO_LINES
        - messageCardHeight(State.replyAttachments.length, State.replyNotice != null,
                            emojiTrayHeight(canReply, emojis));
      body.setAttribute("style", State.settings.messageFullBody ? full(room) : CLAMPED);
      body.textContent = problem ?? message.body;
      body.style.color = problem ? "var(--red-text)" : "";
      // A failed reply still takes the whole body, voice message or not: what
      // went wrong matters more than the message being answered. A photo is
      // the exception — the card is as tall as it is, so it stays and the
      // failure is said over its foot.
      const isVoice = syncVoice(message, problem, room);
      const isPhoto = !isVoice && syncPhoto(message, problem, room);
      // Always asked, so a row that a later voice message or photo replaces goes.
      const isFiles = syncFiles(message, problem, room);
      if (isVoice || isPhoto || isFiles) body.style.display = "none";
      if (problem) placeCopyStatus(message, null, 0, 0);
      else if (isPhoto) placeCopyStatus(message, photoFrame, 6, 0);
      else if (isFiles) placeCopyStatus(message, fileRow, 4, 0);
      // Beside a transcript only once there is one: "Transcribing…" is not
      // what was copied.
      else placeCopyStatus(message, isVoice ? transcript : body, 0, 2,
                           !isVoice || message.audio?.transcriptStatus === "ready");

      // Listening holds the card the way the field having the cursor does —
      // and keeps a new message from taking the card out from under it.
      // Only the view on screen decides: both cards are built and synced.
      if (State.view === (home ? "overview" : "message")) {
        const listening = VoicePlayer.busy();
        if (listening !== wasListening) {
          wasListening = listening;
          actions.setPinned(listening || writing());
        }
      }

      const sending = sendingId === message.id;
      input.disabled = sending || SendGlow.isClosing(message.id);
      input.placeholder = !canReply
        ? t("No reply channel")
        : sending
          ? t("Sending…")
          : t("Reply to %@…", senderName(message));
      paintSend();

      // Only the card on screen has an open tray; folding takes it with it.
      if (isOpen()) EmojiLibrary.load();
      tray.el.style.display = canReply ? "" : "none";
      tray.sync(emojis && canReply && isOpen(), State.mode !== "expanded");

      // Nothing for a source that cannot carry a file: a button that always
      // fails is worse than no button. Hiding rather than disabling, for the
      // microphone too — a webview with no capture at all offers nothing.
      const catching = ReplyAttachments.replyIsCatching();
      clip.style.display = catching ? "" : "none";
      input.classList.toggle("alone", !catching);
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

      // A file hovering over an open reply says so here, rather than by
      // morphing Mochi into a bin and taking the card away.
      bar.classList.toggle("drop-target", State.replyDragOver);

      const staged = State.replyAttachments;
      chips.style.display = staged.length > 0 ? "" : "none";
      clear(chips);
      for (const attachment of staged) {
        const strip = h("button", {
          class: "chip-x", title: `Remove ${attachment.name}`,
        }, svg(ICONS.xmark, 8));
        strip.addEventListener("click", () => ReplyAttachments.remove(attachment.id));
        // The dot conveys nothing on every other chip. On a clip recorded
        // here it is the control — same 7 px slot, so a voice note joining a
        // row of files does not reflow it.
        const playable = VoiceNote.canPlay(attachment.path);
        let head: HTMLElement;
        if (playable) {
          const isPlaying = VoiceNote.playingPath() === attachment.path;
          head = h("button", { class: "chip-play", title: isPlaying ? t("Pause") : t("Play") },
                   svg(isPlaying ? ICONS.pause : ICONS.play, 8));
          head.addEventListener("click", () => VoiceNote.toggle(attachment.path));
        } else {
          head = h("span", { class: "chip-dot", "data-kind": attachment.kind });
        }
        chips.append(h("div", { class: "chip att-chip" },
          head,
          h("span", { class: "att-name", text: attachment.name }),
          h("span", { class: "att-size", text: sizeLabel(attachment.byteCount) }),
          strip));
      }

      notice.style.display = State.replyNotice ? "" : "none";
      notice.textContent = State.replyNotice ?? "";
    },
    focus() {
      input.focus();
      input.select();
    },
    tick() {
      if (voiceId && VoicePlayer.playing(voiceId)) paintVoiceClock();
    },
  };
}

/** `m:ss`. */
function clock(seconds: number): string {
  const total = Number.isFinite(seconds) && seconds > 0 ? Math.round(seconds) : 0;
  return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, "0")}`;
}
