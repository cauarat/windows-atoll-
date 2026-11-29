#!/usr/bin/env bash
# Runs every scripts/test-*.sh and reports them as one suite — here and on CI.
#
# Discovered, never listed. The list used to be build.yml, one step per script,
# and a script that shipped without its step ran nowhere but on the machine
# that wrote it: test-notch-site-geometry.sh and test-webchat-policy.sh did,
# then test-island-tab.sh. Every new suite also meant every open pull request
# editing the same lines of the same workflow, and conflicting there.
#
# Each suite is independent (its own temporary directory, its own binary), so
# they run side by side. All of them run even when one fails, and the output of
# the ones that failed is printed at the end: one run says everything that is
# broken, not just the first thing.
#
#   bash scripts/run-tests.sh                 # all, as many at once as there are cores
#   bash scripts/run-tests.sh -j 1            # one at a time
#   bash scripts/run-tests.sh island mochi    # only suites whose name holds a word
#   bash scripts/run-tests.sh --list          # what would run
#
# TEST_LOG_DIR keeps each suite's output (CI uploads it when something fails);
# TEST_TIMEOUT, in seconds (default 600), stops a suite that hangs.
#
# Written for the bash 3.2 a Mac ships: no `wait -n`, no associative arrays.
set -euo pipefail
cd "$(dirname "$0")/.."

jobs=""
list=""
while [ $# -gt 0 ]; do
  case "$1" in
    -j) jobs="${2:?-j needs a number}"; shift 2 ;;
    -j*) jobs="${1#-j}"; shift ;;
    --list) list=1; shift ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
    --) shift; break ;;
    -*) echo "unknown option: $1 (see --help)" >&2; exit 2 ;;
    *) break ;;
  esac
done
[ -n "$jobs" ] || jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)

suites=()
for s in scripts/test-*.sh; do
  name=$(basename "$s" .sh)
  name=${name#test-}
  if [ $# -gt 0 ]; then
    keep=""
    for word in "$@"; do
      case "$name" in *"$word"*) keep=1 ;; esac
    done
    [ -n "$keep" ] || continue
  fi
  suites+=("$s")
done
if [ ${#suites[@]} -eq 0 ]; then
  echo "no suite matches: $*" >&2
  exit 2
fi
if [ -n "$list" ]; then
  printf '%s\n' "${suites[@]}"
  exit 0
fi

log_dir=${TEST_LOG_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/notchy-tests.XXXXXX")}
mkdir -p "$log_dir"
rm -f "$log_dir"/*.status
export RUN_TESTS_LOG_DIR="$log_dir"
export RUN_TESTS_TIMEOUT="${TEST_TIMEOUT:-600}"

now() { perl -MTime::HiRes=time -e 'printf "%.3f", time'; }

# GNU timeout, which a Mac does not have: the suite runs in a process group of
# its own, so a hung test binary dies with the script that started it, and a
# timeout is exit 124.
export RUN_TESTS_TIMEOUT_PL='
my ($limit, @cmd) = @ARGV;
my $pid = fork() // die "fork: $!";
if (!$pid) { setpgrp(0, 0); exec(@cmd) or exit 127; }
$SIG{ALRM} = sub { kill("TERM", -$pid); sleep 2; kill("KILL", -$pid); exit 124; };
alarm $limit;
waitpid($pid, 0);
exit(($? & 127) ? 128 + ($? & 127) : $? >> 8);
'

[ "$jobs" -le ${#suites[@]} ] || jobs=${#suites[@]}
echo "${#suites[@]} suites, $jobs at a time"
started=$(now)

# One suite: its output to a file, its exit code and time to another. Always
# exits 0, so xargs keeps going whatever the suite did.
# shellcheck disable=SC2016 # expanded by the bash that xargs starts, not here
one='
s=$1
n=$(basename "$s" .sh)
t0=$(perl -MTime::HiRes=time -e "printf q(%.3f), time")
if perl -e "$RUN_TESTS_TIMEOUT_PL" "$RUN_TESTS_TIMEOUT" bash "$s" \
     >"$RUN_TESTS_LOG_DIR/$n.log" 2>&1 </dev/null; then rc=0; else rc=$?; fi
t1=$(perl -MTime::HiRes=time -e "printf q(%.3f), time")
secs=$(perl -e "printf q(%.1f), $t1 - $t0")
echo "$rc $secs" >"$RUN_TESTS_LOG_DIR/$n.status"
if [ "$rc" -eq 0 ]; then mark="✓"; elif [ "$rc" -eq 124 ]; then mark="⏱"; else mark="✗"; fi
printf "  %s %-30s %6ss\n" "$mark" "${n#test-}" "$secs"
'
# `|| true`: a suite's failure is in its .status file; only a broken xargs
# would get here, and then the missing results are reported as failures.
printf '%s\0' "${suites[@]}" | xargs -0 -n 1 -P "$jobs" bash -c "$one" _ || true

wall=$(perl -e "printf '%.1f', $(now) - $started")

passed=0
failed=()
work=0
rows=""
for s in "${suites[@]}"; do
  n=$(basename "$s" .sh)
  if [ -f "$log_dir/$n.status" ]; then
    read -r rc secs <"$log_dir/$n.status"
  else
    rc="none"; secs="0"
  fi
  work=$(perl -e "printf '%.1f', $work + $secs")
  if [ "$rc" = 0 ]; then
    passed=$((passed + 1))
    rows="$rows| ${n#test-} | ✓ | ${secs} s |"$'\n'
  else
    failed+=("$n")
    case "$rc" in
      124) why="timed out after ${RUN_TESTS_TIMEOUT} s" ;;
      none) why="no result" ;;
      *) why="exit $rc" ;;
    esac
    rows="| **${n#test-}** | ✗ $why | ${secs} s |"$'\n'"$rows"
  fi
done

echo ""
for n in ${failed[@]+"${failed[@]}"}; do
  if [ -n "${GITHUB_ACTIONS:-}" ]; then
    echo "::group::✗ ${n#test-} — scripts/$n.sh"
    cat "$log_dir/$n.log" 2>/dev/null || echo "(no output)"
    echo "::endgroup::"
    echo "::error title=Test suite failed::scripts/$n.sh — run it alone with: bash scripts/$n.sh"
  else
    echo "──── ✗ ${n#test-} (scripts/$n.sh) ────"
    tail -60 "$log_dir/$n.log" 2>/dev/null || echo "(no output)"
    echo ""
  fi
done

summary="${#suites[@]} suites: $passed passed, ${#failed[@]} failed — ${wall} s (${work} s of work, $jobs at a time)"
echo "$summary"
[ ${#failed[@]} -eq 0 ] || echo "Logs: $log_dir"

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "### Test suites"
    echo ""
    echo "$summary"
    echo ""
    echo "<details><summary>Every suite</summary>"
    echo ""
    echo "| Suite | Result | Time |"
    echo "|---|---|---|"
    printf '%s' "$rows"
    echo ""
    echo "</details>"
  } >>"$GITHUB_STEP_SUMMARY"
fi

[ ${#failed[@]} -eq 0 ]
