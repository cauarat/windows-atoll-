// A new message to somebody: pick who, then write — the twin of
// NotchBuddy/Sources/App/MessageComposeView.swift.
//
// The one card that starts a conversation rather than answering one. It is
// reached from a service's mascot on the app ring — "New message…" opens it
// on the list, and a recent person on WhatsApp's fan opens it already
// addressed — and it takes the keyboard when it appears, because being asked
// for is the only way it ever does. Mattermost and Ato people, from the fan
// or picked here, are written to on the direct card instead (views/direct.ts).
//
// The list's geometry (`messages`): rows run the full width and Mochi rides
// the header. The field is the reply box's own bar, so writing here looks
// like answering there; the reply cards themselves are untouched.

import { h, svg, clear, dot } from "./dom";
import { ICONS } from "./icons";
import { card, stack, type ViewActions, type ViewHost } from "./views";
import { CONNECTION_LABEL, PILL_FOR_SOURCE, SOURCE_COLOR, SOURCE_LABEL, State } from "../core/state";
import { SUPPORTS_ATTACHMENTS, sizeLabel } from "../core/attachments";
import { initials, writesOnCard, type ComposeRecipient } from "../core/compose";
import { t } from "../core/i18n";
import { Sound } from "../core/sound";
import { Composer } from "../island/composer";
import { SendArrow, SendField, SendGlow } from "../island/sendGlow";
import * as ReplyAttachments from "../island/replyAttachments";

/** A person's picture, or their initials on their service's colour. */
function avatar(person: ComposeRecipient, size: number): HTMLElement {
  const el = h("span", { class: "compose-avatar" });
  el.style.width = `${size}px`;
  el.style.height = `${size}px`;
  const picture = Composer.avatarFor(person);
  if (picture) {
    const img = h("img");
    img.src = picture;
    img.alt = "";
    img.draggable = false;
    el.append(img);
  } else {
    el.style.background = `color-mix(in srgb, ${SOURCE_COLOR[person.source]} 85%, transparent)`;
    el.style.fontSize = `${size * 0.42}px`;
    el.textContent = initials(person.name);
  }
  return el;
}

/** One person in the list: their face, their name, their handle. */
function personRow(person: ComposeRecipient, onPick: () => void): HTMLElement {
  const el = h("div", { class: person.canWrite ? "compose-row" : "compose-row elsewhere", onclick: onPick },
    avatar(person, 20),
    h("b", { text: person.name }),
    person.detail ? h("span", { class: "compose-detail", text: person.detail }) : null,
    // Found, but not somebody a message can be written to from here: the
    // row opens the service's own page instead.
    person.canWrite ? null : h("span", { class: "compose-elsewhere" },
      h("span", { text: t("Open in %@", SOURCE_LABEL[person.source]) }), svg(ICONS.arrowUpRight, 9)),
  );
  el.style.setProperty("--accent", SOURCE_COLOR[person.source]);
  return el;
}

/** Until a card that closed is out of sight. */
const FOLD_MS = 480;

export function buildCompose(actions: ViewActions): ViewHost {
  // ── Header ────────────────────────────────────────────────────────────────
  const back = h("button", { class: "tab compose-back", title: t("Back") }, svg(ICONS.chevronLeft, 10, { stroke: 2.2 }));
  // Mochi's seat, as in the message list: he is drawn over this view, not in it.
  const mochi = h("div", { class: "msg-mochi" });
  const sourceDot = dot("#6B7079", 7);
  const title = h("b", { text: t("New message") });
  const sourceName = h("span", { class: "compose-source" });
  const spinner = h("i", { class: "vn-spinner light compose-spin" });
  const head = h("div", { class: "msg-head compose-head" }, back, mochi, sourceDot, title, sourceName, spinner);

  // ── Who ───────────────────────────────────────────────────────────────────
  const search = h("input", {
    type: "text", class: "compose-search-input", placeholder: t("Search by name…"),
    spellcheck: "false", autocomplete: "off",
  }) as HTMLInputElement;
  const searchBar = h("div", { class: "compose-search" }, svg(ICONS.search, 11), search);
  const empty = h("div", { class: "compose-empty" });
  const list = h("div", { class: "msg-list compose-list" });
  const picking = h("div", { class: "compose-picking" }, searchBar, empty, list);

  // ── What ──────────────────────────────────────────────────────────────────
  const toRow = h("div", { class: "compose-to glow-ink" });
  const problem = h("div", { class: "compose-problem" });
  const chips = h("div", { class: "chip-row", style: "flex:0 0 auto;display:none" });
  const input = h("input", {
    type: "text", class: "chat-input", spellcheck: "false", autocomplete: "off",
  }) as HTMLInputElement;
  const clip = h("button", { class: "clip-btn", title: t("Attach files"), style: "flex:0 0 auto" },
                 svg(ICONS.paperclip, 12));
  const send = h("button", {
    class: "send-btn", title: t("Send"), style: "width:24px;height:24px;flex:0 0 24px",
  }, svg(ICONS.arrowRight, 11));
  // What both say once it went, or did not.
  const field = new SendField(input);
  const arrow = new SendArrow(send);
  const bar = h("div", { class: "chat-bar" }, clip, field.el, send);
  const writing = h("div", { class: "compose-writing" },
    toRow, problem, h("div", { style: "flex:1 1 auto" }), chips, bar);

  // No Mochi gutter, as in the list: the rows run the full width and Mochi
  // sits in the header instead, so the inset is symmetric.
  const body = stack(12, 12, head, picking, writing);
  body.classList.add("compose");
  const cardEl = card("indigo", body);
  const el = h("div", { class: "view" }, cardEl);

  // ── Behaviour ─────────────────────────────────────────────────────────────

  /** The island builds every view at once: this one is only "open" while it is the view on screen. */
  const isOpen = () => State.mode === "expanded" && State.view === "compose";
  let wasOpen = false;
  let seenOpened = -1;
  /** What the list was last drawn from, so typing does not rebuild rows that did not change. */
  let drawn = "";

  /** Who the field was last cleared for, so what is typed survives a re-sync. */
  let writingTo: string | null = null;
  /** The card is folding on what was just sent, which goes with it. */
  let leaving = false;

  /**
   * The caret goes where the card is: the search while somebody is being
   * picked, the message once they are. The window's keyboard is the island's
   * to take as the card appears, which is being asked for (island.ts,
   * `ASKED_FOR_VIEWS`).
   */
  function focusField() {
    window.setTimeout(() => {
      if (isOpen()) (Composer.recipient == null ? search : input).focus();
    }, 0);
  }

  function leave() {
    search.blur();
    input.blur();
    actions.noteDraft("");
  }

  /**
   * Words hold the card, whichever field they are in: what is typed while
   * somebody is being looked for, then what is written to them.
   */
  function noteDraft() {
    actions.noteDraft(Composer.recipient == null ? search.value : input.value);
  }

  /** The card went away, by its X, Escape, the timer or another view. */
  function closed() {
    leave();
    void actions.focusField(false);
    // The words fold with the card they were sent from; one opened again in
    // the meantime starts clean by itself.
    if (leaving) window.setTimeout(() => { if (!isOpen()) input.value = ""; }, FOLD_MS);
    else input.value = "";
    leaving = false;
    search.value = "";
    writingTo = null;
    seenOpened = -1;
    Composer.cancel();
    ReplyAttachments.clear();
  }

  /** One step back: the list, when there was one, otherwise out to the service's own queue. */
  function goBack() {
    if (Composer.back()) return;
    leave();
    actions.setFocus(PILL_FOR_SOURCE[Composer.source]);
    State.openMessageList(Composer.source);
    actions.setView("messages");
  }

  function canSend(): boolean {
    return input.value.trim().length > 0 || State.replyAttachments.length > 0;
  }

  async function submit() {
    const text = input.value.trim();
    const attachments = State.replyAttachments;
    if ((!text && attachments.length === 0) || Composer.isSending) return;
    const to = Composer.recipient;
    if (!to || SendGlow.isClosing(to.id)) return;
    const typing = document.activeElement === input;
    SendGlow.begin(to.id, true, send);
    if (!(await Composer.send(text, ReplyAttachments.paths(attachments)))) {
      SendGlow.failed(to.id, to.name);
      // The field gave the cursor up while it sent. It comes back, to try again.
      if (typing && isOpen() && Composer.recipient?.id === to.id) {
        input.disabled = false;
        input.focus();
      }
      return;
    }
    SendGlow.sent(to.id, to.name, true);
    Sound.play("finish");
    // Long enough to be read, then the card goes, words and all.
    if (!(await SendGlow.held(to.id)) || !isOpen() || Composer.recipient?.id !== to.id) return;
    leaving = true;
    ReplyAttachments.clear();
    leave();
    SendGlow.release();
    actions.collapse();
  }

  back.addEventListener("click", goBack);
  send.addEventListener("click", () => void submit());
  clip.addEventListener("click", () => void ReplyAttachments.pickFiles());

  search.addEventListener("input", () => {
    Composer.setQuery(search.value);
    noteDraft();
  });
  input.addEventListener("input", () => {
    SendGlow.typed(Composer.recipient?.id, input.value);
    send.disabled = !canSend() || Composer.isSending;
    noteDraft();
  });

  // A pasted screenshot: Tauri takes drops before the page sees them, not pastes.
  input.addEventListener("paste", (e) => {
    const files = (e as ClipboardEvent).clipboardData?.files;
    if (!files || files.length === 0 || !ReplyAttachments.replyIsCatching()) return;
    e.preventDefault();
    void ReplyAttachments.attachClipboardFiles(files);
  });

  for (const field of [search, input]) {
    // Clicking into a field is a request for the keyboard, and the window has
    // to be allowed to take it before the keystrokes can land.
    field.addEventListener("mousedown", () => void actions.focusField(true));
    field.addEventListener("blur", () => {
      if (!isOpen()) void actions.focusField(false);
    });
  }
  search.addEventListener("keydown", (e) => {
    if (e.key === "Enter") {
      e.preventDefault();
      const first = Composer.people.find((p) => p.canWrite);
      if (first) choose(first);
    } else if (e.key === "Escape") {
      e.preventDefault();
      leave();
      actions.collapse();
    }
    e.stopPropagation();
  });
  input.addEventListener("keydown", (e) => {
    if (e.key === "Enter") {
      e.preventDefault();
      void submit();
    } else if (e.key === "Escape") {
      e.preventDefault();
      if (!Composer.back()) {
        leave();
        actions.collapse();
      }
    }
    e.stopPropagation();
  });

  /**
   * Somebody picked from the list. Mattermost and Ato are written to on the
   * direct card, the incoming message's shape; WhatsApp stays here.
   */
  function choose(person: ComposeRecipient) {
    Composer.pick(person, actions.openUrl);
    if (!person.canWrite) return;
    if (writesOnCard(person.source)) actions.setView("direct");
    // Picked here as on the ring: the card stays until it has been written on,
    // or come to and left. The direct card is shorter than the list, so without
    // this it opened with the pointer below it and folded.
    actions.awaitPointer();
  }

  /** Why the list is empty, in a catalogue key's words or the client's own. */
  function emptyLine(): { text: string; isProblem: boolean } {
    if (Composer.listProblem) return { text: Composer.listProblem, isProblem: true };
    const status = State.messageStatus[Composer.source];
    const state = status?.state ?? "disconnected";
    if (state !== "connected" && Composer.source !== "whatsapp") {
      const said = status?.detail ? `${t(CONNECTION_LABEL[state])} · ${status.detail}` : t(CONNECTION_LABEL[state]);
      return { text: said, isProblem: true };
    }
    if (Composer.isLoading) return { text: t("Searching…"), isProblem: false };
    if (!Composer.query.trim()) return { text: t("Nobody recent yet. Search by name."), isProblem: false };
    return { text: t("No one found."), isProblem: false };
  }

  return {
    el,
    focus: focusField,
    sync() {
      const open = isOpen();
      if (open !== wasOpen) {
        wasOpen = open;
        // Folded away with the card still the island's view. Leaving for
        // another view is the island's to tidy: this is not synced then.
        if (!open) closed();
      }
      field.sync(Composer.recipient?.id);
      arrow.sync(Composer.recipient?.id);
      if (!open) return;
      // Opened, addressed to somebody else, or back to the list.
      if (seenOpened !== Composer.opened) {
        seenOpened = Composer.opened;
        if (search.value !== Composer.query) search.value = Composer.query;
        const who = Composer.recipient?.id ?? null;
        if (who !== writingTo) {
          writingTo = who;
          input.value = "";
        }
        // Asked for again while already up: the keyboard may have gone
        // elsewhere since, and no change of view will bring it back.
        void actions.focusField(true);
        focusField();
        noteDraft();
      }

      const accent = SOURCE_COLOR[Composer.source];
      sourceDot.style.background = accent;
      sourceName.textContent = SOURCE_LABEL[Composer.source];
      spinner.style.display = Composer.isLoading ? "" : "none";
      cardEl.style.setProperty("--wash", `${accent}8c`);

      const person = Composer.recipient;
      picking.style.display = person ? "none" : "";
      writing.style.display = person ? "" : "none";

      if (!person) {
        const people = Composer.people;
        const key = JSON.stringify(people.map((p) => [p.id, p.name, p.detail, p.canWrite, Composer.avatarFor(p) != null]));
        const none = people.length === 0;
        empty.style.display = none ? "" : "none";
        list.style.display = none ? "none" : "";
        if (none) {
          const line = emptyLine();
          empty.textContent = line.text;
          empty.classList.toggle("problem", line.isProblem);
          drawn = "";
        } else if (key !== drawn) {
          drawn = key;
          clear(list);
          for (const p of people) list.append(personRow(p, () => choose(p)));
        }
        return;
      }

      clear(toRow);
      toRow.append(
        h("span", { class: "compose-to-label", text: t("To") }),
        avatar(person, 22),
        h("b", { text: person.name }),
      );
      if (person.detail) toRow.append(h("span", { class: "compose-detail", text: person.detail }));

      // What went wrong, where the eye already is. The sentence that was
      // typed stays in the field, which says first that it did not go.
      const why = SendGlow.covering(person.id) ? null : Composer.sendProblem;
      problem.textContent = why ?? "";
      problem.style.display = why ? "" : "none";

      const files = SUPPORTS_ATTACHMENTS[Composer.source] === true;
      clip.style.display = files ? "" : "none";
      bar.classList.toggle("drop-target", State.replyDragOver);
      input.placeholder = Composer.isSending ? t("Sending…") : t("Message %@…", person.name);
      const closing = SendGlow.isClosing(person.id);
      input.disabled = Composer.isSending || closing;
      send.disabled = !canSend() || Composer.isSending;
      send.style.opacity = Composer.isSending ? "0.4" : closing ? "1" : "";

      const staged = State.replyAttachments;
      chips.style.display = staged.length > 0 ? "" : "none";
      clear(chips);
      for (const attachment of staged) {
        const strip = h("button", { class: "chip-x", title: `Remove ${attachment.name}` }, svg(ICONS.xmark, 8));
        strip.addEventListener("click", () => ReplyAttachments.remove(attachment.id));
        chips.append(h("div", { class: "chip att-chip" },
          h("span", { class: "chip-dot", "data-kind": attachment.kind }),
          h("span", { class: "att-name", text: attachment.name }),
          h("span", { class: "att-size", text: sizeLabel(attachment.byteCount) }),
          strip));
      }
    },
  };
}
