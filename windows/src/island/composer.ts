// Writing a new message to somebody: who, then what — the twin of
// NotchBuddy/Sources/App/MessageComposer.swift.
//
// One of these for the island. The mascots' fans on the app ring read its
// recent people; the island's compose card (views/compose.ts) is its face.
// Nothing here talks to a server until it is asked — the pointer resting on a
// service's mascot, or the card itself.
//
// Mattermost and Ato are asked through Rust (compose.rs). WhatsApp Web hands
// out no list of chats or contacts, and the page can only be sure of opening
// a conversation a notification came from: its people are the chats that
// wrote during this run, and typing narrows those same few.

import { Bridge, type MessageSource } from "../core/bridge";
import {
  RECENTS_MAX_AGE, SEARCH_DEBOUNCE, SEARCH_MIN_CHARS, PEOPLE_ON_FAN, filtered, whatsappRecents,
  type ComposeRecipient,
} from "../core/compose";
import { State } from "../core/state";

/** Whether the service can look people up by name, or only knows the recent ones. */
const SEARCHES_SERVER: Record<MessageSource, boolean> = { mattermost: true, ato: true, whatsapp: false };

function whatsappChats(): ComposeRecipient[] {
  const arrivals = State.messages
    .filter((m) => m.source === "whatsapp" && m.conversationId)
    .map((m) => ({ chat: m.conversationId!, messageId: m.id, timestampMs: m.timestampMs }));
  // A WhatsApp card's sender is its chat's own name, cleaned for showing
  // (whatsapp.rs); the conversation id is the name as WhatsApp spells it,
  // which is what the chat is opened by.
  const names = new Map(State.messages.filter((m) => m.source === "whatsapp").map((m) => [m.conversationId, m.channel ?? m.sender]));
  return whatsappRecents(arrivals).map((a) => ({
    source: "whatsapp" as const,
    id: a.chat,
    name: names.get(a.chat) || a.chat,
    detail: "",
    conversationId: a.chat,
    avatarKey: null,
    canWrite: true,
    externalUrl: null,
  }));
}

async function askRecents(source: MessageSource): Promise<ComposeRecipient[]> {
  if (source === "whatsapp") return whatsappChats();
  return Bridge.composeRecents(source);
}

async function askSearch(source: MessageSource, query: string): Promise<ComposeRecipient[]> {
  if (source === "whatsapp") return filtered(whatsappChats(), query);
  return Bridge.composeSearch(source, query);
}

const words = (err: unknown): string => String(err).replace(/^Error:\s*/, "");

class MessageComposer {
  /** Whose message this is. */
  source: MessageSource = "mattermost";
  /** Who it is for, once somebody is picked. Null while the card is still the list of people. */
  recipient: ComposeRecipient | null = null;
  /** What the list shows: the recent people, or who answers to `query`. */
  people: ComposeRecipient[] = [];
  query = "";
  isLoading = false;
  /** Why the list is empty, when the reason is not "nobody". */
  listProblem: string | null = null;
  isSending = false;
  /** Why the message did not go. What was typed stays. */
  sendProblem: string | null = null;
  /** Counts up each time the card is opened on somebody or something new, so the view takes the keyboard again. */
  opened = 0;
  /**
   * How much taller than its two lines the message being written on the
   * direct card is, as its own field laid it out — `AppState.draftOverflow`.
   * Set by that card only when it changes, and read back by the island's
   * `bodyOverflow`, so the window, the card and Mochi are all grown by it.
   */
  draftOverflow = 0;
  /** Pictures fetched so far, by `avatarKey`, as image addresses any page can show. */
  avatars: Record<string, string> = {};
  /** Whether picking somebody was a step of this card, so "back" from writing has somewhere to go. */
  cameFromList = false;

  private recents = new Map<MessageSource, { people: ComposeRecipient[]; at: number }>();
  private refreshing = new Set<MessageSource>();
  private avatarsAsked = new Set<string>();
  private searchTimer: number | null = null;
  /** Counts searches, so an answer that arrives after a newer question is dropped. */
  private asked = 0;

  /** Every service can be written to this way. */
  supports(_source: MessageSource): boolean {
    return true;
  }

  // ── Recent people ──────────────────────────────────────────────────────────

  /** What is known of a service's recent people right now, without asking. */
  cachedRecents(source: MessageSource): ComposeRecipient[] {
    // WhatsApp's are whoever wrote: always known, never stale.
    if (source === "whatsapp") return whatsappChats();
    return this.recents.get(source)?.people ?? [];
  }

  /**
   * Asks again when what is known is old, or was never asked. Called when the
   * pointer first rests on a service's mascot, so the people are there by the
   * time its fan is opened.
   */
  refreshRecentsIfStale(source: MessageSource): void {
    const known = this.recents.get(source);
    if (known && (Date.now() - known.at) / 1000 < RECENTS_MAX_AGE) return;
    void this.refreshRecents(source);
  }

  async refreshRecents(source: MessageSource): Promise<void> {
    if (this.refreshing.has(source)) return;
    this.refreshing.add(source);
    const showing = () => this.source === source && this.query === "";
    if (showing() && this.recipient == null) {
      this.isLoading = true;
      State.notify();
    }
    try {
      const found = await askRecents(source);
      this.recents.set(source, { people: found, at: Date.now() });
      if (showing()) {
        this.people = found;
        this.listProblem = null;
      }
      for (const person of found) this.fetchAvatar(person);
    } catch (err) {
      // What was known stays known: an old list beats an empty one.
      if (showing() && this.people.length === 0) this.listProblem = words(err);
    }
    this.refreshing.delete(source);
    if (showing()) this.isLoading = false;
    State.notify();
  }

  private fetchAvatar(person: ComposeRecipient): void {
    const key = person.avatarKey;
    if (!key || this.avatars[key] || this.avatarsAsked.has(key) || person.source !== "mattermost") return;
    this.avatarsAsked.add(key);
    void Bridge.composeAvatar(person.source, key).then((address) => {
      if (!address) return;
      this.avatars[key] = address;
      State.notify();
    }).catch(() => {
      // No picture: the initials stand in.
    });
  }

  avatarFor(person: ComposeRecipient): string | null {
    return person.avatarKey ? this.avatars[person.avatarKey] ?? null : null;
  }

  // ── The card ───────────────────────────────────────────────────────────────

  /**
   * Opens the card's state on a service: on `recipient` to write to them, or
   * on the list of people when nobody was picked yet.
   */
  begin(source: MessageSource, recipient: ComposeRecipient | null = null): void {
    this.stopSearch();
    this.source = source;
    this.recipient = recipient;
    this.cameFromList = recipient == null;
    this.isSending = false;
    this.sendProblem = null;
    this.listProblem = null;
    this.query = "";
    this.people = this.cachedRecents(source);
    this.isLoading = false;
    this.opened += 1;
    if (recipient == null) this.refreshRecentsIfStale(source);
    else this.fetchAvatar(recipient);
    State.notify();
  }

  /** Somebody was chosen. One who cannot be written to from here is opened where they can be. */
  pick(person: ComposeRecipient, openUrl: (url: string) => void): void {
    if (!person.canWrite) {
      if (person.externalUrl) openUrl(person.externalUrl);
      return;
    }
    this.recipient = person;
    this.sendProblem = null;
    this.opened += 1;
    this.fetchAvatar(person);
    State.notify();
  }

  /**
   * One step back: from writing to the list, when the list was a step.
   * False when there is nowhere to go but out of the card.
   */
  back(): boolean {
    if (this.recipient == null || !this.cameFromList || this.isSending) return false;
    this.recipient = null;
    this.sendProblem = null;
    this.opened += 1;
    State.notify();
    return true;
  }

  /** The card went away. Nothing keeps running for a card nobody sees. */
  cancel(): void {
    this.stopSearch();
    this.isLoading = false;
    this.isSending = false;
  }

  private stopSearch(): void {
    if (this.searchTimer != null) window.clearTimeout(this.searchTimer);
    this.searchTimer = null;
    this.asked += 1;
  }

  setQuery(query: string): void {
    if (query === this.query) return;
    this.query = query;
    this.stopSearch();
    const asked = query.trim();
    if (this.recipient != null) return;
    this.listProblem = null;
    if (!asked) {
      this.people = this.cachedRecents(this.source);
      this.isLoading = false;
      State.notify();
      return;
    }
    // What is already here answers at once; the server, where there is one
    // to ask, is asked after a pause and replaces it.
    this.people = filtered(this.cachedRecents(this.source), asked);
    if (!SEARCHES_SERVER[this.source] || [...asked].length < SEARCH_MIN_CHARS) {
      this.isLoading = false;
      State.notify();
      return;
    }
    this.isLoading = true;
    State.notify();
    const source = this.source;
    const ticket = this.asked;
    this.searchTimer = window.setTimeout(() => {
      this.searchTimer = null;
      void askSearch(source, asked).then((found) => {
        if (ticket !== this.asked || this.source !== source || this.recipient != null) return;
        this.people = found;
        this.listProblem = null;
        this.isLoading = false;
        for (const person of found.slice(0, 8)) this.fetchAvatar(person);
        State.notify();
      }).catch((err) => {
        if (ticket !== this.asked || this.source !== source) return;
        this.listProblem = words(err);
        this.isLoading = false;
        State.notify();
      });
    }, SEARCH_DEBOUNCE * 1000);
  }

  /** Sends what was written to whoever was picked. True when it went. */
  async send(text: string, attachments: string[]): Promise<boolean> {
    const recipient = this.recipient;
    if (!recipient || this.isSending) return false;
    this.isSending = true;
    this.sendProblem = null;
    State.notify();
    try {
      await Bridge.composeSend(recipient, text, attachments);
      this.isSending = false;
      this.remember(recipient);
      State.notify();
      return true;
    } catch (err) {
      this.isSending = false;
      this.sendProblem = words(err);
      State.notify();
      return false;
    }
  }

  /** Whoever was just written to is the most recent person there is. */
  private remember(person: ComposeRecipient): void {
    if (person.source === "whatsapp") return;
    const known = this.cachedRecents(person.source).filter((p) => p.id !== person.id);
    known.unshift(person);
    // The channel made for a first message is not known here: ask again next
    // time rather than keep a person with no conversation behind them.
    const at = person.conversationId == null ? 0 : this.recents.get(person.source)?.at ?? Date.now();
    this.recents.set(person.source, { people: known.slice(0, PEOPLE_ON_FAN), at });
  }
}

export const Composer = new MessageComposer();
