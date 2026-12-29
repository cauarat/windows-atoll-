// How fast a received voice message can be heard — the speeds of `VoiceNote` in
// ReplyAttachment.swift, held to the same answers by
// scripts/test-voice-speed.sh.

/** In the order a click goes through them: WhatsApp's three, and round again. */
export const VOICE_SPEEDS: readonly number[] = [1, 1.5, 2];

export function speedAfter(speed: number): number {
  const at = VOICE_SPEEDS.indexOf(speed);
  return at < 0 ? VOICE_SPEEDS[0] : VOICE_SPEEDS[(at + 1) % VOICE_SPEEDS.length];
}

/**
 * The one kept from last time. Anything that is not one of the three is the
 * first: a clip must never play at a speed the button cannot say.
 */
export function savedSpeed(saved: string | null): number {
  const speed = saved === null ? NaN : Number(saved);
  return VOICE_SPEEDS.includes(speed) ? speed : VOICE_SPEEDS[0];
}

/** `1x`, `1.5x`, `2x` — with a point in every language, as WhatsApp's own button is read. */
export function speedLabel(speed: number): string {
  return `${speed}x`;
}
