// What stands under the player of a voice message, and what may change it —
// the twin of `InboxAudio` in InboxAudio.swift, held to the same answers by
// scripts/test-voice-transcript.sh.
//
// The rule it exists for: a voice message always has something to read under
// it. Its own file with nothing from the page in it, so that test can load it.

import type { AtoAudio } from "./bridge";

export type TranscriptStatus = AtoAudio["transcriptStatus"];

/**
 * The words, that they are coming, that nobody speaks, or a way to ask again.
 * A closed list on purpose, with no member for nothing — `InboxAudio.Line`.
 */
export type TranscriptLine = "words" | "writing" | "noSpeech" | "retry";

export function transcriptLine(status: TranscriptStatus): TranscriptLine {
  switch (status) {
    case "ready": return "words";
    case "noSpeech": return "noSpeech";
    case "failed": return "retry";
    default: return "writing";
  }
}

/**
 * Whether there is still something to write out here. Everything a service
 * can say short of the words themselves is a yes: off, failed, skipped, or
 * still on its way.
 */
export function needsWriting(status: TranscriptStatus): boolean {
  return status !== "ready" && status !== "noSpeech";
}

/**
 * This voice message after the service said something new about it.
 *
 * The service's words always win — they are what the rest of the team reads.
 * Anything short of words never takes away what is already here: an Ato that
 * failed, or says "pending" a minute late, does not blank a transcript this
 * machine wrote. `InboxAudio.refreshed(from:)`.
 */
export function mergeAudio(mine: AtoAudio | null | undefined, service: AtoAudio): AtoAudio {
  if (!mine) return service;
  const merged = { ...service, durationSeconds: service.durationSeconds ?? mine.durationSeconds };
  if (service.transcriptStatus !== "ready") {
    merged.transcriptStatus = mine.transcriptStatus;
    merged.transcript = mine.transcript;
  }
  return merged;
}

/**
 * What the list, the pill and the card's copy say for a voice message: what
 * was said once there is a transcript, `untold` until then — already in the
 * user's language, from whoever draws it. `VoiceTranscripts.cardBody`.
 */
export const cardBody = (audio: AtoAudio, untold: string): string => audio.transcript ?? untold;

/**
 * How many seconds to wait before listening again after attempt number
 * `attempt` (from 0) went wrong, or null when it is time to say so and leave
 * it to the button. `InboxAudio.retryDelay(after:)`.
 */
export function retryDelay(attempt: number): number | null {
  return [5, 30][attempt] ?? null;
}
