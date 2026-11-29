#!/usr/bin/env bash
# Lints every workflow: actionlint reads the YAML, the expressions, the inputs
# and outputs of the reusable workflows, and hands each `run:` to shellcheck.
#
# A workflow that does not parse cannot have its `on:` read, so it fails on
# every push, with zero jobs and nothing to say but "workflow file issue" — and
# it never runs on the events it was written for. ios.yml was like that from
# 7931393 until PR #103, and its pull-request build never ran in that time.
#
#   bash scripts/ci/actionlint.sh [file...]     # all of .github/workflows by default
#
# Uses the actionlint on PATH when it is the pinned version (brew has it), and
# downloads that version otherwise, checked against its digest.
set -euo pipefail
cd "$(dirname "$0")/../.."

VERSION=1.7.12

bin=$(command -v actionlint || true)
if [ -z "$bin" ] || [ "$("$bin" -version 2>/dev/null | head -1)" != "$VERSION" ]; then
  case "$(uname -s)-$(uname -m)" in
    Linux-x86_64) asset=linux_amd64 sha=8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8 ;;
    Linux-aarch64) asset=linux_arm64 sha=325e971b6ba9bfa504672e29be93c24981eeb1c07576d730e9f7c8805afff0c6 ;;
    Darwin-arm64) asset=darwin_arm64 sha=aba9ced2dee8d27fecca3dc7feb1a7f9a52caefa1eb46f3271ea66b6e0e6953f ;;
    *) echo "no pinned actionlint for $(uname -sm): install $VERSION and run again" >&2; exit 2 ;;
  esac
  work=$(mktemp -d "${TMPDIR:-/tmp}/actionlint.XXXXXX")
  trap 'rm -rf "$work"' EXIT
  curl --fail --silent --show-error --location --retry 3 --output "$work/actionlint.tar.gz" \
    "https://github.com/rhysd/actionlint/releases/download/v$VERSION/actionlint_${VERSION}_$asset.tar.gz"
  if command -v sha256sum >/dev/null; then
    echo "$sha  $work/actionlint.tar.gz" | sha256sum -c - >&2
  else
    echo "$sha  $work/actionlint.tar.gz" | shasum -a 256 -c - >&2
  fi
  tar -xzf "$work/actionlint.tar.gz" -C "$work" actionlint
  bin="$work/actionlint"
fi

if ! command -v shellcheck >/dev/null; then
  echo "shellcheck is not installed: actionlint cannot check the run: scripts" >&2
  exit 2
fi

echo "actionlint $VERSION, $(shellcheck --version | sed -n 's/^version: /shellcheck /p')" >&2
"$bin" -color "$@"
