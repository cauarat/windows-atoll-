// What was said in a received voice message, written down on this machine —
// the page's half of `VoiceTranscriber` on the Mac.
//
// The webview decodes the clip, whatever the phone recorded it in, the same
// way it plays it; Rust hands the plain sound to the engine beside the app
// (voice_text.rs). Nothing here leaves the computer. When it runs, how often
// it is tried again and what the card says meanwhile is core/voiceQueue.ts.

import { Bridge, type AtoAudio, type MessageSource } from "../core/bridge";
import { State } from "../core/state";
import { language, t } from "../core/i18n";
import { VoiceQueue, type Heard, type Voiced } from "../core/voiceQueue";
import { fetchClip } from "./voicePlayer";
import { sayOnPill } from "./messagePill";

/** What the engine listens to: one channel, 16,000 times a second. */
const RATE = 16_000;
/** A clip the webview neither decodes nor refuses must not hold the rest up. */
const DECODE_LIMIT_MS = 120_000;

/** What a voice message is called while its words are not known. */
export const untold = (): string => `🎤 ${t("Voice message")}`;

/** The clip as the engine wants it: 16-bit sound, one channel, no header. */
export async function plainSound(clip: ArrayBuffer): Promise<Uint8Array> {
  const decoding = new OfflineAudioContext(1, 1, RATE).decodeAudioData(clip);
  const sound = await Promise.race([
    decoding,
    new Promise<never>((_, reject) =>
      window.setTimeout(() => reject(new Error("the clip took too long to decode")), DECODE_LIMIT_MS)),
  ]);
  const channels = Array.from({ length: sound.numberOfChannels }, (_, i) => sound.getChannelData(i));
  const samples = new Int16Array(sound.length);
  for (let i = 0; i < samples.length; i++) {
    let sum = 0;
    for (const channel of channels) sum += channel[i];
    samples[i] = Math.max(-1, Math.min(1, sum / channels.length)) * 32_767;
  }
  return new Uint8Array(samples.buffer);
}

async function listen(source: MessageSource, audio: AtoAudio): Promise<Heard> {
  const clip = await fetchClip(audio.storageFileId, source);
  return Bridge.writeDownVoice(await plainSound(clip), language());
}

const queue = new VoiceQueue({
  find: (id) => State.messages.find((m) => m.id === id),
  put: (id, audio) => {
    const before = State.messages.find((m) => m.id === id)?.body;
    const message = State.setMessageAudio(id, audio, untold());
    if (message) sayOnPill(message, before);
  },
  listen,
  later: (seconds, then) => void window.setTimeout(then, seconds * 1000),
});

/** For every message that arrives or changes; does nothing for one without a voice. */
export const consider = (message: Voiced): void => queue.consider(message);
/** "Try again", under the player. */
export const retry = (message: Voiced): void => queue.retry(message);
