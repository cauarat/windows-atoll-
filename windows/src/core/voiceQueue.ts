// Starts a transcript for every voice message that has no words yet, and puts
// it on the message when it is done — the twin of `VoiceTranscripts` in
// VoiceTranscriber.swift.
//
// It starts whatever the service says it will do itself: Ato's own takes
// anything from seconds to never, this one a moment, and Ato's words replace
// it when they come (`mergeAudio`). One at a time, the newest first — the
// newest is the one on the card.
//
// Every message that goes in comes out saying something: the words, that there
// are none, or that it could not be done, with a button to try again. That is
// what scripts/test-voice-transcript.sh holds it to, and why the page, the
// services and the engine are handed in rather than reached for.

import type { AtoAudio, MessageSource } from "./bridge";
import { needsWriting, retryDelay, transcriptLine } from "./voiceTranscript";

/** As much of an inbox message as this needs. */
export interface Voiced {
  id: string;
  source: MessageSource;
  audio?: AtoAudio | null;
}

/** What came of listening to a voice message — `voice_text::Heard` in Rust. */
export type Heard =
  | { kind: "words"; text: string }
  | { kind: "noSpeech" }
  /** It went wrong this time, and may well not the next. */
  | { kind: "failed" }
  /** This machine cannot do it at all, so trying again on its own is no use. */
  | { kind: "unavailable" };

/** Everything outside: the inbox, the audio with the engine, and the clock. */
export interface Road {
  find(id: string): Voiced | null | undefined;
  /** Puts what is known now on the message, and shows it. */
  put(id: string, audio: AtoAudio): void;
  listen(source: MessageSource, audio: AtoAudio): Promise<Heard>;
  later(seconds: number, then: () => void): void;
}

interface Job {
  message: string;
  source: MessageSource;
  attachment: string;
  attempt: number;
}

export class VoiceQueue {
  /** Attachments already taken on, so a change to a message does not start
   *  its transcript over. */
  private readonly taken = new Set<string>();
  private readonly queue: Job[] = [];
  private working = false;
  private readonly road: Road;

  constructor(road: Road) {
    this.road = road;
  }

  /** Called for every message that arrives or changes. */
  consider(message: Voiced): void {
    const audio = message.audio;
    if (!audio || !needsWriting(audio.transcriptStatus) || this.taken.has(audio.attachmentId)) return;
    this.taken.add(audio.attachmentId);
    const job = { message: message.id, source: message.source, attachment: audio.attachmentId, attempt: 0 };
    this.put(job, "pending", null);
    this.enqueue(job);
  }

  /** The button on the card: starts over, with its automatic attempts too. */
  retry(message: Voiced): void {
    const audio = message.audio;
    if (!audio || transcriptLine(audio.transcriptStatus) !== "retry") return;
    this.taken.delete(audio.attachmentId);
    this.consider(message);
  }

  private enqueue(job: Job): void {
    this.queue.push(job);
    if (this.working) return;
    this.working = true;
    void this.work();
  }

  private async work(): Promise<void> {
    try {
      for (let next = this.queue.pop(); next; next = this.queue.pop()) await this.write(next);
    } finally {
      this.working = false;
    }
  }

  private async write(job: Job): Promise<void> {
    // Gone from the inbox, or the service answered while this one waited.
    const audio = this.road.find(job.message)?.audio;
    if (!audio || audio.attachmentId !== job.attachment || !needsWriting(audio.transcriptStatus)) return;

    let heard: Heard;
    try {
      heard = await this.road.listen(job.source, audio);
    } catch (error) {
      console.error("[coucou] a voice message was not written down", error);
      heard = { kind: "failed" };
    }

    if (heard.kind === "words" && heard.text.trim() !== "") {
      this.put(job, "ready", heard.text.trim());
    } else if (heard.kind === "words" || heard.kind === "noSpeech") {
      this.put(job, "noSpeech", null);
    } else {
      const delay = heard.kind === "failed" ? retryDelay(job.attempt) : null;
      if (delay == null) this.put(job, "failed", null);
      else this.road.later(delay, () => this.enqueue({ ...job, attempt: job.attempt + 1 }));
    }
  }

  private put(job: Job, status: AtoAudio["transcriptStatus"], transcript: string | null): void {
    const audio = this.road.find(job.message)?.audio;
    // The service may have answered on its own meanwhile: its words win.
    if (!audio || audio.attachmentId !== job.attachment || audio.transcriptStatus === "ready") return;
    this.road.put(job.message, { ...audio, transcriptStatus: status, transcript });
  }
}
