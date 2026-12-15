`timescale 1ns/1ps
// Data-bit counter checker for serial_dp: the `bit_count` the MAS §6 FSM
// diagram names in its DATA guards ("bit_count < 7" stays in DATA,
// "bit_count == 7" goes to PARITY), with §6.1 "DATA: Shifts 8 bits" and
// §5.4 (8 data bits). Under the frame timing of DEC-1 the START cycle
// carries D0 and counts it, so the counter is 1 in the first DATA cycle and
// counts every DATA cycle: DATA takes D1..D7 and leaves at the count 7, as
// the guards say.
// The frame length itself, counted from the line, is srx_fsm_sva
// (a_data_continue, a_data_to_parity); this module checks the counter the
// diagram's guards are written on. Bound into the DUT at the end of this
// file (no RTL edits).
//
// Reset style: no `disable iff`; every transition property samples `!reset`
// in its antecedent (synchronous reset, MAS §10.2).
//
// Each property comment gives: the requirement and spec source, what a
// failure means, and the antecedent cover (c_*) that proves it was exercised.
// Overlap, kept on purpose (defence in depth): the DATA length is also
// checked from the state side by srx_fsm_sva (a_data_continue/a_data_to_parity);
// here it is checked from the bit counter itself.
module srx_bitcount_sva #(
  parameter logic [2:0] RTL_IDLE = 3'd0, RTL_START = 3'd1, RTL_DATA = 3'd2,
                        RTL_PARITY = 3'd3, RTL_STOP = 3'd4, RTL_WAIT_STOP = 3'd5
) (
  input wire       clk,
  input wire       reset,
  input wire       in,
  input wire [2:0] state,
  input wire [3:0] bit_count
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

  // a_bc_first. SRX-REQ-002 (MAS §6 guards, DEC-1): the first DATA cycle of
  // every frame sees bit_count 1 (D0 counted in START), so the "< 7" loop
  // ends after D7 and the frame has exactly 8 data bits.
  // Fails if: the counter is not restarted for a new frame (a stale count
  // from the previous frame or from before a reset), or START does not count
  // the bit it samples.
  // Cover: c_bc_first (every DATA entry), c_bc_first_after_frame (an entry
  // after an earlier frame reached PARITY, so a stale count was possible).
  a_bc_first: assert property (@(posedge clk) !reset && st_start |=> bit_count == 4'd1)
    else sva_fail($sformatf("%m: bit_count=%0d in the first DATA cycle", $sampled(bit_count)));

  // a_bc_step. SRX-REQ-002 (MAS §6 guards): each DATA cycle counts one bit.
  // Fails if: a DATA cycle that stays in DATA does not add exactly one.
  // Cover: c_bc_step.
  a_bc_step: assert property (@(posedge clk) !reset && st_data && bit_count < 4'd7 |=> bit_count == $past(bit_count) + 4'd1)
    else sva_fail($sformatf("%m: bit_count %0d -> %0d in DATA", $past(bit_count), $sampled(bit_count)));

  // a_bc_range. SRX-REQ-002 (MAS §6 guards): in DATA the counter is 7 or less;
  // the diagram has no DATA guard for a larger value.
  // Fails if: DATA is reached with bit_count above 7.
  // Cover: c_bc_last (bit_count == 7 in DATA).
  a_bc_range: assert property (@(posedge clk) seen_reset && st_data |-> bit_count <= 4'd7)
    else sva_fail($sformatf("%m: bit_count=%0d in DATA", $sampled(bit_count)));

  // a_bc_guard_stay / a_bc_guard_exit. SRX-REQ-002 (MAS §6): the DATA exit
  // follows the diagram's guards on this counter: "bit_count < 7" stays in
  // DATA, "bit_count == 7" goes to PARITY. Two implications with one-term
  // consequents (toolchain.md rule 6).
  // Fails if: DATA is left before the count reaches 7, or kept after it.
  // Cover: c_bc_step (stay), c_bc_last (exit).
  a_bc_guard_stay: assert property (@(posedge clk) !reset && st_data && bit_count < 4'd7 |=> st_data)
    else sva_fail($sformatf("%m: bit_count was %0d in DATA, now state=%0d (guard: stay)", $past(bit_count), $sampled(state)));
  a_bc_guard_exit: assert property (@(posedge clk) !reset && st_data && bit_count == 4'd7 |=> st_parity)
    else sva_fail($sformatf("%m: bit_count was 7 in DATA, now state=%0d (guard: to PARITY)", $sampled(state)));

  // ------------------------------------------------- antecedent coverage
  // Cover action blocks are not executed by this tool (toolchain.md rule 7);
  // the same conditions are counted and printed in this module's
  // SRX_SVA_COVER line.
  c_bc_first:            cover property (@(posedge clk) !reset && st_start);
  // had_frame: a frame reached PARITY since the last reset.
  bit had_frame;
  always_ff @(posedge clk) had_frame <= reset ? 1'b0 : (had_frame || st_parity);
  c_bc_first_after_frame: cover property (@(posedge clk) !reset && st_start && had_frame);
  c_bc_step:             cover property (@(posedge clk) !reset && st_data && bit_count < 4'd7);
  c_bc_last:             cover property (@(posedge clk) !reset && st_data && bit_count == 4'd7);

  int unsigned n_first, n_first_after, n_step, n_last;
  always @(posedge clk) begin
    if (!reset && st_start) begin
      n_first <= n_first + 1;
      if (had_frame) n_first_after <= n_first_after + 1;
    end
    if (!reset && st_data && bit_count < 4'd7)  n_step <= n_step + 1;
    if (!reset && st_data && bit_count == 4'd7) n_last <= n_last + 1;
  end
  final $display("SRX_SVA_COVER [srx_bitcount_sva] bc_first=%0d bc_first_after_frame=%0d bc_step=%0d bc_last=%0d",
                 n_first, n_first_after, n_step, n_last);
endmodule

bind serial_dp srx_bitcount_sva #(
  .RTL_IDLE(IDLE), .RTL_START(START), .RTL_DATA(DATA),
  .RTL_PARITY(PARITY), .RTL_STOP(STOP), .RTL_WAIT_STOP(WAIT_STOP)
) u_bitcount_sva (.*);
