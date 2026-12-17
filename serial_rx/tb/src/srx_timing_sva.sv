`timescale 1ns/1ps
// Timing checker for serial_dp: start-to-done latency and done spacing
// (MAS §5.4, §9.2, §12.1, §12.2 under testplan DEC-1/DEC-3). A pin-level
// checker: its ports are the DUT pins only, and the start bits come from
// srx_pin_framer, which frames the `in` pin by MAS §6 without any DUT
// signal. The STOP timing of the FSM itself is srx_stop_sva (a_stop_timing).
// Bound into the DUT at the end of this file (no RTL edits).
//
// Reset style: no `disable iff`; the antecedents start at the first reset
// edge (seen_reset). A reset in mid-frame returns the pin framer to idle, and
// a frame it cut has no done (a_done_after_valid_stop, srx_output_sva).
//
// Each property comment gives: the requirement and spec source, what a
// failure means, and the antecedent cover (c_*) that proves it was exercised.
module srx_timing_sva (
  input wire clk,
  input wire reset,
  input wire in,
  input wire done
);
  `include "srx_sva_report.svh"

  /* verilator lint_off UNUSEDSIGNAL */
  logic seen_reset, pf_start_bit, pf_stop, pf_par;
  logic [7:0] pf_shreg;
  /* verilator lint_on UNUSEDSIGNAL */
  srx_pin_framer u_pf (.*);

  // Start bit sampled in idle (edge 0) -> D0 (edge 1), D1..D7 (edges 2-8),
  // parity (9), stop bit (10), and done raised at edge 10: 10 cycles after
  // the start-bit sample (MAS §5.4, §9.2, §12.2, §17; DEC-1), seen at edge
  // 11. LATENCY counts edges from the start-bit sample to the edge where done
  // is seen.
  localparam int LATENCY = 11;
  // One frame occupies FRAME_CYCLES line cycles: start, 8 data, parity,
  // stop (MAS §5.4, §2.1). So two done pulses are at least one frame apart,
  // and back-to-back frames give exactly that. MAS §12.1's "1 byte every 10
  // cycles" cannot be met by an 11-bit frame (testplan DEC-3, ISSUE-001).
  localparam int FRAME_CYCLES = 11;

  // start_hist[i]: the pin framer sampled a start bit i+1 edges before the
  // current one (shift register instead of $past(..., 11)).
  logic [LATENCY-1:0] start_hist;
  always_ff @(posedge clk)
    start_hist <= {start_hist[LATENCY-2:0], pf_start_bit};

  int unsigned since_done = 32'hFFFF;   // cycles since the last done (saturating)
  always_ff @(posedge clk)
    since_done <= done ? 1 : (since_done == 32'hFFFF ? since_done : since_done + 1);

  // a_latency. SRX-REQ-012 (MAS §5.4, §9.2, §12.2; DEC-1): done is raised
  // exactly 10 cycles after the start bit was sampled (seen LATENCY = 11
  // edges after it), for every frame (fixed latency).
  // Fails if: a frame takes more or fewer cycles from start bit to done.
  // Cover: c_done_latency (every done is measured; counted as latency_ok).
  a_latency: assert property (@(posedge clk) seen_reset && done |-> start_hist[LATENCY-1])
    else sva_fail($sformatf("%m: done without a start bit %0d cycles earlier (start-bit history, newest first: %b)",
                            LATENCY, $sampled(start_hist)));

  // a_latency_from_start. SRX-REQ-012 (MAS §5.4, §9.2, §12.2; DEC-1): the
  // cause side of a_latency: a frame whose start bit was sampled LATENCY-1
  // edges ago and that is verified now (stop bit high, odd parity) has done
  // seen at the next edge, LATENCY edges after its start bit.
  // Fails if: a valid frame's done comes late or never.
  // Cover: c_done_latency.
  a_latency_from_start: assert property (@(posedge clk)
      seen_reset && !reset && start_hist[LATENCY-2] && pf_stop && in && pf_par |=> done)
    else sva_fail($sformatf("%m: valid frame started %0d cycles ago, but no done %0d cycles after its start bit",
                            LATENCY - 1, LATENCY - 1));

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
  c_done_period_min: cover property (@(posedge clk) seen_reset && done && since_done == FRAME_CYCLES);

  int unsigned n_latency_ok, n_done_period_min;
  always @(posedge clk) begin
    if (seen_reset && done && start_hist[LATENCY-1])      n_latency_ok      <= n_latency_ok + 1;
    if (seen_reset && done && since_done == FRAME_CYCLES) n_done_period_min <= n_done_period_min + 1;
  end
  final $display("SRX_SVA_COVER [srx_timing_sva] latency_ok=%0d done_period_min=%0d",
                 n_latency_ok, n_done_period_min);
endmodule

bind serial_dp srx_timing_sva u_timing_sva (.*);
