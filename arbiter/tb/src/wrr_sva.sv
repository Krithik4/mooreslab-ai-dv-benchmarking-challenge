`timescale 1ns/1ps
// Assertions for weighted_round_robin, bound into the DUT (no RTL edits).
// Port connections use .* so the internal state listed in MAS §8.1/§14.1 as
// debug-visible (pointer_r, credit_r, prio_reg) is checked directly.
//
// Reset handling (ARB-REQ-012/013, MAS §10.2 "reset synchronously"): no
// property uses `disable iff (rst)`, which is evaluated asynchronously and
// would hide a reset pulse between edges. Instead every property is
// qualified by rst as sampled at the clock edge:
//   same-cycle rules:   !rst && <cond> |-> <rule>
//   next-state rules:   (!rst && <cond>, locals) |-> ##1 (rst || <next state>)
// A reset seen at the next edge legitimately overrides the next state; a
// reset pulse that no edge samples does not, so it fails the next-state
// rules (that is how ARB-BUG-001 shows up here, e.g. a_prio_frame).
// "|-> ##1 (a || b)" is used because "|=> (a || b)" never fails in this tool
// (probe case or_consequent_next, toolchain.md rule 6).
module wrr_sva #(
  parameter int N          = 32,
  parameter int PRIORITY_W = 4,
  parameter int ID_BITS    = $clog2(N),
  parameter int CREDIT_W   = 8,
  // D6 (testplan): a_gnt_id_idle checks gnt_id == 0 on cycles with no grant,
  // a value the MAS gives only in the §17 Scenario A waveform. Set to 0 (or
  // run with +wrr_d6_dontcare) if the spec owner rules gnt_id a don't-care
  // there; the checker needs no edit either way.
  parameter bit CHECK_GNT_ID_IDLE = 1'b1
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

  // Failures are $error by default, so the checker has no package
  // dependency and can be reused without UVM (formal tools, another
  // testbench; `make sva-lint` compiles it that way). This testbench's
  // Makefile adds +define+WRR_SVA_UVM: failures then go to the UVM report
  // server as UVM_ERROR (id WRR_SVA), so every checker reports (a plain
  // $error would stop the simulation at the first failure) and the test's
  // end-of-test check fails the run.
  // +wrr_sva_silent (checker-efficacy runs only, scripts/mutate.py): failures
  // are not reported, so a mutant run shows what the scoreboard catches on its
  // own. Such a run is announced at time 0 (WRR_SVA_MODE) and never passes
  // (wrr_base_test report_phase).
  bit          sva_silent = $test$plusargs("wrr_sva_silent");
  // D6 switch (see CHECK_GNT_ID_IDLE). Off by default; the regression runs it
  // once (wrr_smoke_test, +wrr_d6_dontcare) to show the switch works.
  bit          gnt_id_idle_on = CHECK_GNT_ID_IDLE && !$test$plusargs("wrr_d6_dontcare");
  // Every switch that changes what is checked is announced at time 0, so a
  // log always shows which checks were live.
  initial begin
    if (sva_silent)
      $display("WRR_SVA_MODE %m: +wrr_sva_silent: assertion failures are not reported (checker-efficacy runs only; such a run never passes)");
    if (!gnt_id_idle_on)
      $display("WRR_SVA_MODE %m: D6 don't-care: a_gnt_id_idle is off (gnt_id not checked on no-grant cycles)");
  end
  function automatic void sva_fail(string msg);
    if (sva_silent) return;
`ifdef WRR_SVA_UVM
    uvm_pkg::uvm_report_error("WRR_SVA", msg, uvm_pkg::UVM_NONE);
`else
    $error("WRR_SVA %s", msg);
`endif
  endfunction

  // ARB-REQ-017 (MAS §15 "N must be a power of 2"): checked once at start.
  // For a power-of-2 N every ID_BITS-wide index is < N, so this check is
  // also what enforces ARB-REQ-014/015 (pointer_r < N, prio_id < N): no
  // per-cycle property is needed for them (see below).
  initial if (N < 2 || (N & (N - 1)) != 0)
    $fatal(1, "WRR_CFG %m: N=%0d is not a power of 2 (MAS §15)", N);
  // ARB-REQ-014/015 (MAS §16.1 pointer_r < N, prio_id < N): with ID_BITS
  // wider than log2(N) both could reach N or more; rejected at time 0
  // (make cfg-check, configuration badid).
  initial if ((1 << ID_BITS) != N)
    $fatal(1, "WRR_CFG %m: ID_BITS=%0d encodes %0d ids for N=%0d: pointer_r and prio_id could reach N (MAS §16.1)",
           ID_BITS, 1 << ID_BITS, N);

  // ARB-REQ-017 (MAS §15 "CREDIT_W must be wide enough to handle expected
  // max weights"): a refill loads prio + 1 <= 2**PRIORITY_W, which must fit
  // in CREDIT_W bits, or the credit wraps and a_refill / the scoreboard
  // would report a weight error that is really a configuration error.
  initial if (CREDIT_W < $clog2((1 << PRIORITY_W) + 1))
    $fatal(1, "WRR_CFG %m: CREDIT_W=%0d cannot hold a refill of 2**PRIORITY_W=%0d (MAS §15)",
           CREDIT_W, 1 << PRIORITY_W);

  // ------------------------------------------------------ helper signals
  // Packed copy of the credit array, so $stable applies to it.
  logic [N*CREDIT_W-1:0]   credit_vec;
  // Packed copy of the weight array, so a_reset_values can pass the whole
  // state to state_is_reset() as sampled arguments.
  logic [N*PRIORITY_W-1:0] prio_vec;
  // Slices of the packed copies, for failure messages that print the value
  // before the edge ($past works on the packed copies only in this tool).
  function automatic logic [CREDIT_W-1:0] credit_at(logic [N*CREDIT_W-1:0] cv, int unsigned idx);
    return cv[idx*CREDIT_W +: CREDIT_W];
  endfunction
  function automatic logic [PRIORITY_W-1:0] prio_at(logic [N*PRIORITY_W-1:0] pv, int unsigned idx);
    return pv[idx*PRIORITY_W +: PRIORITY_W];
  endfunction
  // Bounded-wait bookkeeping (ARB-REQ-019, a_wait_* below): per requestor,
  // grants consumed by others since it started waiting, in total and while
  // it had credit.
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

  // Expected winner from the visible state (MAS §6.3): first i, scanning
  // from pointer_r, with req[i] && credit_r[i] != 0.
  logic                    exp_found;
  logic [ID_BITS-1:0]      exp_idx;
  logic [N-1:0]            exp_w;
  always_comb begin
    for (int i = 0; i < N; i++) begin
      credit_vec[i*CREDIT_W +: CREDIT_W]     = credit_r[i];
      prio_vec[i*PRIORITY_W +: PRIORITY_W]   = prio_reg[i];
    end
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

  // ------------------------------------------------------------- X / Z
  // Planned item XZ-1 (testplan Known gaps; MAS §5 ports): no X or Z on the control
  // inputs or on the outputs outside reset, and none on rst itself. In
  // the Verilator 2-state flow no signal can hold X or Z, so these never fire here
  // (documented in docs/testplan.md, Known gaps XZ-1); they are here so
  // the checker is complete when bound in a 4-state simulator or a formal
  // tool, which is the planned way to close XZ-1.
  // a_no_x_rst
  //   Intent:   rst is always 0 or 1.
  //   Spec:     XZ-1; MAS §5, §10.2.
  //   Fails if: rst is X or Z at a clock edge.
  //   Cover:    c_grant (any cycle out of reset), c_reset_with_req.
  a_no_x_rst: assert property (@(posedge clk) !$isunknown(rst))
    else sva_fail($sformatf("%m: rst=%b", $sampled(rst)));
  // a_no_x_inputs
  //   Intent:   req, ack and prio_upt are known outside reset; prio and prio_id are known when prio_upt is 1.
  //   Spec:     XZ-1; MAS §5.
  //   Fails if: one of them is X or Z at an edge where it is used.
  //   Cover:    c_grant, c_prio_write.
  a_no_x_inputs: assert property (@(posedge clk)
      !rst |-> !$isunknown({req, ack, prio_upt}) && (!prio_upt || !$isunknown({prio, prio_id})))
    else sva_fail($sformatf("%m: req=%b ack=%b prio_upt=%b prio=%b prio_id=%b",
                            $sampled(req), $sampled(ack), $sampled(prio_upt), $sampled(prio), $sampled(prio_id)));
  // a_no_x_outputs
  //   Intent:   gnt_w and gnt_id are known outside reset.
  //   Spec:     XZ-1; MAS §5, §16.1.
  //   Fails if: gnt_w or gnt_id is X or Z at an edge with rst low.
  //   Cover:    c_grant.
  a_no_x_outputs: assert property (@(posedge clk) !rst |-> !$isunknown({gnt_w, gnt_id}))
    else sva_fail($sformatf("%m: gnt_w=%b gnt_id=%b", $sampled(gnt_w), $sampled(gnt_id)));

  // ---------------------------------------------------------------- grant
  // ARB-REQ-001 (MAS §5, §7.2, §16.1): at most one grant, and gnt_id names it.
  // a_gnt_onehot0
  //   Intent:   at most one grant bit per cycle.
  //   Spec:     ARB-REQ-001; MAS §5, §7.2.
  //   Fails if: two or more gnt_w bits are high.
  //   Cover:    c_grant.
  a_gnt_onehot0: assert property (@(posedge clk) !rst |-> $onehot0(gnt_w))
    else sva_fail($sformatf("%m: gnt_w=%h", $sampled(gnt_w)));
  // a_gnt_id_idle
  //   Intent:   gnt_id is 0 when nothing is granted (testbench assumption D6).
  //   Spec:     ARB-REQ-001; MAS §17 Scenario A (the only value the MAS gives).
  //   Fails if: gnt_id is non-zero on a cycle with gnt_w == 0.
  //   Switch:   CHECK_GNT_ID_IDLE / +wrr_d6_dontcare turn it off (D6 open).
  //   Cover:    c_refill_with_req; no_grant counter.
  a_gnt_id_idle: assert property (@(posedge clk) !rst && gnt_id_idle_on && gnt_w == '0 |-> gnt_id == '0)
    else sva_fail($sformatf("%m: gnt_id=%0d with no grant", $sampled(gnt_id)));

  // a_gnt_id_match
  //   Intent:   the encoded id names the one-hot grant.
  //   Spec:     ARB-REQ-001; MAS §5, §16.1 "gnt_w[gnt_id] == 1".
  //   Fails if: a grant is given and gnt_w[gnt_id] is 0.
  //   Cover:    c_grant.
  a_gnt_id_match: assert property (@(posedge clk) !rst && gnt_w != '0 |-> gnt_w[gnt_id])
    else sva_fail($sformatf("%m: gnt_w=%h gnt_id=%0d", $sampled(gnt_w), $sampled(gnt_id)));

  // ARB-REQ-002 (MAS §6.3): only a requesting requestor with credit is granted.
  // a_gnt_to_requestor
  //   Intent:   only a requesting requestor is granted.
  //   Spec:     ARB-REQ-002; MAS §6.3.
  //   Fails if: the granted requestor's req bit is 0.
  //   Cover:    c_grant.
  a_gnt_to_requestor: assert property (@(posedge clk) !rst && gnt_w != '0 |-> req[gnt_id])
    else sva_fail($sformatf("%m: gnt_id=%0d req=%h", $sampled(gnt_id), $sampled(req)));
  // a_gnt_has_credit
  //   Intent:   only a requestor with credit is granted.
  //   Spec:     ARB-REQ-002; MAS §6.3.
  //   Fails if: the granted requestor's credit is 0.
  //   Cover:    c_grant.
  a_gnt_has_credit: assert property (@(posedge clk) !rst && gnt_w != '0 |-> credit_r[gnt_id] != '0)
    else sva_fail($sformatf("%m: gnt_id=%0d has no credit", $sampled(gnt_id)));

  // ARB-REQ-002/003 (MAS §6.3, §7.1): selection rule. The grant is exactly
  // the first eligible requestor from the pointer, and there is a grant
  // whenever someone is eligible (work-conserving).
  // a_select
  //   Intent:   the grant is the first eligible requestor from the pointer, and someone eligible is always granted.
  //   Spec:     ARB-REQ-002/003; MAS §6.3, §7.1.
  //   Fails if: gnt_w/gnt_id differ from the scan of the visible state.
  //   Cover:    c_grant, c_refill_with_req.
  a_select: assert property (@(posedge clk) !rst |-> gnt_w == exp_w && (!exp_found || gnt_id == exp_idx))
    else sva_fail($sformatf("%m: req=%h pointer_r=%0d gnt_w=%h gnt_id=%0d, expected gnt_w=%h gnt_id=%0d",
                            $sampled(req), $sampled(pointer_r), $sampled(gnt_w), $sampled(gnt_id),
                            $sampled(exp_w), $sampled(exp_idx)));

  // ARB-REQ-008 (MAS §9.2 worst case 2 cycles, §16.1 progress): a cycle with
  // requests but no grant refills every credit, so the next cycle grants.
  // a_progress_after_refill
  //   Intent:   a cycle with requests and no grant is followed by a grant.
  //   Spec:     ARB-REQ-008; MAS §6.2, §9.2, §16.1.
  //   Fails if: two consecutive cycles with requests and no grant.
  //   Cover:    c_refill_with_req.
  a_progress_after_refill: assert property (@(posedge clk)
      (!rst && req != '0 && gnt_w == '0) |-> ##1 (rst || req == '0 || gnt_w != '0))
    else sva_fail($sformatf("%m: req=%h but no grant after the refill cycle", $sampled(req)));

  // ARB-REQ-006 (D3): without ack the grant stays on the same requestor while
  // it keeps requesting. The only allowed move is to a requestor that was not
  // requesting in the stalled cycle (it may now be first in scan order; which
  // one is checked by a_select).
  property p_hold;
    logic [ID_BITS-1:0] g;
    @(posedge clk) (!rst && gnt_w != '0 && !ack, g = gnt_id)
      |-> ##1 (rst || gnt_w == $past(gnt_w) || !req[g] || (gnt_w & ~$past(req)) != '0);
  endproperty
  // a_hold_without_ack
  //   Intent:   an unacknowledged grant stays on its requestor while it requests.
  //   Spec:     ARB-REQ-006; D3/FD-4; MAS §5, §6.2.
  //   Fails if: the grant moves without ack to a requestor that was already requesting.
  //   Cover:    c_stall, c_stall_req_stable.
  a_hold_without_ack: assert property (p_hold)
    else sva_fail($sformatf("%m: grant moved from %h to %h without ack (req %h -> %h)",
                            $past(gnt_w), $sampled(gnt_w), $past(req), $sampled(req)));

  // ARB-REQ-006 frame condition: a stalled cycle changes no credit and not the pointer.
  // a_state_frozen_without_ack
  //   Intent:   a stalled cycle changes no credit and not the pointer.
  //   Spec:     ARB-REQ-006; D3/FD-4; MAS §6.2.
  //   Fails if: pointer_r or any credit changes after a grant without ack.
  //   Cover:    c_stall.
  a_state_frozen_without_ack: assert property (@(posedge clk)
      (!rst && gnt_w != '0 && !ack) |-> ##1 (rst || ($stable(pointer_r) && $stable(credit_vec))))
    else sva_fail($sformatf("%m: state changed without ack: pointer %0d -> %0d (expected %0d), granted id %0d credit %0d -> %0d (expected %0d)",
                            $past(pointer_r), $sampled(pointer_r), $past(pointer_r), $past(gnt_id),
                            credit_at($past(credit_vec), $past(gnt_id)), credit_at($sampled(credit_vec), $past(gnt_id)),
                            credit_at($past(credit_vec), $past(gnt_id))));

  // ARB-REQ-004/005 (MAS §6.2, §6.3): a consumed grant takes one credit from
  // the winner and moves the pointer just past it.
  property p_consume;
    logic [ID_BITS-1:0]  g;
    logic [CREDIT_W-1:0] c;
    @(posedge clk) (!rst && gnt_w != '0 && ack, g = gnt_id, c = credit_r[gnt_id])
      |-> ##1 (rst || ((credit_r[g] == c - 1'b1) && (pointer_r == ID_BITS'((32'(g) + 1) % N))));
  endproperty
  // a_consume
  //   Intent:   a consumed grant takes one credit from the winner and moves the pointer past it.
  //   Spec:     ARB-REQ-004/005; MAS §6.2, §6.3.
  //   Fails if: after ack the winner's credit is not one less, or pointer_r is not winner+1 mod N.
  //   Cover:    c_consume.
  a_consume: assert property (p_consume)
    else sva_fail($sformatf("%m: after consuming id %0d: credit=%0d pointer_r=%0d, expected credit=%0d pointer_r=%0d",
                            $past(gnt_id), credit_at($sampled(credit_vec), $past(gnt_id)), $sampled(pointer_r),
                            credit_at($past(credit_vec), $past(gnt_id)) - 1'b1, (32'($past(gnt_id)) + 1) % N));

  for (genvar i = 0; i < N; i++) begin : g_state
    // ARB-REQ-005 frame condition: a consumed grant leaves every other credit unchanged.
    property p_consume_frame;
      logic [CREDIT_W-1:0] c;
      @(posedge clk) (!rst && gnt_w != '0 && ack && gnt_id != ID_BITS'(i), c = credit_r[i])
        |-> ##1 (rst || credit_r[i] == c);
    endproperty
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
        |-> ##1 (rst || credit_r[i] == CREDIT_W'(p) + 1'b1);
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

    // ARB-REQ-009/012/013 frame condition: a weight changes only through
    // prio_upt for that index, or through a reset sampled at an edge.
    property p_prio_frame;
      logic [PRIORITY_W-1:0] p;
      @(posedge clk) (!rst && !(prio_upt && prio_id == ID_BITS'(i)), p = prio_reg[i])
        |-> ##1 (rst || prio_reg[i] == p);
    endproperty
    // a_prio_frame
    //   Intent:   a weight changes only through prio_upt for its index or a reset edge.
    //   Spec:     ARB-REQ-009/012/013; MAS §6.1, §10.2.
    //   Fails if: prio_reg[i] changes with no update to i and no reset at an edge.
    //   Cover:    c_prio_held.
    a_prio_frame: assert property (p_prio_frame)
      else sva_fail($sformatf("%m: prio_reg[%0d] changed %0d -> %0d without an update or a reset edge",
                              i, prio_at($past(prio_vec), i), $sampled(prio_reg[i])));
    // Antecedent of a_prio_frame doing work: a nonzero programmed weight
    // held across an edge with no update to it and no reset (a frame
    // violation would show as a change of a nonzero value).
    c_prio_held: cover property (@(posedge clk)
        (!rst && prio_reg[i] != '0 && !(prio_upt && prio_id == ID_BITS'(i))) ##1 !rst);
  end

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
  for (genvar i = 0; i < N; i++) begin : g_wait
    // a_wait_eligible
    //   Intent:   a requestor with credit waits at most N-1 grants to others.
    //   Spec:     ARB-REQ-019; MAS §4.1, §14.2.
    //   Fails if: more than N-1 grants to others while i requests with credit.
    //   Cover:    c_wait_eligible_long.
    a_wait_eligible: assert property (@(posedge clk) !rst |-> wait_elig[i] <= N - 1)
      else sva_fail($sformatf("%m: requestor %0d had credit and waited while %0d grants to others were consumed (bound %0d)",
                              i, $sampled(wait_elig[i]), N - 1));
    // a_wait_total
    //   Intent:   any wait is bounded by (N-1)*(2**PRIORITY_W+1) grants to others.
    //   Spec:     ARB-REQ-019; MAS §4.1, §6.2, §14.2.
    //   Fails if: the total wait exceeds WAIT_BOUND.
    //   Cover:    c_wait_total_long.
    a_wait_total: assert property (@(posedge clk) !rst |-> wait_total[i] <= WAIT_BOUND)
      else sva_fail($sformatf("%m: requestor %0d waited while %0d grants to others were consumed (bound %0d)",
                              i, $sampled(wait_total[i]), WAIT_BOUND));
  end
  c_wait_eligible_long: cover property (@(posedge clk) !rst && max_elig_now >= N / 2);
  // a_wait_total's long case: a wait longer than the with-credit bound N-1,
  // so it spans a refill (the requestor ran out of credit while waiting).
  c_wait_total_long:    cover property (@(posedge clk) !rst && max_total_now > N - 1);

  // D5 (MAS §6.3): a refill cycle does not move the pointer.
  // a_refill_pointer
  //   Intent:   a refill cycle does not move the pointer.
  //   Spec:     ARB-REQ-007; D5/FD-3; MAS §6.3.
  //   Fails if: pointer_r changes after a cycle with requests and no grant.
  //   Cover:    c_refill_with_req.
  a_refill_pointer: assert property (@(posedge clk)
      (!rst && gnt_w == '0) |-> ##1 (rst || $stable(pointer_r)))
    else sva_fail($sformatf("%m: pointer %0d -> %0d in a refill cycle", $past(pointer_r), $sampled(pointer_r)));

  // ARB-REQ-009 (MAS §6.1): prio_upt writes prio into prio_reg[prio_id].
  property p_prio_write;
    logic [ID_BITS-1:0]    id;
    logic [PRIORITY_W-1:0] v;
    @(posedge clk) (!rst && prio_upt, id = prio_id, v = prio) |-> ##1 (rst || prio_reg[id] == v);
  endproperty
  // a_prio_write
  //   Intent:   prio_upt writes prio into prio_reg[prio_id].
  //   Spec:     ARB-REQ-009; MAS §6.1.
  //   Fails if: prio_reg[prio_id] after the edge differs from prio.
  //   Cover:    c_prio_write, c_upt_with_ack.
  a_prio_write: assert property (p_prio_write)
    else sva_fail($sformatf("%m: prio_reg[%0d]=%0d, expected the written %0d", $past(prio_id), prio_at($sampled(prio_vec), $past(prio_id)), $past(prio)));

  // ARB-REQ-014/015 (MAS §16.1 "pointer_r < N", "prio_id < N"): no property.
  // For a power-of-2 N every ID_BITS-wide value is < N, so such assertions
  // could never fail; the initial power-of-2 check above (ARB-REQ-017) is
  // what enforces both.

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
  //   Intent:   after a reset edge the state is the reset state, whatever ack or prio_upt did.
  //   Spec:     ARB-REQ-012; D10; MAS §10.2, §10.3.
  //   Fails if: pointer, any credit or any weight differs from 0/1/0 after a reset edge.
  //   Cover:    c_reset_with_req, c_reset_with_ack, c_reset_with_upt.
  a_reset_values: assert property (@(posedge clk) rst |-> ##1 state_is_reset(pointer_r, credit_vec, prio_vec))
    else sva_fail($sformatf("%m: state not at reset values after a reset edge: pointer_r=%0d (expected 0), %s",
                            $sampled(pointer_r), first_non_reset($sampled(credit_vec), $sampled(prio_vec))));

  // ------------------------------------------------- antecedent coverage
  // Cover properties for the antecedents. Their action blocks are not
  // executed by this tool, so the same conditions are also counted by plain
  // clocked counters, printed at the end of every run: a zero count means
  // the corresponding assertions were never exercised (vacuous).
  //   refill_with_req  a_progress_after_refill, a_refill, a_refill_pointer
  //   stall            a_hold_without_ack, a_state_frozen_without_ack
  //   stall_req_stable a_hold_without_ack with the held requestor still requesting
  //   consume          a_consume, a_consume_frame
  //   prio_write       a_prio_write; upt_with_ack / upt_in_refill: a_refill (D4)
  //   grant            a_gnt_*, a_select with a grant; no_grant: a_select without
  //   reset_*          a_reset_values with requests / ack / update in the reset cycle
  c_refill_with_req:   cover property (@(posedge clk) !rst && req != '0 && gnt_w == '0);
  c_stall:             cover property (@(posedge clk) !rst && gnt_w != '0 && !ack);
  c_stall_req_stable:  cover property (@(posedge clk) (!rst && gnt_w != '0 && !ack) ##1 (!rst && req == $past(req)));
  c_consume:           cover property (@(posedge clk) !rst && gnt_w != '0 && ack);
  c_prio_write:        cover property (@(posedge clk) !rst && prio_upt);
  c_upt_with_ack:      cover property (@(posedge clk) !rst && prio_upt && ack && gnt_w != '0);
  c_upt_in_refill:     cover property (@(posedge clk) !rst && prio_upt && gnt_w == '0);
  c_ack_without_grant: cover property (@(posedge clk) !rst && ack && gnt_w == '0);
  c_pointer_wrap:      cover property (@(posedge clk) !rst ##1 (!rst && pointer_r < $past(pointer_r)));
  c_grant:             cover property (@(posedge clk) !rst && gnt_w != '0);
  c_reset_with_req:    cover property (@(posedge clk) rst && req != '0);
  c_reset_with_ack:    cover property (@(posedge clk) rst && ack);
  c_reset_with_upt:    cover property (@(posedge clk) rst && prio_upt);

  int unsigned n_refill_with_req, n_stall, n_stall_req_stable, n_consume, n_prio_write,
               n_upt_with_ack, n_upt_in_refill, n_ack_without_grant, n_pointer_wrap, n_grant,
               n_no_grant, n_reset_with_req, n_reset_with_ack, n_reset_with_upt;
  logic [ID_BITS-1:0] pointer_q;
  logic [N-1:0]       req_q;
  logic               stall_q;
  logic               rst_q = 1'b1;
  always @(posedge clk) begin
    if (rst) begin
      if (req != '0) n_reset_with_req <= n_reset_with_req + 1;
      if (ack)       n_reset_with_ack <= n_reset_with_ack + 1;
      if (prio_upt)  n_reset_with_upt <= n_reset_with_upt + 1;
    end else begin
      if (req != '0 && gnt_w == '0)       n_refill_with_req   <= n_refill_with_req + 1;
      if (gnt_w != '0 && !ack)            n_stall             <= n_stall + 1;
      if (stall_q && req == req_q)        n_stall_req_stable  <= n_stall_req_stable + 1;
      if (gnt_w != '0 && ack)             n_consume           <= n_consume + 1;
      if (prio_upt)                       n_prio_write        <= n_prio_write + 1;
      if (prio_upt && ack && gnt_w != '0) n_upt_with_ack      <= n_upt_with_ack + 1;
      if (prio_upt && gnt_w == '0)        n_upt_in_refill     <= n_upt_in_refill + 1;
      if (ack && gnt_w == '0)             n_ack_without_grant <= n_ack_without_grant + 1;
      if (!rst_q && pointer_r < pointer_q) n_pointer_wrap     <= n_pointer_wrap + 1;
      if (gnt_w != '0)                    n_grant             <= n_grant + 1;
      else                                n_no_grant          <= n_no_grant + 1;
    end
    pointer_q <= pointer_r;
    rst_q     <= rst;
    req_q     <= req;
    stall_q   <= !rst && gnt_w != '0 && !ack;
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

  final $display("WRR_SVA_WAIT wait_eligible_max=%0d (bound %0d) wait_total_max=%0d (bound %0d)",
                 n_wait_elig_max, N - 1, n_wait_total_max, WAIT_BOUND);
  final $display("WRR_SVA_COVER refill_with_req=%0d stall=%0d stall_req_stable=%0d consume=%0d prio_write=%0d upt_with_ack=%0d upt_in_refill=%0d ack_without_grant=%0d pointer_wrap=%0d grant=%0d no_grant=%0d reset_with_req=%0d reset_with_ack=%0d reset_with_upt=%0d rst_glitch=%0d",
                 n_refill_with_req, n_stall, n_stall_req_stable, n_consume, n_prio_write,
                 n_upt_with_ack, n_upt_in_refill, n_ack_without_grant, n_pointer_wrap, n_grant,
                 n_no_grant, n_reset_with_req, n_reset_with_ack, n_reset_with_upt, n_rst_glitch);
endmodule
