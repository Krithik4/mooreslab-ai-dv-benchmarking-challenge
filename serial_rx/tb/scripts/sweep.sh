#!/usr/bin/env bash
# Seed sweep: every regression test on fresh seeds, in addition to the fixed
# gating seeds 1, 7, 42 (kept fixed so results are reproducible).
# Policy (docs/testplan.md, "Seeds"): each evidence run adds N seeds derived
# from the UTC date, so every day explores new random choices; any seed that
# fails is reproduced with `make run TEST=<test> SEED=<seed>` and added
# to the gating list once its cause is fixed or recorded.
# Runs in build/sweep (a link to the reference-fixed RTL binary), so the sweep's coverage
# files never mix with the gating regression's.
#   sweep.sh "<tests>" [N]          SWEEP_SEEDS="..." overrides the derived seeds
set -u
cd "$(dirname "$0")/.."
tests=$1; n=${2:-5}
base=$(( $(date -u +%Y%m%d) % 100000 ))
seeds=${SWEEP_SEEDS:-$(for k in $(seq 1 "$n"); do echo $(( (base * 7919 + k * 104729) % 1000000 + 100 )); done)}
mkdir -p build/sweep
ln -sf ../fixed/Vtb_top build/sweep/Vtb_top
echo "seeds: $(echo $seeds)"
scripts/regress.sh "$tests" "$seeds" build/sweep
