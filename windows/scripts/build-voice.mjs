// Builds the program that writes down voice messages (windows/voice) and puts
// it where the app and the installer pick it up: target/release/.
//
//   node scripts/build-voice.mjs              build, or stop with the reason
//   node scripts/build-voice.mjs --optional   warn instead of stopping
//   node scripts/build-voice.mjs --test       run its unit tests after building it
//   NOTCHY_VOICE=skip                         leave it out, on purpose
//
// It is built twice. The engine only runs at a useful speed with the AVX2
// instructions every PC since about 2015 has, and a build that uses them dies
// on the older ones. So `coucou-voice` has them and `coucou-voice-basic` does
// not, and the app picks by asking the processor (voice_text.rs).
//
// It takes a C++ compiler, CMake and libclang, which nothing else here needs.
// The result is kept in voice/target/built/ with a stamp of what went in, so
// only a change to the engine builds it again. CI caches that folder.

import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import {
  copyFileSync, existsSync, mkdirSync, readFileSync, readdirSync, statSync, writeFileSync,
} from "node:fs";
import { availableParallelism } from "node:os";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const crate = join(root, "voice");
const built = join(crate, "target", "built");
const release = join(root, "target", "release");
const exe = process.platform === "win32" ? ".exe" : "";
const optional = process.argv.includes("--optional");
const test = process.argv.includes("--test");

/** An engine that is really there. Under this it is a placeholder (build.rs). */
const REAL = 500_000;

const x64 = (on) => Object.fromEntries(
  ["AVX", "AVX2", "FMA", "F16C", "BMI2"].map((set) => [`GGML_${set}`, on ? "ON" : "OFF"]),
);
const variants = [
  { name: "coucou-voice", dir: "fast", env: process.arch === "x64" ? x64(true) : {} },
  { name: "coucou-voice-basic", dir: "base", env: x64(false) },
];
// There is only one kind of 64-bit ARM to build for.
if (process.arch !== "x64") variants.pop();

function files(dir) {
  return readdirSync(dir, { withFileTypes: true })
    .filter((entry) => !(dir === crate && (entry.name === "target" || entry.name === "samples")))
    .flatMap((entry) => (entry.isDirectory() ? files(join(dir, entry.name)) : [join(dir, entry.name)]))
    .sort();
}

/**
 * What Visual C++ needs said out loud. The Rust crate that drives CMake
 * replaces its "Release" flags with a set that has no /O2 in it, and an engine
 * built without that takes over a minute for ten seconds of speech. /MT puts
 * the C++ runtime inside: a clean PC does not have one to lend.
 */
const visualC = {
  RUSTFLAGS: "-C target-feature=+crt-static",
  CMAKE_C_FLAGS_RELEASE: "/MT /O2 /Ob2 /DNDEBUG",
  CMAKE_CXX_FLAGS_RELEASE: "/MT /O2 /Ob2 /DNDEBUG /EHsc /utf-8",
};

/** What the result depends on. Line endings are normalised: git may have written them its own way. */
function stamp() {
  const hash = createHash("sha256").update(`${process.platform} ${process.arch}\n`);
  for (const file of [...files(crate), fileURLToPath(import.meta.url)]) {
    hash.update(relative(root, file).replaceAll("\\", "/"));
    hash.update(readFileSync(file, "utf8").replaceAll("\r\n", "\n"));
  }
  return hash.digest("hex");
}

function isReal(file) {
  return existsSync(file) && statSync(file).size > REAL;
}

function cargo(what, { name, dir, env }, jobs) {
  return new Promise((done, fail) => {
    const child = spawn(
      "cargo",
      [what, "--release", "--locked", "--target-dir", join(crate, "target", dir)],
      {
        cwd: crate,
        stdio: ["ignore", "inherit", "inherit"],
        env: {
          ...process.env,
          // For any PC, not for the one it happens to be built on.
          GGML_NATIVE: "OFF",
          ...env,
          CARGO_BUILD_JOBS: String(jobs),
          CMAKE_BUILD_PARALLEL_LEVEL: String(jobs),
          ...(process.platform === "win32" ? visualC : {}),
        },
      },
    );
    child.on("error", fail);
    child.on("exit", (code) => {
      if (code !== 0) return fail(new Error(`${name}: cargo ${what} stopped with ${code}`));
      done();
    });
  });
}

async function build(variant, jobs) {
  await cargo("build", variant, jobs);
  copyFileSync(
    join(crate, "target", variant.dir, "release", `coucou-voice${exe}`),
    join(built, `${variant.name}${exe}`),
  );
}

async function main() {
  if (process.env.NOTCHY_VOICE === "skip") {
    console.warn("build-voice: left out (NOTCHY_VOICE=skip). Voice messages will play and not be written down.");
    return;
  }
  mkdirSync(built, { recursive: true });
  const wanted = stamp();
  const stampFile = join(built, "stamp");
  const fresh = existsSync(stampFile)
    && readFileSync(stampFile, "utf8") === wanted
    && variants.every(({ name }) => isReal(join(built, `${name}${exe}`)));
  if (!fresh) {
    const jobs = Math.max(1, Math.ceil(availableParallelism() / variants.length));
    await Promise.all(variants.map((variant) => build(variant, jobs)));
    // Before the stamp: an engine that fails its tests is not one to keep.
    if (test) await cargo("test", variants[0], availableParallelism());
    writeFileSync(stampFile, wanted);
  }

  mkdirSync(release, { recursive: true });
  for (const name of ["coucou-voice", "coucou-voice-basic"]) {
    const from = [name, "coucou-voice"].map((n) => join(built, `${n}${exe}`)).find(isReal);
    if (!from) throw new Error(`${name} came out empty`);
    const to = join(release, `${name}${exe}`);
    // Untouched when it is the same, so nothing after this is rebuilt for it.
    if (!existsSync(to) || !readFileSync(to).equals(readFileSync(from))) copyFileSync(from, to);
  }
  console.log(`build-voice: ${fresh ? "up to date" : "built"} for ${process.platform} ${process.arch}`);
}

main().catch((why) => {
  console.error(`build-voice: ${why.message}`);
  console.error(
    "build-voice: it needs Rust, a C++ compiler, CMake and libclang (windows/README.md).\n"
    + "build-voice: NOTCHY_VOICE=skip builds the app without it.",
  );
  process.exit(optional ? 0 : 1);
});
