`timescale 1ns/1ps
// FSM checker for serial_dp, part 1: the legal state set and the frame path
// IDLE -> START -> DATA x8 -> PARITY -> STOP of the MAS §6 diagram, edge by
// edge. The STOP and WAIT_STOP exits are srx_stop_sva; reset is
// srx_reset_sva. Bound into the DUT at the end of this file (no RTL edits).
//
// Reset style: no `disable iff`. Every transition property samples `!reset`
// in its antecedent; reset is synchronous (MAS §10.2), so a transition
// decided at an edge with reset low is never undone by a reset at the next
// edge.
//
// Each property comment gives: the requirement and spec source, what a
// failure means, and the antecedent cover (c_*) that proves it was exercised.
module srx_fsm_sva #(
  parameter logic [2:0] RTL_IDLE = 3'd0, RTL_START = 3'd1, RTL_DATA = 3'd2,
                        RTL_PARITY = 3'd3, RTL_STOP = 3'd4, RTL_WAIT_STOP = 3'd5
) (
  input wire       clk,
  input wire       reset,
  input wire       in,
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

  // a_state_legal. MAS §6.1: only the six listed states are ever entered.
  // Checked from the first reset edge on (seen_reset), also during reset.
  // Fails if: the state register holds an unused encoding (6 or 7), or an
  // unknown value, once the receiver has been reset. The $isunknown term
  // only acts on a 4-state simulator; under 2-state Verilator an X cannot
  // occur, and only the encoding check can fire.
  // Cover: c_state_checked, plus one c_* below per legal state.
  a_state_legal: assert property (@(posedge clk) seen_reset |-> st_legal)
    else sva_fail($sformatf("%m: state=%0d after the first reset", $sampled(state)));

  // a_idle_to_start. SRX-REQ-001 (MAS §4.4, §6): a low line in IDLE is a start bit.
  // Fails if: a start bit is missed.
  // Cover: c_idle_start.
  a_idle_to_start: assert property (@(posedge clk) !reset && st_idle && !in |=> st_start)
    else sva_fail($sformatf("%m: start bit not detected (now state=%0d)", $sampled(state)));

  // a_idle_hold. SRX-REQ-001: a high line keeps IDLE.
  // Fails if: IDLE is left without a start bit (false start).
  // Cover: c_idle_hold.
  a_idle_hold: assert property (@(posedge clk) !reset && st_idle && in |=> st_idle)
    else sva_fail($sformatf("%m: left IDLE without a start bit (now state=%0d)", $sampled(state)));

  // a_start_to_data. SRX-REQ-002/010 (MAS §6, "next clock"): START lasts one
  // cycle whatever the line value (under DEC-1 that value is D0, which the
  // datapath takes; the FSM path does not depend on it).
  // Fails if: START lasts longer, or the line value in START changes the path.
  // Cover: c_start_line_low, c_start_line_high (both line values).
  a_start_to_data: assert property (@(posedge clk) !reset && st_start |=> st_data)
    else sva_fail($sformatf("%m: START not followed by DATA (now state=%0d)", $sampled(state)));

  // a_data_continue. SRX-REQ-002 (MAS §5.4, §6.1): DATA lasts exactly eight cycles ...
  // Fails if: DATA ends before the eighth bit.
  // Cover: c_data_continue.
  a_data_continue: assert property (@(posedge clk)
      !reset && st_data && tb_nbits < 4'd7 |=> st_data)
    else sva_fail($sformatf("%m: DATA left after %0d bits (now state=%0d)", $past(tb_nbits) + 1, $sampled(state)));

  // a_data_to_parity. ... then PARITY.
  // Fails if: DATA runs past eight bits or skips PARITY.
  // Cover: c_data_last.
  a_data_to_parity: assert property (@(posedge clk)
      !reset && st_data && tb_nbits == 4'd7 |=> st_parity)
    else sva_fail($sformatf("%m: no PARITY after 8 data bits (now state=%0d)", $sampled(state)));

  // a_parity_to_stop. SRX-REQ-002: PARITY lasts one cycle, then STOP.
  // Fails if: PARITY lasts longer or skips STOP.
  // Cover: c_parity.
  a_parity_to_stop: assert property (@(posedge clk) !reset && st_parity |=> st_stop)
    else sva_fail($sformatf("%m: PARITY not followed by STOP (now state=%0d)", $sampled(state)));

  // a_frame_entry. MAS §6 diagram: START is entered only from IDLE on a
  // start bit, and DATA only from START or DATA. Written on the destination
  // side, so it also catches an illegal jump that no source-side property
  // above names (for example WAIT_STOP -> START).
  // Fails if: a frame begins without a start bit sampled in IDLE, or DATA is
  // entered from anywhere but START or DATA.
  // Cover: c_start_line_low, c_start_line_high, c_data_continue, c_data_last.
  a_frame_entry: assert property (@(posedge clk)
      seen_reset && !reset && (st_start || st_data) |-> $past(!reset) && (st_start ? $past(st_idle && !in) : $past(st_start || st_data)))
    else sva_fail($sformatf("%m: entered state=%0d from state=%0d (line %0b, reset %0b)",
                            $sampled(state), $past(state), $past(in), $past(reset)));

  // ------------------------------------------------- antecedent coverage
  // Cover action blocks are not executed by this tool (toolchain.md rule 7);
  // the same conditions are counted and printed in this module's
  // SRX_SVA_COVER line.
  c_state_checked:   cover property (@(posedge clk) seen_reset);
  c_idle_start:      cover property (@(posedge clk) !reset && st_idle && !in);
  c_idle_hold:       cover property (@(posedge clk) !reset && st_idle && in);
  c_start_line_low:  cover property (@(posedge clk) !reset && st_start && !in);
  c_start_line_high: cover property (@(posedge clk) !reset && st_start && in);
  c_data_continue:   cover property (@(posedge clk) !reset && st_data && tb_nbits < 4'd7);
  c_data_last:       cover property (@(posedge clk) !reset && st_data && tb_nbits == 4'd7);
  c_parity:          cover property (@(posedge clk) !reset && st_parity);

  int unsigned n_state_checked, n_idle_start, n_idle_hold, n_start_low, n_start_high,
               n_data_continue, n_data_last, n_parity;
  always @(posedge clk) begin
    if (seen_reset) n_state_checked <= n_state_checked + 1;
    if (!reset) begin
      if (st_idle && !in)                n_idle_start    <= n_idle_start + 1;
      if (st_idle && in)                 n_idle_hold     <= n_idle_hold + 1;
      if (st_start && !in)               n_start_low     <= n_start_low + 1;
      if (st_start && in)                n_start_high    <= n_start_high + 1;
      if (st_data && tb_nbits < 4'd7)    n_data_continue <= n_data_continue + 1;
      if (st_data && tb_nbits == 4'd7)   n_data_last     <= n_data_last + 1;
      if (st_parity)                     n_parity        <= n_parity + 1;
    end
  end
  final $display("SRX_SVA_COVER [srx_fsm_sva] state_checked=%0d idle_start=%0d idle_hold=%0d start_line_low=%0d start_line_high=%0d data_continue=%0d data_last=%0d parity=%0d",
                 n_state_checked, n_idle_start, n_idle_hold, n_start_low, n_start_high,
                 n_data_continue, n_data_last, n_parity);
endmodule

bind serial_dp srx_fsm_sva #(
  .RTL_IDLE(IDLE), .RTL_START(START), .RTL_DATA(DATA),
  .RTL_PARITY(PARITY), .RTL_STOP(STOP), .RTL_WAIT_STOP(WAIT_STOP)
) u_fsm_sva (.*);
