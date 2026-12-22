// Writing to one person, on the shape of the card a message arrives on — the
// twin of `DirectMessageView` in NotchBuddy/Sources/App/MessageComposeView.swift.
//
// Where somebody on the ring's Mattermost or Ato fan leads, and the "New
// message" list's pick for those two (`writesOnCard`). The rows are the
// message card's (views/message.ts), with its values: who at the top, the
// body, the reply bar with Open beside it, Mochi in the gutter — so a message
// going out reads as the same card as one coming in. The difference is the
// body: here it is the words being written, in a field that grows the card a
// line at a time the way a long message does (`Composer.draftOverflow`, read
// back by the island's `bodyOverflow`), up to the same cap, and scrolls past
// it with a bar that stays drawn.
//
// No back chevron and no Copy, which the incoming card does not have either:
// Escape or the header's X closes it, and the draft goes with it.

import { h, svg, clear, dot, measureBodyHeight } from "./dom";
import { ICONS } from "./icons";
import { btn, card, stack, type ViewActions, type ViewHost } from "./views";
import { State, SOURCE_COLOR, SOURCE_LABEL } from "../core/state";
import { MESSAGE_BODY_TWO_LINES, messageCardHeight } from "../core/layout";
import { sizeLabel } from "../core/attachments";
import { writesOnCard } from "../core/compose";
import { t } from "../core/i18n";
import { Sound } from "../core/sound";
import { Composer } from "../island/composer";
import { SendArrow, SendField, SendGlow } from "../island/sendGlow";
import * as ReplyAttachments from "../island/replyAttachments";
import * as VoiceNote from "../island/voiceNote";

/** Until a card that closed is out of sight. */
const FOLD_MS = 480;

export function buildDirect(actions: ViewActions): ViewHost {
  // ── Who ───────────────────────────────────────────────────────────────────
  const who = h("div", { class: "who-row glow-ink", style: "flex:0 0 auto" });

  // ── What is being written, in the body's place ────────────────────────────
  //
  // The `sub` class is the body's own type, which is what the island's ruler
  // measures with (`measureBodyHeight`), so the card is grown by exactly the
  // lines the field shows.
  const draft = h("textarea", {
    class: "sub direct-draft", rows: "2", spellcheck: "true", autocomplete: "off",
  }) as HTMLTextAreaElement;

  // ── The reply bar, with the field moved up into the body ──────────────────
  const clip = h("button", {
    class: "clip-btn", title: t("Attach files"), style: "flex:0 0 auto",
  }, svg(ICONS.paperclip, 12));
  const mic = h("button", {
    class: "clip-btn mic-btn", title: t("Record a voice message"), style: "flex:0 0 auto",
  }, svg(ICONS.mic, 13));
  // What the bar says where the field was: how the body is sent.
  const hint = h("span", { class: "direct-hint" });
  const micTime = h("span", { class: "mic-time", text: "0:00" });
  const scrap = h("button", { class: "clip-btn", title: t("Discard recording") }, svg(ICONS.xmark, 11));
  const micRow = h("div", { class: "mic-row" }, h("i", { class: "mic-level" }), micTime, scrap);
  const send = h("button", {
    class: "send-btn", title: t("Send"), style: "width:24px;height:24px;flex:0 0 24px",
  }, svg(ICONS.arrowRight, 11));
  // What both say once it went, or did not.
  const field = new SendField(hint);
  const arrow = new SendArrow(send);
  const bar = h("div", { class: "chat-bar", style: "flex:1 1 auto;min-width:0" },
                clip, mic, field.el, micRow, send);
  const openButton = btn(t("Open"), "secondary", () => openConversation());
  const row = h("div", { class: "actions", style: "flex:0 0 auto;align-items:center" }, bar, openButton);

  // Only shown once something is staged, as on the card a reply is written on.
  const chips = h("div", { class: "chip-row", style: "flex:0 0 auto;display:none" });
  const notice = h("div", { class: "chip-notice", style: "flex:0 0 auto;display:none" });

  const cardEl = card("indigo", stack(116, 16, who, draft, chips, notice, row));
  cardEl.classList.add("direct");
  const el = h("div", { class: "view" }, cardEl);

  // ── Behaviour ─────────────────────────────────────────────────────────────

  /** The island builds every view at once: this one is only "open" while it is the view on screen. */
  const isOpen = () => State.mode === "expanded" && State.view === "direct";
  let wasOpen = false;
  let seenOpened = -1;
  /** Who the draft was started for, so somebody else picked on the ring gets a clean one. */
  let draftFor: string | null = null;
  /** The card is folding on what was just sent, which goes with it. */
  let leaving = false;

  function person() {
    const p = Composer.recipient;
    return p && writesOnCard(p.source) ? p : null;
  }

  function canSend(): boolean {
    return draft.value.trim().length > 0 || State.replyAttachments.length > 0;
  }

  /**
   * How far the card was grown past its two lines for the draft: what the
   * draft asked for, up to the cap `messageCardHeight` stops at.
   */
  function grown(): number {
    const files = State.replyAttachments.length;
    const said = State.replyNotice != null;
    return messageCardHeight(files, said, Composer.draftOverflow) - messageCardHeight(files, said, 0);
  }

  /**
   * Lays the field out as tall as the card was grown for it, and tells the
   * island when what is written needs a different height. Measured with the
   * same ruler a long message is, at the field's own width less the bar's
   * room — a line ending in a newline counts, as the caret sits on it.
   */
  function measure() {
    const width = draft.clientWidth;
    if (width > 0) {
      const text = draft.value.endsWith("\n") ? `${draft.value}​` : draft.value;
      const tall = measureBodyHeight(text, width);
      const overflow = Math.max(0, tall - MESSAGE_BODY_TWO_LINES);
      if (overflow !== Composer.draftOverflow) {
        Composer.draftOverflow = overflow;
        State.notify();
      }
    }
    draft.style.height = `${MESSAGE_BODY_TWO_LINES + grown()}px`;
  }

  function leave() {
    draft.blur();
    actions.noteDraft("");
  }

  /** The card went away, by its X, Escape, the timer or another view. */
  function closed() {
    leave();
    void actions.focusField(false);
    draftFor = null;
    seenOpened = -1;
    const wipe = () => {
      draft.value = "";
      Composer.draftOverflow = 0;
    };
    // The words fold with the card they were sent from; one opened again in
    // the meantime starts clean by itself.
    if (leaving) window.setTimeout(() => { if (!isOpen()) wipe(); }, FOLD_MS);
    else wipe();
    leaving = false;
    Composer.cancel();
    VoiceNote.cancel();
    ReplyAttachments.clear();
  }

  async function submit() {
    const text = draft.value.trim();
    const attachments = State.replyAttachments;
    if ((!text && attachments.length === 0) || Composer.isSending) return;
    const to = person();
    if (!to || SendGlow.isClosing(to.id)) return;
    const typing = document.activeElement === draft;
    SendGlow.begin(to.id, true, send);
    if (!(await Composer.send(text, ReplyAttachments.paths(attachments)))) {
      SendGlow.failed(to.id, to.name);
      // The field gave the cursor up while it sent. It comes back, to try again.
      if (typing && isOpen() && person()?.id === to.id) {
        draft.disabled = false;
        draft.focus();
      }
      return;
    }
    SendGlow.sent(to.id, to.name, true);
    Sound.play("finish");
    // Long enough to be read, then the card goes, words and all.
    if (!(await SendGlow.held(to.id)) || !isOpen() || person()?.id !== to.id) return;
    leaving = true;
    ReplyAttachments.clear();
    leave();
    SendGlow.release();
    actions.collapse();
  }

  function openConversation() {
    const url = person()?.externalUrl;
    if (!url) return;
    actions.openUrl(url);
    leave();
    actions.collapse();
  }

  send.addEventListener("click", () => void submit());
  clip.addEventListener("click", () => void ReplyAttachments.pickFiles());
  mic.addEventListener("click", () => {
    if (VoiceNote.isRecording()) {
      void VoiceNote.stop();
      return;
    }
    void VoiceNote.start();
  });
  scrap.addEventListener("click", () => VoiceNote.cancel());
  // A click on the bar is a click toward writing: the caret goes back into the body.
  bar.addEventListener("click", (e) => {
    if (e.target === bar || e.target === hint) draft.focus();
  });

  draft.addEventListener("input", () => {
    measure();
    SendGlow.typed(person()?.id, draft.value);
    // Words hold the card, and nothing else about it does: with none, the
    // pointer that came and went folds it like any other.
    actions.noteDraft(draft.value);
    send.disabled = !canSend() || Composer.isSending;
  });
  // A pasted screenshot: Tauri takes drops before the page sees them, not pastes.
  draft.addEventListener("paste", (e) => {
    const files = (e as ClipboardEvent).clipboardData?.files;
    if (!files || files.length === 0 || !ReplyAttachments.replyIsCatching()) return;
    e.preventDefault();
    void ReplyAttachments.attachClipboardFiles(files);
  });
  // Clicking into the field is a request for the keyboard, and the window has
  // to be allowed to take it before the keystrokes can land.
  draft.addEventListener("mousedown", () => void actions.focusField(true));
  // The bar lights as the reply bar does while its field has the caret. The
  // caret does not hold the card, which has it from the moment it opens.
  draft.addEventListener("focus", () => bar.classList.add("focused"));
  draft.addEventListener("blur", () => {
    bar.classList.remove("focused");
    // The keyboard stays while the card is up: a click on the clip, the mic or
    // Open takes the caret in a page, where on the Mac the field keeps it.
    if (!isOpen()) void actions.focusField(false);
  });
  draft.addEventListener("keydown", (e) => {
    // Return while an accent is being composed belongs to the input method.
    if (e.isComposing) {
      e.stopPropagation();
      return;
    }
    if (e.key === "Enter") {
      if (e.shiftKey) {
        // The field's own new line.
      } else if (e.altKey) {
        e.preventDefault();
        draft.setRangeText("\n", draft.selectionStart, draft.selectionEnd, "end");
        draft.dispatchEvent(new Event("input"));
      } else {
        // Return sends, as in Mattermost.
        e.preventDefault();
        void submit();
      }
    } else if (e.key === "Escape") {
      // The header's X: the card goes, now.
      e.preventDefault();
      leave();
      actions.collapse();
    }
    e.stopPropagation();
  });

  return {
    el,
    focus() {
      draft.focus();
      const end = draft.value.length;
      draft.setSelectionRange(end, end);
    },
    sync() {
      const open = isOpen();
      if (open !== wasOpen) {
        wasOpen = open;
        // Folded away with the card still the island's view. Leaving for
        // another view is the island's to tidy (island.ts, `lastSyncedView`).
        if (!open) closed();
      }
      const p = person();
      field.sync(p?.id);
      arrow.sync(p?.id);
      if (!open || !p) return;

      if (seenOpened !== Composer.opened) {
        seenOpened = Composer.opened;
        if (draftFor !== p.id) {
          // Files and half a sentence meant for the last person must not
          // ride along to this one.
          draftFor = p.id;
          draft.value = "";
          Composer.draftOverflow = 0;
          VoiceNote.cancel();
          ReplyAttachments.clear();
        }
        // What keeps the card up until something is written on it is the
        // island waiting for the pointer (`openFromTab`), not the caret.
        actions.noteDraft(draft.value);
        void actions.focusField(true);
        window.setTimeout(() => { if (isOpen()) draft.focus(); }, 0);
      }

      const accent = SOURCE_COLOR[p.source];
      cardEl.style.setProperty("--wash", `${accent}8c`);

      clear(who);
      // Where the incoming card says when: here, who they are on the service —
      // or, after a send that did not go, why. What was typed stays.
      // Not while the bar is saying that it did not: why comes after.
      const closing = SendGlow.isClosing(p.id);
      const aside = Composer.sendProblem && !SendGlow.covering(p.id)
        ? h("span", {
          class: "direct-problem", title: Composer.sendProblem, text: Composer.sendProblem,
        })
        : h("span", { class: "direct-detail", text: p.detail });
      who.append(
        dot(accent, 8),
        h("span", { class: "n", text: p.name }),
        h("span", { text: t("%@ · direct", SOURCE_LABEL[p.source]) }),
        aside,
      );

      draft.placeholder = t("Message %@…", p.name);
      draft.disabled = Composer.isSending || closing;
      hint.textContent = Composer.isSending ? t("Sending…") : t("Return sends · Shift-Return adds a line");
      send.disabled = !canSend() || Composer.isSending;
      send.style.opacity = Composer.isSending ? "0.4" : "1";
      openButton.style.display = p.externalUrl ? "" : "none";

      // Nothing for a source that cannot carry a file: a button that always
      // fails is worse than no button.
      const catching = ReplyAttachments.replyIsCatching();
      clip.style.display = catching ? "" : "none";
      mic.style.display = catching && VoiceNote.canRecord() ? "" : "none";

      const recording = VoiceNote.isRecording();
      bar.classList.toggle("recording", recording);
      mic.classList.toggle("on", recording);
      mic.title = recording ? t("Stop recording") : t("Record a voice message");
      clear(mic);
      mic.append(svg(recording ? ICONS.stop : ICONS.mic, recording ? 11 : 13));
      if (recording) {
        const total = Math.floor(VoiceNote.elapsed());
        micTime.textContent = `${Math.floor(total / 60)}:${String(total % 60).padStart(2, "0")}`;
      }
      bar.classList.toggle("drop-target", State.replyDragOver);

      const staged = State.replyAttachments;
      chips.style.display = staged.length > 0 ? "" : "none";
      clear(chips);
      for (const attachment of staged) {
        const strip = h("button", { class: "chip-x", title: `Remove ${attachment.name}` }, svg(ICONS.xmark, 8));
        strip.addEventListener("click", () => ReplyAttachments.remove(attachment.id));
        // A clip recorded here plays from its dot, as on a reply.
        let head: HTMLElement;
        if (VoiceNote.canPlay(attachment.path)) {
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

      measure();
    },
  };
}
