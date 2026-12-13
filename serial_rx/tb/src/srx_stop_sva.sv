`timescale 1ns/1ps
// FSM checker for serial_dp, part 2: the frame verdict at the stop bit and
// the WAIT_STOP error state (MAS §6 diagram, §6.3, §8.3). Bound into the DUT
// at the end of this file (no RTL edits). The parity verdict comes from
// srx_frame_tracker (the `in` pin), never from the DUT's parity block.
//
// Reset style: no `disable iff`; every antecedent samples `!reset` (reset is
// synchronous, MAS §10.2).
//
// Known defect SRX-BUG-001 (docs/bugs.md): with +waive_SRX_BUG_001, exactly
// the defect signature of a_stop_bad_parity (state IDLE, done low) is a
// counted warning (SRX_WAIVED_BUG_001, sva_waived_bug001=); any other wrong
// outcome is still an error.
//
// Each property comment gives: the requirement and spec source, what a
// failure means, and the antecedent cover (c_*) that proves it was exercised.
module srx_stop_sva #(
  parameter logic [2:0] RTL_IDLE = 3'd0, RTL_START = 3'd1, RTL_DATA = 3'd2,
                        RTL_PARITY = 3'd3, RTL_STOP = 3'd4, RTL_WAIT_STOP = 3'd5
) (
  input wire       clk,
  input wire       reset,
  input wire       in,
  input wire       done,
  input wire [2:0] state
);
  `include "srx_sva_report.svh"

  // Tracker outputs (srx_frame_tracker); each checker uses only some of them.
  /* verilator lint_off UNUSEDSIGNAL */
  logic st_idle, st_start, st_data, st_parity, st_stop, st_wait, st_legal, seen_reset, tb_par;
  logic [3:0] tb_nbits;
  logic [7:0] tb_shreg;
  /* verilator lint_on UNUSEDSIGNAL */
  srx_frame_tracker #(.RTL_IDLE(RTL_IDLE), .RTL_START(RTL_START), .RTL_DATA(RTL_DATA),
                      .RTL_PARITY(RTL_PARITY), .RTL_STOP(RTL_STOP), .RTL_WAIT_STOP(RTL_WAIT_STOP))
    u_trk (.*);

  bit waive_bug001;
  initial waive_bug001 = $test$plusargs("waive_SRX_BUG_001");

  // a_stop_valid. SRX-REQ-004/005 (MAS §6): a valid frame returns to IDLE with done.
  // Fails if: a valid frame is dropped (no done) or does not return to IDLE.
  // Cover: c_stop_valid.
  a_stop_valid: assert property (@(posedge clk)
      !reset && st_stop && in && tb_par |=> st_idle && done)
    else sva_fail($sformatf("%m: valid frame: now state=%0d done=%0b", $sampled(state), $sampled(done)));

  // a_stop_missing. SRX-REQ-006 (MAS §6, §8.3): a missing stop bit enters
  // WAIT_STOP without done, whatever the parity.
  // Fails if: a frame with stop bit 0 is accepted or leaves the error path.
  // Cover: c_stop_missing (both parities: c_stop_missing_bad_parity).
  a_stop_missing: assert property (@(posedge clk)
      !reset && st_stop && !in |=> st_wait && !done)
    else sva_fail($sformatf("%m: stop bit 0: now state=%0d done=%0b", $sampled(state), $sampled(done)));

  // a_stop_bad_parity. SRX-REQ-007 (MAS §6: STOP -> WAIT_STOP on
  // "odd_parity == 0"): a bad-parity frame with a good stop bit also enters
  // WAIT_STOP, without done.
  // Fails if: the frame goes anywhere else, or raises done.
  // Cover: c_bad_parity.
  // Known defect SRX-BUG-001: the RTL goes to IDLE without done (waivable,
  // see the header).
  int unsigned n_waived_bug001;
  a_stop_bad_parity: assert property (@(posedge clk)
      !reset && st_stop && in && !tb_par |=> st_wait && !done)
    else begin
      if (waive_bug001 && $sampled(st_idle) && !$sampled(done)) begin
        n_waived_bug001++;
        sva_waived($sformatf("%m: bad-parity frame went to IDLE, not WAIT_STOP (SRX-BUG-001 signature, waived)"));
      end else
        sva_fail($sformatf("%m: bad-parity frame went to state=%0d done=%0b, not WAIT_STOP%s",
                           $sampled(state), $sampled(done),
                           ($sampled(st_idle) && !$sampled(done)) ? " (SRX-BUG-001)" : ""));
    end

  // a_wait_exit. SRX-REQ-006/011 (MAS §6): WAIT_STOP exits as soon as the line is high ...
  // Fails if: the receiver stays stuck after the line recovers.
  // Cover: c_wait_exit.
  a_wait_exit: assert property (@(posedge clk) !reset && st_wait && in |=> st_idle)
    else sva_fail($sformatf("%m: WAIT_STOP did not exit on a high line (now state=%0d)", $sampled(state)));

  // a_wait_hold. ... and holds while it is low, however long (line break).
  // Fails if: WAIT_STOP is left while the line is still low (a break taken
  // as a start bit).
  // Cover: c_wait_hold (lengths: cg_wait.cp_len, up to 16+ cycles).
  a_wait_hold: assert property (@(posedge clk) !reset && st_wait && !in |=> st_wait)
    else sva_fail($sformatf("%m: WAIT_STOP left while the line is low (now state=%0d)", $sampled(state)));

  // a_wait_no_done. SRX-REQ-006/007 (MAS §8.3: an invalid frame's data is
  // discarded): no done while the receiver waits for the line after an
  // invalid frame, nor in the cycle it leaves WAIT_STOP.
  // Fails if: a rejected frame (or a fragment of the line break) is
  // delivered late.
  // Cover: c_wait_exit, c_wait_hold.
  a_wait_no_done: assert property (@(posedge clk) !reset && st_wait |=> !done)
    else sva_fail($sformatf("%m: done=1 out of WAIT_STOP (now state=%0d)", $sampled(state)));

  // ------------------------------------------------- antecedent coverage
  // Cover action blocks are not executed by this tool (toolchain.md rule 7);
  // the same conditions are counted and printed in this module's
  // SRX_SVA_COVER line.
  c_stop_valid:              cover property (@(posedge clk) !reset && st_stop && in && tb_par);
  c_stop_missing:            cover property (@(posedge clk) !reset && st_stop && !in);
  c_stop_missing_bad_parity: cover property (@(posedge clk) !reset && st_stop && !in && !tb_par);
  c_bad_parity:              cover property (@(posedge clk) !reset && st_stop && in && !tb_par);
  c_wait_exit:               cover property (@(posedge clk) !reset && st_wait && in);
  c_wait_hold:               cover property (@(posedge clk) !reset && st_wait && !in);

  int unsigned n_stop_valid, n_stop_missing, n_stop_missing_bad, n_bad_parity, n_wait_exit, n_wait_hold;
  always @(posedge clk) begin
    if (!reset) begin
      if (st_stop && in && tb_par)    n_stop_valid       <= n_stop_valid + 1;
      if (st_stop && !in)             n_stop_missing     <= n_stop_missing + 1;
      if (st_stop && !in && !tb_par)  n_stop_missing_bad <= n_stop_missing_bad + 1;
      if (st_stop && in && !tb_par)   n_bad_parity       <= n_bad_parity + 1;
      if (st_wait && in)              n_wait_exit        <= n_wait_exit + 1;
      if (st_wait && !in)             n_wait_hold        <= n_wait_hold + 1;
    end
  end
  final $display("SRX_SVA_COVER [srx_stop_sva] verdict_valid=%0d stop_missing=%0d stop_missing_bad_parity=%0d bad_parity=%0d wait_exit=%0d wait_hold=%0d sva_waived_bug001=%0d",
                 n_stop_valid, n_stop_missing, n_stop_missing_bad, n_bad_parity, n_wait_exit, n_wait_hold, n_waived_bug001);
endmodule

bind serial_dp srx_stop_sva #(
  .RTL_IDLE(IDLE), .RTL_START(START), .RTL_DATA(DATA),
  .RTL_PARITY(PARITY), .RTL_STOP(STOP), .RTL_WAIT_STOP(WAIT_STOP)
) u_stop_sva (.*);
