#!/usr/bin/env bash
# Regression: every config x test x seed must pass. Exit status = number of failures.
#   regress.sh "<cfgs>" "<tests>" "<seeds>"
set -u
cd "$(dirname "$0")/.."
cfgs=$1; tests=$2; seeds=$3
fails=0; runs=0
for cfg in $cfgs; do
  make --no-print-directory build CFG="$cfg" || { echo "BUILD FAILED: $cfg"; fails=$((fails + 1)); continue; }
  for t in $tests; do
    for s in $seeds; do
      runs=$((runs + 1))
      printf "[%-7s] " "$cfg"
      scripts/run_test.sh "build/$cfg" "$t" "$s" pass || fails=$((fails + 1))
    done
  done
done
echo "REGRESSION: $runs runs, $fails failed"
[ "$fails" -eq 0 ]
