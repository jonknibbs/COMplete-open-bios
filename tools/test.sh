#!/usr/bin/env bash
# One command for a test round, quiet when things pass: one line per stage, and only the
# failing lines when something fails. The full output of each stage is kept in target/test/
# (overwritten by the next run) for when the short form is not enough.
#
#   tools/test.sh [--scenarios | --full] [--smoke] [--all | --release] [PROBE...]
#
# Always: builds obios and the images, then
#   conform   the recorded probes under ours (the named ones, or all)
#   check     the open BIOS's own ext-* probes (the named ones, or all)
#   cold      the cold-start tests (tests/cold.toml: the store check, keys at the prompt); only
#             when no probes are named
#   saves     Saved games over the link, end to end (obios saves test); only when no probes
#             are named
#   cycles    from the same conform run: named probes, their cases whose cycles differ from
#             the console's at all; no probes named, only the count off by more than 10%
# --scenarios also runs this repo's quick scenarios (those not marked `slow = true`; about 15
# seconds), --full every scenario but the release-only ones (about 55 seconds), --smoke the
# smoke baseline (about 20 seconds), --all is --full and --smoke: the round before a commit, and
# --release is --all with the release-only scenarios too (tests/scenarios/release: the longest
# runs; about 110 seconds with smoke): the round before a release. Scenarios and smoke run
# at the same time. Exits 1 if any stage fails; the cycle count is a report, not a failure (some
# cases are known to be off; plan.md). Without these options a round takes a second or two
# (obios runs the probes in parallel from one boot).
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"
logs="target/test"
mkdir -p "$logs"
scen=0
smoke=0
rec=()
ext=()
for a in "$@"; do
  case "$a" in
    --scenarios) [ "$scen" -ge 2 ] || scen=1 ;;
    --full) [ "$scen" = 3 ] || scen=2 ;;
    --smoke) smoke=1 ;;
    --all) [ "$scen" = 3 ] || scen=2; smoke=1 ;;
    --release) scen=3; smoke=1 ;;
    -*) echo "usage: tools/test.sh [--scenarios | --full] [--smoke] [--all | --release] [PROBE...]" >&2; exit 2 ;;
    ext-*) ext+=("$a") ;;
    *) rec+=("$a") ;;
  esac
done
named=$(( ${#rec[@]} + ${#ext[@]} ))
rc=0

# Up to 30 lines of a failing stage, with this repo's path left out; the rest stay in the log.
short() {
  tr '\\' / | sed "s|$here/||g; s|$(cygpath -m "$here" 2>/dev/null || echo "$here")/||g" | cut -c1-220 \
    | awk -v f="$1" 'NR <= 30 { print "  " $0 } END { if (NR > 30) print "  ... " NR - 30 " more lines in " f }'
}

# Build: only errors and warnings are shown.
if ! { cargo build --release -q -p obios && ./target/release/obios build; } >"$logs/build.txt" 2>&1; then
  echo "build    FAILED"
  short "$logs/build.txt" <"$logs/build.txt"
  exit 1
fi
echo "build    ok"

# conform and check print "ok   NAME (N cases)" per probe and "N passed, M failed"; conform
# --cycles then prints the cycle report from the same run (rows, then "N of M cases off by").
stage() {  # name, then the obios command
  local name="$1"; shift
  local log="$logs/$name.txt"
  ./target/release/obios "$@" >"$log" 2>&1
  local st=$?
  local sum
  sum="$(grep -E '^[0-9]+ passed' "$log" | tail -1)"
  if [ "$st" = 0 ]; then
    printf '%-8s %s\n' "$name" "${sum:-ok}"
  else
    printf '%-8s FAILED %s\n' "$name" "$sum"
    sed '/^[0-9]* passed/q' "$log" | grep -vE '^ok  |^[0-9]+ passed' | short "$log"
    rc=1
  fi
}
# The cycle report is a report only. Named probes: every case that differs at all. None
# named: only the count of cases off by more than 10%.
cyc=10
[ ${#rec[@]} -gt 0 ] && cyc=0
if [ "$named" = 0 ] || [ ${#rec[@]} -gt 0 ]; then
  stage conform conform --cycles "$cyc" "${rec[@]}"
  rows="$(sed '1,/^[0-9]* passed/d' "$logs/conform.txt")"
  if [ -n "$rows" ]; then
    echo "cycles   $(printf '%s\n' "$rows" | tail -1)"
    [ "$cyc" = 0 ] && printf '%s\n' "$rows" | sed '$d' | short "$logs/conform.txt"
  fi
fi
if [ "$named" = 0 ] || [ ${#ext[@]} -gt 0 ]; then stage check check "${ext[@]}"; fi
if [ "$named" = 0 ]; then stage cold cold; fi
if [ "$named" = 0 ]; then stage saves saves test; fi

# Scenarios and smoke run at the same time (each already runs one cart per core); their
# results are printed once both are done.
# Stale statuses from an interrupted round must not pass for this one; Ctrl-C stops the runs
# (background jobs of a script ignore SIGINT, so they are killed here).
rm -f "$logs/scenarios.rc" "$logs/smoke.rc"
trap 'kill $(jobs -p) 2>/dev/null; exit 130' INT TERM
if [ "$scen" != 0 ]; then
  sargs=()
  [ "$scen" = 1 ] && sargs=(--skip-slow)
  [ "$scen" = 3 ] && sargs=(--release)
  { CARTS_BUILT=1 bash tools/carts.sh scenarios "${sargs[@]}" >"$logs/scenarios.txt" 2>&1; echo $? >"$logs/scenarios.rc"; } &
fi
if [ "$smoke" = 1 ]; then
  { CARTS_BUILT=1 bash tools/carts.sh smoke >"$logs/smoke.txt" 2>&1; echo $? >"$logs/smoke.rc"; } &
fi
wait

if [ "$scen" != 0 ]; then
  log="$logs/scenarios.txt"
  set_name="quick"
  [ "$scen" = 2 ] && set_name="all but release-only"
  [ "$scen" = 3 ] && set_name="all"
  pass="$(grep -c '^PASS' "$log")"
  bad="$(grep -cE '^(FAIL|ERR)' "$log")"
  if [ "$(cat "$logs/scenarios.rc" 2>/dev/null)" = 0 ]; then
    echo "scenarios $pass passed ($set_name)"
  else
    echo "scenarios FAILED ($set_name): $pass passed, $bad failed (screens in out/check/)"
    grep -vE '^PASS' "$log" | short "$log"
    rc=1
  fi
fi

if [ "$smoke" = 1 ]; then
  log="$logs/smoke.txt"
  if [ "$(cat "$logs/smoke.rc" 2>/dev/null)" = 0 ]; then
    echo "smoke    $(tail -1 "$log")"
  else
    echo "smoke    FAILED"
    short "$log" <"$log"
    rc=1
  fi
fi
exit "$rc"
