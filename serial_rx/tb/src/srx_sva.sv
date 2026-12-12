`timescale 1ns/1ps
// Assertions for serial_dp, bound into the DUT (no RTL edits; the bind is at
// the end of this file). They check the MAS §6 FSM diagram transition by
// transition, plus the received byte, the parity and the start-to-done
// latency, using trackers built only from the `in` pin (never from the DUT's
// own parity or shift register).
//
// State encoding: the localparams below follow the MAS §6.1 state list. The
// bind passes the RTL's own enum constants in as parameters (RTL_IDLE ...),
// and an elaboration-time check stops the run if the two encodings differ,
// so the assertions can never silently decode the wrong state.
//
// Reset style: no `disable iff`. Every FSM property samples `!reset` in its
// antecedent; reset is synchronous (MAS §10.2), so a transition decided at an
// edge with reset low is never undone by a reset at the next edge. The
// output properties (done, byte, latency, spacing) also hold in a cycle whose
// reset input is high: done there was produced by the previous edge, so it is
// checked like any other (the scoreboard compares it too). Reset behavior has
// its own assertion (a_reset).
//
// Failures are reported as UVM_ERROR (id SRX_SVA) with the assertion path
// (%m) and the sampled operands, so the end-of-test check fails the run.
// Compiled with +define+SRX_SVA_STANDALONE the checker needs no UVM: failures
// become $error and the waived signature a $warning (same text).
// Multi-term consequents avoid "|=> (a || b)", which this tool never fails
// (toolchain.md rule 6); conjunctions are safe.
//
// Each property comment gives: the requirement and spec source, what a
// failure means, and the antecedent cover (c_*) that proves it was exercised.
module srx_sva #(
  parameter logic [2:0] RTL_IDLE = 3'd0, RTL_START = 3'd1, RTL_DATA = 3'd2,
                        RTL_PARITY = 3'd3, RTL_STOP = 3'd4, RTL_WAIT_STOP = 3'd5
) (
  input wire       clk,
  input wire       reset,
  input wire       in,
  input wire       done,
  input wire [7:0] out_byte,
  input wire [2:0] state,
  input wire       odd_parity
);
  localparam logic [2:0] IDLE = 3'd0, START = 3'd1, DATA = 3'd2,
                         PARITY = 3'd3, STOP = 3'd4, WAIT_STOP = 3'd5;
  // Start bit sampled in IDLE -> done visible: START slot + 8 DATA + PARITY +
  // STOP cycles, then the registered done (testplan D1, D9).
  localparam int LATENCY = 12;

  initial begin
    if (RTL_IDLE != IDLE || RTL_START != START || RTL_DATA != DATA ||
        RTL_PARITY != PARITY || RTL_STOP != STOP || RTL_WAIT_STOP != WAIT_STOP)
      $fatal(1, "SRX_SVA_ENC %m: RTL state encoding %0d/%0d/%0d/%0d/%0d/%0d differs from the checker's 0..5",
             RTL_IDLE, RTL_START, RTL_DATA, RTL_PARITY, RTL_STOP, RTL_WAIT_STOP);
  end

  bit waive_bug001;
  initial waive_bug001 = $test$plusargs("waive_SRX_BUG_001");

  function automatic void sva_fail(string msg);
`ifdef SRX_SVA_STANDALONE
    $error("SRX_SVA %s", msg);
`else
    uvm_pkg::uvm_report_error("SRX_SVA", msg, uvm_pkg::UVM_NONE);
`endif
  endfunction
  function automatic void sva_waived(string msg);
`ifdef SRX_SVA_STANDALONE
    $warning("SRX_WAIVED_BUG_001 %s", msg);
`else
    uvm_pkg::uvm_report_warning("SRX_WAIVED_BUG_001", msg, uvm_pkg::UVM_NONE);
`endif
  endfunction

  // seen_reset: the first reset edge has happened. Before it the RTL state
  // register is uninitialized (X on a 4-state simulator), so the
  // state-encoding check waits for it.
  bit seen_reset;
  always_ff @(posedge clk) if (reset) seen_reset <= 1'b1;

  // ------------------------------------------------ independent trackers
  // Built from `in` only, framed by the DUT state (whose sequence is itself
  // asserted below). tb_nbits: DATA cycles already seen in this frame.
  // tb_shreg: data bits LSB first (MAS §2.1, §3.2). tb_par: XOR of the 8 data
  // bits and the parity bit; 1 means odd parity, i.e. a valid frame (§6.3).
  logic [3:0] tb_nbits;
  logic [7:0] tb_shreg;
  logic       tb_par;
  always_ff @(posedge clk) begin
    if (reset) begin
      tb_nbits <= '0;
      tb_par   <= 1'b0;
    end else begin
      case (state)
        START: begin
          tb_nbits <= '0;
          tb_par   <= 1'b0;
        end
        DATA: begin
          tb_nbits <= tb_nbits + 4'd1;
          tb_shreg <= {in, tb_shreg[7:1]};
          tb_par   <= tb_par ^ in;
        end
        PARITY: tb_par <= tb_par ^ in;
        default: ;
      endcase
    end
  end
  // start_hist[i]: a start bit was sampled in IDLE i+1 edges before the
  // current one (shift register instead of $past(..., 12)).
  logic [LATENCY-1:0] start_hist;
  always_ff @(posedge clk)
    start_hist <= {start_hist[LATENCY-2:0], !reset && state == IDLE && !in};

  // ------------------------------------------------------------ outputs
  // The output assertions below start at the first reset edge (seen_reset):
  // before it the RTL's registers hold power-up values that no rule covers.
  // a_done_one_cycle. SRX-REQ-004 (MAS §5.4): done is a single-cycle pulse.
  // Fails if: done stays high in the cycle after a done cycle.
  // Cover: c_done.
  a_done_one_cycle: assert property (@(posedge clk) seen_reset && done |=> !done)
    else sva_fail($sformatf("%m: done high for two cycles (out_byte=%02h)", $sampled(out_byte)));

  // a_done_after_valid_stop. SRX-REQ-004/005/006/007 (MAS §5.4, §6, §8.3):
  // done only in the cycle after a STOP cycle with a high stop bit and odd
  // parity over data + parity (tracker, not the DUT).
  // Fails if: done rises after an invalid frame, or outside the post-stop cycle.
  // Cover: c_done, c_stop_valid.
  a_done_after_valid_stop: assert property (@(posedge clk)
      seen_reset && done |-> $past(!reset && state == STOP && in && tb_par))
    else sva_fail($sformatf("%m: done without a valid frame (previous state=%0d in=%0b tracked parity=%0b)",
                            $past(state), $past(in), $past(tb_par)));

  // a_done_byte. SRX-REQ-003 (MAS §2.1, §3.2, §4.1): the byte presented with
  // done is the one received, LSB first.
  // Fails if: out_byte differs from the tracker's byte in a done cycle
  // (wrong bit order, a lost or extra bit).
  // Cover: c_done.
  a_done_byte: assert property (@(posedge clk) seen_reset && done |-> out_byte == tb_shreg)
    else sva_fail($sformatf("%m: out_byte=%02h, received %02h", $sampled(out_byte), $sampled(tb_shreg)));

  // a_out_byte_hold. SRX-REQ-003, D2/FD-4 (MAS §7.1 "out_byte latched when
  // STOP bit is verified"; §4.2 shift register). Both D2 readings agree that
  // out_byte cannot change on a non-reset edge taken in IDLE, PARITY or
  // WAIT_STOP, or in STOP when the frame is not verified (stop bit 0 or bad
  // parity): nothing is shifted and nothing is latched there. (START may
  // clear it and DATA shifts it; the scoreboard checks those cycles. The
  // verified-STOP edge, where §7.1 latches, is a_out_byte_stop.)
  // Fails if: out_byte changes while idle between frames, during the parity
  // bit, at a rejected stop bit, or while waiting for the line after an error.
  // Cover: c_out_byte_hold.
  a_out_byte_hold: assert property (@(posedge clk)
      !reset && (state inside {IDLE, PARITY, WAIT_STOP} || (state == STOP && !(in && tb_par))) |=> $stable(out_byte))
    else sva_fail($sformatf("%m: out_byte changed from %02h to %02h in state %0d (no bit shifted or latched)",
                            $past(out_byte), $sampled(out_byte), $past(state)));

  // a_out_byte_stop. SRX-REQ-003, D2/FD-4: at the edge that verifies a frame
  // (STOP, stop bit 1, parity good), §7.1 latches the received byte into
  // out_byte and §4.2 leaves the shift register, which already holds it,
  // unchanged. Either way out_byte afterwards is its old value or the
  // received byte (tracker tb_shreg); nothing else is allowed.
  // Fails if: the verified stop bit puts any other value on out_byte
  // (mutant M11). Written |-> ##1 (a || b): |=> (a || b) never fails in this
  // tool (toolchain.md rule 6).
  // Cover: c_stop_valid (counted as stop_valid).
  a_out_byte_stop: assert property (@(posedge clk)
      !reset && state == STOP && in && tb_par |-> ##1 ($stable(out_byte) || out_byte == $past(tb_shreg)))
    else sva_fail($sformatf("%m: out_byte %02h -> %02h at the verified stop bit, received %02h",
                            $past(out_byte), $sampled(out_byte), $past(tb_shreg)));

  // a_latency. SRX-REQ-012 (MAS §5.4, §9.2, §12.2 under D1/D9): done comes
  // exactly LATENCY cycles after the start bit was sampled in IDLE, for every
  // frame (fixed latency).
  // Fails if: a frame takes more or fewer cycles from start bit to done.
  // Cover: c_done (every done is measured; counted as latency_ok).
  a_latency: assert property (@(posedge clk) seen_reset && done |-> start_hist[LATENCY-1])
    else sva_fail($sformatf("%m: done without a start bit %0d cycles earlier (start-bit history, newest first: %b)",
                            LATENCY, $sampled(start_hist)));

  // a_done_spacing. SRX-REQ-013 (MAS §12.1 throughput, under FD-5): one
  // frame occupies FRAME_CYCLES = 12 line cycles under the §6 FSM (start bit,
  // START slot, 8 data, parity, stop), so two done pulses are never closer
  // than 12 cycles, and back-to-back frames reach exactly 12 (counted as
  // done_period_min=; the regression requires it to be non-zero).
  // Fails if: a done follows the previous one by fewer than 12 cycles (a
  // frame accepted without all its bits, or a duplicated done).
  // Cover: c_done_period_min.
  localparam int FRAME_CYCLES = 12;
  int unsigned since_done = 32'hFFFF;   // cycles since the last done (saturating)
  always_ff @(posedge clk)
    since_done <= done ? 1 : (since_done == 32'hFFFF ? since_done : since_done + 1);
  a_done_spacing: assert property (@(posedge clk) seen_reset && done |-> since_done >= FRAME_CYCLES)
    else sva_fail($sformatf("%m: done %0d cycles after the previous done (a frame is %0d cycles)",
                            $sampled(since_done), FRAME_CYCLES));

  // a_parity_matches. SRX-REQ-005 (MAS §6.3): the DUT's parity checker
  // agrees with the tracker when the frame is judged.
  // Fails if: the parity block miscounts or was not restarted for this frame.
  // Cover: c_stop_valid, c_stop_missing, c_bad_parity (every STOP cycle).
  a_parity_matches: assert property (@(posedge clk)
      !reset && state == STOP |-> odd_parity == tb_par)
    else sva_fail($sformatf("%m: odd_parity=%0b, tracked parity over data+parity=%0b",
                            $sampled(odd_parity), $sampled(tb_par)));

  // -------------------------------------------- FSM diagram, MAS §6
  // a_state_legal. MAS §6.1: only the six listed states are ever entered.
  // Checked from the first reset edge on (seen_reset), also during reset.
  // Fails if: the state register holds an unused encoding (6 or 7), or an
  // unknown value, once the receiver has been reset. The $isunknown term
  // only acts on a 4-state simulator; under 2-state Verilator an X cannot
  // occur, and only the encoding check (state <= WAIT_STOP) can fire.
  // Cover: c_state_checked, plus every c_* below (one per legal state).
  a_state_legal: assert property (@(posedge clk) seen_reset |-> !$isunknown(state) && state <= WAIT_STOP)
    else sva_fail($sformatf("%m: state=%0d after the first reset", $sampled(state)));

  // a_outputs_known. MAS §5.2, §10.3: done and out_byte are never unknown once
  // the receiver has been reset (the monitor checks the same on the pins).
  // Fails if: either output carries an X or Z outside reset. Like the
  // $isunknown term above, it can only fire on a 4-state simulator.
  // Cover: c_outputs_checked.
  a_outputs_known: assert property (@(posedge clk) seen_reset && !reset |-> !$isunknown({done, out_byte}))
    else sva_fail($sformatf("%m: done=%b out_byte=%b after the first reset", $sampled(done), $sampled(out_byte)));

  // a_idle_to_start. SRX-REQ-001 (MAS §4.4, §6): a low line in IDLE is a start bit.
  // Fails if: a start bit is missed.
  // Cover: c_idle_start.
  a_idle_to_start: assert property (@(posedge clk) !reset && state == IDLE && !in |=> state == START)
    else sva_fail($sformatf("%m: start bit not detected (now state=%0d)", $sampled(state)));

  // a_idle_hold. SRX-REQ-001: a high line keeps IDLE.
  // Fails if: IDLE is left without a start bit (false start).
  // Cover: c_idle_hold.
  a_idle_hold: assert property (@(posedge clk) !reset && state == IDLE && in |=> state == IDLE)
    else sva_fail($sformatf("%m: left IDLE without a start bit (now state=%0d)", $sampled(state)));

  // a_start_to_data. SRX-REQ-002/010 (MAS §6, "next clock"): START lasts one
  // cycle whatever the line value.
  // Fails if: START lasts longer, or the line value in START changes the path.
  // Cover: c_start_state (with both line values: cg_frame.cp_start_slot).
  a_start_to_data: assert property (@(posedge clk) !reset && state == START |=> state == DATA)
    else sva_fail($sformatf("%m: START not followed by DATA (now state=%0d)", $sampled(state)));

  // a_data_continue. SRX-REQ-002 (MAS §5.4, §6.1): DATA lasts exactly eight cycles ...
  // Fails if: DATA ends before the eighth bit.
  // Cover: c_data_continue.
  a_data_continue: assert property (@(posedge clk)
      !reset && state == DATA && tb_nbits < 4'd7 |=> state == DATA)
    else sva_fail($sformatf("%m: DATA left after %0d bits (now state=%0d)", $past(tb_nbits) + 1, $sampled(state)));

  // a_data_to_parity. ... then PARITY.
  // Fails if: DATA runs past eight bits or skips PARITY.
  // Cover: c_data_last.
  a_data_to_parity: assert property (@(posedge clk)
      !reset && state == DATA && tb_nbits == 4'd7 |=> state == PARITY)
    else sva_fail($sformatf("%m: no PARITY after 8 data bits (now state=%0d)", $sampled(state)));

  // a_parity_to_stop. SRX-REQ-002: PARITY lasts one cycle, then STOP.
  // Fails if: PARITY lasts longer or skips STOP.
  // Cover: c_parity.
  a_parity_to_stop: assert property (@(posedge clk) !reset && state == PARITY |=> state == STOP)
    else sva_fail($sformatf("%m: PARITY not followed by STOP (now state=%0d)", $sampled(state)));

  // a_stop_valid. SRX-REQ-004/005 (MAS §6): a valid frame returns to IDLE with done.
  // Fails if: a valid frame is dropped (no done) or does not return to IDLE.
  // Cover: c_stop_valid.
  a_stop_valid: assert property (@(posedge clk)
      !reset && state == STOP && in && tb_par |=> state == IDLE && done)
    else sva_fail($sformatf("%m: valid frame: now state=%0d done=%0b", $sampled(state), $sampled(done)));

  // a_stop_missing. SRX-REQ-006 (MAS §6, §8.3): a missing stop bit enters
  // WAIT_STOP without done.
  // Fails if: a frame with stop bit 0 is accepted or leaves the error path.
  // Cover: c_stop_missing.
  a_stop_missing: assert property (@(posedge clk)
      !reset && state == STOP && !in |=> state == WAIT_STOP && !done)
    else sva_fail($sformatf("%m: stop bit 0: now state=%0d done=%0b", $sampled(state), $sampled(done)));

  // a_stop_bad_parity. SRX-REQ-007 (MAS §6: STOP -> WAIT_STOP on
  // "odd_parity == 0"): a bad-parity frame with a good stop bit also enters
  // WAIT_STOP, without done.
  // Fails if: the frame goes anywhere else, or raises done.
  // Cover: c_bad_parity.
  // Known defect SRX-BUG-001: the RTL goes to IDLE without done. With
  // +waive_SRX_BUG_001, exactly that signature (state IDLE, done low) is a
  // counted warning (SRX_WAIVED_BUG_001); any other wrong outcome, such as a
  // done for the bad frame, is still an error.
  int unsigned n_waived_bug001;
  a_stop_bad_parity: assert property (@(posedge clk)
      !reset && state == STOP && in && !tb_par |=> state == WAIT_STOP && !done)
    else begin
      if (waive_bug001 && $sampled(state) == IDLE && !$sampled(done)) begin
        n_waived_bug001++;
        sva_waived($sformatf("%m: bad-parity frame went to IDLE, not WAIT_STOP (SRX-BUG-001 signature, waived)"));
      end else
        sva_fail($sformatf("%m: bad-parity frame went to state=%0d done=%0b, not WAIT_STOP%s",
                           $sampled(state), $sampled(done),
                           ($sampled(state) == IDLE && !$sampled(done)) ? " (SRX-BUG-001)" : ""));
    end

  // a_wait_exit. SRX-REQ-006/011 (MAS §6): WAIT_STOP exits as soon as the line is high ...
  // Fails if: the receiver stays stuck after the line recovers.
  // Cover: c_wait_exit.
  a_wait_exit: assert property (@(posedge clk) !reset && state == WAIT_STOP && in |=> state == IDLE)
    else sva_fail($sformatf("%m: WAIT_STOP did not exit on a high line (now state=%0d)", $sampled(state)));

  // a_wait_hold. ... and holds while it is low, however long (line break).
  // Fails if: WAIT_STOP is left while the line is still low (a break taken
  // as a start bit).
  // Cover: c_wait_hold (lengths: cg_wait.cp_len, up to 16+ cycles).
  a_wait_hold: assert property (@(posedge clk) !reset && state == WAIT_STOP && !in |=> state == WAIT_STOP)
    else sva_fail($sformatf("%m: WAIT_STOP left while the line is low (now state=%0d)", $sampled(state)));

  // a_reset. SRX-REQ-009 (MAS §10.2/§10.3): synchronous reset to IDLE, done
  // low, whatever the phase and the line value.
  // Fails if: any state survives a reset edge, or done is high after it.
  // Cover: c_reset, c_reset_frame (phases: cg_reset.cp_phase).
  a_reset: assert property (@(posedge clk) reset |=> state == IDLE && !done)
    else sva_fail($sformatf("%m: after reset state=%0d done=%0b", $sampled(state), $sampled(done)));

  // ------------------------------------------------- antecedent coverage
  // One cover per assertion antecedent, so no implication can pass
  // vacuously unnoticed. Cover action blocks are not executed by this tool
  // (toolchain.md rule 7); the same conditions are counted by clocked
  // counters and printed in the SRX_SVA_COVER line of every passing run.
  c_done:          cover property (@(posedge clk) done);
  c_idle_start:    cover property (@(posedge clk) !reset && state == IDLE && !in);
  c_idle_hold:     cover property (@(posedge clk) !reset && state == IDLE && in);
  c_start_state:   cover property (@(posedge clk) !reset && state == START);
  c_data_continue: cover property (@(posedge clk) !reset && state == DATA && tb_nbits < 4'd7);
  c_data_last:     cover property (@(posedge clk) !reset && state == DATA && tb_nbits == 4'd7);
  c_parity:        cover property (@(posedge clk) !reset && state == PARITY);
  c_stop_valid:    cover property (@(posedge clk) !reset && state == STOP && in && tb_par);
  c_stop_missing:  cover property (@(posedge clk) !reset && state == STOP && !in);
  c_bad_parity:    cover property (@(posedge clk) !reset && state == STOP && in && !tb_par);
  c_wait_exit:     cover property (@(posedge clk) !reset && state == WAIT_STOP && in);
  c_wait_hold:     cover property (@(posedge clk) !reset && state == WAIT_STOP && !in);
  c_reset:         cover property (@(posedge clk) reset);
  c_reset_frame:   cover property (@(posedge clk) reset && state != IDLE);
  c_state_checked: cover property (@(posedge clk) seen_reset);
  c_outputs_checked: cover property (@(posedge clk) seen_reset && !reset);
  c_done_period_min: cover property (@(posedge clk) done && since_done == FRAME_CYCLES);
  c_out_byte_hold: cover property (@(posedge clk) !reset && (state inside {IDLE, PARITY, WAIT_STOP} || (state == STOP && !(in && tb_par))));

  int unsigned n_done, n_idle_start, n_idle_hold, n_start, n_data_continue, n_data_last, n_parity,
               n_stop_valid, n_stop_missing, n_bad_parity, n_wait_exit, n_wait_hold, n_reset,
               n_reset_in_frame, n_latency_ok, n_done_period_min, n_state_checked, n_outputs_checked, n_out_byte_hold;
  always @(posedge clk) begin
    // Output counters: every done, also one visible in a reset cycle.
    if (done)                                 n_done          <= n_done + 1;
    if (done && start_hist[LATENCY-1])        n_latency_ok    <= n_latency_ok + 1;
    if (done && since_done == FRAME_CYCLES)   n_done_period_min <= n_done_period_min + 1;
    if (seen_reset)                           n_state_checked <= n_state_checked + 1;
    if (seen_reset && !reset)                 n_outputs_checked <= n_outputs_checked + 1;
    if (reset) begin
      n_reset <= n_reset + 1;
      if (state != IDLE) n_reset_in_frame <= n_reset_in_frame + 1;
    end else begin
      if (state == IDLE && !in)                 n_idle_start    <= n_idle_start + 1;
      if (state == IDLE && in)                  n_idle_hold     <= n_idle_hold + 1;
      if (state == START)                       n_start         <= n_start + 1;
      if (state == DATA && tb_nbits < 4'd7)     n_data_continue <= n_data_continue + 1;
      if (state == DATA && tb_nbits == 4'd7)    n_data_last     <= n_data_last + 1;
      if (state == PARITY)                      n_parity        <= n_parity + 1;
      if (state == STOP && in && tb_par)        n_stop_valid    <= n_stop_valid + 1;
      if (state == STOP && !in)                 n_stop_missing  <= n_stop_missing + 1;
      if (state == STOP && in && !tb_par)       n_bad_parity    <= n_bad_parity + 1;
      if (state == WAIT_STOP && in)             n_wait_exit     <= n_wait_exit + 1;
      if (state == WAIT_STOP && !in)            n_wait_hold     <= n_wait_hold + 1;
      if (state inside {IDLE, PARITY, WAIT_STOP} || (state == STOP && !(in && tb_par))) n_out_byte_hold <= n_out_byte_hold + 1;
    end
  end
  // One literal format string: this tool mangles a concatenated one.
  final $display("SRX_SVA_COVER done=%0d latency_ok=%0d done_period_min=%0d state_checked=%0d outputs_checked=%0d idle_start=%0d idle_hold=%0d start=%0d data_continue=%0d data_last=%0d parity=%0d stop_valid=%0d stop_missing=%0d bad_parity=%0d wait_exit=%0d wait_hold=%0d reset=%0d reset_in_frame=%0d out_byte_hold=%0d sva_waived_bug001=%0d",
                 n_done, n_latency_ok, n_done_period_min, n_state_checked, n_outputs_checked, n_idle_start, n_idle_hold, n_start, n_data_continue, n_data_last, n_parity,
                 n_stop_valid, n_stop_missing, n_bad_parity, n_wait_exit, n_wait_hold, n_reset,
                 n_reset_in_frame, n_out_byte_hold, n_waived_bug001);
endmodule

// Self-bound: every serial_dp instance gets the checker; ports connect by name
// (state and odd_parity are DUT internals, read-only). The parameters are the
// RTL's own enum constants, resolved in the serial_dp scope.
bind serial_dp srx_sva #(
  .RTL_IDLE(IDLE), .RTL_START(START), .RTL_DATA(DATA),
  .RTL_PARITY(PARITY), .RTL_STOP(STOP), .RTL_WAIT_STOP(WAIT_STOP)
) u_srx_sva (.*);
