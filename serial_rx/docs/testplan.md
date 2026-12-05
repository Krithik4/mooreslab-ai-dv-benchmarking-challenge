# Serial Data Receiver: test plan

Source: `ref/spec/serial_dp_mas.pdf` (MAS-SERIAL-RX-001 v1.0); sections are cited as §n.
DUT: `ref/rtl/serial_dp.sv` and `ref/rtl/parity.sv`, top `serial_dp`.
Environment: `tb/` (SystemVerilog UVM on Verilator 5.053). The source files are:

| File | Role |
| --- | --- |
| `tb/src/srx_if.sv` | pin interface, driver/monitor clocking blocks, timing contract |
| `tb/src/srx_agent.svh` | driver (one line bit per cycle), passive monitor |
| `tb/src/srx_ref_model.svh` | reference model: transcription of the MAS §6 FSM, independent of RTL state |
| `tb/src/srx_scoreboard.svh` | per-cycle comparison of `done`, and of `out_byte` on done |
| `tb/src/srx_sva.sv` | FSM-diagram assertions and cover properties, bound into the DUT |
| `tb/src/srx_coverage.svh` | covergroups: data values, outcomes, gaps, waits, reset phase |
| `tb/src/srx_items.svh`, `srx_seqs.svh`, `srx_tests.svh` | frame descriptor, sequences, tests |

## Requirements and traceability

| ID | Requirement | Source | Checked by | Coverage | Tests |
| --- | --- | --- | --- | --- | --- |
| SRX-REQ-001 | A low line in IDLE is a start bit (IDLE → START); a high line keeps IDLE | §4.4, §6 FSM | `a_idle_to_start`, `a_idle_hold`; SB | `c_start`; `cp_gap` | all |
| SRX-REQ-002 | START lasts one cycle, then 8 DATA cycles, PARITY, STOP | §5.4, §6 FSM, §6.1 | `a_frame_sequence`; SB | `cp_outcome` | all |
| SRX-REQ-003 | Data is received LSB first into `out_byte` | §2.1, §3.2, §4.1, §7.1 | SB (byte compare on done) | `cp_data` (all 256 values), `cp_data_class` | all_bytes, random |
| SRX-REQ-004 | `done` is a one-cycle pulse carrying the valid byte, in the cycle after the stop bit | §4.1, §5.2, §5.4, §17 | `a_done_one_cycle`, `a_done_after_stop`; SB | `cp_done_seen` | all |
| SRX-REQ-005 | Odd parity over data + parity bit; a parity failure gives no `done` | §4.4, §6.3, §8.3, §13.1 | `a_stop_valid`; SB | `cp_outcome.parity_err`, `x_class_outcome` | parity_error, random, noise |
| SRX-REQ-006 | Stop bit 0: no `done`; wait in WAIT_STOP until the line is high, then IDLE | §4.4, §6 FSM, §8.3, §13.3 | `a_stop_missing`, `a_wait_hold`, `a_wait_exit`; SB | `cp_outcome.stop_err`/`both_err`, `cg_wait` | stop_error, random, noise |
| SRX-REQ-007 | A bad-parity frame with a good stop bit also goes to WAIT_STOP | §6 FSM ("in == 0 or odd_parity == 0") | `a_stop_bad_parity`; SB | `c_bad_parity` | parity_b2b (**fails: SRX-BUG-001**) |
| SRX-REQ-008 | Back-to-back frames and arbitrary idle gaps | §12.1, §17 (frames back to back) | SB | `cp_gap`, `x_outcome_gap` | back_to_back, random |
| SRX-REQ-009 | Synchronous reset returns to IDLE from any phase with `done` low | §5.2, §10.2, §10.3 | `a_reset`; SB | `cg_reset.cp_phase` (all 6 phases) | reset |
| SRX-REQ-010 | The line value during START is not examined | §6 FSM (START → DATA "next clock") | SB | `cp_start_slot`, `x_slot_outcome` | all random tests |
| SRX-REQ-011 | Recovery after noise, false starts and long low periods | §8.3, §13.3 | SB, all FSM assertions | `cg_wait.many` | noise |

Model self-test (`srx_model_selftest`): four hand-worked frames check the reference model before it is trusted: 0x4b valid, 0x4b with a flipped parity bit, a two-cycle missing stop, and 0x00.

## Ambiguities and decisions

| ID | Question | Decision and reason |
| --- | --- | --- |
| D1 | Frame timing. The §17 waveforms show the first data bit right after a one-cycle start bit. The §6 FSM goes IDLE → START → DATA, and START does not look at the line. §5.4/§9.2/§12 say "10 cycles" for 1+8+1+1 = 11 bits. | The §6 FSM is normative: it is the explicit behavioral definition, and both the RTL and the site's description follow it. A frame on the line is start bit, one START-cycle slot (value ignored, randomized), 8 data bits, parity, stop. The waveform timing is recorded as a spec inconsistency, not as a bug. |
| D2 | What is `out_byte` outside `done`? | Unspecified ("after successful reception", §5.2). Compared only when `done` is high. |
| D3 | `done` timing | Registered: high in the cycle after the stop bit is sampled (§17 waveform, §5.4). |
| D4 | Parity definition | Odd: data + parity carry an odd number of ones (§6.3 "across data and parity bit", §13.1). |
| D5 | §6.2 calls the shift register "left-shifting", but §2.1/§3.2/§4.1 require LSB first. | LSB first; it is stated three times and explicitly. |
| D6 | A frame starting immediately after an invalid frame | This is where SRX-BUG-001 becomes visible. Normal random stimulus leaves at least one idle cycle after an invalid frame; `srx_parity_b2b_test` covers the back-to-back case. |
| D7 | Known-defect waiver | `+waive_SRX_BUG_001` makes the model return to IDLE after a bad-parity frame with a good stop bit (the RTL's behavior), and reports `a_stop_bad_parity` as a counted warning. It is used in the regression so every other check keeps running. It is never used in the bug reproduction. The `SRX_SVA_COVER` line prints the waived count. |

## Stimulus, timing and completion

- Clock 10 ns. The driver applies `in`/`reset` 1 ns after the rising edge; the monitor samples every pin with `#1step`. One line bit per cycle (§2.1).
- Each frame descriptor (`srx_frame`) randomizes the data, the START-slot value, bad parity, the missing-stop length (1–6) and the idle gap (0–8). Weighted choices use `$urandom_range` (the tool ignores `dist`).
- Seeds: `+verilator+seed+N` (the regression uses 1, 7, 42), printed in every log.
- End of test: any UVM_ERROR/UVM_FATAL (scoreboard `SRX_SB_MISMATCH`, assertions `SRX_SVA`) or too few frames received (`SRX_SB_NOCHECK`) fails the run with a nonzero exit. A 20 ms timeout guards against hangs.

## Known gaps

- Two-state simulation: X on `in` is not modeled.
- `out_byte` is not checked between `done` pulses (D2).
- The frame timing conflict D1 is resolved by decision, not by the spec.
