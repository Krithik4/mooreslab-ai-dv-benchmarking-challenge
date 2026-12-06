# Serial Data Receiver

Status (2026-12-05): second iteration complete. One RTL deviation is reproduced
(`bugs.md`).

Documents:
- `testplan.md`: requirements SRX-REQ-001..011, the test list, checks, coverage closure, and decisions D1–D8.
- `bugs.md`: SRX-BUG-001, plus the §17 timing inconsistency.
- `toolchain.md`: setup, tool versions, and the Verilator rules this environment follows.

## How to run

All commands run from `tb/`.

| Command | What it does |
| --- | --- |
| `make run TEST=srx_random_test SEED=7 [WAIVE=1] [TRACE=1]` | One test; log in `build/default/<test>_s<seed>.log` |
| `make regress [SEEDS="1 7 42"]` | All tests × seeds with the SRX-BUG-001 waiver, then `srx_parity_b2b_test` without it as a tracked expected failure; nonzero exit if anything is not as expected |
| `make cov-summary` | Merges the per-run coverage files of the last regression (`build/default/merged_cov.dat`); prints per-covergroup bins, illegal-bin hits and cover-property hits |
| `make known-bug` | SRX-BUG-001 reproduction without the waiver; must fail with `SRX_SB_MISMATCH` |
| `make checkers` | RTL mutants in `build/mut/` (the original RTL is untouched); each must be caught by its intended checker. `python3 scripts/mutate.py <names>` runs a subset |
| `make evidence [STEPS=...]` | runs regress, cov-summary, known-bug and checkers in that order and writes their output to `docs/results/` (below) |

Each run passes only if the exit code is 0 and the log contains "TEST PASSED".

`WAIVE=1` adds `+waive_SRX_BUG_001` (testplan D7). The waiver applies only to the exact defect signature, and every use is counted (`waived_bug001=` in the scoreboard and `SRX_SVA_COVER` lines). Without it, any test that sends a bad-parity frame fails on SRX-BUG-001.

## Results (2026-12-05)

All results come from one `make evidence` run on the final code (JOBS=4). Its captured output is in `docs/results/`, and every number below can be checked there:

| File | Content |
| --- | --- |
| `results/regression.txt` | `make regress`: one PASS line per test × seed with the scoreboard summary, and the tracked expected failure |
| `results/runs.txt` | from each of the 36 regression logs: scoreboard summary, per-covergroup `FCOV` lines, `SRX_SVA_COVER` counters, final UVM error/warning counts |
| `results/coverage.txt` | `make cov-summary`: merged coverage, holes, illegal bins, cover properties |
| `results/known_bugs.txt` | `make known-bug`: SRX-BUG-001 reproduction and its first errors |
| `results/checkers.txt` | `make checkers`: each mutant and the error that caught it |

An earlier batch reported four mutants missed because `mutate.py` still expected assertion names from before the assertion rewrite; only the expected names were corrected, and the final run detects all nine.

| Check | Result |
| --- | --- |
| Regression (12 tests × seeds 1, 7, 42, waiver on) | **36 runs passed**; 70,079 cycles compared, 0 mismatches |
| Tracked expected failure | `srx_parity_b2b_test` without the waiver: XFAIL, `SRX_SB_MISMATCH` at cyc=44 |
| Known defect (`make known-bug`) | Fails with `SRX_SB_MISMATCH`; `a_stop_bad_parity` also fires |
| Checker efficacy | **9/9 mutants detected by the intended checker** |
| Merged functional coverage (36 runs) | `cg_frame` 362/362, `cg_wait` 17/17, `cg_reset` 19/19, `cg_hazard` 2/2 bins: **100%** |
| Illegal bins | 2 defined, 0 hit |
| Cover properties | **14/14 hit** |

Assertion antecedents (`SRX_SVA_COVER`, `srx_random_test` seed 1): done=331, start=477, data_continue=3301, stop_valid=332, stop_missing=79, bad_parity=56, wait_exit=79, wait_hold=188, reset=41, reset_in_frame=13, waived_bug001=56. In `srx_reset_test`, reset=91 and reset_in_frame=33.

SRX-BUG-001 waiver uses, by test:
- 0 in all_bytes and back_to_back, which send no bad-parity frames;
- 8 per seed in invalid_b2b;
- 1 in line_break;
- 56–79 per seed in random.

| Mutant | Fault | Test | Caught by |
| --- | --- | --- | --- |
| M1 | Data shifted MSB first | all_bytes | `SRX_SB_MISMATCH` |
| M2 | Even parity accepted | smoke | `a_stop_valid` |
| M3 | Stop bit ignored | stop_error | `a_stop_missing` |
| M4 | Only 7 data bits | smoke | `a_data_continue` |
| M5 | `done` never cleared | smoke | `a_done_one_cycle` |
| M6 | WAIT_STOP left while the line is low | stop_error | `a_wait_hold` |
| M7 | Parity not restarted at the start bit | random | `a_parity_matches` |
| M8 | Parity bit also shifted into `out_byte` | smoke | `a_done_byte` |
| M9 | Reset ignored in the STOP cycle | reset | `a_reset` |

In M2, M3, M4 and M7, the coverage illegal bins (`valid_no_done` or `invalid_done`) are also hit, which stops the run. These bins come from the independent coverage framer.

## Supplied inputs (expected in `../ref/`, not included)

| Item | Value |
| --- | --- |
| Sample | `serial-data-receiver`, id `4134b0c6-629b-45df-ae99-39139c4e7d7d`, difficulty Starter |
| Archive | `serial-data-receiver.zip` (not included in this package) |
| SHA-256 | `ee789edfee6d3089678bb3c04449c9a0ea5cd3618b2cc1fb322895408c21f995` |
| Extraction | Checked byte-identical with per-file SHA-256 |
| Files | `spec/serial_dp_mas.pdf` (12 pp), `rtl/serial_dp.sv`, `rtl/parity.sv`, `rtl/rtl.vf` |
| Top | `serial_dp` (clk, in, reset, out_byte[7:0], done) |
| Known bugs (site) | 0 (scorecards show "0 of 0") |

License: the archive has no license file. The MAS is marked "Internal Use Only – Confidential" (§1.5).

## Spec notes

Each ambiguity is resolved in `testplan.md` (D1–D8). D1 and D5 are open questions for the specification owner. Other notes:
- §6.1 labels WAIT_STOP an "Output stage", but the FSM figure uses it as the error wait state.
- §4.3 names `top_module.sv`; the supplied file is `serial_dp.sv`.

## Progress and decisions

- **2026-12-04:**
  - First environment: 10 tests, 7 mutants, per-run coverage.
  - Rated 79.9%.
- **2026-12-05:** second iteration, from the scorecard findings.
  - SVA rewritten with independent trackers, `%m` and sampled operands, and no `disable iff` (reset is checked explicitly).
  - The reference model is now pure spec. The SRX-BUG-001 exception moved to the compare, with a counted waiver.
  - Independent coverage framer; merged coverage; illegal bins.
  - New sequences: corner, invalid back-to-back, line break, and reset phase.
  - Per-test requirement lists and minimum-frame completion checks.
  - Mutants M8 and M9 added.
