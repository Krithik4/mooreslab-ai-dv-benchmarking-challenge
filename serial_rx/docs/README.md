# Serial Data Receiver

Status (2026-12-04): baseline environment complete. One RTL deviation is reproduced
(`bugs.md`). Not yet packaged or submitted.

Documents: `testplan.md` (requirements SRX-REQ-001..011, checks, coverage,
decisions D1–D7) and `bugs.md` (SRX-BUG-001, plus the §17 timing inconsistency).

## How to run

Prerequisites, toolchain and known Verilator limitations are the same as for the
arbiter (see `../../arbiter/docs/README.md`: OSS CAD Suite, plus the UVM package
from the Verilator source tree). All commands run from `serial_rx/tb`.

| Command | What it does |
| --- | --- |
| `make run TEST=srx_random_test SEED=7 [WAIVE=1] [TRACE=1]` | one test; log in `build/default/<test>_s<seed>.log` |
| `make regress [SEEDS="1 7 42"]` | all tests × seeds with the SRX-BUG-001 waiver; nonzero exit on any failure |
| `make known-bug` | SRX-BUG-001 reproduction without the waiver; must fail with `SRX_SB_MISMATCH` |
| `make checkers` | RTL mutants in `build/mut/` (the original RTL is untouched); each must be caught by its intended checker |

Each run passes only if the exit code is 0 and the log contains "TEST PASSED".
`WAIVE=1` adds `+waive_SRX_BUG_001` (testplan D7). Without it, any test that
sends a bad-parity frame fails on SRX-BUG-001.

## Results (2026-12-04)

All runs were made from the same code, in one batch (852 s).

| Check | Command | Result |
| --- | --- | --- |
| Regression | `make regress` (10 tests × seeds 1, 7, 42, waiver on) | **30 runs, 0 failed**; 62,260 cycles compared, 0 mismatches |
| Checker efficacy | `make checkers` | **7/7 mutants detected by the intended checker** |
| Known defect | `make known-bug` | `srx_parity_b2b_test` fails with `SRX_SB_MISMATCH`; `a_stop_bad_parity` also fires |

Coverage per run (instance coverage; this tool does not merge runs):
- **`cg_frame`:** 87.7% in `srx_all_bytes_test`, where all 256 data values are received, and 71.6–74.4% in `srx_random_test`.
- **`cg_wait`:** 100% in the stop-error, noise and random tests.
- **`cg_reset`:** 100% in `srx_reset_test`, where a reset lands in all six FSM phases.

Assertion antecedents (`SRX_SVA_COVER`, `srx_random_test` seed 1): start=481,
valid=322, stop_missing=69, bad_parity=89, wait_hold=184, waived_bug001=89. In
`srx_reset_test`, reset_in_frame=7.

| Mutant | Fault | Test | Caught by |
| --- | --- | --- | --- |
| M1 | data shifted MSB first | all_bytes | `SRX_SB_MISMATCH` |
| M2 | even parity accepted | smoke | `SRX_SB_MISMATCH` |
| M3 | stop bit ignored | stop_error | `a_done_after_stop` |
| M4 | only 7 data bits | smoke | `a_frame_sequence` |
| M5 | `done` never cleared | smoke | `a_done_one_cycle` |
| M6 | WAIT_STOP left while the line is low | stop_error | `a_wait_hold` |
| M7 | parity not restarted at the start bit | random | `SRX_SB_MISMATCH` |

## Supplied inputs (`../ref/`)

| Item | Value |
| --- | --- |
| Sample | `serial-data-receiver`, id `4134b0c6-629b-45df-ae99-39139c4e7d7d`, difficulty Starter |
| Archive | `serial-data-receiver.zip` (kept locally in `ref/` and ignored by Git) |
| SHA-256 | `ee789edfee6d3089678bb3c04449c9a0ea5cd3618b2cc1fb322895408c21f995` |
| Obtained | 2026-12-04 through the user's account. Extraction checked byte-identical with per-file SHA-256 |
| Files | `spec/serial_dp_mas.pdf` (12 pp), `rtl/serial_dp.sv`, `rtl/parity.sv`, `rtl/rtl.vf` |
| Top | `serial_dp` (clk, in, reset, out_byte[7:0], done) |
| Known bugs (site) | 0 (scorecards show "0 of 0") |

License: the archive has no license file. The MAS is marked "Internal Use Only – Confidential" (§1.5).

## Spec notes

Each ambiguity is resolved in `testplan.md` (D1–D7). Other notes:
- §6.1 labels WAIT_STOP an "Output stage", but the FSM figure uses it as the error wait state.
- §4.3 names `top_module.sv`; the supplied file is `serial_dp.sv`.
