#!/usr/bin/env bash
# Run one test binary and judge it by exit status and log signature.
#   run_test.sh <build_dir> <test> <seed> <expect> [extra plusargs...]
#   expect: pass               -> rc must be 0 and the log must say TEST PASSED
#           fail:<SIGNATURE>   -> rc must be nonzero and SIGNATURE must be in the log
# The RTL prints a line per combinational evaluation ("RTL: ..."); those lines
# are dropped from the log to keep it readable. Exit status: 0 = as expected.
set -u
# randomize() calls the z3 SMT solver from PATH (OSS CAD Suite).
export PATH="${OSS_CAD:-$HOME/oss-cad-suite}/bin:$PATH"
bdir=$1; test=$2; seed=$3; expect=$4; shift 4
log="$bdir/${test}_s${seed}.log"
covdat="${test}_s${seed}.dat"       # functional coverage of this run, in $bdir (scripts/cov_merge.py)
rm -f "$bdir/$covdat"
start=$(date +%s)
# ARB-BUG-001 (asynchronous reset, docs/bugs.md): every run gets the counted
# waiver +waive_ARB_BUG_001 unless WRR_WAIVE is set to empty (WRR_WAIVE= ...),
# which `make known-bug` does for its unwaived reproduction.
waive=${WRR_WAIVE-+waive_ARB_BUG_001}
( cd "$bdir" && ./Vtb_top +UVM_TESTNAME="$test" +verilator+seed+"$seed" +UVM_NO_RELNOTES \
    +verilator+coverage+file+"$covdat" $waive "$@" ) 2>&1 \
  | grep -v ' RTL: ' > "$log"
rc=${PIPESTATUS[0]}
secs=$(( $(date +%s) - start ))
summary=$(grep -m1 -oE 'checked=[0-9]+ .*mismatches=[0-9]+' "$log")
cov=$(grep -m1 -oE 'cg_cycle=.*' "$log")
case "$expect" in
  pass)
    # Every checker report fails a pass run, whatever the exit status: the
    # tier-2 modules report through UVM ([WRR_SVA]) and wrr_pin_sva through
    # $error ("WRR_SVA ..."), so neither depends on how the simulator exits.
    if [ "$rc" -eq 0 ] && grep -q "TEST PASSED" "$log" && ! grep -qE '\[WRR_SVA\]|WRR_SVA [^ ]' "$log"; then
      printf "PASS  %-26s seed=%-4s %3ss  %s  %s\n" "$test" "$seed" "$secs" "$summary" "$cov"; exit 0
    fi
    printf "FAIL  %-26s seed=%-4s rc=%s  log=%s\n" "$test" "$seed" "$rc" "$log"
    grep -m3 -E 'UVM_ERROR [^:]|UVM_FATAL [^:]|%Error|Assertion failed' "$log" | sed 's/^/      /'
    exit 1 ;;
  fail:*)
    sig=${expect#fail:}
    if [ "$rc" -ne 0 ] && grep -q "$sig" "$log"; then
      printf "XFAIL %-26s seed=%-4s rc=%s, signature %s found (expected)  log=%s\n" "$test" "$seed" "$rc" "$sig" "$log"
      grep -m2 "$sig" "$log" | sed 's/^/      /'
      exit 0
    fi
    printf "UNEXPECTED %-21s seed=%-4s rc=%s, signature %s %s  log=%s\n" "$test" "$seed" "$rc" "$sig" \
      "$(grep -q "$sig" "$log" && echo found || echo missing)" "$log"
    exit 1 ;;
esac
