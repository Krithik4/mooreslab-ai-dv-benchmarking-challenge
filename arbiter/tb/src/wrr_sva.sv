`timescale 1ns/1ps
// Assertions for weighted_round_robin, bound into the DUT (no RTL edits).
// Port connections use .* so the internal state listed in MAS §8.1/§14.1 as
// debug-visible (pointer_r, credit_r, prio_reg) is checked directly.
// All properties are clocked on the rising edge and disabled during reset;
// the reset values themselves are checked by a_reset_values.
module wrr_sva #(
  parameter int N          = 32,
  parameter int PRIORITY_W = 4,
  parameter int ID_BITS    = $clog2(N),
  parameter int CREDIT_W   = 8
) (
  input wire                  clk,
  input wire                  rst,
  input wire [N-1:0]          req,
  input wire                  ack,
  input logic [N-1:0]         gnt_w,
  input logic [ID_BITS-1:0]   gnt_id,
  input wire [PRIORITY_W-1:0] prio,
  input wire [ID_BITS-1:0]    prio_id,
  input wire                  prio_upt,
  input logic [ID_BITS-1:0]   pointer_r,
  input logic [CREDIT_W-1:0]  credit_r [N-1:0],
  input logic [PRIORITY_W-1:0] prio_reg [N-1:0]
);

  // Failures go to the UVM report server as UVM_ERROR (id WRR_SVA), so every
  // checker reports and the test's end-of-test check fails the run. A plain
  // $error would stop the simulation at the first failure.
  function automatic void sva_fail(string msg);
    uvm_pkg::uvm_report_error("WRR_SVA", msg, uvm_pkg::UVM_NONE);
  endfunction

  // ---------------------------------------------------------------- grant
  // ARB-REQ-001 (MAS §5, §7.2): at most one grant, and gnt_id names it.
  a_gnt_onehot0: assert property (@(posedge clk) disable iff (rst) $onehot0(gnt_w))
    else sva_fail($sformatf("a_gnt_onehot0: gnt_w=%h", gnt_w));
  a_gnt_id_match: assert property (@(posedge clk) disable iff (rst) gnt_w != '0 |-> gnt_w[gnt_id])
    else sva_fail($sformatf("a_gnt_id_match: gnt_w=%h gnt_id=%0d", gnt_w, gnt_id));

  // ARB-REQ-002 (MAS §6.3): only a requesting requestor with credit is granted.
  a_gnt_to_requestor: assert property (@(posedge clk) disable iff (rst) gnt_w != '0 |-> req[gnt_id])
    else sva_fail($sformatf("a_gnt_to_requestor: gnt_id=%0d req=%h", gnt_id, req));
  a_gnt_has_credit: assert property (@(posedge clk) disable iff (rst) gnt_w != '0 |-> credit_r[gnt_id] != '0)
    else sva_fail($sformatf("a_gnt_has_credit: gnt_id=%0d", gnt_id));

  // Note: "|-> ##1 (a || b)" is used instead of the equivalent "|=> (a || b)",
  // which this tool never fails (probe case or_consequent_next).

  // ARB-REQ-008 (MAS §9.2 worst case 2 cycles, §16.1 progress): a cycle with
  // requests but no grant refills every credit, so the next cycle grants.
  a_progress_after_refill: assert property (@(posedge clk) disable iff (rst)
      (req != '0 && gnt_w == '0) |-> ##1 (req == '0 || gnt_w != '0))
    else sva_fail($sformatf("a_progress_after_refill: req=%h but no grant after refill", req));

  // ARB-REQ-006 (D3): without ack the grant is held while requests are unchanged.
  a_hold_without_ack: assert property (@(posedge clk) disable iff (rst)
      (gnt_w != '0 && !ack) |-> ##1 (req != $past(req) || gnt_w == $past(gnt_w)))
    else sva_fail($sformatf("a_hold_without_ack: grant moved from %h to %h without ack", $past(gnt_w), gnt_w));
  a_state_frozen_without_ack: assert property (@(posedge clk) disable iff (rst)
      (gnt_w != '0 && !ack) |=> $stable(pointer_r))
    else sva_fail("a_state_frozen_without_ack: pointer moved without ack");

  // ARB-REQ-004/005 (MAS §6.2, §6.3): a consumed grant takes one credit from
  // the winner and moves the pointer just past it.
  property p_consume;
    logic [ID_BITS-1:0]  g;
    logic [CREDIT_W-1:0] c;
    @(posedge clk) disable iff (rst)
      (gnt_w != '0 && ack, g = gnt_id, c = credit_r[gnt_id])
      |=> (credit_r[g] == c - 1'b1) && (pointer_r == ID_BITS'((32'(g) + 1) % N));
  endproperty
  a_consume: assert property (p_consume) else sva_fail("a_consume: credit/pointer update wrong");

  // ARB-REQ-007/010 (MAS §6.2, D4): a refill sets credit[i] = prio[i] + 1,
  // using a weight written in the same cycle.
  for (genvar i = 0; i < N; i++) begin : g_refill
    property p_refill;
      logic [PRIORITY_W-1:0] p;
      @(posedge clk) disable iff (rst)
        (gnt_w == '0, p = (prio_upt && prio_id == ID_BITS'(i)) ? prio : prio_reg[i])
        |=> credit_r[i] == CREDIT_W'(p) + 1'b1;
    endproperty
    a_refill: assert property (p_refill) else sva_fail($sformatf("a_refill[%0d]: credit=%0d", i, credit_r[i]));
  end

  // ARB-REQ-009 (MAS §6.1): prio_upt writes prio into prio_reg[prio_id].
  property p_prio_write;
    logic [ID_BITS-1:0]    id;
    logic [PRIORITY_W-1:0] v;
    @(posedge clk) disable iff (rst) (prio_upt, id = prio_id, v = prio) |=> prio_reg[id] == v;
  endproperty
  a_prio_write: assert property (p_prio_write) else sva_fail("a_prio_write: weight not written");

  // ARB-REQ-014/015 (MAS §16.1).
  a_pointer_range: assert property (@(posedge clk) disable iff (rst) 32'(pointer_r) < N)
    else sva_fail($sformatf("a_pointer_range: pointer_r=%0d", pointer_r));
  a_prio_id_range: assert property (@(posedge clk) disable iff (rst) prio_upt |-> 32'(prio_id) < N)
    else sva_fail($sformatf("a_prio_id_range: prio_id=%0d", prio_id));

  // ARB-REQ-012 (MAS §10.3): state after a reset edge.
  function automatic bit state_is_reset();
    for (int i = 0; i < N; i++)
      if (credit_r[i] != CREDIT_W'(1) || prio_reg[i] != '0) return 0;
    return pointer_r == '0;
  endfunction
  a_reset_values: assert property (@(posedge clk) rst |=> state_is_reset())
    else sva_fail("a_reset_values: state not at reset values after reset");

  // ------------------------------------------------- antecedent coverage
  // Cover properties for the key antecedents. Their action blocks are not
  // executed by this tool, so the same conditions are also counted by plain
  // clocked counters, printed at the end of every run: a zero count means
  // the corresponding assertions were never exercised (vacuous).
  c_refill_with_req:   cover property (@(posedge clk) disable iff (rst) req != '0 && gnt_w == '0);
  c_stall:             cover property (@(posedge clk) disable iff (rst) gnt_w != '0 && !ack);
  c_consume:           cover property (@(posedge clk) disable iff (rst) gnt_w != '0 && ack);
  c_upt_with_ack:      cover property (@(posedge clk) disable iff (rst) prio_upt && ack && gnt_w != '0);
  c_upt_in_refill:     cover property (@(posedge clk) disable iff (rst) prio_upt && gnt_w == '0);
  c_ack_without_grant: cover property (@(posedge clk) disable iff (rst) ack && gnt_w == '0);
  c_pointer_wrap:      cover property (@(posedge clk) disable iff (rst) pointer_r < $past(pointer_r));
  c_reset_with_req:    cover property (@(posedge clk) rst && req != '0);

  int unsigned n_refill_with_req, n_stall, n_consume, n_upt_with_ack, n_upt_in_refill,
               n_ack_without_grant, n_pointer_wrap, n_reset_with_req;
  logic [ID_BITS-1:0] pointer_q;
  always @(posedge clk) begin
    if (rst) begin
      if (req != '0) n_reset_with_req <= n_reset_with_req + 1;
    end else begin
      if (req != '0 && gnt_w == '0)       n_refill_with_req   <= n_refill_with_req + 1;
      if (gnt_w != '0 && !ack)            n_stall             <= n_stall + 1;
      if (gnt_w != '0 && ack)             n_consume           <= n_consume + 1;
      if (prio_upt && ack && gnt_w != '0) n_upt_with_ack      <= n_upt_with_ack + 1;
      if (prio_upt && gnt_w == '0)        n_upt_in_refill     <= n_upt_in_refill + 1;
      if (ack && gnt_w == '0)             n_ack_without_grant <= n_ack_without_grant + 1;
      if (pointer_r < pointer_q)          n_pointer_wrap      <= n_pointer_wrap + 1;
    end
    pointer_q <= pointer_r;
  end

  final $display("WRR_SVA_COVER refill_with_req=%0d stall=%0d consume=%0d upt_with_ack=%0d upt_in_refill=%0d ack_without_grant=%0d pointer_wrap=%0d reset_with_req=%0d",
                 n_refill_with_req, n_stall, n_consume, n_upt_with_ack, n_upt_in_refill,
                 n_ack_without_grant, n_pointer_wrap, n_reset_with_req);
endmodule
