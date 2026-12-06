# Serial Data Receiver: test plan

Source: `ref/spec/serial_dp_mas.pdf` (MAS-SERIAL-RX-001 v1.0); sections are cited as §n.
DUT: `ref/rtl/serial_dp.sv` and `ref/rtl/parity.sv`, top `serial_dp`.
Environment: `tb/` (SystemVerilog UVM on Verilator 5.053, `toolchain.md`).

| File | Role |
| --- | --- |
| `tb/src/srx_if.sv` | pin interface, driver/monitor clocking blocks, timing contract |
| `tb/src/srx_agent.svh` | driver (one line bit per cycle, line idles high when no item is pending), passive monitor |
| `tb/src/srx_ref_model.svh` | reference model: transcription of the MAS §6 FSM, from the spec only |
| `tb/src/srx_scoreboard.svh` | per-cycle comparison of `done`, and of `out_byte` on done; self-retiring known-defect handling at the compare (D7) |
| `tb/src/srx_sva.sv` | FSM-diagram, output, parity and latency assertions with antecedent covers; binds itself to `serial_dp` |
| `tb/src/srx_coverage.svh` | covergroups `cg_cycle`, `cg_frame`, `cg_wait`, `cg_reset`, `cg_hazard`, with a private MAS §6 framer |
| `tb/src/srx_items.svh`, `srx_seqs.svh`, `srx_tests.svh` | frame descriptor, sequences, tests |
| `tb/scripts/mutate.py` | checker efficacy (9 RTL mutants) and the SRX-BUG-001 fix check |

## Scope and verification strategy

In scope: everything the MAS states about the block's behavior. That is frame
reception and the FSM (§4.4, §6), bit order (§2.1, §3.2, §4.1, §7.1), odd parity
(§6.3, §13.1), the error paths and recovery (§8.3, §13.3), `done`/`out_byte`
timing (§5.2, §5.4, §9.2, §12.2), back-to-back traffic (§12.1), synchronous reset
(§10.2, §10.3), and the §17 example scenarios. The block has no registers and no
configuration parameters (§15 lists only fixed values), so there is no register
or configuration space to cover.

Out of scope, with reason:
- Power, DFT, scan, BIST (§18.2, §18.3): not implemented in the RTL.
- Configurable parity and 9-bit frames (§15, §19): future extensions, fixed in this version.
- Internal error flags (§16.2): not ports. Parity and stop errors are checked through their effect on `done` and on the FSM state, which §14.1 makes observable.
- X/Z on `in`: two-state simulation (Known gaps).

How each requirement is closed:
1. A reference model written from the MAS §6 FSM (`srx_ref_model.svh`) predicts
   `done` every cycle and `out_byte` on every done. The scoreboard compares every
   non-reset cycle and fails the run if too few frames were received.
2. Assertions bound into the DUT check every FSM transition, the received byte,
   the parity and the start-to-done latency. They use trackers built from the
   `in` pin only, and each assertion has an antecedent cover against vacuity.
3. Covergroups sampled by an independent framer (MAS §6, not the reference model)
   measure each data value, outcome, spacing, reset phase and hazard. Their
   illegal bins are a second, independent check of `done`.
4. Directed tests pin down the spec examples and corners; constrained-random
   tests explore the rest; every test runs on three seeds.
5. Checker efficacy is shown, not assumed: 9 RTL mutants must each be caught by
   their intended checker. The fix suggested for SRX-BUG-001 is applied to a
   copy of the RTL and must make the known-bug test pass, with the waiver
   unused (`make checkers`).

## DUT boundary

| Port | Dir | Width | Driven / observed by | Checked by |
| --- | --- | --- | --- | --- |
| `clk` | in | 1 | `tb_top` (10 ns) | — |
| `reset` | in | 1 | driver (sync, any length, any line value) | `a_reset`, scoreboard model reset, `cg_reset` |
| `in` | in | 1 | driver, one bit per cycle, idles high | trackers, every FSM assertion, scoreboard model |
| `done` | out | 1 | monitor | scoreboard (every cycle), `a_done_*`, `a_latency`, `cg_cycle`, `cg_frame.cp_done` |
| `out_byte` | out | 8 | monitor | scoreboard and `a_done_byte` on done cycles (D2) |
| `state`, `odd_parity` | internal | 3, 1 | assertions via `bind` (§14.1: FSM state is observable) | FSM assertions, `a_parity_matches` |

## Requirements and traceability

Checks: SB = scoreboard `SRX_SB_MISMATCH`; `a_*` = assertions in `srx_sva.sv`;
`c_*` = their antecedent covers. Coverage names are `covergroup.coverpoint`.
The Tests column lists exactly the tests whose `reqs()` (printed in every log)
include the requirement, so this table and the test list below are each other's
inverse. Both tables are also in CSV form, generated from this file by
`make plan-csv`: `testplan_requirements.csv` and `testplan_tests.csv`. The same
mapping is stated three times (the Tests column below, the Requirements column of
the test table, and each test class's `reqs()` string, which the test prints in its
log); `make plan-csv` checks that all three agree in both directions (47 links) and
fails, naming the one-sided link, if they do not. Priority: P1 = a failure loses or corrupts data; P2 = a failure breaks
recovery or timing, but not the data of a valid frame.

| ID | Pri | Requirement | Source | Checked by | Coverage | Tests |
| --- | --- | --- | --- | --- | --- | --- |
| SRX-REQ-001 | P1 | A low line in IDLE is a start bit (IDLE → START); a high line keeps IDLE | §4.4, §6 FSM | `a_idle_to_start`, `a_idle_hold`; SB | `c_idle_start`, `c_idle_hold`; `cg_frame.cp_gap` | smoke, spec_as_drawn, noise, random |
| SRX-REQ-002 | P1 | START lasts one cycle, then 8 DATA cycles, PARITY, STOP | §5.4, §6 FSM, §6.1 | `a_start_to_data`, `a_data_continue`, `a_data_to_parity`, `a_parity_to_stop`; SB | `c_start_state`, `c_data_continue`, `c_data_last`, `c_parity` | smoke, spec_example, spec_as_drawn, random |
| SRX-REQ-003 | P1 | Data is received LSB first into `out_byte` | §2.1, §3.2, §4.1, §7.1 | `a_done_byte` (tracker from `in`); SB | `cg_frame.cp_data` (256 values), `cp_data_class`, `x_class_outcome` | smoke, spec_example, all_bytes, parity_error, random |
| SRX-REQ-004 | P1 | `done` is a one-cycle pulse carrying the valid byte, in the cycle after the stop bit, and never elsewhere | §4.1, §5.2, §5.4, §17 | `a_done_one_cycle`, `a_done_after_valid_stop`; SB | `c_done`; `cg_cycle.cp_done_slot` and `cg_frame.cp_done` (illegal bins) | smoke, spec_example, all_bytes, random |
| SRX-REQ-005 | P1 | Odd parity over data + parity bit; a parity failure gives no `done` | §4.4, §6.3, §8.3, §13.1 | `a_stop_valid`, `a_parity_matches` (DUT parity vs tracker), `a_done_after_valid_stop`; SB | `c_stop_valid`, `c_bad_parity`; `cg_frame.cp_outcome.parity_err`, `x_class_outcome` | spec_example, parity_error, random |
| SRX-REQ-006 | P2 | Stop bit 0: no `done`; wait in WAIT_STOP until the line is high, then IDLE | §4.4, §6 FSM, §8.3, §13.3 | `a_stop_missing`, `a_wait_hold`, `a_wait_exit`; SB | `c_stop_missing`, `c_wait_hold`, `c_wait_exit`; `cg_wait.x_len_cause`; `cg_hazard.stop_err_then_start` | parity_error, stop_error, invalid_b2b, line_break, noise, random |
| SRX-REQ-007 | P2 | A bad-parity frame with a good stop bit also goes to WAIT_STOP | §6 FSM ("in == 0 or odd_parity == 0") | `a_stop_bad_parity`; SB | `c_bad_parity`; `cg_hazard.parity_err_then_start` | parity_error, invalid_b2b, line_break, random (waived, counted); parity_b2b (**expected failure: SRX-BUG-001**) |
| SRX-REQ-008 | P2 | Back-to-back frames and arbitrary idle gaps, after any kind of frame | §12.1, §17 | SB | `cg_frame.cp_gap`, `x_outcome_gap`, `x_prev_gap`, `x_prev_outcome` | spec_example, all_bytes, back_to_back, invalid_b2b, random |
| SRX-REQ-009 | P1 | Synchronous reset returns to IDLE from any phase with `done` low, for any length and line value (also toggling during reset) | §5.2, §10.2, §10.3 | `a_reset`; SB | `c_reset`, `c_reset_frame`; `cg_reset.cp_phase` (8 phases), `cp_len`, `x_len_line`, `x_phase_line` | reset, random |
| SRX-REQ-010 | P2 | The line value during START is not examined | §6 FSM (START → DATA "next clock") | `a_start_to_data`; SB | `cg_frame.cp_start_slot`, `x_slot_outcome` | all_bytes, random |
| SRX-REQ-011 | P2 | Recovery after noise, false starts and long line breaks | §8.3, §13.3 | all FSM assertions; SB | `cg_wait.cp_len.line_break`, `x_len_cause` | stop_error, invalid_b2b, line_break, noise, random |
| SRX-REQ-012 | P2 | Fixed latency: `done` exactly 12 cycles after the start bit is sampled (the MAS states 10; D9) | §5.4, §9.2, §12.2; §6 FSM | `a_latency` on every done (counted as `latency_ok=` in `SRX_SVA_COVER`); SB timing | `c_done` (every done is measured) | spec_as_drawn, random |

SRX-REQ-001..012 are every behavior the MAS states for this block. Requirements
the MAS states only as waveforms (§17) are covered through D1 and the
`srx_spec_as_drawn_test` characterization.

## Test list

Every test starts with a 2-cycle reset (`srx_reset_seq`). Pass criterion for
every regression test: the run exits 0 with "TEST PASSED". That means no
`SRX_SB_MISMATCH`, no `SRX_SVA` error, no illegal coverage bin, no UVM timeout
(20 ms), at least the listed number of valid frames (done pulses) compared
(`SRX_SB_NOCHECK` otherwise), and no frame still in flight when the test ends
(`SRX_SB_DRAIN`: a frame cut off by the end of stimulus would go unchecked). Focused tests use knob values outside the ranges
`srx_random_test` draws from (`c_ranges`: bad parity 0–40%, bad stop 0–30%,
back-to-back 0–90%, mid-frame reset 0–5%). "Last regression" is the result in
`results/regression.txt` (seeds 1, 7, 42).

| Test | Type | Stimulus | Spec § | Main checkers | Coverage targeted | REQs | Min frames | Last regression |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `srx_model_selftest` | self-test | five hand-worked bit strings into the reference model (valid 0x4b, bad parity, bad parity then 0 → WAIT_STOP, missing stop, 0x00) | §6, §6.3 | expected values (`SRX_MODEL_SELFTEST`) | — | model | 0 | pass 3/3 |
| `srx_smoke_test` | smoke | 10 good frames with gaps, START slot 0 | §4.4, §5.4, §6 | SB, all FSM assertions | `cg_frame.cp_data`, `cp_gap` | 001–004 | 10 | pass 3/3 |
| `srx_spec_example_test` | directed | MAS §17 frames 0x4b, 0x62 (good), 0x4b, 0x62 (bad parity), re-timed per D1 | §17, §6 | SB, `a_stop_valid`, `a_stop_bad_parity` | `cp_outcome`, `x_prev_outcome` | 002–005, 008 | 3 | pass 3/3 |
| `srx_spec_as_drawn_test` | characterization (D1) | the same §17 waveforms driven exactly as drawn: no START slot, one high cycle between frames. Reports the bytes received against the labels | §17, §5.4, §9.2 | SB, `a_latency`, all FSM assertions; `SRX_D1` report line | `cg_frame.cp_outcome` | 001, 002, 012 | 3 | pass 3/3; received `a5 a5 b1` for the labels `4b 62 / 4b` |
| `srx_all_bytes_test` | directed | all 256 bytes, START slot alternating, gaps 0–4 | §2.1, §3.2, §7.1 | SB, `a_done_byte` | `cp_data` (256), `cp_start_slot` | 003, 004, 008, 010 | 256 | pass 3/3 |
| `srx_parity_error_test` | directed + focused random | 0x00/0xFF/0x55/0xAA in all four outcomes after a 6-cycle first gap; then 150 frames, bad parity 60% | §6.3, §8.3, §13.1 | SB, `a_parity_matches`, `a_stop_valid` | `x_class_outcome`, `cp_outcome` | 003, 005, 006, 007 | 30 | pass 3/3 |
| `srx_stop_error_test` | focused random | 150 frames, missing stop 50% (1–6 cycles), bad parity 15% | §6, §8.3, §13.3 | `a_stop_missing`, `a_wait_hold`, `a_wait_exit`, SB | `cg_wait.x_len_cause` | 006, 011 | 30 | pass 3/3 |
| `srx_back_to_back_test` | focused random | 200 frames, 100% back to back | §12.1, §17 | SB | `cp_gap.back_to_back`, `x_outcome_gap` | 008 | 200 | pass 3/3 |
| `srx_reset_test` | directed + focused random | resets in IDLE, START, DATA, PARITY, STOP (line low and high), WAIT_STOP and the done cycle, each released into an idle line and straight into a start bit; lengths 1, 2, 3, 5 released low and high; a 4-cycle reset with the line toggling; then 100 frames with 20% cut by a reset (line toggling) | §10.2, §10.3 | `a_reset`, SB | `cg_reset` (all, incl. `x_phase_line`) | 009 | 40 | pass 3/3 |
| `srx_invalid_b2b_test` | directed | ×8: stop error then a start bit at once, both errors then a start bit at once, a valid frame, bad parity (good stop) then a start bit at once | §6 | SB, FSM assertions; SRX-BUG-001 waived and counted | `cg_hazard`, `x_prev_gap` | 006, 007, 008, 011 | 8 (MAS §6 loses the frames after bad parity) | pass 3/3 |
| `srx_line_break_test` | directed | 40-cycle low breaks from IDLE, as a missing stop, after both errors, and right after a bad-parity frame; then 4 good frames | §6, §8.3, §13.3 | `a_wait_hold`, `a_wait_exit`, SB | `cg_wait.cp_len.line_break` | 006, 007, 011 | 5 | pass 3/3 |
| `srx_noise_test` | random | 2000 random line bits (60% ones), then 20 random frames | §4.4, §13.3 | all FSM assertions, SB | `c_idle_hold`, `cg_wait` | 001, 006, 011 | 15 | pass 3/3 |
| `srx_random_test` | constrained random | 6 × 80 frames; knobs drawn by `randomize()` within `c_ranges`, including starts right after invalid frames, mid-frame resets and long gaps (9–40 cycles) | all | everything | everything | 001–012 | 150 | pass 3/3 |
| `srx_parity_b2b_test` | expected failure | good frame, bad-parity frame, good frame with no gap | §6 | SB, `a_stop_bad_parity` | — | 007 | — | XFAIL as expected (SRX-BUG-001) |

The regression (`make regress`) runs every test except `srx_parity_b2b_test` on
seeds 1, 7 and 42 with the waiver (D7), then runs `srx_parity_b2b_test` without it.
That run must fail with `SRX_SB_MISMATCH` while the RTL has SRX-BUG-001; if it ever
passes, the regression fails, so the defect's status is tracked in every regression.

## Coverage closure

Every run writes its covergroup bins and cover-property hits to
`<test>_s<seed>.dat` (`--coverage-user`). `make cov-summary` merges all runs of the
regression with `verilator_coverage` and prints, per covergroup, the bins hit, every
hole, illegal-bin hits and cover properties never hit. Each run also prints
`FCOV <cg> samples=<n> pct=<p>`, so a covergroup that was never sampled is visible.

| Covergroup | Content | Goal (merged regression) |
| --- | --- | --- |
| `cg_cycle` | every cycle: `done` in its expected slot, or quiet; illegal: done outside the slot, no done in the slot | 100%, 0 illegal hits |
| `cg_frame` | 256 data values; corner patterns × outcome; outcome; previous outcome × gap and × outcome; START slot × outcome; done vs line verdict (2 illegal bins) | 100%, 0 illegal hits |
| `cg_wait` | WAIT_STOP length (1, 2–3, 4–15, 16+) × stop-error cause; cause incl. parity error | 100% |
| `cg_reset` | phase hit (8), length (1, 2–3, 4+) × line at release, phase × line at release | 100% |
| `cg_hazard` | a start bit right after a parity error / after a stop error | 100% |
| cover properties | every assertion antecedent (`c_*`, 14) | all hit |

Closure rule: a hole is closed with stimulus, or recorded here as unreachable with
the reason. Holes closed so far:
- the corner patterns with errors, and the first frame after a long gap (the directed prefix of `srx_parity_error_test`);
- reset phase × release line (the release-low half of `srx_reset_phase_seq`).

Unreachable by construction: a WAIT_STOP longer than one cycle caused by a parity
error alone. It needs a 0 right after the good stop bit, which is the SRX-BUG-001
signature. There, under the waiver, the framer samples nothing until the MAS §6
path and the RTL path agree again (D8). So `cg_wait.x_len_cause` crosses the
length with the stop-error causes only, and the signature has its own bin
(`cg_hazard`).

## Ambiguities and decisions

| ID | Question | Decision and reason |
| --- | --- | --- |
| D1 | Frame timing. The §17 waveforms show the first data bit right after a one-cycle start bit. The §6 FSM goes IDLE → START → DATA, and START does not look at the line. | The §6 FSM is normative: it is the explicit behavioral definition, and the RTL follows it. A frame on the line is start bit, one START-cycle slot (value ignored, randomized), 8 data bits, parity, stop. Formal deviation FD-1 below. |
| D2 | What is `out_byte` outside `done`? | Unspecified ("after successful reception", §5.2). Compared only when `done` is high. |
| D3 | `done` timing | Registered: high in the cycle after the stop bit is sampled (§17 waveform, §5.4). |
| D4 | Parity definition | Odd: data + parity carry an odd number of ones (§6.3 "across data and parity bit", §13.1). |
| D5 | §6.2 calls the shift register "left-shifting", but §2.1/§3.2/§4.1 require LSB first. | LSB first; it is stated three times and explicitly. Formal deviation FD-3 below. |
| D6 | A frame starting immediately after an invalid frame | Specified by §6 (WAIT_STOP holds while the line is low) and exercised: directed in `srx_invalid_b2b_test` and `srx_line_break_test`, and in random stimulus when `b2b_after_invalid` is drawn. After a bad-parity frame it exposes SRX-BUG-001. |
| D7 | Known-defect waiver | `+waive_SRX_BUG_001` never changes the reference model, and it retires itself. At the defect's signature, the scoreboard follows two hypotheses: the MAS §6 model, and a copy that takes the RTL path. It keeps whichever one the DUT's outputs match. If only the RTL path matches, the cycle is logged `SRX_WAIVED_BUG_001` and counted (`waived_bug001=`). If only the §6 path matches, the waiver was not needed and is counted as `bug001_spec=`. If the outputs cannot tell them apart before the paths reconverge, it is counted as `bug001_undecided=`. If neither matches, it is a mismatch. `a_stop_bad_parity` waives only the exact signature (state IDLE, done low). With the suggested RTL fix applied, the waived regression tests pass with `waived_bug001=0` (fix check, `make checkers`). The unwaived reproduction runs in every regression. |
| D8 | Coverage framing after SRX-BUG-001 | The framer always follows MAS §6. Under the waiver, at the signature it samples nothing while a shadow of the RTL path runs beside it, and it resumes when both paths are in the same state (`blind_windows=` count). It shares no rule with the scoreboard, and it is correct for both the defective and the fixed RTL. |
| D9 | Latency. §5.4, §9.2 and §12.2 give 10 cycles (§5.4 adds them up as 1+8+1+1, which is 11 bits). The §6 FSM needs a START cycle and a registered `done`. | Latency is fixed, so it is checked as a fixed value: 12 cycles from the start bit sampled in IDLE to `done` (`a_latency`, every frame). Formal deviation FD-2 below. |

### Formal deviations (spec conflicts decided here)

The specification owner has not answered these questions, so each one is
recorded as a formal deviation. Each record gives the decision, the evidence
that the environment follows it, and what would change if the owner ruled the
other way. Sign-off accepts them as deviations, not as resolved.

| ID | Conflict | Decision | Evidence | If ruled the other way |
| --- | --- | --- | --- | --- |
| FD-1 (D1) | §17 waveform framing vs the §6 FSM | §6 FSM | `srx_spec_as_drawn_test` drives the waveforms as drawn. The DUT matches the §6 model on every cycle and receives `a5 a5 b1` for the labels `4b 62 / 4b` (logged every regression, `SRX_D1`). | If §17 is normative, the RTL is wrong (it would lose or corrupt every frame): a new RTL bug, and the model's START step and `srx_frame.to_bits` lose the slot cycle. |
| FD-2 (D9) | "10 cycles" (§5.4, §9.2, §12.2) vs the §6 FSM (12) | 12 cycles, fixed | `a_latency` passes on every frame of every test; `latency_ok` equals `done` in every `SRX_SVA_COVER` line | If 10 is normative, the RTL misses it by 2 cycles on every frame: a new RTL bug; `LATENCY` in `srx_sva.sv` becomes 10. |
| FD-3 (D5) | §6.2 "left-shifting" vs LSB first (§2.1, §3.2, §4.1) | LSB first | `srx_all_bytes_test` (all 256 values) and `a_done_byte`; mutant M1 (MSB first) is caught | If MSB first is normative, the RTL is wrong on every non-palindromic byte; the model and tracker shift direction flip. |

### Retiring the SRX-BUG-001 waiver when the RTL is fixed

The waiver is a temporary measure for one reported defect. Once a fixed RTL is
supplied:
1. `make checkers` already runs the fix check. On the fixed RTL, the waived tests
   must show `waived_bug001=0`, and `srx_parity_b2b_test` must pass without the
   waiver.
2. Run `make regress` with `WAIVE` unset for every test. Then move
   `srx_parity_b2b_test` from `make known-bug` into the regression list as a normal
   passing test (it becomes the regression test for SRX-BUG-001).
3. Remove `+waive_SRX_BUG_001` handling from the scoreboard, `srx_sva.sv` and the
   coverage framer. Without the blind window, restore the parity-error cause in
   `cg_wait.x_len_cause`, where a WAIT_STOP longer than one cycle after a parity
   error becomes reachable.

Until then, the unwaived reproduction runs in every regression, so the defect
cannot silently disappear from view.

## Stimulus, timing and completion

- Clock 10 ns. From time 0 the driver holds `reset` high and the line high, so no pin is undriven before the first edge. It then applies `in`/`reset` 1 ns after the rising edge; it fetches the next item at the falling edge, so back-to-back items keep their exact timing, and drives the line high (reset low) in any cycle with no item. It reports those cycles (`idle_cycles_no_item=`). The monitor samples every pin with `#1step`. One line bit per cycle (§2.1).
- Each frame descriptor (`srx_frame`) randomizes the data and the START-slot value. Bad parity, the missing-stop length (1–6), and the idle gap are drawn by `srx_frames_seq` from its knobs, in one place. The gap is 1–8 cycles, or 9–40 cycles for 5% of the gaps. Sequence knobs are `rand` with `c_ranges`. Weighted choices use `$urandom_range` (the tool ignores `dist`).
- Seeds: `+verilator+seed+N` (the regression uses 1, 7, 42), printed in every log with the test's requirement list.
- End of test: see "Test list". A 20 ms timeout guards against hangs.

## Sign-off criteria

Verification of this block is complete when all of the following hold, each shown
by captured output in `docs/results/` (`make evidence`):

| # | Criterion | Evidence | Status |
| --- | --- | --- | --- |
| 1 | Every requirement SRX-REQ-001..012 has at least one checker and one test (table above) | this plan | met |
| 2 | Regression: 13 tests × seeds 1, 7, 42 = 39 runs pass, each with its minimum frames; the tracked SRX-BUG-001 reproduction fails as expected | `regression.txt`, `runs.txt` | met (39/39, XFAIL as expected) |
| 3 | Merged coverage 100% on every covergroup, 0 illegal-bin hits, 14/14 cover properties | `coverage.txt` | met |
| 4 | Every RTL defect reproduced by a test that fails with its signature, and reported | `known_bugs.txt`, `bugs.md` | met (SRX-BUG-001) |
| 5 | Checker efficacy: each mutant caught by its intended checker; the suggested fix makes the waiver unused | `checkers.txt` | met (9/9; fix check 3/3) |
| 6 | Every ambiguity has a decision; every spec conflict is a recorded formal deviation | this plan (D1–D9, FD-1..3) | met, with FD-1..3 open for the spec owner |

A failing criterion blocks sign-off; nothing is waived silently. SRX-REQ-007 is
the only requirement the RTL does not meet (SRX-BUG-001); it is signed off as "bug
found and reported", not as passing.

## Known gaps

- Two-state simulation: X on `in` is not modeled.
- `out_byte` is not checked between `done` pulses (D2).
- FD-1..FD-3 are decided here, pending the specification owner.
