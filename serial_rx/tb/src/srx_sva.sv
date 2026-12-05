`timescale 1ns/1ps
// Assertions for serial_dp, bound into the DUT (no RTL edits). They check the
// MAS §6 FSM diagram transition by transition. The state encoding follows the
// declaration order of the RTL enum, which matches the MAS §6.1 state list:
// IDLE, START, DATA, PARITY, STOP, WAIT_STOP.
// Failures are reported as UVM_ERROR (id SRX_SVA) so every checker reports
// and the end-of-test check fails the run.
module srx_sva (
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

  bit waive_bug001;
  initial waive_bug001 = $test$plusargs("waive_SRX_BUG_001");

  function automatic void sva_fail(string msg);
    uvm_pkg::uvm_report_error("SRX_SVA", msg, uvm_pkg::UVM_NONE);
  endfunction

  // Note: multi-term consequents avoid "|=> (a || b)", which this tool never
  // fails (see arbiter probe case or_consequent_next).

  // SRX-REQ-004 (MAS §5.4): done is a single-cycle pulse.
  a_done_one_cycle: assert property (@(posedge clk) disable iff (reset) done |=> !done)
    else sva_fail("a_done_one_cycle: done high for two cycles");
  // SRX-REQ-004/007: done only follows a STOP cycle whose stop bit was 1.
  a_done_after_stop: assert property (@(posedge clk) disable iff (reset)
      done |-> ($past(state) == STOP && $past(in)))
    else sva_fail("a_done_after_stop: done without a valid stop bit");

  // FSM diagram, MAS §6 (SRX-REQ-001, 002, 006, 007).
  a_state_legal: assert property (@(posedge clk) disable iff (reset) state <= WAIT_STOP)
    else sva_fail($sformatf("a_state_legal: state=%0d", state));
  a_idle_to_start: assert property (@(posedge clk) disable iff (reset)
      (state == IDLE && !in) |=> state == START)
    else sva_fail("a_idle_to_start: start bit not detected");
  a_idle_hold: assert property (@(posedge clk) disable iff (reset)
      (state == IDLE && in) |=> state == IDLE)
    else sva_fail("a_idle_hold: left IDLE without a start bit");
  // START lasts one cycle, then exactly eight DATA cycles, then PARITY, STOP.
  a_frame_sequence: assert property (@(posedge clk) disable iff (reset)
      state == START |=> (state == DATA)[*8] ##1 state == PARITY ##1 state == STOP)
    else sva_fail("a_frame_sequence: START/DATA x8/PARITY/STOP order broken");
  a_stop_valid: assert property (@(posedge clk) disable iff (reset)
      (state == STOP && in && odd_parity) |=> (state == IDLE && done))
    else sva_fail("a_stop_valid: valid frame did not return to IDLE with done");
  a_stop_missing: assert property (@(posedge clk) disable iff (reset)
      (state == STOP && !in) |=> (state == WAIT_STOP && !done))
    else sva_fail("a_stop_missing: missing stop bit did not enter WAIT_STOP");
  // MAS §6: STOP -> WAIT_STOP on odd_parity == 0 ("Invalid frame").
  // The RTL returns to IDLE instead (SRX-BUG-001); with the waiver the
  // failure is reported as a counted warning, otherwise as an error.
  int unsigned n_waived_bug001;
  a_stop_bad_parity: assert property (@(posedge clk) disable iff (reset)
      (state == STOP && in && !odd_parity) |=> (state == WAIT_STOP && !done))
    else begin
      if (waive_bug001) begin
        n_waived_bug001++;
        uvm_pkg::uvm_report_warning("SRX_WAIVED_BUG_001",
          "a_stop_bad_parity: bad-parity frame went to IDLE, not WAIT_STOP (waived)", uvm_pkg::UVM_NONE);
      end else
        sva_fail("a_stop_bad_parity: bad-parity frame went to IDLE, not WAIT_STOP (SRX-BUG-001)");
    end
  a_wait_exit: assert property (@(posedge clk) disable iff (reset)
      (state == WAIT_STOP && in) |=> state == IDLE)
    else sva_fail("a_wait_exit: WAIT_STOP did not exit on a high line");
  a_wait_hold: assert property (@(posedge clk) disable iff (reset)
      (state == WAIT_STOP && !in) |=> state == WAIT_STOP)
    else sva_fail("a_wait_hold: WAIT_STOP left while the line is low");

  // SRX-REQ-009 (MAS §10.2/§10.3): synchronous reset to IDLE, no done.
  a_reset: assert property (@(posedge clk) reset |=> (state == IDLE && !done))
    else sva_fail("a_reset: not IDLE/no-done after reset");

  // ------------------------------------------------- antecedent coverage
  // Cover action blocks are not executed by this tool; antecedents are also
  // counted by clocked counters and printed at the end of passing runs.
  c_start:       cover property (@(posedge clk) disable iff (reset) state == IDLE && !in);
  c_valid:       cover property (@(posedge clk) disable iff (reset) state == STOP && in && odd_parity);
  c_stop_miss:   cover property (@(posedge clk) disable iff (reset) state == STOP && !in);
  c_bad_parity:  cover property (@(posedge clk) disable iff (reset) state == STOP && in && !odd_parity);
  c_wait_hold:   cover property (@(posedge clk) disable iff (reset) state == WAIT_STOP && !in);
  c_reset_frame: cover property (@(posedge clk) reset && state != IDLE);

  int unsigned n_start, n_valid, n_stop_miss, n_bad_parity, n_wait_hold, n_reset_in_frame;
  always @(posedge clk) begin
    if (reset) begin
      if (state != IDLE) n_reset_in_frame <= n_reset_in_frame + 1;
    end else begin
      if (state == IDLE && !in)               n_start      <= n_start + 1;
      if (state == STOP && in && odd_parity)  n_valid      <= n_valid + 1;
      if (state == STOP && !in)               n_stop_miss  <= n_stop_miss + 1;
      if (state == STOP && in && !odd_parity) n_bad_parity <= n_bad_parity + 1;
      if (state == WAIT_STOP && !in)          n_wait_hold  <= n_wait_hold + 1;
    end
  end
  final $display("SRX_SVA_COVER start=%0d valid=%0d stop_missing=%0d bad_parity=%0d wait_hold=%0d reset_in_frame=%0d waived_bug001=%0d",
                 n_start, n_valid, n_stop_miss, n_bad_parity, n_wait_hold, n_reset_in_frame, n_waived_bug001);
endmodule
