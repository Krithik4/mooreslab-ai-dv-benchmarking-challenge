`timescale 1ns/1ps
// Weight-register assertions for weighted_round_robin (tier 2, MAS §6.1,
// §11.1), bound into the DUT by wrr_sva_bind.sv (no RTL edits). They read
// the update pins and the debug-visible weight register (MAS §8.1/§14.1:
// prio_reg): prio_upt writes prio into prio_reg[prio_id] at any time,
// including with ack or in a refill cycle, and nothing else changes a weight
// except a reset sampled at an edge. How a written weight reaches the
// credits is wrr_credit_sva's a_refill (D4); the reset values are
// wrr_reset_sva's.
// Two deliberate overlaps keep the pin-only checker usable on a DUT without
// visible internals: a_select (wrr_select_sva) restates wrr_pin_sva's grant
// rules against the internal pointer, and wrr_pin_sva's a_wait_bounded
// restates a_wait_total (wrr_select_sva) from the pins alone.
//
// Reset handling (ARB-REQ-012/013, MAS §10.2 "reset synchronously"): no
// property uses `disable iff (rst)`, which is evaluated asynchronously and
// would hide a reset pulse between edges. Every property is qualified by rst
// as sampled at the clock edge:
//   next-state rules:   (!rst && <cond>, locals) |-> ##1 (<next state>)
// A reset sampled at the next edge does not excuse the next state: the reset
// is synchronous, so at that edge the state still follows these rules. The
// one exception is the waived ARB-BUG-001 signature (see waive_bug001
// below): |-> ##1 ((rst && waive_bug001 && <register at reset value>) || <next state>).
// A reset pulse that no edge samples fails a_prio_frame (that is how
// ARB-BUG-001 shows up here). "|-> ##1 (a || b)" is used because
// "|=> (a || b)" never fails in this tool (probe case or_consequent_next,
// toolchain.md rule 6).
module wrr_prio_sva #(
  parameter int N          = 32,
  parameter int PRIORITY_W = 4,
  parameter int ID_BITS    = $clog2(N)
) (
  input wire                   clk,
  input wire                   rst,
  input wire                   ack,
  input logic [N-1:0]          gnt_w,
  input wire [PRIORITY_W-1:0]  prio,
  input wire [ID_BITS-1:0]     prio_id,
  input wire                   prio_upt,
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

  // ARB-BUG-001 (docs/bugs.md): this RTL's reset acts before the edge that
  // samples rst, so at that edge the state is already at its reset value
  // instead of following the next-state rules below (MAS §10.2: synchronous).
  // No rule here excuses a reset by itself. Only with +waive_ARB_BUG_001, and
  // only for that exact signature (rst sampled at the consequent edge and the
  // checked register already at its reset value), is the consequent accepted;
  // wrr_reset_sva counts the waived reset edges (a_reset_is_sync,
  // waived_bug001=). Without the plusarg every such edge fails.
  bit waive_bug001 = $test$plusargs("waive_ARB_BUG_001");

  // Packed copy of the weight array, so $past applies to it (this tool takes
  // $past of packed values only), and a slice of it for messages.
  logic [N*PRIORITY_W-1:0] prio_vec;
  always_comb
    for (int i = 0; i < N; i++) prio_vec[i*PRIORITY_W +: PRIORITY_W] = prio_reg[i];
  function automatic logic [PRIORITY_W-1:0] prio_at(logic [N*PRIORITY_W-1:0] pv, int unsigned idx);
    return pv[idx*PRIORITY_W +: PRIORITY_W];
  endfunction

  // ARB-REQ-009 (MAS §6.1): prio_upt writes prio into prio_reg[prio_id].
  property p_prio_write;
    logic [ID_BITS-1:0]    id;
    logic [PRIORITY_W-1:0] v;
    @(posedge clk) (!rst && prio_upt, id = prio_id, v = prio) |-> ##1 ((rst && waive_bug001 && prio_reg[id] == '0) || prio_reg[id] == v);
  endproperty
  // a_prio_write
  //   Intent:   prio_upt writes prio into prio_reg[prio_id].
  //   Spec:     ARB-REQ-009/010; MAS §6.1, §11.1.
  //   Fails if: prio_reg[prio_id] after the edge differs from prio.
  //   Cover:    c_prio_write, c_upt_with_ack, c_upt_with_stall, c_upt_in_refill.
  a_prio_write: assert property (p_prio_write)
    else sva_fail($sformatf("%m: prio_reg[%0d]=%0d, expected the written %0d",
                            $past(prio_id), prio_at($sampled(prio_vec), $past(prio_id)), $past(prio)));

  for (genvar i = 0; i < N; i++) begin : g_prio
    // ARB-REQ-009/012/013 frame condition: a weight changes only through
    // prio_upt for that index, or through a reset sampled at an edge.
    property p_prio_frame;
      logic [PRIORITY_W-1:0] p;
      @(posedge clk) (!rst && !(prio_upt && prio_id == ID_BITS'(i)), p = prio_reg[i])
        |-> ##1 ((rst && waive_bug001 && prio_reg[i] == '0) || prio_reg[i] == p);
    endproperty
    // a_prio_frame
    //   Intent:   a weight changes only through prio_upt for its index or a reset edge.
    //   Spec:     ARB-REQ-009/012/013; MAS §6.1, §10.2.
    //   Fails if: prio_reg[i] changes with no update to i and no reset at an edge.
    //   Cover:    c_prio_held[i].
    a_prio_frame: assert property (p_prio_frame)
      else sva_fail($sformatf("%m: prio_reg[%0d] changed %0d -> %0d without an update or a reset edge",
                              i, prio_at($past(prio_vec), i), $sampled(prio_reg[i])));
    // Antecedent of a_prio_frame doing work: a nonzero programmed weight
    // held across an edge with no update to it and no reset (a frame
    // violation would show as a change of a nonzero value).
    c_prio_held: cover property (@(posedge clk)
        (!rst && prio_reg[i] != '0 && !(prio_upt && prio_id == ID_BITS'(i))) ##1 !rst);
  end

  // ------------------------------------------------- antecedent coverage
  // Cover properties for this module's antecedents (MAS §6.1 "can coincide
  // with ack", §11.1 "at any time"). Their action blocks are not executed by
  // this tool, so the same conditions are also counted by plain clocked
  // counters, printed at the end of every run (WRR_SVA_COVER).
  //   prio_write        a_prio_write
  //   upt_with_ack      a_prio_write during a consumed grant
  //   upt_with_stall    a_prio_write during a grant held without ack
  //   upt_in_refill     a_prio_write in a no-grant (refill) cycle
  c_prio_write:     cover property (@(posedge clk) !rst && prio_upt);
  c_upt_with_ack:   cover property (@(posedge clk) !rst && prio_upt && ack && gnt_w != '0);
  c_upt_with_stall: cover property (@(posedge clk) !rst && prio_upt && !ack && gnt_w != '0);
  c_upt_in_refill:  cover property (@(posedge clk) !rst && prio_upt && gnt_w == '0);

  int unsigned n_prio_write, n_upt_with_ack, n_upt_with_stall, n_upt_in_refill;
  always @(posedge clk) if (!rst && prio_upt) begin
    n_prio_write <= n_prio_write + 1;
    if (gnt_w != '0 && ack)  n_upt_with_ack   <= n_upt_with_ack + 1;
    if (gnt_w != '0 && !ack) n_upt_with_stall <= n_upt_with_stall + 1;
    if (gnt_w == '0)         n_upt_in_refill  <= n_upt_in_refill + 1;
  end
  final $display("WRR_SVA_COVER %m prio_write=%0d upt_with_ack=%0d upt_with_stall=%0d upt_in_refill=%0d",
                 n_prio_write, n_upt_with_ack, n_upt_with_stall, n_upt_in_refill);
endmodule
