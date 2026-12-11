#!/usr/bin/env bash
# Regression: every test x seed must pass. Old coverage files are removed
# first, so `make cov-summary` merges exactly this regression.
# Exit status: 0 only if every run passed.
#   regress.sh "<tests>" "<seeds>" "<extra plusargs>"
set -u
cd "$(dirname "$0")/.."
tests=$1; seeds=$2; extra=$3
fails=0; runs=0; waived=0
make --no-print-directory build || { echo "BUILD FAILED"; exit 1; }
rm -f build/default/*_s*.dat
for t in $tests; do
  for s in $seeds; do
    runs=$((runs + 1))
    # shellcheck disable=SC2086
    out=$(scripts/run_test.sh build/default "$t" "$s" pass $extra) || fails=$((fails + 1))
    echo "$out"
    case "$out" in WAIVED*) waived=$((waived + 1)) ;; esac
  done
done
echo "REGRESSION: $runs runs, $fails failed, $waived passed only with a waived defect (WAIVED)"
[ "$fails" -eq 0 ]
