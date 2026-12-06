#!/usr/bin/env bash
# Regression: every test x seed must pass, with the SRX-BUG-001 waiver on
# (applied at the scoreboard compare and counted, docs/testplan.md D7). The
# unwaived reproduction runs too, as a tracked expected failure: it must fail
# with SRX_SB_MISMATCH while the RTL keeps the defect.
# Exit status: 0 only if every run behaved as expected.
#   regress.sh "<tests>" "<seeds>"
set -u
cd "$(dirname "$0")/.."
tests=$1; seeds=$2
fails=0; runs=0
# Coverage of this regression only: a .dat left from an earlier run (another
# test list or an older build) must not be merged by cov-summary.
rm -f build/default/*_s*.dat
for t in $tests; do
  for s in $seeds; do
    runs=$((runs + 1))
    scripts/run_test.sh build/default "$t" "$s" pass +waive_SRX_BUG_001 || fails=$((fails + 1))
  done
done
runs=$((runs + 1))
scripts/run_test.sh build/default srx_parity_b2b_test 1 fail:SRX_SB_MISMATCH || fails=$((fails + 1))
echo "REGRESSION: $runs runs (1 expected failure: SRX-BUG-001), $fails not as expected"
[ "$fails" -eq 0 ]
