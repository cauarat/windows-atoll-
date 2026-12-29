/*
 * Notchy — the WhatsApp Web bridge.
 *
 * Injected at document start into web.whatsapp.com, by WKUserScript on the Mac
 * and by Tauri's initialization_script on Windows and Linux. One file for both,
 * so the two platforms cannot drift apart on the part most likely to break.
 *
 * What it does, and nothing more:
 *  - Receives. WhatsApp Web announces a message by creating a desktop
 *    notification. The page gets a Notification that is always "granted" and
 *    hands each one to the app instead of drawing it. The page is also told it
 *    is hidden and unfocused while nobody is looking at it, which is what keeps
 *    it announcing messages and what stops it marking them read.
 *  - Hands over a voice message. A notification is a title and a line of
 *    text; the message behind it is looked up in the page's own store, and
 *    `__notchy.media(...)` fetches its sound the way the page's play button
 *    does. Nothing is reported as listened to: that is WhatsApp's to say when
 *    somebody presses play there.
 *  - Catches up. WhatsApp keeps quiet about what came while the page was not
 *    there. `__notchy.catchUp(...)` announces, from the chats still unread,
 *    what WhatsApp would have announced had it been.
 *  - Reports whether the page is asking for the QR code or showing the chats.
 *  - Hands over that QR code, as a picture, while the app asks for it: the
 *    welcome shows it on a screen of its own. Never otherwise.
 *  - Notices a chat that was read or answered elsewhere — on the phone, in
 *    WhatsApp's own app — by watching its row in the chat list, and says so,
 *    so the app can clear what it shows for it. Watching only: nothing is
 *    clicked or focused, and WhatsApp's idea of what was read is untouched.
 *  - Replies. `__notchy.send(...)` opens the conversation, types the text and
 *    sends it, then attaches each file and sends that.
 *  - Shows one conversation. `__notchy.open(...)` opens it and leaves it open,
 *    for the window the app has just put the page in.
 *
 * WhatsApp changes its markup without notice. Every selector is in SELECTORS,
 * each with alternatives, so a break is a one-line fix here and nowhere else.
 * The page's own modules are asked for by name in one place too (`pageModule`),
 * and without them every message is still announced, as words alone.
 */
(function () {
  "use strict";
  if (window.__notchy) return;

  // ---------------------------------------------------------------------------
  // Where WhatsApp keeps things. data-icon names and ids have outlived every
  // redesign so far; aria-labels are localized, so they are a last resort.
  // ---------------------------------------------------------------------------
  const SELECTORS = {
    qr: ["div[data-ref] canvas", "canvas[aria-label*='QR' i]", "div[data-ref]"],
    qrCanvas: ["div[data-ref] canvas", "canvas[aria-label*='QR' i]"],
    // What covers the code once it has gone unscanned for a couple of minutes:
    // the one button in its box. Its words are localized.
    qrExpired: ["div[data-ref] button"],
    chatList: ["#pane-side", "div[aria-label][role='grid']", "#side"],
    searchBox: [
      "#side div[contenteditable='true']",
      "#side input[type='text']",
      "#side input[role='textbox']",
      "div[contenteditable='true'][data-tab='3']",
    ],
    chatTitle: [
      "#pane-side span[title]",
      "#pane-side [role='gridcell'] span[dir='auto'][title]",
      "[role='grid'] span[dir='auto'][title]",
    ],
    chatRow: ["[role='listitem']", "[role='row']", "div[tabindex='-1']"],
    // The unread count on a row of the chat list. Its aria-label is localized
    // ("2 unread messages", "2 mensagens não lidas"), so the span is told
    // apart by what it says, not by the label's words: see isUnreadCount.
    unreadBadge: ["[role='gridcell'] span[aria-label]:not([data-icon])", "span[aria-label]:not([data-icon])"],
    // The tick beside a row's preview when the last message in the chat is
    // ours: pending, sent, delivered or read.
    outgoingMark: ["[data-icon^='msg-dblcheck']", "[data-icon^='msg-check']", "[data-icon='msg-time']"],
    openChatTitle: ["#main header span[dir='auto'][title]", "#main header span[title]", "#main header span[dir='auto']"],
    composeBox: [
      "#main footer div[contenteditable='true'][role='textbox']",
      "#main footer div[contenteditable='true']",
      "footer div[contenteditable='true']",
    ],
    sendIcon: [
      "[data-icon='send']",
      "[data-icon='wds-ic-send-filled']",
      "[data-icon='send-light']",
    ],
    attachButton: [
      "#main footer [data-icon='plus']",
      "#main footer [data-icon='plus-rounded']",
      "#main footer [data-icon='attach-menu-plus']",
      "#main footer [data-icon='clip']",
    ],
    mediaInput: ["input[type='file'][accept*='image']"],
    documentInput: ["input[type='file'][accept='*']", "input[type='file']:not([accept*='image'])"],
  };

  function find(names, root) {
    const scope = root || document;
    for (const selector of SELECTORS[names] || names) {
      const found = scope.querySelector(selector);
      if (found) return found;
    }
    return null;
  }

  function findAll(names, root) {
    const scope = root || document;
    const out = [];
    for (const selector of SELECTORS[names] || names) {
      for (const node of scope.querySelectorAll(selector)) {
        if (!out.includes(node)) out.push(node);
      }
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // The way out: whichever host injected us.
  //
  // The Mac has a script message handler. Windows deliberately has nothing the
  // page can call: giving web.whatsapp.com a Tauri capability would make it a
  // remote origin with access to the app's commands. So there the events wait
  // in an outbox, and the page rings for them by flipping an invisible
  // character on the end of its title; the app hears the title change and
  // drains the outbox with an eval of its own.
  // ---------------------------------------------------------------------------
  const BELL = "\u200b";
  const outbox = [];

  function ring() {
    const title = document.title || "";
    document.title = title.endsWith(BELL) ? title.slice(0, -1) : title + BELL;
  }

  function macHandler() {
    return window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.notchy;
  }

  function post(event) {
    try {
      const mac = macHandler();
      if (mac) {
        mac.postMessage(event);
        return;
      }
    } catch (_) {
      // Fall through to the outbox.
    }
    outbox.push(event);
    // Bounded: a host that never drains must not grow the page without end.
    if (outbox.length > 200) outbox.splice(0, outbox.length - 200);
    ring();
  }

  /// Everything waiting, handed over once.
  function drain() {
    return outbox.splice(0, outbox.length);
  }

  // ---------------------------------------------------------------------------
  // Seen or not. While the app is not showing the page, WhatsApp is told it is
  // in a background tab: that is when it announces messages, and when it does
  // not send read receipts for whatever chat happens to be open.
  // ---------------------------------------------------------------------------
  let shown = false;
  // A conversation the app opened for somebody to look at, still open.
  let opened = false;

  function defineGetter(target, name, getter) {
    try {
      Object.defineProperty(target, name, { configurable: true, get: getter });
    } catch (_) {}
  }

  defineGetter(Document.prototype, "visibilityState", function () { return shown ? "visible" : "hidden"; });
  defineGetter(Document.prototype, "hidden", function () { return !shown; });
  defineGetter(Document.prototype, "webkitVisibilityState", function () { return shown ? "visible" : "hidden"; });
  defineGetter(Document.prototype, "webkitHidden", function () { return !shown; });
  const realHasFocus = Document.prototype.hasFocus;
  Document.prototype.hasFocus = function () {
    return shown ? realHasFocus.call(this) : false;
  };

  function setShown(value) {
    const next = !!value;
    if (next === shown) return;
    shown = next;
    // The window is gone. A chat left open behind it is one WhatsApp takes for
    // being read.
    if (!next && opened) {
      opened = false;
      closeChat();
    }
    document.dispatchEvent(new Event("visibilitychange"));
    window.dispatchEvent(new Event(next ? "focus" : "blur"));
  }

  // ---------------------------------------------------------------------------
  // Receiving. Each notification the page creates is kept, by a key of ours,
  // because its onclick is the one reliable way to open that conversation.
  // ---------------------------------------------------------------------------
  const notifications = new Map();
  const MAX_KEPT = 100;
  let counter = 0;

  function newKey() {
    counter += 1;
    return "n" + Date.now().toString(36) + "-" + counter.toString(36);
  }

  function keep(key, handle) {
    notifications.set(key, handle);
    while (notifications.size > MAX_KEPT) {
      notifications.delete(notifications.keys().next().value);
    }
  }

  function announce(title, options, handle) {
    const opts = options || {};
    const msg = attempt(function () { return messageFor(opts); }, null);
    const before = msg && told.get(idOf(msg));
    if (before && before.late) {
      // Caught up on already, a moment ago. The card is there; what this one
      // brings is a way to open the chat.
      before.late = false;
      keep(before.key, handle);
      return before.key;
    }
    // Said before the first message, so that what was missed is counted from
    // before it and not from after.
    sayResuming();
    const key = newKey();
    keep(key, handle);
    const chat = String(title == null ? "" : title);
    if (msg) remember(msg, key, false);
    post({
      type: "message",
      key: key,
      chat: chat,
      body: String(opts.body == null ? "" : opts.body),
      tag: opts.tag == null ? null : String(opts.tag),
      ts: Date.now(),
      // When WhatsApp says it was sent, for the app to know where to catch up
      // from. Its clock, not this machine's.
      at: msg ? sentAt(msg) : null,
      voice: msg ? attempt(function () { return voiceOf(msg); }, null) : null,
      quiet: false,
    });
    watchChat(chat);
    return key;
  }

  class NotchyNotification extends EventTarget {
    constructor(title, options) {
      super();
      const opts = options || {};
      this.title = String(title == null ? "" : title);
      this.body = opts.body || "";
      this.tag = opts.tag || "";
      this.icon = opts.icon || "";
      this.data = opts.data;
      this.silent = !!opts.silent;
      this.onclick = null;
      this.onclose = null;
      this.onshow = null;
      this.onerror = null;
      this.__key = announce(this.title, opts, this);
      const self = this;
      setTimeout(function () {
        const shownEvent = new Event("show");
        self.dispatchEvent(shownEvent);
        if (typeof self.onshow === "function") self.onshow(shownEvent);
      }, 0);
    }
    close() {
      notifications.delete(this.__key);
      const closed = new Event("close");
      this.dispatchEvent(closed);
      if (typeof this.onclose === "function") this.onclose(closed);
    }
    __click() {
      const clicked = new Event("click", { cancelable: true });
      this.dispatchEvent(clicked);
      if (typeof this.onclick === "function") this.onclick(clicked);
    }
    static get permission() { return "granted"; }
    static requestPermission(callback) {
      if (typeof callback === "function") callback("granted");
      return Promise.resolve("granted");
    }
    static get maxActions() { return 0; }
  }

  try {
    Object.defineProperty(window, "Notification", { configurable: true, writable: true, value: NotchyNotification });
  } catch (_) {
    window.Notification = NotchyNotification;
  }

  // A service worker notification cannot be clicked from here, so it is
  // announced without a handle; replying then finds the chat by its name.
  if (window.ServiceWorkerRegistration && ServiceWorkerRegistration.prototype.showNotification) {
    ServiceWorkerRegistration.prototype.showNotification = function (title, options) {
      announce(title, options, null);
      return Promise.resolve();
    };
  }

  // The permission query some builds make before trusting Notification.
  if (navigator.permissions && navigator.permissions.query) {
    const realQuery = navigator.permissions.query.bind(navigator.permissions);
    navigator.permissions.query = function (descriptor) {
      if (descriptor && descriptor.name === "notifications") {
        return Promise.resolve({ state: "granted", status: "granted", onchange: null,
          addEventListener: function () {}, removeEventListener: function () {} });
      }
      return realQuery(descriptor);
    };
  }

  // ---------------------------------------------------------------------------
  // The message behind a notification. The page keeps its messages in modules
  // of its own, reached by name the way its scripts reach each other. Read
  // only: nothing here marks, sends or changes anything.
  // ---------------------------------------------------------------------------

  function attempt(work, otherwise) {
    try {
      const value = work();
      return value === undefined ? otherwise : value;
    } catch (_) {
      return otherwise;
    }
  }

  function pageModule(name) {
    return attempt(function () { return window.require(name); }, null);
  }

  /// Messages the app has been told about, by WhatsApp's id: under which key,
  /// and whether that was while catching up.
  const told = new Map();
  const MAX_TOLD = 1000;

  function remember(msg, key, late) {
    told.set(idOf(msg), { key: key, late: late });
    while (told.size > MAX_TOLD) told.delete(told.keys().next().value);
  }

  function idOf(msg) {
    return String(msg.id);
  }

  /// Milliseconds; WhatsApp counts in seconds.
  function sentAt(msg) {
    return Number(msg.t) * 1000 || null;
  }

  function isVoice(msg) {
    return msg.type === "ptt" || msg.type === "audio";
  }

  /// The banner WhatsApp makes of a message: its own words, in its own
  /// language, by its own rules.
  function bannerOf(msg) {
    const Banner = pageModule("WAWebMsgNotification").WAMsgNotification;
    return new Banner({ msg: msg });
  }

  /// What was sent to us in a chat, as far as the page has it loaded, oldest
  /// first.
  function received(chat) {
    return chat.msgs.getModelsArray()
      .filter(function (msg) { return msg && msg.id && !msg.id.fromMe && msg.t > 0; })
      .sort(function (a, b) { return a.t - b.t; });
  }

  /// A notification names its message, or only its chat, depending on the
  /// build. Of the chat's latest, it is the one WhatsApp words the same way.
  function messageFor(options) {
    const tag = options.tag == null ? "" : String(options.tag);
    const store = tag ? pageModule("WAWebCollections") : null;
    if (!store) return null;
    const exact = attempt(function () { return store.Msg.get(tag); }, null);
    if (exact) return exact;
    const chat = attempt(function () { return store.Chat.get(tag); }, null);
    if (!chat) return null;
    const all = received(chat);
    const latest = all.filter(function (msg) { return all[all.length - 1].t - msg.t <= 120; });
    const said = normalize(options.body);
    const same = latest.filter(function (msg) {
      return normalize(attempt(function () { return bannerOf(msg).getBannerOptions().body; }, "")) === said;
    });
    function isNew(msg) { return !told.has(idOf(msg)); }
    return same.find(isNew)
      || same.find(function (msg) { return told.get(idOf(msg)).late; })
      // Worded some other way: good enough to say when, never to say it is a
      // voice message.
      || latest.find(function (msg) { return isNew(msg) && !isVoice(msg); })
      || null;
  }

  /// What the app needs to play a message and write it down, or null when it
  /// is not a voice message it may have: one sent to be heard once is heard on
  /// the phone, and a locked chat stays locked.
  function voiceOf(msg) {
    if (!isVoice(msg)) return null;
    const getters = pageModule("WAWebMsgGetters");
    if (msg.isViewOnce || attempt(function () { return getters.getIsViewOnce(msg); }, false)) return null;
    const chat = chatOf(msg);
    if (chat && chat.isLocked) return null;
    const seconds = Number(msg.duration);
    const parts = attempt(function () {
      return pageModule("WAWebNotificationsMsgNotification").getNotificationParts(msg);
    }, null);
    return {
      id: idOf(msg),
      mime: String(msg.mimetype || ""),
      seconds: seconds > 0 ? seconds : null,
      // Who is speaking, in a group: the conversation's name does not say.
      from: parts && parts.author ? String(parts.author).replace(/[\u200e\u200f\u202a-\u202e\u2066-\u2069]/g, "").trim() : null,
    };
  }

  function chatOf(msg) {
    return attempt(function () { return pageModule("WAWebFrontendMsgGetters").getChat(msg); }, null);
  }

  // ---------------------------------------------------------------------------
  // The sound of a voice message, for the card's player and for writing it
  // down. WhatsApp's servers only have it encrypted, and only the page has the
  // key: it fetches and opens it here, and the app is handed the audio file.
  // ---------------------------------------------------------------------------
  const MAX_MEDIA_BYTES = 32 * 1024 * 1024;

  async function media(request) {
    const requestId = (request && request.requestId) || null;
    try {
      const audio = await within(60000, soundOf(String((request && request.id) || "")));
      const answer = { ok: true, mime: audio.type || "", base64: toBase64(await audio.arrayBuffer()) };
      if (!macHandler()) post({ type: "media", requestId: requestId, mime: answer.mime, base64: answer.base64 });
      return answer;
    } catch (error) {
      const reason = String((error && error.message) || error);
      if (!macHandler()) post({ type: "mediaFailed", requestId: requestId, reason: reason });
      return { ok: false, reason: reason };
    }
  }

  async function soundOf(id) {
    const store = pageModule("WAWebCollections");
    if (!store || !id) throw new Error("no message store");
    let msg = store.Msg.get(id);
    if (!msg) {
      // Not in memory any more: it is in the page's database.
      const found = await store.Msg.getMessagesById([id]);
      msg = found && found.messages && found.messages[0];
    }
    if (!msg || !voiceOf(msg)) throw new Error("no such voice message");
    // Asked for even when the page has it: what it kept can have been let go.
    await msg.downloadMedia({ downloadEvenIfExpensive: true, rmrReason: 1, isUserInitiated: true });
    const stage = String((msg.mediaData && msg.mediaData.mediaStage) || "");
    if (/ERROR|FETCHING|REUPLOADING/.test(stage)) throw new Error("the audio did not come: " + stage);
    const held = msg.mediaObject || {};
    const cache = pageModule("WAWebMediaInMemoryBlobCache");
    const blob = attempt(function () { return cache.InMemoryMediaBlobCache.get(held.filehash); }, null)
      || attempt(function () { return held.mediaBlob.forceToBlob(); }, null);
    if (!blob || !blob.size) throw new Error("the audio came empty");
    if (blob.size > MAX_MEDIA_BYTES) throw new Error("the audio is too large");
    return blob;
  }

  function within(ms, work) {
    return Promise.race([
      work,
      sleep(ms).then(function () { throw new Error("took too long"); }),
    ]);
  }

  function toBase64(buffer) {
    const bytes = new Uint8Array(buffer);
    let binary = "";
    for (let i = 0; i < bytes.length; i += 32768) {
      binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 32768));
    }
    return btoa(binary);
  }

  // ---------------------------------------------------------------------------
  // What came while the page was not there: the app closed, the computer
  // asleep, the network down. WhatsApp delivers all of it in one go when it is
  // back, and announces none of it.
  //
  // So the app is told each time a delivery begins (`resuming`), answers with
  // the moment to look from, and once the delivery is over the unread chats
  // are gone through for what came after. Unread, because what has been read
  // on the phone is no news here; and by WhatsApp's own rules for what it
  // announces, because a muted group is muted here too.
  // ---------------------------------------------------------------------------
  const CATCH_UP_LIMIT = 30;
  // Words from one conversation, so that a busy group cannot push a voice
  // message out.
  const CATCH_UP_PER_CHAT = 5;
  // What a person sends, as opposed to what WhatsApp notes in a chat.
  const SENT_BY_PEOPLE = new Set([
    "chat", "ptt", "audio", "image", "video", "ptv", "instant_image", "instant_video", "document", "sticker",
    "location", "vcard", "multi_vcard", "poll_creation", "event_creation", "product", "order", "list",
    "list_response", "buttons_response", "template_button_reply", "interactive", "interactive_response", "hsm",
  ]);

  let resuming = false;
  let catching = 0;
  let caughtUp = true;

  /// Once for each time the page comes back.
  function sayResuming() {
    if (resuming) return;
    resuming = true;
    post({ type: "resuming" });
  }

  function hasDelivered() {
    return attempt(function () { return pageModule("WAWebCmd").Cmd.isOfflineDeliveryEnd === true; }, false);
  }

  function watchDelivery(tries) {
    const cmd = attempt(function () { return pageModule("WAWebCmd").Cmd; }, null);
    if (!cmd || typeof cmd.on !== "function") {
      if (tries > 0) setTimeout(function () { watchDelivery(tries - 1); }, 1000);
      return;
    }
    // The connection dropped and is back, with the page open all along.
    cmd.on("offline_delivery_state_reset_from_bridge", function () {
      resuming = false;
      sayResuming();
    });
    // One nobody saw begin.
    cmd.on("offline_delivery_end_from_bridge", function () {
      if (!caughtUp) return;
      resuming = false;
      sayResuming();
    });
  }

  /// Answers nothing: what it finds goes out as messages, and `caughtUp` once
  /// there is no more. Asked again, it starts over from the new moment.
  async function catchUp(request) {
    const since = Number(request && request.since);
    if (!(since > 0)) return;
    catching += 1;
    const mine = catching;
    caughtUp = false;
    for (let waited = 0; !hasDelivered(); waited += 1) {
      if (waited >= 600) {
        // No network, by the look of it. The end of the delivery will say.
        caughtUp = true;
        return;
      }
      await sleep(1000);
      if (mine !== catching) return;
    }
    // Twice: the chats are still being put in order just after, and what was
    // read on the phone meanwhile takes a moment to be known here.
    for (const pause of [2000, 15000]) {
      await sleep(pause);
      if (mine !== catching) return;
      try {
        await sweep(since, function () { return mine === catching; });
      } catch (_) {
        // The page is not what it was. Left owing, for the next time.
        caughtUp = true;
        return;
      }
    }
    if (mine !== catching) return;
    caughtUp = true;
    post({ type: "caughtUp" });
  }

  async function sweep(since, stillWanted) {
    const found = [];
    for (const chat of pageModule("WAWebCollections").Chat.getModelsArray()) {
      const unread = Number(chat.unreadCount);
      if (!(unread > 0) || Number(chat.t) * 1000 <= since) continue;
      await loadBack(chat, unread, since);
      const waiting = received(chat).filter(isSentByPeople).slice(-unread);
      for (const msg of waiting) {
        if (sentAt(msg) <= since || told.has(idOf(msg))) continue;
        const banner = bannerOf(msg);
        if (await banner.shouldMute(null)) continue;
        if (typeof banner.shouldShowBanner === "function" && !banner.shouldShowBanner()) continue;
        const options = banner.getBannerOptions();
        const voice = attempt(function () { return voiceOf(msg); }, null);
        found.push({ msg: msg, options: options, voice: voice });
      }
    }
    if (!stillWanted()) return;
    // Less what was announced live while the rest was being looked at.
    const fresh = found.filter(function (one) { return !told.has(idOf(one.msg)); });
    const news = newest(fresh);
    // Those left out stay out: the second look is for what the first missed,
    // not for more of the same.
    fresh.forEach(function (one) { remember(one.msg, null, false); });
    news.forEach(function (one, index) {
      const key = newKey();
      const chat = String(one.options.title || "");
      keep(key, null);
      remember(one.msg, key, true);
      post({
        type: "message",
        key: key,
        chat: chat,
        body: String(one.options.body || ""),
        tag: null,
        ts: sentAt(one.msg),
        at: sentAt(one.msg),
        voice: one.voice,
        // All of them are there; the sound and the island say it once.
        quiet: index < news.length - 1,
      });
      watchChat(chat);
    });
  }

  function isSentByPeople(msg) {
    return SENT_BY_PEOPLE.has(msg.type);
  }

  /// The page starts with the last message of each chat; the ones before it
  /// are in its database.
  async function loadBack(chat, unread, since) {
    const loader = pageModule("WAWebChatLoadMessages");
    for (let round = 0; round < 6; round += 1) {
      const have = received(chat);
      if (have.filter(isSentByPeople).length >= unread) return;
      if (have.length > 0 && sentAt(have[0]) <= since) return;
      const more = await within(10000, loader.loadEarlierMsgs({ chat: chat }))
        .catch(function () { return null; });
      if (!more || !more.length) return;
    }
  }

  /// Voice messages first, then the latest words, and out in the order they
  /// were sent.
  function newest(found) {
    const latest = found.slice().sort(function (a, b) { return b.msg.t - a.msg.t; });
    const kept = latest.filter(function (one) { return one.voice; }).slice(0, CATCH_UP_LIMIT);
    const perChat = new Map();
    for (const one of latest) {
      if (kept.length >= CATCH_UP_LIMIT) break;
      if (one.voice) continue;
      const count = perChat.get(one.options.title) || 0;
      if (count >= CATCH_UP_PER_CHAT) continue;
      perChat.set(one.options.title, count + 1);
      kept.push(one);
    }
    return kept.sort(function (a, b) { return a.msg.t - b.msg.t; });
  }

  // ---------------------------------------------------------------------------
  // Read elsewhere. A chat opened on the phone, or in WhatsApp's own app,
  // loses the unread count on its row in the chat list; a chat answered from
  // there gets our own message, with its tick, as the row's preview. Either
  // one is reported as `settled`, with the chat's name as the notification
  // gave it, and the app clears what it was showing for that chat — the way
  // WhatsApp's own notification goes once the chat has been dealt with.
  //
  // The list is only read. No row is clicked and nothing is focused, so what
  // WhatsApp thinks was read is exactly what it thought before; the page is
  // still a background tab as far as it knows.
  //
  // A chat is watched from the moment it is announced, and settles only on
  // evidence: its count has to have been seen before its going means
  // anything, and its preview has to have been seen without our tick before
  // the tick means an answer. A selector WhatsApp has since changed, or a
  // row scrolled out of the list, then clears nothing rather than everything.
  // ---------------------------------------------------------------------------
  const watched = new Map();
  const MAX_WATCHED = 100;
  let settleTimer = null;

  /// The name as a key: case, spacing and WhatsApp's `~` for someone who is
  /// not in the contacts all set aside, since the row may show either.
  function chatKey(name) {
    return normalize(name).replace(/^~\s*/, "");
  }

  function watchChat(title) {
    const key = chatKey(title);
    // WhatsApp's own "several messages" notification speaks for no chat.
    if (!key || key === "whatsapp") return;
    let entry = watched.get(key);
    if (!entry) {
      entry = { names: new Set(), armed: false, sawIncoming: false };
      watched.set(key, entry);
      while (watched.size > MAX_WATCHED) {
        watched.delete(watched.keys().next().value);
      }
    }
    // Every spelling the notification used, since the app keys on it as is.
    entry.names.add(String(title));
    scheduleSettle();
  }

  /// A span that is the unread count: it says a number, or its label starts
  /// with one, whatever the language. The time stamp beside it says "12:34".
  function isUnreadCount(span) {
    if (/^\d{1,4}\+?$/.test(normalize(span.textContent))) return true;
    return /^\d{1,4}\+?(\s|$)/.test(normalize(span.getAttribute("aria-label")));
  }

  function hasUnreadCount(row) {
    return findAll("unreadBadge", row).some(isUnreadCount);
  }

  function rowOf(node) {
    for (const selector of SELECTORS.chatRow) {
      const row = node.closest(selector);
      if (row) return row;
    }
    return null;
  }

  /// The rows of the list by chat key. A row's first titled span is its name;
  /// the second is the preview, which could say anything, a name included.
  function rowsByKey(list) {
    const rows = new Map();
    for (const title of findAll("chatTitle", list)) {
      const row = rowOf(title);
      if (!row || find("chatTitle", row) !== title) continue;
      const key = chatKey(title.getAttribute("title"));
      if (key && !rows.has(key)) rows.set(key, row);
    }
    return rows;
  }

  function checkSettled() {
    settleTimer = null;
    if (watched.size === 0) return;
    const list = find("chatList");
    if (!list) return;
    const rows = rowsByKey(list);
    for (const [key, entry] of Array.from(watched.entries())) {
      const row = rows.get(key) || null;
      // Not in the list right now — scrolled out of its virtualized rows, or
      // filtered away. Unknown is not read.
      if (!row) continue;
      const answered = find("outgoingMark", row) !== null;
      if (hasUnreadCount(row)) {
        entry.armed = true;
        if (!answered) entry.sawIncoming = true;
        continue;
      }
      const read = entry.armed;
      const replied = answered && entry.sawIncoming;
      if (!read && !replied) {
        if (!answered) entry.sawIncoming = true;
        continue;
      }
      watched.delete(key);
      for (const name of entry.names) {
        post({ type: "settled", chat: name });
      }
    }
  }

  function scheduleSettle() {
    if (watched.size === 0 || settleTimer !== null) return;
    settleTimer = setTimeout(checkSettled, 500);
  }

  // ---------------------------------------------------------------------------
  // Signed in or not. Watched rather than polled, and reported on change only.
  // ---------------------------------------------------------------------------
  let lastState = null;
  let stateTimer = null;

  function currentState() {
    if (find("chatList")) return "connected";
    if (find("qr")) return "qr";
    return "loading";
  }

  function reportState() {
    stateTimer = null;
    const state = currentState();
    if (state === lastState) return;
    lastState = state;
    post({ type: "state", state: state });
    if (state === "connected") sayResuming();
    // Signed out: the next connection is another one.
    if (state === "qr") resuming = false;
  }

  function scheduleState() {
    if (stateTimer !== null) return;
    stateTimer = setTimeout(reportState, 400);
  }

  function watch() {
    const root = document.documentElement || document;
    new MutationObserver(function () {
      scheduleState();
      scheduleSettle();
      scheduleCode();
    }).observe(root, {
      childList: true, subtree: true, characterData: true,
      // A new code repaints the canvas that is there: this is all that says so.
      attributes: true, attributeFilter: ["data-ref"],
    });
    scheduleState();
    watchDelivery(300);
  }

  // ---------------------------------------------------------------------------
  // The QR code, for the app to draw. WhatsApp makes a new one every twenty
  // seconds or so, by changing `data-ref` and repainting the same canvas, and
  // after a couple of minutes covers it with a button that asks for more. While
  // the app is asking, each new code goes to it and that button is pressed: the
  // person is looking at the app, and cannot see there is anything to press.
  //
  // Hung on the page's own changes, like the rest, and not on a clock: a hidden
  // page has its timers held back to one a minute.
  // ---------------------------------------------------------------------------
  /// A canvas nothing has been drawn on yet comes out as a few hundred.
  const MIN_CODE_LENGTH = 2000;
  const RELOAD_AGAIN_MS = 10000;
  let codeWanted = false;
  let codeTimer = null;
  let codeTries = 0;
  let lastCode = null;
  let lastRef = null;
  let reloadButton = null;
  let reloadedAt = 0;

  /// Whether the app is showing the code. Asked again, it is handed the one on
  /// screen now, even one it has had before.
  function showCode(wanted) {
    codeWanted = !!wanted;
    forgetCode();
    scheduleCode();
  }

  function forgetCode() {
    lastCode = null;
    lastRef = null;
    codeTries = 0;
  }

  function scheduleCode() {
    if (!codeWanted || codeTimer !== null) return;
    codeTimer = setTimeout(reportCode, 300);
  }

  function reportCode() {
    codeTimer = null;
    if (!codeWanted) return;
    const state = currentState();
    if (state !== "qr") {
      forgetCode();
      if (state === "connected") codeWanted = false;
      return;
    }

    const expired = find("qrExpired");
    if (expired) {
      forgetCode();
      if (expired === reloadButton && Date.now() - reloadedAt < RELOAD_AGAIN_MS) return;
      reloadButton = expired;
      reloadedAt = Date.now();
      press(expired);
      // Nothing changes in a page that missed the press: look again.
      setTimeout(scheduleCode, RELOAD_AGAIN_MS);
      return;
    }

    const canvas = find("qrCanvas");
    const box = canvas && canvas.closest("[data-ref]");
    const ref = box ? box.getAttribute("data-ref") : null;
    let image = "";
    try {
      if (canvas) image = canvas.toDataURL("image/png");
    } catch (_) {}
    if (image.length >= MIN_CODE_LENGTH && image !== lastCode) {
      lastCode = image;
      lastRef = ref;
      codeTries = 0;
      post({ type: "code", image: image });
      return;
    }
    // Announced but not drawn yet: again in a moment, though not for ever.
    if ((ref !== lastRef || image.length < MIN_CODE_LENGTH) && codeTries < 20) {
      codeTries += 1;
      scheduleCode();
    }
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", watch, { once: true });
  } else {
    watch();
  }

  // ---------------------------------------------------------------------------
  // Replying.
  // ---------------------------------------------------------------------------
  function sleep(ms) {
    return new Promise(function (resolve) { setTimeout(resolve, ms); });
  }

  async function waitFor(probe, timeout) {
    const deadline = Date.now() + (timeout || 10000);
    while (Date.now() < deadline) {
      const value = probe();
      if (value) return value;
      await sleep(150);
    }
    return null;
  }

  function clickable(node) {
    if (!node) return null;
    return node.closest("button, [role='button'], span[data-icon], div[tabindex]") || node;
  }

  function press(node) {
    const target = clickable(node);
    if (!target) return false;
    for (const type of ["mousedown", "mouseup", "click"]) {
      target.dispatchEvent(new MouseEvent(type, { bubbles: true, cancelable: true, view: window }));
    }
    return true;
  }

  function normalize(text) {
    return String(text || "").replace(/\s+/g, " ").trim().toLowerCase();
  }

  function openChatName() {
    const node = find("openChatTitle");
    if (!node) return "";
    return node.getAttribute("title") || node.textContent || "";
  }

  function isOpen(chat) {
    const open = normalize(openChatName());
    return open !== "" && open === normalize(chat);
  }

  function typeInto(box, text) {
    box.focus();
    if (box.isContentEditable) {
      const selection = window.getSelection();
      const range = document.createRange();
      range.selectNodeContents(box);
      selection.removeAllRanges();
      selection.addRange(range);
      document.execCommand("delete", false);
      document.execCommand("insertText", false, text);
    } else {
      const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set;
      setter.call(box, text);
      box.dispatchEvent(new Event("input", { bubbles: true }));
    }
  }

  async function searchAndOpen(chat) {
    const box = find("searchBox");
    if (!box) return false;
    typeInto(box, chat);
    const wanted = normalize(chat);
    const title = await waitFor(function () {
      for (const node of findAll("chatTitle")) {
        if (normalize(node.getAttribute("title")) === wanted) return node;
      }
      return null;
    }, 8000);
    if (!title) return false;
    press(rowOf(title) || title);
    return true;
  }

  async function openChat(chat, key) {
    if (isOpen(chat)) return true;
    const handle = key ? notifications.get(key) : null;
    if (handle && typeof handle.__click === "function") {
      handle.__click();
      if (await waitFor(function () { return isOpen(chat); }, 5000)) return true;
    }
    // Older notifications for the same chat open it just as well.
    for (const [, other] of Array.from(notifications.entries()).reverse()) {
      if (other && other !== handle && normalize(other.title) === normalize(chat) && typeof other.__click === "function") {
        other.__click();
        if (await waitFor(function () { return isOpen(chat); }, 5000)) return true;
        break;
      }
    }
    if (await searchAndOpen(chat)) {
      if (await waitFor(function () { return isOpen(chat); }, 6000)) return true;
    }
    return false;
  }

  function sendButtonsNow() {
    return new Set(findAll("sendIcon"));
  }

  async function sendText(text) {
    const box = await waitFor(function () { return find("composeBox"); }, 6000);
    if (!box) throw new Error("compose box not found");
    typeInto(box, text);
    // The send button replaces the microphone once there is text.
    const button = await waitFor(function () {
      for (const icon of findAll("sendIcon")) {
        if (icon.closest("footer")) return icon;
      }
      return null;
    }, 4000);
    if (button) {
      press(button);
    } else {
      box.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", code: "Enter", keyCode: 13, which: 13, bubbles: true, cancelable: true }));
    }
    // Wait for the box to empty: that is the message having gone.
    await waitFor(function () {
      const current = find("composeBox");
      return current && normalize(current.textContent) === "";
    }, 6000);
  }

  function toFile(file) {
    const binary = atob(file.base64 || "");
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i);
    return new File([bytes], file.name || "file", { type: file.mime || "application/octet-stream" });
  }

  function transferOf(file) {
    const transfer = new DataTransfer();
    transfer.items.add(file);
    return transfer;
  }

  /// Whatever new send button the media preview brought with it.
  async function waitForPreviewSend(before) {
    return waitFor(function () {
      for (const icon of findAll("sendIcon")) {
        if (!before.has(icon) && !icon.closest("footer")) return icon;
      }
      return null;
    }, 15000);
  }

  async function attachThroughMenu(file, isMedia) {
    const attach = find("attachButton");
    if (!attach) return false;
    press(attach);
    const input = await waitFor(function () {
      return find(isMedia ? "mediaInput" : "documentInput");
    }, 4000);
    if (!input) return false;
    input.files = transferOf(file).files;
    input.dispatchEvent(new Event("change", { bubbles: true }));
    return true;
  }

  async function sendFile(spec) {
    const file = toFile(spec);
    const isImage = /^image\//.test(file.type);
    const before = sendButtonsNow();

    // Images paste the way a screenshot does and arrive as a photo. Anything
    // else is dropped on the conversation, which is how a document goes.
    const box = await waitFor(function () { return find("composeBox"); }, 6000);
    if (!box) throw new Error("compose box not found");
    if (isImage) {
      box.focus();
      box.dispatchEvent(new ClipboardEvent("paste", { clipboardData: transferOf(file), bubbles: true, cancelable: true }));
    } else {
      const main = document.querySelector("#main") || box;
      const transfer = transferOf(file);
      for (const type of ["dragenter", "dragover", "drop"]) {
        main.dispatchEvent(new DragEvent(type, { dataTransfer: transfer, bubbles: true, cancelable: true }));
      }
    }

    let send = await waitForPreviewSend(before);
    if (!send) {
      if (!(await attachThroughMenu(file, isImage))) throw new Error("could not attach " + file.name);
      send = await waitForPreviewSend(before);
    }
    if (!send) throw new Error("no send button for " + file.name);
    press(send);
    // The preview closes once the file is on its way.
    await waitFor(function () { return !document.contains(send); }, 15000);
  }

  function closeChat() {
    const escape = { key: "Escape", code: "Escape", keyCode: 27, which: 27, bubbles: true, cancelable: true };
    document.dispatchEvent(new KeyboardEvent("keydown", escape));
  }

  let queue = Promise.resolve();

  /// One reply at a time: two typed into the same box at once would be one
  /// garbled message.
  function send(request) {
    const run = queue.then(function () { return doSend(request || {}); });
    queue = run.catch(function () {});
    return run;
  }

  async function doSend(request) {
    const requestId = request.requestId || null;
    try {
      if (currentState() !== "connected") throw new Error("WhatsApp is not signed in");
      const chat = String(request.chat || "");
      if (!chat) throw new Error("no conversation");
      if (!(await openChat(chat, request.key))) throw new Error("could not open " + chat);
      const text = String(request.text || "").trim();
      if (text) await sendText(text);
      for (const file of request.files || []) {
        await sendFile(file);
        await sleep(400);
      }
      await sleep(300);
      closeChat();
      post({ type: "sent", requestId: requestId });
      return { ok: true };
    } catch (error) {
      const reason = String((error && error.message) || error);
      post({ type: "sendFailed", requestId: requestId, reason: reason });
      return { ok: false, reason: reason };
    }
  }

  /// Opens a conversation and leaves it open. In line with the replies: one
  /// being typed would be cut in half by the chat changing under it.
  function open(request) {
    const run = queue.then(function () { return doOpen(request || {}); });
    queue = run.catch(function () {});
    return run;
  }

  async function doOpen(request) {
    try {
      if (currentState() !== "connected") throw new Error("WhatsApp is not signed in");
      const chat = String(request.chat || "");
      if (!chat) throw new Error("no conversation");
      if (!(await openChat(chat, request.key))) throw new Error("could not open " + chat);
      // Closed again while it was being found: nobody is looking at it.
      if (shown) opened = true;
      else closeChat();
      return { ok: true };
    } catch (error) {
      return { ok: false, reason: String((error && error.message) || error) };
    }
  }

  Object.defineProperty(window, "__notchy", {
    configurable: false,
    enumerable: false,
    writable: false,
    value: Object.freeze({
      send: send,
      open: open,
      media: media,
      catchUp: catchUp,
      setShown: setShown,
      showCode: showCode,
      state: currentState,
      drain: drain,
    }),
  });
})();
