// The WhatsApp Web bridge, run against a page made of cardboard: the few
// modules of WhatsApp's it asks for, a chat list that is there or not, and a
// clock that moves when told to.
//
// What it cannot say is whether WhatsApp still keeps those modules under those
// names. What it can: that a voice message is handed over as one, that what
// came while the page was away is announced once and only once, and that a page
// without any of it still announces every message as words.

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import vm from "node:vm";

const source = readFileSync(fileURLToPath(new URL("../shared/whatsapp-bridge.js", import.meta.url)), "utf8");

let failures = 0;
function check(label, got, expected) {
  const a = JSON.stringify(got);
  const b = JSON.stringify(expected);
  if (a === b) return console.log(`  ✓ ${label}`);
  failures += 1;
  console.log(`  ✗ ${label}\n    got:      ${a}\n    expected: ${b}`);
}

const START = Date.UTC(2026, 11, 29, 12, 0, 0);
const seconds = (ms) => Math.floor(ms / 1000);

/// A page. `host` is "mac" for a script message handler, "outbox" for none.
function makePage({ host = "mac", modules = true, delivered = false } = {}) {
  let now = START;
  let timers = [];
  let nextTimer = 1;
  const posted = [];
  const observers = [];
  const shown = new Set();
  const listeners = {};
  const calls = { download: 0, load: 0 };

  class Document extends EventTarget {
    constructor() {
      super();
      this.readyState = "complete";
      this.documentElement = {};
      this.title = "WhatsApp";
    }
    hasFocus() { return true; }
    querySelector(selector) { return shown.has(selector) ? { querySelectorAll: () => [] } : null; }
    querySelectorAll() { return []; }
  }

  const chats = [];
  const Cmd = {
    isOfflineDeliveryEnd: delivered,
    on(name, work) { (listeners[name] ||= []).push(work); },
  };
  const all = () => chats.flatMap((chat) => chat.stored);
  const parts = (msg) => ({ body: msg.words, author: msg.author });
  const wording = (msg) => (msg.author ? `${msg.author}\u200E: ${msg.words}\u200E` : msg.words);
  const page = {
    WAWebCollections: {
      Msg: {
        get: (id) => all().find((msg) => msg.id.toString() === id && msg.loaded),
        getMessagesById: async (ids) => ({ messages: all().filter((msg) => ids.includes(msg.id.toString())) }),
      },
      Chat: {
        get: (id) => chats.find((chat) => chat.id.toString() === id),
        getModelsArray: () => chats,
      },
    },
    WAWebCmd: { Cmd },
    WAWebMsgGetters: { getIsViewOnce: (msg) => !!msg.once },
    WAWebFrontendMsgGetters: { getChat: (msg) => msg.chat },
    WAWebNotificationsMsgNotification: { getNotificationParts: parts },
    WAWebMsgNotification: {
      WAMsgNotification: class {
        constructor({ msg }) { this.msg = msg; }
        async shouldMute() { return this.msg.chat.muted ? "MutedChat" : null; }
        shouldShowBanner() { return true; }
        getBannerOptions() { return { title: this.msg.chat.title, body: wording(this.msg) }; }
      },
    },
    WAWebChatLoadMessages: {
      async loadEarlierMsgs({ chat }) {
        calls.load += 1;
        const more = chat.stored.filter((msg) => !msg.loaded).slice(-10);
        more.forEach((msg) => { msg.loaded = true; });
        return more;
      },
    },
    WAWebMediaInMemoryBlobCache: { InMemoryMediaBlobCache: { get: () => undefined } },
  };

  const window = new EventTarget();
  const document = new Document();
  Object.assign(window, {
    webkit: host === "mac"
      ? { messageHandlers: { notchy: { postMessage: (event) => posted.push(structuredClone(event)) } } }
      : undefined,
    require: modules
      ? (name) => { if (!page[name]) throw new Error("no module " + name); return page[name]; }
      : undefined,
  });
  class FakeDate extends Date { static now() { return now; } }
  const context = vm.createContext({
    window, document, Document, navigator: {}, Event, EventTarget, Blob, Uint8Array, Map, Set, Promise,
    Date: FakeDate, atob, btoa,
    MutationObserver: class {
      constructor(work) { this.work = work; }
      observe() { observers.push(this.work); }
    },
    setTimeout(work, ms) {
      timers.push({ id: nextTimer, at: now + (ms || 0), work });
      return nextTimer++;
    },
    clearTimeout(id) { timers = timers.filter((timer) => timer.id !== id); },
  });
  vm.runInContext(source, context);

  const settle = () => new Promise((resolve) => setImmediate(resolve));
  async function advance(ms) {
    const end = now + ms;
    await settle();
    for (;;) {
      const due = timers.filter((timer) => timer.at <= end).sort((a, b) => a.at - b.at || a.id - b.id)[0];
      if (!due) break;
      timers = timers.filter((timer) => timer !== due);
      now = Math.max(now, due.at);
      due.work();
      await settle();
    }
    now = end;
  }

  let serial = 0;
  function chat(title, extra = {}) {
    const id = `${1000 + chats.length}@c.us`;
    const made = {
      id: { toString: () => id }, title, unreadCount: 0, t: 0, isLocked: false, muted: false, stored: [], ...extra,
      msgs: { getModelsArray: () => made.stored.filter((msg) => msg.loaded) },
    };
    chats.push(made);
    return made;
  }
  /// A message in a chat, `ago` seconds before now.
  function message(to, words, extra = {}) {
    serial += 1;
    const id = `${extra.mine ? "true" : "false"}_${to.id}_${serial}`;
    const made = {
      id: { fromMe: !!extra.mine, toString: () => id },
      type: "chat", t: seconds(now) - (extra.ago || 0), words, loaded: true, chat: to,
      ...extra,
    };
    to.stored.push(made);
    to.stored.sort((a, b) => a.t - b.t);
    to.t = Math.max(to.t, made.t);
    if (!made.mine && !extra.read) to.unreadCount += 1;
    return made;
  }
  function voice(to, extra = {}) {
    const made = message(to, "🎤 Mensagem de voz (0:07)", {
      type: "ptt", mimetype: "audio/ogg; codecs=opus", duration: "7",
      mediaData: { mediaStage: "INIT" },
      mediaObject: { filehash: "h", mediaBlob: null },
      ...extra,
    });
    made.downloadMedia ||= async () => {
      calls.download += 1;
      made.mediaData.mediaStage = "RESOLVED";
      made.mediaObject.mediaBlob = { forceToBlob: () => new Blob([Buffer.from("OggS sound")], { type: "audio/ogg" }) };
    };
    return made;
  }
  /// WhatsApp announcing a message, by its own id or by its chat's.
  function notify(msg, by = "chat") {
    return new window.Notification(msg.chat.title, {
      body: wording(msg), tag: by === "chat" ? msg.chat.id.toString() : msg.id.toString(),
    });
  }
  async function connect() {
    shown.add("#pane-side");
    observers.forEach((work) => work());
    await advance(500);
  }
  function command(name) {
    if (name === "offline_delivery_end_from_bridge") Cmd.isOfflineDeliveryEnd = true;
    if (name === "offline_delivery_state_reset_from_bridge") Cmd.isOfflineDeliveryEnd = false;
    (listeners[name] || []).forEach((work) => work());
  }
  const take = () => (host === "mac" ? posted.splice(0) : JSON.parse(JSON.stringify(window.__notchy.drain())));
  return { window, notchy: window.__notchy, advance, chat, message, voice, notify, connect, command, take, calls, chats,
    messages: () => take().filter((event) => event.type === "message"), now: () => now };
}

const kinds = (events) => events.map((event) => event.type + (event.state ? `:${event.state}` : ""));
const words = (events) => events.map((event) => `${event.chat}: ${event.voice ? "voice" : event.body}`);

console.log("A message as it comes");
{
  const page = makePage({ delivered: true });
  await page.connect();
  check("the app is told a delivery began, once connected", kinds(page.take()), ["state:connected", "resuming"]);

  const maria = page.chat("Maria");
  page.notify(page.message(maria, "Oi, tudo bem?"));
  let [event] = page.messages();
  check("words are words", [event.chat, event.body, event.voice, event.quiet], ["Maria", "Oi, tudo bem?", null, false]);
  check("with the moment WhatsApp gives it", event.at, seconds(page.now()) * 1000);

  const note = page.voice(maria);
  page.notify(note);
  [event] = page.messages();
  check("a voice message, tagged with its chat", event.voice,
    { id: note.id.toString(), mime: "audio/ogg; codecs=opus", seconds: 7, from: null });
  page.notify(page.voice(maria, { duration: undefined }), "message");
  [event] = page.messages();
  check("one tagged with its own id, and no length", [!!event.voice, event.voice.seconds], [true, null]);

  const team = page.chat("Equipe");
  page.notify(page.voice(team, { author: "~João" }));
  [event] = page.messages();
  check("in a group, who is speaking", event.voice.from, "~João");

  const first = page.voice(maria);
  const second = page.voice(maria);
  page.notify(first);
  page.notify(second);
  check("two alike in the same second are two", page.messages().map((e) => e.voice.id),
    [first.id.toString(), second.id.toString()]);

  page.voice(maria, { words: "🎤 (0:31)" });
  page.notify(page.message(maria, "e isso?"));
  check("words are never given a voice message's sound", page.messages()[0].voice, null);

  page.notify(page.voice(maria, { once: true }));
  check("one to be heard once stays on the phone", page.messages()[0].voice, null);
  const secret = page.chat("WhatsApp", { isLocked: true });
  page.notify(page.voice(secret));
  check("a locked chat stays locked", page.messages()[0].voice, null);

  new page.window.Notification("Pedro", { body: "alô", tag: "nobody@c.us" });
  check("a chat the page does not know is announced all the same", words(page.messages()), ["Pedro: alô"]);
}

console.log("A page without the modules");
{
  const page = makePage({ modules: false });
  await page.connect();
  new page.window.Notification("Maria", { body: "🎤 Mensagem de voz", tag: "1000@c.us" });
  const events = page.take();
  check("still announces", kinds(events), ["state:connected", "resuming", "message"]);
  check("as words", [events[2].body, events[2].voice, events[2].at], ["🎤 Mensagem de voz", null, null]);
  page.notchy.catchUp({ since: START - 1000 });
  await page.advance(700_000);
  check("and never says it caught up", kinds(page.take()), []);
  check("nor has any audio", (await page.notchy.media({ id: "x" })).ok, false);
}

console.log("The sound");
{
  const page = makePage({ delivered: true });
  const maria = page.chat("Maria");
  const note = page.voice(maria);
  const answer = await page.notchy.media({ requestId: "r1", id: note.id.toString() });
  check("comes whole", [answer.ok, answer.mime, atob(answer.base64)], [true, "audio/ogg", "OggS sound"]);
  check("and only as the answer, on the Mac", kinds(page.take()), []);
  note.loaded = false;
  check("also when the page has let go of the message", (await page.notchy.media({ id: note.id.toString() })).ok, true);

  const gone = page.voice(maria, { downloadMedia: async () => { gone.mediaData.mediaStage = "ERROR_MISSING"; } });
  check("one WhatsApp no longer has says so", (await page.notchy.media({ id: gone.id.toString() })).reason,
    "the audio did not come: ERROR_MISSING");
  const stuck = page.voice(maria, { downloadMedia: () => new Promise(() => {}) });
  const waiting = page.notchy.media({ id: stuck.id.toString() });
  await page.advance(61_000);
  check("one that never comes is given up on", (await waiting).reason, "took too long");
  const text = page.message(maria, "oi");
  check("only voice messages are handed over", (await page.notchy.media({ id: text.id.toString() })).ok, false);

  const other = makePage({ host: "outbox", delivered: true });
  const heard = other.voice(other.chat("Maria"));
  await other.notchy.media({ requestId: "r2", id: heard.id.toString() });
  await other.notchy.media({ requestId: "r3", id: "nothing" });
  check("on Windows it goes through the outbox",
    other.take().map((e) => [e.type, e.requestId, e.base64 ? atob(e.base64) : e.reason]),
    [["media", "r2", "OggS sound"], ["mediaFailed", "r3", "no such voice message"]]);
}

console.log("What came while nobody was there");
{
  const page = makePage();
  const since = START - 3600_000;
  const maria = page.chat("Maria");
  page.message(maria, "de ontem", { ago: 86_400 });
  page.voice(maria, { ago: 1800 });
  page.message(maria, "ouviu?", { ago: 1700 });
  const read = page.chat("Ana");
  page.voice(read, { ago: 900, read: true });
  const muted = page.chat("Condomínio", { muted: true });
  page.voice(muted, { ago: 800 });
  const pedro = page.chat("Pedro");
  page.message(pedro, "já respondi", { ago: 700, mine: true });
  page.message(pedro, "Pedro saiu", { ago: 650, type: "gp2" });

  await page.connect();
  page.take();
  page.notchy.catchUp({ since });
  await page.advance(30_000);
  check("nothing before the delivery is over", kinds(page.take()), []);
  // Live, and before the sweep gets to it.
  page.notify(page.message(maria, "agora"));
  page.command("offline_delivery_end_from_bridge");
  await page.advance(30_000);
  const events = page.take();
  check("the unread, since the moment asked, oldest first, and once",
    words(events.filter((e) => e.type === "message")), ["Maria: agora", "Maria: voice", "Maria: ouviu?"]);
  check("then it says that is all", kinds(events).at(-1), "caughtUp");
  check("only the last of them makes a sound", events.filter((e) => e.type === "message").map((e) => e.quiet),
    [false, true, false]);
  check("each at the time it was sent", events[1].ts, events[1].at);
}
{
  const page = makePage({ delivered: true });
  const maria = page.chat("Maria");
  const note = page.voice(maria, { ago: 60 });
  await page.connect();
  page.notchy.catchUp({ since: START - 3600_000 });
  await page.advance(5000);
  check("a voice message caught up on", words(page.messages()), ["Maria: voice"]);
  const notification = page.notify(note);
  check("is not told twice when WhatsApp announces it late", page.messages(), []);
  check("but can be opened from it", typeof notification.__key, "string");
}
{
  const page = makePage({ delivered: true });
  const team = page.chat("Equipe");
  for (let i = 0; i < 60; i += 1) {
    page.message(team, `conversa ${i}`, { ago: 100 - i, loaded: i > 55 });
  }
  for (let i = 0; i < 3; i += 1) page.voice(team, { ago: 2000 - i, loaded: false });
  const others = Array.from({ length: 10 }, (_, i) => page.chat(`Pessoa ${i}`));
  others.forEach((one) => { for (let i = 0; i < 6; i += 1) page.message(one, `m${i}`, { ago: 500 - i }); });
  await page.connect();
  page.take();
  page.notchy.catchUp({ since: START - 7200_000 });
  await page.advance(30_000);
  const events = page.messages();
  check("no more than thirty", events.length, 30);
  check("every voice message among them, however busy the group", events.filter((e) => e.voice).length, 3);
  check("and no conversation takes it over",
    Math.max(...page.chats.map((one) => events.filter((e) => !e.voice && e.chat === one.title).length)), 5);
}

console.log("Back from sleep, the page open all along");
{
  const page = makePage({ delivered: true });
  await page.connect();
  await page.advance(2000);
  page.take();
  const maria = page.chat("Maria");
  page.command("offline_delivery_state_reset_from_bridge");
  check("the app is told", kinds(page.take()), ["resuming"]);
  page.notchy.catchUp({ since: START - 60_000 });
  page.voice(maria, { ago: 10 });
  page.command("offline_delivery_end_from_bridge");
  check("once", kinds(page.take()), []);
  await page.advance(30_000);
  check("and what came is there", kinds(page.take()), ["message", "caughtUp"]);

  page.command("offline_delivery_end_from_bridge");
  check("a delivery nobody saw begin counts too", kinds(page.take()), ["resuming"]);

  page.command("offline_delivery_state_reset_from_bridge");
  page.take();
  page.notchy.catchUp({ since: START - 60_000 });
  await page.advance(100);
  page.notchy.catchUp({ since: START - 60_000 });
  page.command("offline_delivery_end_from_bridge");
  await page.advance(30_000);
  check("asked twice, it answers once, and repeats nothing", kinds(page.take()), ["caughtUp"]);
}

console.log("");
if (failures > 0) {
  console.log(`${failures} failure(s).`);
  process.exit(1);
}
console.log("All WhatsApp bridge tests passed.");
