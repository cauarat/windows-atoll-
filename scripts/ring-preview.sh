#!/usr/bin/env bash
# Opens the app ring, frozen on a known state, in a Notchy that is already
# running (Debug builds only) — the ring cannot be driven from a script on a
# Mac that takes no synthetic input, and a launch per state is a Keychain
# prompt per state while the build is new.
#
#   scripts/ring-preview.sh mascots
#   scripts/ring-preview.sh music target=3 style=outline at=700,400
#   scripts/ring-preview.sh notchy presence=integration_music=asleep+integration_ato=offline
#   scripts/ring-preview.sh presence=live      # let go of the pinned sleepers
#   scripts/ring-preview.sh compose=mattermost:demo "draft=Olá…"   # the direct card, written in
#   scripts/ring-preview.sh compose=mattermost:demo "drop=/a.mp4|/b.m4a"   # files let go of on it
#   scripts/ring-preview.sh mattermost pick=0  # choose that fan's first person, through the ring
#   scripts/ring-preview.sh island=close       # fold the island, as its X does
#   scripts/ring-preview.sh close
#
# The first word is the seed (AppRingPreview.swift lists them); the rest are
# key=value. It performs and saves nothing: the first click anywhere closes it.
set -euo pipefail
spec=""
for arg in "$@"; do
    case "$arg" in
        *=*) spec="${spec:+$spec;}$arg" ;;
        *)   spec="${spec:+$spec;}seed=$arg" ;;
    esac
done
[ -n "$spec" ] || { sed -n '2,19p' "$0"; exit 2; }
SPEC="$spec" osascript -l JavaScript -e '
ObjC.import("Foundation");
const spec = $.NSProcessInfo.processInfo.environment.objectForKey("SPEC");
$.NSDistributedNotificationCenter.defaultCenter
  .postNotificationNameObjectUserInfoDeliverImmediately("com.cauarati.Notchy.debug.ring", spec, $(), true);
' >/dev/null
echo "asked Notchy for: $spec"
