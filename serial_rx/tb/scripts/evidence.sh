#!/usr/bin/env bash
# Run evidence: regenerates ../docs/results/ from real runs. Nothing in
# docs/results/ is written by hand; every file is the captured output of a make
# target, with a header giving the command, date, simulator and source revision.
#
#   scripts/evidence.sh [step ...]     steps: regress cov known-bug cfg-check plan sweep xinit sva-standalone
#                                      checkers (default: all, in that order; cfg-check,
#                                      plan and sweep only where the Makefile has them)
#
#   regression.txt  make regress: one PASS/FAIL line per config x test x seed
#   runs.txt        from each regression log: scoreboard summary, coverage lines,
#                   performance lines, SVA cover counters, final UVM error/warning
#                   counts
#   coverage.txt    make cov-summary: coverage merged over the regression
#   known_bugs.txt  make known-bug: each RTL defect reproduced (expected failure)
#   cfg_check.txt   make cfg-check: illegal parameter values rejected at elaboration
#   plan_check.txt  make plan-csv: the plan's tables and the tests' reqs() agree
#   seed_sweep.txt  make sweep: every test on fresh seeds (seed policy)
#   xinit.txt       make xinit: tests with every register starting at a random
#                   value (reset sets all state), and a missing-reset mutant
#   checkers.txt    make checkers: each mutant caught by its intended checker
#
# Local home-directory paths in the output are shown as ~.
#
# cov must follow regress (it merges the regression's coverage databases), and
# runs before known-bug so that no known-bug run is merged into it.
set -u
cd "$(dirname "$0")/.."
# The simulator (and z3) come from the OSS CAD Suite, as in the Makefile.
export PATH="${OSS_CAD:-$HOME/oss-cad-suite}/bin:$PATH"
design=$(basename "$(dirname "$PWD")")
out=../docs/results
mkdir -p "$out"
default_steps="regress cov known-bug"
grep -q '^cfg-check:' Makefile && default_steps="$default_steps cfg-check"
grep -q '^plan-csv:' Makefile && default_steps="$default_steps plan"
grep -q '^sweep:' Makefile && default_steps="$default_steps sweep"
grep -q '^xinit:' Makefile && default_steps="$default_steps xinit"
grep -q '^sva-standalone:' Makefile && default_steps="$default_steps sva-standalone"
steps=${*:-$default_steps checkers}

hdr() {
  local rev
  rev=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)
  echo "# $1"
  echo "# command:   $2   (run in $design/tb)"
  echo "# generated: $(date -u '+%Y-%m-%d %H:%M UTC')"
  echo "# simulator: $(verilator --version 2>/dev/null | head -1)"
  if git -c core.fileMode=false diff --quiet HEAD -- . 2>/dev/null; then
    echo "# source:    git $rev, $design/tb unmodified"
  else
    echo "# source:    git $rev plus uncommitted changes in $design/tb"
  fi
  echo
}

capture() {  # file title command...
  local f=$1 title=$2 tmp rc
  shift 2
  tmp=$(mktemp)
  "$@" > "$tmp" 2>&1
  rc=$?
  { hdr "$title" "$*"; sed "s|$HOME|~|g" "$tmp"; echo; echo "# exit status: $rc"; } > "$out/$f"
  rm -f "$tmp"
  echo "wrote docs/results/$f (exit status $rc)"
}

runs_summary() {
  {
    hdr "Per-run summary lines, taken from each regression log listed in regression.txt" "scripts/evidence.sh regress"
    grep -E '^(\[[^]]*\] *)?(PASS|FAIL) ' "$out/regression.txt" | while read -r line; do
      cfg=$(echo "$line" | sed -nE 's/^\[ *([^] ]*) *\].*/\1/p')
      [ -z "$cfg" ] && cfg=default
      t=$(echo "$line" | sed -E 's/^(\[[^]]*\] *)?(PASS|FAIL) +([^ ]+) .*/\3/')
      s=$(echo "$line" | sed -nE 's/.* seed=([0-9]+).*/\1/p')
      log=build/${cfg%+alt}/${t}_s${s}.log   # [supplied+alt] runs live in build/supplied
      echo "## [$cfg] $t seed=$s"
      if [ -f "$log" ]; then
        grep -E '_SB\] |_SSB\] |_TEST\] .*reqs=|_TEST_EVENTS\] |_COV\]|_PERF\] |_D1\] |_DRV\] |_SVA_COVER|TEST (PASSED|FAILED)|^UVM_(ERROR|FATAL|WARNING) *: *[0-9]+' "$log" \
          | sed -E 's/^UVM_INFO [^[]*\[/[/' | grep -vE '^\[[A-Z0-9_/]+\] +[0-9]+$' | sed "s|$HOME|~|g"
      else
        echo "(log not found: $log)"
      fi
      echo
    done
  } > "$out/runs.txt"
  echo "wrote docs/results/runs.txt"
}

# One full simulation log per test (seed 1) from each RTL build, and the
# supplied RTL's alternative-reading runs (seed 1001), for audit of the
# checks that fired: docs/results/logs/<build>_<test>_s<seed>.log.
save_logs() {
  rm -rf "$out/logs"; mkdir -p "$out/logs"
  for cfg in fixed bug001 bug002 bug003 supplied; do
    for log in build/$cfg/*_s1.log; do
      [ -f "$log" ] || continue
      sed "s|$HOME|~|g" "$log" > "$out/logs/${cfg}_$(basename "$log")"
    done
  done
  for log in build/supplied/*_s1001.log; do
    [ -f "$log" ] || continue
    sed "s|$HOME|~|g" "$log" > "$out/logs/supplied-alt_$(basename "$log")"
  done
  echo "wrote docs/results/logs/ ($(ls "$out/logs" | wc -l) logs)"
}

for step in $steps; do
  case "$step" in
    regress)   capture regression.txt "Regression" make --no-print-directory regress; runs_summary; save_logs ;;
    cov)       capture coverage.txt "Merged functional coverage over the regression" make --no-print-directory cov-summary ;;
    known-bug) capture known_bugs.txt "Known-bug reproductions (each must fail with its bug's signature)" make --no-print-directory known-bug ;;
    cfg-check) capture cfg_check.txt "Illegal configurations (each must be rejected)" make --no-print-directory cfg-check ;;
    plan)      capture plan_check.txt "Plan traceability: requirement table, test table and reqs() agree" make --no-print-directory plan-csv ;;
    sweep)     capture seed_sweep.txt "Seed sweep: every test on fresh seeds derived from the date" make --no-print-directory sweep ;;
    xinit)     capture xinit.txt "Uninitialized state: random power-up values (reset sets all state) and a missing-reset mutant" make --no-print-directory xinit ;;
    sva-standalone) capture sva_standalone.txt "Checker modules compiled without UVM (portable binding)" make --no-print-directory sva-standalone ;;
    checkers)  capture checkers.txt "Checker efficacy: mutants of a copy of the RTL" make --no-print-directory checkers ;;
    *) echo "unknown step: $step" >&2; exit 2 ;;
  esac
done
