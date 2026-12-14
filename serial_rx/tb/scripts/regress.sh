#!/usr/bin/env bash
# Regression: every test x seed must pass. Tests whose stimulus contains
# bad-parity frames run with the SRX-BUG-001 waiver (applied at the compare
# and counted, docs/testplan.md D7): on this RTL every such frame takes the
# defective STOP -> IDLE transition. The other tests run without it, fully
# strict. A test on the waiver list must use the waiver on at least one seed
# (otherwise it belongs off the list), so the list cannot silently grow. The
# unwaived reproduction runs too, as a tracked expected failure: it must fail
# with SRX_SB_MISMATCH and with the assertion a_stop_bad_parity while the RTL
# keeps the defect.
# After the runs, the SRX_SVA_COVER counters of all passing runs are summed:
# every assertion antecedent must have been hit somewhere in the regression
# (a total of 0 fails it; sva_waived_bug001 is a defect count, not a cover,
# and is reported only).
# Purely directed tests (ONCE_TESTS) draw nothing from the seed: their logs
# are identical on every seed, so they run on the first seed only.
# Exit status: 0 only if every run behaved as expected and no counter is 0.
#   regress.sh "<tests>" "<seeds>" [build dir]
set -u
cd "$(dirname "$0")/.."
tests=$1; seeds=$2; bdir=${3:-build/default}
fails=0; runs=0; logs=()
waived_tests=${WAIVED_TESTS:-"srx_spec_example_test srx_spec_as_drawn_test srx_parity_error_test srx_stop_error_test srx_reset_test srx_invalid_b2b_test srx_line_break_test srx_noise_test srx_random_test"}
once_tests=${ONCE_TESTS:-"srx_model_selftest srx_invalid_b2b_test srx_line_break_test srx_spec_example_test srx_spec_as_drawn_test srx_all_bytes_test"}
# Coverage of this regression only: a .dat left from an earlier run (another
# test list or an older build) must not be merged by cov-summary.
rm -f "$bdir"/*_s*.dat
for t in $tests; do
  w=""; used=0
  case " $waived_tests " in *" $t "*) w=+waive_SRX_BUG_001 ;; esac
  tseeds=$seeds
  # first seed only (the list may be space- or newline-separated)
  case " $once_tests " in *" $t "*) read -r tseeds _ <<< "$(echo $seeds)" ;; esac
  for s in $tseeds; do
    runs=$((runs + 1))
    scripts/run_test.sh "$bdir" "$t" "$s" pass $w || fails=$((fails + 1))
    logs+=("$bdir/${t}_s${s}.log")
    grep -qE 'sva_waived_bug001=[1-9]|waived_bug001=[1-9]' "$bdir/${t}_s${s}.log" && used=1
  done
  if [ -n "$w" ] && [ "$used" -eq 0 ]; then
    echo "WAIVER UNUSED $t: on the waiver list but no seed needed it (run it unwaived)"; fails=$((fails + 1))
  fi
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
# FD-1 characterization: the §17 waveforms read as normative. The test drives
# them as drawn (no START slot) and expects the labelled bytes 4b 62 4b. This
# RTL follows the §6 FSM (it receives a5 a5 b1), so the strict check must keep
# failing. (The test's frames include a bad-parity one, so the waiver is on,
# as in its passing run.)
runs=$((runs + 1))
scripts/run_test.sh "$bdir" srx_spec_as_drawn_test 1004 fail:SRX_D1_STRICT +srx_strict_frame +waive_SRX_BUG_001 || fails=$((fails + 1))
# Sum the assertion-antecedent counters over the regression.
# Every passing run must have printed one counter line per checker module
# (all SVA_UNITS bound).
SVA_UNITS=9
ncov=$(cat "${logs[@]}" 2>/dev/null | grep -c 'SRX_SVA_COVER ')
if [ "$ncov" -ne $((SVA_UNITS * ${#logs[@]})) ]; then
  echo "SVA_COVER: $ncov counter lines for ${#logs[@]} runs x $SVA_UNITS checker modules (a checker not bound in every run)"; fails=$((fails + 1))
fi
zero=$(cat "${logs[@]}" 2>/dev/null | grep -oE 'SRX_SVA_COVER .*' | awk '
  { for (i = 2; i <= NF; i++) { if (index($i, "=") == 0) continue; split($i, kv, "="); sum[kv[1]] += kv[2]; if (!(kv[1] in seen)) { seen[kv[1]] = 1; order[++n] = kv[1] } } }
  END { line = "SVA_COVER_TOTAL"; z = 0
        for (i = 1; i <= n; i++) { k = order[i]; line = line " " k "=" sum[k]; if (sum[k] == 0 && k != "sva_waived_bug001") z++ }
        print line > "/dev/stderr"; print z }')
if [ "${zero:-1}" -ne 0 ]; then
  echo "SVA_COVER: $zero assertion-antecedent counter(s) never hit in the regression"; fails=$((fails + 1))
fi
# Waiver gate over the whole regression (D7): every waived use must be
# explained by a defect signature seen on the line. Scoreboard: waived cycles
# <= SRX-BUG-001 windows (a bad-parity stop followed at once by a 0).
# Assertions: waived a_stop_bad_parity <= bad-parity frames with a good stop
# bit. Any excess fails the regression.
read -r w_sb win w_sva bp < <(cat "${logs[@]}" 2>/dev/null | grep -E '\[SRX_SB\] checked=|^SRX_SVA_COVER ' | awk '
  { for (i = 1; i <= NF; i++) { split($i, kv, "=")
      if (kv[1] == "waived_bug001") a += kv[2]; else if (kv[1] == "bug001_windows") b += kv[2]
      else if (kv[1] == "sva_waived_bug001") c += kv[2]; else if (kv[1] == "bad_parity") d += kv[2] } }
  END { print a + 0, b + 0, c + 0, d + 0 }')
echo "WAIVER_TOTAL scoreboard waived_bug001=$w_sb of bug001_windows=$win; assertions sva_waived_bug001=$w_sva of bad_parity=$bp"
if [ "$w_sb" -gt "$win" ] || [ "$w_sva" -gt "$bp" ]; then
  echo "WAIVER GATE: more waived uses than defect signatures"; fails=$((fails + 1))
fi
echo "REGRESSION: $runs runs (5 expected failures: SRX-BUG-001, FD-4 strict out_byte, FD-2 strict latency, FD-6 strict START, FD-1 strict §17 frames), $fails not as expected"
[ "$fails" -eq 0 ]
