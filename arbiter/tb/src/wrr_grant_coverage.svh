// Per-grant coverage for the weighted round robin arbiter (ARB-REQ-003, 004,
// 007, 011, 017, 018): who is served, with which weight, how far the scan
// went from the previous winner, whether it wrapped, how long the winner
// waited, whole quotas consumed back to back, and where the scan starts after
// a refill (D5). One of four subscribers on the monitor's analysis port (see
// wrr_coverage.svh), sampled from observed pin activity only, never from the
// reference model or DUT internals.
//
// Like the other collectors it records what happened and does not model the
// arbiter: no credits, no quota and no pointer. Its state is observation of
// the pins only: the weights last written on prio_upt (shadow_prio), the
// weight in force for each requestor (round_prio: shadow_prio as it stood at
// the last no-grant cycle, including a write in that cycle, D4; every
// no-grant cycle refills all credits from it, MAS §6.2), the last consumed
// winner (the skip reference), the run of consecutive grants to it, whether
// a refill cycle came since the last consumed grant, and how long each
// requestor has been requesting. That state only chooses the bin a sample
// falls in; it never supplies an expected value.
//
// Covergroups (closure targets in docs/testplan.md, "Coverage closure"):
//   cg_grant     per consumed grant: id, weight in force, wrap,  ARB-REQ-003, 004, 007, 011, 017, 018
//                quota, scan skip distance, wait before the
//                grant, first grant after a refill × skip and × wrap
// The FCOV report line carries this component's full path; it is printed
// once per run (fcov_dump), in report_phase or, if the run ends early, in
// pre_abort.
class wrr_grant_coverage extends uvm_subscriber #(wrr_cycle_item);
  `uvm_component_utils(wrr_grant_coverage)

  int unsigned shadow_prio[N];     // weight last written to i on prio_upt (observed)
  int unsigned round_prio[N];      // weight in force: shadow_prio at the last no-grant cycle (D4)
  int          last_consumed_id;   // -1: none since reset
  int unsigned run_len;            // consecutive consumed grants to one requestor in one round
  int unsigned wait_len[N];        // cycles requestor i has requested since its last consumed grant
  bit          refill_seen;        // a refill cycle (requests, no grant) since the last consumed grant
  longint unsigned n_grant;
  bit          dumped;             // FCOV line already printed

  // Per consumed grant (ARB-REQ-003, 011, 017, 018).
  covergroup cg_grant with function sample(int unsigned s_id, int unsigned s_weight, bit s_wrap,
                                           int unsigned s_run, int unsigned s_skip, int unsigned s_wait,
                                           bit s_after_refill);
    // ARB-REQ-017: every requestor index of the configuration is served.
    cp_id : coverpoint s_id {
      bins ids[] = {[0:N-1]};
    }
    // ARB-REQ-003/017: the boundary indices 0 and N-1 against the rest, for x_id_weight.
    cp_id_class : coverpoint s_id {
      bins first = {0};
      bins mid   = {[1:N-2]};
      bins last  = {N-1};
    }
    // ARB-REQ-011/018: weight in force for the requestor served (the weight
    // its credits were refilled from at the last no-grant cycle).
    cp_weight : coverpoint s_weight {
      bins zero = {0};
      bins mid  = {[1:MAX_PRIO-1]};
      bins max  = {MAX_PRIO};
    }
    // ARB-REQ-003: the scan wrapped past N-1 since the previous consumed grant.
    cp_wrap : coverpoint s_wrap {
      bins no_wrap = {0};
      bins wrap    = {1};
    }
    // ARB-REQ-011: a requestor's whole quota (weight in force + 1 grants)
    // consumed back to back within one round, for zero, middle and maximum
    // weights. A weight written in a granted cycle takes effect at the next
    // refill only, so it does not change the quota counted here.
    cp_quota_complete : coverpoint s_weight iff (s_run == s_weight + 1) {
      bins zero = {0};
      bins mid  = {[1:MAX_PRIO-1]};
      bins max  = {MAX_PRIO};
    }
    // ARB-REQ-003 (MAS §6.3): distance from the previous consumed winner to
    // this one, in scan order, minus one (observed from gnt_id only; the
    // first grant after reset counts from N-1): the next index, one skipped,
    // up to half way round, further, and the same winner again (the scan went
    // all the way round: N-1). On N=2 the only skip besides `none` is the
    // same winner, so `one` is empty there.
    cp_skip : coverpoint s_skip {
      bins none        = {0};
      bins one         = {[1:(N > 2 ? 1 : 0)]};
      bins near        = {[2:N/2]};
      bins far         = {[N/2+1:N-2]};
      bins same_winner = {N-1};
    }
    // ARB-REQ-008/011: wait before the grant, for the weight cross below.
    cp_grant_wait : coverpoint s_wait {
      bins wait_0    = {0};
      bins wait_1_3  = {[1:3]};
      bins wait_4_up = {[4:$]};
    }
    // ARB-REQ-003/007 (MAS §6.3 vs §7.1 step 5, testplan D5): the first
    // consumed grant after a refill cycle, against every later one. The scan
    // position of that grant (skip from the previous winner, and whether it
    // wrapped) shows where the scan started after the refill: under D5 the
    // refill leaves the pointer at the previous winner + 1, so `none` there
    // means the requestor at the pointer won.
    cp_refill_first : coverpoint s_after_refill {
      bins first = {1};
      bins later = {0};
    }
    // ARB-REQ-003/007: scan skip distance of the first grant after a refill.
    x_refill_skip : cross cp_refill_first, cp_skip;
    // ARB-REQ-003/007: the first grant after a refill wrapping past N-1 or not.
    x_refill_wrap : cross cp_refill_first, cp_wrap;
    // ARB-REQ-011/017/018: boundary requestors with each weight class.
    x_id_weight : cross cp_id_class, cp_weight;
    // ARB-REQ-011/018: requestors of each weight class served both at once
    // and after waiting behind others.
    x_weight_wait : cross cp_weight, cp_grant_wait;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_grant    = new();
    // Unique instance name, so a merged report keeps each instance apart.
    cg_grant.set_inst_name({get_full_name(), ".cg_grant"});
    last_consumed_id = -1;
  endfunction

  function void write(wrr_cycle_item t);
    bit granted = (t.gnt_w != '0);
    if (t.rst) begin
      foreach (shadow_prio[i]) shadow_prio[i] = 0;
      foreach (round_prio[i]) round_prio[i] = 0;
      foreach (wait_len[i]) wait_len[i] = 0;
      refill_seen = 0;
      last_consumed_id = -1;
      run_len = 0;
      return;
    end
    if (!granted && t.req != '0) refill_seen = 1;
    if (granted && t.ack) begin
      int id = int'(t.gnt_id);
      // Same id again: the scan went all the way round, so that is a wrap too.
      bit wrap = last_consumed_id >= 0 && id <= last_consumed_id;
      int prev = (last_consumed_id < 0) ? N - 1 : last_consumed_id;
      int unsigned skip = (32'(id) + 2 * N - 32'(prev) - 1) % N;
      run_len = (id == last_consumed_id) ? run_len + 1 : 1;
      cg_grant.sample(id, round_prio[id], wrap, run_len, skip, wait_len[id], refill_seen);
      refill_seen = 0;
      n_grant++;
      wait_len[id] = 0;
      last_consumed_id = id;
    end
    for (int i = 0; i < N; i++)
      if (t.req[i] && !(granted && t.ack && int'(t.gnt_id) == i)) wait_len[i]++;
      else if (!t.req[i]) wait_len[i] = 0;
    if (t.prio_upt) shadow_prio[t.prio_id] = 32'(t.prio);
    // Every no-grant cycle refills all credits (MAS §6.2: no eligible
    // requestor; with no request at all nobody is eligible either) from the
    // weights as written up to and including this cycle (D4). It ends the
    // round: a run of grants cannot continue across it.
    if (!granted) begin
      run_len = 0;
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
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_grant samples=%0d pct=%0.1f", p, n_grant, cg_grant.get_inst_coverage()), UVM_NONE)
  endfunction
endclass
