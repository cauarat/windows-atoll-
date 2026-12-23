#!/usr/bin/env bash
# scripts/ci/changes.sh decides which CI jobs a change runs. A path it files
# under the wrong platform is a check that silently does not happen: the
# Windows and Linux builds once ran for windows/ alone, while their Rust tests
# read tests/fixtures/ and the app compiles shared/whatsapp-bridge.js in.
#
# Two halves. Known cases, path by path. Then the inputs each platform reads
# from outside its own folder, found in the code itself — include_str! in the
# Rust, the Vite config, ios/project.yml, the Android unit tests — each of
# which has to run that platform's job. A new one added to the code and not
# to changes.sh fails here, not months later in a release.
set -euo pipefail
cd "$(dirname "$0")/.."

CHANGES=scripts/ci/changes.sh
failures=0

# The areas a set of paths runs, as one sorted line ("" for none).
runs() {
  bash "$CHANGES" --files "$@" 2>/dev/null | sed -n 's/=true$//p' | sort | tr '\n' ' ' | sed 's/ $//'
}

expect() {
  local path=$1 want
  shift
  want=$(printf '%s\n' "$@" | sort | tr '\n' ' ' | sed 's/ $//')
  local got
  got=$(runs "$path")
  if [ "$got" = "$want" ]; then
    echo "  ✓ $path → ${want:-nothing}"
  else
    echo "  ✗ $path → ${got:-nothing}, expected ${want:-nothing}"
    failures=$((failures + 1))
  fi
}

# Has to include `area`; may run more. Says so only when it is wrong, unless
# a fourth argument asks for the good news too.
expect_includes() {
  local path=$1 area=$2 why=$3 loud=${4:-} got
  got=" $(runs "$path") "
  case "$got" in
    *" $area "*) [ -z "$loud" ] || echo "  ✓ $path ← $why" ;;
    *) echo "  ✗ $path is read by $why, but runs only:${got% }"
       failures=$((failures + 1)) ;;
  esac
}

echo "Known paths"
expect windows/src/main.ts                          mac_tests tauri
expect windows/src-tauri/src/lib.rs                 mac_tests tauri
expect shared/whatsapp-bridge.js                    mac mac_tests tauri
expect tests/fixtures/island-anchor.tsv             mac_tests tauri
expect tests/IslandAnchorTests.swift                mac_tests
expect NotchBuddy/Sources/App/AppState.swift        mac mac_tests
expect NotchBuddy/Sources/App/HookServer.swift      android mac mac_tests
expect NotchBuddy/Sources/App/MochiShape.swift      iphone mac mac_tests
expect NotchBuddy/Sources/App/MessageSource.swift   android iphone mac mac_tests
expect NotchBuddy/Resources/sounds/pop.wav          android iphone mac mac_tests tauri
expect NotchBuddy/Resources/Localizations/en.lproj/Localizable.strings  iphone mac mac_tests
expect android/app/build.gradle.kts                 android mac_tests
expect ios/project.yml                              iphone mac_tests
expect i18n/catalog.json                            mac_tests
expect scripts/test-i18n.sh                         mac_tests
expect scripts/install-mac.sh                       mac mac_tests
expect CHANGELOG.md                                 mac_tests tauri
expect docs/ANDROID.md                              android mac_tests
expect docs/download.html                           # nothing: the site
expect docs/SPEC.md
expect design/captures/home.png
expect README.md
expect LICENSE
expect .github/ISSUE_TEMPLATE/bug_report.md
expect .github/workflows/macos-release.yml          # release only: actionlint, then a dry run
expect .github/workflows/linux-build.yml            mac_tests tauri
expect .github/actions/voice/action.yml            mac_tests tauri
expect .github/workflows/android-build.yml          android mac_tests
expect .github/workflows/ios-build.yml              iphone mac_tests
expect .github/workflows/ci.yml                     android iphone mac mac_tests tauri
expect scripts/ci/changes.sh                        android iphone mac mac_tests tauri
expect a-new-folder/file.txt                        android iphone mac mac_tests tauri

echo ""
echo "Inputs read from outside each platform's folder"

# Rust: include_str!/include_bytes!, relative to the file that has them.
while IFS=: read -r file rel; do
  dir=$(dirname "$file")
  while [ "${rel#../}" != "$rel" ]; do rel=${rel#../}; dir=$(dirname "$dir"); done
  path="$rel"; [ "$dir" = . ] || path="$dir/$rel"
  case "$path" in windows/*) continue ;; esac
  expect_includes "$path" tauri "$file" loud
done < <(grep -rHoE --include='*.rs' 'include_(str|bytes)!\("[^"]+"\)' windows \
           | sed -E 's/:include_(str|bytes)!\("([^"]+)"\)$/:\2/' | sort -u)

# Vite: what the config resolves outside windows/, when it is in the repository.
while IFS=: read -r file rel; do
  dir=$(dirname "$file")
  while [ "${rel#../}" != "$rel" ]; do rel=${rel#../}; dir=$(dirname "$dir"); done
  path="$rel"; [ "$dir" = . ] || path="$dir/$rel"
  case "$path" in windows/*) continue ;; esac
  [ -n "$(git ls-files -- "$path" | head -1)" ] || continue
  expect_includes "$path/x" tauri "$file" loud
done < <(grep -HoE 'resolve\(__dirname, "\.\./[^"]+"\)' windows/vite.config.ts windows/site/vite.config.ts 2>/dev/null \
           | sed -E 's/:resolve\(__dirname, "([^"]+)"\)$/:\1/' | sort -u)

# iPhone: every ../ source and resource in ios/project.yml.
n=0
while read -r rel; do
  path=${rel#../}
  if [ -d "$path" ]; then probe="$path/x"; else probe="$path"; fi
  expect_includes "$probe" iphone "ios/project.yml"
  n=$((n + 1))
done < <(sed -nE 's#^[[:space:]]*-[[:space:]]*path:[[:space:]]*(\.\./[^[:space:]#]+).*#\1#p' ios/project.yml | sort -u)
echo "  ✓ $n paths ios/project.yml takes from outside ios/ checked"

# Android: what the unit tests open, relative to android/app (where Gradle
# runs them) or to the repository (ReferenceFiles.kt). A bare "i18n/…" is
# android/i18n or a scratch project of the test's own, not the root's.
n=0
while read -r ref; do
  case "$ref" in
    ../../*) path=${ref#../../} ;;
    NotchBuddy/*|tests/*|shared/*|docs/*|.github/*) path=$ref ;;
    *) continue ;;
  esac
  path=${path%%\$*}                       # "…/sounds/$sound.wav" → "…/sounds/"
  case "$path" in */) path="${path}x" ;; esac
  [ -d "$path" ] && path="$path/x"
  expect_includes "$path" android "android/app/src/test"
  n=$((n + 1))
done < <(grep -rhoE '"(\.\./\.\./[^"]+|(NotchBuddy|tests|shared|docs|\.github)/[^"]*)"' android/app/src/test | tr -d '"' | sort -u)
echo "  ✓ $n paths the Android tests open checked"

echo ""
if [ "$failures" -gt 0 ]; then
  echo "  $failures wrong. Fix the lists in $CHANGES: a platform that reads a file has to run when it changes."
  exit 1
fi
echo "  all good"
