#!/usr/bin/env bash
# Regression: every config x test x seed must pass, with the known-defect
# waivers on (docs/bugs.md). Exit status: 0 only if every run passed.
#   regress.sh "<cfgs>" "<tests>" "<seeds>" "<waiver plusargs>"
set -u
cd "$(dirname "$0")/.."
cfgs=$1; tests=$2; seeds=$3; waivers=$4
fails=0; runs=0; logs=()
for cfg in $cfgs; do
  make --no-print-directory build CFG="$cfg" || { echo "BUILD FAILED: $cfg"; fails=$((fails + 1)); continue; }
  # Coverage of this regression only: a .dat left from an earlier run (another
  # test list or an older build) must not be merged into it.
  rm -f "build/$cfg"/*_s*.dat
  for t in $tests; do
    for s in $seeds; do
      runs=$((runs + 1))
      printf "[%-4s] " "$cfg"
      # shellcheck disable=SC2086
      scripts/run_test.sh "build/$cfg" "$t" "$s" pass $waivers || fails=$((fails + 1))
      logs+=("build/$cfg/${t}_s${s}.log")
    done
  done
done
echo "REGRESSION: $runs runs, $fails failed"
# Every waived defect symptom over the whole regression, per defect: the sum
# of the waived0NN= counters of the scoreboard (BRG_SB) and assertion
# (BRG_SVA_COVER) lines of all runs, so each waiver's use is visible here.
cat "${logs[@]}" 2>/dev/null | grep -oE 'waived0[0-9]+=[0-9]+' | sort -t= -k1,1 -s | awk -F= '
  { if (!($1 in s)) key[++n] = $1; s[$1] += $2 }
  END { line = "WAIVED_TOTAL"; for (i = 1; i <= n; i++) line = line " " key[i] "=" s[key[i]]; print line }'
[ "$fails" -eq 0 ]
