# Serial Data Receiver

Status (2026-12-15): **verification complete under the recorded decisions**
(`testplan.md`, DEC-1..3, sign-off criteria). The supplied RTL is not signed
off: it has three defects, each reproduced alone and reported with a fix in
`bugs.md`. A bad-parity frame returns to IDLE instead of WAIT_STOP
(SRX-BUG-001). START takes no bit, so every frame is received one bit late
and `done` comes one cycle after the stated 10 cycles (SRX-BUG-002). And
`out_byte` shows the shift register instead of holding the delivered byte
(SRX-BUG-003). One MAS figure no receiver can meet (§12.1, 1 byte every 10
cycles with an 11-bit frame) is an erratum request (ISSUE-001).

Documents:
- `testplan.md`: scope and strategy, requirements SRX-REQ-001..018, the test list, coverage closure, decisions D1–D14 and DEC-1..3 (conflicting MAS statements: the reading checked, why, and the tracked alternative) with the spec sentences they rest on quoted, and sign-off criteria.
- `bugs.md`: SRX-BUG-001/002/003, each reproduced on an RTL copy with only that bug left in and passing on the reference-fixed copy; ISSUE-001.
- `toolchain.md`: setup, tool versions, and the Verilator rules this environment follows.

## How to run

All commands run from `tb/`.

| Command | What it does |
| --- | --- |
| `make run TEST=srx_random_test SEED=7 [RTL=supplied] [TRACE=1]` | One test on the reference-fixed RTL (default; log in `build/fixed/<test>_s<seed>.log`) or on the supplied RTL (`build/supplied/`) |
| `make regress [SEEDS="1 7 42"]` | All tests × seeds on the reference-fixed RTL (must pass, every check on); then each bug alone on its one-bug copy (`build/bug001`: every test on seed 1, the 9 tests with bad-parity frames failing with SRX-BUG-001 alone, and the reproduction; `bug002`, `bug003`: the reproduction), every test on the supplied RTL (each that drives it must fail), and every test on the supplied RTL under its own readings (`+srx_rtl_frame +srx_ob_shreg`: only SRX-BUG-001 left); nonzero exit if anything is not as expected. Nothing is waived |
| `make cov-summary` | Merges the per-run coverage files of the last regression (`build/fixed/merged_cov.dat`, plus the sweep and xinit builds; `make regress` deletes older ones first); prints per-covergroup bins, holes, key clashes (bins from a stale build), illegal-bin hits and cover-property hits |
| `make plan-csv` | Regenerates `docs/testplan_requirements.csv` and `docs/testplan_tests.csv` from the test plan's tables and checks that the requirement table, the test table and every test's `reqs()` name the same requirement-test links (`scripts/plan_csv.py --check` also reports a stale copy) |
| `make known-bug` | each bug alone: SRX-BUG-001 (`srx_parity_b2b_test` must fail with `SRX_SB_MISMATCH`, `a_stop_bad_parity` and `SRX_SSB_MISMATCH`), SRX-BUG-002 (`srx_spec_as_drawn_test`: `SRX_SB_GOLDEN`), SRX-BUG-003 (`srx_smoke_test`: `SRX_SB_OUT_BYTE` and `a_out_byte_hold`); the same runs must pass on the reference-fixed RTL |
| `make sweep [SWEEP_N=5] [SWEEP_SEEDS="..."]` | every regression test on fresh seeds derived from the UTC date (seed policy: testplan, "Stimulus, timing and completion"); runs in `build/sweep` |
| `make checkers` | mutants of the reference-fixed RTL in `build/mut/` (the original RTL is untouched); each must be caught by its intended checker, and the log lists every other checker that fired; then the stimulus-contract fault (`srx_env_sva`). `python3 scripts/mutate.py <names>` runs a subset (`env` for the stimulus check only) |
| `make xinit` | a build with `--x-assign unique --x-initial unique`: three tests on five seeds with every register starting at a random value must pass (the reset sets all state); an RTL copy whose reset leaves `state` alone must fail with `a_reset` |
| `make sva-standalone` | compiles the nine checker modules, the frame tracker and the supplied RTL without the UVM package, in their default form (failures are `$error`; this bench opts into UVM errors with `+define+SRX_SVA_UVM`), showing the checkers bind into any environment |
| `make evidence [STEPS=...]` | runs regress, cov-summary, known-bug, plan-csv, sweep, xinit, sva-standalone and checkers in that order and writes their output to `docs/results/` (below) |

Each run passes only if the exit code is 0 and the log contains "TEST PASSED".
Alternative readings (plusargs, for the alternative-reading runs only):
`+srx_rtl_frame` gives the model, scoreboard, framer, stimulus and timing
assertions a START cycle that takes no bit (12-cycle frame);
`+srx_ob_shreg` lets `out_byte` show the shift register between `done` pulses
(testplan DEC-1, DEC-2). The assertions compile without UVM by default; this
bench builds them with `+define+SRX_SVA_UVM` so failures are UVM errors.

Builds (testplan D7, "Known defect handling"): `build/fixed` uses `build/fixed_rtl/`, which `scripts/fix_rtl.py` makes from `../ref/rtl` with the three fixes from `bugs.md`, each changed line marked `[FIX SRX-BUG-00n]` (`diff ../ref/rtl/serial_dp.sv build/fixed_rtl/serial_dp.sv` shows them); `build/bug00n` leaves only that bug in (`fix_rtl.py --keep BUG-00n`); `build/supplied` uses `../ref/rtl` as delivered. Every check is the same on all of them, and nothing in the environment recognizes a defect or adapts to it.

## Results (2026-12-15)

All results come from one `make evidence` run on the submitted code (GitHub Actions, `evidence.yml`, source revision `78c1419`); its captured output is in `docs/results/`, and every number below can be checked there. Each file's header gives the command, date, simulator and source revision.

| File | Content |
| --- | --- |
| `results/regression.txt` | `make regress`: one line per run, prefixed with its build (`[fixed]`, `[bug001]`, `[bug002]`, `[bug003]`, `[supplied]`, `[supplied+alt]` = the supplied RTL under its own readings), the expected-failure contract result of each SRX-BUG-001 run, and the `SVA_COVER_TOTAL` line |
| `results/logs/` | the full simulation log of every test on seed 1 on each build (`fixed_`, `bug001_`, `supplied_` + `<test>_s1.log`; `bug002_`, `bug003_` for their reproductions; `supplied-alt_<test>_s1001.log`) |
| `results/runs.txt` | from each passing regression log: the test's requirement list and seed, scoreboard and state-scoreboard summaries, target-event checks (`SRX_TEST_EVENTS`), per-covergroup `FCOV` lines, the assertion modules' `SRX_SVA_COVER` counters, driver idle cycles, final UVM error/warning counts |
| `results/plan_check.txt` | `make plan-csv`: the requirement table, the test table and the tests' `reqs()` agree |
| `results/seed_sweep.txt` | `make sweep`: the regression tests on five fresh seeds (reference-fixed RTL), with the seeds used |
| `results/coverage.txt` | `make cov-summary`: merged coverage, holes, illegal bins, cover properties |
| `results/known_bugs.txt` | `make known-bug`: each bug alone on its one-bug copy (expected failure) and the same runs on the reference-fixed RTL (pass) |
| `results/xinit.txt` | `make xinit`: the random-initial-state runs and the missing-reset mutant |
| `results/sva_standalone.txt` | `make sva-standalone`: the checker modules compiled with the RTL and no UVM package |
| `results/checkers.txt` | `make checkers`: each mutant of the reference-fixed RTL, the error that caught it, every checker that fired, and the stimulus-contract fault check |

| Check | Result |
| --- | --- |
| Regression accounting | **70 runs, every outcome as expected**: 37 pass, 33 expected failures (each listed by build in `regression.txt`) |
| Reference-fixed RTL (7 tests × seeds 1, 7, 42, the 6 seed-invariant tests × seed 1, plus the SRX-BUG-001 reproduction) | **28 runs pass**, each with its minimum frames and target events: 66,584 cycles compared by the scoreboard, 2,777 frames received, 0 mismatches. 647 bad-parity frames with a good stop bit went to WAIT_STOP as MAS §6 requires; 111 start bits arrived at once after one and were ignored (`start_in_wait=`) |
| State scoreboard (`SRX_SSB`: the RTL's `state` and `odd_parity` against its own §6 model, every cycle) | 66,584 cycles compared, `odd_parity` checked at 4,469 STOP cycles, 0 mismatches; 946 reset cycles |
| Each bug alone (`build/bug00n`) | `bug001`: 10 expected failures (the 9 tests with a bad-parity frame and a good stop bit, each meeting the expected-failure contract, and the reproduction), 4 pass; `bug002`: `srx_spec_as_drawn_test` fails with `SRX_SB_GOLDEN` (received `a5 a5 b1` for the §17 labels `4b 62 4b`); `bug003`: `srx_smoke_test` fails with `SRX_SB_OUT_BYTE` at cyc=9 |
| Supplied RTL (every test, seed 1) | 12 tests that drive the DUT fail, each first with `SRX_SSB_MISMATCH` in the first frame (e.g. `srx_smoke_test` cyc=13: DATA one cycle too long, SRX-BUG-002); `srx_model_selftest` (no DUT) passes |
| Supplied RTL under its own readings (`+srx_rtl_frame +srx_ob_shreg`, seed 1001) | 9 tests fail with SRX-BUG-001 alone, each meeting the expected-failure contract; 4 pass: SRX-BUG-002 and -003 are exactly those two readings |
| Known bugs (`make known-bug`) | bug001: `srx_parity_b2b_test` fails with `SRX_SB_MISMATCH`, bug002: `srx_spec_as_drawn_test` fails with `SRX_SB_GOLDEN`, bug003: `srx_smoke_test` fails with `SRX_SB_OUT_BYTE`; the same 3 runs pass on the reference-fixed RTL. SRX-BUG-001: `SRX_SB_MISMATCH` at cyc=41 (frame 0x4b received where MAS §6 ignores it) |
| Latency (SRX-REQ-012, DEC-1) | `done` seen 11 edges after the start-bit sample (10 cycles after the start bit) on every frame: `latency_ok=2776` equals the assertions' `done=2776` |
| Throughput (SRX-REQ-013, DEC-3) | back-to-back frames: `done` pulses exactly one frame time (11 cycles) apart in 1,076 cases, never closer (`a_done_spacing`); §12.1's 10 cycles is ISSUE-001 |
| `out_byte` between `done` pulses (SRX-REQ-014/015, DEC-2) | 62,550 cycles checked by the scoreboard (57,312 holding the delivered byte, 5,238 after a reset before the first `done`), 0 errors; `a_out_byte_hold` held 62,872 times (1,643 after a rejected frame) |
| Assertion antecedents | every `SRX_SVA_COVER` counter non-zero over the regression (`SVA_COVER_TOTAL` in `regression.txt`); the regression fails otherwise |
| Seed sweep (fresh seeds 75872, 180601, 285330, 866414, 971143) | **41 runs pass** on the reference-fixed RTL |
| Uninitialized state (`make xinit`) | **15/15 runs pass** with every register starting at a random value; the RTL copy whose reset leaves `state` alone fails with `a_reset` |
| Merged functional coverage (reference-fixed RTL) | `cg_arc` 10/10, `cg_bc_data` 26/26, `cg_bc_entry` 5/5, `cg_bc_exit` 6/6, `cg_cycle` 8/8, `cg_dwell` 4/4, `cg_frame` 380/380, `cg_hazard` 3/3, `cg_ob` 10/10, `cg_out` 24/24, `cg_pck_event` 11/11, `cg_pck_feed` 16/16, `cg_pck_verdict` 8/8, `cg_reset` 90/90, `cg_reset_from` 6/6, `cg_state` 8/8, `cg_stop_exit` 7/7, `cg_wait` 20/20: **100%**; 18 illegal bins, 0 hit; 0 key clashes |
| Cover properties | **50/50 hit** over the nine assertion modules (`a_outputs_known` found `done` and `out_byte` known on 65,648 cycles after the first reset) |
| Checker efficacy (`make checkers`) | **20/20 mutants of the reference-fixed RTL detected by the intended checker**; the scoreboard also fired on 13/20, the state scoreboard on 7/20 (M6, M7, M9, M14, M15, M17, M20), an illegal coverage bin on 17/20 (table below). Stimulus-contract fault (`srx_env_sva`, injected by `srx_fault_driver`): **1/1** |

| Mutant | Fault | Test | Caught by (intended checker) | Every checker class that fired (`checkers.txt`) |
| --- | --- | --- | --- | --- |
| M1 | data bits 1..7 shifted MSB first instead of LSB first, so the delivered byte is wrong (SRX-REQ-003) | all_bytes | `SRX_SB_MISMATCH` | scoreboard, assertions |
| M2 | accepts even parity instead of odd (SRX-REQ-005) | smoke | `a_stop_valid` | scoreboard, assertions, illegal bin |
| M3 | done raised although the stop bit is 0 (SRX-REQ-006) | stop_error | `a_stop_missing` | scoreboard, assertions, illegal bin |
| M4 | DATA ends after 7 bits (SRX-REQ-002) | smoke | `a_data_continue` | assertions, illegal bin |
| M5 | done is never cleared after a frame (SRX-REQ-004) | smoke | `a_done_one_cycle` | scoreboard, assertions, illegal bin |
| M6 | WAIT_STOP left while the line is still low (SRX-REQ-006) | stop_error | `a_wait_hold` | scoreboard, state scoreboard, assertions, illegal bin |
| M7 | parity checker not restarted after a frame, so a start bit right after the stop bit counts on the old parity (SRX-REQ-005) | back_to_back | `a_pp_fresh` | scoreboard, state scoreboard, assertions, illegal bin |
| M8 | the parity bit is shifted into the receive register as well (SRX-REQ-003) | smoke | `a_done_byte` | scoreboard, assertions |
| M9 | a reset in the STOP cycle is ignored (SRX-REQ-009) | reset | `a_reset` | scoreboard, state scoreboard, assertions, illegal bin |
| M10 | out_byte changes while idle between frames; the delivered byte stays right (SRX-REQ-015, DEC-2) | smoke | `SRX_SB_OUT_BYTE` | scoreboard, assertions, illegal bin |
| M11 | the verified stop bit writes a wrong value into out_byte (SRX-REQ-014) | smoke | `a_out_byte_stop` | scoreboard, assertions |
| M12 | out_byte changes in WAIT_STOP after a rejected frame instead of holding the delivered byte (SRX-REQ-015, DEC-2) | stop_error | `SRX_SB_OUT_BYTE` | scoreboard, assertions, illegal bin |
| M13 | WAIT_STOP goes to START instead of IDLE when the line rises (SRX-REQ-006, MAS §6) | stop_error | `a_wait_exit` | assertions, illegal bin |
| M14 | START lasts two cycles when the previous byte was nonzero (SRX-REQ-002, MAS §6) | smoke | `a_start_to_data` | state scoreboard, assertions, illegal bin |
| M15 | PARITY moves to the unused encoding 6 and the FSM sticks there (MAS §6.1) | smoke | `a_state_legal` | state scoreboard, assertions, illegal bin |
| M16 | done rises one cycle late, after the post-stop cycle (SRX-REQ-004, MAS §5.4) | smoke | `a_done_after_valid_stop` | scoreboard, assertions, illegal bin |
| M17 | the parity checker sets odd on a 1 instead of toggling it (MAS §6.3) | parity_error | `a_par_toggle` | scoreboard, state scoreboard, assertions, illegal bin |
| M18 | START does not count the bit it samples, so DATA takes 8 cycles and the frame 9 data bits (MAS §6 guards, DEC-1) | smoke | `a_bc_first` | assertions, illegal bin |
| M19 | the stop bit is also fed to the parity checker (MAS §6.3, §7.1); the verdict at STOP is still right | smoke | `a_pp_gate` | assertions, illegal bin |
| M20 | the reset acts at once (asynchronous) instead of at the next rising edge (SRX-REQ-009, MAS §5.2, §10.2) | reset | `SRX_SSB_MISMATCH` | state scoreboard, assertions, illegal bin |

## Supplied inputs (`../ref/`)

| Item | Value |
| --- | --- |
| Sample | `serial-data-receiver`, id `4134b0c6-629b-45df-ae99-39139c4e7d7d`, difficulty Starter |
| Archive | `serial-data-receiver.zip` (the zip itself is not included; its `spec/` and `rtl/` files are, see below) |
| SHA-256 | `ee789edfee6d3089678bb3c04449c9a0ea5cd3618b2cc1fb322895408c21f995` |
| Extraction | Checked byte-identical with per-file SHA-256 |
| Files | `spec/serial_dp_mas.pdf` (12 pp), `rtl/serial_dp.sv`, `rtl/parity.sv`, `rtl/rtl.vf` |
| Top | `serial_dp` (clk, in, reset, out_byte[7:0], done) |
| Known bugs (site) | 0 (scorecards show "0 of 0") |

License: the archive has no license file. The MAS is marked "Internal Use Only – Confidential" (§1.5).

Included in the entry, unchanged, under `ref/`: the MooresLab files of the sample (specification, register description where supplied, and RTL with its filelist), so every section citation and every RTL line in `bugs.md` can be checked against the source. They are returned only to MooresLab, which published them; entries are not visible to other entrants.

## Spec notes

Each ambiguity is resolved in `testplan.md` (D1–D14); conflicting MAS
statements are decided in DEC-1..3. Other notes:
- §4.3 names `top_module.sv`; the supplied file is `serial_dp.sv`.
