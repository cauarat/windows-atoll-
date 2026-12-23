// The walkthrough's made-up day: who writes, what they say, and what every
// service would answer. Nobody and nothing here is real, and nothing on this
// computer is asked for any of it.

import { localDay, type AgendaMeeting } from "../core/agendaRules";
import type { MessageEvent, MessageFile } from "../core/bridge";
import type { ComposeRecipient } from "../core/compose";
import { t } from "../core/i18n";
import type { Clock } from "./clock";
import { BOX, GYM, MASK_TEXT, STUDIO } from "./jarvisSamples";

export const ANA = "Ana";
export const CLIENT = "Arena Modelo";

/** What the recording says, word for word: it was made in Portuguese, and is in every language. */
export const SPOKEN = "Oi! Subi o build novo no staging. Dá uma olhada quando puder?";
export const SPOKEN_SECONDS = 5;

let made = 0;

/** A message as the bridge would send it. The link and the conversation are
 *  what lets the card offer to open it. */
export function message(source: "mattermost" | "ato", sender: string, body: string, more: Partial<MessageEvent> = {}): MessageEvent {
  const id = `tour-${++made}`;
  return {
    id, source, kind: "directMessage", sender, channel: null, conversationId: `tour-${sender}`,
    body, text: body || null, timestampMs: Date.now(), link: "https://example.invalid/", ...more,
  };
}

export const FILES: MessageFile[] = [
  { fileId: "tour-f1", name: "planilha-de-alunos.xlsx", mimeType: "application/vnd.ms-excel", byteCount: 248_000 },
  { fileId: "tour-f2", name: "contrato-modelo.pdf", mimeType: "application/pdf", byteCount: 512_000 },
];

/** Who the ring offers over Ato. */
export const PEOPLE: ComposeRecipient[] = ["Bruno Exemplo", "Carla Modelo", "Diego Teste", "Elisa Amostra"].map((name, k) => ({
  source: "ato", id: `tour-person-${k}`, name, detail: "", conversationId: `tour-person-${k}`, avatarKey: null, canWrite: true, externalUrl: null,
}));

/** The saved phrases: what each is called, and what it says. */
export const phrases = (): [string, string][] => [
  [t("Good morning"), t("Good morning! How are you? How can I help?")],
  [t("Access"), t("Hello! Your access is now available.")],
  [t("Meeting"), t("Can we book the call for tomorrow at 10?")],
  [t("Spreadsheet"), t("Could you send me the student spreadsheet, please?")],
  [t("Thanks"), t("Thank you for getting in touch, have a great day!")],
  [t("Reply later"), t("I'll check and get back to you.")],
  [t("Wrap up"), t("May I close this ticket?")],
  [t("Waiting"), t("I'll wait for you. Any questions, just write.")],
  [t("Manual"), t("Here is the step-by-step manual.")],
  [t("Invoice"), t("Here is a second copy of the invoice.")],
];

/** Three meetings still to come, and never tomorrow's: the card is about today, however late it is. */
export function meetings(now = Date.now()): AgendaMeeting[] {
  const HALF = 1_800_000;
  const first = Math.min(Math.ceil((now + 10 * 60_000) / HALF) * HALF, localDay(now)[1] - 5 * HALF);
  const one = (k: number, title: string, stageKey: AgendaMeeting["stageKey"], startsIn: number): AgendaMeeting => ({
    attemptId: `tour-a${k}`, meetingId: `tour-m${k}`, caseId: `tour-c${k}`, department: "onboarding", stageKey,
    startMs: first + startsIn * HALF, endMs: first + (startsIn + 1) * HALF, title, publicId: `AA000${k}`,
    attemptSequence: 1, attemptState: "confirmed", meetingState: "open",
  });
  return [one(1, GYM, "contact", 0), one(2, STUDIO, "connection", 2), one(3, BOX, "connection_2", 4)];
}

/** What each command answers while a scene is on. The waits are the scene's
 *  own, so a pause holds them too; one that is left never lands. */
export function answers(clock: () => Clock, voice: () => Promise<ArrayBuffer>) {
  const after = async <T>(ms: number, value: T): Promise<T> => {
    // Left halfway: no answer at all, and not a "no". A refusal would paint
    // the red light over whatever comes next.
    await clock().sleep(ms).catch(() => new Promise<never>(() => {}));
    return value;
  };
  return (cmd: string, args: Record<string, unknown>): unknown => {
    switch (cmd) {
      case "mattermost_send_reply": case "ato_send_reply": case "whatsapp_send_reply": case "compose_send":
        return after(450, null);
      case "jarvis_post": {
        const name = (args.body as { name?: unknown } | undefined)?.name;
        if (name === "mascara_pendente") {
          return after(800, JSON.stringify({ speech: "Feito.", card: { mascara_id: 1, mascara: MASK_TEXT } }));
        }
        if (name === "preparar_registros") {
          return after(1200, JSON.stringify({ speech: "Máscara aprovada e painel preenchido.", card: {} }));
        }
        return after(800, JSON.stringify({ speech: "Feito.", card: {} }));
      }
      case "jarvis_get": return new Promise(() => {});
      case "mattermost_voice_note": return voice();
      case "agenda_refresh": return { status: "ready", detail: null, fetchedAtMs: Date.now(), meetings: meetings() };
      case "clipboard_copy": case "clipboard_copy_phrase": case "secret_present": return true;
      case "ato_read_states": case "compose_search": return [];
      case "compose_recents": return args.source === "ato" ? PEOPLE : [];
      default: return null;
    }
  };
}
