`timescale 1ns/1ps
// Output checker for serial_dp: the done pulse and the out_byte value
// (MAS §2.1, §3.2, §4.1, §5.4, §7.1, §8.3). A pin-level checker: its ports
// are the DUT pins only, and the expected frame comes from srx_pin_framer,
// which frames the `in` pin by MAS §6 (DEC-1) without any DUT signal. Bound
// into the DUT at the end of this file (no RTL edits).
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
// Owner: this module owns "done only after a valid frame" and its cause
// side, "every valid frame gets done" (a_valid_to_done) (no done from
// WAIT_STOP, a rejected frame or a frame cut by reset is covered here) and
// the out_byte value; srx_stop_sva owns the state the FSM goes to.
module srx_output_sva (
  input wire       clk,
  input wire       reset,
  input wire       in,
  input wire       done,
  input wire [7:0] out_byte
);
  `include "srx_sva_report.svh"

  /* verilator lint_off UNUSEDSIGNAL */
  logic seen_reset, pf_start_bit, pf_stop, pf_par;
  /* verilator lint_on UNUSEDSIGNAL */
  logic [7:0] pf_shreg;
  srx_pin_framer u_pf (.*);

  // Frame verified at this edge (pin framer): the stop bit is sampled, it is
  // high, and the parity over data + parity is odd.
  wire verified = pf_stop && in && pf_par;
  // Edges where out_byte must not change (DEC-2): every non-reset edge
  // except the one that verifies a frame.
  wire hold_edge = seen_reset && !reset && !verified;
  // Rejected-frame edges: the stop bit is 0 or the parity is even.
  wire reject_edge = pf_stop && !(in && pf_par);

  // a_done_one_cycle. SRX-REQ-004 (MAS §5.4): done is a single-cycle pulse.
  // Fails if: done stays high in the cycle after a done cycle.
  // Cover: c_done.
  a_done_one_cycle: assert property (@(posedge clk) seen_reset && done |=> !done)
    else sva_fail($sformatf("%m: done high for two cycles (out_byte=%02h)", $sampled(out_byte)));

  // a_done_after_valid_stop. SRX-REQ-004/005/006/007 (MAS §5.4, §6, §8.3):
  // done only in the cycle after a valid stop bit (high, odd parity over
  // data + parity), as the pin framer sees the line.
  // Fails if: done rises after an invalid frame, during WAIT_STOP or a line
  // break, after a frame cut by reset, or outside the post-stop cycle.
  // Cover: c_done, c_verified.
  a_done_after_valid_stop: assert property (@(posedge clk)
      seen_reset && done |-> $past(verified))
    else sva_fail($sformatf("%m: done without a valid frame (previous edge: stop bit sampled=%0b in=%0b parity=%0b)",
                            $past(pf_stop), $past(in), $past(pf_par)));

  // a_valid_to_done. SRX-REQ-004/005 (MAS §5.4, §6 STOP "in == 1 &&
  // odd_parity == 1" -> done): the cause side of a_done_after_valid_stop:
  // every frame the pin framer verifies is delivered with done in the next
  // cycle.
  // Fails if: a valid frame (stop bit high, odd parity) gets no done (a lost
  // byte, a wrong parity verdict, a missed stop bit).
  // Cover: c_verified.
  a_valid_to_done: assert property (@(posedge clk) seen_reset && !reset && verified |=> done)
    else sva_fail($sformatf("%m: valid frame (byte %02h) not delivered: no done in the next cycle",
                            $past(pf_shreg)));

  // a_done_byte. SRX-REQ-003 (MAS §2.1, §3.2, §4.1): the byte presented with
  // done is the one received, LSB first.
  // Fails if: out_byte differs from the pin framer's byte in a done cycle
  // (wrong bit order, a lost or extra bit).
  // Cover: c_done.
  a_done_byte: assert property (@(posedge clk) seen_reset && done |-> out_byte == pf_shreg)
    else sva_fail($sformatf("%m: out_byte=%02h, received %02h", $sampled(out_byte), $sampled(pf_shreg)));

  // a_out_byte_hold. SRX-REQ-014/015, DEC-2 (MAS §7.1 "out_byte latched
  // when STOP bit is verified"; §5.2 "parallel byte output after successful
  // reception"): out_byte changes only at the edge that verifies a frame
  // (where done is raised) or at a reset edge. It holds through idle, through
  // a whole frame being received, and through an invalid frame and the
  // WAIT_STOP that follows.
  // Fails if: out_byte shows bits of the frame being received (the shift
  // register), changes at a rejected stop bit, or drifts between frames
  // (SRX-BUG-003 on the supplied RTL; mutants M10, M12).
  // Cover: c_out_byte_hold (every hold edge), c_out_byte_hold_invalid (the
  // hold across a rejected stop bit).
  a_out_byte_hold: assert property (@(posedge clk) hold_edge |=> $stable(out_byte))
    else sva_fail($sformatf("%m: out_byte changed from %02h to %02h without a verified stop bit",
                            $past(out_byte), $sampled(out_byte)));

  // a_out_byte_stop. SRX-REQ-003/014, DEC-2: at the edge that verifies a
  // frame out_byte takes the received byte (pin framer), together with done.
  // Fails if: the verified stop bit loads any other value (mutant M11), or
  // nothing (the old byte stays).
  // Cover: c_verified.
  a_out_byte_stop: assert property (@(posedge clk) verified |=> out_byte == $past(pf_shreg))
    else sva_fail($sformatf("%m: out_byte %02h -> %02h at the verified stop bit, received %02h",
                            $past(out_byte), $sampled(out_byte), $past(pf_shreg)));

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
  c_out_byte_hold_invalid: cover property (@(posedge clk) hold_edge && reject_edge);
  c_outputs_checked: cover property (@(posedge clk) seen_reset && !reset);
  // Value covers: the byte checks saw both extreme bytes.
  c_done_byte_00:    cover property (@(posedge clk) seen_reset && done && out_byte == 8'h00);
  c_done_byte_ff:    cover property (@(posedge clk) seen_reset && done && out_byte == 8'hFF);

  int unsigned n_done, n_verified, n_out_byte_hold, n_hold_invalid, n_outputs_checked, n_byte_00, n_byte_ff;
  always @(posedge clk) begin
    if (seen_reset && done)                 n_done            <= n_done + 1;
    if (verified)                           n_verified        <= n_verified + 1;
    if (hold_edge)                          n_out_byte_hold   <= n_out_byte_hold + 1;
    if (hold_edge && reject_edge)           n_hold_invalid    <= n_hold_invalid + 1;
    if (seen_reset && !reset)               n_outputs_checked <= n_outputs_checked + 1;
    if (seen_reset && done && out_byte == 8'h00) n_byte_00    <= n_byte_00 + 1;
    if (seen_reset && done && out_byte == 8'hFF) n_byte_ff    <= n_byte_ff + 1;
  end
  // One literal format string: this tool mangles a concatenated one.
  final $display("SRX_SVA_COVER [srx_output_sva] done=%0d stop_valid=%0d out_byte_hold=%0d out_byte_hold_invalid=%0d outputs_checked=%0d done_byte_00=%0d done_byte_ff=%0d",
                 n_done, n_verified, n_out_byte_hold, n_hold_invalid, n_outputs_checked, n_byte_00, n_byte_ff);
endmodule

bind serial_dp srx_output_sva u_output_sva (.*);
