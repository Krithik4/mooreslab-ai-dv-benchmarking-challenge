`timescale 1ns/1ps
// Reset assertions for weighted_round_robin (tier 2, MAS §10.2, §10.3),
// bound into the DUT by wrr_sva_bind.sv (no RTL edits). They read rst, the
// inputs that may coincide with it, and the debug-visible state (MAS
// §8.1/§14.1: pointer_r, credit_r, prio_reg): after a reset sampled at a
// clock edge the pointer is 0, every credit 1 and every weight 0, whatever
// req, ack or prio_upt did in that cycle (D10). A reset pulse that rises and
// falls between two edges is counted here (ARB-REQ-013; MAS §10.2 says the
// reset is synchronous, so no edge may see it). What such a pulse does to
// the state is caught by the next-state rules of the other tier-2 modules
// (ARB-BUG-001). a_reset_is_sync checks the reset timing itself: a reset
// sampled at an edge must not have acted before that edge.
module wrr_reset_sva #(
  parameter int N          = 32,
  parameter int PRIORITY_W = 4,
  parameter int ID_BITS    = $clog2(N),
  parameter int CREDIT_W   = 8
) (
  input wire                   clk,
  input wire                   rst,
  input wire [N-1:0]           req,
  input wire                   ack,
  input wire [N-1:0]           gnt_w,
  input wire                   prio_upt,
  input logic [ID_BITS-1:0]    pointer_r,
  input logic [CREDIT_W-1:0]   credit_r [N-1:0],
  input logic [PRIORITY_W-1:0] prio_reg [N-1:0]
);

  // Reporting as in the other tier-2 modules: $error by default (no UVM
  // dependency; `make sva-lint` compiles it that way), UVM_ERROR id WRR_SVA
  // when the testbench build defines WRR_SVA_UVM. +wrr_sva_silent
  // (checker-efficacy runs only) suppresses reports; announced at time 0
  // (WRR_SVA_MODE); such a run never passes.
  bit sva_silent = $test$plusargs("wrr_sva_silent");
  initial if (sva_silent)
    $display("WRR_SVA_MODE %m: +wrr_sva_silent: assertion failures are not reported (checker-efficacy runs only; such a run never passes)");
  function automatic void sva_fail(string msg);
    if (sva_silent) return;
`ifdef WRR_SVA_UVM
    uvm_pkg::uvm_report_error("WRR_SVA", msg, uvm_pkg::UVM_NONE);
`else
    $error("WRR_SVA %s", msg);
`endif
  endfunction

  // Packed copies of the credit and weight arrays, so the whole state can be
  // passed to state_is_reset() as sampled arguments.
  logic [N*CREDIT_W-1:0]   credit_vec;
  logic [N*PRIORITY_W-1:0] prio_vec;
  always_comb
    for (int i = 0; i < N; i++) begin
      credit_vec[i*CREDIT_W +: CREDIT_W]   = credit_r[i];
      prio_vec[i*PRIORITY_W +: PRIORITY_W] = prio_reg[i];
    end

  // ARB-REQ-012 (MAS §10.3): state after a reset edge, whatever ack/prio_upt did.
  // The state is passed in as arguments, so the property samples it in the
  // Preponed region like any other operand (no read of live signals).
  function automatic bit state_is_reset(logic [ID_BITS-1:0] ptr, logic [N*CREDIT_W-1:0] cv,
                                        logic [N*PRIORITY_W-1:0] pv);
    for (int i = 0; i < N; i++)
      if (cv[i*CREDIT_W +: CREDIT_W] != CREDIT_W'(1) || pv[i*PRIORITY_W +: PRIORITY_W] != '0) return 0;
    return ptr == '0;
  endfunction
  function automatic string first_non_reset(logic [N*CREDIT_W-1:0] cv, logic [N*PRIORITY_W-1:0] pv);
    for (int i = 0; i < N; i++)
      if (cv[i*CREDIT_W +: CREDIT_W] != CREDIT_W'(1) || pv[i*PRIORITY_W +: PRIORITY_W] != '0)
        return $sformatf("credit[%0d]=%0d prio[%0d]=%0d", i, cv[i*CREDIT_W +: CREDIT_W],
                         i, pv[i*PRIORITY_W +: PRIORITY_W]);
    return "all credits 1, all weights 0";
  endfunction
  // a_reset_values
  //   Intent:   after a reset edge the state is the reset state, whatever req, ack or prio_upt did.
  //   Spec:     ARB-REQ-012; D10; MAS §10.2, §10.3.
  //   Fails if: pointer, any credit or any weight differs from 0/1/0 after a reset edge.
  //   Cover:    c_reset, c_reset_with_req, c_reset_with_ack, c_reset_with_upt.
  a_reset_values: assert property (@(posedge clk) rst |-> ##1 state_is_reset(pointer_r, credit_vec, prio_vec))
    else sva_fail($sformatf("%m: state not at reset values after a reset edge: pointer_r=%0d (expected 0), %s",
                            $sampled(pointer_r), first_non_reset($sampled(credit_vec), $sampled(prio_vec))));

  // a_reset_is_sync
  //   Intent:   the reset is synchronous: at the first edge that samples rst
  //             the state still follows the previous edge's next-state rules.
  //   Spec:     ARB-REQ-012/013; MAS §10.2 ("synchronous reset").
  //   How:      after a cycle with a grant, no prio_upt and a state that is
  //             not the reset state, those rules cannot give the reset state
  //             (a stalled grant freezes the state; a consumed grant lowers
  //             one credit, and a credit of 2 needs a weight of at least 1, so
  //             not all weights are 0). So the reset state at the next edge
  //             can only come from a reset that acted before that edge.
  //   Fails if: the state jumps to the reset values at the first edge that
  //             samples rst (ARB-BUG-001: the reset is asynchronous).
  //             With +waive_ARB_BUG_001 this exact signature is counted
  //             (waived_bug001=) instead; the escapes of the other tier-2
  //             modules depend on the same plusarg.
  //   Cover:    c_reset_after_grant.
  bit waive_bug001 = $test$plusargs("waive_ARB_BUG_001");
  a_reset_is_sync: assert property (@(posedge clk)
      (!rst && gnt_w != '0 && !prio_upt && !state_is_reset(pointer_r, credit_vec, prio_vec))
        |-> ##1 (waive_bug001 || !rst || !state_is_reset(pointer_r, credit_vec, prio_vec)))
    else sva_fail($sformatf("%m: state at the reset values at the first edge that samples rst: the reset acted before the edge (MAS §10.2 synchronous; ARB-BUG-001)"));

  // ------------------------------------------------- antecedent coverage
  // Cover properties for a_reset_values' antecedent, alone and with each
  // input that the reset must override (D10). Their action blocks are not
  // executed by this tool, so the same conditions are also counted by plain
  // clocked counters, printed at the end of every run (WRR_SVA_COVER).
  c_reset:          cover property (@(posedge clk) rst);
  c_reset_with_req: cover property (@(posedge clk) rst && req != '0);
  c_reset_with_ack: cover property (@(posedge clk) rst && ack);
  c_reset_with_upt: cover property (@(posedge clk) rst && prio_upt);
  // a_reset_is_sync's antecedent followed by a reset edge.
  bit sync_ante_q;
  c_reset_after_grant: cover property (@(posedge clk) sync_ante_q && rst);

  int unsigned n_reset, n_reset_with_req, n_reset_with_ack, n_reset_with_upt;
  int unsigned n_reset_after_grant, n_waived_bug001;
  always @(posedge clk) begin
    if (rst) begin
      n_reset <= n_reset + 1;
      if (req != '0) n_reset_with_req <= n_reset_with_req + 1;
      if (ack)       n_reset_with_ack <= n_reset_with_ack + 1;
      if (prio_upt)  n_reset_with_upt <= n_reset_with_upt + 1;
      if (sync_ante_q) begin
        n_reset_after_grant <= n_reset_after_grant + 1;
        // The waived ARB-BUG-001 signature of a_reset_is_sync.
        if (waive_bug001 && state_is_reset(pointer_r, credit_vec, prio_vec))
          n_waived_bug001 <= n_waived_bug001 + 1;
      end
    end
    sync_ante_q <= !rst && gnt_w != '0 && !prio_upt && !state_is_reset(pointer_r, credit_vec, prio_vec);
  end

  // ARB-REQ-013 (MAS §10.2 synchronous reset): a reset pulse that rises and
  // falls between two rising clock edges. The edge-sampled monitor cannot
  // see it, so it is counted here from the pin's own events (rst_glitch= on
  // the WRR_SVA_COVER line; wrr_reset_glitch_test drives it). Each one is
  // also printed when it happens (WRR_RST_GLITCH): a run that fails ends
  // through $fatal, which skips the final blocks and so the COVER line.
  bit          rst_rose_since_edge;
  int unsigned n_rst_glitch;
  always @(posedge rst) rst_rose_since_edge = 1'b1;
  always @(posedge clk) rst_rose_since_edge = 1'b0;
  always @(negedge rst) if (rst_rose_since_edge) begin
    n_rst_glitch++;
    $display("WRR_RST_GLITCH %m: reset pulse #%0d rose and fell between two clock edges (t=%0t)", n_rst_glitch, $time);
  end

  final $display("WRR_SVA_COVER %m reset=%0d reset_with_req=%0d reset_with_ack=%0d reset_with_upt=%0d reset_after_grant=%0d rst_glitch=%0d waived_bug001=%0d",
                 n_reset, n_reset_with_req, n_reset_with_ack, n_reset_with_upt, n_reset_after_grant, n_rst_glitch, n_waived_bug001);
endmodule
