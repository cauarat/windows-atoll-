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
  UNPRESSED, auditNotice, brandRecord, channelOf, codesOf, lastSent, mergedAudit, pageFor, parseFaults, parseMessage,
  recordBrand, repaired, sendingTo, toAudit, whoIs,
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
  tracking: o.tracking ?? null, trackingStuck: false, nodes: [], records: [],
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
  r.cases[0]!.audit = { approved: false, when: "2026-12-22T14:00", reasons: ["a", "b"], brand: "Toletus", failed: [] };
  n = news(r, seen);
  check("an audit brings its exact reasons", [n[0]?.reasons, n[0]?.good, n[0]?.about], [["a", "b"], false, "Toletus"]);
  r.cases[1]!.tracking = "pronto";
  n = news(r, seen);
  check("tracking acts on the Toletus record", [n[0]?.kind, n[0]?.code, n[0]?.profile, n[0]?.good], ["tracking", "TT2", "https://t.invalid/2", true]);
  r.cases[1]!.tracking = "sem_nota"; r.cases[1]!.trackingStuck = true;
  check("stuck tracking is told as stuck", news(r, seen)[0]?.good, false);

  r.cases.push(one("3"));
  r.arrivals = [{ caseID: "3", name: "Academia 3", stage: "Aguardando contato", hex: "#5ACBE2", at: at(14, 50), id: "", code: "" }];
  check("an arrival is one card, not an arrival and a stage", kinds(news(r, seen)), ["arrival"]);
  r.masks = [{ client: "XX3", at: at(14, 55) }];
  n = news(r, seen);
  check("a mask names its client", [n[0]?.kind, n[0]?.name, n[0]?.code], ["mask", "Academia 3", "XX3"]);

  const fault = (id: string, origin: string, code = "", wasSeen = false): JarvisFault =>
    ({ id, origin, tool: "copiar_mascara", code, message: "Não deu.", client: "XX3", last: 1, seen: wasSeen, system: "" });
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

{
  console.log("Jarvis rules (TypeScript) — whom a button asks about");
  // One client in two systems, the second of them turned down.
  const two = (id: string, codes: [string, string], failed: string[] = []) => ({
    id: `case:${id}`, painel_id: id, title: `Academia ${id}`, type: "Aguardando contato", color: "#5ACBE2",
    ids: [{ id: codes[0], sistema: "Actuar", link: `https://a.invalid/${id}` }, { id: codes[1], sistema: "Facil Fit", link: `https://f.invalid/${id}` }],
    registros: [{ id: codes[0], sistema: "Actuar", perfil: `https://a.invalid/${id}`, primario: true }],
    auditoria: failed.length === 0 ? {} : {
      veredito: "reprovado", quando: "2026-12-22T14:00", motivos: [`${failed[0]}: sem contrato`],
      escopos: Object.fromEntries(failed.map((f) => [f, "reprovado"])),
    },
  });
  const pair = parseGraph({ nodes: [two("p1", ["AB1234", "CD5678"], ["Facil Fit CD5678"]), two("p2", ["EF1111", "GH2222"])] })?.cases ?? [];
  const known = reading({ cases: pair });
  const brands = (l: { system: string; code: string; profile: string | null }[]) => l.map(recordBrand);
  check("Jarvis's brand is a system and a code", ["Facil Fit CD5678", "Facil Fit", ""].map(brandRecord),
        [{ system: "Facil Fit", code: "CD5678", profile: null }, { system: "Facil Fit", code: "", profile: null }, { system: "", code: "", profile: null }]);
  check("a client keeps every record, the main one first", [brands(pair[0]!.records), pair[0]!.records.map((r) => r.profile)],
        [["Actuar AB1234", "Facil Fit CD5678"], ["https://a.invalid/p1", "https://f.invalid/p1"]]);
  const turnedDown = auditNotice(pair[0]!, pair[0]!.audit!);
  check("a failed audit asks about the record that failed, by its system alone",
        [turnedDown.system, turnedDown.code, turnedDown.about, turnedDown.profile], ["Facil Fit", "CD5678", "Facil Fit CD5678", "https://f.invalid/p1"]);
  check("audited again, only what had failed", brands(toAudit(turnedDown, known)), ["Facil Fit CD5678"]);
  const newcomer = notice("arrival|x", "arrival", { caseID: "p2", code: "EF1111", system: "Actuar", name: "Academia p2" });
  check("one who just arrived is audited whole", brands(toAudit(newcomer, known)), ["Actuar EF1111", "Facil Fit GH2222"]);
  check("and one the map does not have, by what there is", brands(toAudit(newcomer, emptyReading())), ["Actuar EF1111"]);

  const verdict = (system: string, code: string, reasons: string[]) => ({ record: { system, code, profile: null }, approved: reasons.length === 0, reasons });
  const passed = mergedAudit([verdict("Actuar", "EF1111", []), verdict("Facil Fit", "GH2222", [])], "1");
  check("two that passed are one that passed", [passed.approved, passed.brand, passed.reasons], [true, "Actuar EF1111", []]);
  const half = mergedAudit([verdict("Actuar", "EF1111", []), verdict("Facil Fit", "GH2222", ["sem contrato", "Facil Fit GH2222: sem foto"])], "1");
  check("one of two is a no, with whose reasons they are", [half.approved, half.brand, half.reasons],
        [false, "Facil Fit GH2222", ["Facil Fit GH2222: sem contrato", "Facil Fit GH2222: sem foto"]]);
  check("a single one keeps its reasons as they came", mergedAudit([verdict("Ediz", "AB1234", ["x"])], "1").reasons, ["x"]);

  console.log("Jarvis rules (TypeScript) — an arrival before the map has it");
  const early = { id: "Etapa:p:p3:1766412000", no: "case:p3", titulo: "MARIA EXEMPLO IJ3333", etapa: "Aguardando contato", em: "2026-12-22T14:50:00", ids: ["IJ3333"] };
  const ahead = parseArrivals({ fonte: "painel", chegadas: [early] }, pair)!;
  check("it brings the client's own id and code", ahead.map((a) => [a.caseID, a.code]), [["p3", "IJ3333"]]);
  const arriving = (s: JarvisSettings): [string[], string[]] => {
    const seen = seenToday(), r = reading({ cases: [...pair], arrivals: [], faults: [], masks: [], contacted: new Set() });
    news(r, seen, s);
    r.arrivals = ahead;
    const first = news(r, seen, s).map((n) => `${n.caseID} ${n.code}`);
    r.cases.push(one("p3"));
    return [first, news(r, seen, s).map((n) => `${n.caseID} ${n.code}`)];
  };
  check("its card can be audited all the same", arriving(defaultJarvisSettings()), [["p3 IJ3333"], []]);
  check("only mine waits for the map to say whose", arriving({ ...defaultJarvisSettings(), clients: "mine" }), [[], ["p3 XXp3"]]);

  console.log("Jarvis rules (TypeScript) — a failure of many clients");
  const faults = parseFaults({ itens: [
    { id: "a", origem: "ferramenta", ferramenta: "auditoria_comercial", mensagem: "Não deu.", clientes: ["AB1234", "EF1111"], args: { cliente: "AB1234", sistema: "Actuar" }, ultima: 5 },
    { id: "b", origem: "ferramenta", ferramenta: "auditoria_comercial", mensagem: "Não deu.", clientes: ["EF1111", "CD5678"], ultimo_cliente: "EF1111", args: { cliente: "EF1111", sistema: "Actuar EF1111" }, ultima: 6 },
    { id: "c", origem: "ferramenta", ferramenta: "x", mensagem: "Não achei GH2222 na lista.", clientes: ["AB1234"], ultima: 7 },
  ] })!;
  check("it is about the last one", faults.map((f) => f.client), ["EF1111", "EF1111", "GH2222"]);
  check("and the system is only that client's", faults.map((f) => f.system), ["", "Actuar", ""]);
  const failedTask = news(reading({ cases: pair, faults: [faults[1]!] }), { ...seenToday(), faultsStarted: true });
  check("its card has the client's name and system", failedTask.map((n) => [n.id, n.name, n.system]), [["task|b|6", "Academia p2", "Actuar"]]);

  console.log("Jarvis rules (TypeScript) — a notice saved before the map knew");
  const saved = (kind: JarvisKind, o: Partial<JarvisNotice> = {}, id = "x") => notice(`${kind}|${id}`, kind, o);
  const fixed = (n: JarvisNotice, r: JarvisReading) => { const x = repaired(n, r); return [x.caseID, x.code, x.system]; };
  check("by the client's id inside the arrival's", fixed(saved("arrival", { caseID: "Etapa:p:p2:1766412000", name: "Academia" }), known), ["p2", "EF1111", "Actuar"]);
  check("by the code in the name", fixed(saved("arrival", { name: "MARIA GH2222" }), known), ["p2", "EF1111", "Actuar"]);
  check("by a name only one has", fixed(saved("stage", { name: "academia P1" }), known), ["p1", "AB1234", "Actuar"]);
  check("a whole brand kept as the system",
        fixed(saved("audit", { caseID: "p1", code: "AB1234", system: "Facil Fit CD5678", about: "Facil Fit CD5678" }), known), ["p1", "CD5678", "Facil Fit"]);
  check("the wrong client of a failure",
        fixed(saved("task", { caseID: "p1", code: "AB1234", system: "Actuar" }, "b|6"), reading({ cases: pair, faults })), ["p2", "EF1111", "Actuar"]);
  check("a mask keeps its own code", fixed(saved("mask", { caseID: "p1", code: "CD5678" }), known), ["p1", "CD5678", "Facil Fit"]);
  const stranger = saved("arrival", { code: "ZZ9999", name: "Ninguém" });
  check("nobody found is left as it was", [repaired(stranger, known), repaired(saved("arrival", { caseID: "p1" }), emptyReading())],
        [stranger, saved("arrival", { caseID: "p1" })]);
  const once = [saved("arrival", { name: "MARIA GH2222" }), turnedDown, newcomer].map((n) => repaired(n, known));
  check("twice is the same as once", once.map((n) => repaired(n, known)), once);
  check("Jarvis is never asked about nobody", [whoIs(saved("arrival", { name: "MARIA" })), whoIs(newcomer)], ["MARIA", "EF1111"]);

  console.log("Jarvis rules (TypeScript) — where Open Jarvis goes");
  check("the client, the list, or the front page",
        [newcomer, saved("mask", { code: "CD5678" }), saved("standby"), saved("session"), saved("task"), saved("arrival")].map(pageFor),
        ["cliente=p2", "cliente=CD5678", "aba=standby", "aba=erros", "aba=erros", ""]);

  console.log("Jarvis rules (TypeScript) — the first message");
  const job = (more: object = {}) => ({
    rodando: false, fase: "pronto", mensagem: "Enviada, senhor.", erro: "", id: 7, tipo: "auto", cliente: "EF1111", enviando: true,
    rotulo: "montar E ENVIAR para EF1111", fila: [], fila_parada: [], ...more,
  });
  const state = (more: object = {}) => parseMessage(job(more), 7);
  const step = { rodando: true, fase: "contato", mensagem: "procurando o contato no Ato", enviando: false };
  check("on its way it says the step, and can be stopped", state(step), { state: "going", words: "procurando o contato no Ato", stops: true });
  check("until the button in Ato is pressed", state({ ...step, enviando: true })?.stops, false);
  check("nor is one that stops at the preview his to stop here", state({ ...step, tipo: "preparar" })?.stops, false);
  check("at the end it is sent", state(), { state: "sent", words: "Enviada, senhor.", stops: false });
  const ended = (erro: string, enviando: boolean) => state({ fase: "erro", erro, enviando })?.state;
  check("stopped is not failed", ended("cancelado_antes_de_enviar", false), "stopped");
  check("before the button, nothing left", [ended("contato_nao_encontrado", false), ...[...UNPRESSED].map((e) => ended(e, true))],
        ["failed", "failed", "failed", "failed", "failed"]);
  check("after it, nobody knows", [ended("envio_sem_confirmacao", true), ended("demorou_demais", false), ended("", true)], ["unsure", "unsure", "unsure"]);
  const mine = [{ id: 7, tipo: "auto", cliente: "EF1111" }];
  const line = { id: 6, rodando: true, cliente: "AB1234", tipo: "preparar", rotulo: "montar para AB1234", fila: mine };
  check("behind another it says which, and can be stopped", state(line), { state: "waiting", words: "montar para AB1234", stops: true });
  check("the one in front failed, and it stayed", state({ id: 6, erro: "sem_aba", fila_parada: mine })?.state, "held");
  check("started again, he knows nothing of it", state({ id: 0, fase: "" })?.state, "lost");
  check("another answer is no answer", [parseMessage({ error: "x" }, 7), parseMessage(null, 7)], [null, null]);

  const going = (more: object, code = "EF1111") => sendingTo(job(more), code);
  check("one already leaving to the same client is that one", [going(step), going(line), going({ ...step, tipo: "enviar" })], [7, 7, 7]);
  check("and nobody else's, nor one that ended, nor a preview",
        [going(step, "AB1234"), going({}), going(line, "AB1234"), going(step, "")], [null, null, null, null]);

  const book = { feitos: {
    "Actuar|EF1111": { whatsapp: { estado: "enviada", em: "2026-12-21T09:14:31-03:00" }, mascara: { em: "2026-12-22T10:00:00-03:00" } },
    "Facil Fit|GH2222": { whatsapp: { estado: "enviada", em: "2026-12-22T14:00:00-03:00" } },
    "Actuar|AB1234": { mascara: { em: "2026-12-22T10:00:00-03:00" } },
  } };
  check("the last one sent, by any code of the client", [lastSent(book, codesOf(newcomer, known)), [...codesOf(newcomer, known)].sort()],
        [at(14), ["EF1111", "GH2222"]]);
  check("whatever the case it is written in", lastSent(book, new Set(["ef1111"])) !== null, true);
  check("none for whom none was", [lastSent(book, new Set(["AB1234"])), lastSent({}, new Set(["EF1111"]))], [null, null]);
  check("Actuar's two systems share one channel", ["Actuar The New", "Actuar legado", "Facil Fit"].map(channelOf), ["Actuar", "Actuar", "Facil Fit"]);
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
  const unpressed = /unpressed[^=]*= \[([^\]]+)\]/.exec(swift)?.[1]?.match(/"([^"]+)"/g)?.map((x) => x.slice(1, -1)).sort();
  check("the failures from before the button in Ato", [...UNPRESSED].sort(), unpressed);
  check("how long a card stays, and when it comes back", [HOLD_SECONDS, REMIND_SECONDS],
        [{ five: 5, fifteen: 15, minute: 60, untilClosed: null }, { never: null, halfHour: 1800, twoHours: 7200 }]);
}

if (failures > 0) { console.log(`\n${failures} failed`); process.exit(1); }
console.log("\nall good");
