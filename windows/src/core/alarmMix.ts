// The alarm as one recording, made before it is played.
//
// The turns are laid over each other with their tails, the soft start and the
// last fade are already in it, and so is how loud it is at every moment, for
// the light to follow. Playing it is then one source started once: nothing has
// to be scheduled in time, and a busy moment cannot open a gap between two
// turns.
//
// The same arithmetic as AlarmMix.swift, checked against
// tests/fixtures/alarm-mix.tsv. Pure: samples in, samples out.

/** How long it rings by itself before it gives up, in seconds. */
export const RINGING_S = 60;
/** The soft start: from this share of the volume to all of it… */
export const SOFT_FROM = 0.18;
/** …over this many seconds. */
export const SOFT_OVER_S = 9;
/** The last seconds of a minute of ringing, going down to nothing. */
export const LAST_FADE_S = 1.5;
/** How often the loudness is noted, per second. */
export const LEVEL_RATE = 50;

export interface Recording {
  rate: number;
  /** Mono, 16 bit. */
  samples: Int16Array;
}

export interface Mix {
  rate: number;
  samples: Int16Array;
  /** 0…1, `LEVEL_RATE` times a second, already smoothed. */
  levels: number[];
}

export const secondsOf = (m: Mix): number => (m.rate > 0 ? m.samples.length / m.rate : 0);

/** How loud it is `t` seconds in, between two notes of it. */
export function levelAt(m: Mix, t: number): number {
  const { levels } = m;
  if (!(t >= 0) || !levels.length) return 0;
  const at = t * LEVEL_RATE;
  const i = Math.floor(at);
  if (i >= levels.length - 1) return i === levels.length - 1 ? levels[i] : 0;
  return levels[i] + (levels[i + 1] - levels[i]) * (at - i);
}

// ── The mix ───────────────────────────────────────────────────────────────────

/** A minute of `sound`, for when the time is up. */
export function ringMix(sound: Recording, loop: number, soft: boolean, seconds = RINGING_S): Mix {
  return mix(sound, loop, Math.ceil(seconds / Math.max(loop, 0.1)), seconds, soft, LAST_FADE_S);
}

/** A turn or two of it, for somebody choosing. */
export function previewMix(sound: Recording, loop: number, turns: number): Mix {
  const tail = Math.max(0, sound.samples.length / Math.max(sound.rate, 1) - loop);
  return mix(sound, loop, turns, loop * turns + tail, false, 0);
}

function mix(sound: Recording, loop: number, turns: number, seconds: number, soft: boolean, fade: number): Mix {
  const { rate, samples: from } = sound;
  const count = Math.round(seconds * rate);
  const step = Math.max(1, Math.round(loop * rate));
  const sum = new Float32Array(count);
  for (let turn = 0; turn < turns; turn++) {
    const start = turn * step;
    if (start >= count) break;
    const n = Math.min(from.length, count - start);
    for (let i = 0; i < n; i++) sum[start + i] += from[i];
  }

  const window = Math.max(1, Math.floor(rate / LEVEL_RATE));
  const ease = Math.min(1, 14 / LEVEL_RATE);
  const samples = new Int16Array(count);
  const levels: number[] = [];
  let smoothed = 0;
  for (let at = 0; at < count; at += window) {
    const end = Math.min(count, at + window);
    let power = 0;
    for (let i = at; i < end; i++) {
      const t = i / rate;
      let gain = soft ? softGain(t) : 1;
      if (fade > 0) gain *= Math.min(1, Math.max(0, (seconds - t) / fade));
      const v = Math.min(32767, Math.max(-32768, sum[i] * gain));
      power += (v / 32768) * (v / 32768);
      // Half away from zero, as Swift rounds.
      samples[i] = v < 0 ? -Math.round(-v) : Math.round(v);
    }
    const loud = Math.min(1, Math.sqrt(power / (end - at)) * 4.5);
    smoothed += (loud - smoothed) * ease;
    levels.push(smoothed);
  }
  return { rate, samples, levels };
}

export const softGain = (t: number): number =>
  SOFT_FROM + (1 - SOFT_FROM) * Math.min(1, Math.max(0, t / SOFT_OVER_S));

// ── Files ─────────────────────────────────────────────────────────────────────

/** The samples in a mono 16-bit WAV, or null for anything else. */
export function readWav(bytes: ArrayBuffer): Recording | null {
  const v = new DataView(bytes);
  const tag = (at: number) => String.fromCharCode(v.getUint8(at), v.getUint8(at + 1), v.getUint8(at + 2), v.getUint8(at + 3));
  if (v.byteLength <= 12 || tag(0) !== "RIFF" || tag(8) !== "WAVE") return null;
  let at = 12;
  let rate = 0;
  while (at + 8 <= v.byteLength) {
    const size = v.getUint32(at + 4, true);
    const body = at + 8;
    const name = tag(at);
    if (name === "fmt ") {
      if (body + 16 > v.byteLength || v.getUint16(body, true) !== 1 || v.getUint16(body + 2, true) !== 1
        || v.getUint16(body + 14, true) !== 16) return null;
      rate = v.getUint32(body + 4, true);
    } else if (name === "data") {
      if (rate <= 0) return null;
      const samples = new Int16Array(Math.floor(Math.min(size, v.byteLength - body) / 2));
      for (let i = 0; i < samples.length; i++) samples[i] = v.getInt16(body + 2 * i, true);
      return { rate, samples };
    }
    at = body + size + (size % 2);
  }
  return null;
}
