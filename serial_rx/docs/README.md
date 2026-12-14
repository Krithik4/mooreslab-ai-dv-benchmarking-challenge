# Serial Data Receiver

Status (2026-12-09): one RTL deviation from the MAS §6 diagram is reproduced
(SRX-BUG-001, `bugs.md`), and the RTL misses the MAS 10-cycle latency and
throughput by 2 cycles (SRX-DISC-001); six specification conflicts are recorded as formal deviations
(`testplan.md`, FD-1..6).

Documents:
- `testplan.md`: scope and strategy, requirements SRX-REQ-001..014, the test list, coverage closure, decisions D1–D13, formal deviations FD-1..6 with the spec sentences they rest on quoted, and sign-off criteria.
- `bugs.md`: SRX-BUG-001 (reproduced on the supplied RTL, passing on the reference-fixed copy), plus the §17 framing and latency inconsistencies.
- `toolchain.md`: setup, tool versions, and the Verilator rules this environment follows.

## How to run

All commands run from `tb/`.

| Command | What it does |
| --- | --- |
| `make run TEST=srx_random_test SEED=7 [RTL=supplied] [TRACE=1]` | One test on the reference-fixed RTL (default; log in `build/fixed/<test>_s<seed>.log`) or on the supplied RTL (`build/supplied/`) |
| `make regress [SEEDS="1 7 42"]` | All tests × seeds on the reference-fixed RTL (must pass, every check on); then every test on seed 1 on the supplied RTL (the 9 tests with bad-parity frames must fail with `a_stop_bad_parity`, SRX-BUG-001; the other 4 must pass); then the SRX-BUG-001 reproduction on both RTLs and four tracked expected failures: strict `out_byte` (FD-4), strict 10-cycle latency (FD-2/FD-5), strict START (FD-6) and the §17 frames as labelled (FD-1); nonzero exit if anything is not as expected. Nothing is waived |
| `make cov-summary` | Merges the per-run coverage files of the last regression (`build/fixed/merged_cov.dat`, plus the sweep and xinit builds; `make regress` deletes older ones first); prints per-covergroup bins, holes, key clashes (bins from a stale build), illegal-bin hits and cover-property hits |
| `make plan-csv` | Regenerates `docs/testplan_requirements.csv` and `docs/testplan_tests.csv` from the test plan's tables and checks that the requirement table, the test table and every test's `reqs()` name the same requirement-test links (`scripts/plan_csv.py --check` also reports a stale copy) |
| `make known-bug` | SRX-BUG-001 reproduction: on the supplied RTL it must fail with `SRX_SB_MISMATCH`, `a_stop_bad_parity` and `SRX_SSB_MISMATCH` (state scoreboard); on the reference-fixed RTL the same run must pass |
| `make sweep [SWEEP_N=5] [SWEEP_SEEDS="..."]` | every regression test on fresh seeds derived from the UTC date (seed policy: testplan, "Stimulus, timing and completion"); runs in `build/sweep` |
| `make checkers` | mutants of the reference-fixed RTL in `build/mut/` (the original RTL is untouched); each must be caught by its intended checker, and the log lists every other checker that fired; then the stimulus-contract fault (`srx_env_sva`). `python3 scripts/mutate.py <names>` runs a subset (`env` for the stimulus check only) |
| `make xinit` | a build with `--x-assign unique --x-initial unique`: three tests on five seeds with every register starting at a random value must pass (the reset sets all state); an RTL copy whose reset leaves `state` alone must fail with `a_reset` |
| `make evidence [STEPS=...]` | runs regress, cov-summary, known-bug, plan-csv, sweep, xinit and checkers in that order and writes their output to `docs/results/` (below) |

Each run passes only if the exit code is 0 and the log contains "TEST PASSED".
`EXTRA` plusargs: `+srx_strict_out_byte` makes `out_byte` moving between `done`
pulses an error (the MAS §7.1 reading, FD-4); `+srx_strict_latency` requires the
MAS 10 cycles (FD-2/FD-5); `+srx_strict_start` makes START check the line (FD-6). The assertions compile without UVM
with `+define+SRX_SVA_STANDALONE`.

Builds (testplan D7, "Known defect handling"): `build/fixed` uses `build/fixed_rtl/`, which `scripts/fix_rtl.py` makes from `../ref/rtl` with only the one-line SRX-BUG-001 fix from `bugs.md` (`diff ../ref/rtl/serial_dp.sv build/fixed_rtl/serial_dp.sv` shows it); `build/supplied` uses `../ref/rtl` as delivered. Every check is the MAS one on both, and nothing in the environment recognizes the defect or adapts to it.

## Results (2026-12-13)

All results come from one `make evidence` run on the final code (CI run 49160018165, commit 39644cd; `tb/` is unchanged since). Its captured output is in `docs/results/`, and every number below can be checked there:

| File | Content |
| --- | --- |
| `results/regression.txt` | `make regress`: one PASS line per test × seed with the scoreboard summary, and the five tracked expected failures |
| `results/runs.txt` | from each of the 27 passing regression logs: the test's requirement list and seed, scoreboard and state-scoreboard summaries, target-event checks (`SRX_TEST_EVENTS`), per-covergroup `FCOV` lines, the five assertion modules' `SRX_SVA_COVER` counters, the `SRX_D1` line, driver idle cycles, final UVM error/warning counts |
| `results/plan_check.txt` | `make plan-csv`: the requirement table, the test table and the tests' `reqs()` agree (54 links) |
| `results/seed_sweep.txt` | `make sweep`: the 13 tests on five fresh seeds, with the seeds used |
| `results/coverage.txt` | `make cov-summary`: merged coverage, holes, illegal bins, cover properties |
| `results/known_bugs.txt` | `make known-bug`: SRX-BUG-001 reproduction and its first errors |
| `results/xinit.txt` | `make xinit`: the random-initial-state runs and the missing-reset mutant |
| `results/checkers.txt` | `make checkers`: each mutant, the error that caught it, every checker that fired, and the stimulus-contract fault check |

| Check | Result |
| --- | --- |
| Regression (7 tests × seeds 1, 7, 42 and the 6 seed-invariant tests × seed 1; waiver only on the 9 tests with bad-parity frames) | **27 runs passed**, each with its minimum frames and target events; 69,703 cycles compared, 2,826 frames received, 0 mismatches |
| State scoreboard (`SRX_SSB`, the RTL's `state` and `odd_parity` against its own §6 model, every cycle) | 69,703 cycles compared in the 27 runs, `odd_parity` checked at 4,448 parity samples, 0 mismatches; 631 bad-parity stops, all waived as SRX-BUG-001 (DUT in IDLE where §6 gives WAIT_STOP), after which the state was followed on the RTL path for 3,701 cycles; 967 reset cycles |
| Assertion antecedents over the regression | every counter non-zero (`SVA_COVER_TOTAL` in `regression.txt`); the regression fails otherwise |
| Waiver gate (`WAIVER_TOTAL`) | scoreboard: 76 waived cycles of 115 SRX-BUG-001 windows, after which the outputs were checked against the RTL-path model for 1,957 cycles (`followed_cycles=`); assertions: 631 waived `a_stop_bad_parity` of 631 bad-parity frames (the gate fails the regression on any excess) |
| Seed sweep (7 tests × 5 fresh seeds, the 6 seed-invariant tests × 1) | **41 runs passed** (seeds in `seed_sweep.txt`), plus the five tracked expected failures; waiver gate: 138 of 173 windows, 1,152 of 1,152 bad-parity frames |
| Tracked expected failures | `srx_parity_b2b_test` without the waiver: XFAIL, `SRX_SB_MISMATCH` at cyc=44, and `a_stop_bad_parity` fired (both required). `srx_smoke_test` seed 1001 with `+srx_strict_out_byte`: XFAIL, `SRX_SB_OUT_BYTE` (FD-4: the §7.1 reading, run in every regression). `srx_smoke_test` seed 1002 with `+srx_strict_latency`: XFAIL, `SRX_SB_LATENCY` "done 12 cycles after the start bit" (FD-2/FD-5: the spec-literal 10 cycles). `srx_all_bytes_test` seed 1003 with `+srx_strict_start`: XFAIL, `SRX_SB_MISMATCH` (FD-6: the model returns to IDLE when the START sample is high). `srx_spec_as_drawn_test` seed 1004 with `+srx_strict_frame`: XFAIL, `SRX_D1_STRICT` "expected 4b 62 4b (waveform labels), received a5 a5 b1" (FD-1: the §17 labels read as the received bytes) |
| Uninitialized state (`make xinit`) | **15/15 runs pass** with every register starting at a random value (3 tests × seeds 1, 7, 42, 1001, 2002); the RTL copy whose reset leaves `state` alone fails with `a_reset` |
| SRX-BUG-001 discrepancy (`make known-bug`) | Fails with `SRX_SB_MISMATCH`; `a_stop_bad_parity` and the state scoreboard (`SRX_SSB_MISMATCH` at cyc=32, 12 cycles before the pin scoreboard: "expected state 5 (S_WAIT_STOP) after a bad-parity frame") also fire (all required) |
| Latency (SRX-REQ-012) | **Not met** against the MAS 10 cycles (tracked run above). The observed 12 cycles (`a_latency`, D9) held on every frame: `latency_ok` equals the assertion's done count in all 27 runs (2,826 frames, the same count as the scoreboard's) |
| Throughput (SRX-REQ-013) | **Not met** against the MAS 1 byte per 10 cycles. Observed (`a_done_spacing`, D10): no two done pulses closer than 12 cycles; back-to-back frames reached exactly 12 in 1,083 cases (`done_period_min`), 199 per seed in `srx_back_to_back_test` |
| §17 as drawn (`srx_spec_as_drawn_test`, FD-1) | Received `a5 a5 b1` for the labels `4b 62 / 4b` (seed-invariant, run on seed 1; checked, not only logged); DUT and §6 model agree on every cycle |
| `out_byte` between done pulses (D2, FD-4) | Checked against both MAS readings in **55,520 cycles** over the regression (`out_byte_checked=`; 9,653 of them in the window after a rejected frame, where only the delivered byte or the rejected bits pass), 0 errors: 6,298 matched the §7.1 latched byte and 49,222 the §4.2 shift register. A cycle counts only where a wrong value can fail; 192 undecided SRX-BUG-001 cycles, in which the RTL-path model defines no bits, are counted apart (`out_byte_alt_blind=`) (the RTL's `out_byte` is the shift register, cleared at a start bit). It moved away from the last delivered byte in 32,242 cycles: an error only with `+srx_strict_out_byte` (the §7.1 reading alone), shown by the tracked run above |
| Checker efficacy | **19/19 mutants detected by the intended checker**; the scoreboard also fired on **12/19** and the state scoreboard on 6/19 (M6, M7, M9, M13, M14, M15). The other mutants are caught by assertions, and M4, M5, M13–M15, M18 and M19 also by a white-box or pin-level illegal bin, which stops the run before the scoreboards report (table below). M17 and M19 change no pin-level behaviour on the tested frames and are caught only by the white-box assertions. Stimulus-contract fault check (`srx_env_sva`): **1/1**. M12 (`out_byte` changing in WAIT_STOP after a rejected frame) is caught by the rejected-window check. M11 (a wrong value written into `out_byte` at the verified stop bit) is caught by `a_out_byte_stop`. M10 (`out_byte` drifting while idle) is caught by the between-dones prediction and by `a_out_byte_hold` |
| SRX-BUG-001 fix check | **3/3**: with the suggested fix, the waived tests pass with `waived_bug001=0` (`bug001_spec=8` and `12`), and `srx_parity_b2b_test` passes without the waiver. The fix runs add `+srx_rtl_fixed`, so any waived cycle would be an `SRX_SB_WAIVER` error |
| Merged functional coverage (27 runs) | pin level: `cg_cycle` 8/8, `cg_frame` 380/380, `cg_out` 24/24, `cg_wait` 19/19, `cg_reset` 90/90, `cg_hazard` 3/3; white-box FSM (`srx_state_coverage`): `cg_state` 8/8, `cg_arc` 10/10, `cg_reset_from` 6/6, `cg_dwell` 4/4, `cg_stop_exit` 8/8; white-box datapath: `cg_bc_data` 26/26, `cg_bc_entry` 5/5, `cg_bc_exit` 6/6, `cg_pck_event` 11/11, `cg_pck_feed` 16/16, `cg_pck_verdict` 8/8 bins; 9 illegal bins, 0 hit: **100%**; 0 key clashes (no stale `.dat` merged) |
| Illegal bins | 2 defined (`cg_cycle.cp_done.held`: `done` high in two consecutive cycles, pins only; `cg_state.cp_state.bad_encoding`: a state register value that encodes no MAS §6.1 state, sampled from the first reset edge), 0 hit |
| Cover properties | **48/48 hit** over the nine assertion modules (incl. `c_out_byte_hold`, and `c_outputs_checked`: `a_outputs_known` found `done` and `out_byte` known on 68,790 cycles after the first reset; `a_out_byte_hold` held 25,084 times over the regression; `a_out_byte_stop` checked at each of the 2,826 verified stop bits, counted as `stop_valid=`) |
| Driver idle cycles | 4 per run (the cycles after the last item, before the end of the test) |

Assertion antecedents (`SRX_SVA_COVER`, `srx_random_test` seed 1): done=332, latency_ok=332, done_period_min=121, start=477, data_continue=3314, stop_valid=332, stop_missing=81, bad_parity=52, wait_exit=81, wait_hold=248, reset=37, reset_in_frame=13. In `srx_reset_test` seed 1, reset=238 (reset cycles) and reset_in_frame=78.

| Mutant | Fault | Test | Caught by | Other checkers that fired |
| --- | --- | --- | --- | --- |
| M1 | Data shifted MSB first | all_bytes | `SRX_SB_MISMATCH` | assertions |
| M2 | Even parity accepted | smoke | `a_stop_valid` | scoreboard |
| M3 | Stop bit ignored | stop_error | `a_stop_missing` | scoreboard |
| M4 | Only 7 data bits | smoke | `a_data_continue` | illegal bin `cg_bc_exit.cp_exit_count.off_guard` (which stops the run before the scoreboards report) |
| M5 | `done` never cleared | smoke | `a_done_one_cycle` | scoreboard, illegal bin `cg_cycle.cp_done.held` |
| M6 | WAIT_STOP left while the line is low | stop_error | `a_wait_hold` | scoreboard |
| M7 | Parity not restarted at the start bit | random | `a_parity_matches` | scoreboard |
| M8 | Parity bit also shifted into `out_byte` | smoke | `a_done_byte` | scoreboard |
| M9 | Reset ignored in the STOP cycle | reset | `a_reset` | scoreboard |
| M10 | `out_byte` drifts while idle between frames (delivered bytes stay right) | smoke | `SRX_SB_OUT_BYTE_VALUE` | `a_out_byte_hold` (SVA) |
| M11 | a verified stop bit writes a wrong value into `out_byte` (SRX-REQ-014) | smoke | `a_out_byte_stop` | scoreboard |
| M12 | `out_byte` changes in WAIT_STOP after a rejected frame (D2) | stop_error | `SRX_SB_OUT_BYTE_VALUE` (rejected window) | — |
| M13 | WAIT_STOP goes to START instead of IDLE when the line rises (MAS §6) | stop_error | `a_wait_exit` | state scoreboard, illegal bin `cg_arc.cp_arc.undrawn` |
| M14 | START lasts two cycles after a nonzero byte (MAS §6) | smoke | `a_start_to_data` | state scoreboard, illegal bin `cg_arc.cp_arc.undrawn` |
| M15 | PARITY moves to the unused encoding 6 and sticks (MAS §6.1) | smoke | `a_state_legal` | state scoreboard, illegal bin `cg_state.bad_encoding` |
| M16 | `done` one cycle late (MAS §5.4) | smoke | `a_done_after_valid_stop` | scoreboard |
| M17 | parity checker sets `odd` on a 1 instead of toggling (MAS §6.3; in `parity.sv`) | smoke | `a_par_toggle` | — (no other checker fires on seed 1) |
| M18 | `bit_count` not cleared between frames (MAS §6 guards) | smoke | `a_bc_first` | illegal bin `cg_bc_data.cp_bc_value.over_range` (which stops the run before the scoreboards report) |
| M19 | stop bit also fed to the parity checker (MAS §6.3, §7.1) | smoke | `a_pp_gate` | illegal bin `cg_pck_feed.cp_gate.leak` (the STOP verdict is unchanged, so no pin-level checker fires) |

Every mutant is caught by the scoreboard as well as by its intended checker. In
the previous iteration the scoreboard reported on only 5 of 9: `cg_frame.cp_done`
had illegal bins sampled in the same cycle as the compare, and a hit illegal bin
stops the run before the scoreboard could report. Those bins repeated `cg_cycle`
and were removed; `cg_cycle` samples one cycle late, so the scoreboard reports first.
Since 2026-12-11 `cg_cycle` no longer compares `done` with an expected slot either
(pins only), so its illegal bin fires only for M5 (`done` held high).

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

Each ambiguity is resolved in `testplan.md` (D1–D13); the six that are spec
conflicts are formal deviations FD-1..6, open for the specification owner. Other notes:
- §4.3 names `top_module.sv`; the supplied file is `serial_dp.sv`.

## Progress and decisions

Each entry is a dated record of that iteration: counts quoted in it describe the run of that day and are not updated. The current numbers are in Results above.

- **2026-12-07 (later):** from the second scorecard (95.5).
  - Waiver scoped: only the 9 tests with bad-parity frames get `+waive_SRX_BUG_001`; a listed test that never uses it fails (`WAIVER UNUSED`). In this run all 9 used it on every seed: the `a_stop_bad_parity` waiver (`sva_waived_bug001` ≥ 1) in all 9, the scoreboard waiver (`waived_bug001`) in `invalid_b2b`, `noise` and `random`.
  - Third tracked expected failure: `+srx_strict_latency` checks the spec-literal 10-cycle latency (FD-2/FD-5) and must fail with `SRX_SB_LATENCY`.
  - Fix check is strict: `+srx_rtl_fixed` turns any waived cycle into an error.
  - Coverage: `cg_cycle` also sampled during reset; delivered bytes moved to `cg_out` (256 values + 8 single-bit bytes); `cg_wait` crosses every length with all three causes (no unreachable exclusion); 42 runs, 100% on all 6 covergroups, 16/16 cover properties, 9/9 mutants.
  - Plan CSV: priority, requirement IDs and pass criteria per test.
  - Scoreboard (S2): `out_byte` between done pulses is now predicted on every cycle the MAS defines, accepting either reading (§7.1 latched byte, §4.2 shift register); anything else is `SRX_SB_OUT_BYTE_VALUE`. New mutant M10 is caught only by it. 51,437 cycles checked, 0 errors; 10/10 mutants.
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
- **2026-12-06:** third iteration, from the round-2 scorecard (95.4%).
  - Test plan: requirement SRX-REQ-012 (latency); formal deviations FD-1..3 for the spec conflicts; Spec § / Coverage / Status columns; the REQ table is the exact inverse of each test's `reqs()`.
  - `srx_spec_as_drawn_test`: the §17 waveforms driven as drawn, with the received bytes recorded.
  - Scoreboard: the SRX-BUG-001 waiver is self-retiring (two hypotheses at the signature, counted per outcome). The fix check shows it is unused on fixed RTL.
  - Assertions: `a_latency`, exact-signature waiver, encoding tied to the RTL enum by parameters, a "Fails if / Cover" comment on every property.
  - Coverage: per-cycle `done` slot with illegal bins, reset phase × release line, a framer that follows MAS §6 only (blind window at the signature).
  - Stimulus: reset with the line toggling, idle gaps up to 40 cycles, phases released both high and low, driver idle-cycle count, pins driven from time 0; the unused `rand` fields were removed.
  - Test plan: a procedure for retiring the SRX-BUG-001 waiver once the RTL is fixed.
  - Scoreboard end-of-test check: a frame still in flight when the stimulus ends fails the run (`SRX_SB_DRAIN`), and an SRX-BUG-001 window still open at the end is counted as undecided.
  - Machine-readable plan: the requirements and test tables are exported to CSV (`make plan-csv`).
  - Traceability check: `make plan-csv` verifies that the requirement table, the test
    table and each test's `reqs()` give the same 47 requirement-test links in both
    directions (a removed link in any of the three is reported and fails).
  - Coverage merge hardened (`scripts/cov_merge.py`, `regress.sh`): old `.dat` files are deleted before each regression, counts are summed per bin, and a bin that appears under two different source keys is reported as a clash. Found on the arbiter, where `.dat` files left from an older build overwrote live bins in the merge. The serial merge was not affected (39 files for 39 runs); `coverage.txt` now prints the clash count (0).
- **2026-12-07:** fourth iteration, from a local review of all six dimensions against the round-2 criteria.
  - Test plan: SRX-REQ-013 (throughput, §12.1) and decisions D10–D12; formal deviations FD-4 (§7.1 "out_byte latched when STOP bit is verified" against the §17 don't-care), FD-5 (§12.1 "1 byte every 10 cycles" against 12) and FD-6 (§6.1 "START: Validates start bit" against the diagram); D2 rewritten with all the spec text that bears on it; the decisive spec sentences quoted verbatim in the plan; seed policy; target events per test; corrected claims (reset cycles at test start, seeds per test).
  - Assertions: `a_done_spacing` (no two done pulses closer than one 12-cycle frame); `a_state_legal` checked from the first reset on, with an unknown-value check; done-related checks and counters now include a done visible in a reset cycle, so the assertion and scoreboard counts agree (3,370 each); `+define+SRX_SVA_STANDALONE` for use without UVM; the waiver counter renamed `sva_waived_bug001` to keep it apart from the scoreboard's.
  - Scoreboard: `out_byte_moves=` characterization and `+srx_strict_out_byte` (FD-4); waived count bounded by the signatures seen; window flag taken from the followed path after a re-anchor; `done_period_min=`.
  - Coverage: `cg_frame.cp_done` keeps no illegal bins (they repeated `cg_cycle` and the scoreboard, and stopped mutant runs before the scoreboard reported); `cp_out_byte` (bytes delivered); reset phase × length and line during reset; the stop-error hazard split into stop and both errors; the RTL-path shadow moved into a waiver-only helper class; every bin edge and cross explained.
  - Tests: target-event minimums (`SRX_TEST_EVENTS`), the D1 bytes checked (`SRX_D1_CHANGED`), tighter thresholds, missing requirement tags added; resets of 1, 2 and 4 cycles in every phase.
  - Regression: fails if any assertion antecedent total is 0, if any passing run lacks its assertion counter line (checker not bound), or if the known-bug run lacks `a_stop_bad_parity`; a second tracked run enforces the §7.1 `out_byte` reading and must fail (FD-4); `make sweep` on fresh seeds; plan check captured in `results/plan_check.txt`.
  - Coverage: inside an SRX-BUG-001 blind window the framer now samples everything the line alone decides and skips only `done`-dependent bins, so all 24 designed hazards per `srx_invalid_b2b_test` run are counted (was 11; minimum raised to 24); gap bins tied to the 12-cycle frame (0, 1, 2–5, 6–11, 12+); new `cp_phase_during` (reset phase × line during reset, 22 reachable pairs) and `cp_hazard_outcome` (the frame after a stop error × its outcome); two reset cuts added to `srx_reset_test` to reach them.
  - Agent: passive mode (monitor only, `is_active`); the monitor reports unknown outputs after reset (`SRX_MON_X`, 4-state simulators) and its sampled-cycle count. Tests: `srx_random_test` and `srx_reset_test` gained target-event minimums; the scoreboard no longer counts the reset clear of `out_byte` as a move.
- **2026-12-07 (round 4):** iteration from the round-4 scorecard (96.8%).
  - Scoreboard: the held-byte reference for `out_byte` between dones is the model's predicted byte (`model.exp_byte`), not the DUT's value, so a wrong done byte cannot become the reference.
  - Assertions: `a_out_byte_hold` (`$stable(out_byte)` across every non-reset IDLE, PARITY, STOP and WAIT_STOP edge; both D2 readings agree nothing shifts there) with cover `c_out_byte_hold` (counter `out_byte_hold=`).
  - Coverage: `cg_out` is occurrence-only (each output bit at 0 and 1 on done, plus the single-bit bytes; byte values stay on the stimulus side in `cg_frame.cp_data`); `cg_reset` adds `cp_data_pos` (reset at the first, a middle, the last data bit) and `cp_wait_cause` (reset in WAIT_STOP after each error kind), with directed cuts in `srx_reset_phase_seq`; the coverage header lists all six covergroups with their requirements; FCOV lines carry the instance path, and the summary line includes `cg_cycle` and `cg_out`.
  - Driver: a `SRX_DRV_IDLE_FILL` warning (and `mid_frame=` count) when no item is ready inside a frame; passive mode documents that an external driver must drive `in`/`reset` from time 0 and reset first.
  - Test plan: 10 mutants (was 9); `cg_out` in the file table; the three tracked expected failures listed in order with their required signatures; the XFAIL row's pass criterion is its required signature (CSV too).
- **2026-12-07 (round 6):** from the round-6 scorecard (96.4%; the first entry that included the MAS).
  - Assertions: `a_out_byte_hold` no longer covers the verified-STOP edge, where the §7.1 reading latches the received byte; the new `a_out_byte_stop` allows exactly the two D2 values there (unchanged, or the received byte).
  - Scoreboard: after a rejected frame `out_byte` is checked until the next start bit (the delivered byte or the rejected frame's 8 bits; `rejected_window=`), instead of unchecked.
  - Regression: a waiver gate (`WAIVER_TOTAL`) fails the regression if waived uses exceed the defect signatures; the six seed-invariant tests run on seed 1 only (27 gating runs).
  - Test plan and `bugs.md`: the 10-vs-12-cycle timing and the §17 framing are now open discrepancies SRX-DISC-001/002 (candidate RTL defects pending the spec owner), SRX-REQ-012/013 are provisional, and sign-off criterion 7 records them as open. `srx_reset_test` and `srx_invalid_b2b_test` stimulus moved into scenario tables; glossary of the waiver terms.
  - Coverage: unused `out_byte` argument removed from `cg_frame`.
  - Evidence headers: `evidence.sh` ignores file-mode bits when it reports whether the source matched the commit. The CI step `chmod +x scripts/*.sh` had made every CI result say "plus uncommitted changes", although the files were exactly the commit. `docs/results` is now from a full CI rerun at commit 9669a5c (all steps, including the seed sweep; headers read "serial_rx/tb unmodified"). Every count matches the previous results; only per-run seconds differ.
- **2026-12-08:** `make xinit` (new evidence step, `results/xinit.txt`): every register starts at a random value per seed. Locally `srx_smoke_test`, `srx_reset_test` and `srx_random_test` pass on seeds 1, 7, 42, 1001, 2002 (15/15), and an RTL copy whose reset leaves `state` alone fails with `a_reset` (state 4 after reset). `srx_spec_as_drawn_test` row shortened, its expected bytes moved to a table. `toolchain.md` no longer says the specification is missing.
- **2026-12-08:** `bugs.md` reports SRX-BUG-001 as an RTL/MAS discrepancy next to SRX-DISC-001/002 instead of claiming a confirmed RTL bug (MooresLab lists 0 known bugs for this sample, so the RTL behavior may be intended). Checks, waiver and tracked reproduction are unchanged.
- **2026-12-08: findings of the 98.0% entry.** `a_out_byte_stop` now checks the value written at the verified stop bit (mutant M11); FD-6's strict START reading runs as a fourth tracked expected failure (`+srx_strict_start`); SRX-REQ-014 (the byte delivered with `done`) added and linked.
  - CI run 48012809169 (commit 6344dd4) regenerated `results/`: 31 regression runs (27 pass, 4 tracked XFAIL including FD-6 strict START), seed sweep 41 pass plus the same 4, 17/17 cover properties, 11/11 mutants by the intended checker and the scoreboard (M11 by `a_out_byte_stop`), fix check 3/3, `xinit` 15/15 plus the mutant.
- **2026-12-09: testbench restored to commit 6344dd4.** Two later variants were tried and dropped: one took the RTL's STOP -> IDLE after bad parity as the default reading, the other let the SRX-BUG-001 waiver switch the reference model. Both made the model follow the RTL. Here the model is MAS §6 only, and the waiver acts at the compare (D7). At that point `results/` was the CI run of this exact code. Documentation only on top: counts corrected (54 links, 4 tracked failures, 27 logs, seed-1-only tests), the sign-off table joined and an X/Z row added, SRX-REQ-012/013 stated as not met against the MAS 10 cycles, and the reset and back-to-back scenarios spelled out in the test table.
- **2026-12-09: FCOV lines on early exits.** `srx_coverage` now prints its per-covergroup lines once on every UVM exit path: `report_phase`, `pre_abort` (UVM_FATAL or the error limit), and just before an illegal bin stops the run. A `final` block alone would not do: this Verilator aborts on an illegal bin without running `final` blocks. Checked with `+UVM_MAX_QUIT_COUNT=1`, with a mismatch raised to UVM_FATAL, and with mutant M2 (illegal bin): six lines each. The 31 regression runs give the same counts as before. The testplan states again why each FD reading was chosen.
  - CI run 48383328111 (commit 21ff115) regenerated `results/`, all steps as expected. Every count matches the previous results except the seed sweep, which draws fresh seeds from the date (41 pass plus the same 4 tracked failures).
- **2026-12-10: the waiver never overwrites the MAS §6 model.** Before, a decided SRX-BUG-001 window copied the RTL-path state into the §6 model. Now the §6 model runs untouched, and the DUT is compared against the RTL-path model until both start the same frame or a reset (`followed_cycles=`); a further signature on that path is a new counted window. New assertion `a_outputs_known` (`done` and `out_byte` never X/Z after the first reset, SRX-REQ-009) with cover `c_outputs_checked`.
  - CI run 48585308642 (commit 2a01aa4) regenerated `results/`, all steps as expected: 27 pass plus 4 tracked XFAIL, 100% coverage, 18/18 cover properties, 11/11 mutants by the intended checker and the scoreboard, fix check 3/3 (`waived_bug001=0`), `xinit` 15/15 plus the mutant, seed sweep 41 pass plus the same 4. Cycles compared, frames and resets are unchanged; the waiver counts moved (90 of 108 windows, was 86 of 105) because a followed path can now meet another signature.
- **2026-12-11: coverage does not judge `done` timing; wider random stimulus.** `cg_cycle` compared `done` with the framer's expected slot (illegal bins for a missing or misplaced `done`), which repeated the scoreboard. It now samples the pins only: the cycle a pulse rises, quiet cycles, and cycles with reset low and high; its one illegal bin is `done` high in two consecutive cycles (MAS §5.4), which no line can make legal. Random missing stops are 7–64 cycles for 5% of them (was 1–6 only), so random traffic reaches line breaks longer than a frame; `srx_noise_test` draws its length (1000–4000 cycles) and density (30–90% ones) with `randomize()`.
  - CI run 48689371898 (commit 3b6d743) regenerated `results/`, all steps as expected: 27 pass plus 4 tracked XFAIL, 100% coverage (`cg_cycle` 4/4), 1 illegal bin and 0 hits, 18/18 cover properties, 11/11 mutants by the intended checker and the scoreboard, fix check 3/3, `xinit` 15/15 plus the mutant, seed sweep 41 pass plus the same 4. Cycle, frame and waiver counts moved with the new noise and random stimulus (69,703 cycles, 2,826 frames, 76 of 115 windows). Compile warnings 51 (was 49): the two new `cg_cycle` sample arguments each add a `VARHIDDEN` note.
- **2026-12-12: findings of the 95.7% entry.**
  - Scoreboard (the Major finding): the `out_byte` check after a rejected frame could not fail, because a model with no shifted bits matched any value. Now a model with no shifted bits matches nothing, so in the rejected window only the delivered byte or the rejected frame's 8 bits pass. Each SRX-BUG-001 hypothesis keeps its own rejected-frame register, and the second hypothesis lasts until both models start the same frame (both can wait in WAIT_STOP with different rejected bits). Undecided cycles where the RTL-path model defines no bits are not counted as checked (`out_byte_alt_blind=`). New mutant M12 (`out_byte` changing in WAIT_STOP) is caught there; the previous check could not catch it.
  - SVA: the output assertions (`a_done_one_cycle`, `a_done_after_valid_stop`, `a_done_byte`, `a_latency`, `a_done_spacing`) start at the first reset edge (`seen_reset`).
  - Coverage: `cg_cycle.cp_done_reset` (a pulse and a quiet cycle, each with reset low and high); the `blind_windows` line prints whether the waiver is on.
  - Test plan: a Status column in the requirement table (requirement text, status and mechanism no longer share a cell), D13 (the MAS's observable FSM state vs the RTL's port list), debug hooks (§16.3) out of scope.
  - CI run 48948214346 (commit 18fc9af) regenerated `results/`, all steps as expected: 27 pass plus 4 tracked XFAIL, 100% coverage (`cg_cycle` 8/8), 1 illegal bin and 0 hits, 18/18 cover properties, 12/12 mutants by the intended checker and the scoreboard, fix check 3/3, `xinit` 15/15 plus the mutant, seed sweep 41 pass plus the same 4.
- **2026-12-13: five assertion modules, three coverage collectors, a state scoreboard, FD-1 strict run.**
  - SVA: `srx_sva.sv` split into `srx_output_sva`, `srx_timing_sva`, `srx_fsm_sva`, `srx_stop_sva` and `srx_reset_sva` over one shared frame tracker (`srx_frame_tracker.sv`); new `a_stop_timing`, `a_frame_entry`, `a_wait_no_done`, `a_reset_drops_frame` and `a_reset_hold`; 31 cover properties. `a_reset_hold` starts at the first reset edge (`seen_reset`), so `make xinit`'s random power-up values do not trip it (CI run 49141858232 failed only that step; fixed in 555c6a6).
  - Coverage: `srx_coverage`, `srx_frame_coverage` and `srx_error_coverage` read one line framer (`srx_line_framer.svh`); `cg_frame.cp_done` gains the illegal bin `wrong_done` (observed outcomes only).
  - State scoreboard: a passive state agent (`srx_state_if`, `srx_state_agent`) and `srx_state_scoreboard` compare the RTL's `state` and `odd_parity` each cycle with an independent §6 model; SRX-BUG-001 is a counted waiver there too.
  - FD-1: `srx_spec_as_drawn_test` with `+srx_strict_frame` runs as the fifth tracked expected failure.
  - CI run 49146002765 (commit 555c6a6) regenerated `results/`, all steps as expected: 27 pass plus 5 tracked XFAIL, 100% coverage, 2 illegal bins and 0 hits, 31/31 cover properties, state scoreboard 69,703 cycles and 0 mismatches, 12/12 mutants by the intended checker and the scoreboard (4/12 by the state scoreboard), fix check 3/3, xinit 15/15, seed sweep 41 pass plus the same 5.
- **2026-12-13: findings of the 99.2% entry; white-box FSM coverage.**
  - Coverage: new `srx_state_coverage` on the passive state agent (`srx_state_if` now also carries the DUT's `reset` pin): `cg_state` (each MAS §6.1 state, the parity verdict at STOP; illegal: encodings 6 and 7), `cg_arc` (the ten §6 arcs taken without reset), `cg_reset_from` (a reset edge from each state), `cg_dwell` (DATA 8 cycles or cut by a reset; WAIT_STOP 1 or more). Occurrence only; it samples from the first reset edge, so `make xinit` power-up values are never sampled (local: 15/15 pass).
  - Coverage: `cg_frame.cp_done` is occurrence only (valid delivered, invalid discarded); the illegal bin `wrong_done` is removed, since whether a `done` was right is the scoreboard's and `a_done_after_valid_stop`'s verdict.
  - Test plan: sign-off criterion 2 lists the five tracked expected failures; criterion 6 cites D1–D13; FD-2/FD-5 point at `srx_timing_sva.sv`; the state coverage is linked from SRX-REQ-001/002/005/006/009.
  - Local check: `make regress SEEDS=1`: 18 runs as expected; `cg_state` 8/8, `cg_arc` 10/10, `cg_reset_from` 6/6, `cg_dwell` 4/4; 2 illegal bins (`cg_cycle.cp_done.held`, `cg_state.cp_state.bad_encoding`), 0 hit.
  - CI run 49160018165 (commit 39644cd) regenerated `results/`, all steps as expected: 27 pass plus 5 tracked XFAIL, 100% coverage on all ten covergroups (the four white-box ones included), 2 illegal bins and 0 hits, 31/31 cover properties, state scoreboard 69,703 cycles and 0 mismatches, 12/12 mutants by the intended checker and the scoreboard (4/12 by the state scoreboard), fix check 3/3, xinit 15/15, seed sweep 41 pass plus the same 5.
- **2026-12-13: findings of the 97.8% entry (white-box coverage).**
  - Coverage: `srx_state_coverage` gains `cg_stop_exit` (how STOP was left × the parity verdict, `x_exit_verdict`, which shows the SRX-BUG-001 path) and the illegal bin `cg_arc.cp_arc.undrawn` (an arc the §6 diagram does not draw, taken without reset, read off the DUT register).
  - Local check: `make regress` 32 runs as expected; 11 covergroups 100% (`cg_stop_exit` 8/8); 3 illegal bins, 0 hit; 31/31 cover properties.
- **2026-12-13: findings carried over from the earlier scorecards.**
  - Checker efficacy: four RTL mutants added (M13 WAIT_STOP→START, M14 START held two cycles, M15 illegal state 6, M16 `done` one cycle late), each caught by its intended assertion in a local `mutate.py` run; the illegal bins of `srx_state_coverage` also fire on M13–M15. `mutate.py` takes a tuple of edits for a mutant that needs more than one (M16 adds a delay register). CI run 49180389295 (commit 6b45ce6) regenerated `results/`: 16/16 mutants by the intended checker, scoreboard 13/16, state scoreboard 7/16, fix check 3/3; regression 32 runs and seed sweep 46 runs as expected; 100% coverage on all eleven covergroups, 3 illegal bins and 0 hits, 31/31 cover properties; xinit 15/15.
  - Timing assertions: `a_latency` and `a_stop_timing` read the latency from the same `+srx_strict_latency` switch as the scoreboard (12 by default, the MAS literal 10 under the switch), so the tracked FD-2 run now fails in the assertions as well as with `SRX_SB_LATENCY`.
  - Monitor: an X on `in` or `reset` after the first reset is an `SRX_MON_X` error (it would read as 0 in the 2-state item). Inert under 2-state Verilator, like the output check.
  - Driver: the mid-frame stall warning now also covers a stall while the stop bit is held low; its position comment is corrected.
  - Test plan: SRX-REQ-014 split into three atomic parts; the waiver vocabulary is one glossary table; the missing §16.2 internal error flags are recorded with D13.
- **2026-12-13: three white-box assertion modules.**
  - `srx_parity_sva` (bound into the `parity` sub-block): the §6.3 checker on its own ports — cleared by its reset, toggles on a 1, holds on a 0.
  - `srx_bitcount_sva`: the `bit_count` the §6 diagram's DATA guards use — 0 in the first DATA cycle, +1 per DATA cycle, at most 7 in DATA, DATA left exactly at 7.
  - `srx_parity_path_sva`: what the FSM feeds the checker (§6.3, §7.1, §4.2 "Reset parity") — the line in DATA and PARITY only, a fresh count for every frame, no checker reset while a frame's bits enter it.
  - Mutants M17–M19, one per module, each caught by its intended assertion in a local `mutate.py` run. M17 and M19 are caught by no other checker: a sticky parity checker and a stop bit fed into the parity count leave `done` unchanged on the tested frames.
  - `regress.sh` now expects 8 `SRX_SVA_COVER` lines per run. Local check: `make regress` 32 runs as expected; 46/46 cover properties; 3 illegal bins, 0 hit.
- **2026-12-13: white-box datapath agent and coverage.**
  - `srx_dp_if` / `srx_dp_agent`: a passive agent publishing the datapath internals the MAS names — the §6 `bit_count`, and the §6.3 parity checker's input, reset and output (§4.2 diagram) — with state, line and reset, one item per edge. Its monitor reports an X after the first reset (`SRX_DP_MON_X`; inert under 2-state Verilator).
  - `srx_bitcount_coverage` (`cg_bc_data`: each count × line bit; `cg_bc_entry`: count at DATA entry × first or later frame; `cg_bc_exit`: exit count × last bit) and `srx_parity_ckr_coverage` (`cg_pck_event`: checker event × output; `cg_pck_feed`: fed bit × output, fed bit is the line, nothing fed outside DATA/PARITY; `cg_pck_verdict`: STOP decision inputs crossed). Six illegal bins, read off the DUT, mirror the new assertions.
  - Local check: `make regress` 32 runs as expected; seventeen covergroups at 100%; 9 illegal bins, 0 hit; 46/46 cover properties; M18 and M19 also trip the new illegal bins.
  - Fix: the 2026-12-13 SVA entry had put the new assertions in the Coverage column of SRX-REQ-002/005; they are now under "Checked by".
- **2026-12-13: frame monitor and stimulus-contract checker.**
  - `srx_frame_monitor`: a passive monitor layered on the pin monitor that publishes one `srx_frame_item` per received frame (data, outcome, gap, START-slot value, done check, `out_byte` after the stop bit), framed by the env's shared line framer so the framing rules still exist once. `srx_frame_coverage` now samples these frame transactions instead of reading the framer (same bins; merged `cg_frame` 380/380, `cg_out` 24/24 as before).
  - `srx_env_sva`: the stimulus contract every other check relies on, on the DUT's input pins — power-on reset at the first edge (`a_env_por`), one fixed clock period (`a_env_period`), inputs changing only 1 ns after a rising edge (`a_env_drive_time`). Efficacy: the driver's `+srx_drv_fault_edge` knob changes `in` once at an edge, and `mutate.py` (in its own build) requires `a_env_drive_time` to fail the run (`ENV-CHECK`).
  - `regress.sh` expects 9 `SRX_SVA_COVER` lines per run. Local check: `make regress` 32 runs as expected; seventeen covergroups at 100%; 9 illegal bins, 0 hit; 48/48 cover properties; `make checkers` 19/19 mutants by the intended checker (scoreboard also 12/19, state scoreboard 6/19: the white-box illegal bins now stop M4, M5, M13–M15, M18 and M19 before the scoreboards report), fix check 3/3, ENV-CHECK 1/1.
  - CI run 49196110098 (commit d5d157a) regenerated `results/`, all steps as expected: 27 pass plus 5 tracked XFAIL, seed sweep 46 runs as expected, 100% coverage on all seventeen covergroups, 9 illegal bins and 0 hits, 48/48 cover properties, 19/19 mutants by the intended checker, fix check 3/3, ENV-CHECK 1/1, xinit 15/15.
- **2026-12-14: SRX-BUG-001 handled without a waiver.** `+waive_SRX_BUG_001` and everything that served it are removed: the scoreboard's RTL-path model, the state scoreboard's followed path, the waived warning in `srx_stop_sva`, the framer's blind windows and shadow, and the waiver gate. Every check now follows MAS §6 on every run, and nothing recognizes the defect or adapts to it.
  - Passing baseline: `scripts/fix_rtl.py` copies `ref/rtl` to `tb/build/fixed_rtl/` with only the one-line fix from `bugs.md` (`build/fixed`). All tests pass there; coverage, the seed sweep, xinit and the 19 mutants use it.
  - Supplied RTL (`build/supplied`): every test on seed 1. The 9 tests with bad-parity frames must fail with `a_stop_bad_parity`, and the other 4 must pass; `srx_parity_b2b_test` must fail on it with `SRX_SB_MISMATCH`, `a_stop_bad_parity` and `SRX_SSB_MISMATCH`, and pass on the fixed RTL (`make known-bug`). The FD-4/FD-2/FD-6 characterizations run on the supplied RTL, FD-1 on the fixed one (its frames include a bad-parity one).
  - `cg_stop_exit`: the exit × verdict cross is now `cp_exit_verdict` with the three combinations MAS §6 allows (IDLE after a failed check was hit only through the defect).
  - Local check: `make regress` 46 runs as expected (32 pass on the fixed RTL; on the supplied RTL 4 pass and 10 fail with SRX-BUG-001; 4 FD characterizations); seventeen covergroups at 100%, 9 illegal bins and 0 hits, 48/48 cover properties; `make checkers` 19/19 mutants by the intended checker (scoreboard also 12/19, state scoreboard 6/19), ENV-CHECK 1/1; `make known-bug` and `make xinit` as expected.
