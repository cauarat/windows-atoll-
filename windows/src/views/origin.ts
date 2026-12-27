// Who a card is about, at its head — the twin of MessageOriginButton.swift.
//
// The same row on the card a message arrives on (views/message.ts) and on the
// one for writing to somebody (views/direct.ts), and on both a click on it
// opens that person's conversation, not just the app it is in.

import { h, svg, dot } from "./dom";
import { ICONS } from "./icons";
import { stageChip } from "./jarvis";
import { SOURCE_COLOR, SOURCE_LABEL, type InboxMessage } from "../core/state";
import type { MessageSource } from "../core/bridge";
import type { ComposeRecipient } from "../core/compose";
import { Jarvis } from "../core/jarvisStore";
import { t } from "../core/i18n";

/** Who a card says it is from: the service itself when nobody is named. */
export const senderName = (message: InboxMessage): string => message.sender || SOURCE_LABEL[message.source];

/**
 * Whether there is one place to go. A WhatsApp notice about several chats at
 * once has none, and neither has a message with no address.
 * `MessageConversation.canOpen` on the Mac.
 */
export function canOpen(message: InboxMessage): boolean {
  return message.source === "whatsapp" ? message.conversationId != null : message.link != null;
}

export interface Origin {
  source: MessageSource;
  name: string;
  where: string | HTMLElement;
  opens: boolean;
}

export function messageOrigin(message: InboxMessage): Origin {
  // Somebody Jarvis knows: the stage of their contract, in place of where the
  // message came from.
  const stage = Jarvis.stageFor(message);
  return {
    source: message.source,
    name: senderName(message),
    where: stage ? stageChip(stage)
      : message.channel ? t("in %@", message.channel) : t("%@ · direct", SOURCE_LABEL[message.source]),
    opens: canOpen(message),
  };
}

/** Somebody being written to, headed the way a message from them is. */
export function personOrigin(person: ComposeRecipient): Origin {
  return {
    source: person.source,
    name: person.name,
    where: t("%@ · direct", SOURCE_LABEL[person.source]),
    opens: person.externalUrl != null,
  };
}

/**
 * Kept from one sync to the next rather than drawn again: a press on it would
 * otherwise be let go over another button, and be no click at all.
 */
export function buildOrigin(open: () => void) {
  const mark = dot("", 8);
  const name = h("span", { class: "n" });
  const where = h("span", { class: "w" });
  const el = h("button", { class: "who-open" }, mark, name, where, svg(ICONS.arrowUpRight, 11));
  el.addEventListener("click", open);
  return {
    el,
    sync(origin: Origin) {
      const service = SOURCE_LABEL[origin.source];
      mark.style.background = SOURCE_COLOR[origin.source];
      name.textContent = origin.name;
      where.replaceChildren(origin.where);
      el.disabled = !origin.opens;
      el.title = origin.opens ? t("Open the conversation in %@", service) : "";
      if (origin.opens) el.setAttribute("aria-label", t("Open the conversation with %@ in %@", origin.name, service));
      else el.removeAttribute("aria-label");
    },
  };
}
