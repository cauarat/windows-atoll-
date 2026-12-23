// Jarvis on the island: a notice with its buttons, the day's summary, and the
// list his button opens — ports of JarvisNoticeView.swift and
// JarvisInboxView.swift, to the same measures.
//
// What a card says and offers is described once (`describe`) and read twice: by
// the view that draws it, and by the island, which has to be tall enough
// before it does.

import { Jarvis, type JarvisDay, type JarvisDayColumn, type JarvisDayRow, type JarvisMaskAction } from "../core/jarvisStore";
import { READ_ONLY_TOOLS, STAGE_STANDBY, tabIn, type JarvisNotice } from "../core/jarvisRules";
import type { BotStateName } from "../core/layout";
import { State } from "../core/state";
import { t } from "../core/i18n";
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

/** Jarvis's name for a tool, readable: "copiar_mascara" → "Copy mask". */
export function taskName(tool: string): string {
  switch (tool) {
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
  const words = tool.replaceAll("_", " ");
  return words.slice(0, 1).toUpperCase() + words.slice(1);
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

  const back = (title: string): Action => ({ title, run: () => Jarvis.back() });
  const phase = Jarvis.phase;
  switch (phase.kind) {
    case "offer":
      break;
    case "working":
      Object.assign(c, { about: phase.label, mood: "working", reasons: [], link: null, rows: [], height: 160 });
      c.body = n.kind === "mask" || n.kind === "session" || n.kind === "task"
        ? t("One moment.") : t("Reading only, nothing is changed.");
      break;
    case "reading":
      Object.assign(c, { body: null, text: phase.text, height: 330, link: back(t("Collapse")) });
      break;
    case "draft":
      Object.assign(c, { about: t("Message ready"), mood: "finished", body: null, text: phase.text, height: 300, link: null });
      c.rows = [[{ title: Jarvis.copied ? t("Copied") : t("Copy text"), look: "primary", run: () => Jarvis.copyDraft() },
        profile(t("Open Toletus profile")), openJarvis]];
      break;
    case "confirm":
      c.body = phase.action === "approve" ? t("This approves it and fills in the panel. Confirm?")
        : phase.action === "redo" ? t("This uses the paid API, and what you edited is lost. Confirm?")
          : t("The draft will be thrown away. Confirm?");
      c.link = back(t("Back"));
      c.rows = maskRows(phase.action);
      break;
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
      if (n.kind !== "standby" && n.kind !== "session" && !phase.good) c.rows[0].push(back(t("Back")));
      // His whole sentence: what to check is often at its end.
      c.bodyLines = Math.min(5, Math.max(2, Math.round(measureBodyHeight(phase.text, 640 - 20 - 116 - 16) / REASON_LINE)));
      c.height += Math.ceil((c.bodyLines - 2) * REASON_LINE);
      break;
  }

  if (c.reasons.length) c.height = Math.max(c.height, reasonsHeight(c.reasons, c.body !== null));
  return c;
}

const DAY_HEIGHT = 400;
const ROW = 36, GAP = 3, MOST = 5;
/** The other lists' 240, and more only when five of his need it. */
const listHeight = (n: number) => (n === 0 ? 160 : Math.max(240, 136 + Math.min(n, MOST) * (ROW + GAP)));

/** How much taller than the usual 160 what he shows is — `JarvisStore.extraHeight`. */
export function jarvisExtraHeight(): number {
  if (Jarvis.day) return DAY_HEIGHT - 160;
  return (Jarvis.current ? describe(Jarvis.current).height : listHeight(Jarvis.inbox.length)) - 160;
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

/** One line for each notice: whose, what about, and what happened. */
function rowTexts(n: JarvisNotice): { who: string; matter: string; line: string } {
  const who = n.kind === "standby" ? STAGE_STANDBY : n.kind === "session" && n.about ? n.about : n.name || "Jarvis";
  switch (n.kind) {
    case "arrival": return { who, matter: t("new client"), line: t("Entered %@.", n.about) };
    case "audit": return {
      who, matter: t("audit"),
      line: n.good ? t("Passed, nothing pending.")
        : n.reasons.length ? t("Failed: %@", n.reasons.join(" · ")) : t("Audit failed"),
    };
    case "stage": return { who, matter: t("stage"), line: t("Left %@, now in %@.", n.detail, n.about) };
    case "minutes": return { who, matter: t("minutes"), line: t("The meeting's minutes are in Drive.") };
    case "mask": return { who, matter: t("mask"), line: t("The draft is ready, waiting for your approval.") };
    case "standby": return { who, matter: t("overdue"), line: overdueText(n.count) };
    case "recording": return { who, matter: t("recording"), line: t("The recording and the minutes are ready.") };
    case "session": return { who, matter: t("sign-in"), line: t("The session expired. Audits will fail.") };
    case "task": return {
      who, matter: t("task"), line: n.detail === "" ? taskName(n.about) : `${taskName(n.about)}: ${n.detail}`,
    };
    case "tracking": return { who, matter: t("tracking"), line: trackingText(n) };
    case "ato": return { who, matter: "Ato", line: n.about };
  }
}

/** The message list's row, with a notice in it. */
function listRow(n: JarvisNotice): HTMLElement {
  const { who, matter, line } = rowTexts(n);
  const el = h("div", { class: "msg-row", onclick: () => Jarvis.open(n) },
    h("div", { class: "msg-row-head" },
      dot(n.hex, 5),
      h("b", { text: who }),
      h("span", { class: "msg-where", text: `Jarvis · ${matter}` }),
      h("span", { class: "msg-age", text: n.at === null ? "" : messageAgo(n.at) }),
      h("button", {
        class: "msg-clear", title: t("Take off the list"),
        onclick: (e: Event) => { e.stopPropagation(); Jarvis.dismiss(n); },
      }, svg(ICONS.xmark, 8))),
    h("div", { class: "msg-body", text: line }));
  el.style.setProperty("--accent", n.hex);
  return el;
}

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

  // Everything still waiting, drawn to the message list's own measures.
  const listSeat = h("div", { class: "jv-seat" }, mascot(40, true));
  const stateDot = dot("#49B47F", 7);
  const count = h("span", { class: "msg-count" });
  const list = h("div", { class: "msg-list" });
  const footer = h("div", { class: "jv-foot" });
  const listStack = stack(12, 12,
    h("div", { class: "msg-head" },
      h("button", {
        class: "tab", title: t("Back"),
        onclick: () => {
          Jarvis.leaveList();
          actions.setView("overview");
        },
      }, svg(ICONS.chevronLeft, 12, { stroke: 2 })),
      listSeat, stateDot, h("b", { text: "Jarvis" }), count),
    list, footer);
  listStack.classList.add("jv-list");
  const listEl = card("indigo", listStack);

  function drawList() {
    const down = Jarvis.link === "down", all = Jarvis.inbox;
    mood = down ? "sleeping" : "idle";
    stateDot.style.background = down ? "#6B7079" : "#49B47F";
    count.textContent = all.length ? t("%lld waiting", all.length) : "";
    const at = list.scrollTop;
    clear(list);
    if (all.length) list.append(...all.map(listRow));
    else {
      list.append(h("div", {
        class: down ? "sub jv-none down" : "sub jv-none",
        text: down ? t("Jarvis did not answer. The notices come back by themselves.") : t("No notices waiting."),
      }));
    }
    list.scrollTop = at;
    // The summary is made of the last reading: without one there is none.
    footer.replaceChildren(button(Jarvis.link === "up"
      ? { title: t("See the day's summary"), run: () => Jarvis.openSummary() }
      : { title: t("Open Jarvis"), run: () => Jarvis.openJarvis() }));
    if (all.length) {
      footer.append(h("button", {
        class: "jv-clear", text: t("Clear all"), title: t("Takes every notice off this list. Nothing changes in Jarvis."),
        onclick: () => Jarvis.dismissAll(),
      }));
    }
  }

  let drawn = "";
  return {
    el,
    sync() {
      const { day, current } = Jarvis;
      // Only when something of it changed: this runs whenever the island does,
      // and rows made again under the pointer lose the click they were getting.
      const minute = Math.floor(Date.now() / 60_000);
      const key = JSON.stringify([day, current, Jarvis.phase, Jarvis.pinned, Jarvis.copied, Jarvis.fromInbox,
        day || current ? null : [Jarvis.inbox, Jarvis.link, minute]]);
      if (key === drawn) return;
      drawn = key;
      const page = day ? dayEl : current ? cardEl : listEl;
      if (el.firstChild !== page) el.replaceChildren(page);
      if (day) drawDay(day);
      else if (current) drawCard(describe(current));
      else drawList();
    },
  };
}

/** The client's stage beside the name, on the native Ato card — `JarvisStageChip`. */
export function stageChip({ name, hex }: { name: string; hex: string }): HTMLElement {
  return h("span", { class: "jv-chip", text: name, style: `--stage:${hex}` });
}
