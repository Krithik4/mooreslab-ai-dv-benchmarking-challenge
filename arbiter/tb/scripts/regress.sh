#!/usr/bin/env bash
# Regression: every config x test x seed must pass. Exit status = number of failures.
#   regress.sh "<cfgs>" "<tests>" "<seeds>" ["<directed tests>"]
# Directed tests (4th argument) draw nothing from the seed, so they run once
# per configuration, on seed 1.
set -u
cd "$(dirname "$0")/.."
cfgs=$1; tests=$2; seeds=$3; dtests=${4:-}
fails=0; runs=0; xfail=0; na=0
# N of a build, from its CFG_DEFS line in the Makefile (32 when not set).
build_n() { local n; n=$(grep -E "^CFG_DEFS_$1[[:space:]]*:=" Makefile | grep -oE 'WRR_N=[0-9]+' | cut -d= -f2); echo "${n:-32}"; }
t0=$(mktemp)   # logs newer than this file belong to this regression
for cfg in $cfgs; do
  make --no-print-directory build CFG="$cfg" || { echo "BUILD FAILED: $cfg"; fails=$((fails + 1)); continue; }
  # Coverage of this regression only: a .dat left from an earlier run (another
  # test list or an older build) must not be merged by cov-summary.
  rm -f "build/$cfg"/*_s*.dat
  for t in $dtests; do
    # The §17 tables use requestors 0..3: on a build with N < 4 the as-drawn
    # characterization has nothing to drive, so it is listed N/A, not run.
    if [ "$t" = wrr_spec_as_drawn_test ] && [ "$(build_n "$cfg")" -lt 4 ]; then
      na=$((na + 1))
      printf "[%-7s] N/A   %-26s N=%s: the MAS §17 tables need requestors 0..3 (not run)\n" "$cfg" "$t" "$(build_n "$cfg")"
      continue
    fi
    runs=$((runs + 1))
    printf "[%-7s] " "$cfg"
    scripts/run_test.sh "build/$cfg" "$t" 1 pass || fails=$((fails + 1))
  done
  for t in $tests; do
    for s in $seeds; do
      runs=$((runs + 1))
      printf "[%-7s] " "$cfg"
      scripts/run_test.sh "build/$cfg" "$t" "$s" pass || fails=$((fails + 1))
    done
  done
done
# Spec-owner questions FD-2 to FD-5 (testplan): the model's alternative
# readings must keep failing against this RTL, which follows §6.2/§6.3. They
# run on the first build only, on their own seeds, and their coverage files
# are removed so they never enter the merged coverage.
first=${cfgs%% *}
if [ -x "build/$first/Vtb_top" ]; then
  for alt in "wrr_weights_test 1001 +wrr_alt_fd2" "wrr_random_test 1002 +wrr_alt_fd3" "wrr_ack_stall_test 1003 +wrr_alt_fd4" \
             "wrr_weights_test 1004 +wrr_alt_fd5"; do
    set -- $alt
    runs=$((runs + 1)); xfail=$((xfail + 1))
    printf "[%-7s] " "$first"
    scripts/run_test.sh "build/$first" "$1" "$2" fail:WRR_SB_MISMATCH "$3" || fails=$((fails + 1))
    rm -f "build/$first/${1}_s${2}.dat"
  done
fi
# ARB-BUG-001 without the waiver (every other run has +waive_ARB_BUG_001,
# scripts/run_test.sh): the asynchronous reset must keep failing the
# synchronous-reset checks while the RTL has the defect. Its coverage file is
# removed too.
if [ -x "build/$first/Vtb_top" ]; then
  runs=$((runs + 1)); xfail=$((xfail + 1))
  printf "[%-7s] " "$first"
  WRR_WAIVE= scripts/run_test.sh "build/$first" wrr_reset_test 1006 fail:a_reset_is_sync || fails=$((fails + 1))
  grep -q "WRR_SSB_MISMATCH" "build/$first/wrr_reset_test_s1006.log" \
    || { echo "          UNEXPECTED: the state scoreboard did not flag ARB-BUG-001"; fails=$((fails + 1)); }
  rm -f "build/$first/wrr_reset_test_s1006.dat"
fi
# D6 switch (+wrr_d6_dontcare, off in every other run): it must build and
# pass, with gnt_id then unchecked on no-grant cycles. Its coverage file is
# removed, like the alternative readings'.
if [ -x "build/$first/Vtb_top" ]; then
  runs=$((runs + 1))
  printf "[%-7s] " "$first"
  scripts/run_test.sh "build/$first" wrr_smoke_test 1005 pass +wrr_d6_dontcare || fails=$((fails + 1))
  rm -f "build/$first/wrr_smoke_test_s1005.dat"
fi
# +wrr_sva_silent is for scripts/mutate.py only (such a run never passes): a
# regression log that ran with it (time-0 WRR_SVA_MODE line) fails the regression.
nsil=$(find build -path build/mut -prune -o -name "*_s*.log" -newer "$t0" -print 2>/dev/null | xargs -r grep -l "WRR_SVA_MODE.*wrr_sva_silent" | wc -l)
rm -f "$t0"
if [ "$nsil" -ne 0 ]; then echo "SVA SILENCED: $nsil regression log(s) ran with +wrr_sva_silent"; fails=$((fails + 1)); fi
echo "REGRESSION: $runs runs ($xfail tracked expected failures: FD-2, FD-3, FD-4 and FD-5 alternative readings, ARB-BUG-001 unwaived; 1 D6 don't-care run; $na not applicable, not run), $fails not as expected"
[ "$fails" -eq 0 ]
