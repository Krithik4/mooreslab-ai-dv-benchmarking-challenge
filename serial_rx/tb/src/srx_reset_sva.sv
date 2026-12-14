`timescale 1ns/1ps
// Reset checker for serial_dp: synchronous reset to IDLE with done low from
// any state and line value, and no frame delivered across a reset (MAS
// §10.2, §10.3). Bound into the DUT at the end of this file (no RTL edits).
//
// Each property comment gives: the requirement and spec source, what a
// failure means, and the antecedent cover (c_*) that proves it was exercised.
module srx_reset_sva #(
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

  // A frame needs the start bit in IDLE plus 11 more edges before done is
  // visible (testplan D1, D9), so after a reset edge done stays low for at
  // least LATENCY cycles. LATENCY follows the same selection as
  // srx_timing_sva: the §6-FSM 12 by default, the MAS §5.4/§9.2 literal 10
  // with +srx_strict_latency (FD-2), so both modules check one reading.
  localparam int LATENCY_FSM = 12;
  localparam int LATENCY_MAS = 10;
  int unsigned LATENCY = LATENCY_FSM;
  initial if ($test$plusargs("srx_strict_latency")) LATENCY = LATENCY_MAS;
  int unsigned since_reset = 32'hFFFF;  // cycles since the last reset edge (saturating)
  always_ff @(posedge clk)
    since_reset <= reset ? 1 : (since_reset == 32'hFFFF ? since_reset : since_reset + 1);

  // a_reset. SRX-REQ-009 (MAS §10.2/§10.3): synchronous reset to IDLE, done
  // low, whatever the phase and the line value.
  // Fails if: any state survives a reset edge, or done is high after it.
  // Cover: c_reset, and one c_reset_in_* per state (phases also in
  // cg_reset.cp_phase).
  a_reset: assert property (@(posedge clk) reset |=> st_idle && !done)
    else sva_fail($sformatf("%m: after reset state=%0d done=%0b", $sampled(state), $sampled(done)));

  // a_reset_drops_frame. SRX-REQ-009 (MAS §10.2: reset returns the FSM to
  // IDLE, so a frame cut by reset is lost) with D1/D9: the first done after
  // a reset edge needs a whole new frame, at least LATENCY + 1 cycles after
  // that edge.
  // Fails if: a frame interrupted by reset is still delivered, or a done
  // appears too soon after reset to belong to a complete frame.
  // Cover: c_reset_in_frame, c_done_after_reset_min (a frame started in the
  // first cycle after reset).
  a_reset_drops_frame: assert property (@(posedge clk) seen_reset && done |-> since_reset > LATENCY)
    else sva_fail($sformatf("%m: done %0d cycles after a reset edge (a whole frame needs %0d)",
                            $sampled(since_reset), LATENCY + 1));

  // a_reset_hold. MAS §10.3: while reset stays high the receiver stays in
  // IDLE whatever the line does (a start bit during reset is ignored).
  // Fails if: a low line during a held reset starts a frame. From the first
  // reset edge on (seen_reset): before it $past(reset) is a power-up value.
  // Cover: c_reset_held_line_low.
  a_reset_hold: assert property (@(posedge clk) seen_reset && reset && $past(reset) |-> st_idle && !done)
    else sva_fail($sformatf("%m: reset held: state=%0d done=%0b", $sampled(state), $sampled(done)));

  // ------------------------------------------------- antecedent coverage
  // Cover action blocks are not executed by this tool (toolchain.md rule 7);
  // the same conditions are counted and printed in this module's
  // SRX_SVA_COVER line.
  c_reset:                cover property (@(posedge clk) reset);
  c_reset_in_frame:       cover property (@(posedge clk) reset && !st_idle);
  c_reset_in_data:        cover property (@(posedge clk) reset && st_data);
  c_reset_in_wait:        cover property (@(posedge clk) reset && st_wait);
  c_reset_held_line_low:  cover property (@(posedge clk) seen_reset && reset && $past(reset) && !in);
  c_done_after_reset_min: cover property (@(posedge clk) seen_reset && done && since_reset == LATENCY + 1);

  int unsigned n_reset, n_reset_in_frame, n_reset_in_data, n_reset_in_wait, n_reset_held_low, n_done_after_reset_min;
  bit prev_reset;
  always @(posedge clk) begin
    prev_reset <= reset;
    if (reset) begin
      n_reset <= n_reset + 1;
      if (!st_idle) n_reset_in_frame <= n_reset_in_frame + 1;
      if (st_data)  n_reset_in_data  <= n_reset_in_data + 1;
      if (st_wait)  n_reset_in_wait  <= n_reset_in_wait + 1;
      if (seen_reset && prev_reset && !in) n_reset_held_low <= n_reset_held_low + 1;
    end
    if (seen_reset && done && since_reset == LATENCY + 1) n_done_after_reset_min <= n_done_after_reset_min + 1;
  end
  final $display("SRX_SVA_COVER [srx_reset_sva] reset=%0d reset_in_frame=%0d reset_in_data=%0d reset_in_wait=%0d reset_held_line_low=%0d done_after_reset_min=%0d",
                 n_reset, n_reset_in_frame, n_reset_in_data, n_reset_in_wait, n_reset_held_low, n_done_after_reset_min);
endmodule

bind serial_dp srx_reset_sva #(
  .RTL_IDLE(IDLE), .RTL_START(START), .RTL_DATA(DATA),
  .RTL_PARITY(PARITY), .RTL_STOP(STOP), .RTL_WAIT_STOP(WAIT_STOP)
) u_reset_sva (.*);
