`timescale 1ns/1ps
// Timing checker for serial_dp: start-to-stop and start-to-done latency and
// done spacing (MAS §5.4, §9.2, §12.1, §12.2 under testplan DEC-1/DEC-3). The
// parity checker's verdict is srx_parity_path_sva (a_parity_matches). Bound into
// the DUT at the end of this file (no RTL edits).
//
// Reset style: no `disable iff`; the antecedents sample `!reset` or start at
// the first reset edge (seen_reset). The start-bit history is cleared by
// nothing: a reset in mid-frame sends the FSM to IDLE, so no done or STOP
// can follow an interrupted start bit (a_reset_drops_frame, srx_reset_sva).
//
// Each property comment gives: the requirement and spec source, what a
// failure means, and the antecedent cover (c_*) that proves it was exercised.
module srx_timing_sva #(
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

  // Start bit sampled in IDLE (edge 0) -> D0 in START (edge 1), D1..D7 in
  // DATA (edges 2-8), parity (9), stop bit (10), and done raised at edge 10:
  // 10 cycles after the start-bit sample (MAS §5.4, §9.2, §12.2, §17;
  // DEC-1), seen at edge 11. LATENCY counts edges from the start-bit sample
  // to the edge where done is seen. Under +srx_rtl_frame (the supplied
  // RTL's reading, alternative-reading runs only) a START slot adds one, the
  // same switch as the scoreboard, so both always check one reading.
  localparam int LATENCY_MAS = 11;
  localparam int LATENCY_RTL = 12;
  int unsigned LATENCY = LATENCY_MAS;
  initial if ($test$plusargs("srx_rtl_frame")) LATENCY = LATENCY_RTL;
  // One frame occupies FRAME_CYCLES line cycles: start, 8 data, parity,
  // stop (MAS §5.4, §2.1). So two done pulses are at least one frame apart,
  // and back-to-back frames give exactly that. MAS §12.1's "1 byte every 10
  // cycles" cannot be met by an 11-bit frame (testplan DEC-3, ISSUE-001).
  int unsigned FRAME_CYCLES = LATENCY_MAS;
  initial if ($test$plusargs("srx_rtl_frame")) FRAME_CYCLES = LATENCY_RTL;

  // start_hist[i]: a start bit was sampled in IDLE i+1 edges before the
  // current one (shift register instead of $past(..., 12)).
  logic [LATENCY_RTL-1:0] start_hist;
  always_ff @(posedge clk)
    start_hist <= {start_hist[LATENCY_RTL-2:0], !reset && st_idle && !in};

  int unsigned since_done = 32'hFFFF;   // cycles since the last done (saturating)
  always_ff @(posedge clk)
    since_done <= done ? 1 : (since_done == 32'hFFFF ? since_done : since_done + 1);

  // a_latency. SRX-REQ-012 (MAS §5.4, §9.2, §12.2; DEC-1): done is raised
  // exactly 10 cycles after the start bit was sampled in IDLE (seen
  // LATENCY = 11 edges after it), for every frame (fixed latency).
  // Fails if: a frame takes more or fewer cycles from start bit to done.
  // Cover: c_done_latency (every done is measured; counted as latency_ok).
  a_latency: assert property (@(posedge clk) seen_reset && done |-> start_hist[LATENCY-1])
    else sva_fail($sformatf("%m: done without a start bit %0d cycles earlier (start-bit history, newest first: %b)",
                            LATENCY, $sampled(start_hist)));

  // a_stop_timing. SRX-REQ-002/012 (MAS §5.4 frame of start + 8 data +
  // parity + stop; §6 FSM): the stop bit is judged exactly LATENCY-1 cycles
  // after the start bit, for every frame, valid or not. This also times the
  // frames that never raise done (bad parity, missing stop bit), which
  // a_latency cannot see.
  // Fails if: the FSM reaches STOP early or late (a data bit lost or added,
  // a START slot that lasts more than one cycle). From the first reset edge
  // on, so a power-up state is never taken for a frame.
  // Cover: c_stop_judged.
  a_stop_timing: assert property (@(posedge clk) seen_reset && !reset && st_stop |-> start_hist[LATENCY-2])
    else sva_fail($sformatf("%m: STOP without a start bit %0d cycles earlier (start-bit history, newest first: %b)",
                            LATENCY - 1, $sampled(start_hist)));

  // a_done_spacing. SRX-REQ-013 (MAS §12.1 throughput, DEC-3): two
  // done pulses are never closer than FRAME_CYCLES, and back-to-back frames
  // reach exactly FRAME_CYCLES (counted as done_period_min=; the regression
  // requires it to be non-zero).
  // Fails if: a done follows the previous one by fewer than FRAME_CYCLES (a
  // frame accepted without all its bits, or a duplicated done).
  // Cover: c_done_period_min.
  a_done_spacing: assert property (@(posedge clk) seen_reset && done |-> since_done >= FRAME_CYCLES)
    else sva_fail($sformatf("%m: done %0d cycles after the previous done (a frame is %0d cycles)",
                            $sampled(since_done), FRAME_CYCLES));

  // ------------------------------------------------- antecedent coverage
  // Cover action blocks are not executed by this tool (toolchain.md rule 7);
  // the same conditions are counted and printed in this module's
  // SRX_SVA_COVER line.
  c_done_latency:    cover property (@(posedge clk) seen_reset && done);
  c_stop_judged:     cover property (@(posedge clk) !reset && st_stop);
  c_done_period_min: cover property (@(posedge clk) seen_reset && done && since_done == FRAME_CYCLES);

  int unsigned n_latency_ok, n_stop_judged, n_done_period_min;
  always @(posedge clk) begin
    if (seen_reset && done && start_hist[LATENCY-1])   n_latency_ok      <= n_latency_ok + 1;
    if (seen_reset && done && since_done == FRAME_CYCLES) n_done_period_min <= n_done_period_min + 1;
    if (!reset && st_stop) n_stop_judged <= n_stop_judged + 1;
  end
  final $display("SRX_SVA_COVER [srx_timing_sva] latency_ok=%0d stop_judged=%0d done_period_min=%0d",
                 n_latency_ok, n_stop_judged, n_done_period_min);
endmodule

bind serial_dp srx_timing_sva #(
  .RTL_IDLE(IDLE), .RTL_START(START), .RTL_DATA(DATA),
  .RTL_PARITY(PARITY), .RTL_STOP(STOP), .RTL_WAIT_STOP(WAIT_STOP)
) u_timing_sva (.*);
