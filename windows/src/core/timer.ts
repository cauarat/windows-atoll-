// A focus or break countdown — port of FocusTimer.swift.
//
// A module-level singleton rather than state inside the view, for the same
// reason as on the Mac: every view is built once and kept, so a clock owned by
// the timer tab would be rebuilt and a ticker living there would run while you
// were looking at Home. The view reads this; this owns the clock.

import { RINGING_S } from "./alarmMix";
import { AlarmPlayer } from "./alarmPlayer";
import { Sound } from "./sound";
import { State } from "./state";
import { TOPS } from "./timerFace";

/** `timer` is any length that is not one of the three. */
export type TimerKind = "focus" | "rest" | "deep" | "timer";

/** The three named lengths, in minutes. */
export const TIMER_PRESETS: ReadonlyArray<{ kind: TimerKind; minutes: number }> = [
  { kind: "focus", minutes: 25 },
  { kind: "rest", minutes: 5 },
  { kind: "deep", minutes: 45 },
];

export const TIMER_LABEL: Record<TimerKind, string> =
  { focus: "Focus", rest: "Break", deep: "Deep Work", timer: "Timer" };
/** What the card says when the time is up. */
export const TIMER_OVER: Record<TimerKind, string> =
  { focus: "Focus is over", rest: "Break is over", deep: "Deep Work is over", timer: "Time's up" };
/** Focus is the app's working colour, a break is calmer, deep work is the one
 *  you are not meant to interrupt. */
export const TIMER_COLOR: Record<TimerKind, string> =
  { focus: "#FF9F0A", rest: "#30D158", deep: "#D946EF", timer: "#FF9F0A" };

/** What a length is called: a preset's name if it is one's, else a timer. */
export function kindFor(seconds: number): TimerKind {
  return TIMER_PRESETS.find((p) => p.minutes * 60 === seconds)?.kind ?? "timer";
}

/** A timer that ran out and that nobody has answered. */
export interface Alarm {
  kind: TimerKind;
  total: number;
  /** It makes a sound: the app's sounds are on. */
  heard: boolean;
  /** Within its minute. After it the sound has stopped by itself, and only the
   *  light is left. */
  fresh: boolean;
}

/** The wheels of the picker, in order. */
const PARTS = ["hours", "minutes", "seconds"] as const;
export type PickerPart = (typeof PARTS)[number];

/** How long before the end the alarm is got ready, in seconds. Before the last
 *  ten: mixing it takes this thread a moment, and those are drawn at every
 *  frame. The Mac has a thread for it and needs five. */
const READY_S = 12;
/** The deadline is looked at again at least this often, against the clock on
 *  the wall: a computer that slept for ten minutes is ten minutes on, and its
 *  timers are not. */
const RECHECK_S = 20;

type Listener = () => void;

class FocusTimerStore {
  kind: TimerKind = "focus";
  /** When it ends, in ms since the epoch. Null when nothing is running. */
  private endsAt: number | null = null;
  /** Set while paused, so resuming does not lose the time left. */
  private pausedRemaining: number | null = null;
  /** How long the current run was asked for, for the ring and the light. */
  total = 0;
  alarm: Alarm | null = null;

  /** What the picker is set to, before anything has started. Kept as three
   *  numbers rather than one total so each wheel can be turned without the
   *  other two drifting. */
  pickerHours = 0;
  pickerMinutes = 25;
  pickerSeconds = 0;

  private deadline: number | null = null;
  private prepared = false;
  /** The end of the alarm's minute. */
  private hushing: number | null = null;
  private listeners = new Set<Listener>();

  /** Fired when a run ends on its own, so the island can come back. */
  onFinished: ((kind: TimerKind) => void) | null = null;
  /** Fired when somebody answers the alarm. */
  onAnswered: (() => void) | null = null;

  subscribe(fn: Listener): () => void {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  }

  private notify() {
    for (const fn of this.listeners) fn();
  }

  get isRunning(): boolean {
    return this.endsAt != null;
  }
  get isPaused(): boolean {
    return this.pausedRemaining != null;
  }
  get isActive(): boolean {
    return this.isRunning || this.isPaused;
  }
  /** The time is up, answered or not yet heard to the end. */
  get isRinging(): boolean {
    return this.alarm != null;
  }
  /** It has something to show in the closed bar: a countdown, or an alarm
   *  nobody has answered. */
  get isEngaged(): boolean {
    return this.isActive || this.isRinging;
  }

  /** Seconds left, never negative. Safe to call every frame. */
  get remaining(): number {
    if (this.pausedRemaining != null) return this.pausedRemaining;
    if (this.endsAt == null) return 0;
    return Math.max(0, (this.endsAt - Date.now()) / 1000);
  }

  /** What is left, as figures drawn now should read it. A hair less while it
   *  runs: they are drawn on the second, and rounding would put them on either
   *  side of it. */
  get shown(): number {
    return this.isRunning ? Math.max(0, this.remaining - 0.01) : this.remaining;
  }

  /**
   * When a running timer ends, in milliseconds since the epoch — null while it
   * is paused or stopped. Wall-clock time rather than this page's own clock,
   * so another page can count down to the same moment: the island's resting
   * copies on the other displays draw the clock too (src/replica/).
   */
  get endsAtEpoch(): number | null {
    return this.endsAt;
  }

  // ── The picker ──────────────────────────────────────────────────────────────

  get pickerTotal(): number {
    return this.pickerHours * 3600 + this.pickerMinutes * 60 + this.pickerSeconds;
  }
  get pickerKind(): TimerKind {
    return kindFor(this.pickerTotal);
  }

  /** Loads a preset into the picker without starting it, so the wheels show
   *  what Start is about to do. */
  load(minutes: number) {
    this.pickerHours = Math.floor(minutes / 60);
    this.pickerMinutes = minutes % 60;
    this.pickerSeconds = 0;
    this.notify();
  }

  /** Each wheel, clamped to what it can mean. */
  setPicker(part: PickerPart, value: number) {
    const n = Math.min(Math.max(Math.round(value) || 0, 0), TOPS[PARTS.indexOf(part)]);
    if (part === "hours") this.pickerHours = n;
    else if (part === "minutes") this.pickerMinutes = n;
    else this.pickerSeconds = n;
    this.notify();
  }

  /** Start, from whatever the wheels say. */
  startFromPicker() {
    this.startSeconds(this.pickerKind, this.pickerTotal);
  }

  // ── Controls ────────────────────────────────────────────────────────────────

  start(kind: TimerKind, minutes: number) {
    this.startSeconds(kind, minutes * 60);
  }

  startSeconds(kind: TimerKind, seconds: number) {
    if (seconds <= 0) return;
    this.silence();
    this.kind = kind;
    this.total = seconds;
    this.pausedRemaining = null;
    this.endsAt = Date.now() + seconds * 1000;
    this.arm();
    Sound.play("blip");
    this.notify();
  }

  pause() {
    if (this.endsAt == null) return;
    this.pausedRemaining = this.remaining;
    this.endsAt = null;
    this.cancel();
    this.notify();
  }

  resume() {
    const left = this.pausedRemaining;
    if (left == null || left <= 0) return;
    this.pausedRemaining = null;
    this.endsAt = Date.now() + left * 1000;
    this.arm();
    this.notify();
  }

  /** Gives up on the countdown, or answers the alarm. */
  stop() {
    this.cancel();
    const answered = this.alarm != null;
    this.silence();
    this.endsAt = null;
    this.pausedRemaining = null;
    this.total = 0;
    if (answered) this.onAnswered?.();
    this.notify();
  }

  /** The same again, from the alarm. */
  repeatLast() {
    if (this.alarm) this.startSeconds(this.alarm.kind, this.alarm.total);
  }

  /** Adds a minute to whatever is running — the "just a bit more" button. The
   *  light only starts over from full if there is now more left than there was
   *  to begin with. */
  extend(seconds = 60) {
    if (!this.isActive) return;
    if (this.pausedRemaining != null) {
      this.pausedRemaining += seconds;
    } else if (this.endsAt != null) {
      this.endsAt += seconds * 1000;
      this.arm();
    }
    this.total = Math.max(this.total, this.remaining);
    this.notify();
  }

  /** Sounds were switched off: an alarm goes on, without its voice. */
  mute() {
    if (!this.alarm?.heard) return;
    this.alarm = { ...this.alarm, heard: false };
    AlarmPlayer.stop();
    this.notify();
  }

  /**
   * What the timer on another page is doing, for a page that only draws it:
   * the island's resting copies on the other displays (src/replica/). It has
   * no deadline here and makes no sound — the island's own does both.
   */
  mirror(other: { kind: TimerKind; total: number; endsAt: number | null; paused: number | null; ringing: boolean } | null) {
    this.kind = other?.kind ?? "focus";
    this.total = other?.total ?? 0;
    this.endsAt = other?.endsAt ?? null;
    this.pausedRemaining = other?.paused ?? null;
    this.alarm = other?.ringing ? { kind: other.kind, total: other.total, heard: false, fresh: false } : null;
    this.notify();
  }

  // ── The deadline ────────────────────────────────────────────────────────────

  private arm() {
    this.cancel();
    this.look();
  }

  private look() {
    this.deadline = null;
    const left = this.remaining;
    if (left <= 0) {
      this.ring();
      return;
    }
    if (left <= READY_S && !this.prepared) {
      this.prepared = true;
      const s = State.settings;
      if (s.soundEnabled && s.enabled) AlarmPlayer.prepare(s.alarmSound, s.alarmSoftStart);
    }
    const next = left > READY_S ? left - READY_S : left;
    this.deadline = window.setTimeout(() => this.look(), Math.ceil(Math.min(next, RECHECK_S) * 1000));
  }

  private cancel() {
    if (this.deadline != null) window.clearTimeout(this.deadline);
    this.deadline = null;
    this.prepared = false;
  }

  private ring() {
    const { soundEnabled, enabled, alarmSound, alarmSoftStart } = State.settings;
    const kind = this.kind;
    const heard = soundEnabled && enabled;
    this.alarm = { kind, total: this.total, heard, fresh: true };
    this.endsAt = null;
    this.pausedRemaining = null;
    this.total = 0;
    if (heard) AlarmPlayer.ring(alarmSound, alarmSoftStart);
    this.hushing = window.setTimeout(() => {
      this.hushing = null;
      if (this.alarm) this.alarm = { ...this.alarm, fresh: false };
      AlarmPlayer.stop();
      this.notify();
    }, (RINGING_S + 0.2) * 1000);
    this.notify();
    this.onFinished?.(kind);
  }

  /** No alarm, and nothing playing: neither it nor a sound being tried. */
  private silence() {
    if (this.hushing != null) window.clearTimeout(this.hushing);
    this.hushing = null;
    this.alarm = null;
    AlarmPlayer.stop();
  }
}

export const FocusTimer = new FocusTimerStore();
