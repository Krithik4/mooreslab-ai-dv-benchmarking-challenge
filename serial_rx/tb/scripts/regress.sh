#!/usr/bin/env bash
# Regression: every test x seed must pass. The model follows the testplan
# decisions (D1-D12). One waiver: the tests listed in waived_bug001.txt run
# with +waive_SRX_BUG_001 (the RTL's STOP -> IDLE after a bad-parity frame is
# accepted instead of the MAS §6 STOP -> WAIT_STOP); its uses are counted
# below, and srx_parity_b2b_test runs without it as the bug's tracked expected
# failure. Every alternative reading of a spec conflict also runs as a
# tracked expected failure with its own signature (FD-2/5, FD-4, FD-6).
# After the runs, the SRX_SVA_COVER counters of all passing runs are summed:
# every assertion antecedent must have been hit somewhere in the regression
# (a total of 0 fails it).
# Purely directed tests (ONCE_TESTS) draw nothing from the seed: their logs
# are identical on every seed, so they run on the first seed only.
# Exit status: 0 only if every run behaved as expected and no counter is 0.
#   regress.sh "<tests>" "<seeds>" [build dir]
set -u
cd "$(dirname "$0")/.."
tests=$1; seeds=$2; bdir=${3:-build/default}
fails=0; runs=0; logs=(); wlogs=()
once_tests=${ONCE_TESTS:-"srx_model_selftest srx_invalid_b2b_test srx_line_break_test srx_spec_example_test srx_spec_as_drawn_test srx_all_bytes_test srx_parity_b2b_test"}
# Coverage of this regression only: a .dat left from an earlier run (another
# test list or an older build) must not be merged by cov-summary.
rm -f "$bdir"/*_s*.dat
for t in $tests; do
  tseeds=$seeds
  # first seed only (the list may be space- or newline-separated)
  case " $once_tests " in *" $t "*) read -r tseeds _ <<< "$(echo $seeds)" ;; esac
  for s in $tseeds; do
    runs=$((runs + 1))
    w=""; grep -qx "$t" scripts/waived_bug001.txt && { w="+waive_SRX_BUG_001"; wlogs+=("$bdir/${t}_s${s}.log"); }
    scripts/run_test.sh "$bdir" "$t" "$s" pass $w || fails=$((fails + 1))
    logs+=("$bdir/${t}_s${s}.log")
  done
done
# SRX-BUG-001 (tracked expected failure): without the waiver, the MAS §6 edge
# STOP -> WAIT_STOP on bad parity is required. This RTL returns to IDLE, so
# the frame right after a bad-parity frame must keep failing, in the
# scoreboard and in a_stop_bad_parity. (seed 1004: its own log.)
runs=$((runs + 1))
if scripts/run_test.sh "$bdir" srx_parity_b2b_test 1004 fail:SRX_SB_MISMATCH; then
  if grep -q "a_stop_bad_parity" "$bdir/srx_parity_b2b_test_s1004.log"; then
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
# FD-2/FD-5 characterization: the spec-literal 10-cycle latency. This RTL
# follows the §6 FSM (12 cycles), so the strict check must keep failing.
runs=$((runs + 1))
scripts/run_test.sh "$bdir" srx_smoke_test 1002 fail:SRX_SB_LATENCY +srx_strict_latency || fails=$((fails + 1))
# FD-6 characterization: §6.1 "START: Validates start bit" read literally (a
# START slot with the line high is a false start). This RTL ignores the line in
# START (the §6 diagram), so frames with the slot high must keep failing.
# srx_all_bytes_test alternates the slot value.
runs=$((runs + 1))
scripts/run_test.sh "$bdir" srx_all_bytes_test 1003 fail:SRX_SB_MISMATCH +srx_strict_start || fails=$((fails + 1))
# Sum the assertion-antecedent counters over the regression.
# Every passing run must have printed its counter line (checker bound).
ncov=$(cat "${logs[@]}" 2>/dev/null | grep -c 'SRX_SVA_COVER ')
if [ "$ncov" -ne "${#logs[@]}" ]; then
  echo "SVA_COVER: $ncov counter lines for ${#logs[@]} runs (assertion checker not bound in every run)"; fails=$((fails + 1))
fi
zero=$(cat "${logs[@]}" 2>/dev/null | grep -oE 'SRX_SVA_COVER .*' | awk '
  { for (i = 2; i <= NF; i++) { split($i, kv, "="); sum[kv[1]] += kv[2]; if (!(kv[1] in seen)) { seen[kv[1]] = 1; order[++n] = kv[1] } } }
  END { line = "SVA_COVER_TOTAL"; z = 0
        for (i = 1; i <= n; i++) { k = order[i]; line = line " " k "=" sum[k]; if (sum[k] == 0) z++ }
        print line > "/dev/stderr"; print z }')
if [ "${zero:-1}" -ne 0 ]; then
  echo "SVA_COVER: $zero assertion-antecedent counter(s) never hit in the regression"; fails=$((fails + 1))
fi
# Coverage framer vs model (srx_env): every passing run must report agreement.
nx=$(cat "${logs[@]}" 2>/dev/null | grep -c 'SRX_COV_XCHECK\] framer and model agree')
if [ "$nx" -ne "${#logs[@]}" ]; then
  echo "COV_XCHECK: $nx agreement lines for ${#logs[@]} runs"; fails=$((fails + 1))
fi
# Bad-parity frames followed at once by a start bit (the SRX-BUG-001 case).
cat "${logs[@]}" 2>/dev/null | grep -E '\[SRX_SB\] checked=' | awk '
  { for (i = 1; i <= NF; i++) { split($i, kv, "="); if (kv[1] == "bad_parity_stops") a += kv[2]; else if (kv[1] == "bp_restart") b += kv[2] } }
  END { print "BAD_PARITY_TOTAL bad_parity_stops=" a + 0 " bp_restart=" b + 0 }'
# Waiver uses: every bad-parity frame of a waived run took the RTL's edge.
cat "${wlogs[@]}" 2>/dev/null | grep -E '\[SRX_SB\] checked=' | awk -v n="${#wlogs[@]}" '
  { for (i = 1; i <= NF; i++) { split($i, kv, "="); if (kv[1] == "bad_parity_stops") a += kv[2]; else if (kv[1] == "bp_restart") b += kv[2] } }
  END { print "WAIVER SRX-BUG-001: " n " runs waived; " a + 0 " bad-parity frames took the RTL edge STOP -> IDLE, " b + 0 " of them followed at once by a start bit (received; lost under MAS §6)" }'
echo "REGRESSION: $runs runs (4 expected failures: SRX-BUG-001 unwaived, FD-4 strict out_byte, FD-2 strict latency, FD-6 strict START), $fails not as expected"
[ "$fails" -eq 0 ]
