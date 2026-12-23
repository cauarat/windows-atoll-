// Made-up notices, for a look at the cards without a Jarvis: the same scenes,
// word for word, as NOTCHY_SEED_JARVIS on the Mac (JarvisSamples.swift). No
// real client is in here. Not part of the app bundle.

import { setLanguage, t, type Language } from "../src/core/i18n";
import { notice, type JarvisKind, type JarvisNotice } from "../src/core/jarvisRules";
import { Jarvis, type JarvisDay, type JarvisDayRow } from "../src/core/jarvisStore";

export const SCENES = [
  "arrival", "auditing", "failed1", "failed", "failed4", "passed", "sending", "again", "sent", "unsure", "stopped", "stage", "minutes", "recording",
  "mask", "masktext", "maskconfirm", "maskredo", "standby", "session", "task", "tracking", "opened", "draft",
  "morning", "evening", "inbox", "empty", "down",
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
  const passed = sample("audit", GYM, "Toletus", "#49B47F", { good: true });
  const failed = (reasons: string[]) => sample("audit", GYM, "Toletus", "#F4505E", { good: false, reasons });
  const meeting = { about: t("Today's meeting, %@", "14h"), minutesURL: "https://example.invalid/ata" };
  switch (scene) {
    case "arrival": return Jarvis.preview(arrival);
    case "auditing": return Jarvis.preview(arrival, null, { kind: "working", label: t("Auditing") });
    case "failed1": return Jarvis.preview(failed(REASONS.slice(0, 1)));
    case "failed": return Jarvis.preview(failed(REASONS.slice(0, 2)));
    case "failed4": return Jarvis.preview(failed(REASONS));
    case "passed": return Jarvis.preview(passed);
    case "sending": return Jarvis.preview(passed, null, { kind: "sending", step: "procurando o contato no Ato", stops: true });
    case "again":
      return Jarvis.preview(passed, null,
        { kind: "again", question: t("A message already went to this client, %@. Send another?", "21/12, 09:14") }, true);
    case "sent":
      return Jarvis.preview(passed, null, { kind: "said", text: "Enviada, senhor. O contato ficou com a equipe de exemplo.", good: true });
    case "unsure":
      return Jarvis.preview(passed, null, { kind: "said", text: "Apertei Iniciar conversa e passei do prazo esperando a confirmação, senhor. NÃO SEI se saiu — confira a conversa antes de repetir.", good: false });
    case "stopped":
      return Jarvis.preview(passed, null, { kind: "stopped", text: "Cancelei antes de enviar, senhor. A conversa ficou montada no Ato." });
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
    case "inbox": {
      const ago = (n: JarvisNotice, minutes: number) => ({ ...n, at: Date.now() - minutes * 60_000 });
      return Jarvis.previewList([
        ago(failed(["2 parcelas vencidas, somando R$ 780,00", "Contrato ainda sem assinatura"]), 12), ago(mask, 44),
        ago(stage, 185), ago({ ...arrival, name: "Clube Teste" }, 310),
      ]);
    }
    case "empty": return Jarvis.previewList([]);
    case "down": return Jarvis.previewList([], true);
    default: return Jarvis.preview(null, day(scene === "evening"));
  }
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
