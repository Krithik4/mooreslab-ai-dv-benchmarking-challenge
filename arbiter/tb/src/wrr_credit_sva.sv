`timescale 1ns/1ps
// Credit assertions for weighted_round_robin (tier 2, MAS §6.2), bound into
// the DUT by wrr_sva_bind.sv (no RTL edits). They read the pins and the
// debug-visible credit and weight registers (MAS §8.1/§14.1: credit_r,
// prio_reg): a consumed grant takes one credit from the winner and no other,
// a stalled grant changes no credit, and a refill loads every credit with
// its weight + 1, including a weight written in that cycle (D4).
// Selection and the pointer are wrr_select_sva's, weight writes
// wrr_prio_sva's, reset values wrr_reset_sva's, and the rules on the pins
// alone wrr_pin_sva's. Two overlaps are deliberate, so the pin-only checker
// stays usable without DUT internals: a_select restates wrr_pin_sva's grant
// rules against the internal pointer, and wrr_pin_sva's a_wait_bounded
// restates a_wait_total from the pins alone.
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
// A reset pulse that no edge samples fails these rules too.
// "|-> ##1 (a || b)" is used because "|=> (a || b)" never fails in this tool
// (probe case or_consequent_next, toolchain.md rule 6).
module wrr_credit_sva #(
  parameter int N          = 32,
  parameter int PRIORITY_W = 4,
  parameter int ID_BITS    = $clog2(N),
  parameter int CREDIT_W   = 8
) (
  input wire                   clk,
  input wire                   rst,
  input wire [N-1:0]           req,
  input wire                   ack,
  input logic [N-1:0]          gnt_w,
  input logic [ID_BITS-1:0]    gnt_id,
  input wire [PRIORITY_W-1:0]  prio,
  input wire [ID_BITS-1:0]     prio_id,
  input wire                   prio_upt,
  input logic [CREDIT_W-1:0]   credit_r [N-1:0],
  input logic [PRIORITY_W-1:0] prio_reg [N-1:0]
);

  // Failures are $error by default, so the checker has no package dependency
  // and can be reused without UVM (formal tools, another testbench; `make
  // sva-lint` compiles it that way). This testbench's Makefile adds
  // +define+WRR_SVA_UVM: failures then go to the UVM report server as
  // UVM_ERROR (id WRR_SVA), so every checker reports and the test's
  // end-of-test check fails the run.
  // +wrr_sva_silent (checker-efficacy runs only, scripts/mutate.py): failures
  // are not reported, so a mutant run shows what the scoreboard catches on its
  // own. Announced at time 0 (WRR_SVA_MODE); such a run never passes.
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
  localparam logic [N*CREDIT_W-1:0] CREDIT_RESET_VEC = {N{CREDIT_W'(1)}};

  // ARB-REQ-017 (MAS §15 "CREDIT_W must be wide enough to handle expected
  // max weights"): a refill loads prio + 1 <= 2**PRIORITY_W, which must fit
  // in CREDIT_W bits, or the credit wraps and a_refill / the scoreboard
  // would report a weight error that is really a configuration error.
  // Checked once at start (make cfg-check, configuration badcw).
  initial if (CREDIT_W < $clog2((1 << PRIORITY_W) + 1))
    $fatal(1, "WRR_CFG %m: CREDIT_W=%0d cannot hold a refill of 2**PRIORITY_W=%0d (MAS §15)",
           CREDIT_W, 1 << PRIORITY_W);

  // Packed copies of the credit and weight arrays, so $stable and $past
  // apply to them (this tool takes $past of packed values only).
  logic [N*CREDIT_W-1:0]   credit_vec;
  logic [N*PRIORITY_W-1:0] prio_vec;
  always_comb
    for (int i = 0; i < N; i++) begin
      credit_vec[i*CREDIT_W +: CREDIT_W]   = credit_r[i];
      prio_vec[i*PRIORITY_W +: PRIORITY_W] = prio_reg[i];
    end
  function automatic logic [CREDIT_W-1:0] credit_at(logic [N*CREDIT_W-1:0] cv, int unsigned idx);
    return cv[idx*CREDIT_W +: CREDIT_W];
  endfunction
  function automatic logic [PRIORITY_W-1:0] prio_at(logic [N*PRIORITY_W-1:0] pv, int unsigned idx);
    return pv[idx*PRIORITY_W +: PRIORITY_W];
  endfunction

  // ARB-REQ-006 frame condition (MAS §6.2, D3/FD-4): a stalled cycle changes
  // no credit. (The pointer half is a_pointer_frozen_without_ack in wrr_select_sva.)
  // a_credit_frozen_without_ack
  //   Intent:   a stalled cycle changes no credit.
  //   Spec:     ARB-REQ-006; D3/FD-4; MAS §6.2.
  //   Fails if: any credit changes after a grant without ack.
  //   Cover:    c_stall.
  a_credit_frozen_without_ack: assert property (@(posedge clk)
      (!rst && gnt_w != '0 && !ack) |-> ##1 ((rst && waive_bug001 && credit_vec == CREDIT_RESET_VEC) || $stable(credit_vec)))
    else sva_fail($sformatf("%m: credit changed without ack: granted id %0d credit %0d -> %0d (expected %0d)",
                            $past(gnt_id), credit_at($past(credit_vec), $past(gnt_id)),
                            credit_at($sampled(credit_vec), $past(gnt_id)), credit_at($past(credit_vec), $past(gnt_id))));

  // ARB-REQ-005 (MAS §6.2): a consumed grant takes one credit from the winner.
  property p_consume_credit;
    logic [ID_BITS-1:0]  g;
    logic [CREDIT_W-1:0] c;
    @(posedge clk) (!rst && gnt_w != '0 && ack, g = gnt_id, c = credit_r[gnt_id])
      |-> ##1 ((rst && waive_bug001 && credit_r[g] == CREDIT_W'(1)) || credit_r[g] == c - 1'b1);
  endproperty
  // a_consume_credit
  //   Intent:   a consumed grant takes exactly one credit from the winner.
  //   Spec:     ARB-REQ-005; MAS §6.2.
  //   Fails if: after ack the winner's credit is not one less.
  //   Cover:    c_consume.
  a_consume_credit: assert property (p_consume_credit)
    else sva_fail($sformatf("%m: after consuming id %0d: credit=%0d, expected %0d",
                            $past(gnt_id), credit_at($sampled(credit_vec), $past(gnt_id)),
                            credit_at($past(credit_vec), $past(gnt_id)) - 1'b1));

  for (genvar i = 0; i < N; i++) begin : g_credit
    // ARB-REQ-005 frame condition: a consumed grant leaves every other credit unchanged.
    property p_consume_frame;
      logic [CREDIT_W-1:0] c;
      @(posedge clk) (!rst && gnt_w != '0 && ack && gnt_id != ID_BITS'(i), c = credit_r[i])
        |-> ##1 ((rst && waive_bug001 && credit_r[i] == CREDIT_W'(1)) || credit_r[i] == c);
    endproperty
    // Requestor i's own grant consumed (the antecedent of a_consume_credit for each index).
    c_consume_id: cover property (@(posedge clk) !rst && gnt_w[i] && ack);
    // The antecedent of a_consume_frame[i] doing work: another requestor's
    // grant is consumed while i holds credit (a frame violation would show
    // as a change of that nonzero credit).
    c_consume_other: cover property (@(posedge clk) !rst && gnt_w != '0 && ack && gnt_id != ID_BITS'(i)
                                     && credit_r[i] != '0);
    // a_consume_frame
    //   Intent:   a consumed grant leaves every other credit unchanged.
    //   Spec:     ARB-REQ-005; MAS §6.2.
    //   Fails if: credit[i] of a non-winner changes on a consume cycle.
    //   Cover:    c_consume_other[i].
    a_consume_frame: assert property (p_consume_frame)
      else sva_fail($sformatf("%m: credit[%0d] changed %0d -> %0d while id %0d was consumed",
                              i, credit_at($past(credit_vec), i), $sampled(credit_r[i]), $past(gnt_id)));

    // ARB-REQ-007/010 (MAS §6.2, D4): a refill sets credit[i] = prio[i] + 1,
    // using a weight written in the same cycle.
    property p_refill;
      logic [PRIORITY_W-1:0] p;
      @(posedge clk) (!rst && gnt_w == '0, p = (prio_upt && prio_id == ID_BITS'(i)) ? prio : prio_reg[i])
        |-> ##1 ((rst && waive_bug001 && credit_r[i] == CREDIT_W'(1)) || credit_r[i] == CREDIT_W'(p) + 1'b1);
    endproperty
    // ARB-REQ-007 (MAS §6.2 "all credits are replenished"): a refill while
    // requestor i is not requesting and holds part of its quota: the leftover
    // credit is replaced by prio+1, not kept or added to.
    c_refill_leftover: cover property (@(posedge clk) !rst && req != '0 && gnt_w == '0 && !req[i]
                                       && credit_r[i] != '0 && credit_r[i] < CREDIT_W'(prio_reg[i]) + 1'b1);
    // a_refill
    //   Intent:   a refill sets credit[i] to prio[i]+1, including a weight written in that cycle.
    //   Spec:     ARB-REQ-007/010; D4; MAS §6.2, §7.1, §8.2.
    //   Fails if: credit[i] after a refill cycle is not prio+1.
    //   Cover:    c_refill_with_req, c_upt_in_refill, c_refill_leftover[i].
    a_refill: assert property (p_refill)
      else sva_fail($sformatf("%m: credit[%0d]=%0d after refill, expected %0d (weight %0d%s)",
                              i, $sampled(credit_r[i]),
                              32'(($past(prio_upt) && $past(prio_id) == ID_BITS'(i)) ? $past(prio) : prio_at($past(prio_vec), i)) + 1,
                              ($past(prio_upt) && $past(prio_id) == ID_BITS'(i)) ? $past(prio) : prio_at($past(prio_vec), i),
                              ($past(prio_upt) && $past(prio_id) == ID_BITS'(i)) ? ", written in the refill cycle" : ""));
  end

  // ------------------------------------------------- antecedent coverage
  // Cover properties for this module's antecedents. Their action blocks are
  // not executed by this tool, so the same conditions are also counted by
  // plain clocked counters, printed at the end of every run (WRR_SVA_COVER):
  // a zero count means the corresponding assertions were never exercised.
  //   consume          a_consume_credit, a_consume_frame
  //   stall            a_credit_frozen_without_ack
  //   refill_with_req  a_refill (a refill with requests pending)
  //   upt_in_refill    a_refill with a weight written in the refill cycle (D4)
  c_consume:         cover property (@(posedge clk) !rst && gnt_w != '0 && ack);
  c_stall:           cover property (@(posedge clk) !rst && gnt_w != '0 && !ack);
  c_refill_with_req: cover property (@(posedge clk) !rst && req != '0 && gnt_w == '0);
  c_upt_in_refill:   cover property (@(posedge clk) !rst && prio_upt && gnt_w == '0);

  int unsigned n_consume, n_stall, n_refill_with_req, n_upt_in_refill;
  always @(posedge clk) if (!rst) begin
    if (gnt_w != '0 && ack)        n_consume         <= n_consume + 1;
    if (gnt_w != '0 && !ack)       n_stall           <= n_stall + 1;
    if (req != '0 && gnt_w == '0)  n_refill_with_req <= n_refill_with_req + 1;
    if (prio_upt && gnt_w == '0)   n_upt_in_refill   <= n_upt_in_refill + 1;
  end
  final $display("WRR_SVA_COVER %m consume=%0d stall=%0d refill_with_req=%0d upt_in_refill=%0d",
                 n_consume, n_stall, n_refill_with_req, n_upt_in_refill);
endmodule
