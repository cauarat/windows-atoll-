// Message events → island state. The Mattermost / Ato counterpart of
// src/island/integrations.ts, and deliberately the same shape: a genuinely new
// item flips the pill, badges it when the pill isn't focused, plays a sound,
// wakes the island and clears itself after 60 s.
//
// The one difference is what happens next. A deployment is news; a message is
// someone waiting, so this one opens the card rather than only revealing the
// compact island.

import {
  Bridge, onEvent, type ConnectionStatus, type MessageEvent, type MessageSettled, type MessageUpdate,
} from "../core/bridge";
import { Sound } from "../core/sound";
import { SUPPORTS_ATTACHMENTS } from "../core/attachments";
import {
  INTEGRATION_AGENTS, PILL_FOR_SOURCE, SOURCE_LABEL, State, type InboxMessage,
} from "../core/state";
import type { Island } from "./island";
import * as InboxPhoto from "./inboxPhoto";
import { SendGlow } from "./sendGlow";
import { t } from "../core/i18n";

/** Same 60 s the pollers use before a pill goes quiet again. */
const CLEAR_AFTER_MS = 60_000;

/**
 * How often to ask Ato whether what is waiting here has since been read in
 * the console, while something is — `AtoRules.readPollInterval`. Opening a
 * conversation there stamps your agent state, and nothing on the hub says.
 */
const READ_POLL_MS = 30_000;
/** At most this many conversations asked about at once — `AtoRules.readPollLimit`. */
const READ_POLL_LIMIT = 25;

/** What a pill is called when nothing is waiting on it. */
const DEFAULT_PILL_NAME: Record<string, string> = Object.fromEntries(
  INTEGRATION_AGENTS.map((agent) => [agent.id, agent.name]),
);

const clearTimers = new Map<string, number>();

export function registerMessageHandlers(island: Island) {
  void onEvent<MessageEvent>("message", (event) => handle(island, event));
  void onEvent<MessageUpdate>("message-updated", (update) => {
    const before = State.messages.find((m) => m.id === update.id)?.body;
    const message = State.updateMessage(update);
    if (!message) return;
    if (message.photo) InboxPhoto.load(message.photo);
    // The pill says what was said, the way it did when it arrived — now with
    // the transcript where "Voice message" stood. Only while the pill is still
    // on this message: a newer one from the same source owns it otherwise.
    const task = State.tasks.find((t) => t.id === PILL_FOR_SOURCE[message.source]);
    const last = task ? task.steps.length - 1 : -1;
    if (task && task.state === "question" && last >= 0 && task.steps[last] === before) {
      task.steps[last] = message.body;
      State.notify();
    }
  });
  void onEvent<ConnectionStatus>("message-status", (status) => {
    State.setMessageStatus(status.source, { state: status.state, detail: status.detail });
  });
  // Answered from the console or the app, or read there: done with here too,
  // the way the badge goes everywhere else.
  void onEvent<MessageSettled>("message-settled", (settled) => {
    State.markConversationRead(settled.source, settled.conversationId);
  });
  window.setInterval(() => void clearWhatWasRead(), READ_POLL_MS);
}

/**
 * Asks whether what is waiting from Ato has since been read in the console,
 * and clears what has. Read after it arrived means read. Costs nothing while
 * nothing is waiting: the request is only made when there is something to ask.
 */
async function clearWhatWasRead() {
  const conversations: string[] = [];
  for (const message of State.unreadList("ato")) {
    const id = message.conversationId;
    if (!id || conversations.includes(id)) continue;
    conversations.push(id);
    if (conversations.length === READ_POLL_LIMIT) break;
  }
  if (conversations.length === 0) return;
  for (const state of await Bridge.atoReadStates(conversations)) {
    State.markConversationRead("ato", state.conversationId, state.lastReadMs);
  }
}

/**
 * Sends a reply from the card.
 *
 * Throws rather than reporting false: the card has a line to show the reason
 * in, and "it didn't send" without the reason is the worst of both.
 */
export async function replyToMessage(
  message: InboxMessage,
  text: string,
  attachments: string[] = [],
): Promise<void> {
  const conversationId = message.conversationId;
  if (!conversationId) throw new Error(t("There is nowhere to reply to this one."));
  if (attachments.length > 0 && SUPPORTS_ATTACHMENTS[message.source] !== true) {
    // Reachable only if a card offered the clip for a source that cannot take
    // one — a bug, but one worth saying out loud rather than dropping the
    // files silently.
    throw new Error(t("This source can't take files."));
  }
  await Bridge.sendReply(message.source, conversationId, text, attachments);
  Sound.play("send");
}

function handle(island: Island, event: MessageEvent) {
  if (State.paused) return;

  // Someone mid-sentence in the reply box keeps their card. The pin is set by
  // the field taking the cursor and by nothing else on this view, so it is the
  // honest answer to "is anybody typing". The new message is still taken in,
  // badged and counted; it comes up when they are done with the one in front
  // of them. The same while a reply is on its way, and for the moment it is
  // seen to have gone or not: the field gives the cursor up while it sends.
  const typing = (State.view === "message" && State.isPinned)
    || SendGlow.holdsCard() || SendGlow.holdsHome();
  const held = State.activeMessageId;

  // A reconnect replays history, so the id decides whether this is news.
  if (!State.ingestMessage(event)) return;
  if (typing && held != null) State.activeMessageId = held;
  // Asked for now rather than when the card draws, so the photo is usually
  // here by the time the island has finished opening onto it.
  if (event.photo) InboxPhoto.load(event.photo);

  const pillId = PILL_FOR_SOURCE[event.source];
  const task = State.tasks.find((t) => t.id === pillId);
  if (task) {
    // The pill shows who is waiting, the way the music pill shows the track.
    task.state = "question";
    task.name = event.sender || SOURCE_LABEL[event.source];
    task.steps = [event.channel ?? SOURCE_LABEL[event.source], event.body];
    task.stepIndex = task.steps.length - 1;
    if (State.focusId !== pillId) task.pillBadge = "approval";
    scheduleClear(pillId);
  }

  Sound.play("question");
  // Nor over a screen — ChatGPT, the site — or a message being written to
  // somebody: the inbox has taken it in and the pill carries it, and it is
  // waiting in the list once that is put away.
  if (!typing && !State.isComposing && !island.viewHoldsIslandOpen) {
    // A card still folding on the last answer is not this one.
    State.answering = null;
    island.reveal();
    island.setView("message");
  }
  State.notify();
}

function scheduleClear(pillId: string) {
  const existing = clearTimers.get(pillId);
  if (existing != null) window.clearTimeout(existing);
  clearTimers.set(
    pillId,
    window.setTimeout(() => {
      clearTimers.delete(pillId);
      const task = State.tasks.find((t) => t.id === pillId);
      if (!task || task.state !== "question") return;
      task.state = "idle";
      task.steps = [];
      task.stepIndex = 0;
      task.pillBadge = null;
      task.name = DEFAULT_PILL_NAME[pillId] ?? task.name;
      State.notify();
    }, CLEAR_AFTER_MS),
  );
}
