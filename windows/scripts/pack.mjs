// Copies the packages Tauri buries in target/release/bundle/ into
// windows/release/, with the names they ship under. Used by `npm run pack` and
// by the release workflows, so both produce exactly the same file names.

import {
  readFileSync, mkdirSync, copyFileSync, readdirSync, statSync, existsSync,
} from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const bundleRoot = join(root, "target", "release", "bundle");
const outDir = join(root, "release");

const { version } = JSON.parse(readFileSync(join(root, "src-tauri", "tauri.conf.json"), "utf8"));

// What each platform ships: where Tauri puts it, how to recognise it, and the
// names it is published under (the rolling name, when there is one, always
// points at the latest release).
const arch = process.arch === "arm64" ? "aarch64" : "x86_64";
const debArch = process.arch === "arm64" ? "arm64" : "amd64";
const PACKAGES = {
  win32: [
    {
      dir: "nsis",
      suffix: "-setup.exe",
      names: [`Notchy-Windows-${version}-setup.exe`, "Notchy-Windows-setup.exe"],
    },
  ],
  linux: [
    {
      dir: "appimage",
      suffix: ".AppImage",
      names: [`Notchy-Linux-${version}-${arch}.AppImage`, `Notchy-Linux-${arch}.AppImage`],
    },
    { dir: "deb", suffix: ".deb", names: [`Notchy-Linux-${version}-${debArch}.deb`] },
    { dir: "rpm", suffix: ".rpm", names: [`Notchy-Linux-${version}-${arch}.rpm`] },
  ],
};

const packages = PACKAGES[process.platform];
if (!packages) {
  console.error(`Nothing to pack on ${process.platform}.`);
  process.exit(1);
}

// A package without the voice engine still builds and still starts: the app
// takes the empty files build.rs left for it and quietly stops writing down
// voice messages. So it is refused here, before anybody downloads one.
const exe = process.platform === "win32" ? ".exe" : "";
for (const name of ["coucou-voice", "coucou-voice-basic"]) {
  const engine = join(root, "target", "release", `${name}${exe}`);
  if (existsSync(engine) && statSync(engine).size > 500_000) continue;
  if (process.env.NOTCHY_VOICE === "skip") {
    console.warn(`Packed without ${name}${exe}: voice messages will play and not be written down.`);
    continue;
  }
  console.error(`${engine} is missing or empty — run \`node scripts/build-voice.mjs\` first.`);
  process.exit(1);
}

/** The newest file in `dir` ending with `suffix`, in case an older build is still lying around. */
function newest(dir, suffix) {
  let files = [];
  try {
    files = readdirSync(dir).filter((f) => f.endsWith(suffix));
  } catch {
    return null;
  }
  if (files.length === 0) return null;
  return files
    .map((f) => join(dir, f))
    .sort((a, b) => statSync(b).mtimeMs - statSync(a).mtimeMs)[0];
}

mkdirSync(outDir, { recursive: true });
const written = [];
for (const { dir, suffix, names } of packages) {
  const built = newest(join(bundleRoot, dir), suffix);
  if (!built) {
    console.error(`No *${suffix} in ${join(bundleRoot, dir)} — run \`npm run tauri build\` first.`);
    process.exit(1);
  }
  for (const name of names) {
    const dest = join(outDir, name);
    copyFileSync(built, dest);
    written.push(dest);
    // createUpdaterArtifacts leaves a detached signature beside the package it
    // signed. It has to travel under the package's own shipping name, because
    // that pairing is the whole of what the updater verifies. Only the formats
    // the updater can install get one — a .deb or .rpm never does — so a
    // missing .sig here is normal rather than a failure.
    if (existsSync(`${built}.sig`)) {
      copyFileSync(`${built}.sig`, `${dest}.sig`);
      written.push(`${dest}.sig`);
    }
  }
}

console.log("\n  Packages ready\n");
for (const f of written) {
  const mb = (statSync(f).size / 1024 / 1024).toFixed(2);
  console.log(`  ${f}  (${mb} MB)`);
}
console.log();
