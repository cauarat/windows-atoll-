// Jarvis's notices: asking him what is new, one card at a time, and doing what
// its buttons say — the twin of NotchBuddy/Sources/App/JarvisStore.swift.
//
// What counts as new is in core/jarvisRules.ts, pure and compared with the
// Swift. This is the half with the clock, the network and the island. Three
// things hold everywhere: nothing that writes in Jarvis happens without a click
// on this card and a second one to confirm; nothing here sends a message to
// anybody; and with the switch off not one request leaves.
//
// Two windows load it. The island asks, and owns the cards. Settings only
// writes the switch and the settings, in localStorage, and the island hears of
// it through `storage` — as hydration does.

import { Bridge } from "./bridge";
import { language, t } from "./i18n";
import {
  JARVIS_COLORS, OTHER_KINDS, boardID, boardItems, canBeRead, filledFrom, itemNotice, prunedRead,
  type JarvisColor, type JarvisItem,
} from "./jarvisBoard";
import {
  HOLD_SECONDS, JARVIS_KIND_TITLE, REMIND_SECONDS, STAGE_DONE, STAGE_GRAY,
  asObject, asText, caseNamed, clockText, covers, dayKey, dayStart, emptyReading, inboxAdding,
  isOpenHour, isPaused, jarvisDate, jarvisNews, meetingKey, meetingsToCheck, minuteOf, newJarvisSeen, notice,
  overdue, parseArrivals, parseComments, parseContacted, parseFaults, parseGraph, parseJarvisSettings, parseMasks,
  parseTracks, shortTime, stageOf, summaryDue, tells, termEnd, uncontacted,
  type JarvisKind, type JarvisNotice, type JarvisReading, type JarvisSeen, type JarvisSettings, type JarvisTerm,
} from "./jarvisRules";
import { Sound } from "./sound";
import { State, type InboxMessage } from "./state";

export interface JarvisDayRow { text: string; side: string; caseID: string }
export interface JarvisDayColumn { title: string; rows: JarvisDayRow[] }
/** The day in four numbers and four short lists. */
export interface JarvisDay {
  evening: boolean;
  /** Opened from his button, at whatever time it is, and not at 8:30 or 17:30. */
  asked: boolean;
  clock: string;
  numbers: { value: number; label: string }[];
  columns: JarvisDayColumn[];
}
export const dayRow = (text: string, side = "", caseID = ""): JarvisDayRow => ({ text, side, caseID });

export type JarvisLink = "off" | "trying" | "up" | "down";
export type JarvisMaskAction = "approve" | "redo" | "discard";
export type JarvisPhase =
  /** The notice as it arrived. */
  | { kind: "offer" }
  /** Jarvis is on it. The name of the work, already translated. */
  | { kind: "working"; label: string }
  /** The mask's own text, or a message ready to copy. */
  | { kind: "reading"; text: string }
  | { kind: "draft"; text: string }
  | { kind: "confirm"; action: JarvisMaskAction }
  /** Writing his comment in the panel, asked once more. */
  | { kind: "confirmComment" }
  /** The profile opened, and the card waits for him to come back. */
  | { kind: "opened" }
  /** What Jarvis answered. */
  | { kind: "said"; text: string; good: boolean };

const ENABLED_KEY = "jarvisEnabled";
const SETTINGS_KEY = "jarvisSettings";
const SEEN_KEY = "jarvisSeen";
const INBOX_KEY = "jarvisInbox";
const READ_KEY = "jarvisRead";
/** His button was put on the island's border once. Taken off, it stays off. */
const BUTTON_KEY = "jarvisButtonPlaced";
/** Written by the island for Settings: whether he answers. */
const LINK_KEY = "jarvisLink";
/** Written by either window: Jarvis's own switch, as last heard. */
const SEARCH_KEY = "jarvisSearchesAlone";

/** How often the map is read. Jarvis's own page asks every 90 seconds. */
const POLL_MS = 90_000;
const QUIET_POLL_MS = 5 * 60_000;
const MEETINGS_MS = 15 * 60_000;
/** Listing his comments is a tool, which may take minutes; the list may not. */
const COMMENTS_MS = 10_000;
/** How long a card nobody answered stays one hover away. */
const REACHABLE_MS = 10 * 60_000;
const HOME = "http://127.0.0.1:8420";

const OFFER: JarvisPhase = { kind: "offer" };

const parse = (text: string | null): unknown => {
  if (text === null) return null;
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
};

/** What one of Jarvis's tools answered: a sentence, and a card of fields. */
export class JarvisReply {
  readonly speech: string;
  readonly card: Record<string, unknown>;

  constructor(text: string) {
    const root = asObject(parse(text));
    const word = (v: unknown) => (typeof v === "string" ? v : null);
    this.speech = word(root.speech) ?? word(root.error) ?? "";
    const card = root.card;
    this.card = card && typeof card === "object" && !Array.isArray(card)
      ? asObject(card) : root.error !== undefined ? { erro: "erro" } : {};
  }

  get failed(): boolean {
    const e = this.card.erro;
    return typeof e === "string" ? e !== "" : e === true;
  }
  /** Jarvis's own sentence, whichever of its two places it is in. */
  get says(): string {
    const m = this.card.mensagem;
    return typeof m === "string" && m !== "" ? m : this.speech;
  }
  text(key: string): string {
    const v = this.card[key];
    return typeof v === "string" ? v : "";
  }
}

class JarvisStore {
  enabled = false;
  settings: JarvisSettings = parseJarvisSettings(null);
  link: JarvisLink = "off";
  current: JarvisNotice | null = null;
  day: JarvisDay | null = null;
  phase: JarvisPhase = OFFER;
  pinned = false;
  copied = false;
  /** Jarvis's own switch for looking by itself. Null until he has said. */
  searchesAlone: boolean | null = null;
  /** The last reading: what the Ato chip and the summaries are made of. */
  reading: JarvisReading = emptyReading();
  /** His panel, in its four colours: what his button opens. */
  board: JarvisItem[] = [];
  /** The colour whose list is open, or all four together. */
  color: JarvisColor | null = null;
  /** The line of it whose card is on screen. */
  item: JarvisItem | null = null;
  /** Where its list is scrolled to on the way back. */
  lastOpened: string | null = null;
  /** The card on screen was opened out of the panel, and goes back to it. */
  fromInbox = false;

  /** Set by main.ts: a card is ready for the island. */
  onDue: (() => void) | null = null;
  /** Set by main.ts: a button ended the card. */
  onCollapse: (() => void) | null = null;
  /** Set by main.ts: whether something else has the island. */
  taken: () => boolean = () => false;

  /** The notices with no tab in his panel: they wait at the end of To Do. */
  private inbox: JarvisNotice[] = [];
  /** What he marked as read here. Jarvis is not told: his own list is his. */
  private marked: ReadonlySet<string> = new Set();
  private queue: JarvisNotice[] = [];
  /** The morning's or the evening's summary, until the island is free for it. */
  private nextDay: JarvisDay | null = null;
  /** The list is what he has open: what is in it needs no card of its own. */
  private browsing = false;
  private seen: JarvisSeen = newJarvisSeen();
  private me = "";
  private mask: { client: string; id: string; text: string } | null = null;
  private poll: number | undefined;
  private advance: number | undefined;
  private polling = false;
  private meetingsAsked = 0;
  private shownAt = 0;
  private work = 0;
  /** Notices he acted on or closed: those are not asked about again. */
  private answered = new Set<string>();
  private auditedHere = new Map<string, number>();
  private base = HOME;
  private island = false;
  private loaded = false;
  /** Made-up notices for a look at the cards: nothing of it is saved. */
  private previewing = false;
  private listeners = new Set<() => void>();

  subscribe(fn: () => void): () => void {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  }

  private emit() {
    for (const fn of this.listeners) fn();
  }

  // ── Disk ────────────────────────────────────────────────────────────────────

  private read(key: string): unknown {
    try {
      return parse(localStorage.getItem(key));
    } catch {
      return null;
    }
  }

  private write(key: string, value: unknown) {
    if (this.previewing) return;
    try {
      localStorage.setItem(key, JSON.stringify(value));
    } catch {
      // Private storage refused: it lasts until the app closes.
    }
  }

  private saveSeen() { this.write(SEEN_KEY, this.seen); }

  private setInbox(list: JarvisNotice[]) {
    this.inbox = list;
    this.write(INBOX_KEY, list);
    this.rebuild();
  }

  private setMarked(ids: ReadonlySet<string>) {
    this.marked = ids;
    this.write(READ_KEY, [...ids]);
    this.rebuild();
  }

  private setLink(link: JarvisLink) {
    if (link === this.link) return;
    this.link = link;
    if (this.island) this.write(LINK_KEY, link);
  }

  private setSearch(on: boolean | null) {
    if (on === this.searchesAlone) return;
    this.searchesAlone = on;
    this.write(SEARCH_KEY, on);
  }

  private readSeen(): JarvisSeen {
    // Over a new one, field by field, so what an older build saved gains
    // whatever has been added since. Nothing in it is trusted to be there.
    return { ...newJarvisSeen(), ...(asObject(this.read(SEEN_KEY)) as Partial<JarvisSeen>) };
  }

  private readInbox(): JarvisNotice[] {
    const list = this.read(INBOX_KEY);
    if (!Array.isArray(list)) return [];
    return list.filter((n): n is JarvisNotice => typeof n?.id === "string" && OTHER_KINDS.has(n.kind))
      .map((n) => notice(n.id, n.kind, n));
  }

  private readMarked(): Set<string> {
    const list = this.read(READ_KEY);
    return new Set(Array.isArray(list) ? list.filter((id): id is string => typeof id === "string") : []);
  }

  // ── What the island asks ────────────────────────────────────────────────────

  private get hasCard(): boolean { return this.current !== null || this.day !== null; }

  /** A card is waiting, so opening the island by hand finds it. */
  get awaits(): boolean {
    return this.hasCard && (this.pinned || this.busy || Date.now() - this.shownAt < REACHABLE_MS);
  }
  get busy(): boolean { return this.phase.kind === "working"; }
  /** Whether the card on screen refuses to fold on a timer. */
  get holdsIsland(): boolean { return this.hasCard && (this.pinned || this.busy); }
  get holdSeconds(): number { return HOLD_SECONDS[this.settings.hold] ?? 15; }

  items(c: JarvisColor): JarvisItem[] { return this.board.filter((i) => i.color === c); }

  /** The colours with something waiting: the dots under him in the tab. */
  get waiting(): JarvisColor[] { return JARVIS_COLORS.filter((c) => this.board.some((i) => i.color === c)); }

  /** Another list only when it says something else, so who draws it can tell. */
  private rebuild() {
    const next = boardItems(this.reading,
      { inbox: this.inbox, read: this.marked, settings: this.settings, me: this.me, now: Date.now() });
    if (JSON.stringify(next) !== JSON.stringify(this.board)) this.board = next;
  }

  // ── Lifecycle ───────────────────────────────────────────────────────────────

  /** Once, at boot. The settings window asks nothing on its own. */
  load(role: "island" | "settings" = "island") {
    if (this.loaded || this.previewing) return;
    this.loaded = true;
    this.island = role === "island";
    this.enabled = this.read(ENABLED_KEY) === true;
    this.settings = parseJarvisSettings(this.read(SETTINGS_KEY));
    window.addEventListener("storage", (e) => this.onStorage(e.key));
    if (!this.island) return this.readShared();
    // Whatever it said when the app closed is not so now.
    this.write(LINK_KEY, this.link);
    this.write(SEARCH_KEY, this.searchesAlone);
    this.seen = this.readSeen();
    if (this.enabled) {
      this.inbox = this.readInbox();
      this.marked = this.readMarked();
      this.rebuild();
      this.placeButton();
    }
    void Bridge.jarvisAddress().then((address) => { if (address) this.base = address; });
    // The deadline of before the lid closed is not to be trusted after it opens.
    document.addEventListener("visibilitychange", () => {
      if (!document.hidden && this.enabled) this.arm(5);
    });
    this.arm(3);
  }

  private readShared() {
    const link = this.read(LINK_KEY), search = this.read(SEARCH_KEY);
    this.link = link === "trying" || link === "up" || link === "down" ? link : "off";
    this.searchesAlone = typeof search === "boolean" ? search : null;
  }

  private onStorage(key: string | null) {
    if (this.previewing) return;
    if (key === null || key === SETTINGS_KEY) {
      this.settings = parseJarvisSettings(this.read(SETTINGS_KEY));
      this.rebuild();
    }
    if (key === null || key === ENABLED_KEY) this.apply(this.read(ENABLED_KEY) === true);
    if (this.island) {
      const search = this.read(SEARCH_KEY);
      if (key === SEARCH_KEY && typeof search === "boolean") this.searchesAlone = search;
    } else if (key === null || key === LINK_KEY || key === SEARCH_KEY) this.readShared();
    this.emit();
  }

  /** Switched on, he gets a button round the island, on the side with fewer. */
  private placeButton() {
    if (this.previewing || this.read(BUTTON_KEY) === true) return;
    this.write(BUTTON_KEY, true);
    const ring = State.edgeButtons;
    if (ring.some((b) => b.action === "jarvis")) return;
    const on = (side: "left" | "right") => ring.filter((b) => b.side === side).length;
    const side = on("left") <= on("right") ? "left" : "right";
    State.settings.islandEdgeButtons = [...ring, { action: "jarvis", side }];
    void Bridge.saveSettings(State.settings);
    State.notify();
  }

  setEnabled(on: boolean) {
    if (on === this.enabled) return;
    this.write(ENABLED_KEY, on);
    this.apply(on);
    this.emit();
  }

  private apply(on: boolean) {
    if (on === this.enabled) return;
    this.enabled = on;
    // The island does the work of it, whichever window was clicked.
    if (!this.island) return;
    if (on) {
      // What happened while it was off is not news.
      this.seen = newJarvisSeen();
      this.saveSeen();
      this.placeButton();
      this.arm(0.1);
    } else {
      window.clearTimeout(this.poll);
      window.clearTimeout(this.advance);
      this.queue = [];
      this.nextDay = null;
      this.setLink("off");
      this.reading = emptyReading();
      this.setInbox([]);
      this.setMarked(new Set());
      this.color = null;
      this.setSearch(null);
      this.clear();
      // The ring, the tab and the card he may have been on.
      State.notify();
    }
  }

  update(change: (s: JarvisSettings) => void) {
    const next = structuredClone(this.settings);
    change(next);
    if (JSON.stringify(next) === JSON.stringify(this.settings)) return;
    this.settings = next;
    this.write(SETTINGS_KEY, next);
    this.rebuild();
    this.emit();
  }

  setTerm(kind: JarvisKind, term: JarvisTerm) {
    const until = termEnd(term, Date.now());
    this.update((s) => { s.rules[kind] = { on: true, term, until }; });
  }

  pause(until: number | null) { this.update((s) => { s.pausedUntil = until; }); }

  // ── The list ────────────────────────────────────────────────────────────────

  /**
   * His button: everything still waiting. Only a card he is in the middle of,
   * or a summary he has not put away, comes before the list.
   */
  openByHand() {
    if (this.awaits && (this.phase.kind !== "offer" || this.day?.asked === false)) return;
    this.lastOpened = null;
    this.color = null;
    this.rebuild();
    this.browse();
  }

  show(c: JarvisColor | null) {
    this.lastOpened = null;
    this.color = c;
    this.emit();
  }

  /** One step back inside his panel. False on its first page: nothing here is
   *  left to go back to. */
  stepBack(): boolean {
    if (this.busy) return false;
    if (this.fromInbox) {
      const { kind } = this.phase;
      if (kind === "reading" || kind === "confirm" || kind === "confirmComment") this.back();
      else this.browse();
    } else if (!this.hasCard && this.color !== null) this.show(null);
    else return false;
    return true;
  }

  /** Back to the list, from a notice or the summary opened out of it. Not in
   *  the middle of something Jarvis is doing: its answer would have no card. */
  backToList() { if (!this.busy) this.browse(); }

  /** Off the list by its arrow, to the island's own first screen. */
  leaveList() { this.browsing = false; }

  private browse() {
    this.clear();
    // They are all in the list he is now looking at.
    this.queue = [];
    this.browsing = true;
    this.emit();
  }

  /** A notice picked out of the list: its card, with no sound and no timer. */
  open(n: JarvisNotice) {
    this.clear();
    this.answered.add(n.id);
    this.fromInbox = true;
    this.shownAt = Date.now();
    this.current = n;
    this.emit();
  }

  /** A line of the panel: its own card, with what can be done about it. */
  openItem(i: JarvisItem) {
    this.open(itemNotice(i));
    this.lastOpened = i.id;
    if (i.source.kind === "notice") return;
    this.item = i;
    this.emit();
  }

  /** The day as it is now, made of what was already read. */
  openSummary() {
    this.clear();
    const now = Date.now();
    this.fromInbox = true;
    this.day = this.summary(minuteOf(now) >= this.settings.eveningAt, now, true);
    this.emit();
  }

  /** Off the list. Nothing changes in Jarvis. */
  dismissItem(i: JarvisItem) { this.markRead([i]); }
  markAllRead(c: JarvisColor) { this.markRead(this.items(c)); }

  private markRead(items: JarvisItem[]) {
    const gone = new Set(items.filter(canBeRead).map((i) => i.id)), listed = new Set(this.inbox.map((n) => n.id));
    // His own list says when the others end; the rest only this mark hides.
    this.setMarked(new Set([...this.marked, ...[...gone].filter((id) => !listed.has(id))]));
    for (const id of gone) this.answered.add(id);
    this.forget((n) => gone.has(n.id));
  }

  private dismiss(n: JarvisNotice) { this.forget((x) => x.id === n.id); }

  private forget(gone: (n: JarvisNotice) => boolean) {
    for (const n of this.inbox) if (gone(n)) this.answered.add(n.id);
    this.queue = this.queue.filter((n) => !gone(n));
    this.setInbox(this.inbox.filter((n) => !gone(n)));
    this.emit();
  }

  // ── Asking ──────────────────────────────────────────────────────────────────

  private arm(seconds: number) {
    window.clearTimeout(this.poll);
    if (!this.enabled || !this.island || this.previewing) return;
    this.poll = window.setTimeout(() => void this.ask(), seconds * 1000);
  }

  /** One of the questions, parsed; null when he did not answer it. */
  private async get(path: string): Promise<unknown> {
    try {
      return JSON.parse(await Bridge.jarvisGet(path));
    } catch {
      return null;
    }
  }

  private async post(path: string, body: Record<string, unknown>): Promise<string | null> {
    try {
      return await Bridge.jarvisPost(path, body);
    } catch {
      return null;
    }
  }

  private async tool(name: string, args: Record<string, unknown>): Promise<JarvisReply | null> {
    const answer = await this.post("/api/tool", { ...args, name });
    return answer === null ? null : new JarvisReply(answer);
  }

  private async ask() {
    if (!this.enabled || this.polling) return;
    this.polling = true;
    // Once he is known to be away he stays so until he answers, instead of
    // waking on the screen for a second at every try.
    if (this.link === "off") {
      this.setLink("trying");
      this.emit();
    }
    try {
      const [map, fresh, faults, masks, contacted, tracks, comments] = await Promise.all([
        ...["/api/graph", "/api/novos", "/api/erros", "/api/mascaras", "/api/acompanhamentos", "/api/rastreio"]
          .map((p) => this.get(p)),
        this.listComments()]);
      const graph = map === null ? null : parseGraph(map);
      await this.heard(graph && {
        ...graph,
        arrivals: fresh === null ? null : parseArrivals(fresh, graph.cases),
        faults: faults === null ? null : parseFaults(faults),
        masks: masks === null ? null : parseMasks(masks),
        comments: comments === null ? null : parseComments(comments),
        tracks: tracks === null ? null : parseTracks(tracks),
        contacted: contacted === null ? null : parseContacted(contacted),
      });
    } finally {
      this.polling = false;
      this.arm((isOpenHour(this.settings, Date.now()) ? POLL_MS : QUIET_POLL_MS) / 1000);
      this.emit();
    }
  }

  /** He lists these through a tool, and only lists: nothing is written. */
  private async listComments(): Promise<unknown> {
    const late = new Promise<null>((done) => { window.setTimeout(() => done(null), COMMENTS_MS); });
    return parse(await Promise.race([this.post("/api/tool", { name: "comentarios_pendentes", acao: "listar" }), late]));
  }

  private async heard(next: JarvisReading | null) {
    if (!this.enabled) return;
    if (!next) return this.setLink("down");
    if (this.me === "" || this.searchesAlone === null) await this.askSettings();
    if (!this.enabled) return;
    this.setLink("up");
    this.reading = filledFrom(next, this.reading);
    const now = Date.now();
    const news = jarvisNews(next, this.seen, this.settings, this.me, now);
    await this.askMeetings(now);
    if (!this.enabled) return;
    const today = dayKey(now);
    this.seen.meetings = Object.fromEntries(Object.entries(this.seen.meetings).filter(([key]) => key.startsWith(today)));
    const due = summaryDue(this.settings, this.seen, now);
    if (due.evening) this.seen.eveningDay = today;
    else if (due.morning) this.seen.morningDay = today;
    this.saveSeen();
    // A verdict asked for on this card comes back in the map, and is not news.
    const isNew = (n: JarvisNotice) =>
      !(n.kind === "audit" && now - (this.auditedHere.get(n.caseID) ?? 0) < 600_000);
    const cards = news.cards.filter(isNew);
    this.keep([...cards, ...news.quiet.filter(isNew)], now);
    this.setMarked(prunedRead(this.marked, next, now));
    this.queue.push(...cards.filter((n) =>
      !this.marked.has(boardID(n)) && this.current?.id !== n.id && !this.queue.some((q) => q.id === n.id)));
    if (due.morning || due.evening) {
      this.nextDay = this.summary(due.evening, now);
      this.saveSeen();
    }
    this.showNext();
  }

  /** What his panel has a tab for is already there; the rest waits in the list. */
  private keep(list: JarvisNotice[], now: number) {
    this.setInbox(inboxAdding(list.filter((n) => OTHER_KINDS.has(n.kind)), this.inbox, now));
  }

  /** Whose machine it is, and Jarvis's own switch. */
  async askSettings() {
    const [signature, switches] = await Promise.all([this.get("/api/assinatura"), this.get("/api/automacoes")]);
    if (signature !== null) this.me = asText(asObject(signature).nome);
    if (switches !== null) this.readSwitch(switches);
    this.emit();
  }

  private readSwitch(answer: unknown) {
    const items = asObject(answer).itens;
    const mine = Array.isArray(items) ? items.map(asObject).find((i) => i.chave === "esteira") : undefined;
    if (mine) this.setSearch(typeof mine.ligado === "boolean" ? mine.ligado : null);
  }

  /**
   * The one switch here that changes Jarvis himself: it is his, and it is only
   * ever moved by the click in Settings.
   */
  async setSearchesAlone(on: boolean) {
    const before = this.searchesAlone;
    this.setSearch(on);
    this.emit();
    if (await this.post("/api/automacoes", { chave: "esteira", ligado: on }) === null) this.setSearch(before);
    const now = await this.get("/api/automacoes");
    if (now !== null) this.readSwitch(now);
    this.emit();
  }

  /**
   * The minutes and the recording of today's meetings, which only the calendar
   * knows about: asked for at most every quarter of an hour.
   */
  private async askMeetings(now: number) {
    const s = this.settings;
    if (!(tells(s, "minutes", now) || tells(s, "recording", now)) || now - this.meetingsAsked < MEETINGS_MS) return;
    const meetings = meetingsToCheck(this.reading, this.seen, now);
    if (!meetings.length) return;
    this.meetingsAsked = now;
    for (const m of meetings.slice(0, 4)) {
      const reply = await this.tool("reunioes_descricao", { cliente: m.code });
      if (!this.enabled) return;
      if (!reply || reply.failed) continue;
      const all = Array.isArray(reply.card.reunioes) ? reply.card.reunioes.map(asObject) : [];
      const mine = all.find((r) => {
        const at = jarvisDate(r.quando);
        return at !== null && dayKey(at) === m.day && (m.time === "" || clockText(minuteOf(at)) === m.time);
      });
      const id = asText(asObject(mine?.ata).file_id);
      if (!mine || id === "") continue;
      const recording = asText(asObject(Array.isArray(mine.gravacoes) ? mine.gravacoes[0] : null).link) || null;
      const mark = recording === null ? "a" : "ag", key = meetingKey(m);
      if (this.seen.meetings[key] === mark) continue;
      this.seen.meetings[key] = mark;
      const kind: JarvisKind = recording === null ? "minutes" : "recording";
      const c = this.reading.cases.find((x) => x.id === m.caseID) ?? caseNamed(this.reading, m.code);
      if (!tells(s, kind, now) || !covers(c, s, this.me)) continue;
      const n = notice(`${kind}|${key}`, kind, {
        caseID: c?.id ?? "", code: m.code, system: c?.system ?? "", name: c?.name ?? m.name, hex: "#49B47F",
        profile: c?.profile ?? null,
        about: t("Today's meeting, %@", shortTime(m.time)),
        minutesURL: `https://docs.google.com/document/d/${id}`,
        recordingURL: recording,
      });
      this.keep([n], now);
      if (isOpenHour(s, now) && !isPaused(s, now)) this.queue.push(n);
      else this.seen.held[kind] = (this.seen.held[kind] ?? 0) + 1;
    }
  }

  // ── One card at a time ──────────────────────────────────────────────────────

  private showNext() {
    if (!this.enabled || (!this.nextDay && !this.queue.length && !this.pinned)) return;
    // Not on top of a card being read, his or anyone's.
    if (State.mode === "expanded" || this.taken()) return this.later(20);
    if (this.nextDay) {
      if (this.busy) return this.later(20);
      const next = this.nextDay;
      this.nextDay = null;
      this.showDay(next);
    } else if (!this.pinned && !this.busy) {
      const n = this.queue.shift();
      if (n) this.begin(n);
    } else this.present();
  }

  private later(seconds: number) {
    window.clearTimeout(this.advance);
    this.advance = window.setTimeout(() => this.showNext(), seconds * 1000);
  }

  private begin(n: JarvisNotice) {
    this.clear();
    this.current = n;
    this.pinned = this.settings.hold === "untilClosed";
    this.present();
  }

  private showDay(next: JarvisDay) {
    // A card he pinned is not taken from him; the summary waits behind it.
    if (this.pinned && this.current) this.queue.unshift(this.current);
    this.clear();
    this.day = next;
    this.pinned = true;
    this.present();
  }

  private present() {
    if (this.settings.playsSound) Sound.play("blip");
    this.bringBack();
  }

  /** Back to the island without a sound, for a card already begun. */
  private bringBack() {
    this.shownAt = Date.now();
    this.emit();
    this.onDue?.();
  }

  /** The island closed, on whatever it was showing. */
  islandFolded() {
    // What reached the list while he was looking at it was seen there.
    if (this.browsing) {
      this.queue = [];
      this.browsing = false;
    }
    const idle = !this.pinned && !this.busy && this.phase.kind === "offer";
    // And one he opened from there goes back to it, without a reminder.
    if (this.fromInbox && idle) this.clear();
    const n = this.current, wait = REMIND_SECONDS[this.settings.remind];
    if (n && idle && !n.reminded && wait !== null && Date.now() - this.shownAt > 1000) {
      const again = { ...n, reminded: true };
      window.setTimeout(() => {
        if (!this.enabled || this.answered.has(again.id)) return;
        this.queue.push(again);
        this.showNext();
      }, wait * 1000);
    }
    if (this.pinned || this.nextDay || this.queue.length) this.later(1.5);
  }

  /** He acted on the notice: it is off the list, and not asked about again. */
  private resolve() {
    if (!this.current) return;
    this.answered.add(this.current.id);
    this.dismiss(this.current);
  }

  /** The X and the close shortcut. The notice itself stays in the list: put
   *  away is not dealt with. */
  close() {
    if (this.current) this.answered.add(this.current.id);
    this.clear();
    this.emit();
  }

  private clear() {
    this.work += 1;
    this.current = null;
    this.day = null;
    this.item = null;
    this.mask = null;
    this.phase = OFFER;
    this.pinned = false;
    this.copied = false;
    this.fromInbox = false;
    this.browsing = false;
  }

  /** Every button that ends the card. */
  private finish() {
    this.resolve();
    this.clear();
    this.emit();
    this.onCollapse?.();
  }

  // ── The buttons ─────────────────────────────────────────────────────────────

  /**
   * The Jarvis page. He has no address for one client's sheet, so what happens
   * there starts from his front page.
   */
  openJarvis() {
    void Bridge.openUrl(this.base);
    if (!this.day) this.finish();
  }

  private openAddress(address: string | null | undefined): boolean {
    if (!address) return false;
    let url: URL;
    try {
      url = new URL(address, this.base);
    } catch {
      return false;
    }
    if (url.protocol !== "https:" && url.protocol !== "http:") return false;
    void Bridge.openUrl(url.href);
    return true;
  }

  /** Something opened in the browser: the card stays for the next step, or
   *  goes, as Settings says. */
  private afterOpening(next?: JarvisPhase) {
    this.resolve();
    if (!this.settings.staysOpenAfterProfile && !this.day) return this.finish();
    if (next) this.phase = next;
    this.pinned = true;
    this.bringBack();
  }

  openProfile() {
    const n = this.current;
    if (n) void this.openProfileAt(n.profile, n.system, { kind: "opened" });
  }

  /** A client in the day's summary. */
  openProfileOf(caseID: string) {
    const c = this.reading.cases.find((x) => x.id === caseID);
    if (c) void this.openProfileAt(c.profile, c.system, null);
  }

  private async openProfileAt(profile: string | null, system: string, next: JarvisPhase | null) {
    if (!profile) return this.openJarvis();
    const before = this.phase;
    const ticket = this.startWork(t("Opening the profile"), next === null);
    // Jarvis turns the session to the right unit first; a system he does not
    // do that for opens straight.
    const answer = await this.post("/api/abrir_ficha", { sistema: system, url: profile });
    if (this.work !== ticket) return;
    const o = asObject(parse(answer)), state = o.estado;
    const failed = t("Jarvis could not open this profile.");
    if (answer !== null && state !== "ok" && state !== "nao_se_aplica") {
      if (next) this.say(typeof o.mensagem === "string" ? o.mensagem : failed, false);
      return;
    }
    if (this.openAddress(typeof o.url === "string" && o.url !== "" ? o.url : profile)) {
      this.phase = before;
      this.afterOpening(next ?? undefined);
    } else this.say(failed, false);
  }

  openMinutes() { if (this.openAddress(this.current?.minutesURL)) this.afterOpening(); }
  openRecording() { if (this.openAddress(this.current?.recordingURL)) this.afterOpening(); }

  silenceStage() {
    const stage = this.current?.about;
    if (!stage) return;
    this.update((s) => { if (!s.stagesOff.includes(stage)) s.stagesOff.push(stage); });
    this.finish();
  }

  /** The Standby again tomorrow: today's is already counted as told. */
  tomorrow() { this.finish(); }

  async audit() {
    const n = this.current;
    if (!n) return;
    const ticket = this.startWork(t("Auditing"));
    const reply = await this.tool("auditoria_comercial", { cliente: n.code, ...(n.system ? { sistema: n.system } : {}) });
    if (this.work !== ticket) return;
    if (!reply) return this.noAnswer();
    const verdict = reply.text("veredito");
    if (reply.failed || (verdict !== "aprovado" && verdict !== "reprovado")) {
      return this.say(reply.says || t("Jarvis did not finish the audit."), false);
    }
    const good = verdict === "aprovado", now = Date.now();
    const reasons = Array.isArray(reply.card.motivos)
      ? reply.card.motivos.filter((r): r is string => typeof r === "string") : [];
    const next: JarvisNotice = {
      ...n, id: `audit|${n.caseID}|${now / 1000}`, kind: "audit", about: n.system, reasons, good,
      hex: good ? "#49B47F" : "#F4505E",
    };
    // The map will bring this same verdict on the next reading, and by then it
    // is not news.
    this.auditedHere.set(n.caseID, now);
    this.resolve();
    this.keep([next], now);
    this.current = next;
    this.settle(OFFER);
  }

  prepareTracking() {
    void this.readTracking((reply) => {
      const text = asObject(reply.card.mensagem).corpo;
      if (typeof text !== "string" || text === "") {
        return this.say(reply.speech || t("The message is not ready yet."), false);
      }
      this.pinned = true;
      this.settle({ kind: "draft", text });
    });
  }

  openInvoice() {
    const before = this.phase;
    void this.readTracking((reply) => {
      const url = asObject(reply.card.nota).url;
      if (!this.openAddress(typeof url === "string" ? url : null)) {
        return this.say(t("Jarvis did not find the invoice."), false);
      }
      this.phase = before;
      this.afterOpening();
    });
  }

  private async readTracking(then: (reply: JarvisReply) => void) {
    const n = this.current;
    if (!n) return;
    const ticket = this.startWork(t("Reading the profile"));
    const reply = await this.tool("rastreio_cliente", { cliente: n.code });
    if (this.work !== ticket) return;
    if (!reply) return this.noAnswer();
    if (reply.failed) return this.say(reply.says, false);
    then(reply);
  }

  copyDraft() {
    if (this.phase.kind === "draft") this.copy(this.phase.text, () => this.resolve());
  }

  copy(text: string, then: () => void = () => {}) {
    const ticket = this.work;
    void Bridge.copyMessageText(text).then(() => {
      if (this.work !== ticket) return;
      this.copied = true;
      then();
      this.emit();
    }).catch(() => {});
  }

  back() { this.settle(OFFER); }

  // The mask. Its text is always read from Jarvis on the way to any of these,
  // and approving hands back the very text and id that were read: if another
  // draft took its place meanwhile, Jarvis refuses.

  readMask() {
    const n = this.current;
    if (!n) return;
    void this.withMask(n).then((m) => {
      if (!m) return;
      this.pinned = true;
      this.settle({ kind: "reading", text: m.text });
    });
  }

  askMask(action: JarvisMaskAction) {
    this.pinned = true;
    this.phase = { kind: "confirm", action };
    this.emit();
  }

  async confirmMask() {
    const n = this.current;
    if (!n || this.phase.kind !== "confirm") return;
    const client = { cliente: n.code };
    switch (this.phase.action) {
      case "approve": {
        const m = await this.withMask(n);
        if (!m) return;
        const ticket = this.startWork(t("Approving"));
        const ok = await this.run("aprovar_mascara", { ...client, id: m.id, texto: m.text, ao_painel: true }, ticket);
        if (!ok || this.work !== ticket) return;
        this.phase = { kind: "working", label: t("Filling in the panel") };
        this.emit();
        await this.run("preparar_registros", client, ticket, true);
        return;
      }
      case "redo":
        await this.run("criar_gem_api", client, this.startWork(t("Redoing the mask")), true);
        return;
      case "discard":
        await this.run("descartar_mascara", client, this.startWork(t("Discarding")), true);
    }
  }

  private async withMask(n: JarvisNotice): Promise<{ id: string; text: string } | null> {
    if (this.mask?.client === n.code) return this.mask;
    const ticket = this.startWork(t("Reading the mask"));
    const reply = await this.tool("mascara_pendente", { cliente: n.code });
    if (this.work !== ticket) return null;
    if (!reply) {
      this.noAnswer();
      return null;
    }
    const given = reply.card.mascara_id;
    const id = given === undefined || given === null ? "" : String(given), text = reply.text("mascara");
    if (reply.failed || id === "" || text === "") {
      this.say(reply.says || t("Jarvis no longer has this mask."), false);
      return null;
    }
    this.mask = { client: n.code, id, text };
    return this.mask;
  }

  /** Runs one of the tools that write, and says how it ended. */
  private async run(name: string, args: Record<string, unknown>, ticket: number, tellsSuccess = false): Promise<boolean> {
    const reply = await this.tool(name, args);
    if (this.work !== ticket) return false;
    if (!reply) {
      this.noAnswer();
      return false;
    }
    if (reply.failed) {
      this.say(reply.says || t("Jarvis could not do this."), false);
      return false;
    }
    this.mask = null;
    this.settled();
    if (tellsSuccess) this.say(reply.says || t("Done."), true);
    return true;
  }

  /** Dealt with in Jarvis: off the panel now, and he is asked again for the rest. */
  private settled() {
    if (this.current) this.setMarked(new Set([...this.marked, boardID(this.current)]));
    this.resolve();
    this.arm(2);
  }

  /** The follow-up of a client on Standby. Jarvis says himself when he cannot:
   *  it is prepared there, and sent from there. */
  followUp() {
    const n = this.current;
    if (n) this.runSimple("preparar_follow_pendencia", { cliente: n.code }, t("Preparing the follow-up"));
  }

  askComment() {
    this.pinned = true;
    this.phase = { kind: "confirmComment" };
    this.emit();
  }

  async confirmComment() {
    const source = this.item?.source;
    if (this.phase.kind !== "confirmComment" || source?.kind !== "comment") return;
    const ticket = this.startWork(t("Trying again"));
    const reply = await this.tool("comentarios_pendentes", { acao: "tentar", id: source.of.id });
    if (this.work !== ticket) return;
    if (!reply) return this.noAnswer();
    const went = asObject(reply.card.tentativa).ok === true;
    if (went) this.settled();
    this.say(reply.says || (went ? t("Done.") : t("Jarvis could not do this.")), went);
  }

  restoreSession() { this.runSimple("restaurar_sessoes", {}, t("Restoring the session")); }

  retryTask() {
    const n = this.current;
    if (n) this.runSimple(n.about, n.code === "" ? {} : { cliente: n.code }, t("Trying again"));
  }

  openTab(tab: string) { this.runSimple("abrir_abas", { quais: [tab] }, t("Opening the tab")); }

  private runSimple(name: string, args: Record<string, unknown>, label: string) {
    void this.run(name, args, this.startWork(label), true);
  }

  // How an action goes

  private startWork(label: string, quiet = false): number {
    this.work += 1;
    if (!quiet) {
      this.phase = { kind: "working", label };
      this.emit();
    }
    return this.work;
  }

  /** An action ended: the card has its time again, from now. */
  private settle(next: JarvisPhase) {
    this.phase = next;
    this.bringBack();
  }

  private say(text: string, good: boolean) { this.settle({ kind: "said", text, good }); }
  private noAnswer() { this.say(t("Jarvis did not answer. Is it open?"), false); }

  // ── The Ato chip ────────────────────────────────────────────────────────────

  private stageMemo: { id: string; reading: JarvisReading; stage: { name: string; hex: string } } | null = null;

  /**
   * The stage of whoever wrote, for the native Ato card. Null when there is
   * nothing to say: Jarvis off, or not read yet.
   */
  stageFor(message: InboxMessage): { name: string; hex: string } | null {
    if (!this.enabled || message.source !== "ato" || !tells(this.settings, "ato", Date.now())) return null;
    if (!this.reading.cases.length) return null;
    const memo = this.stageMemo;
    if (memo?.id === message.id && memo.reading === this.reading) return memo.stage;
    const stage = stageOf([message.sender, message.channel ?? ""], this.reading.cases)
      ?? { name: t("Stage not found"), hex: STAGE_GRAY };
    this.stageMemo = { id: message.id, reading: this.reading, stage };
    return stage;
  }

  // ── The day ─────────────────────────────────────────────────────────────────

  private summary(evening: boolean, now: number, asked = false): JarvisDay {
    const r = this.reading, s = this.settings, me = this.me;
    const today = dayKey(now), start = dayStart(now), from = evening ? start : dayStart(now, -1);
    const first = (x: string) => x.split(" ")[0] ?? "";
    const short = (rows: JarvisDayRow[], empty: string) =>
      !rows.length ? [dayRow(empty)]
        : rows.length <= 3 ? rows : [...rows.slice(0, 2), dayRow(t("and %lld more", rows.length - 2))];
    const clients = (n: number) => (n === 1 ? t("1 client") : t("%lld clients", n));
    const caseOf = (id: string) => r.cases.find((c) => c.id === id);

    const fresh = (r.arrivals ?? []).filter((a) => (a.at ?? 0) >= from);
    const freshRows = fresh.map((a) =>
      dayRow(`${a.name}, ${a.stage}`, first(caseOf(a.caseID)?.owners[0] ?? ""), a.caseID));
    const meetings = r.meetings.filter((m) => m.day === today).sort((a, b) => (a.time < b.time ? -1 : a.time > b.time ? 1 : 0));
    const over = (at: number | null) => at !== null && at <= now;
    const held = meetings.filter((m) => over(m.starts));
    const meetingRows = meetings.map((m) => {
      let side = caseOf(m.caseID)?.stage ?? "";
      if (evening && over(m.starts)) {
        const mark = this.seen.meetings[meetingKey(m)];
        side = mark === "ag" ? t("minutes and recording") : mark === "a" ? t("minutes ready") : t("no minutes yet");
      }
      return dayRow(`${shortTime(m.time)}, ${m.name}`, side, m.caseID);
    });
    const masks = r.masks ?? [];
    const since = (at: number) => {
      const day = dayStart(at);
      if (day === start) return t("since %@", shortTime(clockText(minuteOf(at))));
      if (day === dayStart(now, -1)) return t("since yesterday");
      const d = new Date(at), two = (n: number) => String(n).padStart(2, "0");
      const dm = [two(d.getDate()), two(d.getMonth() + 1)];
      // In the island's language, not the system's.
      return t("since %@", (language() === "en" ? dm.reverse() : dm).join("/"));
    };
    const maskRows = masks.map((m) => {
      const c = caseNamed(r, m.client);
      return dayRow(c?.name ?? m.client, m.at === null ? "" : since(m.at), c?.id ?? "");
    });
    const late = overdue(r, s, me, now).length;
    const failed = r.cases.filter((c) => c.audit?.approved === false && c.stage !== STAGE_DONE && covers(c, s, me)).length;
    const waiting = uncontacted(r, s, me)?.length ?? 0;
    const needs: JarvisDayRow[] = [];
    if (late > 0) needs.push(dayRow(t("Standby overdue"), clients(late)));
    if (failed > 0) needs.push(dayRow(t("Audit failed"), clients(failed)));
    if (waiting > 0) needs.push(dayRow(t("No contact marked"), clients(waiting)));
    for (const kind of ["session", "task"] as const) {
      const n = this.seen.held[kind] ?? 0;
      if (n > 0) needs.push(dayRow(t(JARVIS_KIND_TITLE[kind]), String(n)));
    }
    // Looking is not being told: the next summary still counts them.
    if (!asked) this.seen.held = {};
    if (evening) {
      const tomorrow = dayKey(dayStart(now, 1));
      const next = r.meetings.filter((m) => m.day > today)
        .sort((a, b) => (`${a.day} ${a.time}` < `${b.day} ${b.time}` ? -1 : 1))[0];
      if (next?.day === tomorrow) needs.push(dayRow(t("First meeting"), shortTime(next.time)));
    }
    const count = late + failed + waiting;
    return {
      evening, asked, clock: shortTime(clockText(minuteOf(now))),
      numbers: [
        { value: fresh.length, label: fresh.length === 1 ? t("new client") : t("new clients") },
        evening ? { value: held.length, label: held.length === 1 ? t("meeting held") : t("meetings held") }
          : { value: meetings.length, label: meetings.length === 1 ? t("meeting today") : t("meetings today") },
        { value: masks.length, label: masks.length === 1 ? t("mask to review") : t("masks to review") },
        { value: count, label: count === 1 ? t("needs you") : t("need you") },
      ],
      columns: [
        { title: evening ? t("Arrived today") : t("New clients"),
          rows: short(freshRows, evening ? t("No new client today") : t("No new client since yesterday")) },
        { title: t("Today's meetings"), rows: short(meetingRows, t("No meeting today")) },
        { title: t("Masks to review"), rows: short(maskRows, t("None waiting")) },
        { title: evening ? t("Left for tomorrow") : t("Needs you"),
          rows: needs.length ? needs.slice(0, 4) : [dayRow(t("Nothing waiting"))] },
      ],
    };
  }

  // ── A look at the cards ─────────────────────────────────────────────────────

  /** Made-up notices, for dev/jarvis-preview: nothing is saved and nobody is asked. */
  seedForPreview() {
    this.previewing = true;
    this.loaded = true;
    this.enabled = true;
    this.link = "up";
    this.base = "http://127.0.0.1:9";
  }

  preview(n: JarvisNotice | null, day: JarvisDay | null = null, phase: JarvisPhase = OFFER, pinned = false) {
    if (!this.previewing) return;
    this.link = "up";
    this.clear();
    this.current = n;
    this.day = day;
    this.phase = phase;
    this.pinned = pinned || day !== null;
    this.bringBack();
  }

  /** The panel itself, one of its colours, or a line of it opened. */
  previewBoard(
    r: JarvisReading, list: JarvisNotice[] = [],
    { color = null, opening, down = false }: { color?: JarvisColor | null; opening?: string; down?: boolean } = {},
  ) {
    if (!this.previewing) return;
    this.reading = r;
    this.link = down ? "down" : "up";
    this.setInbox(list);
    this.color = color;
    this.browse();
    const line = opening && this.board.find((i) => i.id.startsWith(opening));
    if (line) this.openItem(line);
    this.onDue?.();
  }
}

export const Jarvis = new JarvisStore();
