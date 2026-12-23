// Settings › Jarvis — JarvisSettingsView.swift and JarvisLookSettings.swift,
// box for box: what is told, until when, about whom, how the card behaves, and
// what the mascot wears.
//
// None of it is in `settings`: Jarvis keeps his own in localStorage
// (core/jarvisStore.ts, core/jarvisLooks.ts), which this window shares with the
// island, so a change here reaches it without `save()` and without Rust.

import "./characters.css";
import "./jarvis.css";
import { language, t } from "../../core/i18n";
import {
  JARVIS_KINDS, JARVIS_KIND_TITLE, JARVIS_STAGES, clockMinutes, clockText, dayKey, dayStart, isPaused, isoWeekday, ruleOf,
  tells, type JarvisClients, type JarvisHold, type JarvisKind, type JarvisRemind, type JarvisSettings, type JarvisTerm,
} from "../../core/jarvisRules";
import { JarvisLooks } from "../../core/jarvisLooks";
import { Jarvis } from "../../core/jarvisStore";
import {
  CHRISTMAS, EVERYDAY, PART_OPTIONS, PART_TITLE, everydayParts, festiveParts, isWearing, sameLook, summary, wearing,
  type JarvisLook, type JarvisPart,
} from "../../mochi/jarvisLook";
import { jarvisStill } from "../../mochi/jarvisMascot";
import { h } from "../../views/dom";
import {
  checkbox, colorDot, disable, divider, groupBox, hint, inlineRow, label, popup, pushButton, segmented, smallSwitch,
  spacer, stack, textField, type PopupOption,
} from "../controls";
import { fitNames } from "./characters";

// ── Drawing it again ──────────────────────────────────────────────────────────

const FOCUSABLE = "input, button, select";
const nameOf = (el: Element) => el.getAttribute("aria-label") ?? (el.closest("label") ?? el).textContent ?? "";

/** New contents for `el`, with the keyboard back on the control it was on. */
function refill(el: HTMLElement, children: Node[]): void {
  const was = document.activeElement;
  const name = was && was !== el && el.contains(was) ? nameOf(was) : null;
  const at = name === null ? -1 : [...el.querySelectorAll(FOCUSABLE)].indexOf(was!);
  el.replaceChildren(...children);
  if (name === null) return;
  const now = [...el.querySelectorAll<HTMLElement>(FOCUSABLE)];
  (now.find((c) => nameOf(c) === name) ?? now[at])?.focus();
}

/** A click on a control that already shows what it chose: nothing to redraw,
 *  and redrawing would take the field away from under the typing. */
let own = false;
function quietly(change: () => void): void {
  own = true;
  try {
    change();
  } finally {
    own = false;
  }
}
const put = (change: (s: JarvisSettings) => void) => quietly(() => Jarvis.update(change));

// ── The mascot's look ─────────────────────────────────────────────────────────

type Which = "christmas" | "everyday";

let which: Which = "everyday";
/** Each look remembers the part it was left on. */
let part: Record<Which, JarvisPart> = { christmas: "festiveEyes", everyday: "eyes" };
let namesWatch: ResizeObserver | null = null;

function lookBox(): HTMLElement {
  const el = groupBox({ title: t("Mascot look"), gap: 10 });

  function paint(): void {
    const look = which === "christmas" ? JarvisLooks.christmas : JarvisLooks.everyday;
    const standard = which === "christmas" ? CHRISTMAS : EVERYDAY;
    const parts = which === "christmas" ? [...festiveParts, ...everydayParts] : everydayParts;
    const chosen = part[which];
    const write = (next: JarvisLook) => {
      if (which === "christmas") JarvisLooks.setChristmas(next);
      else JarvisLooks.setEveryday(next);
      paint();
    };

    const season = which === "christmas"
      ? inlineRow(label(t("Use until January 6")), spacer(),
        smallSwitch(JarvisLooks.usesChristmas, (on) => JarvisLooks.setUsesChristmas(on),
          { ariaLabel: t("Use the Christmas look until January 6") }))
      : hint(JarvisLooks.wearsChristmas()
        ? t("Comes back by itself when Christmas is over.") : t("This is the one showing now."));

    const tiles = h("div", { class: "ch-grid", style: "--columns:6" }, ...PART_OPTIONS[chosen].map((option) => {
      const on = isWearing(look, chosen, option.id);
      const tile = h("button", {
        type: "button", class: on ? "ch-tile shrink on" : "ch-tile shrink", style: "--preview:74px",
        "aria-pressed": String(on), "aria-label": t(option.name), title: t(option.name),
      }, jarvisStill(wearing(look, chosen, option.id), 74), h("span", { text: t(option.tile) }));
      tile.addEventListener("click", () => write(wearing(look, chosen, option.id)));
      return tile;
    }));

    refill(el.box, [
      h("div", { class: "jv-look" },
        h("div", { class: "jv-hero" }, jarvisStill(look, 122)),
        stack(8,
          segmented<Which>([{ value: "christmas", label: t("Christmas") }, { value: "everyday", label: t("Everyday") }],
            which, (next) => { which = next; paint(); }, { fullWidth: true, ariaLabel: t("Which look to change") }),
          hint(summary(look, t)),
          season)),
      divider(),
      inlineRow(label(t("Piece")),
        popup<JarvisPart>(parts.map((p) => ({ value: p, label: t(PART_TITLE[p]) })), chosen,
          (next) => { part[which] = next; paint(); }, { width: 214, ariaLabel: t("Mascot piece") }),
        spacer(),
        !sameLook(look, standard) && pushButton(t("Back to the default"), () => write({ ...standard }))),
      tiles,
    ]);
    namesWatch?.disconnect();
    namesWatch = new ResizeObserver(() => fitNames(tiles));
    namesWatch.observe(tiles);
  }

  paint();
  return el;
}

// ── The boxes ─────────────────────────────────────────────────────────────────

/** "08:30", put back to what it was when what is typed is no time. */
function timeField(minutes: number, ariaLabel: string, set: (s: JarvisSettings, minutes: number) => void): HTMLElement {
  let kept = minutes;
  const field = textField(clockText(minutes), (typed) => {
    const now = clockMinutes(typed);
    if (now !== null) {
      kept = now;
      put((s) => set(s, now));
    }
    field.value = clockText(kept);
  }, { width: 58, ariaLabel });
  return field;
}

function kindRow(kind: JarvisKind, now: number): HTMLElement {
  const rule = ruleOf(Jarvis.settings, kind), active = tells(Jarvis.settings, kind, now);
  const title = t(JARVIS_KIND_TITLE[kind]);

  let day: HTMLInputElement | null = null;
  if (rule.term === "date" && active) {
    const shown = () => dayKey((ruleOf(Jarvis.settings, kind).until ?? Date.now()) - 1000);
    const field = textField(shown(), (typed) => {
      const [y = 0, m = 0, d = 0] = typed.split("-").map(Number);
      const until = new Date(y, m - 1, d + 1).getTime();
      // A year half typed is a day long gone: it waits for the rest.
      if (typed && until > dayStart(Date.now())) put((s) => { s.rules[kind] = { on: true, term: "date", until }; });
    }, { type: "date", ariaLabel: `${title}: ${t("Until a date")}` });
    field.min = dayKey(now);
    field.style.flex = "none";
    field.addEventListener("blur", () => { field.value = shown(); });
    day = field;
  }

  return inlineRow(
    checkbox(title, active, (on) => {
      // Ticking one whose term ran out starts it again.
      if (on) Jarvis.setTerm(kind, "always");
      else Jarvis.update((s) => { s.rules[kind] = { ...rule, on: false }; });
    }),
    spacer(), day,
    popup<JarvisTerm>([
      { value: "always", label: t("Always") }, { value: "today", label: t("Only today") },
      { value: "week", label: t("For 7 days") }, { value: "date", label: t("Until a date") },
    ], rule.term, (term) => Jarvis.setTerm(kind, term), { width: 118, disabled: !active, ariaLabel: title }));
}

function clientsBox(): HTMLElement {
  const s = Jarvis.settings;
  return groupBox({ title: t("Clients and stages"), gap: 10 },
    segmented<JarvisClients>([
      { value: "mine", label: t("Only mine") }, { value: "mineOrNobody", label: t("Mine and unassigned") },
      { value: "everyone", label: t("Everyone") },
    ], s.clients, (v) => put((x) => { x.clients = v; }), { fullWidth: true, ariaLabel: t("Clients and stages") }),
    h("div", { class: "jv-stages" }, ...JARVIS_STAGES.map(({ name, hex }) => inlineRow(
      checkbox(name, !s.stagesOff.includes(name), (on) => put((x) => {
        x.stagesOff = x.stagesOff.filter((n) => n !== name);
        if (!on) x.stagesOff.push(name);
      })),
      colorDot(hex, 8)))));
}

function hoursBox(): HTMLElement {
  const s = Jarvis.settings;
  const days = [t("Mon"), t("Tue"), t("Wed"), t("Thu"), t("Fri"), t("Sat"), t("Sun")];
  return groupBox({ title: t("Days and hours"), gap: 10 },
    h("div", { class: "jv-days" }, ...days.map((name, i) => checkbox(name, s.weekdays.includes(i + 1), (on) => put((x) => {
      x.weekdays = x.weekdays.filter((d) => d !== i + 1);
      if (on) x.weekdays.push(i + 1);
    })))),
    inlineRow(
      label(t("Tell me from")), timeField(s.from, t("Tell me from"), (x, v) => { x.from = v; }),
      label(t("to")), timeField(s.to, t("to"), (x, v) => { x.to = v; })),
    hint(t("Outside these hours, the notice goes into the next summary.")));
}

function summariesBox(): HTMLElement {
  const s = Jarvis.settings;
  return groupBox({ title: t("Summary of the day"), gap: 8 },
    inlineRow(label(t("Morning")), spacer(),
      timeField(s.morningAt, t("Morning"), (x, v) => { x.morningAt = v; }),
      smallSwitch(s.morningOn, (on) => put((x) => { x.morningOn = on; }), { ariaLabel: t("Morning") })),
    inlineRow(label(t("End of day")), spacer(),
      timeField(s.eveningAt, t("End of day"), (x, v) => { x.eveningAt = v; }),
      smallSwitch(s.eveningOn, (on) => put((x) => { x.eveningOn = on; }), { ariaLabel: t("End of day") })));
}

function cardsBox(): HTMLElement {
  const s = Jarvis.settings;
  return groupBox({ title: t("How the notice appears"), gap: 8 },
    inlineRow(label(t("Stays open for")), spacer(), popup<JarvisHold>([
      { value: "five", label: t("5 seconds") }, { value: "fifteen", label: t("15 seconds") },
      { value: "minute", label: t("1 minute") }, { value: "untilClosed", label: t("Until I close it") },
    ], s.hold, (v) => put((x) => { x.hold = v; }), { ariaLabel: t("Stays open for") })),
    inlineRow(label(t("Remind me again if I do nothing")), spacer(), popup<JarvisRemind>([
      { value: "never", label: t("No") }, { value: "halfHour", label: t("In 30 minutes") },
      { value: "twoHours", label: t("In 2 hours") },
    ], s.remind, (v) => put((x) => { x.remind = v; }), { ariaLabel: t("Remind me again if I do nothing") })),
    checkbox(t("Stay open when I open a profile or an invoice"), s.staysOpenAfterProfile,
      (on) => put((x) => { x.staysOpenAfterProfile = on; })),
    checkbox(t("Play a sound"), s.playsSound, (on) => put((x) => { x.playsSound = on; })));
}

function searchBox(): HTMLElement {
  const text = t("Let Jarvis look for news on its own");
  return groupBox({ title: t("Automatic search"), gap: 8 },
    inlineRow(label(text), spacer(), smallSwitch(Jarvis.searchesAlone ?? false,
      (on) => void Jarvis.setSearchesAlone(on), { disabled: Jarvis.searchesAlone === null, ariaLabel: text })),
    hint(t("Every 15 minutes, from 8h to 20h. When it is off, a new client is only noticed when you open Jarvis. This switch changes Jarvis itself.")));
}

// ── Pause ─────────────────────────────────────────────────────────────────────

type Pause = "none" | "hour" | "tomorrow" | "monday" | "running";

function pausePicker(now: number): HTMLElement {
  const until = Jarvis.settings.pausedUntil, running = isPaused(Jarvis.settings, now) && until !== null;
  const options: PopupOption<Pause>[] = [
    { value: "none", label: t("Do not pause") }, { value: "hour", label: t("For 1 hour") },
    { value: "tomorrow", label: t("Until tomorrow") }, { value: "monday", label: t("Until Monday") },
  ];
  if (running) {
    const when = new Intl.DateTimeFormat(language(),
      { day: "2-digit", month: "2-digit", hour: "numeric", minute: "2-digit" }).format(until);
    options.unshift({ value: "running", label: t("Paused until %@", when) });
  }
  return popup<Pause>(options, running ? "running" : "none", (pick) => {
    const at = Date.now();
    if (pick === "none") Jarvis.pause(null);
    else if (pick === "hour") Jarvis.pause(at + 3_600_000);
    else if (pick === "tomorrow") Jarvis.pause(dayStart(at, 1));
    else if (pick === "monday") Jarvis.pause(dayStart(at, 8 - isoWeekday(at)));
  }, { disabled: !Jarvis.enabled, ariaLabel: t("Pause everything") });
}

const status = (): string => {
  switch (Jarvis.link) {
    case "off": return t("Off");
    case "trying": return t("Connecting…");
    case "up": return t("Connected");
    case "down": return t("Jarvis is not answering");
  }
};

// ── The pane ──────────────────────────────────────────────────────────────────

let unsubscribe: (() => void) | null = null;

export function render(): Node[] {
  // Opens on the look he has on.
  which = JarvisLooks.wearsChristmas() ? "christmas" : "everyday";
  part = { christmas: "festiveEyes", everyday: "eyes" };

  const root = stack(18);
  const link = hint("");
  // One box for as long as the pane is open: the look and the part being
  // changed are its own, and a notice arriving does not redraw forty mascots.
  const look = lookBox();
  let painted = "", was = Jarvis.enabled;

  /** What the boxes are drawn from. The connection is one line, set in place. */
  const drawn = () => JSON.stringify([Jarvis.enabled, Jarvis.settings, Jarvis.searchesAlone]);

  function paint(): void {
    painted = drawn();
    const now = Date.now();
    const rest = stack(18, look,
      groupBox({ title: t("What to tell and until when"), gap: 7 }, ...JARVIS_KINDS.map((k) => kindRow(k, now))),
      clientsBox(), hoursBox(), summariesBox(), cardsBox(), searchBox());
    rest.classList.add("jv-rest");
    refill(root, [
      groupBox({ gap: 10 },
        inlineRow(checkbox(t("Receive notices from Jarvis"), Jarvis.enabled, (on) => Jarvis.setEnabled(on)), spacer(), link),
        divider(),
        inlineRow(label(t("Pause everything")), spacer(), pausePicker(now)),
        hint(t("Notices come back on their own when the pause ends."))),
      rest,
    ]);
    // Off, all of it is still there to be read. The look's box outlives the
    // drawing, so it is told both ways.
    disable(Jarvis.enabled ? look : rest, !Jarvis.enabled);
    rest.classList.toggle("off", !Jarvis.enabled);
  }

  function heard(): void {
    link.textContent = status();
    if (Jarvis.enabled && !was) void Jarvis.askSettings();
    was = Jarvis.enabled;
    if (own) painted = drawn();
    else if (drawn() !== painted) paint();
  }

  unsubscribe?.();
  unsubscribe = Jarvis.subscribe(() => { if (root.isConnected) heard(); });
  link.textContent = status();
  paint();
  if (Jarvis.enabled) void Jarvis.askSettings();
  return [root];
}
