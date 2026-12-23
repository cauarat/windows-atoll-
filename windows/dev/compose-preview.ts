// Dev harness: the "New message" card (src/views/compose.ts) and the direct
// card (src/views/direct.ts) in each of their states, with made-up people.
// Not part of the app bundle.
//
// One card per stage, built and synced once and then left: the card draws
// from the one composer the island has, so a second sync would show every
// stage the last state. The green circle is where `botPosition` puts Mochi,
// which has to land in the seat the header leaves him.

import "../src/style.css";
import { buildCompose } from "../src/views/compose";
import { buildDirect } from "../src/views/direct";
import type { ViewActions } from "../src/views/views";
import { State } from "../src/core/state";
import { botPosition, islandSize, writingOverflow } from "../src/core/layout";
import type { ComposeRecipient, ComposeSource } from "../src/core/compose";
import { Composer } from "../src/island/composer";

const noop = () => {};
const actions: ViewActions = {
  setView: noop, collapse: noop, setFocus: noop, openTerminal: noop,
  openTarget: noop, openUrl: noop, decide: noop, toggleSound: noop,
  setVolume: noop, setAutoClose: noop, openSettingsWindow: noop,
  setPinned: noop, noteDraft: noop, awaitPointer: noop, focusField: noop, closeScreen: noop, blip: noop, startTour: noop,
};

const person = (source: ComposeSource, id: string, name: string, detail: string,
                more: Partial<ComposeRecipient> = {}): ComposeRecipient =>
  ({ source, id, name, detail, conversationId: `c-${id}`, avatarKey: null, canWrite: true, externalUrl: null, ...more });

const TEAM = [
  person("mattermost", "u1", "Ana Souza", "@ana.souza"),
  person("mattermost", "u2", "Bruno Lima", "@bruno"),
  person("mattermost", "u3", "Carla Dias de Albuquerque Figueiredo", "@carla.dias.albuquerque"),
  person("mattermost", "u4", "Érica Óliver", "@erica"),
  person("mattermost", "u5", "joao.pedro", "@joao.pedro"),
];
const CONTACTS = [
  person("ato", "k1", "Marina Prado", "+5511988887777"),
  person("ato", "k2", "Mário Teles", "+5521977776666", { canWrite: false, conversationId: null, externalUrl: "https://example.invalid/" }),
  person("ato", "k3", "Mariana Luz", "+5531966665555", { canWrite: false, conversationId: null, externalUrl: "https://example.invalid/" }),
];

interface Stage {
  label: string;
  set(): void;
}

function reset(source: ComposeSource) {
  Composer.source = source;
  Composer.recipient = null;
  Composer.people = [];
  Composer.query = "";
  Composer.isLoading = false;
  Composer.listProblem = null;
  Composer.isSending = false;
  Composer.sendProblem = null;
  State.messageStatus = { [source]: { state: "connected", detail: null } };
  State.replyAttachments = [];
  State.replyEmojisOpen = false;
}

const STAGES: Stage[] = [
  { label: "Mattermost — the recent people", set() { reset("mattermost"); Composer.people = TEAM; } },
  { label: "Ato — found by name: one of yours, two for the console", set() {
    reset("ato"); Composer.query = "mar"; Composer.people = CONTACTS;
  } },
  { label: "nobody recent yet", set() { reset("mattermost"); } },
  { label: "searching", set() { reset("mattermost"); Composer.query = "zz"; Composer.isLoading = true; } },
  { label: "no one found", set() { reset("mattermost"); Composer.query = "zz"; } },
  { label: "the service is down", set() {
    reset("ato"); State.messageStatus = { ato: { state: "failed", detail: "Session expired" } };
  } },
  { label: "writing to somebody", set() { reset("mattermost"); Composer.recipient = TEAM[0]; } },
  { label: "it did not go: what was typed stays", set() {
    reset("ato"); Composer.recipient = CONTACTS[0]; Composer.sendProblem = "Could not reach the server";
  } },
];

const host = document.getElementById("stages")!;
State.mode = "expanded";
State.view = "compose";

for (const stage of STAGES) {
  stage.set();
  const view = buildCompose(actions);
  const { h } = islandSize("expanded", "compose", 0, "automatic", 0, false, false, 0);
  const bot = botPosition("expanded", "compose", h);

  const column = document.createElement("div");
  column.append(Object.assign(document.createElement("div"),
    { className: "label", textContent: `${stage.label} — ${h}px` }));
  const box = document.createElement("div");
  box.className = "stage";
  box.style.height = `${h}px`;
  const inner = document.createElement("div");
  inner.className = "inner";
  view.el.classList.add("on");
  inner.append(view.el);
  const face = document.createElement("div");
  face.className = "mochi";
  face.style.left = `${bot.cx - bot.diameter / 2}px`;
  face.style.top = `${bot.cy - bot.diameter / 2}px`;
  face.style.width = `${bot.diameter}px`;
  face.style.height = `${bot.diameter}px`;
  box.append(inner, face);
  column.append(box);
  host.append(column);
  view.sync();
  if (stage.label.startsWith("it did not go")) {
    (view.el.querySelector(".chat-input") as HTMLInputElement).value = "Oi Marina, tudo certo para amanhã?";
  }
}

// ── The direct card: writing to one person on the message card's shape ──────
//
// Built, shown, then written in, so the field measures itself at its real
// width and the island is grown by what it reports — the stage takes the
// height `islandSize` gives for that overflow, as the window would.

const ANA = { ...TEAM[0], externalUrl: "https://example.invalid/acme/messages/@ana.souza" };
const LINE = "Olá Ana, tudo bem? Segue o orçamento que combinamos ontem na reunião, com os valores revisados "
  + "para o plano anual e as condições de pagamento em três vezes.";

interface DirectStage {
  label: string;
  text: string;
  /** Before the card opens: who it is for, what went wrong. */
  set?(): void;
  /** After it opened — files staged for somebody else are dropped as it opens. */
  after?(): void;
}

const DIRECT: DirectStage[] = [
  { label: "direct — just opened", text: "" },
  { label: "direct — one line", text: "Olá Ana, tudo bem?" },
  { label: "direct — a paragraph grows the card", text: `${LINE} ${LINE}` },
  { label: "direct — past the cap, it scrolls", text: Array.from({ length: 14 }, () => LINE).join("\n") },
  { label: "direct — a file staged", text: "Segue o contrato.", after() {
    State.replyAttachments = [{ id: "a1", path: "/tmp/contrato.pdf", name: "contrato.pdf", byteCount: 182_000, kind: "pdf" }] as never;
  } },
  { label: "direct — all the emoji", text: "Olá Ana, tudo bem?", after() { State.replyEmojisOpen = true; } },
  { label: "direct — Ato, just opened", text: "", set() {
    Composer.recipient = { ...CONTACTS[0], externalUrl: "https://example.invalid/" };
  } },
  { label: "direct — Ato, it did not go", text: "Oi Marina, tudo certo para amanhã?", set() {
    Composer.recipient = { ...CONTACTS[0], externalUrl: "https://example.invalid/" };
    Composer.sendProblem = "Could not reach the server";
  } },
];

for (const stage of DIRECT) {
  reset("mattermost");
  Composer.recipient = ANA;
  Composer.opened += 1;
  Composer.draftOverflow = 0;
  stage.set?.();
  State.view = "direct";
  const view = buildDirect(actions);

  const column = document.createElement("div");
  const label = Object.assign(document.createElement("div"), { className: "label" });
  column.append(label);
  const box = document.createElement("div");
  box.className = "stage";
  const inner = document.createElement("div");
  inner.className = "inner";
  view.el.classList.add("on");
  inner.append(view.el);
  const face = document.createElement("div");
  face.className = "mochi";
  box.append(inner, face);
  column.append(box);
  host.append(column);

  const place = () => {
    const { h } = islandSize("expanded", "direct", 0, "automatic", State.replyAttachments.length,
                             State.replyNotice != null, false,
                             writingOverflow(Composer.draftOverflow, State.replyEmojisOpen));
    const bot = botPosition("expanded", "direct", h);
    box.style.height = `${h}px`;
    label.textContent = `${stage.label} — ${h}px, overflow ${Composer.draftOverflow}`;
    face.style.left = `${bot.cx - bot.diameter / 2}px`;
    face.style.top = `${bot.cy - bot.diameter / 2}px`;
    face.style.width = `${bot.diameter}px`;
    face.style.height = `${bot.diameter}px`;
  };
  place();
  view.sync();
  stage.after?.();
  const field = view.el.querySelector(".direct-draft") as HTMLTextAreaElement;
  field.value = stage.text;
  field.dispatchEvent(new Event("input"));
  place();
  view.sync();
  if (stage.label.includes("past the cap")) field.scrollTop = field.scrollHeight;
}
