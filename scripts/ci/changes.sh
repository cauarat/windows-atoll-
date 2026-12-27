#!/usr/bin/env bash
# Which parts of the repository a change touches, so ci.yml runs the jobs that
# can be affected and skips the rest. Prints one `area=true|false` line per
# area, the format $GITHUB_OUTPUT wants:
#
#   mac        the Mac app's Xcode build
#   mac_tests  scripts/run-tests.sh: every Swift suite and its TypeScript twin
#   tauri      the Windows and Linux app (Rust, TypeScript, packaging)
#   android    the Android app
#   iphone     the iPhone app
#
#   scripts/ci/changes.sh --pull-request     what a pull request's merge commit brings (HEAD^1..HEAD)
#   scripts/ci/changes.sh --since <sha>      what changed since <sha>: a push
#   scripts/ci/changes.sh --all              everything: a manual run, or an unknown base
#   scripts/ci/changes.sh --files <path>...  classify paths given here (the tests, or "what would this run?")
#
# Each platform reads files from outside its own folder: the Rust tests take
# their tables from tests/fixtures, the app embeds shared/whatsapp-bridge.js,
# the Android tests open Swift sources. The workflows used to filter on their
# own folder alone, and a change to any of those inputs ran nothing on the
# platform that reads it. The lists below are where every such input is said
# once, and scripts/test-ci-changes.sh fails when a new one appears in the
# code without appearing here.
#
# A path no rule knows runs everything: a job run for nothing costs minutes,
# a job skipped by mistake is a bug that ships.
set -euo pipefail
cd "$(dirname "$0")/../.."

AREAS="mac mac_tests tauri android iphone"

# Prints the areas a path belongs to, `none` for words nobody builds, or `all`.
areas_of() {
  local f=$1 a=""

  case "$f" in
    # The CI machinery: a change to it runs every job it can decide about.
    .github/workflows/ci.yml|scripts/ci/*|scripts/run-tests.sh) echo all; return ;;
  esac

  case "$f" in
    NotchBuddy/*|third_party/*) a="$a mac" ;;
    # The app bundles the WhatsApp bridge (NotchBuddy/project.yml).
    shared/*) a="$a mac" ;;
    # Build phases of NotchBuddy/project.yml, and what they read.
    scripts/build-mediaremote-adapter.sh|scripts/install-mac.sh|scripts/signing.sh|scripts/notchy-signing.sha1) a="$a mac" ;;
  esac

  case "$f" in
    windows/*|.github/workflows/linux-build.yml) a="$a tauri" ;;
    # The voice engine's steps, shared by the Windows and the Linux jobs.
    .github/actions/voice/*) a="$a tauri" ;;
    # include_str! in src-tauri: the bridge is compiled in, the fixtures are
    # what the Rust tests compare against.
    shared/*|tests/fixtures/*) a="$a tauri" ;;
    # vite.config.ts copies the sounds into the app.
    NotchBuddy/Resources/sounds/*) a="$a tauri" ;;
    # windows/scripts/update-manifest.mjs writes the updater's notes from it,
    # on every build.
    CHANGELOG.md) a="$a tauri" ;;
    # The portable package's line endings (windows/portable).
    .gitattributes) a="$a tauri" ;;
  esac

  case "$f" in
    android/*|.github/workflows/android-build.yml) a="$a android" ;;
    # Opened by the unit tests: PillsTest, AssetsTest, MochiConstTest,
    # WidgetSurfacesTest — and ScanScreenTest reads android-build.yml above.
    NotchBuddy/Sources/App/PillCatalog.swift|NotchBuddy/Sources/App/MessageSource.swift|NotchBuddy/Sources/App/HookServer.swift) a="$a android" ;;
    NotchBuddy/Resources/sounds/*|docs/ANDROID.md) a="$a android" ;;
  esac

  case "$f" in
    ios/*|.github/workflows/ios-build.yml) a="$a iphone" ;;
    # The sources and resources ios/project.yml takes from the Mac app.
    NotchBuddy/Sources/App/BotEngine.swift|NotchBuddy/Sources/App/EyeShape.swift|NotchBuddy/Sources/App/SendGlowMotion.swift|NotchBuddy/Sources/App/Mochi*.swift) a="$a iphone" ;;
    NotchBuddy/Sources/App/JarvisHeadset.swift|NotchBuddy/Sources/App/JarvisLook.swift) a="$a iphone" ;;
    NotchBuddy/Sources/App/IslandTypes.swift|NotchBuddy/Sources/App/IslandScreenGeometry.swift) a="$a iphone" ;;
    NotchBuddy/Sources/App/HomeContent.swift|NotchBuddy/Sources/App/MessageSource.swift) a="$a iphone" ;;
    NotchBuddy/Sources/App/ChatSparkleIcon.swift|NotchBuddy/Sources/App/ChatMarkdown*.swift|NotchBuddy/Sources/App/SafeWebURL.swift) a="$a iphone" ;;
    NotchBuddy/Sources/App/AtoBot.swift|NotchBuddy/Sources/App/AtoBotView.swift|NotchBuddy/Sources/App/AtoLogo.swift) a="$a iphone" ;;
    NotchBuddy/Sources/App/PillPresence.swift|NotchBuddy/Sources/App/AgendaRules.swift) a="$a iphone" ;;
    NotchBuddy/Sources/App/PhoneLink/PhoneLinkProtocol.swift|NotchBuddy/Sources/App/PhoneLink/PhoneLinkServices.swift) a="$a iphone" ;;
    NotchBuddy/Resources/sounds/*|NotchBuddy/Resources/Localizations/*) a="$a iphone" ;;
  esac

  if [ -n "$a" ]; then
    # Every suite may read any of these: the parity checks hold Swift, the
    # TypeScript twins and the fixtures to each other.
    echo "mac_tests$a"
    return
  fi

  case "$f" in
    # Read by the suites only (they also check generated files are fresh).
    scripts/*|tests/*|i18n/*|design/ato/*) echo mac_tests; return ;;
    # Words for people and the published site. docs/ANDROID.md is above: a
    # unit test reads it.
    docs/*|design/captures/*|design/prototype/*|.github/ISSUE_TEMPLATE/*) echo none; return ;;
    .claude/*|.gitignore|LICENSE|LICENSE-*|NOTICE) echo none; return ;;
    # The release workflows and the by-hand ones: actionlint reads them on
    # every change, and a dry run is `gh workflow run <name> --ref <branch>`.
    .github/workflows/*) echo none; return ;;
    */*) ;;
    *.md) echo none; return ;;
  esac

  echo all
}

files=()
mode=${1:---all}
case "$mode" in
  --pull-request)
    # actions/checkout puts a pull request's merge commit at HEAD; its first
    # parent is the base branch, so this is exactly what merging would bring.
    # --no-renames: a file moved out of a folder still counts for that folder.
    if list=$(git diff --name-only --no-renames HEAD^1 HEAD 2>/dev/null); then
      while IFS= read -r f; do [ -n "$f" ] && files+=("$f"); done <<<"$list"
    else
      echo "no merge parent to compare with (fetch-depth: 2?): running everything" >&2
      mode=--all
    fi
    ;;
  --since)
    base=${2:-}
    if [ -z "$base" ] || [ -z "${base//0/}" ]; then
      echo "no previous commit (a new branch?): running everything" >&2
      mode=--all
    else
      git cat-file -e "$base^{commit}" 2>/dev/null \
        || git fetch --quiet --no-tags --depth=1 origin "$base" 2>/dev/null || true
      if list=$(git diff --name-only --no-renames "$base" HEAD 2>/dev/null); then
        while IFS= read -r f; do [ -n "$f" ] && files+=("$f"); done <<<"$list"
      else
        echo "cannot compare with $base (force-pushed over?): running everything" >&2
        mode=--all
      fi
    fi
    ;;
  --files)
    shift
    files=("$@")
    ;;
  --all) ;;
  -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
  *) echo "unknown option: $mode (see --help)" >&2; exit 2 ;;
esac

on=" "
explain=""
if [ "$mode" = --all ]; then
  on=" $AREAS "
  explain="everything (no diff to go by)"
else
  for f in ${files[@]+"${files[@]}"}; do
    got=$(areas_of "$f")
    explain="$explain$f → $got"$'\n'
    case "$got" in
      none) ;;
      all) on=" $AREAS " ;;
      *) for area in $got; do
           case "$on" in *" $area "*) ;; *) on="$on$area " ;; esac
         done ;;
    esac
  done
fi

for area in $AREAS; do
  case "$on" in *" $area "*) echo "$area=true" ;; *) echo "$area=false" ;; esac
done

# Why, for whoever wonders about a skipped job: on stderr, and in the run's
# summary on CI.
printf '%s' "$explain" | head -200 >&2 || true
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "### What this change runs"
    echo ""
    for area in $AREAS; do
      case "$on" in *" $area "*) echo "- **$area** runs" ;; *) echo "- $area: skipped, nothing it reads changed" ;; esac
    done
    echo ""
    echo "<details><summary>Every path, and what it runs</summary>"
    echo ""
    echo '```'
    printf '%s' "$explain" | head -500 || true
    echo '```'
    echo "</details>"
  } >>"$GITHUB_STEP_SUMMARY"
fi
