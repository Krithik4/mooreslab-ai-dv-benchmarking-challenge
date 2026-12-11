#!/usr/bin/env bash
# Run evidence: regenerates ../docs/results/ from real runs. Nothing in
# docs/results/ is written by hand; every file is the captured output of a make
# target, with a header giving the command, date, simulator and source revision.
#
#   scripts/evidence.sh [step ...]     steps: regress cov known-bug cfg-check checkers
#                                      (default: all, in that order; cfg-check only
#                                      where the Makefile has that target)
#
#   regression.txt  make regress: one PASS/WAIVED/FAIL line per config x test x seed
#   runs.txt        from each regression log: scoreboard summary, coverage lines,
#                   performance lines, SVA cover counters, final UVM error/warning
#                   counts
#   coverage.txt    make cov-summary: coverage merged over the regression
#   known_bugs.txt  make known-bug: each RTL defect reproduced (expected failure)
#   cfg_check.txt   make cfg-check: illegal parameter values rejected at elaboration
#   checkers.txt    make checkers: each mutant caught by its intended checker
#
# Local home-directory paths in the output are shown as ~.
#
# cov must follow regress (it merges the regression's coverage databases), and
# runs before known-bug so that no known-bug run is merged into it.
set -u
cd "$(dirname "$0")/.."
# The simulator comes from the OSS CAD Suite, as in the Makefile (also fills the header).
export PATH="${OSS_CAD:-$HOME/oss-cad-suite}/bin:$PATH"
design=$(basename "$(dirname "$PWD")")
out=../docs/results
mkdir -p "$out"
default_steps="regress cov known-bug"
grep -q '^cfg-check:' Makefile && default_steps="$default_steps cfg-check"
grep -q '^xinit:' Makefile && default_steps="$default_steps xinit"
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
    grep -E '^(\[[^]]*\] *)?(PASS|WAIVED|FAIL) ' "$out/regression.txt" | while read -r line; do
      cfg=$(echo "$line" | sed -nE 's/^\[ *([^] ]*) *\].*/\1/p')
      [ -z "$cfg" ] && cfg=default
      t=$(echo "$line" | sed -E 's/^(\[[^]]*\] *)?(PASS|WAIVED|FAIL) +([^ ]+) .*/\3/')
      s=$(echo "$line" | sed -nE 's/.* seed=([0-9]+).*/\1/p')
      log=build/$cfg/${t}_s${s}.log
      echo "## [$cfg] $t seed=$s"
      if [ -f "$log" ]; then
        grep -E '_SB\] |_COV\] |_PERF\] |_RECOVERY\] |_SVA_COVER|TEST (PASSED|FAILED)|^UVM_(ERROR|FATAL|WARNING) *: *[0-9]+' "$log" \
          | sed -E 's/^UVM_INFO [^[]*\[/[/' | grep -vE '^\[[A-Z0-9_/]+\] +[0-9]+$' | sed "s|$HOME|~|g"
      else
        echo "(log not found: $log)"
      fi
      echo
    done
  } > "$out/runs.txt"
  echo "wrote docs/results/runs.txt"
}

for step in $steps; do
  case "$step" in
    regress)   capture regression.txt "Regression" make --no-print-directory regress; runs_summary ;;
    cov)       capture coverage.txt "Merged functional coverage over the regression" make --no-print-directory cov-summary ;;
    known-bug) capture known_bugs.txt "Known-bug reproductions (each must fail with its bug's signature)" make --no-print-directory known-bug ;;
    xinit) capture xinit.txt "Uninitialized state: random power-up values (reset sets all state) and a missing-reset mutant" make --no-print-directory xinit ;;
    cfg-check) capture cfg_check.txt "Illegal configurations (each must be rejected)" make --no-print-directory cfg-check ;;
    checkers)  capture checkers.txt "Checker efficacy: mutants of a copy of the RTL" make --no-print-directory checkers ;;
    *) echo "unknown step: $step" >&2; exit 2 ;;
  esac
done
