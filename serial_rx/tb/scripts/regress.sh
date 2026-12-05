#!/usr/bin/env bash
# Regression: every test x seed must pass, with the SRX-BUG-001 waiver on.
# Exit status: 0 only if every run passed.
#   regress.sh "<tests>" "<seeds>"
set -u
cd "$(dirname "$0")/.."
tests=$1; seeds=$2
fails=0; runs=0
for t in $tests; do
  for s in $seeds; do
    runs=$((runs + 1))
    scripts/run_test.sh build/default "$t" "$s" pass +waive_SRX_BUG_001 || fails=$((fails + 1))
  done
done
echo "REGRESSION: $runs runs, $fails failed"
[ "$fails" -eq 0 ]
