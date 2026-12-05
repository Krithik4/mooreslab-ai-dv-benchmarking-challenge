#!/usr/bin/env bash
# Regression: every config x test x seed must pass, with the known-defect
# waivers on (docs/bugs.md). Tests in <d32-only> are not applicable to other
# configs (testplan D5): they are listed as N/A, never run or counted as passes.
# Exit status: 0 only if every run passed.
#   regress.sh "<cfgs>" "<tests>" "<seeds>" "<waiver plusargs>" "<d32-only tests>"
set -u
cd "$(dirname "$0")/.."
cfgs=$1; tests=$2; seeds=$3; waivers=$4; d32only=${5:-}
fails=0; runs=0; na=0
for cfg in $cfgs; do
  make --no-print-directory build CFG="$cfg" || { echo "BUILD FAILED: $cfg"; fails=$((fails + 1)); continue; }
  rm -f "build/$cfg"/*_s*.dat
  for t in $tests; do
    if [ "$cfg" != d32 ] && [[ " $d32only " == *" $t "* ]]; then
      printf "[%-4s] N/A   %-26s control block not modelled at this DATA_W (testplan D5)\n" "$cfg" "$t"
      na=$((na + 1)); continue
    fi
    for s in $seeds; do
      runs=$((runs + 1))
      printf "[%-4s] " "$cfg"
      # shellcheck disable=SC2086
      scripts/run_test.sh "build/$cfg" "$t" "$s" pass $waivers || fails=$((fails + 1))
    done
  done
done
echo "REGRESSION: $runs runs, $fails failed, $na test/config pairs not applicable"
[ "$fails" -eq 0 ]
