`timescale 1ns/1ps
// Parity checker sub-block (module `parity`), checked on its own ports: the
// MAS §6.3 Parity Checker (inputs clk, reset, in; output odd; "XOR toggle to
// track bit count") and the §4.2 block diagram ("Parity Checker: validates
// odd parity"; reset by the FSM's "Reset parity"). After its reset, odd is
// the XOR of every `in` bit it has been given since: it clears on reset,
// toggles on a 1 and holds on a 0. Which bits the FSM feeds it, and when it
// is reset, is srx_parity_path_sva. Bound into the sub-block at the end of
// this file (no RTL edits).
//
// Reset style: the sub-block's own reset; nothing is checked before its
// first reset edge (seen_reset), when odd is a power-up value.
//
// Each property comment gives: the requirement and spec source, what a
// failure means, and the antecedent cover (c_*) that proves it was exercised.
module srx_parity_sva (
  input wire clk,
  input wire reset,
  input wire in,
  input wire odd
);
  `include "srx_sva_report.svh"

  bit seen_reset;   // 0 at time 0 on the 2-state flow; under xinit any start value is safe: every property below holds from any odd
  always_ff @(posedge clk) if (reset) seen_reset <= 1'b1;

  // a_par_reset. SRX-REQ-005 (MAS §6.3, §4.2 "Reset parity"): a reset of
  // the checker starts a new count: odd is 0 after it, whatever `in` is.
  // Fails if: odd survives the checker's reset, or the bit present during
  // reset is counted.
  // Cover: c_par_reset, c_par_reset_from_one (a reset that must clear odd = 1).
  a_par_reset: assert property (@(posedge clk) reset |=> !odd)
    else sva_fail($sformatf("%m: odd=%0b after a checker reset", $sampled(odd)));

  // a_par_toggle. SRX-REQ-005 (MAS §6.3 "XOR toggle"): a 1 on `in` flips odd.
  // Fails if: a 1 is not counted (odd unchanged) when the checker is not in
  // reset.
  // Cover: c_par_toggle_up (0 -> 1), c_par_toggle_down (1 -> 0).
  a_par_toggle: assert property (@(posedge clk) seen_reset && !reset && in |=> odd != $past(odd))
    else sva_fail($sformatf("%m: in=1 did not toggle odd (still %0b)", $sampled(odd)));

  // a_par_hold. SRX-REQ-005 (MAS §6.3): a 0 on `in` leaves odd unchanged.
  // Fails if: odd changes without a 1 on `in` (a spurious count).
  // Cover: c_par_hold_zero, c_par_hold_one (a 0 with odd 0 and with odd 1).
  a_par_hold: assert property (@(posedge clk) seen_reset && !reset && !in |=> odd == $past(odd))
    else sva_fail($sformatf("%m: in=0 changed odd to %0b", $sampled(odd)));

  // ------------------------------------------------- antecedent coverage
  // Cover action blocks are not executed by this tool (toolchain.md rule 7);
  // the same conditions are counted and printed in this module's
  // SRX_SVA_COVER line.
  c_par_reset:         cover property (@(posedge clk) reset);
  c_par_reset_from_one: cover property (@(posedge clk) reset && odd);
  c_par_toggle_up:     cover property (@(posedge clk) seen_reset && !reset && in && !odd);
  c_par_toggle_down:   cover property (@(posedge clk) seen_reset && !reset && in && odd);
  c_par_hold_zero:     cover property (@(posedge clk) seen_reset && !reset && !in && !odd);
  c_par_hold_one:      cover property (@(posedge clk) seen_reset && !reset && !in && odd);

  int unsigned n_reset, n_reset_from_one, n_up, n_down, n_hold0, n_hold1;
  always @(posedge clk) begin
    if (reset) begin
      n_reset <= n_reset + 1;
      if (odd) n_reset_from_one <= n_reset_from_one + 1;
    end else if (seen_reset) begin
      if (in && !odd)  n_up    <= n_up + 1;
      if (in && odd)   n_down  <= n_down + 1;
      if (!in && !odd) n_hold0 <= n_hold0 + 1;
      if (!in && odd)  n_hold1 <= n_hold1 + 1;
    end
  end
  final $display("SRX_SVA_COVER [srx_parity_sva] par_reset=%0d par_reset_from_one=%0d par_toggle_up=%0d par_toggle_down=%0d par_hold_zero=%0d par_hold_one=%0d",
                 n_reset, n_reset_from_one, n_up, n_down, n_hold0, n_hold1);
endmodule

bind parity srx_parity_sva u_parity_sva (.*);
