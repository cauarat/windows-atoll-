// Dev harness: a message sent from each card, and whether it went — the real
// `Island` in a plain browser, on a clock of its own, so any moment of it can
// be looked at standing still. Not part of the app bundle, and nothing is sent
// to anybody: the two calls that would are answered here.
//
//   /dev/send-preview.html?scene=message            the moments, side by side
//   /dev/send-preview.html?scene=message&live=1     as it happens; the arrow is yours to press
//   /dev/send-preview.html?scene=direct&at=0.4      one moment, as its window
//
// scene = message | home | direct | compose;
// lang=pt-BR; fail=1 for one that does not go; pos=bottom-right, top-center, right:0.5…;
// times=0.1,0.4… for other moments than the usual ones; more=1 for another
// message waiting behind the one answered. Times are seconds from the press.
// still=1 leaves the arrow alone: the card as it waits, `at` seconds on, with
// tray=1 for every emoji open under the bar and find=… for what is searched.

import "../src/style.css";
import { Bridge } from "../src/core/bridge";
import type { ComposeRecipient } from "../src/core/compose";
import { PANEL_H, PANEL_W } from "../src/core/layout";
import { State, type InboxMessage } from "../src/core/state";
import { setLanguage, type Language } from "../src/core/i18n";
import { Composer } from "../src/island/composer";
import { Island } from "../src/island/island";
import { SendGlow } from "../src/island/sendGlow";

const params = new URLSearchParams(location.search);
if (params.has("lang")) setLanguage(params.get("lang") as Language);
const TIMES = [-0.05, 0.1, 0.3, 0.45, 0.6, 0.9, 1.2, 1.35, 1.5, 1.65, 1.9, 2.4];

function gallery() {
  document.documentElement.classList.add("gallery");
  const cases = document.createElement("div");
  cases.className = "cases";
  const times = params.get("times")?.split(",").map(Number) ?? TIMES;
  const [cx, cy, cw, ch] = params.get("crop")?.split(",").map(Number) ?? [0, 0, PANEL_W, PANEL_H];
  const zoom = Number(params.get("zoom") ?? 0.5);
  for (const at of times) {
    const box = document.createElement("div");
    box.className = "case";
    const holder = document.createElement("div");
    holder.className = "holder";
    holder.style.width = `${cw * zoom}px`;
    holder.style.height = `${ch * zoom}px`;
    const frame = document.createElement("iframe");
    const q = new URLSearchParams(params);
    q.set("at", String(at));
    frame.src = `${location.pathname}?${q}`;
    frame.style.width = `${PANEL_W}px`;
    frame.style.height = `${PANEL_H}px`;
    frame.style.transform = `scale(${zoom}) translate(${-cx}px, ${-cy}px)`;
    holder.append(frame);
    box.append(`${at} s`, holder);
    cases.append(box);
  }
  document.body.append(cases);
}

/** Every timer and every frame of the page, moved on by hand. */
function clock() {
  let now = 0;
  let next = 1;
  const jobs = new Map<number, { at: number; run: () => void; every: number | null }>();
  const started = Date.now();
  const add = (run: () => void, wait: number, every: number | null) => {
    jobs.set(next, { at: now + Math.max(1, wait), run, every });
    return next++;
  };
  const drop = (id?: number) => void jobs.delete(id ?? -1);
  Object.assign(window, {
    setTimeout: (run: () => void, wait = 0) => add(run, wait, null),
    setInterval: (run: () => void, wait = 0) => add(run, wait, Math.max(1, wait)),
    clearTimeout: drop, clearInterval: drop, cancelAnimationFrame: drop,
    requestAnimationFrame: (run: FrameRequestCallback) => add(() => run(now), 16 - (now % 16), null),
  });
  Date.now = () => started + now;
  performance.now = () => now;

  // A turn of the page's own loop, for promises and layout to catch up.
  const channel = new MessageChannel();
  let turn: () => void = () => {};
  channel.port1.onmessage = () => turn();
  const breathe = () => new Promise<void>((done) => {
    turn = done;
    channel.port2.postMessage(0);
  });
  return async (ms: number) => {
    const until = now + ms;
    while (now < until) {
      now += 4;
      for (const [id, job] of [...jobs]) {
        if (job.at > now || !jobs.has(id)) continue;
        if (job.every == null) jobs.delete(id);
        else job.at = now + job.every;
        job.run();
      }
      // The style sheet's own transitions keep the same time.
      for (const animation of document.getAnimations()) {
        if (animation.playState === "running") {
          animation.pause();
          animation.currentTime = 0;
        } else {
          const end = animation.effect?.getComputedTiming().endTime;
          const at = Number(animation.currentTime ?? 0) + 4;
          if (typeof end === "number" && at >= end) animation.finish();
          else animation.currentTime = at;
        }
      }
      await breathe();
    }
  };
}

const message = (id: string, sender: string, body: string, ago: number): InboxMessage => ({
  id, source: "mattermost", sender, channel: null, conversationId: `c-${id}`, body,
  timestampMs: Date.now() - ago * 60_000, link: "https://example.invalid/", avatarUrl: null, isRead: false,
} as unknown as InboxMessage);

const ANA: ComposeRecipient = {
  source: "mattermost", id: "u1", name: "Ana Souza", detail: "@ana.souza", conversationId: "c-u1",
  avatarKey: null, canWrite: true, externalUrl: "https://example.invalid/",
};

/**
 * Side by side, the pages take the focus off each other as they load, and the
 * field of one would hear it was left when the next one opens. So here a field
 * is told of the caret only by the page's own `focus()` and `blur()`.
 */
function sideBySide() {
  const others = (e: FocusEvent) => { if (e.isTrusted) e.stopImmediatePropagation(); };
  window.addEventListener("focus", others, true);
  window.addEventListener("blur", others, true);
  for (const what of ["focus", "blur"] as const) {
    const real: (options?: FocusOptions) => void = HTMLElement.prototype[what];
    HTMLElement.prototype[what] = function (this: HTMLElement, options?: FocusOptions) {
      const was = document.activeElement;
      real.call(this, options);
      if (was !== document.activeElement) this.dispatchEvent(new FocusEvent(what));
    };
  }
}

async function one() {
  const live = params.has("live");
  const real = window.setTimeout.bind(window);
  const pass = live ? (ms: number) => new Promise<void>((done) => real(done, ms)) : clock();
  const scene = params.get("scene") ?? "message";
  const fails = params.get("fail") === "1";
  const wait = () => new Promise<void>((done, fail) => window.setTimeout(
    () => (fails ? fail(new Error("Could not reach the server")) : done()), live ? 600 : 100));
  Object.assign(Bridge, { sendReply: wait, composeSend: wait });

  State.settings = {
    ...State.settings,
    islandSnow: params.get("snow") === "1",
    alwaysVisible: true,
    position: params.get("pos") ?? "bottom-right",
    homeContent: "mattermost",
  };
  if (!live) sideBySide();
  const island = new Island(document.getElementById("root")!);
  island.setScreen({
    key: "preview", x: 0, y: 0, width: 1920, height: 1080, scale: 1,
    workX: 0, workY: 0, workWidth: 1920, workHeight: 1080,
  });
  island.applySettings();
  State.loadIntegrationTasks();
  island.start();
  void pass(0);
  State.messageStatus = { mattermost: { state: "connected", detail: null } };
  State.messages = [message("m1", "Ana Souza", "Consegue olhar o contrato hoje à tarde? Preciso responder ao cliente.", 3)];
  if (params.get("more") === "1") State.messages.push(message("m2", "Bruno Lima", "Reunião mudou para as 16h.", 9));
  State.lastBySource.mattermost = State.messages[0];
  const what = scene === "home" ? "overview" : scene;
  if (scene === "direct") Composer.begin("mattermost", ANA);
  if (scene === "compose") Composer.begin("whatsapp", { ...ANA, source: "whatsapp", detail: "" });
  island.alert(what as "message");
  await pass(1200);

  const view = [...document.querySelectorAll<HTMLElement>(".view.on")]
    .find((el) => [...el.querySelectorAll<HTMLElement>(".send-btn")].some((b) => b.offsetParent)) ?? null;
  const card = view ?? document;
  const field = [...card.querySelectorAll<HTMLInputElement>(scene === "direct" ? ".direct-draft" : ".chat-input")]
    .find((el) => el.offsetParent)!;
  field.focus({ preventScroll: true });
  field.value = "Consigo sim, te mando até as 17h";
  field.dispatchEvent(new Event("input"));
  await pass(100);
  if (params.get("tray") === "1") {
    card.querySelector<HTMLElement>(".em-more")?.click();
    await pass(700);
    const search = card.querySelector<HTMLInputElement>(".em-search input");
    if (search && params.has("find")) {
      search.value = params.get("find")!;
      search.dispatchEvent(new Event("input"));
    }
  }
  if (params.get("still") === "1") await pass((Number(params.get("at") ?? 0) + 0.1) * 1000);
  else if (!live) {
    [...card.querySelectorAll<HTMLElement>(".send-btn")].find((b) => b.offsetParent)!.click();
    await pass((Number(params.get("at")) + 0.1) * 1000);
  }
  document.getElementById("measure")!.textContent = JSON.stringify({
    mode: State.mode, view: State.view, pinned: State.isPinned, answering: State.answering,
    notice: SendGlow.notice, focused: document.activeElement?.className, value: field.value,
    found: view != null,
  });
  document.documentElement.dataset.ready = "1";
}

if (params.has("at") || params.has("live")) void one();
else gallery();
