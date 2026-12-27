// Made-up notices, for a look at the cards without a Jarvis: the same scenes,
// word for word, as NOTCHY_SEED_JARVIS on the Mac (JarvisSamples.swift). No
// real client is in here. Not part of the app bundle.

import { setLanguage, t, type Language } from "../src/core/i18n";
import type { JarvisColor } from "../src/core/jarvisBoard";
import { emptyReading } from "../src/core/jarvisRules";
import { Jarvis } from "../src/core/jarvisStore";
import { BOX, GYM, MASK_TEXT, STUDIO, board, day, sample } from "../src/tour/jarvisSamples";

export const SCENES = [
  "arrival", "auditing", "failed1", "failed", "failed4", "passed", "sending", "again", "sent", "unsure", "stopped", "stage", "minutes", "recording",
  "mask", "masktext", "maskconfirm", "maskredo", "standby", "session", "task", "tracking", "opened", "draft",
  "morning", "evening", "inbox", "inbox-standby", "inbox-arrived", "inbox-fault", "inbox-todo",
  "card-standby", "card-arrival", "card-fault", "card-mask", "card-comment", "card-track", "empty", "down",
] as const;

const REASONS = [
  "2 parcela(s) VENCIDA(s), somando R$ 780,00 (e mais 1 a vencer)",
  "sem formalização de assinatura do contrato (ninguém assinou ainda), e nenhum documento assinado anexado em Documentos",
  "3 parcela(s) com mensalidade de R$ 100,00 além do valor inicial — na tabela a mensalidade é R$ 120,00. Corrigir o cadastro antes da implantação",
  "comentário de Ana em 10/12/2026 cita R$ 100,00 — acordo fora do padrão do contrato",
];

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
  // "inbox-todo" is one colour whole; "card-mask" is the first mask of it, opened.
  if (scene.startsWith("inbox-")) return Jarvis.previewBoard(board(), [], { color: scene.slice(6) as JarvisColor });
  if (scene.startsWith("card-")) return Jarvis.previewBoard(board(), [], { opening: scene.slice(5) });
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
      return Jarvis.preview(mask, null, { kind: "reading", text: MASK_TEXT }, true);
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
