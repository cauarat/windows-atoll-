// Jarvis's own notices panel, inside the island: what is on it, in which
// colour, in which order, and what went wrong — port of JarvisBoard.swift.
//
// Pure, like `jarvisRules`: `tests/jarvis-board.ts` holds it, with the scenes
// of the Mac's `tests/JarvisBoardTests.swift`. The words are in `views/jarvis`,
// because they are translated there.

import {
  JARVIS_STAGES, STAGE_STANDBY, arrivalKey, covers, dayKey, dayStart, defaultJarvisSettings, maskNoticeID, notice,
  type JarvisArrival, type JarvisCase, type JarvisComment, type JarvisFault, type JarvisKind, type JarvisMask,
  type JarvisNotice, type JarvisReading, type JarvisSettings, type JarvisTrack,
} from "./jarvisRules";

/** The four tabs of his panel, in the order it has them. */
export const JARVIS_COLORS = ["standby", "arrived", "fault", "todo"] as const;
export type JarvisColor = (typeof JARVIS_COLORS)[number];

/** What went wrong is in this one too, whatever the tab it is under. */
export const JARVIS_RED = "#F4505E";
export const JARVIS_COLOR_HEX: Record<JarvisColor, string> = {
  standby: JARVIS_RED, arrived: "#60A5FA", fault: "#FACC15", todo: "#34D399",
};

export type JarvisSource =
  | { kind: "standby"; of: JarvisCase }
  | { kind: "arrival"; of: JarvisArrival }
  | { kind: "fault"; of: JarvisFault }
  | { kind: "mask"; of: JarvisMask }
  | { kind: "comment"; of: JarvisComment }
  | { kind: "track"; of: JarvisTrack }
  /** What Notchy was told and the panel has no tab for. */
  | { kind: "notice"; of: JarvisNotice };
export type JarvisGroup =
  | "late" | "soon" | "masks" | "comments" | "tracking" | "others" | `stage|${string}` | `day|${number}`;
export type JarvisTrouble = "audit" | "error";

/** One line of the panel. */
export interface JarvisItem {
  id: string;
  color: JarvisColor;
  group: JarvisGroup;
  source: JarvisSource;
  name: string;
  /** The client's code, as Jarvis's tools take it. */
  code: string;
  caseID: string;
  at: number | null;
  trouble: JarvisTrouble | null;
}

export const itemHex = (i: JarvisItem): string => (i.trouble ? JARVIS_RED : JARVIS_COLOR_HEX[i.color]);

/** A mask leaves when it is approved or thrown away, and by nothing else. */
export const canBeRead = (i: JarvisItem): boolean => i.source.kind !== "mask";

/** Taken off one by one. What Standby and the new clients show is where the
 *  client is, so those only leave all together. */
export const clears = (i: JarvisItem): boolean => canBeRead(i) && (i.color === "fault" || i.color === "todo");

const KIND_OF: Record<Exclude<JarvisSource["kind"], "notice">, JarvisKind> = {
  standby: "standby", arrival: "arrival", fault: "task", comment: "task", mask: "mask", track: "tracking",
};

/** The card the store knows how to run, with this client in it. */
export const itemNotice = (i: JarvisItem): JarvisNotice =>
  i.source.kind === "notice" ? i.source.of
    : notice(i.id, KIND_OF[i.source.kind],
      { caseID: i.caseID, code: i.code, name: i.name, hex: itemHex(i), good: i.trouble === null });

/** The same error happening again is another notice. */
export const faultItemID = (f: JarvisFault): string => `fault|${f.id}|${f.last}`;

/** What a notice is called on the panel: an error told as a card of its own is
 *  a line there too. */
export const boardID = (n: JarvisNotice): string => n.id.replace(/^(task|session)\|/, "fault|");

/** This verdict and no later one: another reason to stop is another notice. */
export const trackKey = (x: JarvisTrack): string =>
  [x.client, x.state, x.field, ...(x.sources.length ? x.sources.map((s) => `${s.name}=${s.says}`) : [x.carrier])].join("|");

/** How far ahead a return is worth showing: the panel's own three days. */
const SOON = 3 * 86_400_000;

/** The kinds of notice with no tab of their own. The others are already there
 *  as what they are about: the client, the error, the mask. */
export const OTHER_KINDS: ReadonlySet<JarvisKind> = new Set(["audit", "stage", "minutes", "recording", "tracking"]);

export function boardItems(
  r: JarvisReading,
  { inbox = [], read = new Set(), settings, me, now }: {
    inbox?: readonly JarvisNotice[]; read?: ReadonlySet<string>; settings: JarvisSettings; me: string; now: number;
  },
): JarvisItem[] {
  const byCode = new Map<string, JarvisCase>(), byID = new Map<string, JarvisCase>();
  for (const c of r.cases) {
    byID.set(c.id, c);
    for (const code of c.codes) if (!byCode.has(code)) byCode.set(code, c);
  }
  const covered = (c: JarvisCase | undefined) => covers(c ?? null, settings, me);

  // The errors first: they are what turns the rest red.
  const faults = (r.faults ?? []).filter((f) =>
    !f.seen && !read.has(faultItemID(f)) && (f.client === "" || covered(byCode.get(f.client))))
    .sort((a, b) => b.last - a.last);
  const lastFault = new Map<string, number>();
  for (const f of faults) {
    for (const client of [...f.clients, f.client]) {
      if (client === "") continue;
      const who = byCode.get(client)?.id ?? client;
      lastFault.set(who, Math.max(lastFault.get(who) ?? 0, f.last));
    }
  }
  /** An error of the client's since then, that he has not put away. */
  const failed = (who: string, since: number | null) => {
    const last = lastFault.get(who);
    return last !== undefined && last * 1000 >= (since ?? 0);
  };

  const standby: JarvisItem[] = [];
  for (const c of r.cases) {
    if (c.stage !== STAGE_STANDBY || !covered(c) || c.returnsAt === null || c.returnsAt - now > SOON) continue;
    const left = c.returnsAt - now, late = left <= 0;
    const period = c.standbyID || `${c.id}:${c.standbySince ?? 0}`;
    const mark = late ? dayKey(now) : left <= 86_400_000 ? "24h" : "3d";
    standby.push({
      id: `standby|${period}|${mark}`, color: "standby", group: late ? "late" : "soon", source: { kind: "standby", of: c },
      name: c.name, code: c.code, caseID: c.id, at: c.returnsAt, trouble: null,
    });
  }
  standby.sort((a, b) => a.at! - b.at!);

  const stageAt = (name: string) => {
    const i = JARVIS_STAGES.findIndex((s) => s.name === name);
    return i < 0 ? JARVIS_STAGES.length : i;
  };
  const arrived = (r.arrivals ?? []).flatMap((a): { stage: string; item: JarvisItem }[] => {
    const c = byID.get(a.caseID);
    if (settings.stagesOff.includes(a.stage) || !covered(c)) return [];
    const trouble = c?.audit?.approved === false ? "audit" : c && failed(c.id, a.at) ? "error" : null;
    return [{ stage: a.stage, item: {
      id: arrivalNoticeID(a), color: "arrived", group: `stage|${a.stage}`, source: { kind: "arrival", of: a },
      name: c?.name ?? a.name, code: c?.code ?? "", caseID: a.caseID, at: a.at, trouble,
    } }];
  }).sort((x, y) => stageAt(x.stage) - stageAt(y.stage)
    || (x.stage < y.stage ? -1 : x.stage > y.stage ? 1 : 0)
    || (y.item.at ?? 0) - (x.item.at ?? 0)).map((x) => x.item);

  const errors = faults.map((f): JarvisItem => {
    const at = f.last * 1000, c = byCode.get(f.client);
    return {
      id: faultItemID(f), color: "fault", group: `day|${dayStart(at)}`, source: { kind: "fault", of: f },
      name: c?.name ?? (f.client || "Jarvis"), code: f.client, caseID: c?.id ?? "", at, trouble: null,
    };
  });

  const newest = (items: JarvisItem[]) => items.sort((a, b) => (b.at ?? 0) - (a.at ?? 0));
  const todo = (
    id: string, group: JarvisGroup, source: JarvisSource, client: string, name: string, at: number | null,
    trouble: JarvisTrouble | null,
  ): JarvisItem[] => {
    const c = byCode.get(client);
    return covered(c)
      ? [{ id, color: "todo", group, source, name: c?.name ?? (name || client), code: client, caseID: c?.id ?? "", at, trouble }]
      : [];
  };
  const masks = newest((r.masks ?? []).flatMap((m) => todo(maskNoticeID(m), "masks", { kind: "mask", of: m }, m.client, "", m.at,
    failed(byCode.get(m.client)?.id ?? m.client, m.at) ? "error" : null)));
  const comments = newest((r.comments ?? []).flatMap((c) =>
    todo(`comment|${c.id}`, "comments", { kind: "comment", of: c }, c.client, "", c.at, "error")));
  const tracks = newest((r.tracks ?? []).flatMap((x) =>
    todo(`track|${trackKey(x)}`, "tracking", { kind: "track", of: x }, x.client, x.name, x.at, "error")));
  const stuck = new Set((r.tracks ?? []).map((x) => byCode.get(x.client)?.id ?? x.client));
  const rest = newest(inbox.filter((n) =>
    OTHER_KINDS.has(n.kind) && (n.good || n.kind !== "tracking" || !(stuck.has(n.caseID) || stuck.has(n.code))))
    .map((n): JarvisItem => ({
      id: n.id, color: "todo", group: "others", source: { kind: "notice", of: n }, name: n.name || "Jarvis", code: n.code,
      caseID: n.caseID, at: n.at, trouble: n.good ? null : n.kind === "audit" ? "audit" : "error",
    })));

  return [...standby, ...arrived, ...errors, ...masks, ...comments, ...tracks, ...rest].filter((i) => !read.has(i.id));
}

/** This arrival's own name, on the panel and as a card. */
export const arrivalNoticeID = (a: JarvisArrival): string => `arrival|${arrivalKey(a)}`;

/** What was marked as read and is still in Jarvis. A question he did not answer
 *  this time forgets nothing. */
export function prunedRead(read: ReadonlySet<string>, r: JarvisReading, now: number): Set<string> {
  if (read.size === 0) return new Set();
  const settings = { ...defaultJarvisSettings(), stagesOff: [] };
  const live = new Set(boardItems(r, { settings, me: "", now }).map((i) => i.id));
  const silent = ([["arrival|", r.arrivals], ["fault|", r.faults], ["mask|", r.masks], ["comment|", r.comments],
    ["track|", r.tracks]] as const).filter(([, answer]) => answer === null).map(([prefix]) => prefix);
  return new Set([...read].filter((id) => live.has(id) || silent.some((p) => id.startsWith(p))));
}

/** `next`, with the last one's answers where Jarvis gave none: a question that
 *  failed must not empty its tab. */
export const filledFrom = (next: JarvisReading, old: JarvisReading): JarvisReading => ({
  ...next,
  arrivals: next.arrivals ?? old.arrivals,
  faults: next.faults ?? old.faults,
  masks: next.masks ?? old.masks,
  comments: next.comments ?? old.comments,
  tracks: next.tracks ?? old.tracks,
});
