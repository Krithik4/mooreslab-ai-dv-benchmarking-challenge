# Serial Data Receiver: test plan

Source: `ref/spec/serial_dp_mas.pdf` (MAS-SERIAL-RX-001 v1.0); sections are cited as §n.
DUT: `ref/rtl/serial_dp.sv` and `ref/rtl/parity.sv`, top `serial_dp`.
Environment: `tb/` (SystemVerilog UVM on Verilator 5.053, `toolchain.md`).

| File | Role |
| --- | --- |
| `tb/src/srx_if.sv` | pin interface, driver/monitor clocking blocks, timing contract |
| `tb/src/srx_agent.svh` | driver (one line bit per cycle, line idles high when no item is pending), passive monitor; `srx_fault_driver`, a subclass installed by factory override only under `+srx_drv_fault_edge` to prove the stimulus-contract checker (`make checkers`, E1), never in a regression run |
| `tb/src/srx_ref_model.svh` | reference model: transcription of the MAS §6 FSM, from the spec only |
| `tb/src/srx_state_if.sv`, `srx_state_agent.svh` | read-only view of the DUT's FSM state register and parity-checker output (assigned in `tb_top`), and the passive state agent that publishes them every cycle |
| `tb/src/srx_dp_if.sv`, `srx_dp_agent.svh` | read-only view of the datapath internals the MAS names (the §6 `bit_count`, the §6.3 parity checker's input, reset and output, with state, line and reset; assigned in `tb_top`), and the passive datapath agent that publishes them; its monitor reports an X after the first reset as `SRX_DP_MON_X` |
| `tb/src/srx_frame_monitor.svh` | frame-level monitor layered on the pin monitor, owner of the only line framer: publishes one `srx_line_event` per cycle (the cycle's pins and the reset, WAIT_STOP-exit, hazard and `out_byte`-reading events) and one `srx_frame_item` per frame; the three pin-level collectors sample only these transactions. Reports its `out_byte` reading counts, which equal the scoreboard's on every run |
| `tb/src/srx_state_scoreboard.svh` | state scoreboard: the DUT FSM state every cycle, and the parity verdict in every STOP cycle, against its own MAS §6 model stepped from the pins; on the supplied RTL it reports SRX-BUG-001 in the cycle the state goes wrong |
| `tb/src/srx_scoreboard.svh` | per-cycle comparison of `done`, of `out_byte` on done, and of `out_byte` between dones against the two MAS readings (D2); the MAS §6 model only, on every run (D7) |
| `tb/src/srx_frame_tracker.sv` | shared helper of the checker modules bound to `serial_dp`: decodes the DUT state (with the encoding check) and keeps the frame trackers built from the `in` pin (data byte, parity, bit count, first reset seen); checks nothing itself |
| `tb/src/srx_output_sva.sv` | `done` and `out_byte` assertions (pulse, valid frame only, byte value, `out_byte` hold and stop-bit latch, one reading per frame, no unknowns) |
| `tb/src/srx_timing_sva.sv` | latency (start bit to STOP and to `done`) and `done` spacing, both following `+srx_strict_latency` |
| `tb/src/srx_fsm_sva.sv` | legal states and the frame path IDLE → START → DATA ×8 → PARITY → STOP, edge by edge and by destination |
| `tb/src/srx_stop_sva.sv` | stop-bit verdict and WAIT_STOP (`a_stop_bad_parity` fails on the supplied RTL: SRX-BUG-001) |
| `tb/src/srx_reset_sva.sv` | synchronous reset, reset held, no frame delivered across a reset |
| `tb/src/srx_parity_sva.sv` | the parity checker sub-block on its own ports (§6.3): cleared by its reset, toggles on a 1, holds on a 0 |
| `tb/src/srx_bitcount_sva.sv` | the `bit_count` named by the §6 DATA guards: 0 in the first DATA cycle, +1 per DATA cycle, at most 7 in DATA, exit exactly at 7 |
| `tb/src/srx_parity_path_sva.sv` | what the FSM feeds the parity checker (§6.3, §7.1): the line in DATA and PARITY only, a fresh count for every frame, no checker reset mid-frame; its verdict at STOP against the tracker (`a_parity_matches`) |
| `tb/src/srx_env_sva.sv` | the stimulus contract on the DUT's input pins: power-on reset at the first edge, one fixed clock period, inputs changing only 1 ns after a rising edge (these two timing checks use `$realtime` and are compiled only with `+define+SRX_ENV_TIMING`, which this bench sets; without it the module keeps only clocked properties), both inputs known (0 or 1) at every edge from the first reset on (`a_env_inputs_known`; 2-state here, carried for a 4-state simulator) (clock period and drive skew are parameters set at the bind) (§3.1, §10.1, §10.2, §5.1, §5.2, `srx_if` timing contract) |
| `tb/src/srx_sva_report.svh` | failure reporting shared by the checker modules (plain `$error` by default, no UVM dependency; this bench opts into UVM errors with `+define+SRX_SVA_UVM`). Each checker module binds itself to `serial_dp`, has an antecedent cover for every assertion, and prints its own `SRX_SVA_COVER [<module>]` counter line |
| `tb/src/srx_line_framer.svh` | the frame monitor's MAS §6 line framer (from the `in`/`reset` pins and the `done`/`out_byte` pins only, never the reference model or a DUT internal): classifies each cycle and frame, judges nothing; applies each cycle one cycle late and flushes the last one at the end of the run (D8) |
| `tb/src/srx_coverage.svh` | common collector base (`srx_cov_base`: subscribes to the frame monitor's line events, FCOV dump); `srx_coverage`: `cg_cycle`, `cg_reset` |
| `tb/src/srx_frame_coverage.svh` | `srx_frame_coverage`: `cg_frame`, `cg_out`, `cg_ob`, sampled from the frame monitor's transactions |
| `tb/src/srx_error_coverage.svh` | `srx_error_coverage`: `cg_wait`, `cg_hazard` |
| `tb/src/srx_state_coverage.svh` | `srx_state_coverage`: white-box coverage of the DUT's FSM register from the state agent (`cg_state`, `cg_arc`, `cg_reset_from`, `cg_dwell`, `cg_stop_exit`); read off the DUT, no model |
| `tb/src/srx_bitcount_coverage.svh` | white-box coverage of the §6 data-bit counter from the datapath agent (`cg_bc_data`, `cg_bc_entry`, `cg_bc_exit`); illegal: a count above 7 in DATA, a DATA entry not at 0, a DATA exit not at 7 or not to PARITY |
| `tb/src/srx_parity_ckr_coverage.svh` | white-box coverage of the §6.3 parity checker and its feed from the datapath agent (`cg_pck_event`, `cg_pck_feed`, `cg_pck_verdict`); illegal: a 1 fed outside DATA/PARITY, a fed bit that is not the line |
| `tb/src/srx_items.svh`, `srx_seqs.svh`, `srx_tests.svh` | frame descriptor, sequences, tests |
| `tb/scripts/fix_rtl.py` | the reference-fixed RTL: a copy of the supplied RTL in `tb/build/fixed_rtl/` with only the SRX-BUG-001 fix from `bugs.md` (one line); the regression's passing baseline (D7) |
| `tb/scripts/mutate.py` | checker efficacy (21 mutants of the reference-fixed RTL) and the stimulus-contract fault check (`srx_env_sva`) |
| `tb/scripts/regress.sh`, `sweep.sh` | gating regression (fixed seeds) and the seed sweep (fresh seeds) |

## Scope and verification strategy

In scope: everything the MAS states about the block's behavior. That is frame
reception and the FSM (§4.4, §6; in this plan the *START slot* is the one line cycle the §6 FSM spends in START, right after the start bit, whose value it does not examine), bit order (§2.1, §3.2, §4.1, §7.1), odd parity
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
1. A reference model written from the MAS §6 FSM (`srx_ref_model.svh`) predicts
   `done` every cycle, `out_byte` on every done, and the bits of `out_byte` the MAS
   defines between dones (D2). The scoreboard compares every
   non-reset cycle and fails the run if too few frames were received.
   A second, state scoreboard runs its own copy of the model against the
   DUT's FSM state register (read through a passive state agent) every cycle
   and the parity checker's verdict in every STOP cycle, so a wrong
   transition is caught in the cycle it happens, also when it never changes
   `done` or `out_byte` (for SRX-BUG-001: 12 cycles before the pin
   scoreboard, and on every bad-parity frame, not only those followed at once
   by a start bit).
2. Assertions bound into the DUT check every FSM transition, the received byte,
   the parity and the start-to-done latency. They use trackers built from the
   `in` pin only, and each assertion has an antecedent cover against vacuity.
3. Functional coverage, in three kinds of collector:
   - **Pin level** (`srx_coverage`, `srx_frame_coverage`, `srx_error_coverage`).
     A frame monitor layered on the pin monitor owns the one line framer,
     which follows MAS §6 from the pins (not the reference model) and
     publishes a line event per cycle and a frame item per frame. The
     collectors sample only those transactions: each data value sent and
     delivered, outcome, spacing, reset phase, hazard, and which MAS reading
     `out_byte` showed between `done` pulses. Coverage does not time `done`
     (the scoreboard and the assertions do).
   - **White-box FSM** (`srx_state_coverage`, from the passive state agent):
     every MAS §6.1 state, every §6 arc, a reset from each state, the parity
     verdict at STOP, the DATA and WAIT_STOP dwell times, and how STOP was
     left against the parity verdict (`cg_stop_exit`).
   - **White-box datapath** (`srx_bitcount_coverage`, `srx_parity_ckr_coverage`,
     from the datapath agent): every count of the §6 DATA loop with both line
     values, the count at DATA entry and exit; each parity-checker event and
     fed bit from each output value, and the two STOP decision inputs.
     White-box collectors sample from the first reset edge on, so `make
     xinit`'s random power-up values are not sampled.

   Illegal bins, by kind:
   - **Impossible values** (always armed): `done` high in two consecutive
     cycles (`cg_cycle.cp_done.held`); a state encoding 6 or 7; an arc the §6
     diagram does not draw (`cg_arc.cp_arc.undrawn`); counter values and
     parity feeds the §6 guards rule out (mirroring `srx_bitcount_sva` and
     `srx_parity_path_sva`); combinations the framer cannot produce
     (`cg_reset.cp_phase_during.impossible`, `cg_wait.cp_cause.not_invalid`).
   - **Verdict bins** (an intentional, redundant second check): outcomes
     the MAS forbids are illegal bins of the coverpoint that counts the
     allowed outcomes, so a forbidden outcome can never be counted as
     covered:
     - a valid frame with no `done`, an invalid one with `done`
       (`cg_frame.cp_done`);
     - an `out_byte` none of the MAS readings explains (`cg_ob.cp_reading`);
     - IDLE after a failed parity check, SRX-BUG-001's path
       (`cg_stop_exit.cp_exit_verdict`);
     - `done` during a WAIT_STOP interval (`cg_wait.cp_done_in_wait`).

     They are not the judge: the scoreboards and assertions report each of
     these outcomes first, and the coverage stops the run after them.
     They are armed on every run of the reference-fixed RTL, the seed sweep,
     `make xinit` and every mutant except M21 (`mutate.py`
     `MUTANT_ARGS`). `+srx_cov_verdict_bins_off` disarms these four
     coverpoints only (no other bin, no checker). The runs on the supplied
     RTL pass it: they violate the bins at SRX-BUG-001 by design, and the
     expected-failure contract needs the checkers' report at the end of the
     run. Their coverage is never merged.
4. Directed tests pin down the spec examples and corners; constrained-random
   tests explore the rest. The seven seed-dependent tests run on the three fixed
   gating seeds 1, 7, 42, and the six seed-invariant tests on seed 1 only (their
   runs are identical on every seed). Every evidence run adds a sweep on five
   fresh seeds (seed policy, "Stimulus, timing and completion"). Each test also
   requires a minimum number of the events it exists for (reset releases,
   error frames, back-to-back pairs), so a broken knob fails the test.
5. Checker efficacy is shown, not assumed: 20 RTL mutants must each be caught by
   their intended checker (`make checkers`).
6. Known defect, no waiver (D7): every check follows the MAS on every run;
   nothing recognizes SRX-BUG-001, switches a check off or adapts the model.
   The passing baseline is a reference-fixed copy of the RTL that differs from
   the supplied one only by the one-line fix in `bugs.md`
   (`scripts/fix_rtl.py`). The supplied RTL runs every test too and must fail
   exactly the tests whose stimulus contains a bad-parity frame, with
   SRX-BUG-001's signature, and pass the rest.

## DUT boundary

| Port | Dir | Width | Driven / observed by | Checked by |
| --- | --- | --- | --- | --- |
| `clk` | in | 1 | `tb_top` (10 ns) | — |
| `reset` | in | 1 | driver (sync, any length, any line value) | `a_reset`, scoreboard model reset, `cg_reset` |
| `in` | in | 1 | driver, one bit per cycle, idles high | trackers, every FSM assertion, scoreboard model |
| `done` | out | 1 | monitor | scoreboard (every cycle), `a_done_*`, `a_latency`, `a_done_spacing`, `cg_cycle` |
| `out_byte` | out | 8 | monitor | scoreboard and `a_done_byte` on done cycles; between dones the scoreboard checks it against both MAS readings (`SRX_SB_OUT_BYTE_VALUE`), counts moves away from the delivered byte (`out_byte_moves=`), and with `+srx_strict_out_byte` requires the §7.1 reading alone (D2, FD-4); `a_out_byte_hold` (no change across an IDLE, PARITY or WAIT_STOP edge or a rejecting STOP edge) and `a_out_byte_stop` (at a verified stop bit: unchanged or the received byte), `a_out_byte_start` (at START: unchanged or 0), `a_out_byte_shift` (at DATA: unchanged or shifted LSB first); `cg_out.cp_bit0..7`, `cg_out.cp_one_hot` |
| `state`, `odd_parity` | internal | 3, 1 | assertions via `bind` (§14.1: FSM state is observable) | FSM assertions, `a_parity_matches` |

The MAS lists the FSM state as observable (§8.1, §14.1), which reads as an output, but the RTL `serial_dp` has no state port: its ports are `clk`, `reset`, `in`, `done` and `out_byte`. Decision D13: the RTL's port list is taken as the DUT boundary (the testbench cannot add ports to the supplied RTL), and the state is observed through `bind` on the internal `state` signal, so every FSM transition is still checked. A state output port, if the MAS intends one, is not verified and is recorded as an open question for the spec owner.

## Glossary

| Term | Meaning |
| --- | --- |
| MAS | the supplied micro-architecture specification (`ref/`), cited by section (§) |
| SRX-REQ-*nnn* | a requirement of this plan (table below) |
| D*n* | a decision on an ambiguity in the MAS ("Ambiguities and decisions") |
| FD-*n* | a formal deviation: two MAS statements conflict, this plan picks one and tracks the other |
| SRX-BUG-*nnn*, SRX-DISC-*nnn* | an RTL defect / an RTL-vs-MAS discrepancy (`bugs.md`) |
| SB, SSB | the scoreboard (`srx_scoreboard`) and the state scoreboard (`srx_state_scoreboard`) |
| `a_*`, `c_*` | an assertion and its antecedent cover (the nine `srx_*_sva.sv` modules) |
| `cg_*.cp_*` | a covergroup and its coverpoint |
| START slot | the line cycle the §6 FSM spends in START, between the start bit and the first data bit |
| held / shift-register reading | the two MAS readings of `out_byte` between `done` pulses: the last delivered byte (§7.1) or the bits shifted so far (§4.2); D2, FD-4 |
| rejected window | the cycles after an invalid frame, until the next frame, where `out_byte` may show the rejected frame's bits (§8.3) |
| XFAIL | a run expected to fail with a named signature (a tracked bug or discrepancy); `regress.sh` checks the signature |
| reference-fixed RTL | the supplied RTL with the one-line SRX-BUG-001 fix (`build/fixed`) |

## Requirements and traceability

Checks: SB = scoreboard `SRX_SB_MISMATCH`; SSB = state scoreboard `SRX_SSB_MISMATCH` (FSM state every cycle, parity verdict at STOP); `a_*` = assertions in the nine `srx_*_sva.sv` checker modules;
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
| SRX-REQ-002 | P1 | START lasts one cycle, then 8 DATA cycles, PARITY, STOP; only the six §6.1 states are ever entered | Met | §5.4, §6 FSM, §6.1 | SB, SSB, `a_state_legal`, `c_state_checked`, `a_start_to_data`, `a_data_continue`, `a_data_to_parity`, `a_parity_to_stop`, `a_frame_entry`, … (details below) | `c_start_line_low`, `c_start_line_high`, `c_stop_judged`, `c_data_continue`, `c_data_last`, `c_parity`, `cg_arc`, … (details below) | smoke, spec_example, spec_as_drawn, random |
| SRX-REQ-003 | P1 | Data is received LSB first into `out_byte` | Met | §2.1, §3.2, §4.1, §7.1 | `a_done_byte` (tracker from `in`); SB | `cg_frame.cp_data` (256 values sent), `cg_out.cp_bit0..7` (each output bit delivered at 0 and 1), `cp_data_class`, `x_class_outcome` | smoke, spec_example, all_bytes, parity_error, random |
| SRX-REQ-004 | P1 | `done` is a one-cycle pulse carrying the valid byte, in the cycle after the stop bit, and never elsewhere | Met | §4.1, §5.2, §5.4, §17 | `a_done_one_cycle`, `a_done_after_valid_stop`; SB | `c_done`; `cg_cycle.cp_done` (illegal bin `held`); `cg_frame.cp_done` (valid delivered, invalid discarded); `cg_arc` (`stop_to_idle`) | smoke, spec_example, all_bytes, random |
| SRX-REQ-005 | P1 | Odd parity over data + parity bit; a parity failure gives no `done` | Met | §4.4, §6.3, §8.3, §13.1 | SB, SSB, `a_stop_valid`, `a_parity_matches`, `a_done_after_valid_stop`, `a_par_reset`, `a_par_toggle`, `a_par_hold`, `srx_parity_sva`, … (details below) | `c_stop_valid`, `c_bad_parity`, `c_parity_odd`, `c_parity_even`, `cg_frame.cp_outcome.parity_err`, `x_class_outcome`, `cg_state.cp_parity_at_stop`, … (details below) | spec_example, spec_as_drawn, parity_error, random |
| SRX-REQ-006 | P2 | Stop bit 0: no `done`; wait in WAIT_STOP until the line is high, then IDLE | Met | §4.4, §6 FSM, §8.3, §13.3 | `a_stop_missing`, `a_wait_hold`, `a_wait_exit`, `a_wait_no_done`; SB, SSB | `c_stop_missing`, `c_stop_missing_bad_parity`, `c_wait_hold`, `c_wait_exit`, `cg_wait.x_len_cause`, `cg_hazard.stop_err_then_start`, `both_err_then_start`, … (details below) | parity_error, stop_error, invalid_b2b, line_break, noise, random |
| SRX-REQ-007 | P2 | A bad-parity frame with a good stop bit also goes to WAIT_STOP | Open discrepancy (SRX-BUG-001) | §6 FSM ("in == 0 or odd_parity == 0") | `a_stop_bad_parity`; SB, SSB | `c_bad_parity`; `cg_hazard.parity_err_then_start` | spec_example, spec_as_drawn, parity_error, stop_error, reset, invalid_b2b, line_break, noise, random, parity_b2b (pass on the reference-fixed RTL; on the supplied RTL **expected failure: SRX-BUG-001**) |
| SRX-REQ-008 | P2 | Back-to-back frames and arbitrary idle gaps, after any kind of frame | Met | §12.1, §17 | SB | `cg_frame.cp_gap`, `x_outcome_gap`, `x_prev_gap`, `x_prev_outcome` | spec_example, all_bytes, back_to_back, invalid_b2b, random |
| SRX-REQ-009 | P1 | Synchronous reset returns to IDLE from any phase with `done` low, for any length and line value (also toggling during reset) | Met | §5.2, §10.2, §10.3 | SB, SSB, `a_reset`, `a_reset_hold`, `a_reset_drops_frame`, `done`, `a_outputs_known` (details below) | `c_reset`, `c_reset_in_frame`, `c_reset_in_data`, `c_reset_in_wait`, `c_reset_held_line_low`, `c_done_after_reset_min`, `c_outputs_checked`, … (details below) | reset, random |
| SRX-REQ-010 | P2 | The line value during START is not examined | Met | §6 FSM (START → DATA "next clock"); FD-6 | `a_start_to_data`; SB, SSB | `cg_frame.cp_start_slot`, `x_slot_outcome` | all_bytes, random |
| SRX-REQ-011 | P2 | Recovery after noise, false starts and long line breaks | Met | §8.3, §13.3 | all FSM assertions; SB, SSB | `cg_wait.cp_len.line_break`, `x_len_cause` | stop_error, invalid_b2b, line_break, noise, random |
| SRX-REQ-012 | P2 | Fixed latency: `done` comes a fixed number of cycles after the start bit; the MAS states 10 | **Not met** (12 cycles vs MAS 10; SRX-DISC-001) | §5.4, §9.2, §12.2; §6 FSM | SB, `SRX_SB_LATENCY`, `+srx_strict_latency`, `a_latency`, `latency_ok=`, `SRX_SVA_COVER` (details below) | `c_done_latency` (every done is measured), `c_stop_judged` | spec_as_drawn, random |
| SRX-REQ-013 | P2 | Throughput: back-to-back frames deliver one byte per frame time; the MAS states one byte every 10 cycles | **Not met** (one byte per 12 cycles vs MAS 10; SRX-DISC-001) | §12.1; §6 FSM | SB, `+srx_strict_latency`, `srx_back_to_back_test`, `a_done_spacing`, `done`, `done_period_min=`, `SRX_SVA_COVER` (details below) | `c_done_period_min`; `cg_frame.cp_gap.back_to_back` | back_to_back, random |
| SRX-REQ-014 | P2 | Between `done` pulses, `out_byte` is the byte delivered with the last `done` (§7.1) or the shift register's bits of the current frame (§4.2) | Met | §4, §4.2, §5.2, §7.1; D2, FD-4 | SB, `SRX_SB_OUT_BYTE_VALUE`, `a_out_byte_hold`, `a_out_byte_start`, `a_out_byte_shift`, `a_out_byte_reading` (details below) | `c_out_byte_hold`, `c_out_byte_start`, `c_out_byte_shift`, `c_out_byte_reading`; `cg_ob.cp_reading` (`held_in_frame`, `shreg_in_frame`; illegal `other`), `cg_ob.cp_shreg_bits` (1–8 line bits shifted) | smoke, all_bytes, random |
| SRX-REQ-015 | P2 | After a rejected frame and until the next start bit, `out_byte` is the delivered byte or the rejected frame's bits: rejected data is not delivered | Met | §8.3, §13.3, §7.1; D2 | SB (`SRX_SB_OUT_BYTE_VALUE` in the rejected-frame window); `a_out_byte_hold` (no change across an IDLE, PARITY or WAIT_STOP edge or a rejecting STOP edge) | `c_out_byte_hold`; `cg_ob.cp_reading` (`rejected_bits`; illegal `other`) | parity_error, stop_error, random |
| SRX-REQ-016 | P1 | At a verified stop bit `out_byte` takes the received byte, which it carries in the `done` cycle | Met | §5.2, §7.1 | `a_out_byte_stop` (unchanged or the received byte at the verifying STOP edge), `a_done_byte`; SB | `c_verified`, `c_done_byte_00`, `c_done_byte_ff`; `cg_out.cp_bit0..7` | smoke, all_bytes, random |
| SRX-REQ-017 | P2 | The FSM state can be observed for debug | Met through `bind`; open question (D13) | §8.1, §14.1, §16.1 | SSB (state register against the §6 model every cycle); every FSM assertion (`srx_fsm_sva`, `srx_stop_sva`) on the bound register | `cg_state`, `cg_arc`, `cg_reset_from`, `cg_dwell` | smoke, reset, random |
| SRX-REQ-018 | P2 | Parity and stop errors are flagged internally, not on ports | Met for the internal verdicts; open question | §8.1, §16.2 | SSB (`odd_parity` at every STOP), `a_parity_matches`, `a_par_*`, `a_stop_valid`, `a_stop_missing`, `a_stop_bad_parity` | `cg_pck_verdict`, `cg_stop_exit`, `cg_state.cp_parity_at_stop` | parity_error, stop_error, random |

**Requirement details.** The table keeps one-line entries; the full status
narrative and the complete list of checks and coverage for the rows that
need it are here.

- **SRX-REQ-002.** Checked by: `a_state_legal` (from the first reset, `c_state_checked`), `a_start_to_data`, `a_data_continue`, `a_data_to_parity`, `a_parity_to_stop`, `a_frame_entry` (START only from a start bit in IDLE, DATA only from START or DATA), `a_stop_timing` (STOP 11 cycles after the start bit, valid or not); SB, SSB; `a_bc_first`, `a_bc_step`, `a_bc_range`, `a_bc_guard` (the §6 `bit_count` guards, `srx_bitcount_sva`). Coverage: `c_start_line_low`, `c_start_line_high`, `c_stop_judged`, `c_data_continue`, `c_data_last`, `c_parity`; `cg_arc` (`start_to_data`, `data_hold`, `data_to_parity`); `cg_dwell.cp_data_len` (`whole_byte`); `cg_bc_data`, `cg_bc_entry`, `cg_bc_exit` (white-box `bit_count`).
- **SRX-REQ-005.** Checked by: `a_stop_valid`, `a_parity_matches` (DUT parity vs tracker), `a_done_after_valid_stop`; SB, SSB; `a_par_reset`, `a_par_toggle`, `a_par_hold` (the §6.3 checker on its ports, `srx_parity_sva`); `a_pp_feed`, `a_pp_gate`, `a_pp_fresh`, `a_pp_no_reset_midframe` (what feeds the checker, `srx_parity_path_sva`). Coverage: `c_stop_valid`, `c_bad_parity`, `c_parity_odd`, `c_parity_even`; `cg_frame.cp_outcome.parity_err`, `x_class_outcome`; `cg_state.cp_parity_at_stop` (both verdicts); `cg_arc` (`parity_to_stop`); `cg_pck_event`, `cg_pck_feed`, `cg_pck_verdict` (white-box parity checker).
- **SRX-REQ-006.** Coverage: `c_stop_missing`, `c_stop_missing_bad_parity`, `c_wait_hold`, `c_wait_exit`; `cg_wait.x_len_cause`; `cg_hazard.stop_err_then_start`, `both_err_then_start`; `cg_arc` (`stop_to_wait`, `wait_hold`, `wait_to_idle`); `cg_dwell.cp_wait_len`.
- **SRX-REQ-007.** Status: Open discrepancy SRX-BUG-001: the supplied RTL goes to IDLE (checked strictly on every run: pass on the reference-fixed RTL, fail on the supplied RTL).
- **SRX-REQ-009.** Checked by: `a_reset`, `a_reset_hold` (reset held: IDLE whatever the line); synchronous, not asynchronous: the state scoreboard expects the pre-reset state in the cycle a reset is first sampled and IDLE only after that edge (an asynchronous reset is mutant M20), `a_reset_drops_frame` (no `done` within 12 cycles of a reset edge), `a_outputs_known`; SB, SSB. Coverage: `c_reset`, `c_reset_in_frame`, `c_reset_in_data`, `c_reset_in_wait`, `c_reset_held_line_low`, `c_done_after_reset_min`, `c_outputs_checked`; `cg_reset.cp_phase` (8 phases), `cp_len`, `cp_line_during_reset`, `x_len_line`, `x_phase_line`, `x_phase_len`, `cp_phase_during` (phase × line during reset, 22 reachable pairs); `cg_reset_from` (a reset edge from each state); `cg_dwell.cp_data_len` (`cut_by_reset`).
- **SRX-REQ-012.** Status: **Not met** against the MAS figure of 10: the RTL takes 12, the §6 FSM count (SRX-DISC-001; D9, FD-2). Checked by: target (10): `SRX_SB_LATENCY` in the three `+srx_strict_latency` runs (smoke, back_to_back, random), tracked expected failures in every regression; observed (12), a fixed value on every frame so any change is caught: `a_latency` on every done, including a done visible in a cycle whose reset input is high (counted as `latency_ok=` in `SRX_SVA_COVER`); SB timing.
- **SRX-REQ-013.** Status: **Not met** against the MAS figure of 10: back-to-back frames deliver one byte every 12 cycles (SRX-DISC-001; D10, FD-5). Checked by: target (10): the tracked `+srx_strict_latency` runs, including `srx_back_to_back_test` seed 1005 on back-to-back traffic (a 10-cycle frame needs a 10-cycle latency); observed (12): `a_done_spacing` (two `done` pulses never closer than 12, on every done); SB timing; `done_period_min=` (SB and `SRX_SVA_COVER`).
- **SRX-REQ-014.** Checked by: SB (`SRX_SB_OUT_BYTE_VALUE` on every non-done cycle where a mismatch is possible); `a_out_byte_hold` (no change across an IDLE, PARITY or WAIT_STOP edge or a rejecting STOP edge), `a_out_byte_start` (at START: unchanged or 0), `a_out_byte_shift` (at DATA: unchanged or shifted LSB first), `a_out_byte_reading` (one reading per frame: the first DATA edge that tells the two apart locks it, and later DATA edges of that frame must follow it; mutant M21).
- **SRX-REQ-017.** Status: Met through `bind`; **open question** whether the MAS means a port (D13): the RTL has none.
- **SRX-REQ-018.** Status: Met for the internal verdicts; **open question** which signals the MAS means by "flags": the RTL's only internal verdict is the parity checker's `odd_parity`, the stop-bit check is inside the FSM.

SRX-REQ-001..018 are every behavior the MAS states for this block. Which `out_byte` reading is normative outside `done` (§7.1 alone, or §4.2) is FD-4; the §7.1-only reading is the `+srx_strict_out_byte` switch. Requirements
the MAS states only as waveforms (§17) are covered through D1 and the
`srx_spec_as_drawn_test` characterization.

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
| `srx_model_selftest` | self-test | 41 single steps, one or more per MAS §6 arc (every arc and hold, both STOP exits, reset from WAIT_STOP), each against the state the diagram gives; then nine hand-worked bit strings into the reference model (valid 0x4b, bad parity, bad parity then 0 → WAIT_STOP, missing stop, 0x00, two frames back to back, a reset mid-DATA, a start bit in WAIT_STOP then a good frame, a 40-cycle line break): known answers worked from MAS §6 by hand, independent of both scoreboards that share the model | §6, §6.3 | expected values (`SRX_MODEL_SELFTEST`) | — | model | 0 | pass 1/1 (seed-invariant: seed 1 only) |
| `srx_smoke_test` | smoke | 10 good frames with gaps, START slot 0 | §4.4, §5.4, §6 | SB, all FSM assertions | `cg_frame.cp_data`, `cp_gap` | 001–004, 014, 016, 017 | 10 | pass 3/3 |
| `srx_spec_example_test` | directed | MAS §17 frames 0x4b, 0x62 (good), 0x4b, 0x62 (bad parity), re-timed per D1 | §17, §6 | SB, `a_stop_valid`, `a_stop_bad_parity` | `cp_outcome`, `x_prev_outcome` | 002–005, 007, 008 | 3; bad-parity frames ≥ 1 | pass 1/1 (seed-invariant: seed 1 only) |
| `srx_spec_as_drawn_test` | characterization (D1) | the four §17 frames exactly as drawn: no START slot, waveform gaps (expected bytes: note below the table) | §17, §5.4, §9.2 | SB, `a_latency`, FSM assertions; `SRX_D1` line | `cg_frame.cp_outcome` | 001, 002, 005, 007, 012 | 3; received bytes = `a5 a5 b1` | pass 1/1 (seed-invariant: seed 1 only); received `a5 a5 b1` |
| `srx_all_bytes_test` | directed | all 256 bytes, START slot alternating, gaps 0–4 | §2.1, §3.2, §7.1 | SB, `a_done_byte` | `cp_data` (256), `cp_start_slot` | 003, 004, 008, 010, 014, 016 | 256 | pass 1/1 (seed-invariant: seed 1 only) |
| `srx_parity_error_test` | directed + focused random | 0x00/0xFF/0x55/0xAA in all four outcomes after a 6-cycle first gap; then 150 frames, bad parity 60% | §6.3, §8.3, §13.1 | SB, `a_parity_matches`, `a_stop_valid` | `x_class_outcome`, `cp_outcome` | 003, 005, 006, 007, 015, 018 | 30; bad-parity frames ≥ 60 | pass 3/3 |
| `srx_stop_error_test` | focused random | 150 frames, missing stop 50% (1–6 cycles, or 7–64 for 5% of them), bad parity 15% | §6, §8.3, §13.3 | `a_stop_missing`, `a_wait_hold`, `a_wait_exit`, SB | `cg_wait.x_len_cause` | 006, 007, 011, 015, 018 | 30; WAIT_STOP exits ≥ 40 | pass 3/3 |
| `srx_back_to_back_test` | focused random | 200 frames, 100% back to back | §12.1, §17 | SB, `a_done_spacing` | `cp_gap.back_to_back`, `x_outcome_gap`, `c_done_period_min` | 008, 013 | 200; done pairs 12 cycles apart ≥ 150 | pass 3/3 |
| `srx_reset_test` | directed + focused random | directed resets in every phase, of every length and line value (scenarios R1–R5 below), then 100 random frames, 20% cut by a reset (R6) | §10.2, §10.3 | `a_reset`, SB | `cg_reset` (all bins and crosses); `x_prev_gap` none × 12+ | 007, 009, 017 | 100; reset releases ≥ 60, of which ≥ 5 from the random part | pass 3/3 |
| `srx_invalid_b2b_test` | directed | a five-frame pattern repeated 8 times: each kind of invalid frame followed at once by a start bit, a valid frame, a recovery frame (scenarios B1–B5 below) | §6 | SB, FSM assertions (SRX-BUG-001 on the supplied RTL) | `cg_hazard`, `x_prev_gap` | 006, 007, 008, 011 | 8; start bits right after a bad-parity frame ≥ 8, starts right after an invalid frame ≥ 24 | pass 1/1 (seed-invariant: seed 1 only) |
| `srx_line_break_test` | directed | 40-cycle low breaks from IDLE, as a missing stop, after both errors, and right after a bad-parity frame; then 4 good frames | §6, §8.3, §13.3 | `a_wait_hold`, `a_wait_exit`, SB | `cg_wait.cp_len.line_break` | 006, 007, 011 | 5; WAIT_STOP exits ≥ 3 | pass 1/1 (seed-invariant: seed 1 only) |
| `srx_noise_test` | random | random line bits, then 20 random frames; length (1000–4000 cycles) and density (30–90% ones) drawn by `randomize()` and printed (`noise cycles=`) | §4.4, §13.3 | all FSM assertions, SB | `c_idle_hold`, `cg_wait` | 001, 006, 007, 011 | 20; WAIT_STOP exits ≥ 10 | pass 3/3 |
| `srx_random_test` | constrained random | 6 × 80 frames; knobs drawn by `randomize()` within `c_ranges`, including starts right after invalid frames, mid-frame resets, long gaps (9–40 cycles) and long missing stops (7–64 cycles) | all | SB (every cycle), all `srx_sva` assertions, `cg_cycle` illegal bin | every covergroup | 001–018 | 150; bad-parity frames ≥ 10, WAIT_STOP exits ≥ 10, back-to-back done pairs ≥ 10, start bits right after a bad-parity frame ≥ 1, reset cycles ≥ 10 | pass 3/3 |
| `srx_parity_b2b_test` | expected failure | good frame, bad-parity frame, good frame with no gap | §6 | SB, `a_stop_bad_parity` | — | 007 | must fail with `SRX_SB_MISMATCH` and `a_stop_bad_parity` (SRX-BUG-001, `make known-bug`) | XFAIL as expected (SRX-BUG-001) |

**Expected result of `srx_spec_as_drawn_test`.** Without the START slot, the §6 FSM
spends the first drawn data bit in START and takes the parity bit as data bit 7.
Frame by frame:

| Drawn frame | Received |
| --- | --- |
| 0x4b | 0xa5 |
| 0x62 | rejected (parity error) |
| 0x4b | 0xa5 |
| 0x62 with failing parity | 0xb1 |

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
| B4 | bad parity, good stop | a start bit at once (ignored by MAS §6 WAIT_STOP; received by the supplied RTL: SRX-BUG-001) |
| B5 | a recovery frame | |

Every frame's outcome is predicted by the MAS §6 model; at least 8 valid frames
must be compared (§6 loses the frames that start right after bad parity). The
24 designed hazards per run (B1, B2, B4 × 8) are counted by `cg_hazard` (26
with the two the recovery frames add); hazards depend only on the line (D8).

**Known defect handling** (D7; the one place this is defined). SRX-BUG-001
(`bugs.md`): on a bad-parity frame with a good stop bit the supplied RTL goes
STOP → IDLE, where MAS §6 gives WAIT_STOP. Nothing in the environment
adapts to it:

| Build | RTL | Expected result |
|---|---|---|
| `build/fixed` | reference-fixed: the supplied RTL plus the one-line fix from `bugs.md` (`scripts/fix_rtl.py`; `diff` shows the single changed condition) | every test passes, every check on; coverage, cover properties, the seed sweep, xinit and the mutants use this build |
| `build/supplied` | `ref/rtl` as delivered | every test on seed 1: tests whose stimulus has a bad-parity frame with a good stop bit fail with `a_stop_bad_parity` (SRX-BUG-001), the others pass. Every check is on and the coverage model is the same; no coverage is merged from this build |

The two RTLs differ only by the fix and the stimulus does not depend on the
DUT, so a test that passes on `build/fixed` and fails on `build/supplied`
with the same seed fails because of SRX-BUG-001. A signature alone could
hide a second failure, so each such run must also meet the expected-failure
contract (`bug_contract` in `scripts/regress.sh`): it reaches its end-of-test
report (no fatal, timeout or illegal-bin abort); every assertion failure is
`a_stop_bad_parity`; no error of any kind comes before the first one; the
state scoreboard's first mismatch names SRX-BUG-001; and the same test and
seed passed on `build/fixed`. A listed test that
passes on the supplied RTL fails the regression, so the list cannot hide a
change. The bad-parity case is still counted on every run: `bad_parity_stops=`
(both scoreboards), `start_in_wait=` (a start bit right after a bad-parity
frame, which MAS §6 ignores), `c_bad_parity`, `cg_hazard` and
`cg_stop_exit.cp_exit_verdict.wait_after_fail`.

The regression (`make regress`) runs every test except `srx_parity_b2b_test` on
seeds 1, 7 and 42; the six seed-invariant tests (`srx_model_selftest`,
`srx_spec_example_test`, `srx_spec_as_drawn_test`, `srx_all_bytes_test`,
`srx_invalid_b2b_test`, `srx_line_break_test`) draw nothing from the seed, so
their logs are identical on every seed and they run on seed 1 only. These
runs use the reference-fixed RTL and must all pass. Then every test runs once
(seed 1) on the supplied RTL: the nine tests with bad-parity frames
(`BUG_TESTS` in `scripts/regress.sh`) must fail with `a_stop_bad_parity`, and
`srx_model_selftest`, `srx_smoke_test`, `srx_all_bytes_test` and
`srx_back_to_back_test` must pass. Then seven tracked runs must fail, each with
its required signature; if one passes or its signature is missing, the
regression fails, so each status is visible in every regression:
1. `srx_parity_b2b_test` (seed 1) on the supplied RTL must fail with
   `SRX_SB_MISMATCH` and must also show `a_stop_bad_parity` (SRX-BUG-001); on
   the reference-fixed RTL the same run must pass.
2. `srx_smoke_test` (seed 1001, supplied RTL) with `+srx_strict_out_byte` must fail with
   `SRX_SB_OUT_BYTE` (FD-4: this RTL does not hold `out_byte` between done
   pulses, the §7.1-only reading).
3. `srx_smoke_test` (seed 1002, supplied RTL) with `+srx_strict_latency` must fail with
   `SRX_SB_LATENCY` (FD-2/FD-5: the spec-literal 10-cycle latency). The same
   switch sets `a_latency` and `a_stop_timing` to 10, so they fail there too.
   The same reading also runs on the reference-fixed RTL on back-to-back
   traffic (`srx_back_to_back_test` seed 1005: the §12.1 throughput figure)
   and on the constrained-random mix (`srx_random_test` seed 1006: every frame
   kind and mid-frame resets); both must fail with `SRX_SB_LATENCY` too.
4. `srx_all_bytes_test` (seed 1003, supplied RTL) with `+srx_strict_start` must fail with
   `SRX_SB_MISMATCH` (FD-6: §6.1 "START: Validates start bit" read literally,
   so a START slot with the line high is a false start; the test alternates
   the slot value).
5. `srx_spec_as_drawn_test` (seed 1004, reference-fixed RTL, since its frames
   include a bad-parity one) with `+srx_strict_frame` must fail with
   `SRX_D1_STRICT` (FD-1: the §17 waveforms read as normative; driven as drawn,
   the valid frames must deliver the labelled bytes `4b 62 4b`).

The regression also sums the `SRX_SVA_COVER` counters of the reference-fixed
runs (`SVA_COVER_TOTAL` line) and fails if any assertion antecedent was never
hit, or if a run did not print one counter line for each of the nine checker
modules. Result lines are prefixed with their build (`[fixed]`,
`[supplied]`).

## Coverage closure

Every run writes its covergroup bins and cover-property hits to
`<test>_s<seed>.dat` (`--coverage-user`). `make cov-summary` merges all runs of the
regression with `verilator_coverage` and prints, per covergroup, the bins hit, every
hole, illegal-bin hits and cover properties never hit. Each run also prints
`FCOV <path>.<cg> samples=<n> pct=<p>` for each of the eighteen covergroups (paths
`uvm_test_top.env.cov`, `.frame_cov`, `.err_cov`, `.state_cov`, `.bc_cov`, `.pck_cov`), so a covergroup that was
never sampled is visible; a run that UVM or an illegal bin ends early prints
these lines before it stops. The run's last cycle is sampled too (the frame
monitor flushes its framer in `extract_phase`).

| Covergroup | Content | Goal (merged regression) |
| --- | --- | --- |
| `cg_cycle` | every cycle after the first reset edge, reset cycles included, from the pins only (no framer state, no expected slot): `cp_done` the cycle a `done` pulse rises, and quiet cycles; illegal: `done` high in two consecutive cycles (MAS §5.4). `cp_reset`: cycles with reset low and high. `cp_done_reset`: a pulse and a quiet cycle, each with reset low and high (a reset asserted in the cycle a `done` is shown). Whether a `done` belongs to a valid frame is judged by the scoreboard and `a_done_after_valid_stop`, not here | 100%, 0 illegal hits |
| `cg_frame` | 256 data values sent; corner patterns × outcome; outcome; gap (0, 1, 2–5, 6–11, 12+: against the 12-cycle frame); previous outcome × gap and × outcome; START slot × outcome; done after each verdict (a valid frame delivered, an invalid one discarded; the two forbidden outcomes are verdict illegal bins behind the scoreboard and `a_done_after_valid_stop`); the frame started right after a stop error / both errors × its outcome (`cp_hazard_outcome`, 8) | 100% |
| `cg_ob` | `out_byte` on every non-done cycle where a MAS reading defines it (SRX-REQ-014/015, D2): the byte the last `done` carried (§7.1, `held_in_frame`), the line bits shifted so far (§4.2, `shreg_in_frame`), the rejected frame's bits after a rejected frame (§8.3, `rejected_bits`), and the delivered byte inside that window, which happens when the rejected frame repeats it (`held_in_rejected_window`); `other` (none of them) is a verdict illegal bin behind `SRX_SB_OUT_BYTE_VALUE`; and the shift-register reading at each count of line bits shifted, 1–8 (`cp_shreg_bits`). The frame monitor's counts equal the scoreboard's `held=`, `shreg=` and `rejected_window=` on every run | 100%, 0 illegal hits |
| `cg_out` | result side, occurrence only (the byte's correctness is the scoreboard's and `a_done_byte`'s): each `out_byte` bit seen at 0 and at 1 on a done cycle (`cp_bit0..7`; a stuck output bit leaves a hole), and the eight single-bit bytes (each output bit alone at 1, which locates a swapped bit). The 256 byte values are covered on the stimulus side (`cg_frame.cp_data`) | 100% |
| `cg_wait` | WAIT_STOP length (1, 2–3, 4–15, 16+) × cause (parity error, stop error, both); no `done` during the interval (`cp_done_in_wait`; `done_in_wait` is a verdict illegal bin behind the scoreboard and `a_done_after_valid_stop`) | 100% |
| `cg_reset` | phase hit (8); within DATA, the data-bit position (first, middle, last: `cp_data_pos`); within WAIT_STOP, the cause (parity error, stop error, both: `cp_wait_cause`); length (1, 2–3, 4+), line during reset (steady high, steady low, toggling), line at release; length × release line, phase × release line, phase × length, phase × line during reset (22 pairs; STOP high with a line held low, and STOP low with a line held high, cannot occur) | 100% |
| `cg_hazard` | a start bit right after a parity error / a stop error / both errors | 100% |
| `cg_state` | DUT FSM register (white-box, `srx_state_coverage`): each MAS §6.1 state (6); the parity checker's output at STOP, both values; illegal: encodings 6 and 7 | 100%, 0 illegal hits |
| `cg_arc` | each §6 arc the DUT took at an edge without reset: IDLE hold, IDLE→START, START→DATA, DATA hold, DATA→PARITY, PARITY→STOP, STOP→IDLE, STOP→WAIT_STOP, WAIT_STOP hold, WAIT_STOP→IDLE (10); illegal: any other arc (`undrawn`) | 100%, 0 illegal hits |
| `cg_reset_from` | the state the DUT was in at each reset edge (6) | 100% |
| `cg_stop_exit` | how the DUT left STOP (to IDLE, to WAIT_STOP), the parity checker's verdict in that cycle, and the two together (`cp_exit_verdict`: the three combinations MAS §6 allows; IDLE after a failed check, SRX-BUG-001's path, is a verdict illegal bin behind `a_stop_bad_parity` and the state scoreboard). Semantic table in `srx_state_coverage.svh` | 100% |
| `cg_dwell` | cycles in DATA when it is left (8: a whole byte; 1–7: cut by a reset) and in WAIT_STOP (1; 2 or more) | 100% |
| `cg_bc_data` | DUT `bit_count` in each DATA cycle (white-box, `srx_bitcount_coverage`): each count 0–7 × the line bit (`x_bc_line`: every data-bit position received as 0 and as 1); illegal: a count of 8–15 in DATA (`over_range`) | 100%, 0 illegal hits |
| `cg_bc_entry` | the count in the first DATA cycle (0) × first frame after reset or a later frame (`x_entry`); illegal: any other count (`stale`) | 100%, 0 illegal hits |
| `cg_bc_exit` | DATA left at count 7 × the last data bit (`x_exit`); illegal: an exit at another count (`off_guard`) or to a state other than PARITY (`not_parity`), without reset | 100%, 0 illegal hits |
| `cg_pck_event` | the parity checker each cycle (white-box, `srx_parity_ckr_coverage`): restarted, fed a 1, fed a 0 × its output before (`x_event_odd`) | 100% |
| `cg_pck_feed` | in DATA and PARITY each fed bit value × the checker output (`x_feed_odd`), the fed bit is the line (illegal `not_line`); outside them nothing is fed (illegal `leak`) | 100%, 0 illegal hits |
| `cg_pck_verdict` | the two §6 STOP decision inputs: checker output × stop bit (`x_verdict_stop`) | 100% |
| cover properties | every assertion antecedent (`c_*`, 52 over the nine checker modules) | all hit |

Bin edges are derived in the comments of the collector files (for example,
WAIT_STOP 16+ is longer than any 12-cycle frame, so it is a line break; reset
length 1 is the minimum synchronous reset). Every cross has a one-line intent
comment there.

Closure rule: a hole is closed with stimulus, or recorded here as unreachable with
the reason. Holes closed so far:
- the corner patterns with errors, and the first frame after a long gap (the directed prefix of `srx_parity_error_test`);
- reset phase × release line (the release-low half of `srx_reset_phase_seq`);
- reset phase × length (every phase at lengths 1, 2, 4), and STOP high or low × release line (the first reset cycle carries the frame's own bit, so a reset in STOP sees the stop bit's value).

No bin is excluded as unreachable. A WAIT_STOP longer than one cycle after a
parity error alone needs 0s right after the good stop bit (where the
supplied RTL shows SRX-BUG-001); waits depend only on the line, and
`cg_wait.x_len_cause` crosses every length with all three causes.

## Ambiguities and decisions

| ID | Question | Decision and reason |
| --- | --- | --- |
| D1 | Frame timing. The §17 waveforms show the first data bit right after a one-cycle start bit. The §6 FSM goes IDLE → START → DATA, and START does not look at the line. | No section is ruled normative here: that is the spec owner's call (FD-1, open, blocking sign-off). The §17 framing is the requirement as drawn, and the RTL fails it: `srx_spec_as_drawn_test` with `+srx_strict_frame` expects the labelled bytes and fails in every regression (SRX-DISC-002). The other tests frame their stimulus as the §6 FSM receives it (start bit, one START-cycle slot, value ignored and randomized, 8 data bits, parity, stop): a test-bench choice, the only framing this RTL can receive, so every other requirement can still be exercised. It does not make the §6 framing pass the §17 requirement. |
| D2 | What is `out_byte` outside `done`? §5.2 and the §17 waveforms (hatched outside done) leave it open; §7.1 says it is "latched when STOP bit is verified", and §8.3/§13.3 say failed data "is discarded". | Predicted on every non-done cycle where the MAS defines it, accepting either reading. (a) §7.1: `out_byte` holds the byte delivered with the last done. (b) §4/§4.2: the block diagram drives `out_byte` from the shift register, which "forms the 8-bit output byte" and is fed LSB first during DATA (§7.1); after k data bits of the current frame its top k bits are those bits. The MAS does not say whether the register is cleared at a start bit or at reset, so the other bits are not compared. After a rejected frame its data "is discarded" (§8.3: not delivered), and nothing in the MAS clears the register, so until the next start bit `out_byte` must be the delivered byte or that frame's 8 bits, and nothing else (`rejected_window=` counts these cycles; mutant M12, `out_byte` changing in WAIT_STOP, is caught there); after a reset, before any byte is delivered, nothing is defined until the next frame shifts. A value that fits neither reading is `SRX_SB_OUT_BYTE_VALUE`, an error in every run (mutant M10 shows it catches what the done compare cannot). The "held" reference is the byte the model predicted for the last done, never the DUT's own value. Both readings agree that nothing shifts or latches on a non-reset IDLE, PARITY or WAIT_STOP edge, or on a STOP edge that rejects the frame, so `a_out_byte_hold` asserts `$stable(out_byte)` there (it catches M10 too). At the STOP edge that verifies a frame, §7.1 latches the received byte and §4.2 leaves the register (which already holds it) unchanged, so `a_out_byte_stop` allows exactly those two values. A cycle is counted as checked only where a wrong value can fail (`out_byte_checked=`, split into `held=`, `shreg=` and `rejected_window=`): a model with no bits shifted defines nothing and matches nothing. Which reading is normative is characterized, not assumed: every run counts the cycles in which `out_byte` differs from the byte the reference model delivered with the last `done` (`out_byte_moves=`), and `+srx_strict_out_byte` turns each move into an error. On this RTL `out_byte` is the shift register, so it moves during every frame. Formal deviation FD-4. |
| D3 | `done` timing | Registered: high in the cycle after the stop bit is sampled (§17 waveform, §5.4). |
| D4 | Parity definition | Odd: data + parity carry an odd number of ones (§6.3 "across data and parity bit", §13.1). |
| D5 | §6.2 calls the shift register "left-shifting", but §2.1/§3.2/§4.1 require LSB first. | LSB first; it is stated three times and explicitly. Formal deviation FD-3 below. |
| D6 | A frame starting immediately after an invalid frame | Specified by §6 (WAIT_STOP holds while the line is low) and exercised: directed in `srx_invalid_b2b_test` and `srx_line_break_test`, and in random stimulus when `b2b_after_invalid` is drawn. After a bad-parity frame it exposes SRX-BUG-001. |
| D7 | SRX-BUG-001 (RTL vs the §6 STOP arc) | No waiver. The reference model, both scoreboards, the assertions and the coverage follow MAS §6 on every run; nothing recognizes the defect or adapts to it. The passing baseline is the reference-fixed RTL (`scripts/fix_rtl.py`: the supplied RTL plus the one-line fix in `bugs.md`); the supplied RTL runs every test and must fail exactly the nine tests with bad-parity frames, with `a_stop_bad_parity`, and pass the other four ("Known defect handling" above). The two failure views differ on purpose: `a_stop_bad_parity` and the state scoreboard see the STOP → IDLE transition itself, at every bad-parity frame with a good stop bit; the pin scoreboard sees only `done`/`out_byte`, so it fails when a start bit follows at once (`start_in_wait=`) and the supplied RTL receives a frame MAS §6 ignores. |
| D8 | Coverage framing | The framer follows MAS §6 from the line only, on every run. Coverage is closed on the reference-fixed RTL's runs; the supplied RTL's runs fail at SRX-BUG-001 and are not merged (`make cov-summary` merges `build/fixed`, `build/sweep`, `build/xinit`). |
| D9 | Latency. §5.4, §9.2 and §12.2 give 10 cycles (§5.4 adds them up as 1+8+1+1, which is 11 bits). The §6 FSM needs a START cycle and a registered `done`. | The requirement is the MAS figure: 10 cycles (SRX-REQ-012). It is checked as such in three tracked runs every regression and is **not met** (SRX-DISC-001, FD-2, open, blocking sign-off). The 12 cycles the RTL takes (the §6 FSM count: START cycle and registered `done`) are checked on every frame as a characterization only (`a_latency`), so any change in the RTL's latency is caught; 12 is not accepted as meeting the requirement. |
| D10 | Throughput. §12.1: "Processes 1 byte every 10 cycles". Under the §6 FSM a frame occupies 12 line cycles (start, START slot, 8 data, parity, stop). | The requirement is the MAS figure: one byte every 10 cycles (SRX-REQ-013), checked by the same tracked `+srx_strict_latency` runs, including back-to-back traffic, and **not met** (SRX-DISC-001, FD-5, open, blocking sign-off). The RTL's 12 cycles per frame are checked on every done as a characterization only (`a_done_spacing`, `done_period_min=`). |
| D11 | §6.1 lists "START: Validates start bit", but the §6 diagram leaves START on "next clock" with no condition. | The diagram is the behavioral definition (it has conditions on every other arc), so START does not look at the line (SRX-REQ-010); the START slot value is randomized and crossed with the outcome. Formal deviation FD-6. |
| D12 | §6.1 calls WAIT_STOP "Output stage"; the diagram has WAIT_STOP as "Wait until line goes high" after an invalid frame, with no output. | A name only: no behavior follows from it, and the diagram defines WAIT_STOP. Nothing is delivered from WAIT_STOP (no done, checked every cycle). |
| D13 | FSM state as an output. §8.1 and §14.1 make the FSM state observable, which reads as an output port; the RTL has no such port | The RTL's ports are the DUT boundary; the state is observed through `bind` on the internal `state` signal, so every transition is still checked (FSM assertions). A state output port is not verified; open question for the spec owner.  Open question raised with it: MAS §16.2 lists internal parity and stop error flags; the RTL has none, so they are checked only through `done` and the state |
| D14 | Parameters. §5.3: "No compile-time parameters used in current version, but extension-ready"; §15 lists `DATA_WIDTH` ("Default 8 bits") and `PARITY_TYPE` ("Currently hardcoded to odd"); §19 lists configurable parity and 9-bit frames as future work. The RTL has no parameters. | Read together as one statement: the current version is fixed at 8 data bits and odd parity, and `DATA_WIDTH`/`PARITY_TYPE` name the values, not ports or parameters to configure. Verified as fixed values (all 256 bytes, odd parity in every outcome); no configuration space to cover. To be confirmed by the spec owner with the other open questions. |

### Formal deviations (spec conflicts decided here)

The frame-timing questions (FD-1, FD-2, FD-5) and SRX-BUG-001 were sent to
MooresLab on 2026-12-08 through the benchmark feedback channel; no ruling is
recorded yet. Each conflict is therefore recorded as a formal deviation. Each record gives the decision, the evidence
that the environment follows it, and what would change if the owner ruled the
other way. Sign-off accepts them as deviations, not as resolved.

| ID | Conflict | Decision | Evidence | If ruled the other way |
| --- | --- | --- | --- | --- |
| FD-1 (D1) | §17 waveform framing vs the §6 FSM | requirement: §17 as drawn, **not met** (SRX-DISC-002); stimulus framing of the other tests: §6 FSM (test-bench choice) | `srx_spec_as_drawn_test` drives the waveforms as drawn. The DUT matches the §6 model on every cycle and receives `a5 a5 b1` for the labels `4b 62 / 4b` (checked in every regression: `SRX_D1_CHANGED` fails the test if the bytes differ). The §17 reading is also a pass/fail data expectation: with `+srx_strict_frame` the same test expects the labelled bytes `4b 62 4b` and fails with `SRX_D1_STRICT`, a tracked expected failure in every regression (seed 1004); the same switch makes the reference model take the first data bit right after the start bit (no START state, `srx_ref_model.strict_frame`), so both scoreboards also judge the run against the §17 framing. | If the owner rules the §6 framing normative, §17 is redrawn with the START slot, SRX-DISC-002 closes and `+srx_strict_frame` is dropped; the other tests already frame that way. If §17 stands, the RTL must drop the START slot, and the model's START step and `srx_frame.to_bits` lose the slot cycle. |
| FD-2 (D9) | "10 cycles" (§5.4, §9.2, §12.2) vs the §6 FSM (12) | requirement: 10 cycles, **not met** (SRX-DISC-001); 12 tracked as characterization | `a_latency` passes on every frame of every test; `latency_ok` equals `done` in every `SRX_SVA_COVER` line | If the owner amends the MAS to 12 (the §6 count), SRX-REQ-012 becomes met: `a_latency` already checks 12 on every frame, and the strict runs are dropped. If 10 stands, the RTL must be fixed (no START slot, `done` from STOP); the default of `LATENCY` in `tb/src/srx_timing_sva.sv` becomes `LATENCY_MAS` (10), which `+srx_strict_latency` already selects for the scoreboard and every timing assertion together (`a_latency`, `a_stop_timing`, `a_done_spacing`'s frame period and `srx_reset_sva.sv`'s lower bound). |
| FD-3 (D5) | §6.2 "left-shifting" vs LSB first (§2.1, §3.2, §4.1) | LSB first | `srx_all_bytes_test` (all 256 values) and `a_done_byte`; mutant M1 (MSB first) is caught | If MSB first is normative, the RTL is wrong on every non-palindromic byte; the model and tracker shift direction flip. |
| FD-4 (D2) | §7.1 "out_byte latched when STOP bit is verified" vs §4/§4.2 (shift register drives `out_byte`) and §5.2/§17 (don't-care outside done) | either reading accepted on every cycle (`SRX_SB_OUT_BYTE_VALUE` otherwise) | `out_byte_moves=` in every run's scoreboard line (non-zero on this RTL: `out_byte` shifts during every frame) | If §7.1 is normative, the RTL deviates on every frame: a new RTL bug, shown by any test with `+srx_strict_out_byte` (`SRX_SB_OUT_BYTE`); that check becomes part of the regression. |
| FD-5 (D10) | §12.1 "1 byte every 10 cycles" vs the §6 FSM (12) | requirement: 10 cycles per byte, **not met** (SRX-DISC-001); 12 tracked as characterization | `a_done_spacing` on every done; `done_period_min=` ≥ 150 in `srx_back_to_back_test` | If the owner amends §12.1 to 12, SRX-REQ-013 becomes met (`a_done_spacing` already checks it). If 10 stands, the RTL is 2 cycles per byte too slow and must be fixed; `FRAME_CYCLES` in `tb/src/srx_timing_sva.sv` becomes 10 (`+srx_strict_latency` already selects it). |
| FD-6 (D11) | §6.1 "START: Validates start bit" vs the §6 diagram (START → DATA on "next clock") | START does not examine the line | `cg_frame.x_slot_outcome` (both slot values in every outcome), `a_start_to_data` on every frame; the §6.1 reading runs in every regression as a tracked expected failure (`srx_all_bytes_test` seed 1003 `+srx_strict_start`: `SRX_SB_MISMATCH`) | If START must re-check the line, a start bit seen only for one cycle (START slot high) is a false start that must return to IDLE: a new RTL bug for every frame with the slot high; the model's START step and `a_start_to_data` change. |

Why each reading was chosen. One tie-break rule, applied in order to every
deviation: (1) where the §6 diagram has an explicit arc or condition for the
behavior, it decides, because it is the only cycle-level definition; (2) where
§6 says nothing about the behavior, the normative text sections decide, and a
statement repeated in several of them outranks a single implementation note;
(3) where explicit statements elsewhere contradict the §6 count (§5.4, §9.2,
§12.1, §12.2, §17), the plan does not pick a winner: the statement stays a
requirement, checked in every regression by tracked runs that fail on this
RTL, and the requirement is reported as not met until the spec owner rules.
- FD-1, FD-2, FD-5 (rule 3): four sections state 10 cycles and §17 draws the
  first data bit right after the start bit, while the §6 diagram (the only
  cycle-level definition) gives 12 and a START slot. §5.4 also lists
  1 + 8 + 1 + 1 = 11 bit periods while stating 10. The plan keeps the MAS
  figures as the requirements (SRX-REQ-012/013 not met, SRX-DISC-001/002,
  blocking sign-off) and checks the RTL's 12 cycles on every frame as a
  characterization, so the result of either ruling is already measured.
- FD-3 (rule 2): §6 has no arc for bit order; LSB first is stated in three
  normative sections (§2.1, §3.2, §4.1), while "left-shifting" (§6.2) is an
  implementation note.
- FD-4: no choice is forced: both readings are accepted on every cycle.
- FD-6: the §6 arc START → DATA "next clock" is explicit and unconditional; §6.1
  is a one-line summary of each state.
- SRX-BUG-001 (D7): the same rule, against the RTL. The §6 STOP arc to WAIT_STOP on
  "odd_parity == 0" is explicit, and §8.3, §13.3 and §17 describe only the byte.
  The RTL's other edge is reported as a discrepancy, not adopted as the reading.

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
`build/supplied` must pass every test, and `BUG_TESTS` in `scripts/regress.sh`
becomes empty (each listed test that passes on the supplied RTL fails the
regression until it is removed from the list, so the change cannot go
unnoticed). `scripts/fix_rtl.py` then reports that its edit does not apply
and is retired.

## Stimulus, timing and completion

- Clock 10 ns. From time 0 the driver holds `reset` high and the line high, so no pin is undriven before the first edge. It then applies `in`/`reset` 1 ns after the rising edge; it fetches the next item at the falling edge, so back-to-back items keep their exact timing, and drives the line high in any cycle with no item, keeping `reset` as it was (low between frames; high right after a reset cycle, so a stalled sequence never ends a reset early, warned as `SRX_DRV_IDLE_FILL`). It reports those cycles (`idle_cycles_no_item=`). The monitor samples every pin with `#1step`: in a cycle item, `in`/`reset` are the inputs the edge clocks in and `done`/`out_byte` are the registered results of the previous edge, an intended one-cycle offset every consumer accounts for. One line bit per cycle (§2.1).
- Seeds: the gating regression uses the fixed seeds 1, 7, 42, so every result in `results/` is reproducible. Every evidence run also runs all regression tests on five fresh seeds derived from the UTC date (`make sweep`, `results/seed_sweep.txt`), so each day explores new random choices. A failing sweep seed is reproduced with `make run TEST=<test> SEED=<seed>`, and added to the gating seeds once its cause is fixed or recorded.
- Each frame descriptor (`srx_frame`) randomizes the data and the START-slot value. Bad parity, the missing-stop length (1–6 cycles, or 7–64 for 5% of the missing stops), and the idle gap are drawn by `srx_frames_seq` from its knobs, in one place. The gap is 1–8 cycles, or 9–40 cycles for 5% of the gaps. Sequence knobs are `rand` with `c_ranges`. Weighted choices use `$urandom_range` (the tool ignores `dist`).
- Seeds: `+verilator+seed+N`, printed in every log with the test's requirement list (`SRX_TEST ... reqs=`).
- End of test: see "Test list". A 20 ms timeout guards against hangs.

## Sign-off criteria

Verification of this block is complete when all of the following hold, each shown
by captured output in `docs/results/` (`make evidence`):

| # | Criterion | Evidence | Status |
| --- | --- | --- | --- |
| 1 | Every requirement SRX-REQ-001..018 has at least one checker and one test; the requirement table, the test table and the tests' `reqs()` agree | this plan, `plan_check.txt` | met |
| 2 | Regression (48 runs, every outcome as expected): on the reference-fixed RTL, 7 tests × seeds 1, 7, 42 and the 6 seed-invariant tests × seed 1 = 27 runs pass, each with its minimum frames and target events; every assertion antecedent hit; all of them pass on the reference-fixed RTL, and on the supplied RTL the 4 tests without bad-parity frames pass and the 9 with them fail with `a_stop_bad_parity` (SRX-BUG-001); the tracked SRX-BUG-001 reproduction fails on the supplied RTL with both signatures and passes on the fixed one, the tracked strict-`out_byte` run fails with `SRX_SB_OUT_BYTE` (FD-4), the three tracked strict-latency runs fail with `SRX_SB_LATENCY` (FD-2/FD-5), and the tracked strict-START run fails with `SRX_SB_MISMATCH` (FD-6), and the tracked strict-§17-frames run fails with `SRX_D1_STRICT` (FD-1) | `regression.txt`, `runs.txt` | met: 32 pass (27 regression runs and the SRX-BUG-001 reproduction on the fixed RTL; 4 on the supplied RTL), 16 expected failures (10 SRX-BUG-001 on the supplied RTL, each meeting the expected-failure contract; FD-1, FD-2/FD-5 ×3, FD-4, FD-6) |
| 2a | Seed sweep: the same tests on five fresh seeds pass | `seed_sweep.txt` | met |
| 3 | Merged coverage 100% on every covergroup, 0 illegal-bin hits, 52/52 cover properties | `coverage.txt` | met |
| 4 | Every RTL/MAS discrepancy reproduced by a test that fails with its signature, and reported | `known_bugs.txt`, `regression.txt`, `bugs.md` | met (SRX-BUG-001; SRX-DISC-001/002 as tracked expected failures) |
| 5 | Checker efficacy: each mutant of the reference-fixed RTL caught by its intended checker; the stimulus-contract fault caught | `checkers.txt` | met (21/21 mutants by the intended checker; stimulus-contract fault 1/1) |
| 6 | Every ambiguity has a decision; every spec conflict is a recorded formal deviation | this plan (D1–D13, FD-1..6) | **open, blocks sign-off**: FD-1..6 await the spec owner's disposition; the readings of FD-1/FD-2/FD-4/FD-5/FD-6 the RTL does not follow run as tracked expected failures in every regression |
| 7 | Open discrepancies with the MAS are reported, not hidden: the RTL misses the stated 10-cycle latency and throughput by 2 cycles (SRX-DISC-001, FD-2/FD-5) and does not receive the §17 waveforms as drawn (SRX-DISC-002, FD-1); both run as tracked checks in every regression | `bugs.md`, `regression.txt` (`srx_smoke_test` seed 1002, `srx_back_to_back_test` seed 1005 and `srx_random_test` seed 1006 XFAIL, `srx_spec_as_drawn_test` seed 1004 XFAIL, `SRX_D1`) | **open, blocks sign-off**: the MAS 10-cycle figures (SRX-REQ-012/013) and the §17 framing are not met; the observed 12 cycles are characterized, not signed off as passing |
| 8 | X/Z checks: X/Z on `in`, and the X checks of the monitors and assertions (`SRX_DP_MON_X`, `SRX_STATE_MON_X`, `a_outputs_known`, `a_env_inputs_known`, the `$isunknown` term of `srx_fsm_sva`) | Known gaps; `xinit.txt` covers uninitialized state instead | **waived (tool limitation)**: Verilator is 2-state, so none of these can fire here. The checks are written and compile standalone (`make sva-standalone`); the waiver closes when they are run once on a 4-state simulator |

A failing criterion blocks sign-off; nothing is waived silently. **Sign-off
status: not ready.** The environment criteria (1–5) are met, but the block is
not: SRX-REQ-007 fails on the supplied RTL (SRX-BUG-001), SRX-REQ-012 and
SRX-REQ-013 fail against the MAS figure of 10 cycles and the §17 framing fails
as drawn (SRX-DISC-001/002, criterion 7). Each is reported with a reproduction
and stays open, blocking sign-off, until the RTL is fixed or the spec owner
rules the MAS wrong; none is signed off as passing.

## Known gaps

- Two-state simulation: X on `in` is not modeled (Verilator is 2-state, so `$isunknown`
  checks would be vacuous). Uninitialized state is covered instead: `make xinit` builds
  with `--x-assign unique --x-initial unique` and runs `srx_smoke_test`, `srx_reset_test`
  and `srx_random_test` on seeds 1, 7, 42, 1001, 2002 with `+verilator+rand+reset+2`, so
  every register and every X the RTL assigns starts at a random value: all pass, so the
  synchronous reset sets all state (SRX-REQ-009). An RTL copy whose reset leaves `state`
  alone fails the same flow with `a_reset`; the zero-initialized default build cannot
  notice it, since IDLE is 0 (`xinit.txt`).
- `out_byte` between `done` pulses is checked against both MAS readings; which one is normative waits for the spec owner (FD-4). Bits the MAS leaves open (before the first data bit of a frame, and after a reset until a byte is delivered) are not compared (D2).
- FD-1..FD-6 are decided here, pending the specification owner.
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
