# Serial Data Receiver: test plan

Source: `ref/spec/serial_dp_mas.pdf` (MAS-SERIAL-RX-001 v1.0); sections are cited as §n.
DUT: `ref/rtl/serial_dp.sv` and `ref/rtl/parity.sv`, top `serial_dp` (clk, in, reset, out_byte[7:0], done).
Environment: `tb/` (SystemVerilog UVM on Verilator 5.053, `toolchain.md`).

| File | Role |
| --- | --- |
| `tb/src/srx_if.sv` | pin interface, driver/monitor clocking blocks, timing contract |
| `tb/src/srx_agent.svh` | driver (one line bit per cycle, line idles high when no item is pending), passive monitor |
| `tb/src/srx_ref_model.svh` | reference model: transcription of the MAS §6 FSM, from the spec only |
| `tb/src/srx_scoreboard.svh` | per-cycle comparison of `done`, and of `out_byte` on done; known-defect handling at the compare (D7) |
| `tb/src/srx_sva.sv` | FSM-diagram, output and parity assertions with antecedent covers; binds itself to `serial_dp` |
| `tb/src/srx_coverage.svh` | covergroups `cg_frame`, `cg_wait`, `cg_reset`, `cg_hazard`, with a private spec framer |
| `tb/src/srx_items.svh`, `srx_seqs.svh`, `srx_tests.svh` | frame descriptor, sequences, tests |

## Requirements and traceability

Checks: SB = scoreboard `SRX_SB_MISMATCH`; `a_*` = assertions in `srx_sva.sv`;
`c_*` = their antecedent covers. Coverage names are `covergroup.coverpoint`.

| ID | Requirement | Source | Checked by | Coverage | Tests |
| --- | --- | --- | --- | --- | --- |
| SRX-REQ-001 | A low line in IDLE is a start bit (IDLE → START); a high line keeps IDLE | §4.4, §6 FSM | `a_idle_to_start`, `a_idle_hold`; SB | `c_idle_start`, `c_idle_hold`; `cg_frame.cp_gap` | smoke, noise, random |
| SRX-REQ-002 | START lasts one cycle, then 8 DATA cycles, PARITY, STOP | §5.4, §6 FSM, §6.1 | `a_start_to_data`, `a_data_continue`, `a_data_to_parity`, `a_parity_to_stop`; SB | `c_start_state`, `c_data_continue`, `c_data_last`, `c_parity` | smoke, spec_example, random |
| SRX-REQ-003 | Data is received LSB first into `out_byte` | §2.1, §3.2, §4.1, §7.1 | `a_done_byte` (tracker from `in`); SB | `cg_frame.cp_data` (256 values), `cp_data_class`, `x_class_outcome` | all_bytes, parity_error (corner patterns), random |
| SRX-REQ-004 | `done` is a one-cycle pulse carrying the valid byte, in the cycle after the stop bit | §4.1, §5.2, §5.4, §17 | `a_done_one_cycle`, `a_done_after_valid_stop`; SB | `c_done`; `cg_frame.cp_done` (illegal: done disagrees with the line) | smoke, all_bytes, random |
| SRX-REQ-005 | Odd parity over data + parity bit; a parity failure gives no `done` | §4.4, §6.3, §8.3, §13.1 | `a_stop_valid`, `a_parity_matches` (DUT parity vs tracker), `a_done_after_valid_stop`; SB | `c_stop_valid`, `c_bad_parity`; `cg_frame.cp_outcome.parity_err`, `x_class_outcome` | parity_error, random |
| SRX-REQ-006 | Stop bit 0: no `done`; wait in WAIT_STOP until the line is high, then IDLE | §4.4, §6 FSM, §8.3, §13.3 | `a_stop_missing`, `a_wait_hold`, `a_wait_exit`; SB | `c_stop_missing`, `c_wait_hold`, `c_wait_exit`; `cg_wait.x_len_cause`; `cg_hazard.stop_err_then_start` | stop_error, invalid_b2b, line_break |
| SRX-REQ-007 | A bad-parity frame with a good stop bit also goes to WAIT_STOP | §6 FSM ("in == 0 or odd_parity == 0") | `a_stop_bad_parity`; SB | `c_bad_parity`; `cg_hazard.parity_err_then_start` | parity_b2b (**expected failure: SRX-BUG-001**), invalid_b2b, line_break (waived, counted) |
| SRX-REQ-008 | Back-to-back frames and arbitrary idle gaps, after any kind of frame | §12.1, §17 | SB | `cg_frame.cp_gap`, `x_outcome_gap`, `x_prev_gap`, `x_prev_outcome` | back_to_back, invalid_b2b, random |
| SRX-REQ-009 | Synchronous reset returns to IDLE from any phase with `done` low, for any length and line value | §5.2, §10.2, §10.3 | `a_reset`; SB | `c_reset`, `c_reset_frame`; `cg_reset.cp_phase` (8 phases incl. stop bit high and the done cycle), `cp_len`, `x_len_line` | reset, random (mid-frame resets) |
| SRX-REQ-010 | The line value during START is not examined | §6 FSM (START → DATA "next clock") | `a_start_to_data`; SB | `cg_frame.cp_start_slot`, `x_slot_outcome` | all_bytes, random |
| SRX-REQ-011 | Recovery after noise, false starts and long line breaks | §8.3, §13.3 | all FSM assertions; SB | `cg_wait.cp_len.line_break`, `x_len_cause` | noise, line_break, stop_error |

SRX-REQ-001..011 are every behavior the MAS states for this block; it has no
registers or configuration parameters. Requirements the MAS states only as
waveforms (§17) are covered through D1.

## Test list

Every test starts with a 2-cycle reset (`srx_reset_seq`). A test passes only if
the run exits 0 with "TEST PASSED": no `SRX_SB_MISMATCH`, no `SRX_SVA` error, no
illegal coverage bin, no UVM timeout (20 ms), and at least the listed number of
valid frames (done pulses) compared (`SRX_SB_NOCHECK` otherwise). Each test prints
its requirement list (`reqs=`) in its log. Focused tests use knob values outside
the ranges `srx_random_test` draws from (`c_ranges`: bad parity 0–40%, bad stop
0–30%, back-to-back 0–90%, mid-frame reset 0–5%).

| Test | Type | Stimulus | Main checkers | REQs | Min frames |
| --- | --- | --- | --- | --- | --- |
| `srx_model_selftest` | self-test | five hand-worked bit strings into the reference model (valid 0x4b, bad parity, bad parity then 0 → WAIT_STOP, missing stop, 0x00) | expected values | model | 0 |
| `srx_smoke_test` | smoke | 10 good frames with gaps, START slot 0 | SB, all FSM assertions | 001–004 | 10 |
| `srx_spec_example_test` | directed | MAS §17 frames 0x4b, 0x62 (good), 0x4b, 0x62 (bad parity), re-timed per D1 | SB, `a_stop_valid` | 002–005, 008 | 3 |
| `srx_all_bytes_test` | directed | all 256 bytes, START slot alternating, gaps 0–4 | SB, `a_done_byte` | 003, 004, 008, 010 | 256 |
| `srx_parity_error_test` | directed + focused random | 0x00/0xFF/0x55/0xAA in all four outcomes after a 6-cycle first gap; then 150 frames, bad parity 60% | SB, `a_parity_matches`, `a_stop_valid` | 003, 005, 006, 007 | 30 |
| `srx_stop_error_test` | focused random | 150 frames, missing stop 50% (1–6 cycles), bad parity 15% | `a_stop_missing`, `a_wait_hold`, `a_wait_exit`, SB | 006, 011 | 30 |
| `srx_back_to_back_test` | focused random | 200 frames, 100% back to back | SB | 008 | 200 |
| `srx_reset_test` | directed + focused random | resets in IDLE, START, DATA, PARITY, STOP (line low and high), WAIT_STOP and the done cycle; lengths 1, 2, 3, 5 released with the line low and high; then 100 frames with 20% cut by a reset | `a_reset`, SB | 009 | 40 |
| `srx_invalid_b2b_test` | directed | ×8: stop error then a start bit at once, both errors then a start bit at once, a valid frame, bad parity (good stop) then a start bit at once | SB, FSM assertions; SRX-BUG-001 waived and counted | 006, 007, 008, 011 | 16 |
| `srx_line_break_test` | directed | 40-cycle low breaks from IDLE, as a missing stop, after both errors, and right after a bad-parity frame; then 4 good frames | `a_wait_hold`, `a_wait_exit`, SB | 006, 007, 011 | 5 |
| `srx_noise_test` | random | 2000 random line bits (60% ones), then 20 random frames | all FSM assertions, SB | 001, 006, 011 | 15 |
| `srx_random_test` | constrained random | 6 × 80 frames; knobs drawn by `randomize()` within `c_ranges`, including starts right after invalid frames and mid-frame resets | everything | 001–011 | 150 |
| `srx_parity_b2b_test` | expected failure | good frame, bad-parity frame, good frame with no gap | SB, `a_stop_bad_parity` | 007 | — |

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
| `cg_frame` | 256 data values; corner patterns × outcome; outcome; previous outcome × gap and × outcome; START slot × outcome; done vs line verdict (2 illegal bins) | 100%, 0 illegal hits |
| `cg_wait` | WAIT_STOP length (1, 2–3, 4–15, 16+) × stop-error cause; cause incl. parity error | 100% |
| `cg_reset` | phase hit (8), length (1, 2–3, 4+) × line at release | 100% |
| `cg_hazard` | a start bit right after a parity error / after a stop error | 100% |
| cover properties | every assertion antecedent (`c_*`, 14) | all hit |

Closure rule: a hole is closed with stimulus, or recorded here as unreachable with
the reason. Holes closed so far: the corner patterns with errors and the first frame
after a long gap (the directed prefix of `srx_parity_error_test`). Unreachable by
construction: a WAIT_STOP longer than one cycle caused by a parity error alone. It
needs a 0 right after the good stop bit, which is the SRX-BUG-001 hazard; under the
waiver the framer follows the DUT there (D8). So `cg_wait.x_len_cause` crosses the
length with the stop-error causes only, and the hazard has its own bin.

## Ambiguities and decisions

| ID | Question | Decision and reason |
| --- | --- | --- |
| D1 | Frame timing. The §17 waveforms show the first data bit right after a one-cycle start bit. The §6 FSM goes IDLE → START → DATA, and START does not look at the line. §5.4/§9.2/§12 say "10 cycles" for 1+8+1+1 = 11 bits. | The §6 FSM is normative: it is the explicit behavioral definition, and the RTL follows it. A frame on the line is start bit, one START-cycle slot (value ignored, randomized), 8 data bits, parity, stop. The waveform timing is recorded as a spec inconsistency (`bugs.md`), not as an RTL bug. **Open question for the spec owner** (not yet answered). |
| D2 | What is `out_byte` outside `done`? | Unspecified ("after successful reception", §5.2). Compared only when `done` is high. |
| D3 | `done` timing | Registered: high in the cycle after the stop bit is sampled (§17 waveform, §5.4). |
| D4 | Parity definition | Odd: data + parity carry an odd number of ones (§6.3 "across data and parity bit", §13.1). |
| D5 | §6.2 calls the shift register "left-shifting", but §2.1/§3.2/§4.1 require LSB first. | LSB first; it is stated three times and explicitly. **Open question for the spec owner** (not yet answered). |
| D6 | A frame starting immediately after an invalid frame | Specified by §6 (WAIT_STOP holds while the line is low) and exercised: directed in `srx_invalid_b2b_test` and `srx_line_break_test`, and in random stimulus when `b2b_after_invalid` is drawn. After a bad-parity frame it exposes SRX-BUG-001. |
| D7 | Known-defect waiver | `+waive_SRX_BUG_001` never changes the reference model. At the compare, the scoreboard recognizes the defect's signature (the model just entered WAIT_STOP from a bad-parity frame with a good stop bit, and the next bit is a start bit) and resynchronizes the model to IDLE before that bit. Each event is logged (`SRX_WAIVED_BUG_001`) and counted (`waived_bug001=` in the scoreboard summary). `a_stop_bad_parity` reports a counted warning. The unwaived reproduction runs in every regression (test list). |
| D8 | Coverage framing after SRX-BUG-001 | Under the waiver, the coverage framer follows the same signature rule as the scoreboard, so frame coverage describes the frames the DUT received. |

## Stimulus, timing and completion

- Clock 10 ns. The driver applies `in`/`reset` 1 ns after the rising edge; it fetches the next item at the falling edge, so back-to-back items keep their exact timing, and drives the line high (reset low) in any cycle with no item. The monitor samples every pin with `#1step`. One line bit per cycle (§2.1).
- Each frame descriptor (`srx_frame`) randomizes the data, the START-slot value, bad parity, the missing-stop length (1–6) and the idle gap (0–8). Sequence knobs are `rand` with `c_ranges`. Weighted choices use `$urandom_range` (the tool ignores `dist`).
- Seeds: `+verilator+seed+N` (the regression uses 1, 7, 42), printed in every log with the test's requirement list.
- End of test: see "Test list". A 20 ms timeout guards against hangs.

## Known gaps

- Two-state simulation: X on `in` is not modeled.
- `out_byte` is not checked between `done` pulses (D2).
- The frame timing conflict D1 and the shift-direction wording D5 are resolved by decision, pending the spec owner.
