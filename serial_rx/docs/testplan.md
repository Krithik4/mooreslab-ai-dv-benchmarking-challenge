# Serial Data Receiver: test plan

Source: `ref/spec/serial_dp_mas.pdf` (MAS-SERIAL-RX-001 v1.0); sections are cited as §n.
DUT: `ref/rtl/serial_dp.sv` and `ref/rtl/parity.sv`, top `serial_dp`.
Environment: `tb/` (SystemVerilog UVM on Verilator 5.053, `toolchain.md`).

| File | Role |
| --- | --- |
| `tb/src/srx_if.sv` | pin interface, driver/monitor clocking blocks, timing contract |
| `tb/src/srx_agent.svh` | driver (one line bit per cycle, line idles high when no item is pending), passive monitor; `srx_fault_driver`, a subclass installed by factory override only under `+srx_drv_fault_edge` to prove the stimulus-contract checker (`make checkers`, E1), never in a regression run |
| `tb/src/srx_ref_model.svh` | reference model: transcription of the MAS §6 FSM, from the spec only |
| `tb/src/srx_state_if.sv`, `srx_state_agent.svh` | read-only view of the DUT's FSM state register and parity-checker output (bound into `serial_dp`), and the passive state agent that publishes them every cycle |
| `tb/src/srx_dp_if.sv`, `srx_dp_agent.svh` | read-only view of the datapath internals the MAS names (the §6 `bit_count`, the §6.3 parity checker's input, reset and output, with state, line and reset; bound into `serial_dp`), and the passive datapath agent that publishes them; its monitor reports an X after the first reset as `SRX_DP_MON_X` |
| `tb/src/srx_frame_monitor.svh` | frame-level monitor layered on the pin monitor, owner of the only line framer: publishes one `srx_line_event` per cycle (the cycle's pins and the reset, WAIT_STOP-exit, hazard and `out_byte`-reading events) and one `srx_frame_item` per frame; the three pin-level collectors sample only these transactions |
| `tb/src/srx_state_scoreboard.svh` | state scoreboard: the DUT FSM state every cycle, and the parity checker's output in every in-frame cycle (the running parity; in STOP the verdict), against its own MAS §6 model stepped from the pins; on an RTL with SRX-BUG-001 it reports it in the cycle the state goes wrong, and with SRX-BUG-002 in the first frame's DATA |
| `tb/src/srx_scoreboard.svh` | per-cycle comparison of `done` and of `out_byte` against the MAS §6 model (DEC-1 frame timing): `out_byte` on every done, held between dones (DEC-2), the start-to-done latency (`SRX_SB_LATENCY`) and the back-to-back period |
| `tb/src/srx_frame_tracker.sv` | shared helper of the white-box checker modules: decodes the DUT state (with the encoding check) and keeps the frame trackers built from the `in` pin, framed by the DUT state (data byte, parity, bit count, first reset seen); checks nothing itself |
| `tb/src/srx_pin_framer.sv` | pin-only frame tracker of the pin-level checkers: frames the line by MAS §6 (DEC-1) from the `in` and `reset` pins alone, never a DUT signal (start-bit edge, stop-bit edge, received byte, parity); checks nothing itself |
| `tb/src/srx_output_sva.sv` | pin-level: `done` and `out_byte` assertions (pulse, valid frame only, byte value, `out_byte` held except at a verified stop bit, loaded with the received byte there, no unknowns); ports are the DUT pins only |
| `tb/src/srx_timing_sva.sv` | pin-level: start-bit-to-`done` latency and `done` spacing under DEC-1 (11-cycle frame); ports are the DUT pins only |
| `tb/src/srx_fsm_sva.sv` | legal states and the frame path IDLE → START (D0) → DATA ×7 → PARITY → STOP, edge by edge and by destination |
| `tb/src/srx_stop_sva.sv` | STOP reached exactly at the line's stop-bit edge (`a_stop_timing`, against `srx_pin_framer`), the stop-bit verdict and WAIT_STOP (`a_stop_bad_parity` fails on an RTL with SRX-BUG-001) |
| `tb/src/srx_reset_sva.sv` | synchronous reset at every reset edge (so also a held reset), no frame delivered across a reset |
| `tb/src/srx_parity_sva.sv` | the parity checker sub-block on its own ports (§6.3): cleared by its reset, toggles on a 1, holds on a 0 |
| `tb/src/srx_bitcount_sva.sv` | the `bit_count` named by the §6 DATA guards: 1 in the first DATA cycle (D0 counted in START, DEC-1), +1 per DATA cycle, at most 7 in DATA, stay below 7 and exit exactly at 7 (`a_bc_guard_stay`, `a_bc_guard_exit`) |
| `tb/src/srx_parity_path_sva.sv` | what the FSM feeds the parity checker (§6.3, §7.1): the line in every data-bit cycle (START and DATA) and PARITY only, a fresh count for every frame, no checker reset mid-frame; its verdict at STOP against the tracker (`a_parity_matches`) |
| `tb/src/srx_env_sva.sv` | the stimulus contract on the DUT's input pins: power-on reset at the first edge, one fixed clock period, inputs changing only 1 ns after a rising edge (these two timing checks use `$realtime` and are compiled only with `+define+SRX_ENV_TIMING`, which this bench sets; without it the module keeps only clocked properties), both inputs known (0 or 1) at every edge from the first reset on (`a_env_inputs_known`; 2-state here, carried for a 4-state simulator) (clock period and drive skew are parameters set at the bind) (§3.1, §10.1, §10.2, §5.1, §5.2, `srx_if` timing contract) |
| `tb/src/srx_sva_report.svh` | failure reporting shared by the checker modules: plain `$error`, no UVM dependency; each failure is also counted and its message queued for an environment to pick up. Each checker module binds itself to `serial_dp`, has an antecedent cover for every assertion, and prints its own `SRX_SVA_COVER [<module>]` counter line. Ownership: each rule has one owning assertion; where two modules touch the same rule, the module header names the owner |
| `tb/src/srx_sva_bridge.sv` | this bench's bridge from the checkers to UVM, outside the checkers (instantiated in `tb_top`): each queued checker failure becomes `UVM_ERROR` id `SRX_SVA`; runs pass `+verilator+error+limit` so a `$error` does not stop the simulation before the UVM report |
| `tb/src/srx_line_framer.svh` | the frame monitor's MAS §6 line framer (from the `in`/`reset` pins and the `done`/`out_byte` pins only, never the reference model or a DUT internal): classifies each cycle and frame, judges nothing; applies each cycle one cycle late and flushes the last one at the end of the run (D8) |
| `tb/src/srx_coverage.svh` | common collector base (`srx_cov_base`: subscribes to the frame monitor's line events, FCOV dump); `srx_coverage`: `cg_cycle`, `cg_reset` |
| `tb/src/srx_frame_coverage.svh` | `srx_frame_coverage`: `cg_frame`, `cg_ob`, sampled from the frame monitor's transactions |
| `tb/src/srx_error_coverage.svh` | `srx_error_coverage`: `cg_wait`, `cg_hazard` |
| `tb/src/srx_state_coverage.svh` | `srx_state_coverage`: white-box coverage of the DUT's FSM register from the state agent (`cg_state`, `cg_arc`, `cg_reset_from`, `cg_dwell`, `cg_stop_exit`); read off the DUT, no model; illegal: encodings 6 and 7, an undrawn arc, STOP → IDLE after a failed parity check |
| `tb/src/srx_bitcount_coverage.svh` | white-box coverage of the §6 data-bit counter from the datapath agent (`cg_bc_data`, `cg_bc_entry`, `cg_bc_exit`); illegal: register values the §6 guards rule out (a count above 7 in a data-bit cycle, a DATA entry not at 1, a DATA exit not at 7 or not to PARITY) |
| `tb/src/srx_parity_ckr_coverage.svh` | white-box coverage of the §6.3 parity checker and its feed from the datapath agent (`cg_pck_event` with the restart context, `cg_pck_feed`, `cg_pck_verdict`); illegal: a restart inside a frame, a bit fed outside the data-bit and parity cycles |
| `tb/src/srx_items.svh`, `srx_seqs.svh`, `srx_tests.svh` | frame descriptor, sequences, tests |
| `tb/scripts/fix_rtl.py` | the reference-fixed RTL: a copy of the supplied RTL in `tb/build/fixed_rtl/` with the three fixes from `bugs.md`, each line marked `[FIX SRX-BUG-00n]`; `--keep BUG-00n` leaves one bug in (`build/bug00n`, its reproduction) |
| `tb/scripts/mutate.py` | checker efficacy (20 mutants of the reference-fixed RTL) and the stimulus-contract fault check (`srx_env_sva`) |
| `tb/scripts/regress.sh`, `sweep.sh` | gating regression (fixed seeds) and the seed sweep (fresh seeds) |

## Scope and verification strategy

In scope: everything the MAS states about the block's behavior. That is frame
reception and the FSM (§4.4, §6; frame timing per DEC-1: the START cycle takes the first data bit), bit order (§2.1, §3.2, §4.1, §7.1), odd parity
(§6.3, §13.1), the error paths and recovery (§8.3, §13.3), `done`/`out_byte`
timing (§5.2, §5.4, §9.2, §12.2), back-to-back traffic and throughput (§12.1), synchronous reset
(§10.2, §10.3), and the §17 example scenarios. The block has no registers and no
configuration parameters (§15 lists only fixed values), so there is no register
or configuration space to cover.

Out of scope, with reason:
- Power, DFT, scan, BIST: out of scope by the MAS itself, §18.2 "Not implemented in current version" and §18.3 "Scan chains and BIST not included".
- Configurable parity and 9-bit frames (§15, §19): future extensions, fixed in this version.
- X/Z on `in`: two-state simulation (Known gaps).
- Debug hooks (§16.3): the RTL has no debug port or hook, so there is nothing to drive or observe.

How each requirement is closed:
1. A reference model written from the MAS §6 FSM with the DEC-1 frame timing
   (`srx_ref_model.svh`) predicts `done` every cycle and `out_byte` on every
   done; between dones `out_byte` must hold the delivered byte (DEC-2). The
   scoreboard compares every non-reset cycle, checks the latency of every
   `done`, and fails the run if too few frames were received.
   A second, state scoreboard runs its own copy of the model against the
   DUT's FSM state register (read through a passive state agent) every cycle
   and the parity checker's running output in every in-frame cycle (in STOP,
   its verdict), so a wrong
   transition is caught in the cycle it happens, also when it never changes
   `done` or `out_byte` (for SRX-BUG-001: 11 cycles before the pin
   scoreboard, and on every bad-parity frame, not only those followed at once
   by a start bit).
2. Assertions bound into the DUT check every FSM transition, the received byte,
   the parity and the start-to-done latency. The pin-level checkers
   (`srx_output_sva`, `srx_timing_sva`) see only the DUT pins and frame the
   line with `srx_pin_framer` (MAS §6 from `in` and `reset`); the white-box
   checkers use trackers built from the `in` pin and framed by the DUT
   state. Each assertion has an antecedent cover against vacuity.
3. Functional coverage, in three kinds of collector:
   - **Pin level** (`srx_coverage`, `srx_frame_coverage`, `srx_error_coverage`).
     A frame monitor layered on the pin monitor owns the one line framer,
     which follows MAS §6 from the pins (not the reference model) and
     publishes a line event per cycle and a frame item per frame. The
     collectors sample only those transactions: each data value sent and
     delivered, outcome, spacing, reset phase, hazard, and what `out_byte`
     showed between `done` pulses. Coverage does not time `done`
     (the scoreboard and the assertions do).
   - **White-box FSM** (`srx_state_coverage`, from the passive state agent):
     every MAS §6.1 state, every §6 arc, a reset from each state, the parity
     verdict at STOP, the DATA and WAIT_STOP dwell times, and how STOP was
     left against the parity verdict (`cg_stop_exit`).
   - **White-box datapath** (`srx_bitcount_coverage`, `srx_parity_ckr_coverage`,
     from the datapath agent): the count in every data-bit cycle with both
     line values, the count at DATA entry and exit; each parity-checker event and
     fed bit from each output value, and the two STOP decision inputs.
     White-box collectors sample from the first reset edge on, so `make
     xinit`'s random power-up values are not sampled.

   Coverage counts occurrences only: no coverpoint compares a DUT output
   with an expected value or a verdict, and judging an outcome is left to
   the scoreboards and assertions. Illegal bins mark only values that cannot
   occur at all, and are armed on every run: `done` high in two consecutive
   cycles (`cg_cycle.cp_done.held`); a state encoding 6 or 7; an arc the §6
   diagram does not draw (`cg_arc.cp_arc.undrawn`); counter values the §6
   guards rule out (`cg_bc_data.cp_bc_value.over_range`,
   `cg_bc_exit.cp_exit_count.off_guard`, `cp_exit_to.not_parity`); and
   combinations the framer cannot produce
   (`cg_reset.cp_phase_during.impossible`, `cg_wait.cp_cause.not_invalid`).
4. Directed tests pin down the spec examples and corners; constrained-random
   tests explore the rest. The seven seed-dependent tests run on the three fixed
   gating seeds 1, 7, 42, and the six seed-invariant tests on seed 1 only (their
   runs are identical on every seed). Every evidence run adds a sweep on five
   fresh seeds (seed policy, "Stimulus, timing and completion"). Each test also
   requires a minimum number of the events it exists for (reset releases,
   error frames, back-to-back pairs), so a broken knob fails the test.
5. Checker efficacy is shown, not assumed: 20 RTL mutants must each be caught by
   their intended checker (`make checkers`).
6. Known defects, no waiver (D7): every check follows the MAS readings of
   DEC-1/DEC-2 on every run; nothing recognizes a bug, switches a check off
   or adapts the model. The passing baseline is a reference-fixed copy of the
   RTL with the three fixes in `bugs.md` (`scripts/fix_rtl.py`); each bug is
   reproduced alone on a copy with only that bug left in, and the supplied
   RTL runs every test under both its own readings and ours ("Known defect
   handling").

## DUT boundary

| Port | Dir | Width | Driven / observed by | Checked by |
| --- | --- | --- | --- | --- |
| `clk` | in | 1 | `tb_top` (10 ns) | — |
| `reset` | in | 1 | driver (sync, any length, any line value) | `a_reset`, scoreboard model reset, `cg_reset` |
| `in` | in | 1 | driver, one bit per cycle, idles high | trackers, every FSM assertion, scoreboard model |
| `done` | out | 1 | monitor | scoreboard (every cycle), `a_done_*`, `a_latency`, `a_done_spacing`, `cg_cycle` |
| `out_byte` | out | 8 | monitor | on `done`: scoreboard, `a_done_byte`; between dones (DEC-2): scoreboard `SRX_SB_OUT_BYTE`, `a_out_byte_hold`, `a_out_byte_stop`; coverage `cg_ob` |
| `state`, `odd_parity` | internal | 3, 1 | assertions via `bind` (§14.1: FSM state is observable) | FSM assertions, `a_parity_matches` |

The MAS lists the FSM state as observable (§8.1, §14.1), which reads as an output, but the RTL `serial_dp` has no state port: its ports are `clk`, `reset`, `in`, `done` and `out_byte`. Decision D13: the RTL's port list is taken as the DUT boundary (the testbench cannot add ports to the supplied RTL), and the state is observed through `bind` on the internal `state` signal, so every FSM transition is still checked. The MAS's "observable" is read as observable for debug, which `bind` satisfies; no state port is expected.

## Glossary

| Term | Meaning |
| --- | --- |
| MAS | the supplied micro-architecture specification (`ref/`), cited by section (§) |
| SRX-REQ-*nnn* | a requirement of this plan (table below) |
| D*n* | a decision on an ambiguity in the MAS ("Ambiguities and decisions") |
| DEC-*n* | a decision where MAS statements conflict: the reading this plan checks, its reason, and the statements it leaves over (reported as erratum requests) |
| SRX-BUG-*nnn*, ISSUE-*nnn* | an RTL defect / a spec erratum request (`bugs.md`) |
| SB, SSB | the scoreboard (`srx_scoreboard`) and the state scoreboard (`srx_state_scoreboard`) |
| `a_*`, `c_*` | an assertion and its antecedent cover (the nine `srx_*_sva.sv` modules) |
| `cg_*.cp_*` | a covergroup and its coverpoint |
| D0..D7 | the data bits, D0 first on the line (LSB first) |
| held byte | DEC-2: `out_byte` between `done` pulses is the byte the last `done` delivered |
| rejected window | the cycles after an invalid frame, until the next frame; `out_byte` must still hold the delivered byte (§8.3: the rejected data is discarded) |
| XFAIL | a run expected to fail with a named signature (a reproduced bug); `regress.sh` checks the signature |
| reference-fixed RTL | the supplied RTL with the three `bugs.md` fixes (`build/fixed`); `build/bug00n`: the same with only SRX-BUG-00n left in |

## Requirements and traceability

Checks: SB = scoreboard `SRX_SB_MISMATCH`; SSB = state scoreboard `SRX_SSB_MISMATCH` (FSM state every cycle, the parity checker's output every in-frame cycle); `a_*` = assertions in the nine `srx_*_sva.sv` checker modules;
`c_*` = their antecedent covers. Coverage names are `covergroup.coverpoint`.
The Tests column lists exactly the tests whose `reqs()` (printed in every log)
include the requirement, so this table and the test list below are each other's
inverse. Both tables are also in CSV form, generated from this file by
`make plan-csv`: `testplan_requirements.csv` and `testplan_tests.csv`. The same
mapping is stated three times (the Tests column below, the Requirements column of
the test table, and each test class's `reqs()` string, which the test prints in its
log); `make plan-csv` checks that all three agree in both directions (70 links; output in `results/plan_check.txt`) and
fails, naming the one-sided link, if they do not. Priority: P1 = a failure loses or corrupts data; P2 = a failure breaks
recovery or timing, but not the data of a valid frame.

| ID | Pri | Requirement | Status | Source | Checked by | Coverage | Tests |
| --- | --- | --- | --- | --- | --- | --- | --- |
| SRX-REQ-001 | P1 | A low line in IDLE is a start bit (IDLE → START); a high line keeps IDLE | Met | §4.4, §6 FSM | `a_idle_to_start`, `a_idle_hold`; SB, SSB | `c_idle_start`, `c_idle_hold`; `cg_frame.cp_gap`; `cg_arc` (`idle_hold`, `idle_to_start`) | smoke, spec_as_drawn, noise, random |
| SRX-REQ-002 | P1 | A frame is a one-cycle start bit, then D0..D7, parity and stop on the next 10 cycles: START lasts one cycle and takes D0, DATA takes D1..D7, then PARITY, STOP; only the six §6.1 states are ever entered | Met on the fixed RTL; supplied RTL: SRX-BUG-002 | §5.4, §6 FSM, §6.1, §17; DEC-1 | SB, SSB, `a_state_legal`, `c_state_checked`, `a_start_to_data`, `a_data_continue`, `a_data_to_parity`, `a_parity_to_stop`, `a_frame_entry`, … (details below) | `c_start_line_low`, `c_start_line_high`, `c_stop_judged`, `c_data_continue`, `c_data_last`, `c_parity`, `cg_arc`, … (details below) | smoke, spec_example, spec_as_drawn, random |
| SRX-REQ-003 | P1 | Data is received LSB first into `out_byte` | Met | §2.1, §3.2, §4.1, §7.1 | `a_done_byte` (tracker from `in`); SB | `cg_frame.cp_data` (256 values sent), `cp_data_class`, `x_class_outcome` | smoke, spec_example, all_bytes, parity_error, random |
| SRX-REQ-004 | P1 | `done` is a one-cycle pulse carrying the valid byte, in the cycle after the stop bit, and never elsewhere | Met | §4.1, §5.2, §5.4, §17 | `a_done_one_cycle`, `a_done_after_valid_stop`, `a_valid_to_done` (every valid frame gets done); SB | `c_done`, `c_verified`; `cg_cycle.cp_done` (illegal bin `held`); `cg_frame.cp_outcome`; `cg_arc` (`stop_to_idle`) | smoke, spec_example, all_bytes, random |
| SRX-REQ-005 | P1 | Odd parity over data + parity bit; a parity failure gives no `done` | Met | §4.4, §6.3, §8.3, §13.1 | SB, SSB, `a_stop_valid`, `a_parity_matches`, `a_done_after_valid_stop`, `a_par_reset`, `a_par_toggle`, `a_par_hold`, `srx_parity_sva`, … (details below) | `c_stop_valid`, `c_bad_parity`, `c_parity_odd`, `c_parity_even`, `cg_frame.cp_outcome.parity_err`, `x_class_outcome`, `cg_state.cp_parity_at_stop`, … (details below) | spec_example, spec_as_drawn, parity_error, random |
| SRX-REQ-006 | P2 | Stop bit 0: no `done`; wait in WAIT_STOP until the line is high, then IDLE | Met | §4.4, §6 FSM, §8.3, §13.3 | `a_stop_missing`, `a_wait_hold`, `a_wait_exit`, `a_done_after_valid_stop` (no `done` out of WAIT_STOP); SB, SSB | `c_stop_missing`, `c_stop_missing_bad_parity`, `c_wait_hold`, `c_wait_exit`, `cg_wait.x_len_cause`, `cg_hazard.stop_err_then_start`, `both_err_then_start`, … (details below) | parity_error, stop_error, invalid_b2b, line_break, noise, random |
| SRX-REQ-007 | P2 | A bad-parity frame with a good stop bit also goes to WAIT_STOP | Met on the fixed RTL; supplied RTL: SRX-BUG-001 | §6 FSM ("in == 0 or odd_parity == 0") | `a_stop_bad_parity`; SB, SSB | `c_bad_parity`; `cg_hazard.parity_err_then_start` | spec_example, spec_as_drawn, parity_error, stop_error, reset, invalid_b2b, line_break, noise, random, parity_b2b (pass on the fixed RTL; expected failure with SRX-BUG-001 left in) |
| SRX-REQ-008 | P2 | Back-to-back frames and arbitrary idle gaps, after any kind of frame | Met | §12.1, §17 | SB | `cg_frame.cp_gap`, `x_outcome_gap`, `x_prev_gap`, `x_prev_outcome` | spec_example, all_bytes, back_to_back, invalid_b2b, random |
| SRX-REQ-009 | P1 | Synchronous reset returns to IDLE from any phase with `done` low, for any length and line value (also toggling during reset) | Met | §5.2, §10.2, §10.3 | SB, SSB, `a_reset`, `a_reset_drops_frame`, `a_outputs_known` (details below) | `c_reset`, `c_reset_in_frame`, `c_reset_in_data`, `c_reset_in_wait`, `c_reset_held_line_low`, `c_done_after_reset_min`, `c_outputs_checked`, … (details below) | reset, random |
| SRX-REQ-010 | P2 | The START cycle samples the line as D0; the FSM path does not depend on its value | Met on the fixed RTL; supplied RTL: SRX-BUG-002 | §6 FSM (START → DATA "next clock"), §17; DEC-1 | `a_start_to_data`, `a_pp_feed` (D0 fed to the parity checker); SB, SSB | `cg_frame.cp_d0` (D0 value), `x_d0_outcome` | all_bytes, random |
| SRX-REQ-011 | P2 | Recovery after noise, false starts and long line breaks | Met | §8.3, §13.3 | all FSM assertions; SB, SSB | `cg_wait.cp_len.line_break`, `x_len_cause` | stop_error, invalid_b2b, line_break, noise, random |
| SRX-REQ-012 | P2 | Fixed latency: `done` is raised 10 cycles after the start bit (seen by the monitor at the 11th edge) | Met on the fixed RTL; supplied RTL: SRX-BUG-002 (one cycle late) | §5.4, §9.2, §12.2; DEC-1 | SB `SRX_SB_LATENCY` (every done), `a_latency`, `a_latency_from_start`, `a_stop_timing`, `latency_ok=` (details below) | `c_done_latency` (every done is measured), `c_stop_judged` | spec_as_drawn, random |
| SRX-REQ-013 | P2 | Throughput: back-to-back frames deliver one byte per frame time (11 cycles) | Met on the fixed RTL (§12.1 states 10: ISSUE-001, erratum request) | §12.1, §5.4; DEC-3 | SB, `srx_back_to_back_test`, `a_done_spacing`, `done_period_min=`, `SRX_SVA_COVER` (details below) | `c_done_period_min`; `cg_frame.cp_gap.back_to_back` | back_to_back, random |
| SRX-REQ-014 | P2 | Between `done` pulses `out_byte` holds the byte delivered with the last `done`; after a reset, before the first `done`, it does not change | Plan-imposed (DEC-2), pending the spec owner's ruling (ISSUE-003); met on the fixed RTL, not by the supplied RTL (SRX-BUG-003, candidate) | §5.2, §7.1, §8.3 (§17 draws `out_byte` as don't-care); DEC-2 | SB `SRX_SB_OUT_BYTE`, `a_out_byte_hold` (details below) | `c_out_byte_hold`; `cg_ob.cp_phase` (the hold seen in every phase of a frame), `cg_ob.cp_held_bits` (1–8 line bits received) | smoke, all_bytes, random |
| SRX-REQ-015 | P2 | After a rejected frame `out_byte` still holds the delivered byte: rejected data is never shown or delivered | Plan-imposed (DEC-2), pending the spec owner's ruling (ISSUE-003); met on the fixed RTL, not by the supplied RTL (SRX-BUG-003, candidate) | §8.3, §13.3, §7.1 (§17 draws `out_byte` as don't-care); DEC-2 | SB (`SRX_SB_OUT_BYTE` in the rejected-frame window); `a_out_byte_hold` | `c_out_byte_hold_invalid`; `cg_ob.cp_phase.wait_stop` (the hold seen in WAIT_STOP) | parity_error, stop_error, random |
| SRX-REQ-016 | P1 | At a verified stop bit `out_byte` is loaded with the received byte, which it carries in the `done` cycle | Met | §5.2, §7.1; DEC-2 | `a_out_byte_stop` (the received byte at the verifying STOP edge), `a_done_byte`; SB | `c_verified`, `c_done_byte_00`, `c_done_byte_ff` | smoke, all_bytes, random |
| SRX-REQ-017 | P2 | The FSM state can be observed for debug | Met through `bind` (D13) | §8.1, §14.1, §16.1 | SSB (state register against the §6 model every cycle); every FSM assertion (`srx_fsm_sva`, `srx_stop_sva`) on the bound register | `cg_state`, `cg_arc`, `cg_reset_from`, `cg_dwell` | smoke, reset, random |
| SRX-REQ-018 | P2 | Parity and stop errors are flagged internally, not on ports | Met (D13) | §8.1, §16.2 | SSB (`odd_parity` at every STOP), `a_parity_matches`, `a_par_*`, `a_stop_valid`, `a_stop_missing`, `a_stop_bad_parity` | `cg_pck_verdict`, `cg_stop_exit`, `cg_state.cp_parity_at_stop` | parity_error, stop_error, random |

**Requirement details.** The table keeps one-line entries; the full status
narrative and the complete list of checks and coverage for the rows that
need it are here.

- **SRX-REQ-002.** Status: met on the fixed RTL; the supplied RTL's START takes no bit (SRX-BUG-002), so DATA lasts 8 cycles and the state scoreboard fails in the first frame. Checked by: `a_state_legal` (from the first reset, `c_state_checked`), `a_start_to_data`, `a_data_continue`, `a_data_to_parity`, `a_parity_to_stop`, `a_frame_entry` (START only from a start bit in IDLE, DATA only from START or DATA), `a_stop_timing` (STOP exactly at the stop-bit edge of the line's frame, `srx_pin_framer`: 10 cycles after the start bit, valid or not); SB, SSB; `a_bc_first`, `a_bc_step`, `a_bc_range`, `a_bc_guard_stay`, `a_bc_guard_exit` (the §6 `bit_count` guards, `srx_bitcount_sva`). Coverage: `c_start_line_low`, `c_start_line_high`, `c_stop_judged`, `c_data_continue`, `c_data_last`, `c_parity`; `cg_arc` (`start_to_data`, `data_hold`, `data_to_parity`); `cg_dwell.cp_data_len` (`whole_byte`); `cg_bc_data`, `cg_bc_entry`, `cg_bc_exit` (white-box `bit_count`).
- **SRX-REQ-005.** Checked by: `a_stop_valid`, `a_parity_matches` (DUT parity vs tracker), `a_done_after_valid_stop`; SB, SSB; `a_par_reset`, `a_par_toggle`, `a_par_hold` (the §6.3 checker on its ports, `srx_parity_sva`); `a_pp_feed`, `a_pp_gate`, `a_pp_fresh`, `a_pp_no_reset_midframe` (what feeds the checker, `srx_parity_path_sva`). Coverage: `c_stop_valid`, `c_bad_parity`, `c_parity_odd`, `c_parity_even`; `cg_frame.cp_outcome.parity_err`, `x_class_outcome`; `cg_state.cp_parity_at_stop` (both verdicts); `cg_arc` (`parity_to_stop`); `cg_pck_event`, `cg_pck_feed`, `cg_pck_verdict` (white-box parity checker).
- **SRX-REQ-006.** Coverage: `c_stop_missing`, `c_stop_missing_bad_parity`, `c_wait_hold`, `c_wait_exit`; `cg_wait.x_len_cause`; `cg_hazard.stop_err_then_start`, `both_err_then_start`; `cg_arc` (`stop_to_wait`, `wait_hold`, `wait_to_idle`); `cg_dwell.cp_wait_len`.
- **SRX-REQ-007.** Status: SRX-BUG-001: the supplied RTL goes to IDLE (checked on every run: pass on the fixed RTL, fail with SRX-BUG-001 left in and on the supplied RTL).
- **SRX-REQ-009.** Checked by: `a_reset` (at every reset edge, so also through a held reset: IDLE whatever the line); synchronous, not asynchronous: the state scoreboard expects the pre-reset state in the cycle a reset is first sampled and IDLE only after that edge (an asynchronous reset is mutant M20), `a_reset_drops_frame` (no `done` within 11 cycles of a reset edge), `a_outputs_known`; SB, SSB. Coverage: `c_reset`, `c_reset_in_frame`, `c_reset_in_data`, `c_reset_in_wait`, `c_reset_held_line_low`, `c_done_after_reset_min`, `c_outputs_checked`; `cg_reset.cp_phase` (8 phases), `cp_len`, `cp_line_during_reset`, `x_len_line`, `x_phase_line`, `x_phase_len`, `cp_phase_during` (phase × line during reset, 22 reachable pairs); `cg_reset_from` (a reset edge from each state); `cg_dwell.cp_data_len` (`cut_by_reset`).
- **SRX-REQ-012.** Status: met on the fixed RTL; the supplied RTL is one cycle late (SRX-BUG-002). Checked by: SB `SRX_SB_LATENCY` on every `done` (the start-bit edge to the edge that sees `done`: 11), `a_latency` (the same, including a done visible in a cycle whose reset input is high; counted as `latency_ok=` in `SRX_SVA_COVER`), `a_latency_from_start` (the cause side: a valid frame whose start bit was sampled 10 edges before its stop bit has `done` at the next edge), `a_stop_timing` (STOP exactly at the line's stop-bit edge, valid frame or not); SB timing.
- **SRX-REQ-013.** Status: met against the frame time on the fixed RTL: back-to-back frames deliver one byte every 11 cycles. §12.1 states 10, which an 11-bit frame cannot reach; reported as ISSUE-001 (erratum request, DEC-3). Checked by: `a_done_spacing` (two `done` pulses never closer than one frame, on every done); SB (`done_period_min=`: back-to-back pairs exactly 11 apart, at least 150 in `srx_back_to_back_test`); `SRX_SVA_COVER`.
- **SRX-REQ-014.** Checked by: SB (`SRX_SB_OUT_BYTE` on every non-done cycle: the held byte after a done, the post-reset value before the first; `held=`, `after_reset=`); `a_out_byte_hold` (no change on any non-reset edge except the one that verifies a frame; mutants M10, M12).
- **SRX-REQ-017.** Status: Met through `bind` (D13: observable for debug, no state port).
- **SRX-REQ-018.** Status: Met (D13): the flags are the parity checker's `odd_parity` and the STOP decision inside the FSM, both checked every frame.

SRX-REQ-001..018 are every behavior the MAS states for this block. Where MAS
statements conflict, the requirement follows the recorded decision (DEC-1
frame timing, DEC-2 `out_byte`, DEC-3 throughput). The §17 waveforms are a
requirement too: `srx_spec_as_drawn_test` drives the bytes they label,
re-framed with the parity bit the first waveform omits (ISSUE-002), with the
drawn spacing, and checks the labelled bytes.

## Test list

Every test starts in reset: the driver holds reset from time 0, then
`srx_reset_seq` adds 2 reset cycles, so the scoreboard's `resets=` (reset
cycles) is 4 in a test with no other reset. Pass criterion for every
regression test: the run exits 0 with "TEST PASSED". That means no
`SRX_SB_MISMATCH` or `SRX_SSB_MISMATCH`, no `SRX_SVA` error, no illegal coverage bin, no UVM timeout
(20 ms), at least the listed number of valid frames (done pulses) compared
(`SRX_SB_NOCHECK` otherwise), at least the listed number of target events
(`SRX_TEST_EVENTS`, printed in every log), and no frame still in flight when
the test ends (`SRX_SB_DRAIN`: a frame cut off by the end of stimulus would go
unchecked). Each focused test sets its target knob outside the range
`srx_random_test` draws from (its other knobs may lie inside it) (`c_ranges`: bad parity 0–40%, bad stop 0–30%,
back-to-back 0–90%, mid-frame reset 0–5%). "Last regression" is the result in
`results/regression.txt` (seeds 1, 7, 42; seed 1 only for the six seed-invariant tests).

| Test | Type | Stimulus | Spec § | Main checkers | Coverage targeted | REQs | Min frames; target events | Last regression |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `srx_model_selftest` | self-test | the reference model alone against known answers worked by hand from MAS §6: every §6 arc in 38 single steps (M1), and nine whole frames as bit strings, including bad parity, a missing stop, back to back, a reset mid-DATA, a start bit in WAIT_STOP and a 40-cycle break (M2) | §6, §6.3 | expected values (`SRX_MODEL_SELFTEST`) | none: the model alone, no DUT | model | 0 | pass 1/1 (seed-invariant: seed 1 only) |
| `srx_smoke_test` | smoke | 10 good frames with gaps | §4.4, §5.4, §6 | SB, all FSM assertions | `cg_frame.cp_data`, `cp_gap` | 001–004, 014, 016, 017 | 10 | pass 3/3 |
| `srx_spec_example_test` | directed | MAS §17 frames 0x4b, 0x62 (good), 0x4b, 0x62 (bad parity), with the test's own gaps | §17, §6 | SB, `a_stop_valid`, `a_stop_bad_parity` | `cp_outcome`, `x_prev_outcome` | 002–005, 007, 008 | 3; bad-parity frames ≥ 1 | pass 1/1 (seed-invariant: seed 1 only) |
| `srx_spec_as_drawn_test` | directed | the four bytes the §17 waveforms label, re-framed with parity (the first waveform draws no parity cycle: ISSUE-002), with the drawn spacing: one high cycle between the first waveform's frames, the second waveform's frames back to back | §17, §5.4, §9.2 | SB, `a_latency`, FSM assertions; golden list `SRX_SB_GOLDEN` (the labelled bytes `4b 62 4b`) | `cg_frame.cp_outcome` | 001, 002, 005, 007, 012 | 3; received bytes = `4b 62 4b` | pass 1/1 (seed-invariant: seed 1 only) |
| `srx_all_bytes_test` | directed | all 256 bytes, gaps 0–4 | §2.1, §3.2, §7.1 | SB, `a_done_byte` | `cp_data` (256), `cp_d0` | 003, 004, 008, 010, 014, 016 | 256 | pass 1/1 (seed-invariant: seed 1 only) |
| `srx_parity_error_test` | directed + focused random | 0x00/0xFF/0x55/0xAA in all four outcomes after a 6-cycle first gap; then 150 frames, bad parity 60% | §6.3, §8.3, §13.1 | SB, `a_parity_matches`, `a_stop_valid` | `x_class_outcome`, `cp_outcome` | 003, 005, 006, 007, 015, 018 | 30; bad-parity frames ≥ 60 | pass 3/3 |
| `srx_stop_error_test` | focused random | 150 frames, missing stop 50% (1–6 cycles, or 7–64 for 5% of them), bad parity 15% | §6, §8.3, §13.3 | `a_stop_missing`, `a_wait_hold`, `a_wait_exit`, SB | `cg_wait.x_len_cause` | 006, 007, 011, 015, 018 | 30; WAIT_STOP exits ≥ 40 | pass 3/3 |
| `srx_back_to_back_test` | focused random | 200 frames, 100% back to back | §12.1, §17 | SB, `a_done_spacing` | `cp_gap.back_to_back`, `x_outcome_gap`, `c_done_period_min` | 008, 013 | 200; done pairs 11 cycles apart ≥ 150 | pass 3/3 |
| `srx_reset_test` | directed + focused random | directed resets in every phase (IDLE, START, first/middle/last data bit, PARITY, STOP, WAIT_STOP after each error, the done cycle), 1–5 cycles long, line held high, held low, alternating or random, released high and low (R1–R5); then 100 random frames, 20% cut by a reset (R6) | §10.2, §10.3 | `a_reset`, SB | `cg_reset` (all bins and crosses); `x_prev_gap` none × 12+ | 007, 009, 017 | 100; reset releases ≥ 60, of which ≥ 5 from the random part | pass 3/3 |
| `srx_invalid_b2b_test` | directed | a five-frame pattern repeated 8 times: a stop-error frame and a parity-and-stop-error frame, each followed at once by a start bit; a valid frame; a bad-parity frame with a good stop bit followed at once by a start bit; a recovery frame and 12 idle cycles (B1–B5) | §6 | SB, FSM assertions (SRX-BUG-001 on the supplied RTL) | `cg_hazard`, `x_prev_gap` | 006, 007, 008, 011 | 8; start bits right after a bad-parity frame ≥ 8, starts right after an invalid frame ≥ 24 | pass 1/1 (seed-invariant: seed 1 only) |
| `srx_line_break_test` | directed | 40-cycle low breaks from IDLE, as a missing stop, after both errors, and right after a bad-parity frame; then 4 good frames | §6, §8.3, §13.3 | `a_wait_hold`, `a_wait_exit`, SB | `cg_wait.cp_len.line_break` | 006, 007, 011 | 5; WAIT_STOP exits ≥ 3 | pass 1/1 (seed-invariant: seed 1 only) |
| `srx_noise_test` | random | random line bits, then 20 random frames; length (1000–4000 cycles) and density (30–90% ones) drawn by `randomize()` and printed (`noise cycles=`) | §4.4, §13.3 | all FSM assertions, SB | `c_idle_hold`, `cg_wait` | 001, 006, 007, 011 | 20; WAIT_STOP exits ≥ 10 | pass 3/3 |
| `srx_random_test` | constrained random | 6 × 80 frames; knobs drawn by `randomize()` within `c_ranges` and `c_shapes`, including starts right after invalid frames, mid-frame resets, long gaps (up to 12–40 cycles) and line breaks (up to 16–64 cycles) | §2.1, §4.4, §5.2, §5.4, §6, §6.3, §7.1, §8.3, §10.2, §12.1, §13.3, §17 | SB (every cycle), all `srx_sva` assertions, `cg_cycle` illegal bin | every covergroup | 001–018 | 150; bad-parity frames ≥ 10, WAIT_STOP exits ≥ 10, back-to-back done pairs ≥ 10, start bits right after a bad-parity frame ≥ 1, reset cycles ≥ 10 | pass 3/3 |
| `srx_parity_b2b_test` | directed (SRX-BUG-001 reproduction; not counted as a feature test) | good frame, bad-parity frame, good frame with no gap | §6 | SB, `a_stop_bad_parity` | `cg_hazard.parity_err_then_start` | 007 | 1; on `build/bug001` (SRX-BUG-001 left in) it must fail (XFAIL) with `a_stop_bad_parity`, `SRX_SSB_MISMATCH` and the illegal bin `idle_after_fail` (`make known-bug`) | pass on the fixed RTL; XFAIL as expected on `build/bug001` |

**What each test is for**, in plain words:
- `srx_model_selftest`: proves the reference model itself is right, against answers worked out by hand, before it is trusted to judge the DUT.
- `srx_smoke_test`: a first sanity check that ten clean frames come out with the right bytes.
- `srx_spec_example_test`: the §17 example bytes through the normal frame helper, with this test's own gaps, to check each §17 outcome (good byte, parity failure) as an ordinary frame.
- `srx_spec_as_drawn_test`: the §17 bytes placed where the waveforms place them, with the drawn spacing and a golden list of the labelled bytes, so the drawing's timing (the cycle that carries D0) is checked independently of the model. It differs from `srx_spec_example_test` only in the timing it pins down; together they separate "the outcome is right" from "the drawn timing is right".
- `srx_all_bytes_test`: every byte value arrives intact, LSB first.
- `srx_parity_error_test`: bad parity is always caught and the byte discarded, also for the corner bytes.
- `srx_stop_error_test`: a missing stop bit is always caught, and the receiver waits for the line to return high.
- `srx_back_to_back_test`: frames with no gap between them, at the highest rate the frame allows.
- `srx_reset_test`: a reset in any phase, of any length, with any line value, always returns the receiver to a clean idle state.
- `srx_invalid_b2b_test`: a new start bit right after each kind of invalid frame, where recovery bugs hide.
- `srx_line_break_test`: a line held low for longer than a frame is waited out, not taken as data.
- `srx_noise_test`: random line activity never confuses the receiver; frames after it are still received.
- `srx_random_test`: everything mixed at random, to find combinations the directed tests did not think of.
- `srx_parity_b2b_test`: the shortest reproduction of SRX-BUG-001 (a good frame right after a bad-parity frame). It repeats one step of `srx_invalid_b2b_test` (B4) on purpose, as a minimal bug report; it is not counted as a feature test and runs only as the reproduction pair (pass on `build/fixed`, expected failure on `build/bug001`).

**Checks that do not use the reference model.** Both scoreboards share one
reference model, so every requirement also has at least one check that does
not use it:
- From the pins only (`srx_pin_framer`): `a_done_after_valid_stop`, `a_valid_to_done`, `a_done_byte`, `a_done_one_cycle`, `a_out_byte_hold`, `a_out_byte_stop` (SRX-REQ-003..008, 014..016); `a_latency`, `a_latency_from_start`, `a_done_spacing` (SRX-REQ-008, 012, 013).
- From the DUT state and the `in` pin, by the §6 diagram (`srx_fsm_sva`, `srx_stop_sva`, `srx_reset_sva`, `srx_bitcount_sva`): every arc (SRX-REQ-001, 002, 010, 011, 017), the stop decision and WAIT_STOP (SRX-REQ-005..007, 018), reset (SRX-REQ-009).
- The parity checker on its own ports and its feed (`srx_parity_sva`, `srx_parity_path_sva`): SRX-REQ-005, 018.
- The golden byte list of `srx_spec_as_drawn_test` (`SRX_SB_GOLDEN`): the §17 bytes, SRX-REQ-002, 012.

**`srx_model_selftest` scenarios** (the model alone, no DUT):

| # | Checks | Content |
| --- | --- | --- |
| M1 | every §6 arc | 38 single steps, one or more per arc and hold (both STOP exits, reset from WAIT_STOP), each against the state the diagram gives under DEC-1 |
| M2 | whole frames | nine bit strings: valid 0x4b, bad parity, bad parity then 0 (→ WAIT_STOP), missing stop, 0x00, two frames back to back, a reset mid-DATA, a start bit in WAIT_STOP then a good frame, a 40-cycle line break |

The model is shared by both scoreboards, so these answers are its only
independent check.

**Expected result of `srx_spec_as_drawn_test`.** The waveforms label
0x4b, 0x62 / 0x4b, 0x62 (the last with failing parity, so it is not
delivered). The first waveform draws start, data and stop with no parity
cycle (a 10-bit frame), which contradicts §5.4, §6 and §17's own text
("Start → 8 data bits → Parity → Stop"); the test re-frames its bytes with
parity, and the drawing is reported as ISSUE-002. The valid frames must
deliver `4b 62 4b`, checked against that golden list (`SRX_SB_GOLDEN`) as
well as cycle by cycle by the scoreboard.
With SRX-BUG-002 left in, the RTL does not take D0 in START: the run fails
in the first frame's START cycle (`a_pp_feed`, `a_pp_no_reset_midframe`,
illegal bin `mid_frame`; `bugs.md`).

**`srx_reset_test` scenarios** (MAS §10.2, §10.3):

| # | Reset placed in | Variants |
| --- | --- | --- |
| R1 | IDLE, START, PARITY, the done cycle | each reset 1, 2 and 4 cycles long; released into an idle line and straight into a start bit (line held high or low during the reset) |
| R2 | DATA: first, middle and last data bit | as R1; also lengths 1, 2, 3 and 5, released low and high |
| R3 | STOP | line low and line high, as R1 |
| R4 | WAIT_STOP | line low, and as the line returns high; after a stop error, after a parity error, and after both errors |
| R5 | any phase | 4-cycle resets with the line alternating, and with the line random |
| R6 | random traffic | 100 frames: 20% cut by a reset (line toggling), 40% back to back, 10% bad parity, 10% missing stop |

**`srx_invalid_b2b_test` scenarios** (MAS §6), the pattern repeated 8 times:

| # | Frame | Then |
| --- | --- | --- |
| B1 | stop error | a start bit at once (next cycle) |
| B2 | bad parity and stop error | a start bit at once |
| B3 | a valid frame | |
| B4 | bad parity, good stop | a start bit at once (ignored by MAS §6 WAIT_STOP; received with SRX-BUG-001) |
| B5 | a recovery frame, then 12 idle cycles | the frame MAS §6 loses is framed from the first 0 after WAIT_STOP; the idle cycles let it end before the next pattern |

Every frame's outcome is predicted by the MAS §6 model; at least 8 valid frames
must be compared (§6 loses the frames that start right after bad parity). The
24 designed hazards per run (B1, B2, B4 × 8) are counted by `cg_hazard` (26
with the two the recovery frames add); hazards depend only on the line (D8).

**Known defect handling** (D7; the one place this is defined). Three RTL
defects are reported in `bugs.md`: SRX-BUG-001 (bad parity → IDLE, MAS §6
gives WAIT_STOP), SRX-BUG-002 (START takes no bit, DEC-1) and SRX-BUG-003
(`out_byte` is the shift register, DEC-2; a candidate pending ISSUE-003).
Nothing in the environment adapts
to them:

| Build | RTL | Expected result |
|---|---|---|
| `build/fixed` | reference-fixed: the supplied RTL plus the three fixes from `bugs.md` (`scripts/fix_rtl.py`; every changed line carries `[FIX SRX-BUG-00n]`) | every test passes, every check on; coverage, cover properties, the seed sweep, xinit and the mutants use this build |
| `build/bug001`, `bug002`, `bug003` | the fixed RTL with only that bug left in (`fix_rtl.py --keep BUG-00n`) | `bug001`: the nine tests with a bad-parity frame and a good stop bit fail with SRX-BUG-001 alone (expected-failure contract below), the other four pass, and the reproduction fails; `bug002`, `bug003`: the reproduction fails with its signature |
| `build/supplied` | `ref/rtl` as delivered | every test that drives the DUT fails (all three bugs; SRX-BUG-002 shows first, in the first frame's START cycle: `a_pp_no_reset_midframe` and the illegal bin `mid_frame`) |

An illegal coverage bin stops a run in the cycle it is hit (Verilator), so
on `build/bug001`, `build/bug002` and `build/supplied` the run ends at the
defect's first cycle, after that cycle's assertion and scoreboard errors are
printed; later symptoms (for SRX-BUG-001, the next frame received 11 cycles
later) are not reached.

The copies differ from `build/fixed` only by one fix and the stimulus does
not depend on the DUT, so a test that passes on `build/fixed` and fails on
`build/bug00n` with the same seed fails because of that bug. A signature
alone could hide a second failure, so each SRX-BUG-001 run must also meet the
expected-failure contract (`bug_contract` in `scripts/regress.sh`): no
fatal or timeout; the run either reaches its end-of-test report or is
stopped by the SRX-BUG-001 illegal bin (`cg_stop_exit` `idle_after_fail`) in
the cycle of the first `a_stop_bad_parity`, and no other illegal bin is hit;
the only white-box assertion that fails is `a_stop_bad_parity` (the
pin-level checkers keep framing the line by MAS §6, so after the defect they
disagree with the DUT by design and may fail too); no error of any kind comes
before the first `a_stop_bad_parity`; the state scoreboard's first mismatch names
SRX-BUG-001; and (on `build/bug001`) the same test and seed passed on
`build/fixed`. A listed test that passes fails the regression, so the list
cannot hide a change. The bad-parity case is still counted on every run:
`bad_parity_stops=` (both scoreboards), `start_in_wait=` (a start bit right
after a bad-parity frame, which MAS §6 ignores), `c_bad_parity`, `cg_hazard`
and `cg_stop_exit.cp_exit_verdict.wait_after_fail`.

The regression (`make regress`) runs every test except `srx_parity_b2b_test`
on seeds 1, 7 and 42 on `build/fixed`; the six seed-invariant tests
(`srx_model_selftest`, `srx_spec_example_test`, `srx_spec_as_drawn_test`,
`srx_all_bytes_test`, `srx_invalid_b2b_test`, `srx_line_break_test`) draw
nothing from the seed, so their logs are identical on every seed and they run
on seed 1 only. These 27 runs must all pass. Then, each must behave as stated
or the regression fails:
1. `build/bug001`: every test on seed 1 (the nine `BUG_TESTS` fail under the
   contract, the other four pass), and `srx_parity_b2b_test` seed 1, which
   must fail with `a_stop_bad_parity` (with `SRX_SSB_MISMATCH` and the
   illegal bin `idle_after_fail` in the same cycle) and pass on
   `build/fixed`.
2. `build/bug002`: `srx_spec_as_drawn_test` seed 1 must fail with
   `a_pp_feed` (D0 not taken in the first frame's START cycle; the illegal
   bin `mid_frame` stops the run there).
3. `build/bug003`: `srx_smoke_test` seed 1 must fail with `SRX_SB_OUT_BYTE`.
4. `build/supplied`: every test on seed 1; each that drives the DUT must fail
   with `a_pp_no_reset_midframe` in the first frame's START cycle
   (`srx_model_selftest` drives none and passes).

The regression also sums the `SRX_SVA_COVER` counters of the reference-fixed
runs (`SVA_COVER_TOTAL` line) and fails if any assertion antecedent was never
hit, or if a run did not print one counter line for each of the nine checker
modules. Result lines are prefixed with their build (`[fixed]`, `[bug001]`,
`[bug002]`, `[bug003]`, `[supplied]`).

## Coverage closure

Every run writes its covergroup bins and cover-property hits to
`<test>_s<seed>.dat` (`--coverage-user`). `make cov-summary` merges all runs of the
regression with `verilator_coverage` and prints, per covergroup, the bins hit, every
hole, illegal-bin hits and cover properties never hit. Each run also prints
`FCOV <path>.<cg> samples=<n> pct=<p>` for each of the seventeen covergroups (paths
`uvm_test_top.env.cov`, `.frame_cov`, `.err_cov`, `.state_cov`, `.bc_cov`, `.pck_cov`), so a covergroup that was
never sampled is visible; a run that UVM or an illegal bin ends early prints
these lines before it stops. The run's last cycle is sampled too (the frame
monitor flushes its framer in `extract_phase`).

| Covergroup | Content | Goal (merged regression) |
| --- | --- | --- |
| `cg_cycle` | every cycle after the first reset edge, reset cycles included, from the pins only (no framer state, no expected slot): `cp_done` the cycle a `done` pulse rises, and quiet cycles; illegal: `done` high in two consecutive cycles (MAS §5.4). `cp_reset`: cycles with reset low and high. `cp_done_reset`: a pulse and a quiet cycle, each with reset low and high (a reset asserted in the cycle a `done` is shown). Whether a `done` belongs to a valid frame is judged by the scoreboard and `a_done_after_valid_stop`, not here | 100%, 0 illegal hits |
| `cg_frame` | 256 data values sent; corner patterns × outcome; outcome; gap (0, 1, 2–5, 6–11, 12+: against the 11-cycle frame); previous outcome × gap and × outcome; D0 (the START cycle's line value) × outcome (`x_d0_outcome`); the frame started right after a stop error / both errors × its outcome (`cp_hazard_outcome`, 8) | 100% |
| `cg_ob` | where `out_byte` was seen holding its value from one non-done cycle to the next after a delivered byte (SRX-REQ-014/015, DEC-2), occurrence only (a change is judged by `SRX_SB_OUT_BYTE` and `a_out_byte_hold`): each phase of the line's frame (`cp_phase`: idle, start, data, parity, stop, WAIT_STOP after an invalid frame) and each count of line bits received, 1–8 (`cp_held_bits`) | 100% |
| `cg_wait` | WAIT_STOP length (1, 2–3, 4–15, 16+) × cause (parity error, stop error, both); illegal: a cause the framer cannot produce (`not_invalid`) | 100%, 0 illegal hits |
| `cg_reset` | phase hit (8); within DATA, the data-bit position (first, middle, last: `cp_data_pos`); within WAIT_STOP, the cause (parity error, stop error, both: `cp_wait_cause`); length (1, 2–3, 4+), line during reset (steady high, steady low, toggling), line at release; length × release line, phase × release line, phase × length, phase × line during reset (22 pairs; STOP high with a line held low, and STOP low with a line held high, cannot occur) | 100% |
| `cg_hazard` | a start bit right after a parity error / a stop error / both errors | 100% |
| `cg_state` | DUT FSM register (white-box, `srx_state_coverage`): each MAS §6.1 state (6); the parity checker's output at STOP, both values; illegal: encodings 6 and 7 | 100%, 0 illegal hits |
| `cg_arc` | each §6 arc the DUT took at an edge without reset: IDLE hold, IDLE→START, START→DATA, DATA hold, DATA→PARITY, PARITY→STOP, STOP→IDLE, STOP→WAIT_STOP, WAIT_STOP hold, WAIT_STOP→IDLE (10); illegal: any other arc (`undrawn`) | 100%, 0 illegal hits |
| `cg_reset_from` | the state the DUT was in at each reset edge (6) | 100% |
| `cg_stop_exit` | how the DUT left STOP (to IDLE, to WAIT_STOP), the parity checker's verdict in that cycle, and the two together (`cp_exit_verdict`: bins for the three combinations MAS §6 allows; illegal: IDLE after a failed check, `idle_after_fail`, SRX-BUG-001's path). Semantic table in `srx_state_coverage.svh` | 100%, 0 illegal hits |
| `cg_dwell` | data bits received when DATA is left (8: a whole byte, D0 in START plus 7 DATA cycles; 1–7: cut by a reset) and cycles in WAIT_STOP (1; 2 or more) | 100% |
| `cg_bc_data` | DUT `bit_count` in each data-bit cycle (white-box, `srx_bitcount_coverage`; START takes D0 at count 0, DATA D1..D7 at 1–7): each count 0–7 × the line bit (`x_bc_line`: every data-bit position received as 0 and as 1); illegal: a count of 8–15 (`over_range`) | 100%, 0 illegal hits |
| `cg_bc_entry` | the count in the first DATA cycle (1: D0 counted in START) × first frame after reset or a later frame (`x_entry`); illegal: DATA entered at another count (`off_entry`, SRX-BUG-002's path) | 100%, 0 illegal hits |
| `cg_bc_exit` | DATA left at count 7 × the last data bit (`x_exit`); illegal: an exit at another count (`off_guard`) or to a state other than PARITY (`not_parity`), without reset | 100%, 0 illegal hits |
| `cg_pck_event` | the parity checker each cycle (white-box, `srx_parity_ckr_coverage`): restarted, fed a 1, fed a 0 × its output before (`x_event_odd`); where each restart happened (`cp_restart_ctx`: under reset, on an idle line, after a valid frame, in WAIT_STOP, after leaving WAIT_STOP); illegal: a restart inside a frame, START to STOP (`mid_frame`) | 100%, 0 illegal hits |
| `cg_pck_feed` | in the data-bit cycles (START, DATA) and PARITY each fed bit value × the checker output (`x_feed_odd`); outside them nothing fed (`cp_unframed`; illegal: a bit fed there, `fed_outside`); whether the fed bit is the line is judged by `srx_parity_path_sva` (`a_pp_feed`) | 100%, 0 illegal hits |
| `cg_pck_verdict` | the two §6 STOP decision inputs: checker output × stop bit (`x_verdict_stop`) | 100% |
| cover properties | every assertion antecedent (`c_*`, 50 over the nine checker modules) | all hit |

Bin edges are derived in the comments of the collector files (for example,
WAIT_STOP 16+ is longer than any 11-cycle frame, so it is a line break; reset
length 1 is the minimum synchronous reset). Every cross has a one-line intent
comment there.

Closure rule: a hole is closed with stimulus, or recorded here as unreachable with
the reason. Holes closed so far:
- the corner patterns with errors, and the first frame after a long gap (the directed prefix of `srx_parity_error_test`);
- reset phase × release line (the release-low half of `srx_reset_phase_seq`);
- reset phase × length (every phase at lengths 1, 2, 4), and STOP high or low × release line (the first reset cycle carries the frame's own bit, so a reset in STOP sees the stop bit's value).
- after the move to the 11-cycle frame (DEC-1): the directed reset offsets of `srx_reset_phase_seq` re-timed to it (DATA cut at D1, D4, D7; STOP at 10), PARITY × line held low (a 0x07 frame, parity bit 0), and START × line held high (a 0x3d frame, D0 = 1; the hole the first CI run after the move showed).

No bin is excluded as unreachable. A WAIT_STOP longer than one cycle after a
parity error alone needs 0s right after the good stop bit (where the
supplied RTL shows SRX-BUG-001); waits depend only on the line, and
`cg_wait.x_len_cause` crosses every length with all three causes.

## Ambiguities and decisions

| ID | Question | Decision and reason |
| --- | --- | --- |
| D1 | Frame timing: where is D0? | DEC-1 below: the START cycle takes D0. |
| D2 | What is `out_byte` outside `done`? | DEC-2 below: it holds the delivered byte. |
| D3 | `done` timing | Registered: high in the cycle after the stop bit is sampled (§17 waveform, §5.4). |
| D4 | Parity definition | Odd: data + parity carry an odd number of ones (§6.3 "across data and parity bit", §13.1). |
| D5 | §6.2 calls the shift register "left-shifting", but §2.1/§3.2/§4.1 require LSB first. | LSB first; it is stated three times and explicitly (decision table below). |
| D6 | A frame starting immediately after an invalid frame | Specified by §6 (WAIT_STOP holds while the line is low) and exercised: directed in `srx_invalid_b2b_test` and `srx_line_break_test`, and in random stimulus when `b2b_after_invalid` is drawn. After a bad-parity frame it exposes SRX-BUG-001. |
| D7 | The RTL defects (SRX-BUG-001/002/003) | No waiver. The reference model, both scoreboards, the assertions and the coverage follow MAS §6 with DEC-1/DEC-2 on every run; nothing recognizes a defect or adapts to it. The passing baseline is the reference-fixed RTL (`scripts/fix_rtl.py`: the three fixes in `bugs.md`); each bug is reproduced alone, and the supplied RTL runs every test ("Known defect handling" above). For SRX-BUG-001 the two failure views differ on purpose: `a_stop_bad_parity` and the state scoreboard see the STOP → IDLE transition itself, at every bad-parity frame with a good stop bit; the pin scoreboard sees only `done`/`out_byte`, so it fails when a start bit follows at once (`start_in_wait=`) and the RTL receives a frame MAS §6 ignores. |
| D8 | Coverage framing | The framer follows MAS §6 with DEC-1 from the line only, on every run. Coverage is closed on the reference-fixed RTL's runs; the runs of the other builds fail by design and are not merged (`make cov-summary` merges `build/fixed`, `build/sweep`, `build/xinit`). |
| D9 | Latency: 10 cycles (§5.4, §9.2, §12.2) | DEC-1: met by the START cycle taking D0. |
| D10 | Throughput: "1 byte every 10 cycles" (§12.1) | DEC-3 and ISSUE-001. |
| D11 | §6.1 "START: Validates start bit", while the §6 diagram leaves START on "next clock" with no condition | The diagram decides the path (it has conditions on every other arc): START always goes to DATA. Under DEC-1 START also takes D0 from the line, so "validates" is read as "the start bit has been seen", not as a second look at the line. |
| D12 | §6.1 calls WAIT_STOP "Output stage"; the diagram has WAIT_STOP as "Wait until line goes high" after an invalid frame, with no output. | A name only: no behavior follows from it, and the diagram defines WAIT_STOP. Nothing is delivered from WAIT_STOP (no done, checked every cycle). |
| D13 | FSM state as an output. §8.1 and §14.1 make the FSM state observable, which reads as an output port; the RTL has no such port | The RTL's ports are the DUT boundary; the state is observed through `bind` on the internal `state` signal, so every transition is still checked (FSM assertions). "Observable" is read as observable for debug; no state port is expected. MAS §16.2's internal parity and stop error flags are read as the parity checker's `odd_parity` and the STOP decision, checked through the state and `done` |
| D14 | Parameters. §5.3: "No compile-time parameters used in current version, but extension-ready"; §15 lists `DATA_WIDTH` ("Default 8 bits") and `PARITY_TYPE` ("Currently hardcoded to odd"); §19 lists configurable parity and 9-bit frames as future work. The RTL has no parameters. | Read together as one statement: the current version is fixed at 8 data bits and odd parity, and `DATA_WIDTH`/`PARITY_TYPE` name the values, not ports or parameters to configure. Verified as fixed values (all 256 bytes, odd parity in every outcome); no configuration space to cover. |

### Decisions where MAS statements conflict

Each conflict is decided here with one rule: **the reading that
satisfies the most explicit MAS statements about the block's I/O (latency,
waveforms, output semantics) is the requirement; where no reading satisfies
them all, the plan takes the one that does with the fewest exceptions and
reports the rest as a spec issue.** The statements a decision leaves over
are listed with it and sent to the spec owner as erratum requests
(`bugs.md`, ISSUE-001); where the supplied RTL follows the other reading, it
is reported as a bug. Sign-off is complete under these decisions.

| ID | Conflict | Decision | Why | Evidence | Statements left over |
| --- | --- | --- | --- | --- | --- |
| DEC-1 (D1, D9, D11) | Where D0 is. §5.4 "captured over 10 cycles (1 start + 8 data + 1 parity + 1 stop)", §9.2 "10 cycles from start to done", §12.2 "Fixed latency: 10 cycles" and the §17 waveforms (first data bit right after a one-cycle start bit, labels 0x4b, 0x62; the first waveform draws no parity cycle, ISSUE-002) against §6.1 "DATA: Shifts 8 bits" and a reading of the §6 diagram where START takes no bit (12 cycles); §7.1 lists the shift register's 8 bits as filled in DATA | The 11 bits are sampled on 11 consecutive edges: the START cycle takes D0, DATA D1..D7, then PARITY and STOP; `done` is raised at the stop bit's edge, 10 cycles after the start bit's | It meets §5.4, §9.2, §12.2 and §17 at once and keeps every §6 arc (START → DATA "next clock", DATA until `bit_count == 7`, which counts D0). Reconciling §6.1 and §7.1: the frame still shifts 8 data bits into the 8-bit register, D0 in the START cycle and D1..D7 in DATA, so "8 bits" holds for the frame; only "all 8 in DATA" is left over. A START cycle that takes no bit meets §6.1/§7.1 literally but contradicts §5.4, §9.2, §12.2 and §17 (four statements against one) | `srx_spec_as_drawn_test` receives the labelled bytes `4b 62 4b` on the fixed RTL (`SRX_SB_GOLDEN`); `SRX_SB_LATENCY` and `a_latency` on every done | §6.1 "DATA: Shifts 8 bits" and §7.1, read as all 8 data bits shifted in the DATA state: sent to the owner as erratum requests (ISSUE-001). §17's first waveform, a 10-bit frame without parity, which may be where the 10-cycle figures come from: erratum request ISSUE-002. The supplied RTL follows the §6.1 reading: SRX-BUG-002 |
| DEC-2 (D2) | `out_byte` between `done` pulses. §7.1 "out_byte latched when STOP bit is verified", §5.2 "Parallel byte output after successful reception", §8.3 data "is discarded", against §4.2's block diagram (shift register feeding `out_byte`) and the §17 waveforms, which draw `out_byte` hatched (don't-care) everywhere except the `done` cycle | `out_byte` changes only at a verified stop bit (loaded with the received byte) or a reset; it holds the delivered byte everywhere else, including after a rejected frame. After a reset, before the first `done`, it must not change (its reset value is not specified). This is stricter than §17 requires, so SRX-REQ-014/015 are plan-imposed until the spec owner rules (ISSUE-003) | §7.1 is the one statement of when `out_byte` changes; §5.2 and §8.3 say failed data is not output. §4.2 is a block diagram of the datapath, not an output timing statement; §17's hatching leaves `out_byte` unspecified outside `done` rather than requiring it to change | `SRX_SB_OUT_BYTE` on every non-done cycle; `a_out_byte_hold`, `a_out_byte_stop`; `cg_ob` | §4.2's block diagram read as an output timing statement, and §17's don't-care: sent to the owner as clarification request ISSUE-003. The supplied RTL follows that reading: SRX-BUG-003 is a candidate defect, confirmed only if the owner upholds §7.1 |
| DEC-3 (D10) | §12.1 "Processes 1 byte every 10 cycles" with an 11-bit frame (§5.4, §17) | Back-to-back frames deliver one byte per frame time, 11 cycles; checked on every done | No receiver of an 11-bit frame at one bit per cycle (§2.1) can deliver a byte every 10 cycles; DEC-1 meets the latency statements, and §12.1 is the one figure left over | `a_done_spacing`; `done_period_min=` (≥ 150 pairs exactly 11 apart in `srx_back_to_back_test`) | ISSUE-001 asks the owner for the erratum; nothing in the RTL can change it |
| D5 | §6.2 "left-shifting" vs LSB first (§2.1, §3.2, §4.1) | LSB first | Stated three times and explicitly; §6.2 is an implementation note | `srx_all_bytes_test` (all 256 values), `a_done_byte`; mutant M1 (MSB first) is caught | §6.2 "left-shifting" (an implementation note; the RTL shifts LSB first) |

### Spec text the decisions rest on (quoted from MAS-SERIAL-RX-001 v1.0)

The decisions above cite these sentences, quoted verbatim so they can be
checked without the PDF:
- §2.1: "receive data serially in a LSB-first format, validate it using a start bit, odd parity checking, and a stop bit, and then output a byte of received data along with a done flag."
- §5.2: "out_byte (8-bit): Parallel byte output after successful reception." "done (1-bit): Indicates a complete and valid data byte."
- §5.4: "Data is captured over 10 cycles (1 start + 8 data + 1 parity + 1 stop)." "Done signal is asserted for a single clock cycle on successful reception."
- §6 diagram arcs: Reset → IDLE ("Wait for start bit (in==0)"); IDLE → START on "in == 0"; START → DATA on "next clock"; DATA → DATA on "bit_count < 7"; DATA → PARITY on "bit_count == 7"; PARITY → STOP on "next clock"; STOP → IDLE on "in == 1 && odd_parity == 1 (Valid Byte; done asserted)"; STOP → WAIT_STOP on "in == 0 or odd_parity == 0 (Invalid frame)"; WAIT_STOP ("Wait until line goes high") → IDLE on "in == 1".
- §6.1 states: "IDLE: Waits for start bit." "START: Validates start bit." "DATA: Shifts 8 bits." "PARITY: Verifies parity." "STOP: Confirms stop bit." "WAIT_STOP: Output stage."
- §6.2: "Implementation: 8-bit left-shifting register." §6.3: "Verifies odd parity across data and parity bit."
- §7.1: "out_byte latched when STOP bit is verified."
- §8.3: "If parity check fails or stop bit is not 1, data is discarded." §13.3: "Discards corrupted data based on parity or stop bit failure."
- §9.2: "Nominal: 10 cycles from start to done signal." §12.1: "Processes 1 byte every 10 cycles." §12.2: "Fixed latency: 10 cycles."
- §10.2: "Active-high, synchronous reset." §10.3: "FSM enters IDLE on reset and waits for a start bit."
- §17: "Valid Reception: Start → 8 data bits → Parity → Stop → done." "Stop Bit Error: Stop bit != 1 → byte discarded." "Parity Error: Odd parity invalid → byte discarded." The waveforms label the frames 0x4b and 0x62 and draw `out_byte` hatched except in the done cycle.

### When a fixed RTL is supplied

Nothing in the environment changes: `ref/rtl` is then the fix, so
`build/supplied` must pass every test. Its runs in `scripts/regress.sh` then
fail the regression (each expected failure that passes is reported), so the
change cannot go unnoticed; the supplied-RTL steps become plain passing runs,
and `scripts/fix_rtl.py` reports that its edits do not apply and is retired.

## Stimulus, timing and completion

- Clock 10 ns. From time 0 the driver holds `reset` high and the line high, so no pin is undriven before the first edge. It then applies `in`/`reset` 1 ns after the rising edge; it fetches the next item at the falling edge, so back-to-back items keep their exact timing, and drives the line high in any cycle with no item, keeping `reset` as it was (low between frames; high right after a reset cycle, so a stalled sequence never ends a reset early, warned as `SRX_DRV_IDLE_FILL`). It reports those cycles (`idle_cycles_no_item=`). The monitor samples every pin with `#1step`: in a cycle item, `in`/`reset` are the inputs the edge clocks in and `done`/`out_byte` are the registered results of the previous edge, an intended one-cycle offset every consumer accounts for. One line bit per cycle (§2.1).
- Seeds: the gating regression uses the fixed seeds 1, 7, 42, so every result in `results/` is reproducible. Every evidence run also runs all regression tests on five fresh seeds derived from the UTC date (`make sweep`, `results/seed_sweep.txt`), so each day explores new random choices. A failing sweep seed is reproduced with `make run TEST=<test> SEED=<seed>`, and added to the gating seeds once its cause is fixed or recorded.
- Each frame descriptor (`srx_frame`) randomizes the data. Bad parity, the missing-stop length and the idle gap are drawn by `srx_frames_seq` from its knobs, in one place. All knobs are `rand` with constraints: `c_ranges` (bad parity 0–40%, bad stop 0–30%, back to back 0–90%, mid-frame reset 0–5%) and `c_shapes` (a missing stop lasts 1 to `stop_short_max` (2–6) cycles, or for `long_break_pct` (2–10%) of them a line break of 7 to `break_max` (16–64) cycles; a gap is 1 to `gap_max` (4–8) cycles, or for `long_gap_pct` (2–10%) of them `gap_max`+1 to `long_gap_max` (12–40) cycles; a mid-frame reset lasts 1 to `reset_len_max` (2–4) cycles). The defaults (6, 5%, 64, 8, 5%, 40, 4) are what the focused tests use; `srx_random_test` randomizes them and prints the drawn values (`SRX_SEQ`). Per-frame draws within the knobs use `$urandom_range` (the tool ignores `dist`).
- Seeds: `+verilator+seed+N`, printed in every log with the test's requirement list (`SRX_TEST ... reqs=`).
- End of test: see "Test list". A 20 ms timeout guards against hangs.

## Sign-off criteria

Verification of this block is complete when all of the following hold, each shown
by captured output in `docs/results/` (`make evidence`):

| # | Criterion | Evidence | Status |
| --- | --- | --- | --- |
| 1 | Every requirement SRX-REQ-001..018 has at least one checker and one test; the requirement table, the test table and the tests' `reqs()` agree | this plan, `plan_check.txt` | met |
| 2 | Regression (57 runs, every outcome as expected): on the reference-fixed RTL, 7 tests × seeds 1, 7, 42 and the 6 seed-invariant tests × seed 1 = 27 runs pass, each with its minimum frames and target events, and every assertion antecedent is hit; each bug fails alone on its copy (`bug001`: 9 tests and the reproduction under the expected-failure contract, 4 pass; `bug002`, `bug003`: the reproduction); the supplied RTL fails every test that drives it | `regression.txt`, `runs.txt` | met |
| 2a | Seed sweep: the same tests on five fresh seeds pass | `seed_sweep.txt` | met |
| 3 | Merged coverage 100% on every covergroup, 0 illegal-bin hits, 50/50 cover properties | `coverage.txt` | met |
| 4 | Every RTL defect reproduced alone by a test that fails with its signature and passes on the fixed RTL, and reported | `known_bugs.txt`, `regression.txt`, `bugs.md` | met (SRX-BUG-001, -002, -003) |
| 5 | Checker efficacy: each mutant of the reference-fixed RTL caught by its intended checker; the stimulus-contract fault caught | `checkers.txt` | met (20/20 mutants; stimulus-contract fault 1/1) |
| 6 | Every ambiguity has a decision; every conflict between MAS statements is decided with its reason, and the statements it leaves over are sent as erratum requests | this plan (D1–D14, DEC-1..3), `bugs.md` (ISSUE-001) | met |
| 7 | Spec issues are reported, not hidden | `bugs.md` (ISSUE-001..003) | met: §12.1's 10-cycle throughput cannot be met by an 11-bit frame (the frame time, 11, is checked on every done); §6.1 "DATA: Shifts 8 bits" and §7.1 against DEC-1 (ISSUE-001); §17's first waveform has no parity cycle (ISSUE-002); §17's don't-care `out_byte` against §7.1 (ISSUE-003) |
| 8 | X/Z checks: X/Z on `in`, and the X checks of the monitors and assertions (`SRX_DP_MON_X`, `SRX_STATE_MON_X`, `a_outputs_known`, `a_env_inputs_known`, the `$isunknown` term of `srx_fsm_sva`) | Known gaps; `xinit.txt` covers uninitialized state instead | **waived (tool limitation)**: Verilator is 2-state, so none of these can fire here. The checks are written and compile standalone (`make sva-standalone`); the waiver closes when they are run once on a 4-state simulator |

A failing criterion blocks sign-off; nothing is waived silently. **Sign-off
status: verification complete under the recorded decisions** (DEC-1..3),
with the criterion-8 tool waiver. The supplied RTL is **not** signed off: it
fails SRX-REQ-002/007/010/012 through SRX-BUG-001/002, and the plan-imposed
SRX-REQ-014/015 through SRX-BUG-003 (a candidate pending ISSUE-003), each
reproduced and reported with a fix that the reference-fixed RTL shows to be
sufficient.

## Known gaps

- Two-state simulation: X on `in` is not modeled (Verilator is 2-state, so `$isunknown`
  checks would be vacuous). Uninitialized state is covered instead: `make xinit` builds
  with `--x-assign unique --x-initial unique` and runs `srx_smoke_test`, `srx_reset_test`
  and `srx_random_test` on seeds 1, 7, 42, 1001, 2002 with `+verilator+rand+reset+2`, so
  every register and every X the RTL assigns starts at a random value: all pass, so the
  synchronous reset sets all state (SRX-REQ-009). An RTL copy whose reset leaves `state`
  alone fails the same flow with `a_reset`; the zero-initialized default build cannot
  notice it, since IDLE is 0 (`xinit.txt`).
- After a reset and before the first `done`, the MAS gives `out_byte` no value: only its stability is checked, not a value (DEC-2).
- White-box checks depend on RTL internal names. The state and datapath
  interfaces (`srx_state_if`, `srx_dp_if`) and the white-box checker modules
  bind to `serial_dp`'s internal signals (`state`, `bit_count`, `parity_in`,
  `parity_reset`, `odd_parity`) and its state encodings (the `IDLE`…`WAIT_STOP`
  parameters passed at each bind); `srx_parity_sva` binds to the `parity`
  sub-block's ports. A renamed or re-encoded internal breaks the build, not a
  check, and the binds are the only place to update. Every behavior those
  checks cover is also judged at the pins (scoreboard and pin-level
  assertions), so the pin-level verdicts stand on their own.
- Monitor X-checks (`SRX_DP_MON_X`, `SRX_STATE_MON_X`), `a_outputs_known` and
  `a_env_inputs_known` cannot fire under this 2-state simulator; they carry
  the checks to a 4-state one.
