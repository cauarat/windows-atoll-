// Jarvis's panel inside the island on Windows and Linux: what is in each
// colour, in which order, and what is red — the same scenes as
// tests/JarvisBoardTests.swift, and the values both sides must share read out
// of the Swift source. Every client here is made up.
//
// Run by scripts/test-jarvis-rules.sh, after the Swift suite.

process.env.TZ = "America/Sao_Paulo";

import { readFileSync } from "node:fs";
import {
  JARVIS_COLORS, JARVIS_COLOR_HEX, JARVIS_RED, OTHER_KINDS, boardID, boardItems, canBeRead, clears, faultItemID,
  filledFrom, itemHex, itemNotice, prunedRead, trackKey, type JarvisItem,
} from "../windows/src/core/jarvisBoard.ts";
import {
  arrivalKey, defaultJarvisSettings, emptyReading, maskNoticeID, notice, parseArrivals, parseComments, parseFaults,
  parseGraph, parseTracks,
  type JarvisArrival, type JarvisAudit, type JarvisCase, type JarvisFault, type JarvisKind, type JarvisNotice,
  type JarvisReading, type JarvisSettings,
} from "../windows/src/core/jarvisRules.ts";

let failures = 0;
function check(label: string, got: unknown, expected: unknown) {
  const g = JSON.stringify(got), e = JSON.stringify(expected);
  if (g === e) console.log(`  ✓ ${label}`);
  else { console.log(`  ✗ ${label}\n    got:      ${g}\n    expected: ${e}`); failures++; }
}

/** Tuesday 22 December 2026. */
const at = (h: number, m = 0, day = 22): number => new Date(2026, 11, day, h, m).getTime();
const one = (id: string, o: { stage?: string; owners?: string[]; returns?: number; audit?: JarvisAudit } = {}): JarvisCase => ({
  id, name: `Academia ${id}`, stage: o.stage ?? "Aguardando contato", hex: "#5ACBE2", codes: [`XX${id}`],
  system: "Facil Fit", code: `XX${id}`, profile: null, toletus: null, toletusCode: null,
  owners: o.owners ?? ["Ana Souza"], audit: o.audit ?? null, returnsAt: o.returns ?? null,
  tracking: null, trackingStuck: false, nodes: [], standbySince: null, standbyID: "",
});
const reading = (o: Partial<JarvisReading>): JarvisReading => ({ ...emptyReading(), ...o });
const arrival = (id: string, stage: string, when: number, caseID = ""): JarvisArrival =>
  ({ caseID, name: `Chegou ${id}`, stage, hex: "#5ACBE2", at: when, id });
const fault = (id: string, client: string, when: number, o: Partial<JarvisFault> = {}): JarvisFault => ({
  id, origin: "ferramenta", tool: "preparar_registros", code: "x", message: "Não deu.", client, last: when / 1000,
  seen: false, clients: [], times: 1, phase: "", arguments: "", ...o,
});
const NOW = at(15);
const items = (
  r: JarvisReading, o: { inbox?: JarvisNotice[]; read?: string[]; settings?: JarvisSettings; now?: number } = {},
): JarvisItem[] => boardItems(r, {
  inbox: o.inbox ?? [], read: new Set(o.read ?? []), settings: o.settings ?? defaultJarvisSettings(), me: "Ana Souza", now: o.now ?? NOW,
});
const names = (l: JarvisItem[]) => l.map((i) => i.name);
const troubles = (l: JarvisItem[]) => l.map((i) => i.trouble);

console.log("Jarvis board (TypeScript) — Standby");
{
  const r = reading({ cases: [
    one("1", { stage: "Standby", returns: at(12, 0, 24) }), one("2", { stage: "Standby", returns: at(14) }),
    one("3", { stage: "Standby", returns: at(9, 0, 10) }), one("4", { stage: "Standby", returns: at(16, 0, 25) }),
    one("5", { stage: "Standby", returns: at(10, 0, 23) }), one("6", { stage: "Standby" }), one("7", { returns: at(9, 0, 10) }),
  ] });
  const list = items(r);
  check("the latest first, then the next to come back", names(list), ["Academia 3", "Academia 2", "Academia 5", "Academia 1"]);
  check("late as soon as the hour is past", list.map((i) => i.group), ["late", "late", "soon", "soon"]);
  check("all of it red, none of it an error",
        list.every((i) => i.color === "standby" && itemHex(i) === JARVIS_RED && i.trouble === null), true);
  const first = list[0]!.id, soon = list[3]!.id;
  check("read, it leaves", names(items(r, { read: [first] })).includes("Academia 3"), false);
  check("and is back tomorrow, still late", names(items(r, { read: [first], now: at(9, 0, 23) })).includes("Academia 3"), true);
  check("a return read three days ahead comes back on its eve",
        names(items(r, { read: [soon], now: at(15, 0, 23) })).includes("Academia 1"), true);
  Object.assign(r.cases[2]!, { standbyID: "p1", standbySince: at(9, 0, 1) });
  check("another stay on Standby is another notice", items(r)[0]!.id === first, false);
}

console.log("Jarvis board (TypeScript) — new clients");
{
  const r = reading({
    cases: [one("1"), one("2"), one("3", { audit: { approved: false, when: "x", reasons: [], brand: "" } })],
    arrivals: [arrival("a", "Aguardando contato", at(9), "1"), arrival("b", "Contrato pendente", at(8), "2"),
      arrival("c", "Aguardando contato", at(11), "3"), arrival("d", "Concluídos", at(12))],
  });
  let list = items(r);
  check("by stage, newest first, silenced stages out", names(list), ["Academia 2", "Academia 3", "Academia 1"]);
  check("a failed audit is red", [troubles(list), itemHex(list[1]!), itemHex(list[0]!)], [[null, "audit", null], JARVIS_RED, "#60A5FA"]);
  r.faults = [fault("e", "XX1", at(8, 59)), fault("f", "XX2", at(8, 1))];
  r.faults[0]!.last = at(9, 1) / 1000;
  list = items(r).filter((i) => i.color === "arrived");
  check("so is an error since they came", troubles(list), ["error", "audit", "error"]);
  r.faults[0]!.last = at(8, 59) / 1000;
  list = items(r).filter((i) => i.color === "arrived");
  check("and not one from before", troubles(list), ["error", "audit", null]);
  Object.assign(r.faults[1]!, { client: "", clients: ["ZZ9999", "XX2"] });
  check("an error about several clients marks each of them", items(r)[0]!.trouble, "error");
  const bad = items(r).find((i) => i.color === "fault" && i.name === "Jarvis")!;
  check("read, the error takes its red with it", items(r, { read: [bad.id] })[0]!.trouble, null);
}

console.log("Jarvis board (TypeScript) — errors");
{
  const r = reading({ cases: [one("1")], faults: [
    fault("a", "XX1", at(23, 0, 21)), fault("b", "", at(9)), fault("c", "", at(10), { seen: true }), fault("d", "ZZ1", at(11)),
  ] });
  const list = items(r);
  check("newest first, the ones read in Jarvis out", names(list), ["ZZ1", "Jarvis", "Academia 1"]);
  check("grouped by day, and yellow", [list.map((i) => i.group), list.map(itemHex)],
        [[`day|${at(0)}`, `day|${at(0)}`, `day|${at(0, 0, 21)}`], ["#FACC15", "#FACC15", "#FACC15"]]);
  check("taken off one by one", list.every(clears), true);
  r.faults![1]!.last += 60;
  check("the same error again is back", names(items(r, { read: list.map((i) => i.id) })), ["Jarvis"]);
  const told = r.faults![0]!;
  check("told as a card of its own, it is the same line", [boardID(notice(`task|${told.id}|${told.last}`, "task")), boardID(notice("arrival|k", "arrival"))],
        [faultItemID(told), "arrival|k"]);
}

console.log("Jarvis board (TypeScript) — to do");
{
  const audit = notice("audit|1", "audit", { caseID: "1", name: "Academia 1", good: false, at: at(10) });
  const ready = notice("tracking|9", "tracking", { caseID: "9", name: "Academia 9", at: at(11) });
  const stuck = notice("tracking|2", "tracking", { caseID: "2", code: "TT2", name: "Academia 2", good: false, at: at(12) });
  const known = (["arrival", "mask", "standby", "session", "task"] as JarvisKind[]).map((k) => notice(`x|${k}`, k, { at: at(13) }));
  const r = reading({
    cases: [one("1"), one("2"), one("3")], faults: [fault("a", "XX1", at(11))],
    masks: [{ client: "XX3", at: at(9) }, { client: "XX1", at: at(10) }],
    comments: [{ id: "k", client: "XX2", text: "t", reason: "", at: at(8) }],
    tracks: [{ client: "XX2", name: "", state: "sem_numero", at: at(7), carrier: "", field: "", sources: [] }],
  });
  const list = items(r, { inbox: [audit, ready, stuck, ...known] }).filter((i) => i.color === "todo");
  check("masks, comments, tracking, then what has no tab", list.map((i) => i.group),
        ["masks", "masks", "comments", "tracking", "others", "others"]);
  check("each newest first", names(list), ["Academia 1", "Academia 3", "Academia 2", "Academia 2", "Academia 9", "Academia 1"]);
  check("red is what failed", troubles(list), ["error", null, "error", "error", null, "audit"]);
  check("a mask is never marked as read", [list.map(canBeRead), list.map(clears)],
        [[false, false, true, true, true, true], [false, false, true, true, true, true]]);
  const card = itemNotice(list[0]!);
  check("the card gets the client's code", [card.kind, card.code, card.id], ["mask", "XX1", maskNoticeID(r.masks![1]!)]);
  r.tracks = null;
  check("stuck, and only the map says so: it stays", items(r, { inbox: [stuck] }).some((i) => i.id === stuck.id), true);
}

console.log("Jarvis board (TypeScript) — whose, and what is remembered");
{
  const mine: JarvisSettings = { ...defaultJarvisSettings(), clients: "mine" };
  const r = reading({
    cases: [one("1"), one("2", { owners: ["Bruno Lima"] })], masks: [{ client: "XX2", at: at(9) }],
    faults: [fault("a", "XX2", at(9)), fault("b", "", at(8)), fault("c", "XX1", at(7))],
  });
  check("only my clients, and what is about nobody", names(items(r, { settings: mine })), ["Jarvis", "Academia 1"]);
  const marks = new Set([...items(r).map((i) => i.id), "comment|k", "track|t", "standby|old|2026-12-21"]);
  const lost = (x: JarvisReading) => [...marks].filter((id) => !prunedRead(marks, x, NOW).has(id));
  check("what Jarvis did not say keeps its marks", lost(r), ["standby|old|2026-12-21"]);
  Object.assign(r, { comments: [], tracks: [], faults: null });
  check("what is gone forgets them", lost(r), ["comment|k", "track|t", "standby|old|2026-12-21"]);
  r.faults = [];
  check("no fault, no mark", lost(r).filter((id) => id.startsWith("fault|")).length, 3);
  const next = filledFrom(reading({ cases: [one("1")], masks: [] }), r);
  check("a tab he did not answer for keeps what it had",
        [next.faults, next.masks, next.comments, next.arrivals, next.cases.length], [[], [], [], null, 1]);
}

console.log("Jarvis board (TypeScript) — reading what Jarvis sends");
{
  const node = {
    id: "n1", painel_id: "p1", titulo: "Academia Exemplo", type: "Standby",
    standby: { retorno_previsto: "2026-12-20T09:00:00-03:00", desde: "2026-12-01T09:00:00-03:00", periodo_id: "s1" },
  };
  const copy = { id: "n2", painel_id: "p1", titulo: "Academia Exemplo", type: "Standby", standby_faixa: true };
  const cases = parseGraph({ nodes: [node, copy] })?.cases ?? [];
  check("a client knows its dots and its stay", [cases[0]?.nodes, cases[0]?.standbyID, cases[0]?.standbySince],
        [["n1", "n2"], "s1", at(9, 0, 1)]);
  const came = { id: "k9", no: "n2", etapa: "Aguardando contato", nome: "Academia", em: "2026-12-22T09:00:00-03:00" };
  const arrivals = parseArrivals({ fonte: "mapa", chegadas: [came] }, cases);
  check("an arrival finds its client by the dot", [arrivals?.[0]?.caseID, arrivals && arrivalKey(arrivals[0]!)],
        ["p1", `k9|Aguardando contato|${at(9)}`]);
  check("not looked yet is not nobody",
        [parseArrivals({ fonte: null, chegadas: [] }, []), parseArrivals({ fonte: "mapa", chegadas: [] }, [])], [null, []]);
  const error = parseFaults({ itens: [{
    id: "e", ferramenta: "t", fase: "envio", vezes: 3, clientes: ["AB1234", "CD5678"], args: { n: 2, cliente: "AB1234" }, ultima: 5,
  }] })?.[0];
  check("an error with everything to copy", [error?.times, error?.phase, error?.clients.length, error?.arguments],
        [3, "envio", 2, '{"cliente":"AB1234","n":2}']);
  check("the comments, out of their tool",
        parseComments({ card: { itens: [{ id: "c", cliente: "AB1234", texto: "oi", motivo: "ficha presa", em: at(9) / 1000 }] } }),
        [{ id: "c", client: "AB1234", text: "oi", reason: "ficha presa", at: at(9) }]);
  check("a tool that failed lists nothing", parseComments({ card: { erro: "x" } }), null);
  const split = parseTracks({ itens: [{
    cliente: "AB1234", titulo: "Academia", estado: "divergente", em: at(9) / 1000,
    divergencia: { campo: "produto", fontes: [{ fonte: "nota", diz: "módulo" }, { fonte: "comentário", diz: "kit" }] },
  }] })?.[0];
  check("a stuck tracking and who disagrees", [split?.sources.map((s) => s.says), split?.at, split && trackKey(split)],
        [["módulo", "kit"], at(9), "AB1234|divergente|produto|nota=módulo|comentário=kit"]);
  check("an empty list with an error beside it is no answer", parseTracks({ itens: [], erro: "x" }), null);
}

console.log("Jarvis board (TypeScript) — the same values as the Mac's");
{
  const swift = readFileSync(new URL("../NotchBuddy/Sources/App/JarvisBoard.swift", import.meta.url), "utf8");
  check("the colours, in order", [...JARVIS_COLORS], /enum JarvisColor[^{]*\{\s*case ([a-z, ]+)\n/.exec(swift)?.[1]?.split(", "));
  check("the red of what went wrong", JARVIS_RED, /static let red = "([^"]+)"/.exec(swift)?.[1]);
  const hex = Object.fromEntries([...swift.matchAll(/case \.(\w+):\s+return (?:Self\.(red)|"(#[0-9A-F]{6})")/g)].map((m) => [m[1], m[2] ? JARVIS_RED : m[3]]));
  check("each one's own", JARVIS_COLORS.map((c) => JARVIS_COLOR_HEX[c]), JARVIS_COLORS.map((c) => hex[c]));
  const others = /static let others: Set<JarvisKind> = \[([^\]]+)\]/.exec(swift)?.[1]?.split(", ").map((x) => x.slice(1)).sort();
  check("what has no tab of its own", [...OTHER_KINDS].sort(), others);
}

if (failures > 0) { console.log(`\n${failures} failed`); process.exit(1); }
console.log("\nall good");
