`timescale 1ns/1ps
// Timing and parity checker for serial_dp: start-to-stop and start-to-done
// latency, done spacing, and the DUT parity checker against the tracker
// (MAS §5.4, §6.3, §9.2, §12.1, §12.2 under testplan D1/D9/D10). Bound into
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
  input wire [2:0] state,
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

  // Start bit sampled in IDLE -> done visible: START slot + 8 DATA + PARITY +
  // STOP cycles, then the registered done (testplan D1, D9). LATENCY_FSM is
  // the §6-FSM reading (the default); +srx_strict_latency selects the MAS
  // §5.4/§9.2 literal 10 (FD-2), the same switch as the scoreboard, so the
  // assertions and the scoreboard always check the same reading.
  localparam int LATENCY_FSM = 12;
  localparam int LATENCY_MAS = 10;
  int unsigned LATENCY = LATENCY_FSM;
  initial if ($test$plusargs("srx_strict_latency")) LATENCY = LATENCY_MAS;
  // One frame occupies FRAME_CYCLES line cycles under the §6 FSM (start bit,
  // START slot, 8 data, parity, stop); FD-5. The same switch selects the
  // MAS §12.1 literal 10 cycles per byte, so latency and frame period always
  // check one reading together.
  int unsigned FRAME_CYCLES = LATENCY_FSM;
  initial if ($test$plusargs("srx_strict_latency")) FRAME_CYCLES = LATENCY_MAS;

  // start_hist[i]: a start bit was sampled in IDLE i+1 edges before the
  // current one (shift register instead of $past(..., 12)).
  logic [LATENCY_FSM-1:0] start_hist;
  always_ff @(posedge clk)
    start_hist <= {start_hist[LATENCY_FSM-2:0], !reset && st_idle && !in};

  int unsigned since_done = 32'hFFFF;   // cycles since the last done (saturating)
  always_ff @(posedge clk)
    since_done <= done ? 1 : (since_done == 32'hFFFF ? since_done : since_done + 1);

  // a_latency. SRX-REQ-012 (MAS §5.4, §9.2, §12.2 under D1/D9): done comes
  // exactly LATENCY cycles after the start bit was sampled in IDLE, for every
  // frame (fixed latency).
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

  // a_done_spacing. SRX-REQ-013 (MAS §12.1 throughput, under FD-5): two
  // done pulses are never closer than FRAME_CYCLES, and back-to-back frames
  // reach exactly FRAME_CYCLES (counted as done_period_min=; the regression
  // requires it to be non-zero).
  // Fails if: a done follows the previous one by fewer than FRAME_CYCLES (a
  // frame accepted without all its bits, or a duplicated done).
  // Cover: c_done_period_min.
  a_done_spacing: assert property (@(posedge clk) seen_reset && done |-> since_done >= FRAME_CYCLES)
    else sva_fail($sformatf("%m: done %0d cycles after the previous done (a frame is %0d cycles)",
                            $sampled(since_done), FRAME_CYCLES));

  // a_parity_matches. SRX-REQ-005 (MAS §6.3): the DUT's parity checker
  // agrees with the tracker when the frame is judged.
  // Fails if: the parity block miscounts or was not restarted for this frame.
  // Cover: c_stop_judged, with both verdicts c_parity_odd and c_parity_even.
  a_parity_matches: assert property (@(posedge clk)
      !reset && st_stop |-> odd_parity == tb_par)
    else sva_fail($sformatf("%m: odd_parity=%0b, tracked parity over data+parity=%0b",
                            $sampled(odd_parity), $sampled(tb_par)));

  // ------------------------------------------------- antecedent coverage
  // Cover action blocks are not executed by this tool (toolchain.md rule 7);
  // the same conditions are counted and printed in this module's
  // SRX_SVA_COVER line.
  c_done_latency:    cover property (@(posedge clk) seen_reset && done);
  c_stop_judged:     cover property (@(posedge clk) !reset && st_stop);
  c_parity_odd:      cover property (@(posedge clk) !reset && st_stop && tb_par);
  c_parity_even:     cover property (@(posedge clk) !reset && st_stop && !tb_par);
  c_done_period_min: cover property (@(posedge clk) seen_reset && done && since_done == FRAME_CYCLES);

  int unsigned n_latency_ok, n_stop_judged, n_parity_odd, n_parity_even, n_done_period_min;
  always @(posedge clk) begin
    if (seen_reset && done && start_hist[LATENCY-1])   n_latency_ok      <= n_latency_ok + 1;
    if (seen_reset && done && since_done == FRAME_CYCLES) n_done_period_min <= n_done_period_min + 1;
    if (!reset && st_stop) begin
      n_stop_judged <= n_stop_judged + 1;
      if (tb_par) n_parity_odd  <= n_parity_odd + 1;
      else        n_parity_even <= n_parity_even + 1;
    end
  end
  final $display("SRX_SVA_COVER [srx_timing_sva] latency_ok=%0d stop_judged=%0d parity_odd=%0d parity_even=%0d done_period_min=%0d",
                 n_latency_ok, n_stop_judged, n_parity_odd, n_parity_even, n_done_period_min);
endmodule

bind serial_dp srx_timing_sva #(
  .RTL_IDLE(IDLE), .RTL_START(START), .RTL_DATA(DATA),
  .RTL_PARITY(PARITY), .RTL_STOP(STOP), .RTL_WAIT_STOP(WAIT_STOP)
) u_timing_sva (.*);
