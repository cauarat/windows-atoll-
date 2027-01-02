// Proves that the engine build-voice.mjs made writes down speech, on the
// machine it runs on: both builds of it, with the models the app downloads.
//
//   node scripts/check-voice.mjs
//
// It says out loud when it could not download the models and checked nothing:
// that is the network's failure and not the engine's, so it does not fail.

import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const voice = join(root, "voice");
const models = JSON.parse(readFileSync(join(voice, "models.json"), "utf8"));
const modelDir = join(voice, "target", "models");
const exe = process.platform === "win32" ? ".exe" : "";

/**
 * How long eleven seconds of speech may take, on the slowest machine CI has.
 * An engine the compiler was not told to optimise still gets every word
 * right, six times slower than it is spoken: only the clock gives it away.
 *
 * The first one is what catches that, for both: they are built with the same
 * flags. The basic one takes ten times as long as it on any machine, 50 s on
 * most of CI's and 99 s on the slowest seen before it listened for the
 * language too, which is about as much again. Its limit only has to stay
 * inside the five minutes the app waits (`patience` in voice_text.rs).
 */
const PATIENCE = { "coucou-voice": 40, "coucou-voice-basic": 240 };
/** When an engine is stuck, and is stopped so that the check can say so. */
const STUCK = 280_000;

let failed = 0;
function check(what, ok, detail = "") {
  console.log(`  ${ok ? "ok  " : "FAIL"} ${what}${detail ? ` (${detail})` : ""}`);
  if (!ok) failed += 1;
}

const sha = (bytes) => createHash("sha256").update(bytes).digest("hex");

async function model({ file, url, bytes, sha256 }) {
  const path = join(modelDir, file);
  if (existsSync(path) && sha(readFileSync(path)) === sha256) return path;
  const response = await fetch(url, { signal: AbortSignal.timeout(240_000) });
  if (!response.ok) throw new Error(`${file}: the server answered ${response.status}`);
  const body = Buffer.from(await response.arrayBuffer());
  // The app refuses anything else too, so a wrong file here is a real failure.
  check(`${file} is the file the app expects`, body.length === bytes && sha(body) === sha256, `${body.length} bytes`);
  mkdirSync(modelDir, { recursive: true });
  writeFileSync(path, body);
  return path;
}

/** The samples of a WAV file, without its header. */
function samples(path) {
  const wav = readFileSync(path);
  for (let at = 12; at + 8 <= wav.length;) {
    const size = wav.readUInt32LE(at + 4);
    if (wav.toString("latin1", at, at + 4) === "data") return wav.subarray(at + 8, at + 8 + size);
    at += 8 + size + (size % 2);
  }
  throw new Error(`${path} has no audio`);
}

const jfk = samples(join(voice, "samples", "jfk.wav"));
const silence = Buffer.alloc(16_000 * 2 * 5);
const hiss = Buffer.alloc(16_000 * 2 * 5);
for (let i = 0, seed = 1; i < hiss.length; i += 2) {
  seed = (seed * 48_271) % 2_147_483_647;
  hiss.writeInt16LE((seed % 2_000) - 1_000, i);
}

let speech;
let detector;
try {
  [speech, detector] = await Promise.all([model(models.speech), model(models.detector)]);
} catch (why) {
  const lead = process.env.GITHUB_ACTIONS ? "::warning::" : "";
  console.log(`${lead}check-voice: the models could not be downloaded, nothing was checked: ${why.message}`);
  process.exit(failed ? 1 : 0);
}

for (const name of ["coucou-voice", "coucou-voice-basic"]) {
  const path = join(root, "target", "release", `${name}${exe}`);
  console.log(name);
  const hear = (audio, lang) => {
    const began = Date.now();
    const run = spawnSync(path, ["--model", speech, "--vad", detector, "--lang", lang], {
      input: audio, encoding: "utf8", timeout: STUCK, windowsHide: true,
    });
    const seconds = (Date.now() - began) / 1000;
    const took = `${seconds.toFixed(1)} s`;
    if (run.status !== 0) return { kind: `stopped: ${run.signal ?? run.status} ${run.error ?? run.stderr}`, seconds, took };
    return { ...JSON.parse(run.stdout), seconds, took };
  };
  // Told to expect Portuguese, it still writes what is said, in English.
  const said = hear(jfk, "pt");
  const text = (said.text ?? "").toLowerCase().replace(/[^a-z ]/g, "");
  check("writes down the speech", text.includes("ask not what your country can do for you"), `${said.kind}, ${said.took}`);
  check("and says what language it is in", said.lang === "en", said.lang ?? "nothing");
  check("and before anybody gives up waiting", said.seconds < PATIENCE[name], `${said.took} of ${PATIENCE[name]} s at most`);
  const nothing = hear(silence, "pt");
  check("silence has no words", nothing.kind === "noSpeech", `${nothing.kind}, ${nothing.took}`);
  const noise = hear(hiss, "pt");
  check("noise has no words", noise.kind === "noSpeech", `${noise.kind}, ${noise.took}`);
  if (process.platform === "linux") {
    // Only what every desktop with a webview has.
    const asks = spawnSync("ldd", [path], { encoding: "utf8" }).stdout ?? "";
    const odd = asks.split("\n").map((line) => line.trim().split(" ")[0])
      .filter((lib) => lib && !/^(linux-vdso|lib(stdc\+\+|gcc_s|m|c|dl|pthread|rt)\.so|\/lib)/.test(lib));
    check("asks for no library of its own", asks.includes("libc.so") && odd.length === 0, odd.join(", "));
  }
  if (process.platform === "win32") {
    // A clean PC has neither: the program would not even start there.
    const asks = readFileSync(path).toString("latin1").match(/(MSVCP|VCRUNTIME)\d+[\w]*\.dll/gi) ?? [];
    check("runs without the Visual C++ package", asks.length === 0, asks.join(", "));
  }
}

console.log(failed ? `check-voice: ${failed} failed` : "check-voice: all good");
process.exit(failed ? 1 : 0);
