#!/usr/bin/env bash
# Regression. Every check is the MAS one on every run: nothing is waived or
# switched off (docs/testplan.md, "Known defect handling").
#
# 1. Reference-fixed RTL (build/fixed: the supplied RTL with the one-line
#    SRX-BUG-001 fix, scripts/fix_rtl.py): every test x seed must pass. This
#    is the passing baseline; coverage and the SVA cover totals come from it.
# 2. Supplied RTL (build/supplied), when given: every test on the first seed.
#    Tests whose stimulus contains a bad-parity frame with a good stop bit
#    (BUG_TESTS) must fail with SRX-BUG-001 and nothing else (bug_contract
#    below); the others must pass. A listed test that passes fails the
#    regression, so the list cannot hide anything. The SRX-BUG-001
#    reproduction and the spec-reading characterizations (tracked expected
#    failures) run here too.
# After the runs, the SRX_SVA_COVER counters of the step-1 runs are summed:
# every assertion antecedent must have been hit (a total of 0 fails it).
# Purely directed tests (ONCE_TESTS) draw nothing from the seed: their logs
# are identical on every seed, so they run on the first seed only.
# Each result line is prefixed with its build ([fixed], [supplied], [sweep]).
# Exit status: 0 only if every run behaved as expected and no counter is 0.
#   regress.sh "<tests>" "<seeds>" <fixed build dir> [supplied build dir]
set -u
cd "$(dirname "$0")/.."
tests=$1; seeds=$2; fdir=${3:-build/fixed}; sdir=${4:-}
fails=0; runs=0; xfails=0; logs=()
bug_tests=${BUG_TESTS:-"srx_spec_example_test srx_spec_as_drawn_test srx_parity_error_test srx_stop_error_test srx_reset_test srx_invalid_b2b_test srx_line_break_test srx_noise_test srx_random_test"}
once_tests=${ONCE_TESTS:-"srx_model_selftest srx_invalid_b2b_test srx_line_break_test srx_spec_example_test srx_spec_as_drawn_test srx_all_bytes_test"}
read -r first_seed _ <<< "$(echo $seeds)"

# run <build dir> <test> <seed> <expect> [plusargs...]: one run, line prefixed.
# Supplied-RTL runs disarm the coverage verdict illegal bins
# (+srx_cov_verdict_bins_off, srx_coverage.svh): SRX-BUG-001 violates them by
# design and an illegal bin would end the run before the checkers' report
# the expected-failure contract reads. Their coverage is never merged.
run() {
  local b=$1; shift
  [ "$(basename "$b")" = supplied ] && set -- "$@" +srx_cov_verdict_bins_off
  runs=$((runs + 1))
  scripts/run_test.sh "$b" "$@" | sed "s|^|[$(basename "$b")] |"
  [ "${PIPESTATUS[0]}" -eq 0 ] || fails=$((fails + 1))
}

# Expected-failure contract for a supplied-RTL run that must fail with
# SRX-BUG-001 (a signature alone could hide a second failure):
#   1. the run reached its end-of-test report (TEST FAILED from report_phase):
#      no UVM_FATAL (timeout, sync loss) and no illegal-bin abort;
#   2. every assertion failure is a_stop_bad_parity;
#   3. no error of any kind precedes the first a_stop_bad_parity failure (the
#      first divergence is the defect; the scoreboards' later errors follow
#      from it);
#   4. the state scoreboard's first mismatch names SRX-BUG-001;
#   5. the same test and seed passed on the reference-fixed RTL, which
#      differs only by the fix.
#   bug_contract <supplied log> <fixed log>
bug_contract() {
  local log=$1 flog=$2 why=""
  grep -q "TEST FAILED:" "$log" || why="$why no end-of-test report;"
  grep -qE '^UVM_FATAL ' "$log" && why="$why UVM_FATAL;"
  grep -q "Illegal bin" "$log" && why="$why illegal-bin abort;"
  grep '\[SRX_SVA\]' "$log" | grep -vq 'a_stop_bad_parity' && why="$why an assertion other than a_stop_bad_parity failed;"
  local t_bug t_first
  t_bug=$(grep -m1 'a_stop_bad_parity' "$log" | sed -nE 's/.*@ ([0-9]+):.*/\1/p')
  t_first=$(grep -E '^UVM_ERROR ' "$log" | sed -nE 's/.*@ ([0-9]+):.*/\1/p' | sort -n | head -1)
  if [ -z "$t_bug" ] || [ -z "$t_first" ] || [ "$t_first" -lt "$t_bug" ]; then
    why="$why first error (${t_first:-none}) before the first a_stop_bad_parity (${t_bug:-none});"
  fi
  grep -m1 'SRX_SSB_MISMATCH' "$log" | grep -q 'SRX-BUG-001' || why="$why first state mismatch does not name SRX-BUG-001;"
  grep -q "TEST PASSED" "$flog" 2>/dev/null || why="$why paired fixed-RTL run did not pass;"
  if [ -n "$why" ]; then
    echo "[supplied] CONTRACT FAIL $(basename "$log"):$why"; fails=$((fails + 1))
  else
    echo "[supplied]       contract met: only a_stop_bad_parity, first at ${t_bug}ps, nothing earlier; state scoreboard names SRX-BUG-001; fixed-RTL pair passed"
  fi
}

# Coverage of this regression only: a .dat left from an earlier run (another
# test list or an older build) must not be merged by cov-summary.
rm -f "$fdir"/*_s*.dat
for t in $tests; do
  tseeds=$seeds
  case " $once_tests " in *" $t "*) tseeds=$first_seed ;; esac
  for s in $tseeds; do
    run "$fdir" "$t" "$s" pass
    logs+=("$fdir/${t}_s${s}.log")
  done
done

if [ -n "$sdir" ]; then
  rm -f "$sdir"/*_s*.dat
  for t in $tests; do
    case " $bug_tests " in
      *" $t "*) run "$sdir" "$t" "$first_seed" fail:a_stop_bad_parity; xfails=$((xfails + 1))
                bug_contract "$sdir/${t}_s${first_seed}.log" "$fdir/${t}_s${first_seed}.log" ;;
      *)        run "$sdir" "$t" "$first_seed" pass ;;
    esac
  done
  # SRX-BUG-001 reproduction: the frame after a bad-parity frame is lost per
  # MAS §6; the supplied RTL receives it. It must fail with the scoreboard and
  # with a_stop_bad_parity on the supplied RTL, and pass on the fixed one.
  run "$fdir" srx_parity_b2b_test 1 pass
  run "$sdir" srx_parity_b2b_test 1 fail:SRX_SB_MISMATCH; xfails=$((xfails + 1))
  bug_contract "$sdir/srx_parity_b2b_test_s1.log" "$fdir/srx_parity_b2b_test_s1.log"
  # FD-4 characterization: under the MAS §7.1 reading (out_byte held between
  # done pulses) this RTL deviates; the strict check must keep failing while
  # the RTL shifts into out_byte. If it ever passes, FD-4 changed: investigate.
  # (seed 1001: its own log, separate from the passing smoke runs)
  run "$sdir" srx_smoke_test 1001 fail:SRX_SB_OUT_BYTE +srx_strict_out_byte
  # FD-2/FD-5 characterization: the spec-literal 10-cycle latency. This RTL
  # follows the §6 FSM (12 cycles), so the strict check must keep failing.
  run "$sdir" srx_smoke_test 1002 fail:SRX_SB_LATENCY +srx_strict_latency
  # The same MAS 10-cycle reading (SRX-REQ-012/013) on back-to-back traffic
  # and on the constrained-random mix, on the reference-fixed RTL: the
  # throughput figure and every frame kind, not one smoke run only.
  run "$fdir" srx_back_to_back_test 1005 fail:SRX_SB_LATENCY +srx_strict_latency
  run "$fdir" srx_random_test 1006 fail:SRX_SB_LATENCY +srx_strict_latency
  # FD-6 characterization: §6.1 "START: Validates start bit" read literally (a
  # START slot with the line high is a false start). This RTL ignores the line
  # in START (the §6 diagram), so frames with the slot high must keep failing.
  # srx_all_bytes_test alternates the slot value.
  run "$sdir" srx_all_bytes_test 1003 fail:SRX_SB_MISMATCH +srx_strict_start
  # FD-1 characterization: the §17 waveforms read as normative. The test
  # drives them as drawn (no START slot) and expects the labelled bytes
  # 4b 62 4b. The RTL follows the §6 FSM (it receives a5 a5 b1), so the strict
  # check must keep failing. Its frames include a bad-parity one, so it runs
  # on the fixed RTL, where only the FD-1 reading can make it fail.
  run "$fdir" srx_spec_as_drawn_test 1004 fail:SRX_D1_STRICT +srx_strict_frame
  xfails=$((xfails + 6))
fi

# Sum the assertion-antecedent counters over the passing baseline runs.
# Every run must have printed one counter line per checker module (all
# SVA_UNITS bound).
SVA_UNITS=9
ncov=$(cat "${logs[@]}" 2>/dev/null | grep -c 'SRX_SVA_COVER ')
if [ "$ncov" -ne $((SVA_UNITS * ${#logs[@]})) ]; then
  echo "SVA_COVER: $ncov counter lines for ${#logs[@]} runs x $SVA_UNITS checker modules (a checker not bound in every run)"; fails=$((fails + 1))
fi
zero=$(cat "${logs[@]}" 2>/dev/null | grep -oE 'SRX_SVA_COVER .*' | awk '
  { for (i = 2; i <= NF; i++) { if (index($i, "=") == 0) continue; split($i, kv, "="); sum[kv[1]] += kv[2]; if (!(kv[1] in seen)) { seen[kv[1]] = 1; order[++n] = kv[1] } } }
  END { line = "SVA_COVER_TOTAL"; z = 0
        for (i = 1; i <= n; i++) { k = order[i]; line = line " " k "=" sum[k]; if (sum[k] == 0) z++ }
        print line > "/dev/stderr"; print z }')
if [ "${zero:-1}" -ne 0 ]; then
  echo "SVA_COVER: $zero assertion-antecedent counter(s) never hit in the regression"; fails=$((fails + 1))
fi
if [ -n "$sdir" ]; then
  echo "REGRESSION: $runs runs ($xfails expected failures on purpose: SRX-BUG-001 on the supplied RTL in $((xfails - 6)) runs, FD-4 strict out_byte, FD-2/FD-5 strict latency x3, FD-6 strict START, FD-1 strict §17 frames), $fails not as expected"
else
  echo "REGRESSION: $runs runs on $(basename "$fdir"), $fails not as expected"
fi
[ "$fails" -eq 0 ]
