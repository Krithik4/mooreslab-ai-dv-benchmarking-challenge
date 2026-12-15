#!/usr/bin/env bash
# Run one test binary and judge it by exit status and log signature.
#   run_test.sh <build_dir> <test> <seed> <expect> [extra plusargs...]
#   expect: pass               -> rc must be 0 and the log must say TEST PASSED
#           fail:<SIGNATURE>   -> rc must be nonzero and SIGNATURE must be in the log
# Lines containing " RTL: " are dropped from the log (the arbiter RTL is
# chatty; kept for symmetry across designs). +verilator+error+limit keeps a
# checker's $error from stopping the run: the failure reaches the UVM report
# through srx_sva_bridge and the test ends with its report (an illegal
# coverage bin still stops the run). Exit status: 0 = as expected.
set -u
# randomize() calls the z3 SMT solver from PATH (OSS CAD Suite).
export PATH="${OSS_CAD:-$HOME/oss-cad-suite}/bin:$PATH"
bdir=$1; test=$2; seed=$3; expect=$4; shift 4
log="$bdir/${test}_s${seed}.log"
covdat="${test}_s${seed}.dat"       # functional coverage of this run, in $bdir (scripts/cov_merge.py)
rm -f "$bdir/$covdat"
start=$(date +%s)
( cd "$bdir" && ./Vtb_top +UVM_TESTNAME="$test" +verilator+seed+"$seed" +UVM_NO_RELNOTES +verilator+error+limit+1000000 +verilator+coverage+file+"$covdat" "$@" ) 2>&1 \
  | grep -v ' RTL: ' > "$log"
rc=${PIPESTATUS[0]}
secs=$(( $(date +%s) - start ))
summary=$(grep -m1 -oE 'checked=[0-9]+ .*mismatches=[0-9]+' "$log")
# One summary line per coverage collector; joined.
cov=$(grep -oE 'cg_[a-z_]+=[0-9.]+%.*' "$log" | tr '\n' ' ')
case "$expect" in
  pass)
    if [ "$rc" -eq 0 ] && grep -q "TEST PASSED" "$log"; then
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
