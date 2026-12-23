// A voice message always ends up with something to read under its player, on
// Windows and Linux — whatever the service, the engine or the network does.
//
// Drives the real queue (core/voiceQueue.ts) over the real inbox
// (core/state.ts), with only the audio, the engine and the clock made up.
//
// Run by scripts/test-voice-transcript.sh.

import { VoiceQueue, type Heard } from "../windows/src/core/voiceQueue.ts";
import { State } from "../windows/src/core/state.ts";
import { transcriptLine } from "../windows/src/core/voiceTranscript.ts";
import type { AtoAudio, MessageEvent } from "../windows/src/core/bridge.ts";

let failures = 0;
const check = (ok: boolean, what: string) => {
  console.log(`  ${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failures++;
};
const settle = () => new Promise((done) => setTimeout(done, 0));

type Answer = Heard | Error | Promise<Heard>;

/** An inbox with nothing in it, and an engine that answers from a list. */
function start(answers: Record<string, Answer[]>) {
  State.messages = [];
  const heard: string[] = [];
  const clock: { seconds: number; then: () => void }[] = [];
  const queue = new VoiceQueue({
    find: (id) => State.messages.find((m) => m.id === id),
    put: (id, audio) => void State.setMessageAudio(id, audio),
    listen: async (_, audio) => {
      heard.push(audio.attachmentId);
      const answer = answers[audio.attachmentId]?.shift();
      if (answer === undefined) throw new Error("nothing left to answer");
      if (answer instanceof Error) throw answer;
      return answer;
    },
    later: (seconds, then) => void clock.push({ seconds, then }),
  });
  const arrive = (id: string, status: AtoAudio["transcriptStatus"] = "none", transcript: string | null = null) => {
    State.ingestMessage({
      id, source: "ato", kind: "directMessage", sender: "Marina Costa", channel: "Financeiro",
      body: transcript ?? "[anexo] audio.mp3", timestampMs: Date.now(), conversationId: "c1", link: null,
      audio: note(id, status, transcript),
    } as MessageEvent);
    queue.consider(message(id));
  };
  return { queue, heard, clock, arrive };
}

const note = (id: string, status: AtoAudio["transcriptStatus"], transcript: string | null = null): AtoAudio => ({
  attachmentId: `a-${id}`, storageFileId: `s-${id}`, fileName: "audio.mp3", contentType: "audio/mpeg",
  durationSeconds: 8, transcriptStatus: status, transcript,
});
const message = (id: string) => State.messages.find((m) => m.id === id)!;
/** What the card says under the player. */
const says = (id: string) => {
  const audio = message(id).audio;
  if (!audio) return "NO PLAYER";
  const line = transcriptLine(audio.transcriptStatus);
  return line === "words" ? audio.transcript : line;
};

console.log("\nEvery voice message is written down");

for (const status of ["none", "pending", "failed", "skipped"] as const) {
  const { arrive, heard } = start({ "a-1": [{ kind: "words", text: " Oi, bom dia. " }] });
  arrive("1", status);
  check(says("1") === "writing", `the service says ${status}: the card says it is being written`);
  await settle();
  check(says("1") === "Oi, bom dia." && message("1").body === "Oi, bom dia.", "and then what was said");
  check(heard.length === 1, "listened to once");
}
{
  const { arrive, heard } = start({});
  arrive("1", "ready", "Do Ato");
  await settle();
  check(says("1") === "Do Ato" && heard.length === 0, "the service's own words are used as they are");
}
{
  const { arrive } = start({ "a-1": [{ kind: "noSpeech" }], "a-2": [{ kind: "words", text: "  " }] });
  arrive("1");
  arrive("2");
  await settle();
  check(says("1") === "noSpeech" && says("2") === "noSpeech", "nobody speaks: it says so, not a blank");
}

console.log("\nWhen it goes wrong");
{
  const { arrive, clock, queue, heard } = start({
    "a-1": [new Error("offline"), { kind: "failed" }, { kind: "failed" }, { kind: "words", text: "Voltei" }],
  });
  arrive("1");
  await settle();
  check(says("1") === "writing" && clock[0]?.seconds === 5, "first time: tried again in 5 seconds");
  clock.shift()!.then();
  await settle();
  check(says("1") === "writing" && clock[0]?.seconds === 30, "second time: in 30");
  clock.shift()!.then();
  await settle();
  check(says("1") === "retry" && clock.length === 0, "third time: the card offers to try again");
  queue.consider(message("1"));
  await settle();
  check(says("1") === "retry" && heard.length === 3, "a change to the message does not start it over");
  queue.retry(message("1"));
  check(says("1") === "writing", "the button: being written again");
  await settle();
  check(says("1") === "Voltei", "and it is");
}
{
  const { arrive, clock } = start({ "a-1": [{ kind: "unavailable" }], "a-2": [{ kind: "words", text: "Segunda" }] });
  arrive("1");
  await settle();
  check(says("1") === "retry" && clock.length === 0, "a machine that cannot says so at once");
  arrive("2");
  await settle();
  check(says("2") === "Segunda", "and the next message is still listened to");
}

console.log("\nOne at a time, the newest first");
{
  let finish: (heard: Heard) => void = () => {};
  const slow = new Promise<Heard>((done) => { finish = done; });
  const words = (text: string): Heard[] => [{ kind: "words", text }];
  const { arrive, heard } = start({ "a-1": [slow], "a-2": words("dois"), "a-3": words("três") });
  arrive("1");
  arrive("2");
  arrive("3");
  await settle();
  check(heard.join() === "a-1", "the others wait");
  finish({ kind: "words", text: "um" });
  await settle();
  check(heard.join() === "a-1,a-3,a-2", "then the newest goes first");
  check(["1", "2", "3"].map(says).join() === "um,dois,três", "each with its own words");
}

console.log("\nThe service answers late");
{
  let finish: (heard: Heard) => void = () => {};
  const { arrive } = start({ "a-1": [new Promise<Heard>((done) => { finish = done; })] });
  arrive("1", "pending");
  State.updateMessage({ id: "1", body: "Do Ato", audio: note("1", "ready", "Do Ato") });
  finish({ kind: "words", text: "Daqui" });
  await settle();
  check(says("1") === "Do Ato" && message("1").body === "Do Ato", "its words win over this machine's");
}
{
  const { arrive } = start({ "a-1": [{ kind: "words", text: "Daqui" }] });
  arrive("1", "pending");
  await settle();
  for (const status of ["none", "pending", "failed", "skipped"] as const) {
    State.updateMessage({ id: "1", body: "🎤", audio: note("1", status) });
    check(says("1") === "Daqui" && message("1").body === "Daqui", `"${status}" does not blank what is written`);
  }
  State.updateMessage({ id: "1", body: "[anexo] audio.mp3", audio: null });
  check(says("1") === "Daqui" && message("1").body === "Daqui", "an update without the audio keeps the player");
}
{
  State.messages = [];
  const { arrive, queue } = start({ "a-1": [{ kind: "words", text: "Chegou" }] });
  State.ingestMessage({
    id: "1", source: "ato", kind: "directMessage", sender: "Marina Costa", channel: null,
    body: "[anexo] audio.mp3", timestampMs: Date.now(), conversationId: "c1", link: null,
  } as MessageEvent);
  queue.consider(message("1"));
  void arrive;
  State.updateMessage({ id: "1", body: "🎤", audio: note("1", "none") });
  queue.consider(message("1"));
  await settle();
  check(says("1") === "Chegou", "audio that arrives after its message gets its player and its words");
}
{
  let finish: (heard: Heard) => void = () => {};
  const { arrive, heard } = start({
    "a-1": [new Promise<Heard>((done) => { finish = done; })], "a-2": [{ kind: "words", text: "x" }],
  });
  arrive("1");
  arrive("2");
  State.messages = State.messages.filter((m) => m.id !== "2");
  finish({ kind: "words", text: "um" });
  await settle();
  check(heard.join() === "a-1" && says("1") === "um", "one gone from the inbox is not listened to");
}

console.log("");
if (failures === 0) console.log("All good.");
else { console.log(`${failures} failed.`); process.exit(1); }
