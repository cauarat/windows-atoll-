// Dev harness: the message card at four body lengths, built twice — clamped to
// two lines as it ships, and let out to hold the whole message — and once more
// with every emoji open under the reply bar. The only way to
// check this layout without Windows, and the only way at all on a Mac: the
// island will not open from a hook event here.
//
// Each stage is live: the chevron, the search and the ten all work, and the
// stage takes the height the island would. Each is the height `islandSize`
// actually asks for, not the table's 160, so a card that grew wrong is visible rather than a matter of opinion. The red
// hairline is `MESSAGE_EXPANDED_CAP`; the green circle is where `botPosition`
// puts Mochi, which must stay level with the name whatever the card does.

import "../src/style.css";
import { buildMessage } from "../src/views/message";
import type { ViewActions } from "../src/views/views";
import { State, type InboxMessage } from "../src/core/state";
import {
  MESSAGE_BODY_TWO_LINES, MESSAGE_EXPANDED_CAP, botPosition, emojiTrayHeight, islandSize,
  messageBodyWidth,
} from "../src/core/layout";
import { measureBodyHeight } from "../src/views/dom";
import { setLanguage, type Language } from "../src/core/i18n";

// ?lang=pt-BR | es | en
const asked = new URLSearchParams(location.search).get("lang");
if (asked) setLanguage(asked as Language);

const noop = () => {};
const actions: ViewActions = {
  setView: noop, collapse: noop, setFocus: noop, openTerminal: noop,
  openTarget: noop, openUrl: noop, decide: noop, toggleSound: noop,
  setVolume: noop, setAutoClose: noop, openSettingsWindow: noop,
  setPinned: noop, noteDraft: noop, awaitPointer: noop, focusField: noop, closeScreen: noop, blip: noop, startTour: noop,
};

const LONG = "Olá! 😊 Tudo bem? Passando para avisar que o pedido 48213 foi "
  + "separado e sai hoje à tarde. O cliente pediu para antecipar a entrega, "
  + "mas a transportadora só tem janela na quinta — confirmei com ele por "
  + "telefone e ficou acertado assim. Se precisar de algo antes disso me chama "
  + "aqui mesmo que eu resolvo.";

interface Fixture { label: string; body: string; source?: InboxMessage["source"]; canReply?: boolean }

const FIXTURES: Fixture[] = [
  { label: "one line", body: "Bom dia 😃" },
  { label: "two lines — the card as it is today", source: "ato", body: "Olá! 😊 Tudo bem? Passando para avisar que o pedido 48213 foi separado e sai hoje à tarde." },
  { label: "a paragraph", source: "whatsapp", body: LONG },
  { label: "nowhere to answer it", body: "Resumo da semana disponível no painel.", canReply: false },
  { label: "past the cap — this one scrolls", body: Array(8).fill(LONG).join("\n\n") },
];

const TRAY: Fixture[] = [
  { label: "the list, by category", body: "Bom dia 😃" },
  { label: "searching", body: "Consegue me mandar o contrato assinado até o fim do dia?", source: "whatsapp" },
];

function message(fixture: Fixture): InboxMessage {
  return {
    id: `m-${fixture.label}`, source: fixture.source ?? "mattermost", kind: "directMessage",
    sender: "~ana.souza", channel: null,
    conversationId: fixture.canReply === false ? null : "c1", body: fixture.body,
    timestampMs: Date.now() - 40_000, link: "https://example.invalid/", read: false,
  };
}

/** Every stage, drawn again when what they all share arrives (the catalogue). */
const stages: (() => void)[] = [];

function column(id: string, fixtures: Fixture[], full: boolean, opened: boolean) {
  const host = document.getElementById(id)!;

  for (const fixture of fixtures) {
    let trayOpen = opened;
    const msg = message(fixture);
    const label = Object.assign(document.createElement("div"), { className: "label" });
    const stage = document.createElement("div");
    stage.className = "stage";
    const inner = document.createElement("div");
    inner.className = "inner";
    const cap = document.createElement("div");
    cap.className = "cap";
    cap.style.top = `${MESSAGE_EXPANDED_CAP - 1}px`;
    const face = document.createElement("div");
    face.className = "mochi";

    // The state is one for the whole app and these are many cards, so each
    // puts its own message and its own tray on before it draws.
    const own = () => {
      State.settings = { ...State.settings, messageFullBody: full };
      State.mode = "expanded";
      State.view = "message";
      State.messages = [msg];
      State.activeMessageId = msg.id;
      State.replyEmojisOpen = trayOpen;
    };
    own();
    const view = buildMessage(actions);

    const draw = () => {
      own();
      // The same steps `island.bodyOverflow` takes, so the stage is the size
      // the real island would ask for.
      const overflow = (full
        ? Math.max(0, measureBodyHeight(fixture.body, messageBodyWidth(false)) - MESSAGE_BODY_TWO_LINES)
        : 0) + emojiTrayHeight(msg.conversationId != null, trayOpen);
      const { h } = islandSize("expanded", "message", 0, "automatic", 0, false, false, overflow);
      const bot = botPosition("expanded", "message", h);
      label.textContent = `${fixture.label} — ${h}px`;
      stage.style.height = `${h}px`;
      face.style.left = `${bot.cx - bot.diameter / 2}px`;
      face.style.top = `${bot.cy - bot.diameter / 2}px`;
      face.style.width = `${bot.diameter}px`;
      face.style.height = `${bot.diameter}px`;
      view.sync();
    };

    view.el.classList.add("on");
    inner.append(view.el);
    stage.append(inner, cap, face);
    host.append(label, stage);
    // Before the card hears it: the click is about this card's own tray.
    for (const event of ["pointerdown", "click", "keydown"]) stage.addEventListener(event, own, true);
    for (const event of ["click", "keydown"]) {
      stage.addEventListener(event, () => setTimeout(() => { trayOpen = State.replyEmojisOpen; draw(); }));
    }
    draw();
    stages.push(draw);
  }
}

column("clamped", FIXTURES, false, false);
column("full", FIXTURES, true, false);
column("tray", TRAY, false, true);
State.subscribe(() => stages.forEach((draw) => draw()));
