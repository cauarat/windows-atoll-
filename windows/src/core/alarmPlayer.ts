// The timer's alarm, and the same sound played to somebody choosing one —
// port of AlarmPlayer.swift.
//
// Apart from `Sound` because it is another kind of sound: that one keeps two
// dozen short effects ready and fires them at a whisper; this plays one long
// recording at a volume of its own, can be stopped, and tells the light how
// loud it is at every moment.

import { levelAt, previewMix, readWav, ringMix, type Mix } from "./alarmMix";
import { alarmFile, alarmSound } from "./alarmSound";
import { Sound } from "./sound";

export type AlarmUse = "ring" | "preview";

export interface Playing {
  id: string;
  use: AlarmUse;
  /** When it was first heard, in seconds since the epoch. Null for the moment
   *  it takes to get ready. */
  since: number | null;
}

interface Job { id: string; use: AlarmUse; soft: boolean }

/** A mix the browser can play. Its samples are in the buffer, and are not kept
 *  twice: a minute of sound is megabytes. */
interface Ready { mix: Mix; buffer: AudioBuffer }

/** Cut off, a loud sound clicks; a tenth of a second is enough not to. */
const FADE_OUT_S = 0.09;
/** How long an audio engine that will not start is waited for. */
const WAKE_MS = 600;
/** How long the engine stays up after the last sound, for the next one. */
const IDLE_MS = 1500;

class AlarmPlayerStore {
  playing: Playing | null = null;

  private volume = 0.6;
  private ctx: AudioContext | null = null;
  private voice: { source: AudioBufferSourceNode; gain: GainNode } | null = null;
  private levels: Mix | null = null;
  private ready: { key: string; made: Promise<Ready | null> } | null = null;
  private ending: number | null = null;
  private idling: number | null = null;
  /** Counts what was asked for, so an answer about the one before is dropped. */
  private turn = 0;
  private listeners = new Set<() => void>();

  subscribe(fn: () => void): () => void {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  }

  private notify() {
    for (const fn of this.listeners) fn();
  }

  setVolume(v: number) {
    this.volume = Math.max(0, Math.min(1, v));
    if (this.voice) this.voice.gain.gain.value = this.volume;
  }

  /** Gets the alarm ready early, so it rings on the second. */
  prepare(id: string, soft: boolean) {
    void this.make({ id: alarmSound(id).id, use: "ring", soft });
  }

  /** The time is up: a minute of it, or until `stop()`. */
  ring(id: string, soft: boolean) { void this.play({ id: alarmSound(id).id, use: "ring", soft }); }

  /** Once or twice through, for somebody listening to it. */
  preview(id: string) { void this.play({ id: alarmSound(id).id, use: "preview", soft: false }); }

  stop() {
    this.turn += 1;
    this.hush();
    this.ready = null;
    if (!this.playing) return;
    this.playing = null;
    this.notify();
  }

  /** Whoever was trying sounds has left. An alarm is not theirs to stop. */
  endPreview() {
    if (this.playing?.use === "preview") this.stop();
  }

  /** How loud it is right now, 0…1, or null when nothing can be heard. */
  level(now: number): number | null {
    const since = this.playing?.since;
    if (since == null || !this.levels) return null;
    return levelAt(this.levels, now - since);
  }

  // ── Playing it ──────────────────────────────────────────────────────────────

  private async play(job: Job) {
    const asked = ++this.turn;
    this.hush();
    this.playing = { id: job.id, use: job.use, since: null };
    this.notify();

    const ready = await this.make(job);
    if (asked !== this.turn) return;
    // Played once: nothing keeps it for the next time.
    this.ready = null;
    const ctx = ready && await this.wake();
    if (asked !== this.turn) return;
    if (!ready || !ctx) {
      // No such file, or no way to play it. An alarm still has to be heard, so
      // the small effect it used to be stands in.
      this.stop();
      if (job.use === "ring") Sound.play("finish");
      return;
    }

    const source = ctx.createBufferSource(), gain = ctx.createGain();
    source.buffer = ready.buffer;
    gain.gain.value = this.volume;
    source.connect(gain).connect(ctx.destination);
    source.start();
    this.voice = { source, gain };
    this.levels = ready.mix;
    // Heard when it leaves the speakers, which is when the light follows it.
    this.playing = { ...this.playing!, since: Date.now() / 1000 + (ctx.outputLatency || ctx.baseLatency || 0) };
    this.ending = window.setTimeout(() => this.stop(), ready.buffer.duration * 1000);
    this.notify();
  }

  /** Whatever is playing goes quiet. */
  private hush() {
    if (this.ending != null) window.clearTimeout(this.ending);
    this.ending = null;
    this.levels = null;
    const { ctx, voice } = this;
    this.voice = null;
    if (!ctx || !voice) return;
    const now = ctx.currentTime;
    voice.gain.gain.setValueAtTime(voice.gain.gain.value, now);
    voice.gain.gain.linearRampToValueAtTime(0, now + FADE_OUT_S);
    voice.source.stop(now + FADE_OUT_S + 0.02);
    this.idle();
  }

  /** The audio engine, running, or null if it will not. */
  private async wake(): Promise<AudioContext | null> {
    if (this.idling != null) window.clearTimeout(this.idling);
    this.idling = null;
    try {
      const ctx = (this.ctx ??= new AudioContext());
      if (ctx.state !== "running") {
        await Promise.race([ctx.resume(), new Promise((done) => window.setTimeout(done, WAKE_MS))]);
      }
      if (ctx.state === "running") return ctx;
    } catch {
      /* no audio device */
    }
    this.idle();
    return null;
  }

  /** A running engine keeps an audio thread alive with nothing to play. */
  private idle() {
    if (this.idling != null) window.clearTimeout(this.idling);
    this.idling = window.setTimeout(() => {
      this.idling = null;
      if (!this.voice) void this.ctx?.suspend();
    }, IDLE_MS);
  }

  // ── Making it ───────────────────────────────────────────────────────────────

  private make(job: Job): Promise<Ready | null> {
    const key = `${job.id} ${job.use} ${job.soft}`;
    if (this.ready?.key !== key) this.ready = { key, made: mixed(job).catch(() => null) };
    return this.ready.made;
  }
}

async function mixed(job: Job): Promise<Ready | null> {
  const sound = alarmSound(job.id);
  const answer = await fetch(`/sounds/${alarmFile(sound)}.wav`);
  const recording = answer.ok ? readWav(await answer.arrayBuffer()) : null;
  if (!recording) return null;
  const mix = job.use === "ring"
    ? ringMix(recording, sound.loop, job.soft)
    : previewMix(recording, sound.loop, sound.turns);
  const buffer = new AudioBuffer({ length: mix.samples.length, sampleRate: mix.rate, numberOfChannels: 1 });
  const out = buffer.getChannelData(0);
  for (let i = 0; i < out.length; i++) out[i] = mix.samples[i] / 32768;
  return { mix: { ...mix, samples: new Int16Array(0) }, buffer };
}

export const AlarmPlayer = new AlarmPlayerStore();
