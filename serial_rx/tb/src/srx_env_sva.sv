`timescale 1ns/1ps
// Stimulus contract checker: the environment rules every check in this
// bench relies on, checked on the DUT's own input pins. They are rules on
// the testbench (driver and clock), not on the DUT: a broken rule would make
// every cycle count and every sampled value elsewhere meaningless, so it is
// checked rather than assumed. Sources: MAS §10.1 and §3.1 (single
// synchronous clock), §6 diagram and §10.2 (the FSM is entered through
// reset), §5.2/§10.2 (synchronous reset and `in` sampled at the rising
// edge), and the timing contract in srx_if.sv (inputs applied 1 ns after a
// rising edge, so they are stable around every sampling edge). Bound into
// the DUT at the end of this file (no RTL edits).
//
// Each property comment gives: the rule and its source, what a failure
// means, and the antecedent cover (c_*) that proves it was exercised.
module srx_env_sva #(
  // This bench's clock period (tb_top) and srx_if drv_cb output skew; set
  // at the bind for another environment.
  parameter realtime PERIOD   = 10ns,
  parameter realtime DRV_SKEW = 1ns
) (
  input wire clk,
  input wire reset,
  input wire in
);
  `include "srx_sva_report.svh"


  bit      first_edge = 1'b1;   // no rising edge yet
  realtime last_rise;           // time of the last rising edge
  int unsigned n_drive, n_por, n_period, n_known;
  bit          seen_rst;        // a reset edge has been driven

  // a_env_por. MAS §6 diagram (the FSM is entered through "Reset") and
  // §10.2: the first rising edge sees reset high (power-on reset), so no
  // check ever starts from power-up values.
  // Fails if: the driver lets the DUT run before any reset.
  // Cover: c_env_por.
  a_env_por: assert property (@(posedge clk) first_edge |-> reset)
    else sva_fail($sformatf("%m: first rising edge with reset=%0b", $sampled(reset)));

  always @(posedge clk) begin
    if (first_edge && reset) n_por <= n_por + 1;
    first_edge <= 1'b0;
  end

  // The two timing checks below measure simulation time ($realtime) and an
  // input-change event, so they are simulation-only: compiled with
  // +define+SRX_ENV_TIMING (this bench, Makefile TBFLAGS). Without it the
  // module keeps only its clocked properties (a_env_por,
  // a_env_inputs_known), usable in emulation and formal tools.
  // They are immediate assertions in procedural blocks, not clocked
  // properties, on purpose: a time difference has no clocked form, and an
  // input change between edges is invisible to any clock.
`ifdef SRX_ENV_TIMING
  // a_env_period. MAS §3.1/§10.1 (one synchronous clock): every cycle is
  // the same length, so a count of cycles is a count of bit times.
  // Fails if: two rising edges are not one PERIOD apart.
  // Cover: c_env_period (every edge after the first is measured).
  always @(posedge clk) begin
    if (!first_edge) begin
      a_env_period: assert ($realtime - last_rise == PERIOD)
        else sva_fail($sformatf("%m: rising edges %0t apart (expected %0t)", $realtime - last_rise, PERIOD));
      n_period <= n_period + 1;
    end
    last_rise <= $realtime;
  end

  // a_env_drive_time. MAS §5.2/§10.2 (inputs sampled at the rising edge)
  // with the srx_if timing contract: `in` and `reset` change only DRV_SKEW
  // after a rising edge, never at the edge itself, so the DUT, the monitors
  // and these checkers all sample the same value. Event-driven (the
  // deliberate exception above): it runs on every input change.
  // Fails if: an input changes at a sampling edge or at any other time than
  // the contract's.
  // Cover: counted as env_drive= in the SRX_SVA_COVER line (every input
  // change after the first edge is timed; there is no clock to cover it on).
  always @(in or reset) begin
    if ($realtime > 0 && !first_edge) begin
      a_env_drive_time: assert ($realtime - last_rise == DRV_SKEW)
        else sva_fail($sformatf("%m: in/reset changed %0t after a rising edge (contract: %0t)",
                                $realtime - last_rise, DRV_SKEW));
      n_drive <= n_drive + 1;
    end
  end
`endif

  // a_env_inputs_known. MAS §5.1/§10.2 (reset and in are sampled at every
  // rising edge): from the first reset edge on, both DUT inputs are 0 or 1
  // at every edge.
  // Fails if: the driver leaves in or reset undriven (X or Z) after reset.
  // This simulator is 2-state, so an X cannot arise here; the assertion
  // carries the check to a 4-state simulator (testplan, Known gaps).
  // Cover: c_env_inputs_known (counted as env_known=).
  always @(posedge clk) begin
    if (reset) seen_rst <= 1'b1;
    if (seen_rst) begin
      a_env_inputs_known: assert (!$isunknown({reset, in}))
        else sva_fail($sformatf("%m: reset=%b in=%b unknown after the first reset", reset, in));
      n_known <= n_known + 1;
    end
  end

  // ------------------------------------------------- antecedent coverage
  // Cover action blocks are not executed by this tool (toolchain.md rule 7);
  // the same conditions are counted and printed in this module's
  // SRX_SVA_COVER line.
  c_env_por: cover property (@(posedge clk) first_edge && reset);
  c_env_period: cover property (@(posedge clk) !first_edge);
  c_env_inputs_known: cover property (@(posedge clk) seen_rst && !$isunknown({reset, in}));

  final $display("SRX_SVA_COVER [srx_env_sva] env_por=%0d env_period=%0d env_drive=%0d env_known=%0d",
                 n_por, n_period, n_drive, n_known);
endmodule

bind serial_dp srx_env_sva #(.PERIOD(10ns), .DRV_SKEW(1ns)) u_env_sva (.*);
