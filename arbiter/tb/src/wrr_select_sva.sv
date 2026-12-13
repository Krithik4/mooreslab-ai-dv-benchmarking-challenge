`timescale 1ns/1ps
// Selection, pointer and bounded-wait assertions for weighted_round_robin
// (tier 2, MAS §6.3, §4.1, §14.2), bound into the DUT by wrr_sva_bind.sv (no
// RTL edits). They read the pins and the debug-visible pointer and credit
// registers (MAS §8.1/§14.1: pointer_r, credit_r): the grant is the first
// eligible requestor scanning from the pointer, a consumed grant moves the
// pointer just past the winner, a stall or a refill leaves it, and every
// requestor's wait is bounded. The configuration checks of MAS §15/§16.1
// on N and ID_BITS are here too, since they are what keeps the pointer and
// every id below N.
// Credits are wrr_credit_sva's, weight writes wrr_prio_sva's, reset values
// wrr_reset_sva's, and the rules on the pins alone wrr_pin_sva's.
// Two deliberate overlaps keep the pin-only checker usable on a DUT without
// visible internals: a_select (wrr_select_sva) restates wrr_pin_sva's grant
// rules against the internal pointer, and wrr_pin_sva's a_wait_bounded
// restates a_wait_total (wrr_select_sva) from the pins alone.
//
// Reset handling (ARB-REQ-012/013, MAS §10.2 "reset synchronously"): no
// property uses `disable iff (rst)`, which is evaluated asynchronously and
// would hide a reset pulse between edges. Every property is qualified by rst
// as sampled at the clock edge:
//   same-cycle rules:   !rst && <cond> |-> <rule>
//   next-state rules:   (!rst && <cond>, locals) |-> ##1 (<next state>)
// A reset sampled at the next edge does not excuse the next state: the reset
// is synchronous, so at that edge the state still follows these rules. The
// one exception is the waived ARB-BUG-001 signature (see waive_bug001
// below): |-> ##1 ((rst && waive_bug001 && <register at reset value>) || <next state>).
// "|-> ##1 (a || b)" is used because "|=> (a || b)" never fails in this tool
// (probe case or_consequent_next, toolchain.md rule 6).
module wrr_select_sva #(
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
  input logic [ID_BITS-1:0]   pointer_r,
  input logic [CREDIT_W-1:0]  credit_r [N-1:0]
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

  // ARB-REQ-017 (MAS §15 "N must be a power of 2"): checked once at start.
  // For a power-of-2 N every ID_BITS-wide index is < N, so this check is
  // also what enforces ARB-REQ-014/015 (pointer_r < N, prio_id < N): a
  // per-cycle property for them could never fail.
  initial if (N < 2 || (N & (N - 1)) != 0)
    $fatal(1, "WRR_CFG %m: N=%0d is not a power of 2 (MAS §15)", N);
  // ARB-REQ-014/015 (MAS §16.1 pointer_r < N, prio_id < N): with ID_BITS
  // wider than log2(N) both could reach N or more; rejected at time 0
  // (make cfg-check, configuration badid).
  initial if ((1 << ID_BITS) != N)
    $fatal(1, "WRR_CFG %m: ID_BITS=%0d encodes %0d ids for N=%0d: pointer_r and prio_id could reach N (MAS §16.1)",
           ID_BITS, 1 << ID_BITS, N);

  // Expected winner from the visible state (MAS §6.3): first i, scanning
  // from pointer_r, with req[i] && credit_r[i] != 0.
  logic               exp_found;
  logic [ID_BITS-1:0] exp_idx;
  logic [N-1:0]       exp_w;
  always_comb begin
    exp_found = 1'b0;
    exp_idx   = '0;
    for (int k = 0; k < N; k++) begin
      int i;
      i = (int'(pointer_r) + k) % N;
      if (!exp_found && req[i] && credit_r[i] != '0) begin
        exp_found = 1'b1;
        exp_idx   = ID_BITS'(i);
      end
    end
    exp_w = '0;
    if (exp_found) exp_w[exp_idx] = 1'b1;
  end

  // ARB-REQ-002 (MAS §6.3): only a requestor with credit is granted (the
  // request half, a pin rule, is a_gnt_to_requestor in wrr_pin_sva).
  // a_gnt_has_credit
  //   Intent:   only a requestor with credit is granted.
  //   Spec:     ARB-REQ-002; MAS §6.3.
  //   Fails if: the granted requestor's credit is 0.
  //   Cover:    c_grant.
  a_gnt_has_credit: assert property (@(posedge clk) !rst && gnt_w != '0 |-> credit_r[gnt_id] != '0)
    else sva_fail($sformatf("%m: gnt_id=%0d has no credit", $sampled(gnt_id)));

  // ARB-REQ-002/003 (MAS §6.3, §7.1): the grant is exactly the first
  // eligible requestor from the pointer, and there is a grant whenever
  // someone is eligible (work-conserving).
  // a_select
  //   Intent:   the grant is the first eligible requestor from the pointer, and someone eligible is always granted.
  //   Spec:     ARB-REQ-002/003; MAS §6.3, §7.1.
  //   Fails if: gnt_w/gnt_id differ from the scan of the visible state.
  //   Cover:    c_grant, c_refill_with_req.
  a_select: assert property (@(posedge clk) !rst |-> gnt_w == exp_w && (!exp_found || gnt_id == exp_idx))
    else sva_fail($sformatf("%m: req=%h pointer_r=%0d gnt_w=%h gnt_id=%0d, expected gnt_w=%h gnt_id=%0d",
                            $sampled(req), $sampled(pointer_r), $sampled(gnt_w), $sampled(gnt_id),
                            $sampled(exp_w), $sampled(exp_idx)));

  // ARB-REQ-004 (MAS §6.3): a consumed grant moves the pointer just past the winner.
  property p_consume_pointer;
    logic [ID_BITS-1:0] g;
    @(posedge clk) (!rst && gnt_w != '0 && ack, g = gnt_id)
      |-> ##1 ((rst && waive_bug001 && pointer_r == '0) || pointer_r == ID_BITS'((32'(g) + 1) % N));
  endproperty
  // a_consume_pointer
  //   Intent:   a consumed grant moves the pointer to winner + 1 mod N.
  //   Spec:     ARB-REQ-004; MAS §6.3.
  //   Fails if: after ack pointer_r is not winner + 1 mod N.
  //   Cover:    c_consume, c_pointer_wrap.
  a_consume_pointer: assert property (p_consume_pointer)
    else sva_fail($sformatf("%m: after consuming id %0d: pointer_r=%0d, expected %0d",
                            $past(gnt_id), $sampled(pointer_r), (32'($past(gnt_id)) + 1) % N));

  // ARB-REQ-006 frame condition (MAS §6.2, D3/FD-4): a stalled cycle does
  // not move the pointer. (The credit half is a_credit_frozen_without_ack in wrr_credit_sva.)
  // a_pointer_frozen_without_ack
  //   Intent:   a stalled cycle does not move the pointer.
  //   Spec:     ARB-REQ-006; D3/FD-4; MAS §6.2, §6.3.
  //   Fails if: pointer_r changes after a grant without ack.
  //   Cover:    c_stall.
  a_pointer_frozen_without_ack: assert property (@(posedge clk)
      (!rst && gnt_w != '0 && !ack) |-> ##1 ((rst && waive_bug001 && pointer_r == '0) || $stable(pointer_r)))
    else sva_fail($sformatf("%m: pointer %0d -> %0d after a grant without ack", $past(pointer_r), $sampled(pointer_r)));

  // D5 (MAS §6.3): a refill cycle does not move the pointer.
  // a_refill_pointer
  //   Intent:   a refill cycle does not move the pointer.
  //   Spec:     ARB-REQ-007; D5/FD-3; MAS §6.3.
  //   Fails if: pointer_r changes after a cycle with no grant.
  //   Cover:    c_refill_with_req.
  a_refill_pointer: assert property (@(posedge clk)
      (!rst && gnt_w == '0) |-> ##1 ((rst && waive_bug001 && pointer_r == '0) || $stable(pointer_r)))
    else sva_fail($sformatf("%m: pointer %0d -> %0d in a refill cycle", $past(pointer_r), $sampled(pointer_r)));

  // ARB-REQ-019 (MAS §4.1 "all requestors will eventually be granted", §14.2
  // no starvation): bounded wait, counted in grants consumed by others, so
  // stalls (which consume nothing) do not count. While requestor i keeps
  // requesting without being granted:
  //  - with credit, at most N-1 others are served first: each consumed grant
  //    moves the pointer past its winner (§6.3), and i is eligible, so the
  //    scan cannot pass it (a_wait_eligible);
  //  - in all, at most (N-1)*(2**PRIORITY_W + 1): the others' credits from
  //    the last refill (at most MAX_PRIO+1 = 2**PRIORITY_W each, §6.2), then a
  //    refill that gives i credit, then N-1 more (a_wait_total).
  // A grant to i (even stalled), a dropped request or a reset ends the wait.
  localparam int unsigned WAIT_BOUND = (N - 1) * ((1 << PRIORITY_W) + 1);
  int unsigned wait_total [N];
  int unsigned wait_elig  [N];
  int unsigned max_elig_now;          // largest wait_elig this cycle
  int unsigned max_total_now;         // largest wait_total this cycle
  int unsigned n_wait_elig_max, n_wait_total_max;
  always @(posedge clk) begin
    for (int i = 0; i < N; i++) begin
      if (rst || !req[i] || gnt_w[i]) begin
        wait_total[i] <= 0;
        wait_elig[i]  <= 0;
      end else if (gnt_w != '0 && ack) begin
        wait_total[i] <= wait_total[i] + 1;
        wait_elig[i]  <= (credit_r[i] != '0) ? wait_elig[i] + 1 : 0;
      end
      if (!rst && wait_elig[i]  > n_wait_elig_max)  n_wait_elig_max  <= wait_elig[i];
      if (!rst && wait_total[i] > n_wait_total_max) n_wait_total_max <= wait_total[i];
    end
  end
  always_comb begin
    max_elig_now = 0;
    for (int i = 0; i < N; i++) if (wait_elig[i] > max_elig_now) max_elig_now = wait_elig[i];
    max_total_now = 0;
    for (int i = 0; i < N; i++) if (wait_total[i] > max_total_now) max_total_now = wait_total[i];
  end
  for (genvar i = 0; i < N; i++) begin : g_wait
    // a_wait_eligible
    //   Intent:   a requestor with credit waits at most N-1 grants to others.
    //   Spec:     ARB-REQ-019; MAS §4.1, §14.2.
    //   Fails if: more than N-1 grants to others while i requests with credit.
    //   Cover:    c_wait_eligible_long.
    a_wait_eligible: assert property (@(posedge clk) !rst |-> wait_elig[i] <= N - 1)
      else sva_fail($sformatf("%m: requestor %0d had credit and waited while %0d grants to others were consumed (bound %0d)",
                              i, $sampled(wait_elig[i]), N - 1));
    // a_wait_total (restated from the pins alone by wrr_pin_sva's
    // a_wait_bounded, so the pin checker is complete on its own)
    //   Intent:   any wait is bounded by (N-1)*(2**PRIORITY_W+1) grants to others.
    //   Spec:     ARB-REQ-019; MAS §4.1, §6.2, §14.2.
    //   Fails if: the total wait exceeds WAIT_BOUND.
    //   Cover:    c_wait_total_long.
    a_wait_total: assert property (@(posedge clk) !rst |-> wait_total[i] <= WAIT_BOUND)
      else sva_fail($sformatf("%m: requestor %0d waited while %0d grants to others were consumed (bound %0d)",
                              i, $sampled(wait_total[i]), WAIT_BOUND));
  end
  // a_wait_eligible's long case: a requestor with credit waiting at least N/2 grants to others.
  c_wait_eligible_long: cover property (@(posedge clk) !rst && max_elig_now >= N / 2);
  // a_wait_total's long case: a wait longer than the with-credit bound N-1,
  // so it spans a refill (the requestor ran out of credit while waiting).
  c_wait_total_long:    cover property (@(posedge clk) !rst && max_total_now > N - 1);

  // ------------------------------------------------- antecedent coverage
  // Cover properties for this module's antecedents. Their action blocks are
  // not executed by this tool, so the same conditions are also counted by
  // plain clocked counters, printed at the end of every run (WRR_SVA_COVER):
  // a zero count means the corresponding assertions were never exercised.
  //   grant / no_grant  a_gnt_has_credit and a_select with a grant / without
  //   consume           a_consume_pointer; pointer_wrap its wrap past N-1
  //   stall             a_pointer_frozen_without_ack
  //   refill_with_req   a_refill_pointer, a_select with requests but nobody eligible
  //   stall_req_stable  wrr_pin_sva's a_hold_without_ack with the held requestor still requesting
  c_grant:           cover property (@(posedge clk) !rst && gnt_w != '0);
  c_consume:         cover property (@(posedge clk) !rst && gnt_w != '0 && ack);
  c_stall:           cover property (@(posedge clk) !rst && gnt_w != '0 && !ack);
  c_refill_with_req: cover property (@(posedge clk) !rst && req != '0 && gnt_w == '0);
  c_pointer_wrap:    cover property (@(posedge clk) !rst ##1 (!rst && pointer_r < $past(pointer_r)));

  int unsigned n_grant, n_no_grant, n_consume, n_stall, n_refill_with_req, n_pointer_wrap,
               n_stall_req_stable;
  logic [ID_BITS-1:0] pointer_q;
  logic [N-1:0]       req_q;
  logic               stall_q;
  logic               rst_q = 1'b1;
  always @(posedge clk) begin
    if (!rst) begin
      if (gnt_w != '0)                     n_grant            <= n_grant + 1;
      else                                 n_no_grant         <= n_no_grant + 1;
      if (gnt_w != '0 && ack)              n_consume          <= n_consume + 1;
      if (gnt_w != '0 && !ack)             n_stall            <= n_stall + 1;
      if (req != '0 && gnt_w == '0)        n_refill_with_req  <= n_refill_with_req + 1;
      if (!rst_q && pointer_r < pointer_q) n_pointer_wrap     <= n_pointer_wrap + 1;
      if (stall_q && req == req_q)         n_stall_req_stable <= n_stall_req_stable + 1;
    end
    pointer_q <= pointer_r;
    rst_q     <= rst;
    req_q     <= req;
    stall_q   <= !rst && gnt_w != '0 && !ack;
  end
  final $display("WRR_SVA_WAIT %m wait_eligible_max=%0d (bound %0d) wait_total_max=%0d (bound %0d)",
                 n_wait_elig_max, N - 1, n_wait_total_max, WAIT_BOUND);
  final $display("WRR_SVA_COVER %m grant=%0d no_grant=%0d consume=%0d stall=%0d refill_with_req=%0d pointer_wrap=%0d stall_req_stable=%0d",
                 n_grant, n_no_grant, n_consume, n_stall, n_refill_with_req, n_pointer_wrap, n_stall_req_stable);
endmodule
