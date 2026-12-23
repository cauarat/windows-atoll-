// A made-up Jarvis: notices, a day and a panel with nobody real in them. The
// walkthrough shows them on anybody's computer, and dev/jarvis-samples.ts puts
// every card up from the same ones. Word for word NOTCHY_SEED_JARVIS on the
// Mac (JarvisSamples.swift).

import { t } from "../core/i18n";
import {
  STAGE_STANDBY, emptyReading, notice,
  type JarvisCase, type JarvisKind, type JarvisNotice, type JarvisReading,
} from "../core/jarvisRules";
import type { JarvisDay, JarvisDayRow } from "../core/jarvisStore";

export const GYM = "Academia Exemplo", STUDIO = "Studio Modelo", BOX = "Box Fictício";

export const MASK_TEXT = "1ª conexão realizada com a responsável do Box Fictício.\n\nForam apresentados o cadastro de alunos, os planos e a agenda de aulas. A responsável vai enviar a planilha de alunos até sexta.\n\nPróximo passo: conferir a planilha e marcar a 2ª conexão.\n\n(Texto de exemplo)";

export function sample(kind: JarvisKind, name: string, about: string, hex: string, more: Partial<JarvisNotice> = {}): JarvisNotice {
  return notice(`sample|${kind}`, kind, {
    caseID: "sample", code: "AA0000", system: "Toletus", name, about, hex, profile: "https://example.invalid/", ...more,
  });
}

const HOUR = 3_600_000, DAY = 24 * HOUR;

/** A panel with something in every colour, and an error in three of them. It
 *  goes through the same rules as the real one. */
export function board(): JarvisReading {
  const now = Date.now();
  const r = emptyReading();
  const client = (name: string, code: string, stage: string, more: Partial<JarvisCase> = {}): JarvisCase => {
    const c: JarvisCase = {
      id: `sample-${code}`, name, stage, hex: "#9398A1", codes: [code], system: "Toletus", code,
      profile: null, toletus: null, toletusCode: null, owners: ["Ana"], audit: null, returnsAt: null,
      tracking: null, trackingStuck: false, nodes: [`sample-${code}`], standbySince: null, standbyID: "", records: [], ...more,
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
      : { audit: { approved: false, when: "", reasons: ["2 parcelas vencidas"], brand: "Toletus", failed: ["Toletus"] } });
    return { caseID: c.id, name, stage, hex: c.hex, at: now - ago * HOUR, id: c.id, code: c.code };
  });
  const went = [["agendar_reuniao", "Não encontrou horário para a 1ª conexão."],
    ["auditoria_comercial", "Não conseguiu ler o cadastro do cliente."],
    ["enviar_whatsapp", "A mensagem não saiu."], ["restaurar_sessoes", "A sessão do painel expirou."]];
  r.faults = ["AA0010", "AA0013", "AA0012", "AA0011", "AA0014", "AA0015", "AA0016", "AA0017"].map((who, i) => ({
    id: String(i), origin: "ferramenta", tool: went[i % 4][0], code: "exemplo", message: went[i % 4][1], client: who,
    last: (now - (i === 0 ? 0.6 : i < 5 ? i * 0.9 : 24 + i) * HOUR) / 1000,
    seen: false, clients: [who], times: i === 0 ? 3 : 1, phase: "", arguments: "", system: "",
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

export function day(evening: boolean): JarvisDay {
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
