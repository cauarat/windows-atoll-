#!/usr/bin/env bash
# Puts the pinned XcodeGen on PATH: the same one on every runner, every time.
#
# Not `brew install xcodegen`, which is whatever Homebrew has that day. The
# week it went 2.46 → 2.48, with a new runner image, mac-v0.1.32 shipped an
# arm64-only app no Intel Mac could open. 2.49.0 came out on 2026-11-25; moving
# to it is a change of its own — VERSION and SHA256 together, the digest of
# the release's xcodegen.zip, and a look at what the generated project gained.
#
# On CI the folder goes on $GITHUB_PATH, for the steps after this one. Run by
# hand it prints the folder: PATH="$(bash scripts/ci/install-xcodegen.sh | tail -1):$PATH"
set -euo pipefail

VERSION=2.48.0
SHA256=620c9f0dc10849f94728ab5df52d225ebab8187439dd6fee1925e59e80dff892

home="${XCODEGEN_HOME:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/xcodegen-$VERSION}"
if [ ! -x "$home/bin/xcodegen" ]; then
  work=$(mktemp -d "${TMPDIR:-/tmp}/xcodegen.XXXXXX")
  trap 'rm -rf "$work"' EXIT
  curl --fail --silent --show-error --location --retry 3 --output "$work/xcodegen.zip" \
    "https://github.com/yonaskolb/XcodeGen/releases/download/$VERSION/xcodegen.zip"
  echo "$SHA256  $work/xcodegen.zip" | shasum -a 256 -c - >&2
  unzip -q "$work/xcodegen.zip" -d "$work"
  # bin/xcodegen finds its setting presets in ../share/xcodegen: keep the two together.
  mkdir -p "$home"
  cp -R "$work/xcodegen/." "$home/"
fi

echo "xcodegen $("$home/bin/xcodegen" --version | sed 's/^Version: //') ($(lipo -archs "$home/bin/xcodegen" 2>/dev/null || echo '?'))" >&2
[ -z "${GITHUB_PATH:-}" ] || echo "$home/bin" >>"$GITHUB_PATH"
echo "$home/bin"
