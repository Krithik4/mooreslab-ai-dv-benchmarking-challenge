// Fairness, round-quota and progress coverage for the weighted round robin
// arbiter (ARB-REQ-008, 011, 018, 019): one of four subscribers on the
// monitor's analysis port (see wrr_coverage.svh), sampled from observed pin
// activity only (the monitor's items), never from the reference model or DUT
// internals.
//
// Like wrr_coverage it records what happened and does not model the
// arbiter: no credits, no quota and no pointer. Its state is observation of
// the pins only: the weights last written on prio_upt (shadow_prio), the
// weight in force for each requestor (round_prio: shadow_prio as it stood at
// the last no-grant cycle, including a write in that cycle, D4; every
// no-grant cycle refills all credits from it, MAS §6.2), grants to others
// since each requestor started waiting, grants per requestor in the current
// round and whether another requestor's grant came between two of them, the
// last consumed winner, and whether the previous cycle was a refill or a
// stalled grant. That state only chooses the bin a sample falls in; it never
// supplies an expected value. Pass/fail comes from the scoreboard and the
// assertions.
//
// Illegal bins mark outcomes the MAS forbids, read off the pins: a second
// cycle with requests and no grant right after a refill (cg_progress; mirrors
// a_progress_after_refill, MAS §6.2, §9.2), and a wait of more grants to
// others than the ARB-REQ-019 bound (N-1)*(MAX_PRIO+2) (cg_fair over_bound;
// mirrors a_wait_total, MAS §4.1, §14.2). The round-quota bound is the
// assertions' (a_gnt_has_credit, a_consume_credit): cg_round records how much of
// its quota each requestor used in a round, it does not judge it.
//
// Covergroups (closure targets in docs/testplan.md, "Coverage closure"):
//   cg_fair      grants to others before a requestor's grant,    ARB-REQ-019
//                by the weight class of the granted requestor
//   cg_round     per requestor at the end of each round: whole    ARB-REQ-011, 018
//                quota used, used interleaved with others, or
//                partly used, by weight class
//   cg_progress  no second no-grant cycle while requesting       ARB-REQ-008
// Each covergroup's FCOV report line carries this component's full path. The
// lines are printed once per run (fcov_dump): in report_phase, or, if the run
// ends early, in pre_abort (UVM_FATAL, error limit) or just before one of
// this component's illegal bins stops it.
class wrr_fair_coverage extends uvm_subscriber #(wrr_cycle_item);
  `uvm_component_utils(wrr_fair_coverage)

  int unsigned shadow_prio[N];  // weight last written to i on prio_upt (observed)
  int unsigned round_prio[N];   // weight in force: shadow_prio at the last no-grant cycle (D4)
  int          last_consumed_id; // -1: none since reset
  bit          prev_stall;      // previous cycle: a grant held without ack
  int unsigned prev_stall_id;   // the requestor held in that cycle
  longint unsigned n_fair, n_progress, n_round;

  // ARB-REQ-019 (MAS §4.1, §14.2): how many grants to others a requestor
  // waited through before its own grant (counted from the pins; a grant to it,
  // even stalled, ends the wait). Bins against the bound: none; fewer than one
  // full pass of the others; exactly N-1, the longest wait a requestor with
  // credit can see (a_wait_eligible); more, which needs a refill inside the
  // wait (the requestor had used its credit); and near the overall bound
  // (N-1)*(MAX_PRIO+2) that a_wait_total checks: every other requestor used a
  // full quota of the highest weight, (N-1)*(MAX_PRIO+1) grants or more, up
  // to the bound. A wait past the bound is an illegal bin.
  localparam int unsigned WAIT_BOUND = (N - 1) * (MAX_PRIO + 2);
  covergroup cg_fair with function sample(int unsigned s_others, int unsigned s_weight);
    // ARB-REQ-019: grants to others waited through, against the N-1 bound.
    cp_wait_grants : coverpoint s_others {
      bins none        = {0};
      bins within_pass = {[1:N-2]};
      bins full_pass   = {N-1};
      bins over_refill = {[N:(N-1)*(MAX_PRIO+1)-1]};
      bins near_bound  = {[(N-1)*(MAX_PRIO+1):WAIT_BOUND]};
      // More than the bound: a requestor starved (a_wait_total fails too).
      illegal_bins over_bound = {[WAIT_BOUND+1:$]};
    }
    // ARB-REQ-011/019: weight class of the requestor that waited (the weight
    // in force for it, observed), so the bound is seen to hold for the
    // lowest, middle and highest weights alike.
    cp_fair_weight : coverpoint s_weight {
      bins zero = {0};
      bins mid  = {[1:MAX_PRIO-1]};
      bins max  = {MAX_PRIO};
    }
    // ARB-REQ-019 per weight class: every wait class for every weight class.
    x_fair_weight : cross cp_wait_grants, cp_fair_weight;
  endgroup

  // ARB-REQ-008 (MAS §6.2, §9.2): what follows a cycle with requests but no
  // grant (a refill), from the pins: a grant consumed, a grant held without
  // ack, or no request. Sampled only on the cycle after such a refill. A
  // second cycle with requests and no grant is forbidden (MAS §6.2: the
  // refill makes every requestor eligible; §9.2: at most 2 cycles to a
  // grant): illegal bin no_progress, which mirrors a_progress_after_refill.
  covergroup cg_progress with function sample(int unsigned s_next);
    // ARB-REQ-008: the cycle after a refill.
    cp_after_refill : coverpoint s_next {
      bins granted_ack   = {0};
      bins granted_stall = {1};
      bins no_request    = {2};
      illegal_bins no_progress = {3};
    }
  endgroup
  // ARB-REQ-011/018 (MAS §6.2, §14.2): how much of its quota (weight + 1
  // grants) each requestor used in a round, sampled for every requestor at
  // the no-grant cycle that ends the round, whether its grants came back to
  // back or interleaved with other requestors' grants. The weight class is
  // the weight in force in that round (a weight written in a granted cycle
  // takes effect at the next refill only). Records, does not judge: more
  // grants than weight + 1 fall in no bin, and a_gnt_has_credit / a_consume_credit
  // and the scoreboard fail them.
  covergroup cg_round with function sample(int unsigned s_weight, int unsigned s_used, bit s_mixed);
    // The whole quota used in the round, per weight class.
    cp_round_full : coverpoint s_weight iff (s_used == s_weight + 1) {
      bins zero = {0};
      bins mid  = {[1:MAX_PRIO-1]};
      bins max  = {MAX_PRIO};
    }
    // The whole quota used with other requestors' grants in between (the
    // round-robin case with several requestors; a weight-0 quota is one grant,
    // so it cannot be interleaved).
    cp_round_full_mixed : coverpoint s_weight iff (s_used == s_weight + 1 && s_mixed) {
      bins mid  = {[1:MAX_PRIO-1]};
      bins max  = {MAX_PRIO};
    }
    // Some but not all of the quota used before the round ended (the
    // requestor stopped requesting; the refill then replaces its leftover).
    cp_round_partial : coverpoint s_weight iff (s_used != 0 && s_used <= s_weight) {
      bins mid  = {[1:MAX_PRIO-1]};
      bins max  = {MAX_PRIO};
    }
  endgroup
  int unsigned round_used[N];   // grants consumed by i since the last no-grant cycle or reset
  bit          round_mixed[N];  // another requestor's grant came between two of i's grants this round
  int unsigned others[N];       // grants to others since requestor i started waiting
  bit          prev_refill;     // previous cycle: requests, no grant
  bit          dumped;          // FCOV lines already printed

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_fair     = new();
    cg_round    = new();
    cg_progress = new();
    // Unique instance names, so a merged report keeps each instance apart.
    cg_fair.set_inst_name({get_full_name(), ".cg_fair"});
    cg_round.set_inst_name({get_full_name(), ".cg_round"});
    cg_progress.set_inst_name({get_full_name(), ".cg_progress"});
    last_consumed_id = -1;
  endfunction

  function void write(wrr_cycle_item t);
    bit granted = (t.gnt_w != '0);
    if (t.rst) begin
      foreach (shadow_prio[i]) shadow_prio[i] = 0;
      foreach (round_prio[i]) round_prio[i] = 0;
      foreach (others[i]) others[i] = 0;
      foreach (round_used[i]) round_used[i] = 0;
      foreach (round_mixed[i]) round_mixed[i] = 0;
      last_consumed_id = -1;
      prev_refill = 0;
      prev_stall = 0;
      return;
    end
    // An illegal bin stops the run inside sample(), so print the lines first.
    if ((prev_refill && !granted && t.req != '0) || (granted && others[t.gnt_id] > WAIT_BOUND))
      fcov_dump();
    if (prev_refill) begin
      cg_progress.sample(granted ? (t.ack ? 0 : 1) : (t.req == '0 ? 2 : 3));
      n_progress++;
    end
    prev_refill = !granted && t.req != '0;
    // Once per grant: a held (stalled) grant continuing from the previous
    // cycle is the same grant, not another sample of `none`.
    if (granted && !(prev_stall && int'(t.gnt_id) == prev_stall_id)) begin
      cg_fair.sample(others[t.gnt_id], round_prio[t.gnt_id]);
      n_fair++;
    end
    for (int i = 0; i < N; i++)
      if (!t.req[i] || (granted && int'(t.gnt_id) == i)) others[i] = 0;
      else if (granted && t.ack) others[i]++;
    prev_stall    = granted && !t.ack;
    prev_stall_id = int'(t.gnt_id);
    if (granted && t.ack) begin
      int id = int'(t.gnt_id);
      if (round_used[id] != 0 && last_consumed_id != id) round_mixed[id] = 1;
      round_used[id]++;
      last_consumed_id = id;
    end
    if (t.prio_upt) shadow_prio[t.prio_id] = 32'(t.prio);
    // Every no-grant cycle refills all credits (MAS §6.2) from the weights as
    // written up to and including this cycle (D4): the round ends here.
    if (!granted) begin
      for (int i = 0; i < N; i++) begin
        if (round_used[i] != 0) begin
          cg_round.sample(round_prio[i], round_used[i], round_mixed[i]);
          n_round++;
        end
        round_used[i] = 0;
        round_mixed[i] = 0;
      end
      foreach (round_prio[i]) round_prio[i] = shadow_prio[i];
    end
  endfunction

  function void report_phase(uvm_phase phase);
    fcov_dump();
  endfunction

  // UVM calls this on every component before it ends a run early.
  function void pre_abort();
    fcov_dump();
  endfunction

  function void fcov_dump();
    string p;
    if (dumped) return;
    dumped = 1;
    p = get_full_name();
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_fair samples=%0d pct=%0.1f", p, n_fair, cg_fair.get_inst_coverage()), UVM_NONE)
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_round samples=%0d pct=%0.1f", p, n_round, cg_round.get_inst_coverage()), UVM_NONE)
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_progress samples=%0d pct=%0.1f", p, n_progress, cg_progress.get_inst_coverage()), UVM_NONE)
  endfunction
endclass
