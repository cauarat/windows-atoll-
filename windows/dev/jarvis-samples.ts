// Made-up notices, for a look at the cards without a Jarvis: the same scenes,
// word for word, as NOTCHY_SEED_JARVIS on the Mac (JarvisSamples.swift). No
// real client is in here. Not part of the app bundle.

import { setLanguage, t, type Language } from "../src/core/i18n";
import type { JarvisColor } from "../src/core/jarvisBoard";
import {
  STAGE_STANDBY, emptyReading, notice,
  type JarvisCase, type JarvisKind, type JarvisNotice, type JarvisReading,
} from "../src/core/jarvisRules";
import { Jarvis, type JarvisDay, type JarvisDayRow } from "../src/core/jarvisStore";

export const SCENES = [
  "arrival", "auditing", "failed1", "failed", "failed4", "passed", "stage", "minutes", "recording",
  "mask", "masktext", "maskconfirm", "maskredo", "standby", "session", "task", "tracking", "opened", "draft",
  "morning", "evening", "inbox", "inbox-standby", "inbox-arrived", "inbox-fault", "inbox-todo",
  "card-standby", "card-arrival", "card-fault", "card-mask", "card-comment", "card-track", "empty", "down",
] as const;

const GYM = "Academia Exemplo", STUDIO = "Studio Modelo", BOX = "Box Fictício";

const REASONS = [
  "2 parcela(s) VENCIDA(s), somando R$ 780,00 (e mais 1 a vencer)",
  "sem formalização de assinatura do contrato (ninguém assinou ainda), e nenhum documento assinado anexado em Documentos",
  "3 parcela(s) com mensalidade de R$ 100,00 além do valor inicial — na tabela a mensalidade é R$ 120,00. Corrigir o cadastro antes da implantação",
  "comentário de Ana em 10/12/2026 cita R$ 100,00 — acordo fora do padrão do contrato",
];

function sample(kind: JarvisKind, name: string, about: string, hex: string, more: Partial<JarvisNotice> = {}): JarvisNotice {
  return notice(`sample|${kind}`, kind, {
    caseID: "sample", code: "AA0000", system: "Toletus", name, about, hex, profile: "https://example.invalid/", ...more,
  });
}

/** Puts one of them up. Nothing is saved, and nothing is asked of the real one. */
export function fill(scene: string): void {
  const lang = new URLSearchParams(location.search).get("lang");
  if (lang) setLanguage(lang as Language);
  Jarvis.seedForPreview();
  const arrival = sample("arrival", GYM, "Aguardando contato", "#5ACBE2");
  const mask = sample("mask", BOX, "", "#F5A524");
  const tracking = sample("tracking", GYM, "", "#FF8A3D", { detail: "pronto" });
  const stage = sample("stage", STUDIO, "Aguardando despacho", "#9776C6", { detail: "Aguardando contato" });
  const failed = (reasons: string[]) => sample("audit", GYM, "Toletus", "#F4505E", { good: false, reasons });
  const meeting = { about: t("Today's meeting, %@", "14h"), minutesURL: "https://example.invalid/ata" };
  // "inbox-todo" is one colour whole; "card-mask" is the first mask of it, opened.
  if (scene.startsWith("inbox-")) return Jarvis.previewBoard(board(), [], { color: scene.slice(6) as JarvisColor });
  if (scene.startsWith("card-")) return Jarvis.previewBoard(board(), [], { opening: scene.slice(5) });
  switch (scene) {
    case "arrival": return Jarvis.preview(arrival);
    case "auditing": return Jarvis.preview(arrival, null, { kind: "working", label: t("Auditing") });
    case "failed1": return Jarvis.preview(failed(REASONS.slice(0, 1)));
    case "failed": return Jarvis.preview(failed(REASONS.slice(0, 2)));
    case "failed4": return Jarvis.preview(failed(REASONS));
    case "passed": return Jarvis.preview(sample("audit", GYM, "Toletus", "#49B47F", { good: true }));
    case "stage": return Jarvis.preview(stage);
    case "minutes": return Jarvis.preview(sample("minutes", STUDIO, "", "#49B47F", meeting));
    case "recording":
      return Jarvis.preview(sample("recording", STUDIO, "", "#49B47F", { ...meeting, recordingURL: "https://example.invalid/video" }));
    case "mask": return Jarvis.preview(mask);
    case "masktext":
      return Jarvis.preview(mask, null, { kind: "reading", text: "1ª conexão realizada com a responsável do Box Fictício.\n\nForam apresentados o cadastro de alunos, os planos e a agenda de aulas. A responsável vai enviar a planilha de alunos até sexta.\n\nPróximo passo: conferir a planilha e marcar a 2ª conexão.\n\n(Texto de exemplo)" }, true);
    case "maskconfirm": return Jarvis.preview(mask, null, { kind: "confirm", action: "approve" }, true);
    case "maskredo": return Jarvis.preview(mask, null, { kind: "confirm", action: "redo" }, true);
    case "standby": return Jarvis.preview(sample("standby", "", "", "#C4705F", { count: 32 }));
    case "session": return Jarvis.preview(sample("session", "", "Toletus", "#F5A524"));
    case "task":
      return Jarvis.preview(sample("task", STUDIO, "copiar_mascara", "#F4505E", { detail: "Não deu: a aba do Painel estava fechada." }));
    case "tracking": return Jarvis.preview(tracking);
    case "opened": return Jarvis.preview(tracking, null, { kind: "opened" }, true);
    case "draft":
      return Jarvis.preview(tracking, null, { kind: "draft", text: "Olá, Maria! O equipamento da Academia Exemplo foi despachado pela Transportadora Fictícia. Nota 0000, prazo de 5 dias úteis.\n\n(Texto de exemplo)" }, true);
    case "inbox": return Jarvis.previewBoard(board());
    case "empty": return Jarvis.previewBoard(emptyReading());
    case "down": return Jarvis.previewBoard(emptyReading(), [], { down: true });
    default: return Jarvis.preview(null, day(scene === "evening"));
  }
}

const HOUR = 3_600_000, DAY = 24 * HOUR;

/** A panel with something in every colour, and an error in three of them. It
 *  goes through the same rules as the real one. */
function board(): JarvisReading {
  const now = Date.now();
  const r = emptyReading();
  const client = (name: string, code: string, stage: string, more: Partial<JarvisCase> = {}): JarvisCase => {
    const c: JarvisCase = {
      id: `sample-${code}`, name, stage, hex: "#9398A1", codes: [code], system: "Toletus", code,
      profile: null, toletus: null, toletusCode: null, owners: ["Ana"], audit: null, returnsAt: null,
      tracking: null, trackingStuck: false, nodes: [`sample-${code}`], standbySince: null, standbyID: "", ...more,
    };
    r.cases.push(c);
    return c;
  };
  const away: [string, number, number][] = [
    ["Academia Exemplo", -12, 55], ["Studio Modelo", -11, 48], ["Box Fictício", -9, 41], ["Clube Teste", -6, 33],
    ["Espaço Amostra", -3, 27], ["Arena Exemplo", 1, 12], ["Academia Modelo", 2, 9], ["Studio Fictício", 2.9, 6]];
  away.forEach(([name, back, since], i) => client(name, `AA00${10 + i}`, STAGE_STANDBY,
    { returnsAt: now + back * DAY, standbySince: now - since * DAY }));
  const came: [string, string, number][] = [
    ["Box Teste", "Contrato pendente", 0.35], ["Clube Amostra", "Contrato pendente", 0.75],
    ["Espaço Exemplo", "Contrato pendente", 2.1], ["Arena Modelo", "Aguardando contato", 3.1],
    ["Academia Fictícia", "Aguardando contato", 5.1], ["Studio Teste", "Aguardando contato", 6.1],
    ["Box Amostra", "Aguardando contato", 8.1]];
  r.arrivals = came.map(([name, stage, ago], i) => {
    const c = client(name, `BB00${10 + i}`, stage, i ? {}
      : { audit: { approved: false, when: "", reasons: ["2 parcelas vencidas"], brand: "Toletus" } });
    return { caseID: c.id, name, stage, hex: c.hex, at: now - ago * HOUR, id: c.id };
  });
  const went = [["agendar_reuniao", "Não encontrou horário para a 1ª conexão."],
    ["auditoria_comercial", "Não conseguiu ler o cadastro do cliente."],
    ["enviar_whatsapp", "A mensagem não saiu."], ["restaurar_sessoes", "A sessão do painel expirou."]];
  r.faults = ["AA0010", "AA0013", "AA0012", "AA0011", "AA0014", "AA0015", "AA0016", "AA0017"].map((who, i) => ({
    id: String(i), origin: "ferramenta", tool: went[i % 4][0], code: "exemplo", message: went[i % 4][1], client: who,
    last: (now - (i === 0 ? 0.6 : i < 5 ? i * 0.9 : 24 + i) * HOUR) / 1000,
    seen: false, clients: [who], times: i === 0 ? 3 : 1, phase: "", arguments: "",
  }));
  const drafts: [string, number][] = [["Studio Amostra", 1.1], ["Arena Fictícia", 3.1], ["Clube Exemplo", 25]];
  r.masks = drafts.map(([name, ago], i) =>
    ({ client: client(name, `CC00${10 + i}`, "Aguardando contato").code, at: now - ago * HOUR }));
  r.comments = [{ id: "1", client: client("Espaço Fictício", "DD0010", "Aguardando contato").code,
    text: "Cliente confirmou a planilha de alunos para sexta.", reason: "", at: now - 4.1 * HOUR }];
  r.tracks = [{ client: client("Box Exemplo", "EE0010", "Aguardando despacho").code, name: "Box Exemplo",
    state: "parado", at: now - 2.1 * DAY, carrier: "", field: "", sources: [] }];
  return r;
}

function day(evening: boolean): JarvisDay {
  const row = (text: string, side = ""): JarvisDayRow => ({ text, side, caseID: "" });
  const clients = (n: number) => (n === 1 ? t("1 client") : t("%lld clients", n));
  if (evening) {
    return {
      evening, asked: false, clock: "17h30",
      numbers: [
        { value: 1, label: t("new client") }, { value: 3, label: t("meetings held") },
        { value: 1, label: t("mask to review") }, { value: 4, label: t("need you") },
      ],
      columns: [
        { title: t("Arrived today"), rows: [row(`${GYM}, Aguardando contato`, "Bruno")] },
        {
          title: t("Today's meetings"), rows: [
            row(`10h, ${BOX}`, t("minutes and recording")), row(`14h, ${STUDIO}`, t("minutes ready")),
            row("16h30, Clube Teste", t("no minutes yet")),
          ],
        },
        { title: t("Masks to review"), rows: [row("Clube Teste", t("since %@", "8h"))] },
        {
          title: t("Left for tomorrow"), rows: [
            row(t("No contact marked"), clients(3)), row(t("Audit failed"), clients(1)), row(t("First meeting"), "9h"),
          ],
        },
      ],
    };
  }
  return {
    evening, asked: false, clock: "8h30",
    numbers: [
      { value: 2, label: t("new clients") }, { value: 3, label: t("meetings today") },
      { value: 2, label: t("masks to review") }, { value: 8, label: t("need you") },
    ],
    columns: [
      { title: t("New clients"), rows: [row(`${GYM}, Aguardando contato`, "Bruno"), row(`${STUDIO}, Contrato pendente`, "Ana")] },
      {
        title: t("Today's meetings"), rows: [
          row(`10h, ${BOX}`, "Aguardando contato"), row(`14h, ${STUDIO}`, "Aguardando contato"),
          row("16h30, Clube Teste", "1ª mensalidade"),
        ],
      },
      { title: t("Masks to review"), rows: [row(BOX, t("since yesterday")), row("Clube Teste", t("since %@", "8h"))] },
      {
        title: t("Needs you"), rows: [
          row(t("Standby overdue"), clients(4)), row(t("Audit failed"), clients(1)), row(t("No contact marked"), clients(3)),
        ],
      },
    ],
  };
}
