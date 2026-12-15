#!/usr/bin/env bash
# Regression. Every check is the MAS one: nothing is waived or switched off
# (docs/testplan.md, "Known defect handling"; readings DEC-1/DEC-2).
#
# 1. [fixed] Reference-fixed RTL (build/fixed: the supplied RTL with the
#    three docs/bugs.md fixes, scripts/fix_rtl.py): every test x seed must
#    pass. This is the passing baseline; coverage and the SVA cover totals
#    come from it.
# When the supplied build is given, also:
# 2. [bug001] the fixed RTL with SRX-BUG-001 left in: every test on the first
#    seed. Tests whose stimulus has a bad-parity frame with a good stop bit
#    (BUG_TESTS) must fail with SRX-BUG-001 and nothing else (bug_contract);
#    the others must pass. A listed test that passes fails the regression,
#    so the list cannot hide anything. Plus the SRX-BUG-001 reproduction.
# 3. [bug002], [bug003] the fixed RTL with only that bug left: its
#    reproduction must fail with its signature (and pass on [fixed]).
# 4. [supplied] the RTL as delivered, MAS readings: every test that drives
#    the DUT must fail (all three bugs; the first divergence is the frame
#    timing of SRX-BUG-002, a state mismatch in the first frame).
# 5. [supplied] the same RTL under the alternative readings it follows
#    (+srx_rtl_frame +srx_ob_shreg, srx_types.svh): then only SRX-BUG-001 is
#    left, so BUG_TESTS must fail with it alone and the others must pass.
#    This shows SRX-BUG-002 and SRX-BUG-003 are exactly those readings.
# After the runs, the SRX_SVA_COVER counters of the step-1 runs are summed:
# every assertion antecedent must have been hit (a total of 0 fails it).
# Purely directed tests (ONCE_TESTS) draw nothing from the seed: their logs
# are identical on every seed, so they run on the first seed only.
# Each result line is prefixed with its build.
# Exit status: 0 only if every run behaved as expected and no counter is 0.
#   regress.sh "<tests>" "<seeds>" <fixed dir> [<supplied dir> <bug001 dir> <bug002 dir> <bug003 dir>]
set -u
cd "$(dirname "$0")/.."
tests=$1; seeds=$2; fdir=${3:-build/fixed}; sdir=${4:-}
b1dir=${5:-build/bug001}; b2dir=${6:-build/bug002}; b3dir=${7:-build/bug003}
fails=0; runs=0; xfails=0; logs=()
bug_tests=${BUG_TESTS:-"srx_spec_example_test srx_spec_as_drawn_test srx_parity_error_test srx_stop_error_test srx_reset_test srx_invalid_b2b_test srx_line_break_test srx_noise_test srx_random_test"}
once_tests=${ONCE_TESTS:-"srx_model_selftest srx_invalid_b2b_test srx_line_break_test srx_spec_example_test srx_spec_as_drawn_test srx_all_bytes_test"}
ALT="+srx_rtl_frame +srx_ob_shreg"
read -r first_seed _ <<< "$(echo $seeds)"

# run <build dir> <tag> <test> <seed> <expect> [plusargs...]: one run, line
# prefixed with [tag]. Runs on any build but the fixed one disarm the
# coverage verdict illegal bins (+srx_cov_verdict_bins_off, srx_coverage.svh):
# the bugs violate them by design and an illegal bin would end the run before
# the checkers' report the expected-failure contract reads. Their coverage is
# never merged.
run() {
  local b=$1 tag=$2; shift 2
  [ "$b" != "$fdir" ] && set -- "$@" +srx_cov_verdict_bins_off
  runs=$((runs + 1))
  scripts/run_test.sh "$b" "$@" | sed "s|^|[$tag] |"
  [ "${PIPESTATUS[0]}" -eq 0 ] || fails=$((fails + 1))
}

# Expected-failure contract for a run that must fail with SRX-BUG-001 alone
# (a signature alone could hide a second failure):
#   1. the run reached its end-of-test report (TEST FAILED from report_phase):
#      no UVM_FATAL (timeout, sync loss) and no illegal-bin abort;
#   2. every assertion failure is a_stop_bad_parity;
#   3. no error of any kind precedes the first a_stop_bad_parity failure (the
#      first divergence is the defect; the scoreboards' later errors follow
#      from it);
#   4. the state scoreboard's first mismatch names SRX-BUG-001;
#   5. when a paired log is given: the same test and seed passed on the
#      reference-fixed RTL, which differs only by the fix.
#   bug_contract <tag> <log> [<fixed log>]
bug_contract() {
  local tag=$1 log=$2 flog=${3:-} why=""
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
  if [ -n "$flog" ]; then
    grep -q "TEST PASSED" "$flog" 2>/dev/null || why="$why paired fixed-RTL run did not pass;"
  fi
  if [ -n "$why" ]; then
    echo "[$tag] CONTRACT FAIL $(basename "$log"):$why"; fails=$((fails + 1))
  else
    echo "[$tag]       contract met: only a_stop_bad_parity, first at ${t_bug}ps, nothing earlier; state scoreboard names SRX-BUG-001${flog:+; fixed-RTL pair passed}"
  fi
}

# Coverage of this regression only: a .dat left from an earlier run (another
# test list or an older build) must not be merged by cov-summary.
rm -f "$fdir"/*_s*.dat
for t in $tests; do
  tseeds=$seeds
  case " $once_tests " in *" $t "*) tseeds=$first_seed ;; esac
  for s in $tseeds; do
    run "$fdir" fixed "$t" "$s" pass
    logs+=("$fdir/${t}_s${s}.log")
  done
done

if [ -n "$sdir" ]; then
  rm -f "$sdir"/*_s*.dat "$b1dir"/*_s*.dat "$b2dir"/*_s*.dat "$b3dir"/*_s*.dat
  nb1=0; nsup=0; nalt=0
  # 2. SRX-BUG-001 alone.
  for t in $tests; do
    case " $bug_tests " in
      *" $t "*) run "$b1dir" bug001 "$t" "$first_seed" fail:a_stop_bad_parity; nb1=$((nb1 + 1))
                bug_contract bug001 "$b1dir/${t}_s${first_seed}.log" "$fdir/${t}_s${first_seed}.log" ;;
      *)        run "$b1dir" bug001 "$t" "$first_seed" pass ;;
    esac
  done
  # SRX-BUG-001 reproduction: the frame after a bad-parity frame is lost per
  # MAS §6; the RTL receives it.
  run "$fdir" fixed srx_parity_b2b_test 1 pass
  run "$b1dir" bug001 srx_parity_b2b_test 1 fail:SRX_SB_MISMATCH; nb1=$((nb1 + 1))
  bug_contract bug001 "$b1dir/srx_parity_b2b_test_s1.log" "$fdir/srx_parity_b2b_test_s1.log"
  # 3. SRX-BUG-002 alone: the MAS §17 waveforms as drawn are misread (the
  #    START cycle drops D0), checked against the waveform labels.
  run "$b2dir" bug002 srx_spec_as_drawn_test 1 fail:SRX_SB_GOLDEN
  #    SRX-BUG-003 alone: out_byte shows the shift register between dones.
  run "$b3dir" bug003 srx_smoke_test 1 fail:SRX_SB_OUT_BYTE
  # 4. The supplied RTL, MAS readings: every DUT test fails.
  for t in $tests; do
    if [ "$t" = srx_model_selftest ]; then run "$sdir" supplied "$t" "$first_seed" pass
    else run "$sdir" supplied "$t" "$first_seed" fail:SRX_SSB_MISMATCH; nsup=$((nsup + 1)); fi
  done
  # 5. The supplied RTL under its own readings: SRX-BUG-001 alone is left.
  #    (seed 1001: logs apart from step 4's)
  for t in $tests; do
    case " $bug_tests " in
      *" $t "*) run "$sdir" supplied+alt "$t" 1001 fail:a_stop_bad_parity $ALT; nalt=$((nalt + 1))
                bug_contract supplied+alt "$sdir/${t}_s1001.log" ;;
      *)        run "$sdir" supplied+alt "$t" 1001 pass $ALT ;;
    esac
  done
  xfails=$((nb1 + 2 + nsup + nalt))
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
  echo "REGRESSION: $runs runs ($xfails expected failures on purpose: SRX-BUG-001 alone in $nb1, SRX-BUG-002 alone 1, SRX-BUG-003 alone 1, supplied RTL $nsup, supplied RTL under its own readings $nalt), $fails not as expected"
else
  echo "REGRESSION: $runs runs on $(basename "$fdir"), $fails not as expected"
fi
[ "$fails" -eq 0 ]
