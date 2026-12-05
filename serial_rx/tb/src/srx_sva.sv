`timescale 1ns/1ps
// Assertions for serial_dp, bound into the DUT (no RTL edits; the bind is at
// the end of this file). They check the MAS §6 FSM diagram transition by
// transition, plus the received byte and parity, using trackers built only
// from the `in` pin (never from the DUT's own parity or shift register).
//
// The state encoding follows the declaration order of the RTL enum, which
// matches the MAS §6.1 state list: IDLE, START, DATA, PARITY, STOP, WAIT_STOP.
//
// Reset style: no `disable iff`. Every property samples `!reset` in its
// antecedent; reset is synchronous (MAS §10.2), so a transition decided at an
// edge with reset low is never undone by a reset at the next edge. Reset
// behavior has its own assertion (a_reset).
//
// Failures are reported as UVM_ERROR (id SRX_SVA) with the assertion path
// (%m) and the sampled operands, so the end-of-test check fails the run.
// Multi-term consequents avoid "|=> (a || b)", which this tool never fails
// (toolchain.md rule 6); conjunctions are safe.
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

  // ------------------------------------------------------------ outputs
  // SRX-REQ-004 (MAS §5.4): done is a single-cycle pulse.
  a_done_one_cycle: assert property (@(posedge clk) !reset && done |=> !done)
    else sva_fail($sformatf("%m: done high for two cycles (out_byte=%02h)", $sampled(out_byte)));

  // SRX-REQ-004/005/006/007: done only in the cycle after a STOP cycle with a
  // high stop bit and odd parity over data + parity (tracker, not the DUT).
  a_done_after_valid_stop: assert property (@(posedge clk)
      !reset && done |-> $past(!reset && state == STOP && in && tb_par))
    else sva_fail($sformatf("%m: done without a valid frame (previous state=%0d in=%0b tracked parity=%0b)",
                            $past(state), $past(in), $past(tb_par)));

  // SRX-REQ-003: the byte presented with done is the one received, LSB first.
  a_done_byte: assert property (@(posedge clk) !reset && done |-> out_byte == tb_shreg)
    else sva_fail($sformatf("%m: out_byte=%02h, received %02h", $sampled(out_byte), $sampled(tb_shreg)));

  // SRX-REQ-005: the DUT's parity checker agrees with the tracker when the
  // frame is judged (catches a parity block that miscounts).
  a_parity_matches: assert property (@(posedge clk)
      !reset && state == STOP |-> odd_parity == tb_par)
    else sva_fail($sformatf("%m: odd_parity=%0b, tracked parity over data+parity=%0b",
                            $sampled(odd_parity), $sampled(tb_par)));

  // -------------------------------------------- FSM diagram, MAS §6
  // Only the six §6.1 states are ever entered.
  a_state_legal: assert property (@(posedge clk) state <= WAIT_STOP)
    else sva_fail($sformatf("%m: state=%0d", $sampled(state)));

  // SRX-REQ-001: a low line in IDLE is a start bit.
  a_idle_to_start: assert property (@(posedge clk) !reset && state == IDLE && !in |=> state == START)
    else sva_fail($sformatf("%m: start bit not detected (now state=%0d)", $sampled(state)));

  // SRX-REQ-001: a high line keeps IDLE.
  a_idle_hold: assert property (@(posedge clk) !reset && state == IDLE && in |=> state == IDLE)
    else sva_fail($sformatf("%m: left IDLE without a start bit (now state=%0d)", $sampled(state)));

  // SRX-REQ-002/010: START lasts one cycle whatever the line value.
  a_start_to_data: assert property (@(posedge clk) !reset && state == START |=> state == DATA)
    else sva_fail($sformatf("%m: START not followed by DATA (now state=%0d)", $sampled(state)));

  // SRX-REQ-002: DATA lasts exactly eight cycles ...
  a_data_continue: assert property (@(posedge clk)
      !reset && state == DATA && tb_nbits < 4'd7 |=> state == DATA)
    else sva_fail($sformatf("%m: DATA left after %0d bits (now state=%0d)", $past(tb_nbits) + 1, $sampled(state)));

  // ... then PARITY.
  a_data_to_parity: assert property (@(posedge clk)
      !reset && state == DATA && tb_nbits == 4'd7 |=> state == PARITY)
    else sva_fail($sformatf("%m: no PARITY after 8 data bits (now state=%0d)", $sampled(state)));

  // SRX-REQ-002: PARITY lasts one cycle, then STOP.
  a_parity_to_stop: assert property (@(posedge clk) !reset && state == PARITY |=> state == STOP)
    else sva_fail($sformatf("%m: PARITY not followed by STOP (now state=%0d)", $sampled(state)));

  // SRX-REQ-004/005: a valid frame returns to IDLE with done.
  a_stop_valid: assert property (@(posedge clk)
      !reset && state == STOP && in && tb_par |=> state == IDLE && done)
    else sva_fail($sformatf("%m: valid frame: now state=%0d done=%0b", $sampled(state), $sampled(done)));

  // SRX-REQ-006: a missing stop bit enters WAIT_STOP without done.
  a_stop_missing: assert property (@(posedge clk)
      !reset && state == STOP && !in |=> state == WAIT_STOP && !done)
    else sva_fail($sformatf("%m: stop bit 0: now state=%0d done=%0b", $sampled(state), $sampled(done)));

  // SRX-REQ-007 (MAS §6: STOP -> WAIT_STOP on "odd_parity == 0"): a
  // bad-parity frame with a good stop bit also enters WAIT_STOP. The RTL
  // returns to IDLE (SRX-BUG-001). With +waive_SRX_BUG_001 the failure is a
  // counted warning (SRX_WAIVED_BUG_001); otherwise it is an error.
  int unsigned n_waived_bug001;
  a_stop_bad_parity: assert property (@(posedge clk)
      !reset && state == STOP && in && !tb_par |=> state == WAIT_STOP && !done)
    else begin
      if (waive_bug001) begin
        n_waived_bug001++;
        uvm_pkg::uvm_report_warning("SRX_WAIVED_BUG_001",
          $sformatf("%m: bad-parity frame went to state=%0d, not WAIT_STOP (waived)", $sampled(state)),
          uvm_pkg::UVM_NONE);
      end else
        sva_fail($sformatf("%m: bad-parity frame went to state=%0d, not WAIT_STOP (SRX-BUG-001)",
                           $sampled(state)));
    end

  // SRX-REQ-006/011: WAIT_STOP exits as soon as the line is high ...
  a_wait_exit: assert property (@(posedge clk) !reset && state == WAIT_STOP && in |=> state == IDLE)
    else sva_fail($sformatf("%m: WAIT_STOP did not exit on a high line (now state=%0d)", $sampled(state)));

  // ... and holds while it is low, however long (line break).
  a_wait_hold: assert property (@(posedge clk) !reset && state == WAIT_STOP && !in |=> state == WAIT_STOP)
    else sva_fail($sformatf("%m: WAIT_STOP left while the line is low (now state=%0d)", $sampled(state)));

  // SRX-REQ-009 (MAS §10.2/§10.3): synchronous reset to IDLE, done low,
  // whatever the phase and the line value.
  a_reset: assert property (@(posedge clk) reset |=> state == IDLE && !done)
    else sva_fail($sformatf("%m: after reset state=%0d done=%0b", $sampled(state), $sampled(done)));

  // ------------------------------------------------- antecedent coverage
  // One cover per assertion antecedent, so no implication can pass
  // vacuously unnoticed. Cover action blocks are not executed by this tool
  // (toolchain.md rule 7); the same conditions are counted by clocked
  // counters and printed in the SRX_SVA_COVER line of every passing run.
  c_done:          cover property (@(posedge clk) !reset && done);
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

  int unsigned n_done, n_idle_start, n_idle_hold, n_start, n_data_continue, n_data_last, n_parity,
               n_stop_valid, n_stop_missing, n_bad_parity, n_wait_exit, n_wait_hold, n_reset,
               n_reset_in_frame;
  always @(posedge clk) begin
    if (reset) begin
      n_reset <= n_reset + 1;
      if (state != IDLE) n_reset_in_frame <= n_reset_in_frame + 1;
    end else begin
      if (done)                                 n_done          <= n_done + 1;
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
    end
  end
  // One literal format string: this tool mangles a concatenated one.
  final $display("SRX_SVA_COVER done=%0d idle_start=%0d idle_hold=%0d start=%0d data_continue=%0d data_last=%0d parity=%0d stop_valid=%0d stop_missing=%0d bad_parity=%0d wait_exit=%0d wait_hold=%0d reset=%0d reset_in_frame=%0d waived_bug001=%0d",
                 n_done, n_idle_start, n_idle_hold, n_start, n_data_continue, n_data_last, n_parity,
                 n_stop_valid, n_stop_missing, n_bad_parity, n_wait_exit, n_wait_hold, n_reset,
                 n_reset_in_frame, n_waived_bug001);
endmodule

// Self-bound: every serial_dp instance gets the checker; ports connect by name
// (state and odd_parity are DUT internals, read-only).
bind serial_dp srx_sva u_srx_sva (.*);
