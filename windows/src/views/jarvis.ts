// Jarvis on the island: a notice with its buttons, the day's summary, and what
// his button opens, his own notices panel in its four colours — ports of
// JarvisNoticeView.swift and JarvisInboxView.swift, to the same measures.
//
// What a card says and offers is described once (`describe`) and read twice: by
// the view that draws it, and by the island, which has to be tall enough
// before it does.

import { Jarvis, type JarvisDay, type JarvisDayColumn, type JarvisDayRow, type JarvisMaskAction } from "../core/jarvisStore";
import {
  JARVIS_COLORS, JARVIS_COLOR_HEX, canBeRead, clears, itemHex, type JarvisColor, type JarvisItem,
} from "../core/jarvisBoard";
import { READ_ONLY_TOOLS, STAGE_STANDBY, dayStart, tabIn, type JarvisNotice, type JarvisTrack } from "../core/jarvisRules";
import type { BotStateName } from "../core/layout";
import { State } from "../core/state";
import { language, t } from "../core/i18n";
import { createJarvis } from "../mochi/jarvisLive";
import { clear, dot, h, measureBodyHeight, svg } from "./dom";
import { ICONS } from "./icons";
import { messageAgo } from "./integrations";
import { card, stack, type ViewActions, type ViewHost } from "./views";

interface Action { title: string; look?: "primary" | "hot"; run: () => void }

export interface JarvisCard {
  hex: string;
  who: string;
  about: string;
  body: string | null;
  bodyLines: number;
  reasons: string[];
  text: string | null;
  link: Action | null;
  rows: Action[][];
  mood: BotStateName;
  height: number;
}

const UNKNOWN_CARRIER = "transportadora_desconhecida";
const overdueText = (count: number) =>
  count === 1 ? t("1 client is past the return date.") : t("%lld clients are past the return date.", count);
const trackingText = (n: JarvisNotice) => n.good ? t("Invoice and carrier found.")
  : n.detail === UNKNOWN_CARRIER ? t("The carrier was not recognized.") : t("Something is missing from the Toletus profile.");

/** The four things a draft can become. Three of them ask twice. */
function maskRows(armed: JarvisMaskAction | null): Action[][] {
  const one = (action: JarvisMaskAction, title: string): Action => armed === action
    ? { title: t("Confirm"), look: "hot", run: () => void Jarvis.confirmMask() }
    : { title, look: action === "approve" && !armed ? "primary" : undefined, run: () => Jarvis.askMask(action) };
  return [
    [one("approve", t("Approve and take to the panel")), one("redo", t("Redo through the API"))],
    [{ title: t("Build in web Gem"), run: () => Jarvis.openJarvis() }, one("discard", t("Discard"))],
  ];
}

/** His tools are named in Portuguese without its accents. */
const ACCENTS: Record<string, string> = {
  mascara: "máscara", mascaras: "máscaras", descricao: "descrição", sessao: "sessão", sessoes: "sessões",
  conexao: "conexão", pendencia: "pendência", pendencias: "pendências", comentario: "comentário",
  comentarios: "comentários", reuniao: "reunião", reunioes: "reuniões", gravacao: "gravação",
  historico: "histórico", implantacao: "implantação", aprovacao: "aprovação",
};
const capitalized = (words: string) => words.slice(0, 1).toUpperCase() + words.slice(1);

/** Jarvis's name for a tool, readable: "copiar_mascara" → "Copy mask". */
export function taskName(tool: string): string {
  switch (tool) {
    case "": return "Jarvis";
    case "criar_gem": return t("Create mask");
    case "enviar_whatsapp": return t("Send WhatsApp");
    case "preparar_registros": return t("Fill in the panel");
    case "auditoria_comercial": return t("Audit");
    case "copiar_mascara": return t("Copy mask");
    case "preparar_rastreio": return t("Prepare tracking");
    case "preparar_whatsapp": return t("Prepare WhatsApp");
    case "preparar_email": return t("Prepare email");
    case "rastreio_cliente": return t("Read tracking");
    case "abrir_abas": return t("Open tabs");
    case "reunioes_descricao": return t("Read meetings");
    case "comentar_tag": return t("Comment with a tag");
  }
  return capitalized(tool.split("_").map((word) => ACCENTS[word] ?? word).join(" "));
}

// ── The words of his panel ────────────────────────────────────────────────────

function colorName(c: JarvisColor): string {
  switch (c) {
    case "standby": return STAGE_STANDBY;
    case "arrived": return t("New arrivals");
    case "fault": return t("Errors");
    case "todo": return t("To Do");
  }
}

const daysTo = (at: number) => Math.round((dayStart(at) - dayStart(Date.now())) / 86_400_000);
/** In the island's language, not the system's. */
const written = (at: number) => new Intl.DateTimeFormat(language(), { day: "2-digit", month: "2-digit" }).format(at);
/** "yesterday" and "tomorrow" have a name; "the day before yesterday" is longer
 *  than its number. */
const relative = (days: number) =>
  new Intl.RelativeTimeFormat(language(), { style: "short", numeric: Math.abs(days) <= 1 ? "auto" : "always" }).format(days, "day");

/** The heading its line is under. */
function heading({ group }: JarvisItem): string {
  if (group.startsWith("stage|")) return group.slice(6);
  if (group.startsWith("day|")) {
    const day = Number(group.slice(4)), ago = daysTo(day);
    return ago === 0 || ago === -1 ? capitalized(relative(ago)) : written(day);
  }
  switch (group) {
    case "late": return t("Overdue returns");
    case "soon": return t("Upcoming returns");
    case "masks": return t("Mask waiting for approval");
    case "comments": return t("Comments waiting for the panel");
    case "tracking": return t("Tracking stuck");
    default: return t("Other notices");
  }
}

/** Beside the name, in small. */
function matter(i: JarvisItem): string {
  switch (i.source.kind) {
    case "standby":
      return i.at === null ? "" : i.group === "late" ? t("was due %@", written(i.at)) : t("due %@", written(i.at));
    case "arrival": return t("new client");
    case "fault": return taskName(i.source.of.tool);
    case "mask": return t("mask");
    case "comment": return t("comment");
    case "track": return t("tracking");
    case "notice": return noticeMatter(i.source.of);
  }
}

/** What happened, in one line. The card repeats it. */
function line(i: JarvisItem): string {
  switch (i.source.kind) {
    case "standby": return i.group === "late" ? t("Past the return date.") : t("Return booked, still within the time.");
    case "arrival":
      return i.trouble === "audit" ? t("Entered the stage, but the audit failed.")
        : i.trouble === "error" ? t("Entered the stage, but there was an error.") : t("Entered %@.", i.source.of.stage);
    case "fault": return i.source.of.message || i.source.of.code;
    case "mask":
      return i.trouble ? t("Ready to read, but there was an error with this client.") : t("Ready for you to read and approve.");
    case "comment": return t("The comment did not reach the panel.");
    case "track": return trackLine(i.source.of);
    case "notice": return noticeLine(i.source.of);
  }
}

/** Beside the name on its card. */
function note(i: JarvisItem): string {
  switch (i.source.kind) {
    case "standby": {
      if (i.group !== "late") return t("Standby, on time");
      const since = i.source.of.standbySince;
      return since === null ? STAGE_STANDBY : t("Standby, entered %@", relative(daysTo(since)));
    }
    case "arrival": return t("New in %@", i.source.of.stage);
    case "fault": {
      const what = taskName(i.source.of.tool), { times } = i.source.of;
      return times === 1 ? t("Error in “%@”, happened once", what) : t("Error in “%@”, %lld times", what, times);
    }
    case "mask": return t("Mask waiting for approval");
    case "comment": return t("Comment waiting for the panel");
    case "track": return t("Tracking stuck");
    case "notice": return i.source.of.about;
  }
}

/** The line, and for what stopped, Jarvis's own reason. */
function story(i: JarvisItem): string {
  if (i.source.kind === "comment" && i.source.of.reason) return `${line(i)} ${i.source.of.reason}`;
  if (i.source.kind === "track" && i.source.of.sources.length) {
    return `${line(i)} ${i.source.of.sources.map((s) => `${s.name}: ${s.says}`).join(" · ")}`;
  }
  return line(i);
}

const COLOR_MOOD: Record<JarvisColor, BotStateName> = {
  standby: "idle", arrived: "finished", fault: "error", todo: "approval",
};

/** "35 min ago", "yesterday", "in 3 days". */
function when(i: JarvisItem): string {
  if (i.at === null) return "";
  const now = Date.now(), days = daysTo(i.at);
  if (i.color === "standby") {
    if (days !== 0 || i.at <= now) return relative(days);
    const minutes = Math.max(1, Math.floor((i.at - now) / 60_000));
    const say = new Intl.RelativeTimeFormat(language(), { style: "short", numeric: "always" });
    return minutes < 60 ? say.format(minutes, "minute") : say.format(Math.floor(minutes / 60), "hour");
  }
  return days === 0 || now - i.at < 86_400_000 ? messageAgo(i.at) : relative(days);
}

/** What goes to whoever looks after Jarvis. */
function details(i: JarvisItem): string {
  if (i.source.kind !== "fault") return "";
  const f = i.source.of;
  const at = new Intl.DateTimeFormat(language(),
    { day: "2-digit", month: "2-digit", year: "numeric", hour: "2-digit", minute: "2-digit" }).format(f.last * 1000);
  const rows: [string, string][] = [
    [t("Tool"), f.tool], [t("Code"), f.code], [t("Phase"), f.phase],
    [t("Clients"), (f.clients.length ? f.clients : [f.client]).filter((c) => c !== "").join(", ")],
    [t("When"), f.times === 1 ? at : `${at} (${f.times}×)`], [t("Message"), f.message], [t("Arguments"), f.arguments],
  ];
  return rows.filter(([, value]) => value !== "").map(([name, value]) => `${name}: ${value}`).join("\n");
}

function trackLine({ state, carrier }: JarvisTrack): string {
  switch (state) {
    case "divergente": return t("The invoice and the comment name different products.");
    case "nota_a_conferir": return t("The invoice is attached, waiting for your check.");
    case "nota_inconsistente": return t("The invoice is marked as inconsistent.");
    case "sem_numero": return t("The carrier is known, but the invoice has no number.");
    case UNKNOWN_CARRIER:
      return carrier === "" ? t("The carrier was not recognized.") : t("“%@” is not in Jarvis's list of carriers.", carrier);
    default: return t("Tracking stopped and did not move on.");
  }
}

/** The notices his panel has no tab for keep the words they were told in. */
function noticeMatter(n: JarvisNotice): string {
  switch (n.kind) {
    case "audit": return t("audit");
    case "stage": return t("stage");
    case "minutes": return t("minutes");
    case "recording": return t("recording");
    case "tracking": return t("tracking");
    default: return "";
  }
}

function noticeLine(n: JarvisNotice): string {
  switch (n.kind) {
    case "audit":
      return n.good ? t("Passed, nothing pending.")
        : n.reasons.length ? t("Failed: %@", n.reasons.join(" · ")) : t("Audit failed");
    case "stage": return t("Left %@, now in %@.", n.detail, n.about);
    case "minutes": return t("The meeting's minutes are in Drive.");
    case "recording": return t("The recording and the minutes are ready.");
    case "tracking": return trackingText(n);
    default: return n.about;
  }
}

const REASON_LINES = 5;
/** 13 px at the ruler's 1.35. */
const REASON_LINE = 17.55;

/** The island a list of reasons needs. One reason fits the usual card. */
function reasonsHeight(reasons: string[], hasBody: boolean): number {
  const width = 640 - 20 - 116 - 16 - 12;
  const lists = reasons.reduce((sum, r) =>
    sum + Math.min(measureBodyHeight(r, width), Math.ceil(REASON_LINE * REASON_LINES)) + 6, 0);
  // Header row, buttons and the paddings around them.
  const natural = 62 + 8 + 15 + lists + 6 + 29 + (hasBody ? 22 : 0);
  return natural <= 152 ? 160 : Math.min(natural + 20, 620);
}

/** A line of his panel: what it says there, and what can be done from here. */
function dress(c: JarvisCard, i: JarvisItem) {
  Object.assign(c, {
    hex: itemHex(i), who: i.name, about: note(i), body: story(i), mood: i.trouble ? "error" : COLOR_MOOD[i.color],
    reasons: [], link: null, height: 160,
  });
  // He has no address for one client's sheet: the map opens whole.
  const map = (look?: "primary"): Action => ({ title: t("See on the map"), look, run: () => Jarvis.openJarvis() });
  switch (i.source.kind) {
    case "standby":
      c.rows = [[{ title: t("Ask for what's pending"), look: "primary", run: () => Jarvis.followUp() }, map()]];
      break;
    case "fault":
      c.rows = [[{ title: Jarvis.copied ? t("Copied") : t("Copy details"), look: "primary", run: () => Jarvis.copy(details(i)) },
        map()]];
      break;
    case "mask":
      c.rows = [[{ title: t("Read and approve"), look: "primary", run: () => Jarvis.readMask() },
        { title: t("Discard"), run: () => Jarvis.askMask("discard") }]];
      break;
    case "comment":
      c.rows = [[{ title: t("Try again"), look: "primary", run: () => Jarvis.askComment() }]];
      break;
    default:
      c.rows = [[map("primary")]];
  }
}

/** What a card says and offers now: the notice, and how far he is with it. */
export function describe(n: JarvisNotice): JarvisCard {
  const c: JarvisCard = {
    hex: n.hex, who: n.name, about: n.about, body: null, bodyLines: 2, reasons: [], text: null, link: null, rows: [],
    mood: "idle", height: 160,
  };
  const openJarvis: Action = { title: t("Open Jarvis"), run: () => Jarvis.openJarvis() };
  const profile = (title = t("Open profile")): Action => ({ title, run: () => Jarvis.openProfile() });
  const first = (a: Action): Action => ({ ...a, look: "primary" });
  const minutes: Action = { title: t("Read minutes"), run: () => Jarvis.openMinutes() };
  const toJarvis = (title: string): Action => ({ title, look: "primary", run: () => Jarvis.openJarvis() });

  switch (n.kind) {
    case "arrival":
      c.body = t("New client in this stage.");
      c.mood = "finished";
      c.rows = [[{ title: t("Audit"), look: "primary", run: () => void Jarvis.audit() }, profile()]];
      break;
    case "audit":
      if (n.good) {
        c.about = t("Audit passed");
        c.body = t("Nothing pending.");
        c.mood = "finished";
        c.rows = [[{ title: t("Send 1st message"), look: "primary", run: () => void Jarvis.sendFirstMessage() }, profile()]];
      } else {
        c.about = n.about === "" ? t("Audit failed") : t("Audit failed, %@", n.about);
        c.mood = "error";
        c.reasons = n.reasons;
        c.rows = [[toJarvis(t("Ask Sales")), { title: t("Audit again"), run: () => void Jarvis.audit() }]];
      }
      break;
    case "stage":
      c.body = t("Left %@.", n.detail);
      c.rows = [[first(profile()), { title: t("Silence stage"), run: () => Jarvis.silenceStage() }]];
      break;
    case "minutes":
      c.body = t("The meeting's minutes are in Drive.");
      c.mood = "finished";
      c.rows = [[toJarvis(t("Create mask")), minutes]];
      break;
    case "recording":
      c.body = t("The recording and the minutes are ready.");
      c.mood = "finished";
      c.rows = [[toJarvis(t("Create mask")), { title: t("See recording"), run: () => Jarvis.openRecording() }, minutes]];
      break;
    case "mask":
      c.about = t("Mask waiting for approval");
      c.body = t("The draft is ready.");
      c.mood = "approval";
      c.height = 206;
      c.link = { title: t("Read the text"), run: () => Jarvis.readMask() };
      c.rows = maskRows(null);
      break;
    case "standby":
      c.who = STAGE_STANDBY;
      c.about = t("Today's summary");
      c.mood = "approval";
      c.body = overdueText(n.count);
      c.rows = [[toJarvis(t("Prepare follow-up for late clients")), { ...openJarvis, title: t("See list") },
        { title: t("Tomorrow"), run: () => Jarvis.tomorrow() }]];
      break;
    case "session":
      c.who = "Jarvis";
      c.about = n.about === "" ? t("Session") : t("%@ sign-in", n.about);
      c.mood = "error";
      c.body = t("The session expired. Audits will fail.");
      c.rows = [[{ title: t("Restore"), look: "primary", run: () => void Jarvis.restoreSession() }]];
      break;
    case "task": {
      if (c.who === "") c.who = "Jarvis";
      c.about = taskName(n.about);
      c.body = n.detail;
      c.mood = "error";
      // Only what reads is repeated from here; what writes or sends asks for
      // his yes in Jarvis.
      const row: Action[] = [READ_ONLY_TOOLS.has(n.about)
        ? { title: t("Try again"), look: "primary", run: () => void Jarvis.retryTask() } : first(openJarvis)];
      const tab = tabIn(n.detail, "");
      if (tab) row.push({ title: t("Open tab"), run: () => void Jarvis.openTab(tab) });
      c.rows = [row];
      break;
    }
    case "tracking":
      c.about = n.good ? t("Tracking ready") : t("Tracking stuck");
      c.body = trackingText(n);
      c.mood = n.good ? "finished" : "error";
      c.rows = [n.good
        ? [{ title: t("Prepare message"), look: "primary", run: () => Jarvis.prepareTracking() },
          profile(t("Open Toletus profile")), { title: t("See invoice"), run: () => Jarvis.openInvoice() }]
        : [first(profile(t("Open Toletus profile"))), openJarvis]];
      break;
    case "ato":
      break;
  }

  const { item, phase } = Jarvis;
  if (item) dress(c, item);
  const back = (title: string): Action => ({ title, run: () => Jarvis.back() });
  switch (phase.kind) {
    case "offer":
      break;
    case "working":
      Object.assign(c, { about: phase.label, mood: "working", reasons: [], link: null, rows: [], height: 160 });
      c.body = n.kind === "mask" || n.kind === "session" || n.kind === "task" || n.kind === "standby"
        ? t("One moment.") : t("Reading only, nothing is changed.");
      break;
    case "reading":
      Object.assign(c, { body: null, text: phase.text, height: 330, link: back(t("Collapse")) });
      c.rows = maskRows(null);
      break;
    case "draft":
      Object.assign(c, { about: t("Message ready"), mood: "finished", body: null, text: phase.text, height: 300, link: null });
      c.rows = [[{ title: Jarvis.copied ? t("Copied") : t("Copy text"), look: "primary", run: () => Jarvis.copyDraft() },
        profile(t("Open Toletus profile")), openJarvis]];
      break;
    case "confirm":
      c.body = phase.action === "approve" ? t("This approves it, records the meeting in the panel and closes the Backoffice contact. Confirm?")
        : phase.action === "redo" ? t("This uses the paid API, and what you edited is lost. Confirm?")
          : t("The draft will be thrown away. Confirm?");
      c.link = back(t("Back"));
      c.rows = maskRows(phase.action);
      c.height = 206;
      break;
    case "confirmComment": {
      if (item?.source.kind !== "comment") break;
      const words = item.source.of.text || item.source.of.client;
      c.body = t("Jarvis will write “%@” in the panel. Confirm?", words.length > 90 ? `${words.slice(0, 90)}…` : words);
      c.link = back(t("Back"));
      c.rows = [[{ title: t("Confirm"), look: "hot", run: () => void Jarvis.confirmComment() }]];
      c.height = 206;
      break;
    }
    case "sending":
      c.about = n.system === "" ? t("Sending the 1st message") : t("Sending the 1st message, %@", n.system);
      c.body = phase.step === "" ? t("One moment.") : phase.step.slice(0, 1).toUpperCase() + phase.step.slice(1);
      c.mood = "working";
      c.rows = phase.stops ? [[{ title: t("Cancel"), run: () => void Jarvis.stopMessage() }]] : [];
      break;
    case "again":
      c.body = phase.question;
      c.mood = "approval";
      c.link = back(t("Back"));
      c.rows = [[{ title: t("Send another"), look: "hot", run: () => void Jarvis.sendFirstMessage(true) }]];
      break;
    case "stopped":
      c.body = phase.text;
      c.mood = "idle";
      break;
    case "opened":
      c.mood = "idle";
      c.body = n.kind === "tracking" && n.good
        ? t("Profile open in the browser. Checked it? Prepare the message.") : t("Profile open in the browser.");
      c.reasons = n.reasons;
      break;
    case "said":
      Object.assign(c, {
        body: phase.text, mood: phase.good ? "finished" : "error", reasons: [], link: null, height: 160,
        hex: phase.good ? "#49B47F" : "#F4505E",
      });
      c.rows = [[first(openJarvis)]];
      if ((n.kind !== "standby" || item) && n.kind !== "session" && !phase.good) c.rows[0].push(back(t("Back")));
      // His whole sentence: what to check is often at its end.
      c.bodyLines = Math.min(5, Math.max(2, Math.round(measureBodyHeight(phase.text, 640 - 20 - 116 - 16) / REASON_LINE)));
      c.height += Math.ceil((c.bodyLines - 2) * REASON_LINE);
      break;
  }

  if (c.reasons.length) c.height = Math.max(c.height, reasonsHeight(c.reasons, c.body !== null));
  return c;
}

const DAY_HEIGHT = 400;
/** One height for the four together and for each of them: nothing jumps on the
 *  way in and out. */
const panelHeight = (n: number) => (n === 0 ? 160 : 340);

/** How much taller than the usual 160 what he shows is — `JarvisStore.extraHeight`. */
export function jarvisExtraHeight(): number {
  if (Jarvis.day) return DAY_HEIGHT - 160;
  return (Jarvis.current ? describe(Jarvis.current).height : panelHeight(Jarvis.board.length)) - 160;
}

// ── Drawing ───────────────────────────────────────────────────────────────────

function button(a: Action): HTMLElement {
  return h("button", { class: `btn ${a.look ?? "secondary"}`, onclick: a.run }, h("span", { text: a.title }));
}

/** Back to the list from what was opened out of it, or why the card is still here. */
function corner(): HTMLElement | null {
  if (Jarvis.fromInbox && !Jarvis.busy) {
    return h("button", { class: "jv-back", onclick: () => Jarvis.backToList() },
      svg(ICONS.chevronLeft, 11, { stroke: 2.4 }), t("Notices"));
  }
  return Jarvis.pinned ? h("span", { class: "jv-stays", text: t("Stays until you close it") }) : null;
}

/** The message list's row, with a line of the panel in it. The X is only in a
 *  colour's own list, and only on what leaves one by one. */
function boardRow(i: JarvisItem, inList: boolean): HTMLElement {
  const hex = itemHex(i);
  const el = h("div", { class: "msg-row", onclick: () => Jarvis.openItem(i) },
    h("div", { class: "msg-row-head" },
      dot(hex, 5),
      h("b", { text: i.name }),
      i.trouble ? h("span", { class: "msg-where jv-wrong", text: t("went wrong") })
        : h("span", { class: "msg-where", text: matter(i) }),
      h("span", { class: "msg-age", text: when(i) }),
      inList && clears(i) ? h("button", {
        class: "msg-clear", title: t("Take off the list"),
        onclick: (e: Event) => { e.stopPropagation(); Jarvis.dismissItem(i); },
      }, svg(ICONS.xmark, 8)) : null),
    h("div", { class: "msg-body", text: line(i) }));
  el.style.setProperty("--accent", hex);
  return el;
}

const nothing = () => h("div", { class: "jv-nothing", text: t("Nothing waiting") });

export function buildJarvis(actions: ViewActions): ViewHost {
  const el = h("div", { class: "view jarvis" });
  const shown = () => State.mode === "expanded" && State.view === "jarvis";
  let mood: BotStateName = "idle";
  // One of him for each of the three, kept while what is under him changes: made
  // again with every sentence, he would start over in the middle of a blink.
  const mascot = (size: number, mini = false) => createJarvis(size, () => mood, { mini, shown });

  // The card. The canvas around a 56 px body, in Mochi's own seat: 62 across
  // the island, 10 of it the inset.
  const cardBot = mascot(94);
  cardBot.classList.add("jv-bot");
  const cardStack = stack(116, 16);
  const cardEl = card("indigo", cardStack, cardBot);

  function drawCard(c: JarvisCard) {
    mood = c.mood;
    cardStack.className = c.text === null ? "stack jv-card" : "stack jv-card reading";
    const parts: Node[] = [h("div", { class: "who-row jv-head" },
      dot(c.hex, 8),
      h("span", { class: "n", text: c.who, title: c.who }),
      h("span", { class: "jv-about", text: c.about }),
      corner())];
    if (c.body !== null) {
      const body = h("div", { class: "sub jv-body", text: c.body, title: c.body });
      body.style.setProperty("--lines", String(c.bodyLines));
      parts.push(body);
    }
    for (const reason of c.reasons) {
      parts.push(h("div", { class: "jv-reason" }, dot("#F4505E", 4), h("span", { text: reason, title: reason })));
    }
    if (c.text !== null) parts.push(h("div", { class: "jv-text", text: c.text }));
    if (c.link) parts.push(h("button", { class: "jv-link", text: c.link.title, onclick: c.link.run }));
    for (const row of c.rows) parts.push(h("div", { class: "actions" }, ...row.map(button)));
    cardStack.replaceChildren(...parts);
  }

  // The morning's and the evening's summary.
  const dayBot = h("div", { class: "jv-day-bot" }, mascot(50));
  const dayEl = h("div", { class: "jv-day" });

  function dayRow(r: JarvisDayRow): HTMLElement {
    const parts = [h("span", { class: "jv-day-text", text: r.text }), h("span", { class: "jv-day-side", text: r.side })];
    return r.caseID === "" ? h("div", { class: "jv-day-row" }, ...parts)
      : h("button", { class: "jv-day-row", title: t("Open profile"), onclick: () => Jarvis.openProfileOf(r.caseID) }, ...parts);
  }

  function drawDay(day: JarvisDay) {
    mood = "idle";
    const toJarvis = (title: string, list: string, look?: "primary") =>
      button({ title, look, run: () => Jarvis.openJarvis(list) });
    dayEl.replaceChildren(
      h("div", { class: "jv-day-head" }, dayBot,
        h("b", { text: day.asked ? t("Summary of the day") : day.evening ? t("End of day summary") : t("Morning summary") }),
        h("span", { text: t("Today, %@", day.clock) }), corner()),
      h("div", { class: "jv-day-numbers" }, ...day.numbers.map((n) =>
        h("div", {}, h("b", { text: n.value }), h("span", { text: n.label, title: n.label })))),
      h("div", { class: "jv-day-grid" }, ...day.columns.map((c: JarvisDayColumn) =>
        h("div", { class: "jv-day-col" }, h("b", { text: c.title }), ...c.rows.map(dayRow)))),
      h("div", { class: "actions" }, toJarvis(t("See what's pending"), "aba=todo", "primary"),
        toJarvis(t("Who is missing"), "aba=standby")));
  }

  // His panel, drawn to the message list's own measures.
  const listSeat = h("div", { class: "jv-seat" }, mascot(40, true));
  const stateDot = dot("#49B47F", 7);
  const count = h("span", { class: "msg-count" });
  const head = h("div", { class: "msg-head" },
    h("button", {
      class: "tab", title: t("Back"),
      onclick: () => {
        if (Jarvis.color !== null && Jarvis.board.length) return Jarvis.show(null);
        Jarvis.leaveList();
        actions.setView("overview");
      },
    }, svg(ICONS.chevronLeft, 12, { stroke: 2 })),
    listSeat, stateDot, h("b", { text: "Jarvis" }), count);
  const none = h("div");
  const grid = h("div", { class: "jv-grid" });
  const chips = h("div", { class: "jv-chips" });
  const list = h("div", { class: "msg-list" });
  const footer = h("div", { class: "jv-foot" });
  const listStack = stack(12, 12);
  listStack.classList.add("jv-list");
  const listEl = card("indigo", listStack);

  const tinted = (el: HTMLElement, c: JarvisColor) => {
    el.style.setProperty("--c", JARVIS_COLOR_HEX[c]);
    return el;
  };

  /** One colour's name and how many it has, over its first two lines. */
  function box(c: JarvisColor): HTMLElement {
    const items = Jarvis.items(c);
    return tinted(h("div", { class: "jv-box" },
      h("button", { class: "jv-heading", onclick: () => Jarvis.show(c) },
        h("b", { text: colorName(c) }), h("i", { text: items.length }),
        h("span", {}, t("See all"), svg(ICONS.chevronRight, 9, { stroke: 2.4 }))),
      ...items.slice(0, 2).map((i) => boardRow(i, false)),
      items.length ? null : nothing()), c);
  }

  function chip(c: JarvisColor): HTMLElement {
    const el = h("button", { class: Jarvis.color === c ? "on" : "", onclick: () => Jarvis.show(c) },
      dot(JARVIS_COLOR_HEX[c], 5), h("b", { text: colorName(c) }), h("i", { text: Jarvis.items(c).length }));
    el.setAttribute("aria-pressed", String(Jarvis.color === c));
    return tinted(el, c);
  }

  function drawColor(c: JarvisColor, fresh: boolean) {
    const items = Jarvis.items(c), at = list.scrollTop;
    let last: HTMLElement | null = null;
    chips.replaceChildren(...JARVIS_COLORS.map(chip));
    clear(list);
    items.forEach((i, n) => {
      if (items[n - 1]?.group !== i.group) list.append(h("div", { class: "jv-group", text: heading(i) }));
      const row = boardRow(i, true);
      if (i.id === Jarvis.lastOpened) last = row;
      list.append(row);
    });
    if (!items.length) list.append(nothing());
    // Back from a card, the list is where he left it.
    const row = last as HTMLElement | null;
    list.scrollTop = !fresh ? at : row ? row.offsetTop - list.offsetTop - (list.clientHeight - row.offsetHeight) / 2 : 0;
  }

  let drawnPage = "";
  /** @param entering his panel was not what was up: a list has lost its place. */
  function drawPanel(entering: boolean) {
    const down = Jarvis.link === "down", all = Jarvis.board, color = all.length ? Jarvis.color : null;
    mood = down ? "sleeping" : "idle";
    stateDot.style.background = down ? "#6B7079" : "#49B47F";
    count.textContent = all.length ? t("%lld waiting", all.length) : "";
    const page = !all.length ? "none" : color ?? "all", turned = page !== drawnPage;
    if (turned) {
      drawnPage = page;
      listStack.replaceChildren(head, ...(!all.length ? [none] : color ? [chips, list] : [grid]), footer);
    }
    if (color) drawColor(color, entering || turned);
    else if (all.length) grid.replaceChildren(...JARVIS_COLORS.map(box));
    else {
      none.className = down ? "sub jv-none down" : "sub jv-none";
      none.textContent = down ? t("Jarvis did not answer. The notices come back by themselves.")
        : Jarvis.link === "up" ? t("No notices waiting.") : t("One moment.");
    }
    // The summary is made of the last reading: without one there is none.
    footer.replaceChildren(button(Jarvis.link === "up"
      ? { title: t("See the day's summary"), run: () => Jarvis.openSummary() }
      : { title: t("Open Jarvis"), run: () => Jarvis.openJarvis() }));
    if (color && Jarvis.items(color).some(canBeRead)) {
      footer.append(h("button", {
        class: "jv-read", text: t("Mark all as read"),
        title: t("Takes these off the island. Masks stay until you approve or discard them, and nothing changes in Jarvis."),
        onclick: () => Jarvis.markAllRead(color),
      }));
    }
  }

  let drawn = "";
  let drawnBoard: JarvisItem[] | null = null;
  return {
    el,
    sync() {
      const { day, current, board } = Jarvis;
      // Only when something of it changed: this runs whenever the island does,
      // and rows made again under the pointer lose the click they were getting.
      const minute = Math.floor(Date.now() / 60_000);
      const key = JSON.stringify([day, current, Jarvis.item?.id, Jarvis.phase, Jarvis.pinned, Jarvis.copied, Jarvis.fromInbox,
        day || current ? null : [Jarvis.color, Jarvis.link, minute]]);
      if (key === drawn && (day || current || board === drawnBoard)) return;
      drawn = key;
      drawnBoard = board;
      const page = day ? dayEl : current ? cardEl : listEl, entering = el.firstChild !== page;
      if (entering) el.replaceChildren(page);
      if (day) drawDay(day);
      else if (current) drawCard(describe(current));
      else drawPanel(entering);
    },
  };
}

/** The client's stage beside the name, on the native Ato card — `JarvisStageChip`. */
export function stageChip({ name, hex }: { name: string; hex: string }): HTMLElement {
  return h("span", { class: "jv-chip", text: name, style: `--stage:${hex}` });
}
