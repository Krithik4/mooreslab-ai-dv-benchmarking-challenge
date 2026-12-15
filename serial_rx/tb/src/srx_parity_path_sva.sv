`timescale 1ns/1ps
// Parity path checker for serial_dp: what the FSM feeds the parity checker
// and when it restarts it. MAS §6.3: the checker "verifies odd parity across
// data and parity bit"; §7.1: "FSM routes bits to shift register during DATA
// state", "Parity bit enters checker in PARITY state"; §4.2 block diagram:
// the FSM drives "Reset parity" and reads back "Parity result". So the
// checker sees the line exactly in DATA and PARITY (the start and stop bits
// stay out), it starts every frame from 0, and it is not reset while the
// frame's bits are entering it, and at STOP its verdict is the parity of
// the frame's data and parity bits (a_parity_matches). The checker's own
// counting is srx_parity_sva.
// Bound into the DUT at the end of this file (no RTL edits).
//
// Reset style: no `disable iff`; checks start at the first reset edge
// (seen_reset) and transition properties sample `!reset` in the antecedent.
//
// Each property comment gives: the requirement and spec source, what a
// failure means, and the antecedent cover (c_*) that proves it was exercised.
module srx_parity_path_sva #(
  parameter logic [2:0] RTL_IDLE = 3'd0, RTL_START = 3'd1, RTL_DATA = 3'd2,
                        RTL_PARITY = 3'd3, RTL_STOP = 3'd4, RTL_WAIT_STOP = 3'd5
) (
  input wire       clk,
  input wire       reset,
  input wire       in,
  input wire [2:0] state,
  input wire       parity_in,
  input wire       parity_reset,
  input wire       odd_parity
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

  // The cycles that carry a data bit: START (D0, DEC-1) and DATA; under
  // +srx_rtl_frame (alternative-reading runs) DATA only.
  bit rtl_frame;
  initial rtl_frame = $test$plusargs("srx_rtl_frame");
  wire data_cyc = st_data || (st_start && !rtl_frame);
  // Last cycle before a frame's first data bit: the IDLE cycle that samples
  // the start bit (DEC-1), or the START slot (+srx_rtl_frame).
  wire pre_data = !reset && (rtl_frame ? st_start : (st_idle && !in));

  // a_pp_feed. SRX-REQ-005 (MAS §6.3 "across data and parity bit", §7.1):
  // in every data-bit cycle and in PARITY the checker's input is the line.
  // Fails if: a data or parity bit does not reach the checker (or reaches
  // it changed), D0 in START included.
  // Cover: c_pp_feed_data_one, c_pp_feed_parity_one (a 1 fed in each state).
  a_pp_feed: assert property (@(posedge clk) seen_reset && (data_cyc || st_parity) |-> parity_in == in)
    else sva_fail($sformatf("%m: state=%0d in=%0b but parity_in=%0b", $sampled(state), $sampled(in), $sampled(parity_in)));

  // a_pp_gate. SRX-REQ-005 (MAS §6.3, §7.1): outside the data-bit cycles
  // and PARITY the checker gets nothing, so the start bit, the stop bit and
  // idle line levels never enter the count.
  // Fails if: the checker input is 1 in IDLE, STOP or WAIT_STOP.
  // Cover: c_pp_gate_stop_one (a high stop bit kept out), c_pp_gate_idle_one
  // (a high idle line kept out).
  a_pp_gate: assert property (@(posedge clk) seen_reset && !(data_cyc || st_parity) |-> !parity_in)
    else sva_fail($sformatf("%m: parity_in=1 in state=%0d", $sampled(state)));

  // a_pp_fresh. SRX-REQ-005 (MAS §6.3 per frame, §4.2 "Reset parity"):
  // every frame's count starts from 0: in the cycle that carries D0 the
  // checker output is 0, whatever the previous frame left in it.
  // Fails if: the checker is not restarted for a frame, so the previous
  // frame's parity leaks into this one's verdict.
  // Cover: c_pp_fresh_from_one (a frame whose start-bit cycle still shows
  // the previous frame's odd = 1: a frame right after a valid one).
  a_pp_fresh: assert property (@(posedge clk) pre_data |=> !odd_parity)
    else sva_fail($sformatf("%m: odd_parity=1 in the first data-bit cycle (state=%0d; one cycle earlier parity_reset=%0b, odd_parity=%0b)",
                            $sampled(state), $past(parity_reset), $past(odd_parity)));

  // a_pp_no_reset_midframe. SRX-REQ-005 (MAS §6.3): the checker is not
  // reset while the frame's bits enter it (data-bit cycles, PARITY), which
  // would drop the bits counted so far.
  // Fails if: "Reset parity" is active in a data-bit or PARITY cycle.
  // Cover: c_pp_feed_data_one, c_pp_feed_parity_one.
  a_pp_no_reset_midframe: assert property (@(posedge clk) seen_reset && (data_cyc || st_parity) |-> !parity_reset)
    else sva_fail($sformatf("%m: parity_reset=1 in state=%0d", $sampled(state)));

  // a_parity_matches. SRX-REQ-005 (MAS §6.3): the DUT's parity checker
  // agrees with the tracker when the frame is judged.
  // Fails if: the parity block miscounts or was not restarted for this frame.
  // Cover: c_parity_odd and c_parity_even (both verdicts judged).
  a_parity_matches: assert property (@(posedge clk)
      !reset && st_stop |-> odd_parity == tb_par)
    else sva_fail($sformatf("%m: odd_parity=%0b, tracked parity over data+parity=%0b",
                            $sampled(odd_parity), $sampled(tb_par)));

  // ------------------------------------------------- antecedent coverage
  // Cover action blocks are not executed by this tool (toolchain.md rule 7);
  // the same conditions are counted and printed in this module's
  // SRX_SVA_COVER line.
  c_pp_feed_data_one:   cover property (@(posedge clk) seen_reset && data_cyc && in);
  c_pp_feed_parity_one: cover property (@(posedge clk) seen_reset && st_parity && in);
  c_pp_gate_stop_one:   cover property (@(posedge clk) seen_reset && st_stop && in);
  c_pp_gate_idle_one:   cover property (@(posedge clk) seen_reset && st_idle && in);
  c_pp_fresh_from_one:  cover property (@(posedge clk) pre_data && odd_parity);
  c_parity_odd:         cover property (@(posedge clk) !reset && st_stop && tb_par);
  c_parity_even:        cover property (@(posedge clk) !reset && st_stop && !tb_par);

  int unsigned n_feed_data, n_feed_par, n_gate_stop, n_gate_idle, n_fresh_one, n_parity_odd, n_parity_even;
  always @(posedge clk) if (seen_reset) begin
    if (data_cyc && in)  n_feed_data <= n_feed_data + 1;
    if (st_parity && in) n_feed_par  <= n_feed_par + 1;
    if (st_stop && in)   n_gate_stop <= n_gate_stop + 1;
    if (st_idle && in)   n_gate_idle <= n_gate_idle + 1;
    if (pre_data && odd_parity) n_fresh_one <= n_fresh_one + 1;
    if (!reset && st_stop &&  tb_par) n_parity_odd  <= n_parity_odd + 1;
    if (!reset && st_stop && !tb_par) n_parity_even <= n_parity_even + 1;
  end
  final $display("SRX_SVA_COVER [srx_parity_path_sva] pp_feed_data_one=%0d pp_feed_parity_one=%0d pp_gate_stop_one=%0d pp_gate_idle_one=%0d pp_fresh_from_one=%0d parity_odd=%0d parity_even=%0d",
                 n_feed_data, n_feed_par, n_gate_stop, n_gate_idle, n_fresh_one, n_parity_odd, n_parity_even);
endmodule

bind serial_dp srx_parity_path_sva #(
  .RTL_IDLE(IDLE), .RTL_START(START), .RTL_DATA(DATA),
  .RTL_PARITY(PARITY), .RTL_STOP(STOP), .RTL_WAIT_STOP(WAIT_STOP)
) u_parity_path_sva (.*);
