#!/usr/bin/env bash
# Regression: every config x test x seed must pass, with the known-defect
# waivers on (docs/bugs.md). Old coverage files of a config are removed first,
# so `make cov-summary` merges exactly this regression.
# Exit status: 0 only if every run passed.
#   regress.sh "<cfgs>" "<tests>" "<seeds>" "<waiver plusargs>"
set -u
cd "$(dirname "$0")/.."
cfgs=$1; tests=$2; seeds=$3; waivers=$4
fails=0; runs=0
for cfg in $cfgs; do
  make --no-print-directory build CFG="$cfg" || { echo "BUILD FAILED: $cfg"; fails=$((fails + 1)); continue; }
  rm -f "build/$cfg"/*_s*.dat
  for t in $tests; do
    for s in $seeds; do
      runs=$((runs + 1))
      printf "[%-4s] " "$cfg"
      # shellcheck disable=SC2086
      scripts/run_test.sh "build/$cfg" "$t" "$s" pass $waivers || fails=$((fails + 1))
    done
  done
done
echo "REGRESSION: $runs runs, $fails failed"
[ "$fails" -eq 0 ]
