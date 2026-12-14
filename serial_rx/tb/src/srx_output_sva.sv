`timescale 1ns/1ps
// Output checker for serial_dp: the done pulse and the out_byte value
// (MAS §2.1, §3.2, §4.1, §5.4, §7.1, §8.3). Bound into the DUT at the end of
// this file (no RTL edits). The received byte and parity come from
// srx_frame_tracker, built from the `in` pin only.
//
// Reset style: no `disable iff`. The output properties also hold in a cycle
// whose reset input is high: done there was produced by the previous edge,
// so it is checked like any other (the scoreboard compares it too). They
// start at the first reset edge (seen_reset): before it the RTL's registers
// hold power-up values that no rule covers. Reset itself is srx_reset_sva.
// Multi-term consequents avoid "|=> (a || b)", which this tool never fails
// (toolchain.md rule 6).
//
// Each property comment gives: the requirement and spec source, what a
// failure means, and the antecedent cover (c_*) that proves it was exercised.
module srx_output_sva #(
  parameter logic [2:0] RTL_IDLE = 3'd0, RTL_START = 3'd1, RTL_DATA = 3'd2,
                        RTL_PARITY = 3'd3, RTL_STOP = 3'd4, RTL_WAIT_STOP = 3'd5
) (
  input wire       clk,
  input wire       reset,
  input wire       in,
  input wire       done,
  input wire [7:0] out_byte,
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

  // Frame verified at this edge: STOP, stop bit high, odd parity (tracker).
  wire verified = !reset && st_stop && in && tb_par;
  // Edges where neither D2 reading lets out_byte change (see a_out_byte_hold).
  wire hold_edge = !reset && (st_idle || st_parity || st_wait || (st_stop && !(in && tb_par)));

  // a_done_one_cycle. SRX-REQ-004 (MAS §5.4): done is a single-cycle pulse.
  // Fails if: done stays high in the cycle after a done cycle.
  // Cover: c_done.
  a_done_one_cycle: assert property (@(posedge clk) seen_reset && done |=> !done)
    else sva_fail($sformatf("%m: done high for two cycles (out_byte=%02h)", $sampled(out_byte)));

  // a_done_after_valid_stop. SRX-REQ-004/005/006/007 (MAS §5.4, §6, §8.3):
  // done only in the cycle after a STOP cycle with a high stop bit and odd
  // parity over data + parity (tracker, not the DUT).
  // Fails if: done rises after an invalid frame, or outside the post-stop cycle.
  // Cover: c_done, c_verified.
  a_done_after_valid_stop: assert property (@(posedge clk)
      seen_reset && done |-> $past(verified))
    else sva_fail($sformatf("%m: done without a valid frame (previous state=%0d in=%0b tracked parity=%0b)",
                            $past(state), $past(in), $past(tb_par)));

  // a_done_byte. SRX-REQ-003 (MAS §2.1, §3.2, §4.1): the byte presented with
  // done is the one received, LSB first.
  // Fails if: out_byte differs from the tracker's byte in a done cycle
  // (wrong bit order, a lost or extra bit).
  // Cover: c_done.
  a_done_byte: assert property (@(posedge clk) seen_reset && done |-> out_byte == tb_shreg)
    else sva_fail($sformatf("%m: out_byte=%02h, received %02h", $sampled(out_byte), $sampled(tb_shreg)));

  // a_out_byte_hold. SRX-REQ-003, D2/FD-4 (MAS §7.1 "out_byte latched when
  // STOP bit is verified"; §4.2 shift register). Both D2 readings agree that
  // out_byte cannot change on a non-reset edge taken in IDLE, PARITY or
  // WAIT_STOP, or in STOP when the frame is not verified (stop bit 0 or bad
  // parity): nothing is shifted and nothing is latched there. (START may
  // clear it and DATA shifts it: a_out_byte_start and a_out_byte_shift. The
  // verified-STOP edge, where §7.1 latches, is a_out_byte_stop.)
  // Fails if: out_byte changes while idle between frames, during the parity
  // bit, at a rejected stop bit, or while waiting for the line after an error.
  // Cover: c_out_byte_hold.
  a_out_byte_hold: assert property (@(posedge clk) hold_edge |=> $stable(out_byte))
    else sva_fail($sformatf("%m: out_byte changed from %02h to %02h in state %0d (no bit shifted or latched)",
                            $past(out_byte), $sampled(out_byte), $past(state)));

  // a_out_byte_stop. SRX-REQ-003, D2/FD-4: at the edge that verifies a frame
  // (STOP, stop bit 1, parity good), §7.1 latches the received byte into
  // out_byte and §4.2 leaves the shift register, which already holds it,
  // unchanged. Either way out_byte afterwards is its old value or the
  // received byte (tracker tb_shreg); nothing else is allowed.
  // Fails if: the verified stop bit puts any other value on out_byte
  // (mutant M11). Written |-> ##1 (a || b): |=> (a || b) never fails in this
  // tool (toolchain.md rule 6).
  // Cover: c_verified.
  a_out_byte_stop: assert property (@(posedge clk)
      verified |-> ##1 ($stable(out_byte) || out_byte == $past(tb_shreg)))
    else sva_fail($sformatf("%m: out_byte %02h -> %02h at the verified stop bit, received %02h",
                            $past(out_byte), $sampled(out_byte), $past(tb_shreg)));

  // a_out_byte_start. SRX-REQ-014, D2/FD-4 (MAS §7.1, §4.2): at a non-reset
  // START edge nothing is shifted yet. Under §7.1 out_byte holds the last
  // delivered byte; under §4.2 the shift register may be cleared for the new
  // frame (the MAS does not say). So afterwards out_byte is unchanged or 0.
  // Fails if: START puts any other value on out_byte.
  // Cover: c_out_byte_start.
  a_out_byte_start: assert property (@(posedge clk)
      !reset && seen_reset && st_start |-> ##1 ($stable(out_byte) || out_byte == 8'h00))
    else sva_fail($sformatf("%m: out_byte %02h -> %02h at the START edge (only unchanged or cleared is allowed)",
                            $past(out_byte), $sampled(out_byte)));

  // a_out_byte_shift. SRX-REQ-003/014, D2/FD-4 (MAS §4.2, §6.2, §7.1): at a
  // non-reset DATA edge the line bit enters the shift register LSB first, so
  // a register-driven out_byte becomes {in, out_byte[7:1]}; under §7.1 it
  // holds. Nothing else is allowed.
  // Fails if: out_byte shifts the wrong way (mutant M1), takes the bit
  // inverted, or jumps to another value during DATA.
  // Cover: c_out_byte_shift.
  a_out_byte_shift: assert property (@(posedge clk)
      !reset && seen_reset && st_data |-> ##1 ($stable(out_byte) || out_byte == {$past(in), $past(out_byte[7:1])}))
    else sva_fail($sformatf("%m: out_byte %02h -> %02h at a DATA edge with in=%0b (expected unchanged or %02h)",
                            $past(out_byte), $sampled(out_byte), $past(in), {$past(in), $past(out_byte[7:1])}));

  // a_out_byte_reading. SRX-REQ-014, D2/FD-4: within one frame out_byte
  // follows one MAS reading. The first DATA edge that tells the readings
  // apart (unchanged under §7.1, shifted under §4.2, not both) locks the
  // frame's reading; every later DATA edge of that frame must follow it. A
  // new frame (START edge) or a reset unlocks it.
  // Fails if: out_byte mixes the readings inside a frame (shifts some bits
  // and holds others), which each per-edge check above would accept alone.
  // Cover: c_out_byte_reading (a DATA edge checked against a locked reading).
  localparam bit [1:0] OBM_OPEN = 2'd0, OBM_HELD = 2'd1, OBM_SHIFT = 2'd2;
  logic [1:0] ob_mode;        // reading locked for the current frame
  logic       ob_d_valid;     // the previous edge was a non-reset DATA edge
  logic [7:0] ob_d_byte;      // out_byte at that edge
  logic       ob_d_in;        // in at that edge
  wire        ob_held  = out_byte == ob_d_byte;
  wire        ob_shift = out_byte == {ob_d_in, ob_d_byte[7:1]};
  always_ff @(posedge clk) begin
    ob_d_valid <= !reset && seen_reset && st_data;
    ob_d_byte  <= out_byte;
    ob_d_in    <= in;
    if (reset || st_start)                           ob_mode <= OBM_OPEN;
    else if (ob_d_valid && ob_mode == OBM_OPEN && ob_held && !ob_shift) ob_mode <= OBM_HELD;
    else if (ob_d_valid && ob_mode == OBM_OPEN && ob_shift && !ob_held) ob_mode <= OBM_SHIFT;
  end
  a_out_byte_reading: assert property (@(posedge clk)
      ob_d_valid && ob_mode != OBM_OPEN |-> (ob_mode == OBM_HELD ? ob_held : ob_shift))
    else sva_fail($sformatf("%m: out_byte %02h -> %02h at a DATA edge, but this frame's out_byte follows the %0s reading",
                            $sampled(ob_d_byte), $sampled(out_byte), $sampled(ob_mode) == OBM_HELD ? "held (§7.1)" : "shift-register (§4.2)"));

  // a_outputs_known. MAS §5.2, §10.3: done and out_byte are never unknown once
  // the receiver has been reset (the monitor checks the same on the pins).
  // Fails if: either output carries an X or Z outside reset. It can only fire
  // on a 4-state simulator; under 2-state Verilator an X cannot occur
  // (testplan "Known gaps").
  // Cover: c_outputs_checked.
  a_outputs_known: assert property (@(posedge clk) seen_reset && !reset |-> !$isunknown({done, out_byte}))
    else sva_fail($sformatf("%m: done=%b out_byte=%b after the first reset", $sampled(done), $sampled(out_byte)));

  // ------------------------------------------------- antecedent coverage
  // One cover per antecedent, so no implication can pass vacuously
  // unnoticed. Cover action blocks are not executed by this tool
  // (toolchain.md rule 7); the same conditions are counted by clocked
  // counters and printed in this module's SRX_SVA_COVER line.
  c_done:            cover property (@(posedge clk) seen_reset && done);
  c_verified:        cover property (@(posedge clk) verified);
  c_out_byte_hold:   cover property (@(posedge clk) hold_edge);
  c_out_byte_start:  cover property (@(posedge clk) !reset && seen_reset && st_start);
  c_out_byte_shift:  cover property (@(posedge clk) !reset && seen_reset && st_data);
  c_outputs_checked: cover property (@(posedge clk) seen_reset && !reset);
  // Value covers: the byte checks saw both extreme bytes.
  c_out_byte_reading: cover property (@(posedge clk) ob_d_valid && ob_mode != OBM_OPEN);
  c_done_byte_00:    cover property (@(posedge clk) seen_reset && done && out_byte == 8'h00);
  c_done_byte_ff:    cover property (@(posedge clk) seen_reset && done && out_byte == 8'hFF);

  int unsigned n_done, n_verified, n_out_byte_hold, n_outputs_checked, n_byte_00, n_byte_ff;
  int unsigned n_ob_start, n_ob_shift, n_ob_reading;
  always @(posedge clk) begin
    if (seen_reset && done)                 n_done            <= n_done + 1;
    if (verified)                           n_verified        <= n_verified + 1;
    if (hold_edge)                          n_out_byte_hold   <= n_out_byte_hold + 1;
    if (!reset && seen_reset && st_start)   n_ob_start        <= n_ob_start + 1;
    if (!reset && seen_reset && st_data)    n_ob_shift        <= n_ob_shift + 1;
    if (ob_d_valid && ob_mode != OBM_OPEN)  n_ob_reading      <= n_ob_reading + 1;
    if (seen_reset && !reset)               n_outputs_checked <= n_outputs_checked + 1;
    if (seen_reset && done && out_byte == 8'h00) n_byte_00    <= n_byte_00 + 1;
    if (seen_reset && done && out_byte == 8'hFF) n_byte_ff    <= n_byte_ff + 1;
  end
  // One literal format string: this tool mangles a concatenated one.
  final $display("SRX_SVA_COVER [srx_output_sva] done=%0d stop_valid=%0d out_byte_hold=%0d out_byte_start=%0d out_byte_shift=%0d out_byte_reading=%0d outputs_checked=%0d done_byte_00=%0d done_byte_ff=%0d",
                 n_done, n_verified, n_out_byte_hold, n_ob_start, n_ob_shift, n_ob_reading, n_outputs_checked, n_byte_00, n_byte_ff);
endmodule

bind serial_dp srx_output_sva #(
  .RTL_IDLE(IDLE), .RTL_START(START), .RTL_DATA(DATA),
  .RTL_PARITY(PARITY), .RTL_STOP(STOP), .RTL_WAIT_STOP(WAIT_STOP)
) u_output_sva (.*);
