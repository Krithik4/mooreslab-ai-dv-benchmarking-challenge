# Serial Data Receiver

Status (2026-12-14): **verification complete under the recorded decisions**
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

## Results (2026-12-14)

All results come from one `make evidence` run on the submitted code (GitHub Actions, `evidence.yml`); its captured output is in `docs/results/`, and every number below can be checked there. Each file's header gives the command, date, simulator and source revision.

| File | Content |
| --- | --- |
| `results/regression.txt` | `make regress`: one line per run, prefixed with its build (`[fixed]` = reference-fixed RTL, `[supplied]` = `ref/rtl`), the expected-failure contract result of each SRX-BUG-001 run, and the `SVA_COVER_TOTAL` line |
| `results/logs/` | the full simulation log of every test on seed 1, from both RTLs (`fixed_<test>_s1.log`, `supplied_<test>_s1.log`), for audit of the checks that fired |
| `results/runs.txt` | from each passing regression log: the test's requirement list and seed, scoreboard and state-scoreboard summaries, target-event checks (`SRX_TEST_EVENTS`), per-covergroup `FCOV` lines, the nine assertion modules' `SRX_SVA_COVER` counters, the `SRX_D1` line, driver idle cycles, final UVM error/warning counts |
| `results/plan_check.txt` | `make plan-csv`: the requirement table, the test table and the tests' `reqs()` agree |
| `results/seed_sweep.txt` | `make sweep`: the 13 tests on five fresh seeds (reference-fixed RTL), with the seeds used |
| `results/coverage.txt` | `make cov-summary`: merged coverage, holes, illegal bins, cover properties |
| `results/known_bugs.txt` | `make known-bug`: SRX-BUG-001 on the supplied RTL (expected failure) and on the reference-fixed RTL (pass) |
| `results/xinit.txt` | `make xinit`: the random-initial-state runs and the missing-reset mutant |
| `results/sva_standalone.txt` | `make sva-standalone`: the checker modules compiled with the RTL and no UVM package |
| `results/checkers.txt` | `make checkers`: each mutant of the reference-fixed RTL, the error that caught it, every checker that fired, and the stimulus-contract fault check |

| Check | Result |
| --- | --- |
| Regression accounting | **48 runs, every outcome as expected**: 32 pass (27 regression runs and the SRX-BUG-001 reproduction on the reference-fixed RTL; `srx_model_selftest`, `srx_smoke_test`, `srx_all_bytes_test`, `srx_back_to_back_test` on the supplied RTL) and 16 expected failures (10 SRX-BUG-001 runs on the supplied RTL, each meeting the expected-failure contract; FD-4, FD-2/FD-5 ×3, FD-6 and FD-1 tracked spec readings) |
| Reference-fixed RTL (7 tests × seeds 1, 7, 42, the 6 seed-invariant tests × seed 1, plus the reproduction) | **28 runs pass**, each with its minimum frames and target events: 69,753 cycles compared by the scoreboard, 2,774 frames received, 0 mismatches. 646 bad-parity frames with a good stop bit went to WAIT_STOP as MAS §6 requires; 122 start bits arrived at once after one and were ignored (`start_in_wait=`) |
| State scoreboard (`SRX_SSB`, the RTL's `state` and `odd_parity` against its own §6 model, every cycle) | 69,753 cycles compared, `odd_parity` checked at 4,414 STOP cycles, 0 mismatches; 974 reset cycles |
| Supplied RTL (every test, seed 1) | the 4 tests without bad-parity frames pass; the 9 with them fail, each only with `a_stop_bad_parity` first and the state scoreboard naming SRX-BUG-001, with no earlier error and the fixed-RTL pair passing (contract in `scripts/regress.sh`) |
| SRX-BUG-001 reproduction (`make known-bug`) | supplied RTL: `SRX_SB_MISMATCH` at cyc=44 (the frame 0x4b received where MAS §6 ignores it), `a_stop_bad_parity`, and `SRX_SSB_MISMATCH` at cyc=32, 12 cycles earlier ("expected state 5 (S_WAIT_STOP) after a bad-parity frame"); reference-fixed RTL: the same test and seed pass |
| Tracked spec readings | `srx_smoke_test` seed 1001 `+srx_strict_out_byte`: `SRX_SB_OUT_BYTE` (FD-4, the §7.1 reading). Seed 1002 `+srx_strict_latency`: `SRX_SB_LATENCY` "done 12 cycles after the start bit" (FD-2/FD-5); the same reading on the reference-fixed RTL, `srx_back_to_back_test` seed 1005 (back-to-back throughput) and `srx_random_test` seed 1006 (every frame kind, mid-frame resets): `SRX_SB_LATENCY`. `srx_all_bytes_test` seed 1003 `+srx_strict_start`: `SRX_SB_MISMATCH` (FD-6). `srx_spec_as_drawn_test` seed 1004 `+srx_strict_frame`: `SRX_D1_STRICT` "expected 4b 62 4b (waveform labels), received a5 a5 b1" (FD-1) |
| Assertion antecedents | every `SRX_SVA_COVER` counter non-zero over the regression (`SVA_COVER_TOTAL` in `regression.txt`); the regression fails otherwise |
| Seed sweep (7 tests × 5 fresh seeds, the 6 seed-invariant tests × 1) | **41 runs pass** on the reference-fixed RTL (seeds in `seed_sweep.txt`) |
| Uninitialized state (`make xinit`) | **15/15 runs pass** with every register starting at a random value (3 tests × seeds 1, 7, 42, 1001, 2002); the RTL copy whose reset leaves `state` alone fails with `a_reset` |
| Latency (SRX-REQ-012) | **Not met** against the MAS 10 cycles (tracked run above). The observed 12 cycles (`a_latency`, D9) held on every frame: `latency_ok=2773` equals the assertions' done count |
| Throughput (SRX-REQ-013) | **Not met** against the MAS 1 byte per 10 cycles. Observed (`a_done_spacing`, D10): no two done pulses closer than 12 cycles; back-to-back frames reached exactly 12 in 1,064 cases (`done_period_min=`) |
| §17 as drawn (`srx_spec_as_drawn_test`, FD-1) | received `a5 a5 b1` for the labels `4b 62 / 4b`; DUT and §6 model agree on every cycle |
| `out_byte` outside `done` (SRX-REQ-014/015, D2, FD-4) | checked against both MAS readings in **55,748 cycles** (`out_byte_checked=`; 9,847 of them in the window after a rejected frame), 0 errors: 6,209 matched the §7.1 delivered byte and 49,539 the §4.2 shift register. A cycle counts only where a wrong value can fail. `out_byte` differed from the byte the reference model delivered with the last `done` in 51,279 cycles: an error only with `+srx_strict_out_byte`, shown by the tracked run above |
| Checker efficacy (`make checkers`) | **20/20 mutants of the reference-fixed RTL detected by the intended checker**; the scoreboard also fired on 13/20 and the state scoreboard on 8/20 (M6, M7, M9, M13, M14, M15, M17, M20). An illegal coverage bin (a value that cannot occur by construction) also fired on 8/20 (table below). M19 changes no pin-level behaviour on the tested frames and is caught only by the white-box assertions and a white-box illegal bin. Stimulus-contract fault (`srx_env_sva`, injected by `srx_fault_driver`): **1/1** |
| Merged functional coverage (reference-fixed RTL) | pin level: `cg_cycle` 8/8, `cg_frame` 380/380, `cg_out` 24/24, `cg_ob` 12/12, `cg_wait` 19/19, `cg_reset` 90/90, `cg_hazard` 3/3; white-box FSM: `cg_state` 8/8, `cg_arc` 10/10, `cg_reset_from` 6/6, `cg_dwell` 4/4, `cg_stop_exit` 7/7; white-box datapath: `cg_bc_data` 26/26, `cg_bc_entry` 5/5, `cg_bc_exit` 6/6, `cg_pck_event` 11/11, `cg_pck_feed` 16/16, `cg_pck_verdict` 8/8: **100%**; 11 illegal bins, 0 hit; 0 key clashes |
| Cover properties | **52/52 hit** over the nine assertion modules (`a_outputs_known` found `done` and `out_byte` known on 68,786 cycles after the first reset; `a_out_byte_hold` held 25,458 times; `a_out_byte_start` checked 4,582 START edges and `a_out_byte_shift` 35,973 DATA edges; `a_out_byte_stop` checked at each of the 2,773 verified stop bits) |
| Driver idle cycles | 4 per run (the cycles after the last item, before the end of the test) |

| Mutant | Fault | Test | Caught by (intended checker) | Every checker class that fired (`checkers.txt`) |
| --- | --- | --- | --- | --- |
| M1 | Data shifted MSB first | all_bytes | `SRX_SB_OUT_BYTE_VALUE` (at the first data bit, before any byte is delivered) | scoreboard, assertions |
| M2 | Even parity accepted | smoke | `a_stop_valid` | scoreboard, assertions |
| M3 | Stop bit ignored | stop_error | `a_stop_missing` | scoreboard, assertions |
| M4 | Only 7 data bits | smoke | `a_data_continue` | assertions, illegal bin |
| M5 | `done` never cleared | smoke | `a_done_one_cycle` | scoreboard, assertions, illegal bin |
| M6 | WAIT_STOP left while the line is low | stop_error | `a_wait_hold` | scoreboard, state scoreboard, assertions |
| M7 | Parity not restarted at the start bit | random | `a_parity_matches` | scoreboard, state scoreboard, assertions |
| M8 | Parity bit also shifted into `out_byte` | smoke | `a_done_byte` | scoreboard, assertions |
| M9 | Reset ignored in the STOP cycle | reset | `a_reset` | scoreboard, state scoreboard, assertions |
| M10 | `out_byte` drifts while idle between frames (delivered bytes stay right) | smoke | `SRX_SB_OUT_BYTE_VALUE` | scoreboard, assertions |
| M11 | a verified stop bit writes a wrong value into `out_byte` (SRX-REQ-016) | smoke | `a_out_byte_stop` | scoreboard, assertions |
| M12 | `out_byte` changes in WAIT_STOP after a rejected frame (D2) | stop_error | `SRX_SB_OUT_BYTE_VALUE` (rejected window) | scoreboard, assertions |
| M13 | WAIT_STOP goes to START instead of IDLE when the line rises (MAS §6) | stop_error | `a_wait_exit` | state scoreboard, assertions, illegal bin |
| M14 | START lasts two cycles after a nonzero byte (MAS §6) | smoke | `a_start_to_data` | state scoreboard, assertions, illegal bin |
| M15 | PARITY moves to the unused encoding 6 and sticks (MAS §6.1) | smoke | `a_state_legal` | state scoreboard, assertions, illegal bin |
| M16 | `done` one cycle late (MAS §5.4) | smoke | `a_done_after_valid_stop` | scoreboard, assertions |
| M17 | parity checker sets `odd` on a 1 instead of toggling (MAS §6.3; in `parity.sv`) | parity_error | `a_par_toggle` | scoreboard, state scoreboard, assertions |
| M18 | `bit_count` not cleared between frames (MAS §6 guards) | smoke | `a_bc_first` | assertions, illegal bin |
| M19 | stop bit also fed to the parity checker (MAS §6.3, §7.1) | smoke | `a_pp_gate` | assertions, illegal bin |
| M20 | reset acts at once (asynchronous) instead of at the next rising edge (MAS §5.2, §10.2) | reset | `SRX_SSB_MISMATCH` (register already IDLE in the cycle the reset is first sampled) | state scoreboard, assertions, illegal bin |
| M21 | `out_byte` shifts on every other DATA edge and holds on the rest, mixing the §4.2 and §7.1 readings in one frame (D2, FD-4) | smoke (verdict bins disarmed, see `mutate.py`) | `a_out_byte_reading` | scoreboard, assertions |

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
statements are decided in DEC-1..3, with confirmation requested from the
specification owner (non-gating). Other notes:
- §4.3 names `top_module.sv`; the supplied file is `serial_dp.sv`.
