`timescale 1ns/1ps
// Pin-level assertions for the weighted round robin arbiter (tier 1). They
// read only the MAS §5 ports, so they hold for any implementation of the
// block; wrr_pin_sva_bind.sv binds the module to the DUT's ports by name and
// to nothing inside it. Its one piece of state, scan_start, is derived from
// the pins (reset and consumed grants) for a_hold_without_ack, and a wait
// counter per requestor for a_wait_bounded. The rules that need the
// debug-visible state (credits, pointer, weights) are in the tier-2 modules
// (wrr_credit_sva, wrr_select_sva, wrr_prio_sva, wrr_reset_sva, bound into
// the DUT). Two rules are deliberately stated in both tiers, so this checker
// is complete on its own where the internals are not visible: the overall
// starvation bound (a_wait_bounded here, a_wait_total in wrr_select_sva) and
// the grant choice (a_select in wrr_select_sva restates this module's grant
// rules against the internal pointer).
//
// Reset handling is the same as in the tier-2 modules: no `disable iff (rst)`, which is
// evaluated asynchronously; every property is qualified by rst as sampled at
// the clock edge, and a next-state rule accepts a reset at the next edge.
// "|-> ##1 (a || b)" is used because "|=> (a || b)" never fails in this tool
// (probe case or_consequent_next, toolchain.md rule 6).
module wrr_pin_sva #(
  parameter int N          = 32,
  parameter int PRIORITY_W = 4,
  parameter int ID_BITS    = $clog2(N),
  // D6 (testplan): a_gnt_id_idle checks gnt_id == 0 on cycles with no grant,
  // a value the MAS gives only in the §17 Scenario A waveform. Set to 0 (or
  // run with +wrr_d6_dontcare) if the spec owner rules gnt_id a don't-care
  // there; the checker needs no edit either way.
  parameter bit CHECK_GNT_ID_IDLE = 1'b1
) (
  input logic                  clk,
  input logic                  rst,
  input logic [N-1:0]          req,
  input logic                  ack,
  input logic [N-1:0]          gnt_w,
  input logic [ID_BITS-1:0]    gnt_id,
  input logic [PRIORITY_W-1:0] prio,
  input logic [ID_BITS-1:0]    prio_id,
  input logic                  prio_upt
);

  // Reporting: $error only, in every build, so this checker has no UVM
  // dependency at all. Under Verilator the first $error stops the run with a
  // nonzero exit status (default +verilator+error+limit of 1); the regression
  // and checker-efficacy scripts (run_test.sh) require exit 0 and TEST PASSED
  // for a pass and match the assertion name for an expected failure.
  // +wrr_sva_silent (checker-efficacy runs only) suppresses reports; such a
  // run never passes (wrr_base_test).
  bit sva_silent = $test$plusargs("wrr_sva_silent");
  // D6 switch (see CHECK_GNT_ID_IDLE). Off by default; the regression runs it
  // once (wrr_smoke_test, +wrr_d6_dontcare) to show the switch works.
  bit gnt_id_idle_on = CHECK_GNT_ID_IDLE && !$test$plusargs("wrr_d6_dontcare");
  // Every switch that changes what is checked is announced at time 0.
  initial begin
    if (sva_silent)
      $display("WRR_SVA_MODE %m: +wrr_sva_silent: assertion failures are not reported (checker-efficacy runs only; such a run never passes)");
    if (!gnt_id_idle_on)
      $display("WRR_SVA_MODE %m: D6 don't-care: a_gnt_id_idle is off (gnt_id not checked on no-grant cycles)");
  end
  function automatic void sva_fail(string msg);
    if (sva_silent) return;
    $error("WRR_SVA %s", msg);
  endfunction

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
  //   Cover:    c_grant, c_no_grant (cycles out of reset).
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
  //   Cover:    c_no_grant.
  a_gnt_id_idle: assert property (@(posedge clk) !rst && gnt_id_idle_on && gnt_w == '0 |-> gnt_id == '0)
    else sva_fail($sformatf("%m: gnt_id=%0d with no grant", $sampled(gnt_id)));

  // a_gnt_id_match
  //   Intent:   the encoded id names the one-hot grant.
  //   Spec:     ARB-REQ-001; MAS §5, §16.1 "gnt_w[gnt_id] == 1".
  //   Fails if: a grant is given and gnt_w[gnt_id] is 0.
  //   Cover:    c_grant.
  a_gnt_id_match: assert property (@(posedge clk) !rst && gnt_w != '0 |-> gnt_w[gnt_id])
    else sva_fail($sformatf("%m: gnt_w=%h gnt_id=%0d", $sampled(gnt_w), $sampled(gnt_id)));

  // ARB-REQ-002 (MAS §6.3): only a requesting requestor is granted (the credit
  // half of the rule reads internal state: a_gnt_has_credit in wrr_select_sva).
  // a_gnt_to_requestor
  //   Intent:   only a requesting requestor is granted.
  //   Spec:     ARB-REQ-002; MAS §6.3.
  //   Fails if: the granted requestor's req bit is 0.
  //   Cover:    c_grant.
  a_gnt_to_requestor: assert property (@(posedge clk) !rst && gnt_w != '0 |-> req[gnt_id])
    else sva_fail($sformatf("%m: gnt_id=%0d req=%h", $sampled(gnt_id), $sampled(req)));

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

  // Scan start as seen on the pins: 0 after a reset edge, winner + 1 after
  // each consumed grant, unchanged otherwise (MAS §6.3, §10.3; D3: a grant
  // without ack moves nothing; D5: a refill cycle moves nothing). Used only
  // by a_hold_without_ack, to tell which newly arrived requestors come before
  // the held one in scan order.
  logic [ID_BITS-1:0] scan_start;
  always @(posedge clk)
    if (rst)                    scan_start <= '0;
    else if (gnt_w != '0 && ack) scan_start <= ID_BITS'((32'(gnt_id) + 1) % N);
  // Scan-order distance from the scan start p to requestor i.
  function automatic int unsigned scan_dist(logic [ID_BITS-1:0] p, logic [ID_BITS-1:0] i);
    return (32'(i) + N - 32'(p)) % N;
  endfunction

  // ARB-REQ-006 (D3): without ack the grant stays on the same requestor while
  // it keeps requesting. Nothing moved (no credit, no pointer), so the only
  // allowed move is to a requestor that was not requesting in the stalled
  // cycle and comes before the held one in scan order from the scan start
  // (MAS §6.3: the first requestor with credit wins; whether the newcomer has
  // credit is wrr_select_sva's a_select).
  property p_hold;
    logic [ID_BITS-1:0] g, p;
    logic [N-1:0]       r;
    @(posedge clk) (!rst && gnt_w != '0 && !ack, g = gnt_id, p = scan_start, r = req)
      |-> ##1 (rst || gnt_w == $past(gnt_w) || !req[g]
               || (gnt_w != '0 && !r[gnt_id] && scan_dist(p, gnt_id) < scan_dist(p, g)));
  endproperty
  // a_hold_without_ack
  //   Intent:   an unacknowledged grant stays on its requestor while it requests.
  //   Spec:     ARB-REQ-006; D3/FD-4; MAS §5, §6.2, §6.3.
  //   Fails if: the grant moves without ack while the held requestor still requests,
  //             except to a newly arrived requestor before it in scan order.
  //   Cover:    c_stall, c_stall_req_stable, c_stall_preempted.
  a_hold_without_ack: assert property (p_hold)
    else sva_fail($sformatf("%m: grant moved from %h to %h without ack (req %h -> %h, scan start %0d)",
                            $past(gnt_w), $sampled(gnt_w), $past(req), $sampled(req), $past(scan_start)));


  // ARB-REQ-019 (MAS §4.1, §6.2, §14.2): no starvation, from the pins alone.
  // A requestor that keeps requesting waits through at most
  // (N-1)*(2**PRIORITY_W + 1) consumed grants to others: the others' credits
  // from the last refill (at most 2**PRIORITY_W each, the largest weight + 1),
  // then a refill that gives it credit, then at most N-1 more. A grant to it
  // (even without ack), a dropped request or a reset ends the wait; a stalled
  // grant consumes nothing and does not count.
  localparam int unsigned WAIT_BOUND = (N - 1) * ((1 << PRIORITY_W) + 1);
  int unsigned pin_wait [N];
  int unsigned pin_wait_max_now;
  always @(posedge clk)
    for (int i = 0; i < N; i++)
      if (rst || !req[i] || gnt_w[i]) pin_wait[i] <= 0;
      else if (gnt_w != '0 && ack)    pin_wait[i] <= pin_wait[i] + 1;
  always_comb begin
    pin_wait_max_now = 0;
    for (int i = 0; i < N; i++) if (pin_wait[i] > pin_wait_max_now) pin_wait_max_now = pin_wait[i];
  end
  for (genvar i = 0; i < N; i++) begin : g_wait
    // a_wait_bounded
    //   Intent:   no requestor that keeps requesting starves.
    //   Spec:     ARB-REQ-019; MAS §4.1, §6.2, §14.2.
    //   Fails if: requestor i keeps requesting through more than
    //             (N-1)*(2**PRIORITY_W+1) consumed grants to others.
    //   Cover:    c_wait_past_pass.
    a_wait_bounded: assert property (@(posedge clk) !rst |-> pin_wait[i] <= WAIT_BOUND)
      else sva_fail($sformatf("%m: requestor %0d kept requesting through %0d grants to others (bound %0d)",
                              i, $sampled(pin_wait[i]), WAIT_BOUND));
  end

  // ------------------------------------------------- antecedent coverage
  // This checker's own antecedent covers, so it shows its properties doing
  // work wherever it is reused (each tier-2 module keeps its own set):
  //   c_grant            a_gnt_onehot0, a_gnt_id_match, a_gnt_to_requestor, a_no_x_outputs
  //   c_no_grant         a_gnt_id_idle
  //   c_refill_with_req  a_progress_after_refill
  //   c_stall            a_hold_without_ack
  //   c_stall_req_stable a_hold_without_ack with the held requestor still requesting
  //   c_stall_preempted  a_hold_without_ack's allowed move: a newcomer before the held requestor
  //   c_prio_write       a_no_x_inputs (prio and prio_id in use)
  //   c_wait_past_pass   a_wait_bounded's long case: a wait of more than N-1 grants
  //                      to others, which needs a refill inside the wait
  c_grant:            cover property (@(posedge clk) !rst && gnt_w != '0);
  c_no_grant:         cover property (@(posedge clk) !rst && gnt_w == '0);
  c_refill_with_req:  cover property (@(posedge clk) !rst && req != '0 && gnt_w == '0);
  c_stall:            cover property (@(posedge clk) !rst && gnt_w != '0 && !ack);
  c_stall_req_stable: cover property (@(posedge clk) (!rst && gnt_w != '0 && !ack) ##1 (!rst && req == $past(req)));
  c_stall_preempted:  cover property (@(posedge clk) (!rst && gnt_w != '0 && !ack)
                                       ##1 (!rst && gnt_w != '0 && gnt_w != $past(gnt_w) && req[$past(gnt_id)]));
  c_prio_write:       cover property (@(posedge clk) !rst && prio_upt);
  c_wait_past_pass:   cover property (@(posedge clk) !rst && pin_wait_max_now > N - 1);
endmodule
