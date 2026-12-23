# CI and releases

Every change goes through one workflow, **CI** (`.github/workflows/ci.yml`), on
its pull request and again on `notchy` once merged. Its last job, **CI result**,
passes only if every other job passed or had nothing to check. That is the one
check to require in branch protection, and the one auto-merge can wait on.

Releases are separate: each platform has a workflow that runs on its own tag,
and three of them reuse the exact build definitions CI runs.

```mermaid
flowchart LR
  subgraph CI["ci.yml — every pull request, every push to notchy"]
    changes[Changes] --> mt[Mac tests]
    changes --> mb[Mac build]
    changes --> win[Windows]
    changes --> lin[Linux]
    changes --> and[Android]
    changes --> iph[iPhone]
    lint[Lint]
    mt & mb & win & lin & and & iph & lint --> ok[CI result]
  end
  lin -. uses .-> lb[linux-build.yml]
  and -. uses .-> ab[android-build.yml]
  iph -. uses .-> ib[ios-build.yml]
  subgraph Releases["one tag each"]
    lt[linux.yml · linux-v*] -. uses .-> lb
    at[android.yml · android-v*] -. uses .-> ab
    it[ios.yml · ios-v*] -. uses .-> ib
    wt[windows.yml · windows-v*]
    mr[macos-release.yml · mac-v*]
    rv[release.yml · v*]
  end
```

## The workflows

| File | Runs on | Does |
|---|---|---|
| `ci.yml` | pull requests, pushes to `notchy` | everything below, skipping what a change cannot affect |
| `linux-build.yml` | called by `ci.yml` and `linux.yml` | Rust tests, front end, AppImage/.deb/.rpm |
| `android-build.yml` | called by `ci.yml` and `android.yml` | unit tests, debug build, lint (and the release APK) |
| `ios-build.yml` | called by `ci.yml` and `ios.yml` | simulator build (and the unsigned .ipa) |
| `windows.yml` | `windows-v*` tags, by hand | installer + portable zip, published |
| `linux.yml` | `linux-v*` tags, by hand | publishes; by hand it also smoke-starts the AppImage on Xvfb |
| `macos-release.yml` | `mac-v*` tags, by hand | universal .dmg, verified, published |
| `android.yml`, `ios.yml` | `android-v*`, `ios-v*` tags, by hand | publish the APK, the .ipa |
| `release.yml` | `v*` tags | build check of a notarized release made with `scripts/release.sh` |
| `windows-smoke.yml`, `windows-idle.yml` | by hand, or a `[smoke]`/`[idle]` push to `claude/smoke-scratch`/`claude/idle-scratch` | drive the Windows app on a runner; measure it at rest |

"By hand" is `gh workflow run <name> --ref <branch>`: the release workflows
build exactly what a tag would and publish nothing. That is how a change to a
release workflow is tried before a release depends on it — CI can only lint
them.

## What runs for which change

`scripts/ci/changes.sh` reads the diff (a pull request's merge commit against
its base, or a push against the commit before it) and files every path under
the areas it can affect: `mac`, `mac_tests`, `tauri`, `android`, `iphone`.
A job whose area did not change is skipped — and a skipped job passes.

- Words only (`docs/`, root `*.md` but `CHANGELOG.md`, captures, licences): nothing but Lint runs.
- Anything else runs **Mac tests**: the suites read Swift, TypeScript, fixtures and generated tables alike.
- Each platform also runs for the files it reads from outside its folder, which
  `changes.sh` lists once, with the reason: `shared/` and `tests/fixtures/` for
  the Rust, the sounds for Vite, the Swift sources the Android tests open, what
  `ios/project.yml` compiles. `scripts/test-ci-changes.sh` finds those inputs in
  the code (`include_str!`, the Vite config, `ios/project.yml`, the Android
  tests) and fails when one is missing from the list.
- A path no rule knows runs everything, and so does a change to the CI itself.

The run's summary page says what ran and which path made it run. To ask
before pushing: `bash scripts/ci/changes.sh --files <path>...`.

## Tests

`bash scripts/run-tests.sh` runs every `scripts/test-*.sh`, side by side, and
always all of them, then prints the output of the ones that failed. A new suite
is a new `scripts/test-*.sh`; nothing to register. `-j 1` runs them one at a
time, `run-tests.sh island mochi` only those whose name holds a word, and
`TEST_TIMEOUT` (600 s) stops one that hangs. On CI the logs are kept as the
`test-logs` artifact when something fails.

## Caches

| Cache | Written by | Read by |
|---|---|---|
| Rust, Windows (`Swatinem/rust-cache`, key `windows`) | CI on `notchy` | every pull request; `windows.yml` |
| Rust, Linux (key `linux`, CI profile) | CI on `notchy` | every pull request |
| Gradle (`setup-gradle`) | CI on `notchy` (the default branch) | every pull request |
| Voice engine, one per system (`.github/actions/voice`) | every run that built it | every run of the same ref, and `notchy`'s for all |
| Speech models, 190 MB (same action) | CI on `notchy` | every pull request |
| npm (`setup-node`) | every run | every run of the same ref, and `notchy`'s for all |

Only `notchy` writes the big ones. A cache saved by a pull request can be read
by that pull request alone, so saving one per pull request filled the
repository's 10 GB with copies of the same 1.7 GB while every new pull request
still compiled all 814 crates. The keys include the compiler and Cargo.lock;
a tag build uses its own optimiser settings and starts cold.

The voice engine (`windows/voice`) is C++ that takes minutes to build and comes
out at a few MB, so a pull request that changes it keeps its own. Its key is its
sources; `scripts/check-voice.mjs` then has it write down a recording on each
system, and on Linux once more from inside the .deb and the AppImage. A release
never takes it from a cache: `npm run pack` builds it.

CI builds the Linux release profile without LTO and with 16 codegen units: a
check, not something anyone runs. Tags and dry runs build with Cargo.toml's
profile, as before.

## Secrets and permissions

- Every workflow starts from `contents: read`. Only the publishing jobs write,
  and they run no build code.
- Checkouts keep no credentials (`persist-credentials: false`) wherever npm,
  cargo, Gradle or Xcode run.
- The signing keys (`TAURI_SIGNING_PRIVATE_KEY…`, `NOTCHY_KEYSTORE_*`,
  `NOTCHY_SIGNING_P12…`) are passed only by the release workflows. CI signs
  with a throwaway, as a pull request from a fork always had to:
  `scripts/test-signing.sh` makes its own certificate, in a keychain set up
  the way `macos-release.yml` sets up the real one.
- Third-party actions are pinned to a commit (`Swatinem/rust-cache`,
  `gradle/actions`); GitHub's own to a major version.
- `gradle/actions` stays on v5: v6 moved its caching into a proprietary
  component, and upgrading means accepting its terms of use.

## Pinned tools

| Tool | Where | Bump by |
|---|---|---|
| XcodeGen 2.48.0 | `scripts/ci/install-xcodegen.sh` | VERSION and SHA256 together (the release asset's digest) |
| actionlint 1.7.12 | `scripts/ci/actionlint.sh` | VERSION and the three digests |
| Runner images | `macos-26`, `windows-2025`, `ubuntu-24.04`, `ubuntu-22.04` (Linux build: oldest glibc) | a commit of its own, watching the build |
| Node 22 | `setup-node` | the suites need 22.6+ |

Before pushing a workflow change: `bash scripts/ci/actionlint.sh`.

## Branch protection (to set on GitHub)

Require **CI result** on `notchy`. It always reports, whatever the change
touched, so it never leaves a pull request waiting for a check that will not
run; with it, `gh pr merge --auto` works.
