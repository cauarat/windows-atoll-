// What becomes a Jarvis notice on Windows and Linux — the same scenes as
// tests/JarvisRulesTests.swift, and the values both sides must share read out
// of the Swift source. Every client here is made up.
//
// Run by scripts/test-jarvis-rules.sh, after the Swift suite.

process.env.TZ = "America/Sao_Paulo";

import { readFileSync } from "node:fs";
import {
  JARVIS_KINDS, JARVIS_KIND_TITLE, JARVIS_STAGES, READ_ONLY_TOOLS, INBOX_MOST, HOLD_SECONDS, REMIND_SECONDS,
  clockMinutes, defaultJarvisSettings, emptyReading, inboxAdding, inboxSettled, jarvisDate, jarvisNews, dayKey,
  maskNoticeID, meetingKey, meetingsToCheck, newJarvisSeen, notice, parseArrivals, parseContacted, parseGraph, parseJarvisSettings,
  parseMasks, shortTime, stageOf, summaryDue, tabIn, termEnd,
  type JarvisAudit, type JarvisCase, type JarvisFault, type JarvisKind, type JarvisMask, type JarvisMeeting,
  type JarvisNews, type JarvisNotice, type JarvisReading, type JarvisSeen, type JarvisSettings,
} from "../windows/src/core/jarvisRules.ts";

let failures = 0;
function check(label: string, got: unknown, expected: unknown) {
  const g = JSON.stringify(got), e = JSON.stringify(expected);
  if (g === e) console.log(`  ✓ ${label}`);
  else { console.log(`  ✗ ${label}\n    got:      ${g}\n    expected: ${e}`); failures++; }
}

/** Tuesday 22 December 2026. */
const at = (h: number, m = 0, day = 22): number => new Date(2026, 11, day, h, m).getTime();
const one = (id: string, o: { stage?: string; owners?: string[]; returns?: number; tracking?: string } = {}): JarvisCase => ({
  id, name: `Academia ${id}`, stage: o.stage ?? "Aguardando contato", hex: "#5ACBE2", codes: [`XX${id}`],
  system: "Facil Fit", code: `XX${id}`, profile: null, toletus: `https://t.invalid/${id}`, toletusCode: `TT${id}`,
  owners: o.owners ?? ["Ana Souza"], audit: null as JarvisAudit | null, returnsAt: o.returns ?? null,
  tracking: o.tracking ?? null, trackingStuck: false, nodes: [],
});
const reading = (o: Partial<JarvisReading>): JarvisReading => ({ ...emptyReading(), ...o });
const all = (r: JarvisReading, seen: JarvisSeen, s = defaultJarvisSettings(), now = at(15)): JarvisNews =>
  jarvisNews(r, seen, s, "Ana Souza", now);
const news = (r: JarvisReading, seen: JarvisSeen, s = defaultJarvisSettings(), now = at(15)) => all(r, seen, s, now).cards;
const kinds = (l: JarvisNotice[]) => l.map((n) => n.kind);
const seenToday = (day = "2026-12-22"): JarvisSeen => ({ ...newJarvisSeen(), standbyDay: day });

console.log("Jarvis rules (TypeScript) — what is news");
{
  const seen = seenToday();
  const r = reading({ cases: [one("1"), one("2", { tracking: "aguardando" })], arrivals: [], faults: [], masks: [], contacted: new Set() });
  check("the first reading tells nothing", news(r, seen), []);
  check("nor does the same one again", news(r, seen), []);
  r.cases[0]!.stage = "Contrato pendente";
  let n = news(r, seen);
  check("a change of stage is told once", n.map((x) => [x.kind, x.detail, x.about]), [["stage", "Aguardando contato", "Contrato pendente"]]);
  check("and not twice", news(r, seen), []);
  r.cases[0]!.audit = { approved: false, when: "2026-12-22T14:00", reasons: ["a", "b"], brand: "Toletus" };
  n = news(r, seen);
  check("an audit brings its exact reasons", [n[0]?.reasons, n[0]?.good, n[0]?.about], [["a", "b"], false, "Toletus"]);
  r.cases[1]!.tracking = "pronto";
  n = news(r, seen);
  check("tracking acts on the Toletus record", [n[0]?.kind, n[0]?.code, n[0]?.profile, n[0]?.good], ["tracking", "TT2", "https://t.invalid/2", true]);
  r.cases[1]!.tracking = "sem_nota"; r.cases[1]!.trackingStuck = true;
  check("stuck tracking is told as stuck", news(r, seen)[0]?.good, false);

  r.cases.push(one("3"));
  r.arrivals = [{ caseID: "3", name: "Academia 3", stage: "Aguardando contato", hex: "#5ACBE2", at: at(14, 50), id: "" }];
  check("an arrival is one card, not an arrival and a stage", kinds(news(r, seen)), ["arrival"]);
  r.masks = [{ client: "XX3", at: at(14, 55) }];
  n = news(r, seen);
  check("a mask names its client", [n[0]?.kind, n[0]?.name, n[0]?.code], ["mask", "Academia 3", "XX3"]);

  const fault = (id: string, origin: string, code = "", wasSeen = false): JarvisFault =>
    ({ id, origin, tool: "copiar_mascara", code, message: "Não deu.", client: "XX3", last: 1, seen: wasSeen });
  r.faults = [fault("a", "ferramenta"), fault("b", "vigia", "sessao_caiu:toletus"), fault("c", "tela"), fault("d", "ferramenta", "", true)];
  n = news(r, seen);
  check("a failed task and a dropped session are told, the page's own errors are not", kinds(n), ["task", "session"]);
  check("the session says whose", n[1]?.about, "Toletus");
  r.faults[0]!.last = 2;
  check("the same task failing again is told again", kinds(news(r, seen)), ["task"]);

  console.log("Jarvis rules (TypeScript) — a question with no answer");
  r.masks = null; r.arrivals = null; r.faults = null;
  check("nothing is concluded from silence", news(r, seen), []);
  r.masks = [{ client: "XX3", at: at(14, 55) }];
  check("and what comes back is not news", news(r, seen), []);
}

console.log("Jarvis rules (TypeScript) — who and when");
{
  const moved = (s: JarvisSettings, o: { owners?: string[]; to?: string; now?: number } = {}): [number, JarvisSeen] => {
    const seen = seenToday();
    const r = reading({ cases: [one("1", { owners: o.owners })] });
    news(r, seen, s, o.now);
    r.cases[0]!.stage = o.to ?? "Contrato pendente";
    return [news(r, seen, s, o.now).length, seen];
  };
  let s = defaultJarvisSettings();
  check("everyone's by default", moved(s, { owners: ["Bruno Lima"] })[0], 1);
  s.clients = "mine";
  check("only mine leaves out a colleague's", [moved(s, { owners: ["Bruno Lima"] })[0], moved(s)[0]], [0, 1]);
  check("and nobody's", moved(s, { owners: [] })[0], 0);
  check("a namesake with another surname is not me", [moved(s, { owners: ["Ana Prado"] })[0], moved(s, { owners: ["ANA"] })[0]], [0, 1]);
  s.clients = "mineOrNobody";
  check("mine and unassigned takes nobody's", [moved(s, { owners: [] })[0], moved(s, { owners: ["Bruno Lima"] })[0]], [1, 0]);
  s = defaultJarvisSettings();
  check("a silenced stage says nothing", moved(s, { to: "Concluídos" })[0], 0);
  s.rules.stage = { on: false, term: "always", until: null };
  check("a kind switched off says nothing", moved(s)[0], 0);
  s.rules.stage = { on: true, term: "today", until: at(14) };
  check("nor one whose term ran out", moved(s)[0], 0);
  s = defaultJarvisSettings();
  for (const [what, now] of [["before the hours", at(7, 59)], ["after them", at(18)], ["on Saturday", at(15, 0, 26)]] as const) {
    const [count, seen] = moved(s, { now });
    check(`${what} it waits for the summary`, [count, seen.held.stage], [0, 1]);
  }
  s.pausedUntil = at(16);
  check("a pause holds it", moved(s)[0], 0);
  s.pausedUntil = at(14);
  check("and ends on its own", moved(s)[0], 1);

  const many = reading({ cases: Array.from({ length: 9 }, (_, i) => one(`${i + 1}`)) });
  const burst = seenToday();
  news(many, burst);
  for (const c of many.cases) c.stage = "Standby";
  check("nine at once are five cards, the rest held", [news(many, burst).length, burst.held.stage], [5, 4]);
}

console.log("Jarvis rules (TypeScript) — once a day");
{
  const late = newJarvisSeen(), s = defaultJarvisSettings();
  const standby = reading({ cases: [one("1", { stage: "Standby", returns: at(0, 0, 20) }), one("2", { stage: "Standby", returns: at(0) })] });
  check("not before nine", news(standby, late, s, at(8, 30)), []);
  const n = news(standby, late, s, at(9));
  check("overdue Standby at nine, today's return is not late", n.map((x) => [x.kind, x.count]), [["standby", 1]]);
  check("once", news(standby, late, s, at(10)), []);
  const due = (now: number, seen = newJarvisSeen()) => { const d = summaryDue(s, seen, now); return `${d.morning}|${d.evening}`; };
  check("8h29 no, 8h30 yes, noon no", [due(at(8, 29)), due(at(8, 30)), due(at(12))], ["false|false", "true|false", "false|false"]);
  check("17h30 is the evening's", due(at(17, 30)), "false|true");
  check("told once", due(at(18), { ...newJarvisSeen(), eveningDay: "2026-12-22" }), "false|false");
  check("not on Sunday", due(at(8, 30, 27)), "false|false");
}

console.log("Jarvis rules (TypeScript) — meetings");
{
  const m: JarvisMeeting = { code: "XX1", caseID: "1", name: "A", title: "A", day: "2026-12-22", time: "14:00", starts: at(14) };
  const r = reading({ meetings: [m] });
  const ask = (now: number, seen = newJarvisSeen()) => meetingsToCheck(r, seen, now).length;
  check("asked about after it ended", [ask(at(14, 30)), ask(at(14, 40))], [0, 1]);
  const half = newJarvisSeen(); half.meetings[meetingKey(m)] = "a";
  check("asked again while the recording is missing", ask(at(16), half), 1);
  half.meetings[meetingKey(m)] = "ag";
  check("and not after it came", ask(at(16), half), 0);
  m.code = "";
  check("never without a client", ask(at(16)), 0);
}

console.log("Jarvis rules (TypeScript) — reading what Jarvis sends");
{
  check("something else is not the map", [parseGraph({ erro: "x" }), parseGraph("<html>"), parseGraph(null)], [null, null, null]);
  const node = {
    id: "n1", painel_id: "p1", title: "Academia Exemplo", type: "Standby", color: "#C4705F",
    ids: [{ id: "AB1234", sistema: "Toletus", link: "https://t.invalid/1" }],
    registros: [{ id: "CD5678", sistema: "Facil Fit", perfil: "https://f.invalid/1", primario: true }],
    responsaveis: [{ nome: "Ana Souza" }], standby: { retorno_previsto: "2026-12-20" },
    auditoria: { veredito: "reprovado", quando: "2026-12-22", motivos: ["x"], escopos: { Toletus: "reprovado" } },
    rastreio: { estado: "pronto", travado: false },
  };
  const g = parseGraph({ nodes: [node, { id: "sem painel" }], agenda: [{ id: "AB1234", node: "n1", dia: "2026-12-22", hora: "14:00", nome: "Academia Exemplo" }] });
  const c = g?.cases[0];
  check("a client, its records, its owner", [g?.cases.length, c?.code, c?.toletusCode, c?.owners], [1, "CD5678", "AB1234", ["Ana Souza"]]);
  check("its audit, return and tracking", [c?.audit?.reasons, c?.audit?.brand, c?.returnsAt, c?.tracking], [["x"], "Toletus", at(0, 0, 20), "pronto"]);
  check("today's meeting finds its client", [g?.meetings[0]?.caseID, g?.meetings[0]?.starts], ["p1", at(14)]);
  check("no list is no answer, an empty one is", [parseMasks({}), parseMasks({ mascaras: [] })], [null, []]);
  check("followed up today or through a later day",
        [...parseContacted({ hoje: "2026-12-22", casos: { a: { hoje: "x" }, b: { ate: "2026-12-23" }, c: { ate: "2026-12-21" } } })!].sort(), ["a", "b"]);
  const blocked = parseGraph({ nodes: [node], agenda: [{ titulo: "⚠️ INDISPONÍVEL ", nome: "INDISPONÍVEL", dia: "2026-12-22", hora: "14:00" },
                                                       { titulo: "Academia Exemplo", dia: "2026-12-22", hora: "15:00" }] });
  check("a blocked hour is not a meeting", blocked?.meetings.map((m) => m.time), ["15:00"]);

  console.log("Jarvis rules (TypeScript) — the Standby band's copy");
  const there = { id: "n1", painel_id: "p1", title: "Academia Exemplo", type: "Aguardando contato", color: "#5ACBE2",
                  standby: { retorno_previsto: "2026-12-20" }, ids: [{ id: "AB1234", sistema: "Facil Fit" }],
                  registros: [{ id: "AB1234", sistema: "Facil Fit", primario: true, perfil: "https://exemplo.test/1" }] };
  const copy = { id: "n2", painel_id: "p1", title: "Academia Exemplo", type: "Standby", color: "#C4705F",
                 standby_faixa: true, etapa_real: "Aguardando contato", standby: { retorno_previsto: "2026-12-20" } };
  for (const [what, nodes] of [["copy last", [there, copy]], ["copy first", [copy, there]]] as const) {
    const cases = parseGraph({ nodes })?.cases ?? [];
    check(`${what}: one client, on Standby, with the real one's profile`, cases.map((x) => [x.stage, x.hex, x.profile]),
          [["Standby", "#C4705F", "https://exemplo.test/1"]]);
    const seen = seenToday(), r = reading({ cases });
    news(r, seen);
    check(`${what}: the same map twice says nothing`, [news(r, seen), news(r, seen), seen.held], [[], [], {}]);
  }
  // An arrival names the client by a dot on the map; its own id is not theirs.
  const map = parseGraph({ nodes: [copy, there] })?.cases ?? [];
  const came = { id: "arrival-1", no: there.id, titulo: "Academia Exemplo", etapa: "Contrato pendente", em: "2026-12-22T14:50:00" };
  const arrivals = parseArrivals({ fonte: "painel", chegadas: [came] }, map);
  check("an arrival finds its client on the map", arrivals?.map((a) => a.caseID), ["p1"]);
  const met = seenToday(), then = reading({ cases: map, arrivals: [], faults: [], masks: [], contacted: new Set() });
  news(then, met);
  check("and its card has the client's code and profile",
        news({ ...then, arrivals }, met).map((n) => [n.kind, n.caseID, n.code, n.profile]),
        [["arrival", "p1", "AB1234", "https://exemplo.test/1"]]);
  check("one that is not on the map is told all the same",
        parseArrivals({ chegadas: [{ id: "x", no: "nowhere" }] }, map)?.map((a) => a.caseID), [""]);
  check("Jarvis with no source has not looked", parseArrivals({ fonte: null, chegadas: [] }, map), null);
  check("a copy on its own still counts", parseGraph({ nodes: [copy] })?.cases.map((x) => x.stage), ["Standby"]);
}

console.log("Jarvis rules (TypeScript) — times and settings");
{
  check("14h and 16h30", [shortTime("14:00"), shortTime("16:30")], ["14h", "16h30"]);
  check("a typed time, or nothing", [clockMinutes("08:30"), clockMinutes("24:00"), clockMinutes("8")], [510, null, null]);
  check("dates with a Z, an offset, or neither",
        ["2026-12-22T18:00:00Z", "2026-12-22T15:00:00-03:00", "2026-12-22T15:00:00.123456-0300", "2026-12-22T15:00"].map((x) => {
          const d = jarvisDate(x); return d === null ? null : Math.floor(d / 1000) * 1000;
        }), [at(15), at(15), at(15), at(15)]);
  const s = defaultJarvisSettings();
  s.rules.stage = { on: false, term: "week", until: at(9) }; s.stagesOff = []; s.pausedUntil = at(20); s.hold = "untilClosed";
  check("settings survive being saved", parseJarvisSettings(JSON.parse(JSON.stringify(s))), s);
  check("and what is not settings is the defaults", [parseJarvisSettings(null), parseJarvisSettings({ hold: "x", from: 9999 })],
        [defaultJarvisSettings(), defaultJarvisSettings()]);
  check("a term ends where it says", [termEnd("always", at(15)), termEnd("today", at(15)), termEnd("week", at(15))], [null, at(0, 0, 23), at(15, 0, 29)]);
}

console.log("Jarvis rules (TypeScript) — what may be repeated, and whose message it is");
{
  for (const tool of ["aprovar_mascara", "criar_gem", "enviar_whatsapp", "preparar_registros", "comentar_tag"]) {
    check(`${tool} is never retried from here`, READ_ONLY_TOOLS.has(tool), false);
  }
  const cases = [{ ...one("1"), codes: ["AB1234"], name: "Academia Exemplo" }, { ...one("2"), name: "Box Duplo" }, { ...one("3"), name: "Box Duplo" }];
  check("the stage by code, by whole name, and not by a shared one",
        [stageOf(["Maria AB1234"], cases)?.name, stageOf(["academia exemplo"], cases)?.name, stageOf(["Box Duplo"], cases)],
        ["Aguardando contato", "Aguardando contato", null]);
  check("the tab a failure names", [tabIn("Não deu: a aba do Painel estava fechada.", ""), tabIn("Não deu.", "")], ["painel", null]);
}

console.log("Jarvis rules (TypeScript) — the list");
{
  const item = (kind: JarvisKind, id: string, client = "1"): JarvisNotice => notice(`${kind}|${id}`, kind, { caseID: client, code: `XX${client}` });
  const ids = (l: JarvisNotice[]) => l.map((n) => n.id);
  let list = inboxAdding([item("arrival", "a")], [], at(9));
  list = inboxAdding([item("audit", "b"), item("stage", "c", "2")], list, at(10));
  check("newest first, each with its hour", list.map((n) => [n.id, n.at]), [["audit|b", at(10)], ["stage|c", at(10)], ["arrival|a", at(9)]]);
  check("the same notice twice is one line", ids(inboxAdding([item("arrival", "a")], list, at(11))), ["arrival|a", "audit|b", "stage|c"]);
  check("a later audit of the client takes the place of the first", ids(inboxAdding([item("audit", "d")], list, at(11))), ["audit|d", "stage|c", "arrival|a"]);
  check("another client's does not", inboxAdding([item("audit", "d", "3")], list, at(11)).length, 4);
  const minutes = [item("minutes", "2026-12-22|1"), item("minutes", "2026-12-22|2", "2")];
  check("the recording takes its own minutes' place", ids(inboxAdding([item("recording", "2026-12-22|1")], minutes, at(11))), ["recording|2026-12-22|1", "minutes|2026-12-22|2"]);
  check("today's Standby takes yesterday's place", inboxAdding([item("standby", "2026-12-22", "")], [item("standby", "2026-12-21", "")], at(9)).length, 1);
  check("a notice with no client replaces nobody's", inboxAdding([item("stage", "e", "")], [item("stage", "f", "")], at(9)).length, 2);
  check("it does not grow for ever", inboxAdding(Array.from({ length: 80 }, (_, i) => item("stage", `${i}`, `${i}`)), list, at(9)).length, INBOX_MOST);
  const draft: JarvisMask = { client: "XX1", at: at(9) }, other: JarvisMask = { client: "XX1", at: at(12) };
  const waiting = { ...item("mask", "x"), id: maskNoticeID(draft) };
  check("a mask still in Jarvis stays", inboxSettled([waiting, ...list], [draft]).length, 4);
  check("one settled there leaves, and only it", [ids(inboxSettled([waiting, ...list], [])), ids(inboxSettled([waiting], [other]))], [ids(list), []]);
  check("Jarvis not saying settles nothing", inboxSettled([waiting], null).length, 1);
  check("the notice of a mask is found by its draft",
        ids(news(reading({ cases: [one("1")], masks: [draft] }), { ...seenToday(), masksStarted: true })), [maskNoticeID(draft)]);

  const quiet = (s: JarvisSettings, now: number, n = 1): JarvisNews => {
    const r = reading({ cases: Array.from({ length: n }, (_, i) => one(`${i + 1}`)) }), seen = seenToday(dayKey(now));
    news(r, seen, s, now);
    for (const c of r.cases) c.stage = "Contrato pendente";
    return all(r, seen, s, now);
  };
  const night = quiet(defaultJarvisSettings(), at(21));
  check("outside the hours it goes to the list alone", [night.cards, kinds(night.quiet)], [[], ["stage"]]);
  let s = defaultJarvisSettings(); s.pausedUntil = at(16);
  check("and so in a pause", [quiet(s, at(15)).cards.length, quiet(s, at(15)).quiet.length], [0, 1]);
  s = defaultJarvisSettings(); s.rules.stage = { on: false, term: "always", until: null };
  check("a kind switched off is not in the list either", quiet(s, at(21)), { cards: [], quiet: [] });
  const burst = quiet(defaultJarvisSettings(), at(15), 9);
  check("of nine at once, four are only in the list", [burst.cards.length, burst.quiet.length], [5, 4]);
}

console.log("Jarvis rules (TypeScript) — the same values as the Mac's");
{
  const swift = readFileSync(new URL("../NotchBuddy/Sources/App/JarvisRules.swift", import.meta.url), "utf8");
  const cases = /enum JarvisKind[^{]*\{\s*case ([^\n]*(?:\n\s+[a-z, ]+)?)\n/.exec(swift)?.[1]?.split(/[,\s]+/).filter(Boolean);
  check("the kinds, in order", [...JARVIS_KINDS], cases);
  const titles = Object.fromEntries([...swift.matchAll(/case \.(\w+):\s+return "([^"]+)"/g)].map((m) => [m[1], m[2]]));
  check("their titles", JARVIS_KINDS.map((k) => JARVIS_KIND_TITLE[k]), JARVIS_KINDS.map((k) => titles[k]));
  const stages = [...swift.matchAll(/\("([^"]+)", "(#[0-9A-F]{6})"\)/g)].map((m) => ({ name: m[1], hex: m[2] }));
  check("the stages and their colours", JARVIS_STAGES, stages);
  const tools = /readOnlyTools[^=]*= \[([^\]]+)\]/.exec(swift)?.[1]?.match(/"([^"]+)"/g)?.map((x) => x.slice(1, -1)).sort();
  check("the tools that may be repeated", [...READ_ONLY_TOOLS].sort(), tools);
  check("how long a card stays, and when it comes back", [HOLD_SECONDS, REMIND_SECONDS],
        [{ five: 5, fifteen: 15, minute: 60, untilClosed: null }, { never: null, halfHour: 1800, twoHours: 7200 }]);
}

if (failures > 0) { console.log(`\n${failures} failed`); process.exit(1); }
console.log("\nall good");
