#!/usr/bin/env bash
# Regression: every test x seed must pass, with the SRX-BUG-001 waiver on
# (applied at the scoreboard compare and counted, docs/testplan.md D7). The
# unwaived reproduction runs too, as a tracked expected failure: it must fail
# with SRX_SB_MISMATCH and with the assertion a_stop_bad_parity while the RTL
# keeps the defect.
# After the runs, the SRX_SVA_COVER counters of all passing runs are summed:
# every assertion antecedent must have been hit somewhere in the regression
# (a total of 0 fails it; sva_waived_bug001 is a defect count, not a cover,
# and is reported only).
# Exit status: 0 only if every run behaved as expected and no counter is 0.
#   regress.sh "<tests>" "<seeds>" [build dir]
set -u
cd "$(dirname "$0")/.."
tests=$1; seeds=$2; bdir=${3:-build/default}
fails=0; runs=0; logs=()
# Coverage of this regression only: a .dat left from an earlier run (another
# test list or an older build) must not be merged by cov-summary.
rm -f "$bdir"/*_s*.dat
for t in $tests; do
  for s in $seeds; do
    runs=$((runs + 1))
    scripts/run_test.sh "$bdir" "$t" "$s" pass +waive_SRX_BUG_001 || fails=$((fails + 1))
    logs+=("$bdir/${t}_s${s}.log")
  done
done
runs=$((runs + 1))
if scripts/run_test.sh "$bdir" srx_parity_b2b_test 1 fail:SRX_SB_MISMATCH; then
  if grep -q "a_stop_bad_parity" "$bdir/srx_parity_b2b_test_s1.log"; then
    echo "      a_stop_bad_parity also fired (required)"
  else
    echo "UNEXPECTED srx_parity_b2b_test: a_stop_bad_parity did not fire"; fails=$((fails + 1))
  fi
else
  fails=$((fails + 1))
fi
# FD-4 characterization: under the MAS §7.1 reading (out_byte held between
# done pulses) this RTL deviates; the strict check must keep failing while the
# RTL shifts into out_byte. If it ever passes, FD-4 changed: investigate.
runs=$((runs + 1))
# (seed 1001: its own log, separate from the passing smoke runs)
scripts/run_test.sh "$bdir" srx_smoke_test 1001 fail:SRX_SB_OUT_BYTE +srx_strict_out_byte || fails=$((fails + 1))
# Sum the assertion-antecedent counters over the regression.
# Every passing run must have printed its counter line (checker bound).
ncov=$(cat "${logs[@]}" 2>/dev/null | grep -c 'SRX_SVA_COVER ')
if [ "$ncov" -ne "${#logs[@]}" ]; then
  echo "SVA_COVER: $ncov counter lines for ${#logs[@]} runs (assertion checker not bound in every run)"; fails=$((fails + 1))
fi
zero=$(cat "${logs[@]}" 2>/dev/null | grep -oE 'SRX_SVA_COVER .*' | awk '
  { for (i = 2; i <= NF; i++) { split($i, kv, "="); sum[kv[1]] += kv[2]; if (!(kv[1] in seen)) { seen[kv[1]] = 1; order[++n] = kv[1] } } }
  END { line = "SVA_COVER_TOTAL"; z = 0
        for (i = 1; i <= n; i++) { k = order[i]; line = line " " k "=" sum[k]; if (sum[k] == 0 && k != "sva_waived_bug001") z++ }
        print line > "/dev/stderr"; print z }')
if [ "${zero:-1}" -ne 0 ]; then
  echo "SVA_COVER: $zero assertion-antecedent counter(s) never hit in the regression"; fails=$((fails + 1))
fi
echo "REGRESSION: $runs runs (2 expected failures: SRX-BUG-001, FD-4 strict out_byte), $fails not as expected"
[ "$fails" -eq 0 ]
