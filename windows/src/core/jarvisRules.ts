// What Jarvis tells Notchy, and which part of it is worth a notice — port of
// JarvisRules.swift.
//
// Pure on purpose: it takes what Jarvis answered, what was already seen and the
// choices in Settings, and says what is new. The clock, the network and the
// island are in `jarvisStore`; `tests/jarvis-rules.ts` holds this half, with
// the same scenes as the Mac's `tests/JarvisRulesTests.swift`.
//
// Moments are epoch milliseconds here, where the Mac keeps a `Date`.

// ── What can be told ─────────────────────────────────────────────────────────

/** The notices, in the order Settings lists them. The name is stored. */
export const JARVIS_KINDS = [
  "arrival", "audit", "stage", "minutes", "mask", "standby", "recording", "ato", "session", "task", "tracking",
] as const;
export type JarvisKind = (typeof JARVIS_KINDS)[number];

/** The catalogue keys. */
export const JARVIS_KIND_TITLE: Record<JarvisKind, string> = {
  arrival: "New client arrived",
  audit: "Audit result",
  stage: "Client changed stage",
  minutes: "Minutes available",
  mask: "Mask waiting for approval",
  standby: "Standby overdue",
  recording: "Recording and minutes ready",
  ato: "Client replied in Ato",
  session: "Session dropped",
  task: "Task failed",
  tracking: "Tracking ready or stuck",
};

/** The stages, as Jarvis names them: these are its data, not text of ours. */
export const JARVIS_STAGES: readonly { name: string; hex: string }[] = [
  { name: "Contrato pendente", hex: "#6593D7" }, { name: "Aguardando contato", hex: "#5ACBE2" },
  { name: "Aguardando despacho", hex: "#9776C6" }, { name: "1ª mensalidade", hex: "#D36999" },
  { name: "Standby", hex: "#C4705F" }, { name: "Concluídos", hex: "#49B47F" },
];
export const STAGE_STANDBY = "Standby";
export const STAGE_DONE = "Concluídos";
export const STAGE_CONTACT = "Aguardando contato";
export const STAGE_GRAY = "#9AA0AA";
export const stageHex = (name: string): string => JARVIS_STAGES.find((s) => s.name === name)?.hex ?? STAGE_GRAY;

// ── Settings ─────────────────────────────────────────────────────────────────

export const JARVIS_TERMS = ["always", "today", "week", "date"] as const;
export type JarvisTerm = (typeof JARVIS_TERMS)[number];
export const JARVIS_CLIENTS = ["mine", "mineOrNobody", "everyone"] as const;
export type JarvisClients = (typeof JARVIS_CLIENTS)[number];
export const JARVIS_HOLDS = ["five", "fifteen", "minute", "untilClosed"] as const;
export type JarvisHold = (typeof JARVIS_HOLDS)[number];
export const JARVIS_REMINDS = ["never", "halfHour", "twoHours"] as const;
export type JarvisRemind = (typeof JARVIS_REMINDS)[number];

/** Null: it stays until it is closed. */
export const HOLD_SECONDS: Record<JarvisHold, number | null> = { five: 5, fifteen: 15, minute: 60, untilClosed: null };
export const REMIND_SECONDS: Record<JarvisRemind, number | null> = { never: null, halfHour: 1800, twoHours: 7200 };

export interface JarvisRule {
  on: boolean;
  term: JarvisTerm;
  /** When the notice stops, for every term but `always`. */
  until: number | null;
}

export interface JarvisSettings {
  rules: Partial<Record<JarvisKind, JarvisRule>>;
  clients: JarvisClients;
  stagesOff: string[];
  /** ISO weekdays, Monday is 1. */
  weekdays: number[];
  /** Minutes since midnight. */
  from: number;
  to: number;
  morningOn: boolean;
  morningAt: number;
  eveningOn: boolean;
  eveningAt: number;
  hold: JarvisHold;
  remind: JarvisRemind;
  staysOpenAfterProfile: boolean;
  playsSound: boolean;
  pausedUntil: number | null;
}

export const defaultJarvisSettings = (): JarvisSettings => ({
  rules: {},
  clients: "everyone",
  stagesOff: [STAGE_DONE],
  weekdays: [1, 2, 3, 4, 5],
  from: 8 * 60,
  to: 18 * 60,
  morningOn: true,
  morningAt: 8 * 60 + 30,
  eveningOn: true,
  eveningAt: 17 * 60 + 30,
  hold: "fifteen",
  remind: "never",
  staysOpenAfterProfile: true,
  playsSound: false,
  pausedUntil: null,
});

/** Stored settings over the defaults, field by field, so one written by an
 *  older build gains whatever has been added since. */
export function parseJarvisSettings(raw: unknown): JarvisSettings {
  const d = defaultJarvisSettings();
  if (!raw || typeof raw !== "object") return d;
  const p = raw as Record<string, unknown>;
  const flag = (k: string, v: boolean) => (typeof p[k] === "boolean" ? (p[k] as boolean) : v);
  const minute = (k: string, v: number) => {
    const n = p[k];
    return typeof n === "number" && n >= 0 && n < 24 * 60 ? Math.floor(n) : v;
  };
  const pick = <T extends string>(k: string, all: readonly T[], v: T): T => (all.includes(p[k] as T) ? (p[k] as T) : v);
  const rules: JarvisSettings["rules"] = {};
  if (p.rules && typeof p.rules === "object") {
    for (const kind of JARVIS_KINDS) {
      const r = (p.rules as Record<string, Partial<JarvisRule> | undefined>)[kind];
      if (!r || typeof r !== "object") continue;
      rules[kind] = {
        on: r.on !== false,
        term: JARVIS_TERMS.includes(r.term as JarvisTerm) ? (r.term as JarvisTerm) : "always",
        until: typeof r.until === "number" ? r.until : null,
      };
    }
  }
  return {
    rules,
    clients: pick("clients", JARVIS_CLIENTS, d.clients),
    stagesOff: Array.isArray(p.stagesOff) ? p.stagesOff.filter((x): x is string => typeof x === "string") : d.stagesOff,
    weekdays: Array.isArray(p.weekdays)
      ? p.weekdays.filter((x): x is number => typeof x === "number" && x >= 1 && x <= 7) : d.weekdays,
    from: minute("from", d.from),
    to: minute("to", d.to),
    morningOn: flag("morningOn", d.morningOn),
    morningAt: minute("morningAt", d.morningAt),
    eveningOn: flag("eveningOn", d.eveningOn),
    eveningAt: minute("eveningAt", d.eveningAt),
    hold: pick("hold", JARVIS_HOLDS, d.hold),
    remind: pick("remind", JARVIS_REMINDS, d.remind),
    staysOpenAfterProfile: flag("staysOpenAfterProfile", d.staysOpenAfterProfile),
    playsSound: flag("playsSound", d.playsSound),
    pausedUntil: typeof p.pausedUntil === "number" ? p.pausedUntil : null,
  };
}

export const ruleOf = (s: JarvisSettings, kind: JarvisKind): JarvisRule =>
  s.rules[kind] ?? { on: true, term: "always", until: null };

export function tells(s: JarvisSettings, kind: JarvisKind, now: number): boolean {
  const r = ruleOf(s, kind);
  if (!r.on) return false;
  return r.term === "always" || r.until === null || now < r.until;
}

export const isPaused = (s: JarvisSettings, now: number): boolean => s.pausedUntil !== null && now < s.pausedUntil;
export const isWorkday = (s: JarvisSettings, now: number): boolean => s.weekdays.includes(isoWeekday(now));

/** Whether a notice may open the island now. The end is not included. */
export function isOpenHour(s: JarvisSettings, now: number): boolean {
  if (!isWorkday(s, now)) return false;
  const m = minuteOf(now);
  return s.from <= s.to ? m >= s.from && m < s.to : m >= s.from || m < s.to;
}

/** The last moment a term covers, counted from `now`. */
export function termEnd(term: JarvisTerm, now: number): number | null {
  const d = new Date(now);
  switch (term) {
    case "always": return null;
    case "today": return dayStart(now, 1);
    case "week": return new Date(d.getFullYear(), d.getMonth(), d.getDate() + 7, d.getHours(), d.getMinutes(),
      d.getSeconds(), d.getMilliseconds()).getTime();
    case "date": return dayStart(now, 15);
  }
}

// ── The clock ────────────────────────────────────────────────────────────────

const two = (n: number): string => String(n).padStart(2, "0");

/** The start of `now`'s day, or of the one `days` after it. */
export function dayStart(now: number, days = 0): number {
  const d = new Date(now);
  return new Date(d.getFullYear(), d.getMonth(), d.getDate() + days).getTime();
}
export function minuteOf(at: number): number {
  const d = new Date(at);
  return d.getHours() * 60 + d.getMinutes();
}
export const isoWeekday = (at: number): number => ((new Date(at).getDay() + 6) % 7) + 1;
export function dayKey(at: number): string {
  const d = new Date(at);
  return `${String(d.getFullYear()).padStart(4, "0")}-${two(d.getMonth() + 1)}-${two(d.getDate())}`;
}
/** "14:00" → "14h", "16:30" → "16h30": how the approved cards write it. */
export function shortTime(hhmm: string): string {
  const p = hhmm.split(":").filter((x) => x !== "");
  if (p.length < 2 || !/^\d+$/.test(p[0]!) || !/^\d+$/.test(p[1]!)) return hhmm;
  const h = Number(p[0]), m = Number(p[1]);
  return m === 0 ? `${h}h` : `${h}h${two(m)}`;
}
export const clockText = (minutes: number): string => `${two(Math.floor(minutes / 60))}:${two(minutes % 60)}`;
export function clockMinutes(clock: string): number | null {
  const p = clock.split(":");
  if (p.length !== 2 || !/^\d+$/.test(p[0]!) || !/^\d+$/.test(p[1]!)) return null;
  const h = Number(p[0]), m = Number(p[1]);
  return h < 24 && m < 60 ? h * 60 + m : null;
}
/** Jarvis writes dates with a Z, with an offset, with fractions or with none. */
export function jarvisDate(s: unknown): number | null {
  if (typeof s !== "string" || s.length < 10) return null;
  const iso = /^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(\.\d+)?(Z|[+-]\d{2}:?\d{2})$/.exec(s);
  if (iso) {
    const zone = iso[3]!.length === 5 ? `${iso[3]!.slice(0, 3)}:${iso[3]!.slice(3)}` : iso[3]!;
    const at = Date.parse(`${iso[1]}${(iso[2] ?? "").slice(0, 4)}${zone}`);
    if (!Number.isNaN(at)) return at;
  }
  const n = (s.match(/\d+/g) ?? []).map(Number);
  if (n.length < 3) return null;
  return new Date(n[0]!, n[1]! - 1, n[2]!, n[3] ?? 0, n[4] ?? 0, n[5] ?? 0).getTime();
}

// ── What Jarvis answered ─────────────────────────────────────────────────────

/** A client in one of the systems: what an action of Jarvis's needs to be told. */
export interface JarvisRecord {
  system: string;
  code: string;
  profile: string | null;
}

/** Jarvis writes the two as one, "Facil Fit AB1234", and takes back only the
 *  system on its own. */
export function brandRecord(brand: string): JarvisRecord {
  const words = brand.split(" ").filter((w) => w !== "");
  const code = codesIn(words[words.length - 1] ?? "")[0] ?? "";
  return { system: (code === "" ? words : words.slice(0, -1)).join(" "), code, profile: null };
}
export const recordBrand = (r: JarvisRecord): string => [r.system, r.code].filter((x) => x !== "").join(" ");

export interface JarvisAudit {
  approved: boolean;
  when: string;
  reasons: string[];
  /** The record the reasons are about, as Jarvis writes it: "Ediz AB1234". */
  brand: string;
  /** Every record that did not pass. */
  failed: string[];
}

/** What one record's audit answered. */
export interface JarvisVerdict {
  record: JarvisRecord;
  approved: boolean;
  reasons: string[];
}

export interface JarvisCase {
  id: string;
  name: string;
  stage: string;
  hex: string;
  /** The client's code in each system: "XX0000". */
  codes: string[];
  /** The main record: what a card's buttons act on. */
  system: string;
  code: string;
  profile: string | null;
  /** The Toletus record, which tracking always reads. */
  toletus: string | null;
  toletusCode: string | null;
  owners: string[];
  audit: JarvisAudit | null;
  returnsAt: number | null;
  /** "pronto", or what is in the way. */
  tracking: string | null;
  trackingStuck: boolean;
  /** What the map calls it: the client's own dot, and its copy on Standby. */
  nodes: string[];
  /** This stay on Standby: since when, and Jarvis's name for it. */
  standbySince: number | null;
  standbyID: string;
  /** Every system the client is in, the main record first. */
  records: JarvisRecord[];
}

const mainRecord = (c: JarvisCase): JarvisRecord => ({ system: c.system, code: c.code, profile: c.profile });
const everyRecord = (c: JarvisCase): JarvisRecord[] => (c.records.length === 0 ? [mainRecord(c)] : c.records);
export const recordOf = (c: JarvisCase, code: string): JarvisRecord | null =>
  code === "" ? null : everyRecord(c).find((r) => r.code === code) ?? null;
/** "Ediz AB1234", or "Ediz" alone. */
export function recordNamed(c: JarvisCase, brand: string): JarvisRecord | null {
  const named = brandRecord(brand);
  if (named.code !== "") return recordOf(c, named.code) ?? named;
  return everyRecord(c).find((r) => normal(r.system) === normal(named.system)) ?? null;
}

export interface JarvisMeeting {
  code: string;
  caseID: string;
  name: string;
  title: string;
  day: string;
  time: string;
  starts: number | null;
}
export const meetingKey = (m: JarvisMeeting): string => `${m.day}|${m.time}|${m.code === "" ? m.name : m.code}`;

export interface JarvisArrival {
  caseID: string;
  name: string;
  stage: string;
  hex: string;
  at: number | null;
  /** Jarvis's name for this arrival, which is not the client's. */
  id: string;
  /** The client's code, for one the map does not have yet. */
  code: string;
}
export const arrivalKey = (a: JarvisArrival): string => `${a.id || a.caseID}|${a.stage}|${a.at ?? 0}`;

export interface JarvisFault {
  id: string;
  origin: string;
  tool: string;
  code: string;
  message: string;
  client: string;
  /** Epoch seconds, as Jarvis writes it. */
  last: number;
  seen: boolean;
  /** Everyone it ever happened to, oldest first; the last time is `client`. */
  clients: string[];
  times: number;
  phase: string;
  /** What the tool was given, as written. */
  arguments: string;
  /** Where he was looking for the client, when he said. */
  system: string;
}
/** This failure, this time. */
export const faultMark = (f: JarvisFault): string => `${f.id}|${f.last}`;

export interface JarvisMask {
  client: string;
  at: number | null;
}
/** This draft and no later one of the same client's. */
export const maskKey = (m: JarvisMask): string => `${m.client}|${m.at ?? 0}`;
export const maskNoticeID = (m: JarvisMask): string => `mask|${maskKey(m)}`;

/** A comment of his that the panel has not taken yet. */
export interface JarvisComment {
  id: string;
  client: string;
  text: string;
  reason: string;
  at: number | null;
}

/** A client whose tracking stopped, and why. */
export interface JarvisTrack {
  client: string;
  name: string;
  state: string;
  at: number | null;
  /** The carrier the invoice names, when Jarvis does not know it. */
  carrier: string;
  field: string;
  sources: { name: string; says: string }[];
}

/** One reading of Jarvis. Null: that question got no answer, so nothing is
 *  concluded from its absence. */
export interface JarvisReading {
  cases: JarvisCase[];
  meetings: JarvisMeeting[];
  arrivals: JarvisArrival[] | null;
  faults: JarvisFault[] | null;
  masks: JarvisMask[] | null;
  comments: JarvisComment[] | null;
  tracks: JarvisTrack[] | null;
  /** Case ids with today's follow-up marked. */
  contacted: Set<string> | null;
}
export const emptyReading = (): JarvisReading =>
  ({ cases: [], meetings: [], arrivals: null, faults: null, masks: null, comments: null, tracks: null, contacted: null });

export const caseNamed = (r: JarvisReading, code: string): JarvisCase | null =>
  code === "" ? null : r.cases.find((c) => c.codes.includes(code)) ?? null;

type Obj = Record<string, unknown>;

export const asObject = (v: unknown): Obj => (v && typeof v === "object" && !Array.isArray(v) ? (v as Obj) : {});
export const asText = (v: unknown): string => (typeof v === "string" ? v.trim() : "");
/** A list of objects, or nothing at all when anything in it is not one: how
 *  the Mac's cast reads it. */
const list = (v: unknown): Obj[] =>
  Array.isArray(v) && v.every((x) => x && typeof x === "object" && !Array.isArray(x)) ? (v as Obj[]) : [];
const texts = (v: unknown): string[] => (Array.isArray(v) ? v.map(asText).filter((x) => x !== "") : []);
const isTrue = (v: unknown): boolean => v === true || v === 1;
const orNull = (s: string): string | null => (s === "" ? null : s);

/** Null when the answer is not the map at all. */
export function parseGraph(root: unknown): { cases: JarvisCase[]; meetings: JarvisMeeting[] } | null {
  const o = asObject(root);
  if (!Array.isArray(o.nodes)) return null;
  // A client on Standby is on the map twice under one `painel_id`: where they
  // really are, and a copy in the Standby band. Read as two, they leave and
  // enter Standby at every poll. They are one, and on Standby.
  const nodes = list(o.nodes);
  const isCopy = (n: Obj) => isTrue(n.standby_faixa);
  const real = new Set(nodes.filter((n) => !isCopy(n)).map((n) => asText(n.painel_id)));
  const copies = new Map<string, Obj>();
  for (const n of nodes) if (isCopy(n) && !copies.has(asText(n.painel_id))) copies.set(asText(n.painel_id), n);
  const dots = new Map<string, string[]>();
  for (const n of nodes) {
    const id = asText(n.painel_id), dot = asText(n.id);
    if (dot !== "") dots.set(id, [...(dots.get(id) ?? []), dot]);
  }
  const listed = new Set<string>();
  const cases: JarvisCase[] = [];
  for (const n of nodes) {
    const id = asText(n.painel_id);
    if (id === "" || (isCopy(n) && real.has(id)) || listed.has(id)) continue;
    listed.add(id);
    const place = copies.get(id) ?? n;
    const ids = list(n.ids), records = list(n.registros);
    const main = records.find((r) => isTrue(r.primario)) ?? records[0] ?? ids[0] ?? {};
    let profile = asText(main.perfil);
    if (profile === "") {
      profile = asText(ids.find((i) => asText(i.id) === asText(main.id) && asText(i.sistema) === asText(main.sistema))?.link);
    }
    const toletusRecord = [...records, ...ids].find((r) => asText(r.sistema).toLowerCase() === "toletus");
    const toletus = asText(toletusRecord?.perfil) || asText(toletusRecord?.link);
    const all: JarvisRecord[] = [];
    for (const r of [main, ...records, ...ids]) {
      const code = asText(r.id), system = asText(r.sistema);
      if (code === "" || all.some((x) => x.code === code && x.system === system)) continue;
      const link = asText(r.perfil) || asText(r.link)
        || asText(ids.find((i) => asText(i.id) === code && asText(i.sistema) === system)?.link);
      all.push({ system, code, profile: orNull(link) });
    }
    const owners = list(n.responsaveis).flatMap((r) => [asText(r.nome), asText(r.dono)]).filter((x) => x !== "");

    let audit: JarvisAudit | null = null;
    const a = asObject(n.auditoria);
    const verdict = asText(a.veredito);
    if (verdict === "aprovado" || verdict === "reprovado") {
      const failing = Object.entries(asObject(a.escopos)).filter(([, v]) => asText(v) === "reprovado")
        .map(([k]) => k).sort();
      audit = {
        approved: verdict === "aprovado", when: asText(a.quando), reasons: texts(a.motivos),
        brand: failing[0] ?? asText(main.sistema), failed: failing,
      };
    }
    const tracking = n.rastreio && typeof n.rastreio === "object" ? asObject(n.rastreio) : null;
    const standby = asObject(n.standby);
    cases.push({
      id, name: asText(n.titulo) || asText(n.title), stage: asText(place.type), hex: asText(place.color) || STAGE_GRAY,
      codes: all.map((x) => x.code),
      system: asText(main.sistema), code: asText(main.id),
      profile: orNull(profile), toletus: orNull(toletus), toletusCode: orNull(asText(toletusRecord?.id)),
      owners, audit,
      returnsAt: jarvisDate(asText(standby.retorno_previsto)),
      tracking: tracking ? asText(tracking.estado) : null,
      trackingStuck: isTrue(tracking?.travado),
      nodes: dots.get(id) ?? [], standbySince: jarvisDate(asText(standby.desde)), standbyID: asText(standby.periodo_id),
      records: all,
    });
  }
  const byNode = new Map<string, string>();
  for (const n of nodes) if (!byNode.has(asText(n.id))) byNode.set(asText(n.id), asText(n.painel_id));
  const meetings = list(o.agenda)
    // An hour somebody blocked is on the agenda too, and nobody is met in it.
    .filter((a) => normal(asText(a.titulo)) !== "indisponivel")
    .map((a): JarvisMeeting => ({
      code: asText(a.id), caseID: byNode.get(asText(a.node)) ?? "",
      name: asText(a.nome) || asText(a.titulo), title: asText(a.titulo), day: asText(a.dia), time: asText(a.hora),
      starts: jarvisDate(asText(a.inicio)) ?? jarvisDate(`${asText(a.dia)}T${asText(a.hora)}`),
    }));
  return { cases, meetings };
}

/** An arrival names the client by its dot on the map, so it takes the map to
 *  know who came. */
export function parseArrivals(root: unknown, cases: readonly JarvisCase[]): JarvisArrival[] | null {
  const o = asObject(root);
  // With no source he has not looked yet, which is not "nobody came".
  if (!Array.isArray(o.chegadas) || o.fonte === null) return null;
  const owner = new Map<string, string>();
  for (const c of cases) for (const dot of c.nodes) if (!owner.has(dot)) owner.set(dot, c.id);
  return list(o.chegadas).map((a) => {
    const dot = asText(a.no), name = asText(a.titulo) || asText(a.nome);
    return {
      // The map is a moment behind at times: the dot says who it will be.
      caseID: owner.get(dot) ?? (dot.startsWith(CASE_PREFIX) ? dot.slice(CASE_PREFIX.length) : ""),
      name, stage: asText(a.etapa), hex: asText(a.cor) || stageHex(asText(a.etapa)),
      at: jarvisDate(asText(a.em)), id: asText(a.id) || asText(a.chave),
      code: texts(a.ids)[0] ?? codesIn(name)[0] ?? "",
    };
  });
}

/** JSON with its keys in order, at every depth: as the Mac writes it. */
const written = (v: unknown): string => JSON.stringify(v, (_, x: unknown) =>
  x && typeof x === "object" && !Array.isArray(x)
    ? Object.fromEntries(Object.entries(x).sort(([a], [b]) => (a < b ? -1 : 1))) : x);

const CASE_PREFIX = "case:";

export function parseFaults(root: unknown): JarvisFault[] | null {
  const o = asObject(root);
  if (!Array.isArray(o.itens)) return null;
  return list(o.itens).map((e) => {
    // One failure keeps every client it ever happened to, oldest first. This
    // notice is about the last time.
    const given = asObject(e.args), asked = asText(given.cliente), message = asText(e.mensagem), clients = texts(e.clientes);
    const client = asText(e.ultimo_cliente) || (codesIn(message)[0] ?? "") || (clients.at(-1) ?? "") || asked;
    return {
      id: asText(e.id), origin: asText(e.origem), tool: asText(e.ferramenta), code: asText(e.codigo), message, client,
      last: typeof e.ultima === "number" ? e.ultima : typeof e.em === "number" ? e.em : 0,
      seen: isTrue(e.visto), clients, times: Math.max(1, typeof e.vezes === "number" ? Math.trunc(e.vezes) : 1),
      phase: asText(e.fase), arguments: Object.keys(given).length ? written(given) : "",
      system: asked === client ? brandRecord(asText(given.sistema)).system : "",
    };
  });
}

export function parseMasks(root: unknown): JarvisMask[] | null {
  const o = asObject(root);
  if (!Array.isArray(o.mascaras)) return null;
  return list(o.mascaras).map((m) => ({ client: asText(m.cliente), at: jarvisDate(asText(m.criado_em)) }))
    .filter((m) => m.client !== "");
}

/** Some of his lists write the hour as text and some as seconds. */
const moment = (v: unknown): number | null => (typeof v === "number" ? v * 1000 : jarvisDate(asText(v)));

/** The comments still waiting for the panel, out of the tool that lists them. */
export function parseComments(root: unknown): JarvisComment[] | null {
  const card = asObject(asObject(root).card);
  if (!Array.isArray(card.itens)) return null;
  return list(card.itens).map((c) => ({
    id: asText(c.id), client: asText(c.cliente), text: asText(c.texto), reason: asText(c.motivo), at: moment(c.em),
  })).filter((c) => c.id !== "");
}

export function parseTracks(root: unknown): JarvisTrack[] | null {
  const o = asObject(root);
  // He answers an empty list when he could not look, and says so beside it.
  if (!Array.isArray(o.itens) || asText(o.erro) !== "") return null;
  return list(o.itens).map((x) => {
    const split = asObject(x.divergencia);
    return {
      client: asText(x.cliente), name: asText(x.titulo), state: asText(x.estado), at: moment(x.em),
      carrier: asText(x.nomeada), field: asText(split.campo),
      sources: list(split.fontes).map((s) => ({ name: asText(s.fonte), says: asText(s.diz) })),
    };
  }).filter((x) => x.client !== "");
}

/** Case ids marked as followed up today, on the day itself or through a later date. */
export function parseContacted(root: unknown): Set<string> | null {
  const o = asObject(root);
  if (!o.casos || typeof o.casos !== "object" || Array.isArray(o.casos)) return null;
  const today = asText(o.hoje);
  const out = new Set<string>();
  for (const [id, v] of Object.entries(o.casos as Obj)) {
    if (!v || typeof v !== "object") continue;
    const c = v as Obj;
    const until = asText(c.ate);
    if (typeof c.hoje === "string" || isTrue(c.hoje) || (until !== "" && until >= today)) out.add(id);
  }
  return out;
}

// ── The first message ────────────────────────────────────────────────────────

/**
 * Where a message Jarvis is sending is, out of the one line all of his go
 * through.
 *
 * - `waiting`, `going`: behind another of his, or on its way;
 * - `sent`; `stopped`: called off before it left;
 * - `failed`: it did not leave, and he says why;
 * - `held`: the one in front failed, and he let nothing after it leave;
 * - `unsure`: the button in Ato was pressed, and nothing came back to prove it;
 * - `lost`: he speaks of it no more, started again or on to another.
 */
export interface JarvisMessage {
  state: "waiting" | "going" | "sent" | "stopped" | "failed" | "held" | "unsure" | "lost";
  /** Jarvis's own words: the step he is at, how it ended, or, while it waits,
   *  what is in front of it. */
  words: string;
  /** Whether it can still be called off. */
  stops: boolean;
}

/** Failures from before the button in Ato: nothing left. */
export const UNPRESSED: ReadonlySet<string> =
  new Set(["sem_aba", "dialogo_fechado", "mensagem_incompleta", "iniciar_indisponivel"]);

/** The message numbered `id`. Null when the answer is not about his line. */
export function parseMessage(root: unknown, id: number): JarvisMessage | null {
  const o = asObject(root);
  if (typeof o.fase !== "string") return null;
  const now = (state: JarvisMessage["state"], words = "", stops = false): JarvisMessage => ({ state, words, stops });
  const words = asText(o.mensagem);
  if (o.id !== id) {
    if (list(o.fila).some((x) => x.id === id)) return now("waiting", asText(o.rotulo), true);
    return now(list(o.fila_parada).some((x) => x.id === id) ? "held" : "lost");
  }
  const pressed = isTrue(o.enviando);
  if (isTrue(o.rodando)) return now("going", words, asText(o.tipo) === "auto" && !pressed);
  const failure = asText(o.erro);
  if (failure === "") return now(o.fase.trim() === "pronto" ? "sent" : "unsure", words);
  if (failure === "cancelado_antes_de_enviar") return now("stopped", words);
  // Past his own time limit he stops watching, not working: it may leave yet.
  return now(failure === "demorou_demais" || (pressed && !UNPRESSED.has(failure)) ? "unsure" : "failed", words);
}

/** The number of a message already on its way to this client, asked for here or
 *  on their sheet. */
export function sendingTo(root: unknown, code: string): number | null {
  const o = asObject(root);
  const one = [...(isTrue(o.rodando) ? [o] : []), ...list(o.fila)]
    .find((x) => ["auto", "enviar"].includes(asText(x.tipo)) && code !== "" && asText(x.cliente) === code.toUpperCase());
  return typeof one?.id === "number" ? one.id : null;
}

/** When the last WhatsApp message Jarvis knows of went to a client, by any of
 *  their codes. */
export function lastSent(root: unknown, codes: ReadonlySet<string>): number | null {
  const wanted = new Set([...codes].map((x) => x.toUpperCase()));
  const all = Object.entries(asObject(asObject(root).feitos)).flatMap(([key, done]) =>
    wanted.has(key.split("|").pop()!.toUpperCase()) ? [jarvisDate(asText(asObject(asObject(done).whatsapp).em))] : [])
    .filter((at): at is number => at !== null);
  return all.length ? Math.max(...all) : null;
}

// ── A notice ─────────────────────────────────────────────────────────────────

export interface JarvisNotice {
  id: string;
  kind: JarvisKind;
  caseID: string;
  code: string;
  system: string;
  name: string;
  /** The stage, the brand, the time or the task: what stands beside the name. */
  about: string;
  hex: string;
  /** The stage left behind, or Jarvis's own sentence about what went wrong. */
  detail: string;
  reasons: string[];
  /** A passed audit, a tracking that is ready. */
  good: boolean;
  count: number;
  profile: string | null;
  minutesURL: string | null;
  recordingURL: string | null;
  reminded: boolean;
  /** When it reached Notchy. */
  at: number | null;
}

export const notice = (id: string, kind: JarvisKind, rest: Partial<JarvisNotice> = {}): JarvisNotice => ({
  caseID: "", code: "", system: "", name: "", about: "", hex: STAGE_GRAY, detail: "", reasons: [], good: true,
  count: 0, profile: null, minutesURL: null, recordingURL: null, reminded: false, at: null, ...rest, id, kind,
});

// What Jarvis told and his panel does not list, newest first: a notice comes in
// when it is told, or silently when it could not be, and leaves when he acts on
// it or takes it off. Taking it off changes nothing in Jarvis.

export const INBOX_MOST = 50;

export function inboxAdding(fresh: readonly JarvisNotice[], to: readonly JarvisNotice[], now: number): JarvisNotice[] {
  if (fresh.length === 0) return [...to];
  const stamped = fresh.map((n) => ({ ...n, at: n.at ?? now }));
  const kept = to.filter((old) => !stamped.some((n) => noticeReplaces(n, old)));
  return [...stamped, ...kept].slice(0, INBOX_MOST);
}

/** The id without its kind. */
const subject = (n: JarvisNotice): string => {
  const i = n.id.indexOf("|");
  return i < 0 ? "" : n.id.slice(i);
};

/** Whether `fresh` says what `old` said, only later: one client, one matter,
 *  one line. */
export function noticeReplaces(fresh: JarvisNotice, old: JarvisNotice): boolean {
  if (fresh.id === old.id) return true;
  // The recording brings the minutes with it.
  if (fresh.kind === "recording" && old.kind === "minutes") return subject(fresh) === subject(old);
  if (fresh.kind !== old.kind) return false;
  switch (fresh.kind) {
    case "arrival": case "stage": case "audit": case "tracking":
      return fresh.caseID !== "" && fresh.caseID === old.caseID;
    case "mask": return fresh.code === old.code;
    case "standby": return true;
    case "session": return fresh.about === old.about;
    case "task": return fresh.about === old.about && fresh.code === old.code;
    case "minutes": case "recording": case "ato": return false;
  }
}

/** What was already told, so a restart tells nothing twice. */
export interface JarvisSeen {
  /** False until the first reading: that one is where counting starts, and
   *  nothing in it is news. */
  started: boolean;
  stages: Record<string, string>;
  audits: Record<string, string>;
  tracking: Record<string, string>;
  arrivals: string[];
  masks: string[];
  faults: Record<string, number>;
  /** Meetings whose minutes ("a") or minutes and recording ("ag") were told. */
  meetings: Record<string, string>;
  faultsStarted: boolean;
  masksStarted: boolean;
  arrivalsStarted: boolean;
  standbyDay: string;
  morningDay: string;
  eveningDay: string;
  /** Kinds that came outside the hours, waiting for the next summary. */
  held: Partial<Record<JarvisKind, number>>;
}

export const newJarvisSeen = (): JarvisSeen => ({
  started: false, stages: {}, audits: {}, tracking: {}, arrivals: [], masks: [], faults: {}, meetings: {},
  faultsStarted: false, masksStarted: false, arrivalsStarted: false, standbyDay: "", morningDay: "", eveningDay: "",
  held: {},
});

/** What a reading brought: the cards to put up, and what goes to the list
 *  without opening the island or making a sound. */
export interface JarvisNews {
  cards: JarvisNotice[];
  quiet: JarvisNotice[];
}

/** A burst — thirty clients moved at once — is not thirty cards. */
export const MOST_AT_ONCE = 5;
/** When the overdue Standby is told, on days with one. */
export const STANDBY_MINUTE = 9 * 60;

export const normal = (s: string): string =>
  s.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase().split(/[^\p{L}\p{N}]+/u).filter((w) => w !== "").join(" ");

/** Whether a case is `me`'s: the same full name, or the same first name where
 *  one side only has that. */
export function isMine(owners: readonly string[], me: string): boolean {
  const words = (s: string) => normal(s).split(" ").filter((w) => w !== "");
  const mine = words(me);
  if (mine.length === 0) return false;
  return owners.some((owner) => {
    const o = words(owner);
    if (o[0] !== mine[0]) return false;
    return o.length === 1 || mine.length === 1 || o[o.length - 1] === mine[mine.length - 1];
  });
}

export function covers(c: JarvisCase | null, s: JarvisSettings, me: string): boolean {
  switch (s.clients) {
    case "everyone": return true;
    case "mine": return c ? isMine(c.owners, me) : false;
    case "mineOrNobody": return c ? c.owners.length === 0 || isMine(c.owners, me) : true;
  }
}

const bump = (held: JarvisSeen["held"], kind: JarvisKind) => { held[kind] = (held[kind] ?? 0) + 1; };

/**
 * What is new in `reading`, oldest question first, and `seen` moved on to it
 * in place.
 *
 * Everything is marked as seen whether or not it is told: turning a notice back
 * on must not replay the week it was off.
 */
export function jarvisNews(
  reading: JarvisReading, seen: JarvisSeen, settings: JarvisSettings, me: string, now: number,
): JarvisNews {
  const byID = new Map<string, JarvisCase>();
  for (const c of reading.cases) if (!byID.has(c.id)) byID.set(c.id, c);
  const found: JarvisNotice[] = [];
  const base = (kind: JarvisKind, id: string, c: JarvisCase | null, code = ""): JarvisNotice => {
    const r = c ? recordOf(c, code) ?? (code === "" ? mainRecord(c) : null) : null;
    return notice(`${kind}|${id}`, kind, {
      caseID: c?.id ?? "", code: r?.code ?? code, system: r?.system ?? "", name: c?.name ?? "",
      hex: c?.hex ?? STAGE_GRAY, profile: r?.profile ?? c?.profile ?? null,
    });
  };

  // Arrivals first: a client who just came in is that, not a change of stage.
  const arrived = new Set<string>();
  if (reading.arrivals) {
    const known = new Set(seen.arrivals);
    for (const a of reading.arrivals) {
      const key = arrivalKey(a), c = byID.get(a.caseID) ?? caseNamed(reading, a.code);
      // Whose client it is comes from the map: not there yet, the answer waits
      // for the next reading instead of being no.
      if (!c && seen.arrivalsStarted && !covers(null, settings, me)) continue;
      if (known.has(key)) continue;
      known.add(key);
      seen.arrivals.push(key);
      if (!seen.arrivalsStarted) continue;
      arrived.add(c?.id ?? a.caseID);
      if (settings.stagesOff.includes(a.stage) || !covers(c, settings, me)) continue;
      const n = { ...base("arrival", key, c), caseID: c?.id ?? a.caseID, name: c?.name ?? a.name, about: a.stage, hex: a.hex };
      found.push(c ? n : { ...n, code: a.code });
    }
    seen.arrivalsStarted = true;
  }

  for (const c of reading.cases) {
    const before = seen.stages[c.id];
    seen.stages[c.id] = c.stage;
    if (before !== undefined && before !== c.stage && seen.started && !arrived.has(c.id)
        && !settings.stagesOff.includes(c.stage) && covers(c, settings, me)) {
      found.push({ ...base("stage", `${c.id}|${c.stage}|${dayKey(now)}`, c), about: c.stage, detail: before });
    }
    if (c.audit) {
      const mark = c.audit.when + (c.audit.approved ? "|ok" : "|no");
      const old = seen.audits[c.id];
      seen.audits[c.id] = mark;
      if (old !== mark && seen.started && covers(c, settings, me)) found.push(auditNotice(c, c.audit));
    }
    if (c.tracking !== null) {
      const mark = c.tracking + (c.trackingStuck ? "!" : "");
      const old = seen.tracking[c.id];
      seen.tracking[c.id] = mark;
      if (old !== mark && seen.started && (c.tracking === "pronto" || c.trackingStuck) && covers(c, settings, me)) {
        found.push({
          ...base("tracking", `${c.id}|${mark}`, c), good: !c.trackingStuck, detail: c.tracking, hex: "#FF8A3D",
          system: "Toletus", code: c.toletusCode ?? c.code, profile: c.toletus ?? c.profile,
        });
      }
    }
  }

  if (reading.masks) {
    const masks = reading.masks;
    const known = new Set(seen.masks);
    for (const m of masks) {
      const key = maskKey(m);
      if (known.has(key)) continue;
      known.add(key);
      if (!seen.masksStarted) continue;
      const c = caseNamed(reading, m.client);
      if (!covers(c, settings, me)) continue;
      found.push({ ...base("mask", key, c, m.client), name: c?.name ?? m.client, hex: "#F5A524" });
    }
    seen.masks = [...known].filter((k) => masks.some((m) => k.startsWith(`${m.client}|`)));
    seen.masksStarted = true;
  }

  if (reading.faults) {
    for (const f of reading.faults) {
      const before = seen.faults[f.id];
      seen.faults[f.id] = f.last;
      if (!seen.faultsStarted || f.seen || !(before === undefined || f.last > before)) continue;
      if (f.code.startsWith("sessao_caiu")) {
        const colon = f.code.indexOf(":");
        const target = colon < 0 ? "" : f.code.slice(colon + 1);
        found.push({
          ...base("session", faultMark(f), null),
          about: target.slice(0, 1).toUpperCase() + target.slice(1), hex: "#F5A524",
        });
      } else if (f.origin === "corrente" || f.origin === "ferramenta") {
        const c = caseNamed(reading, f.client);
        if (f.client !== "" && !covers(c, settings, me)) continue;
        const n = base("task", faultMark(f), c, f.client);
        found.push({
          ...n, code: f.client, system: f.client === "" || n.system === "" ? f.system : n.system,
          name: c?.name ?? f.client, about: f.tool, detail: f.message, hex: "#F4505E",
        });
      }
    }
    const live = new Set(reading.faults.map((f) => f.id));
    seen.faults = Object.fromEntries(Object.entries(seen.faults).filter(([k]) => live.has(k)));
    seen.faultsStarted = true;
  }

  // Once a day, from nine.
  const today = dayKey(now);
  if (seen.standbyDay !== today && minuteOf(now) >= Math.max(STANDBY_MINUTE, settings.from) && isOpenHour(settings, now)) {
    const late = overdue(reading, settings, me, now).length;
    if (reading.cases.length > 0) seen.standbyDay = today;
    if (late > 0) found.push(notice(`standby|${today}`, "standby", { count: late, hex: stageHex(STAGE_STANDBY) }));
  }
  if (reading.cases.length > 0) seen.started = true;

  const wanted = found.filter((n) => tells(settings, n.kind, now));
  if (!isOpenHour(settings, now) || isPaused(settings, now)) {
    for (const n of wanted) bump(seen.held, n.kind);
    return { cards: [], quiet: wanted };
  }
  // What is over the most goes to the list and the summary with the rest.
  for (const n of wanted.slice(MOST_AT_ONCE)) bump(seen.held, n.kind);
  return { cards: wanted.slice(0, MOST_AT_ONCE), quiet: wanted.slice(MOST_AT_ONCE) };
}

export function auditNotice(c: JarvisCase, a: JarvisAudit): JarvisNotice {
  const r = recordNamed(c, a.brand) ?? mainRecord(c);
  return notice(`audit|${c.id}|${a.when}`, "audit", {
    caseID: c.id, code: r.code, system: r.system, name: c.name, about: a.brand,
    hex: a.approved ? "#49B47F" : "#F4505E", reasons: a.reasons, good: a.approved, profile: r.profile ?? c.profile,
  });
}

// ── Acting on one ────────────────────────────────────────────────────────────

/** The client a notice is about, by whatever it has that names them. */
export function clientOf(n: JarvisNotice, r: JarvisReading): JarvisCase | null {
  const byID = n.caseID === "" ? undefined : r.cases.find((c) => c.id === n.caseID);
  if (byID) return byID;
  // An older Notchy kept the arrival's own name, which has the client's in it.
  const parts = n.caseID.split(":").filter((p) => p !== "");
  const inside = parts.length > 1 ? r.cases.find((c) => parts.includes(c.id)) : undefined;
  if (inside) return inside;
  for (const code of [n.code, ...codesIn(n.name)]) {
    const c = caseNamed(r, code);
    if (c) return c;
  }
  const name = normal(n.name), same = r.cases.filter((c) => normal(c.name) === name);
  // Two clients under one name: which of them it is, is not known.
  return name.length >= 4 && same.length === 1 ? same[0]! : null;
}

/**
 * The notice with what the map knows now. One told before the client was on it,
 * or saved by an older Notchy, has no code or the wrong system, and every
 * button on it would ask Jarvis about nobody.
 */
export function repaired(old: JarvisNotice, r: JarvisReading): JarvisNotice {
  if (old.kind === "standby" || old.kind === "session" || old.kind === "ato" || r.cases.length === 0) return old;
  let n = old;
  if (n.kind === "task") {
    const f = r.faults?.find((x) => n.id === `${n.kind}|${faultMark(x)}`);
    if (f && f.client !== n.code) {
      n = { ...n, code: f.client, caseID: "", system: f.system, profile: null, name: caseNamed(r, f.client)?.name ?? f.client };
    }
    if (n.code === "") return n;
  }
  const c = clientOf(n, r);
  if (!c) return n;
  n = { ...n, caseID: c.id, name: n.name === "" ? c.name : n.name };
  if (n.kind === "tracking") {
    return { ...n, system: "Toletus", code: c.toletusCode ?? c.code, profile: c.toletus ?? c.profile };
  }
  // What names its own record keeps it; the rest is about the client.
  const brand = n.kind === "audit" ? brandRecord(n.about === "" ? n.system : n.about) : null;
  const named = (brand && brand.code !== "" ? recordNamed(c, recordBrand(brand)) : null) ?? recordOf(c, n.code);
  if (!named && n.code !== "" && (n.kind === "mask" || n.kind === "task" || n.kind === "minutes" || n.kind === "recording")) return n;
  const it = named ?? mainRecord(c);
  return { ...n, code: it.code, system: it.system, profile: it.profile ?? c.profile };
}

/** Whom to ask Jarvis about: never nobody, which he answers with "which
 *  client?". */
export const whoIs = (n: JarvisNotice): string => (n.code === "" ? n.name : n.code);

/** Every code of the client a notice is about. */
export function codesOf(n: JarvisNotice, r: JarvisReading): Set<string> {
  const c = n.caseID === "" ? undefined : r.cases.find((x) => x.id === n.caseID);
  return new Set([n.code, ...(c?.codes ?? []), ...(c?.records ?? []).map((x) => x.code)].filter((x) => x !== ""));
}

/** What Jarvis files a system's messages under, and picks the Ato channel by. */
export const channelOf = (system: string): string =>
  ["Actuar The New", "Actuar legado"].includes(system) ? "Actuar" : system;

/** The records an audit from this card goes through. A client who just arrived
 *  is audited whole; audited again, it is what had failed. */
export function toAudit(n: JarvisNotice, r: JarvisReading): JarvisRecord[] {
  const own: JarvisRecord = { system: n.system, code: whoIs(n), profile: n.profile };
  const c = n.caseID === "" ? undefined : r.cases.find((x) => x.id === n.caseID);
  if (!c) return [own];
  if (n.kind === "arrival") return c.records.length === 0 ? [own] : c.records;
  if (n.kind !== "audit") return [own];
  const others = (c.audit?.failed ?? []).map((b) => recordNamed(c, b))
    .filter((x): x is JarvisRecord => x !== null && x.code !== own.code);
  return [own, ...others];
}

/** One verdict for the client, written as Jarvis writes it on the map. */
export function mergedAudit(all: readonly JarvisVerdict[], when: string): JarvisAudit {
  const failing = all.filter((v) => !v.approved);
  const reasons = all.length === 1 ? all[0]!.reasons : failing.flatMap((v) => {
    const brand = recordBrand(v.record);
    return v.reasons.map((x) => (x.startsWith(brand) ? x : `${brand}: ${x}`));
  });
  const first = failing[0] ?? all[0];
  return {
    approved: failing.length === 0, when, reasons, brand: first ? recordBrand(first.record) : "",
    failed: failing.map((v) => recordBrand(v.record)),
  };
}

/** Where in Jarvis's page a card's "Open Jarvis" goes: the client's own sheet,
 *  or the list the card is about. */
export function pageFor(n: JarvisNotice): string {
  if (n.kind === "standby") return "aba=standby";
  const who = n.caseID || n.code;
  return who !== "" ? `cliente=${who}` : n.kind === "task" || n.kind === "session" ? "aba=erros" : "";
}

export function overdue(r: JarvisReading, s: JarvisSettings, me: string, now: number): JarvisCase[] {
  const today = dayStart(now);
  return r.cases.filter((c) =>
    c.stage === STAGE_STANDBY && c.returnsAt !== null && c.returnsAt < today && covers(c, s, me));
}

/** Clients waiting for contact with no follow-up marked today. Null when Jarvis
 *  did not say. */
export function uncontacted(r: JarvisReading, s: JarvisSettings, me: string): JarvisCase[] | null {
  const done = r.contacted;
  if (!done) return null;
  return r.cases.filter((c) => c.stage === STAGE_CONTACT && !done.has(c.id) && covers(c, s, me));
}

/** Meetings of today that should have ended, with a client Jarvis can look up,
 *  and still short of their minutes or their recording. */
export function meetingsToCheck(r: JarvisReading, seen: JarvisSeen, now: number): JarvisMeeting[] {
  const today = dayKey(now);
  return r.meetings.filter((m) =>
    m.day === today && m.code !== "" && seen.meetings[meetingKey(m)] !== "ag"
    && m.starts !== null && now - m.starts >= 40 * 60_000);
}

// ── The summaries ────────────────────────────────────────────────────────────

/** Which summary is due. Late by up to three hours — the computer was asleep —
 *  it still comes; later than that it is not a summary of the morning. */
export function summaryDue(s: JarvisSettings, seen: JarvisSeen, now: number): { morning: boolean; evening: boolean } {
  if (!isWorkday(s, now) || isPaused(s, now)) return { morning: false, evening: false };
  const m = minuteOf(now), today = dayKey(now);
  const evening = s.eveningOn && seen.eveningDay !== today && m >= s.eveningAt && m < s.eveningAt + 180;
  const morning = s.morningOn && seen.morningDay !== today && m >= s.morningAt && m < s.morningAt + 180;
  return { morning: morning && !evening, evening };
}

/** Whose message this is: the client's stage, by the code in their name or,
 *  failing that, by the whole name. */
export function stageOf(names: readonly string[], cases: readonly JarvisCase[]): { name: string; hex: string } | null {
  for (const name of names) {
    for (const code of codesIn(name)) {
      const c = cases.find((x) => x.codes.includes(code));
      if (c) return { name: c.stage, hex: c.hex };
    }
  }
  for (const name of names) {
    const n = normal(name);
    if (n.length < 4) continue;
    const same = cases.filter((c) => normal(c.name) === n);
    // Two clients under one name: which of them wrote is not known.
    if (same.length === 1) return { name: same[0]!.stage, hex: same[0]!.hex };
  }
  return null;
}

export const codesIn = (s: string): string[] =>
  s.toUpperCase().split(/[^\p{L}\p{N}]+/u).filter((w) => /^[A-Z]{2}[0-9]{4}$/.test(w));

/** The tab a failure says was missing, among those Jarvis can open. */
export function tabIn(message: string, tool: string): string | null {
  const known: [string, string[]][] = [
    ["gem", ["gemini", "gem"]], ["facilfit", ["facil fit", "facilfit"]], ["actuar", ["actuar", "toletus"]],
    ["ediz", ["ediz"]], ["ato", ["ato", "whatsapp"]], ["painel", ["painel"]], ["drive", ["drive"]],
    ["zoho", ["zoho", "email"]],
  ];
  const words = ` ${normal(`${message} ${tool}`)} `;
  return known.find(([, names]) => names.some((n) => words.includes(` ${n} `)))?.[0] ?? null;
}

/** Tasks that only read, and so may be repeated from a card. Anything that
 *  writes or sends opens in Jarvis. */
export const READ_ONLY_TOOLS: ReadonlySet<string> =
  new Set(["auditoria_comercial", "rastreio_cliente", "mascara_pendente", "reunioes_descricao"]);
