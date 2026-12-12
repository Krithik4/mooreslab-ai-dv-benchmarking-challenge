// Functional coverage, sampled from observed pin activity only (the monitor's
// items), never from the reference model or DUT internals. A shadow copy of
// the weights is rebuilt from observed prio_upt/reset inputs, so weight bins
// need no DUT state.
//
// The coverage records what happened; it does not model the arbiter. It
// keeps no credits, no round quota and no pointer: refill, selection and
// pointer movement live only in the reference model (scoreboard) and the
// assertions. Its state is observation of the pins only: the weights last
// written on prio_upt (shadow_prio), which weights were rewritten since the
// last no-grant cycle, the last consumed winner, grants per requestor since
// the last no-grant cycle (and whether another requestor's grant came
// between two of them), whether a refill cycle came since the last
// consumed grant, and wait and stall counters. That
// state only chooses the bin a sample falls in; it never supplies an
// expected value. Pass/fail comes from the scoreboard and the assertions.
// Illegal bins mark outcomes the MAS forbids, read off the pins: two grant
// bits, a grant to a requestor that is not requesting, gnt_id not naming the
// gnt_w bit (one cycle each; they mirror a_gnt_onehot0, a_gnt_to_requestor,
// a_gnt_id_match), a second cycle with requests and no grant right after
// a refill (cg_progress; mirrors a_progress_after_refill, MAS §6.2, §9.2),
// and a wait of more grants to others than the ARB-REQ-019 bound
// (N-1)*(MAX_PRIO+2) (cg_fair over_bound; mirrors a_wait_total, MAS §4.1,
// §14.2). They classify what was observed; none uses a predicted value. The
// round-quota bound is the assertions' (a_gnt_has_credit, a_consume):
// cg_round records how much of its quota each requestor used in a round,
// it does not judge it.
//
// Covergroups (closure targets in docs/testplan.md, "Coverage closure"):
//   cg_cycle     per-cycle event, request population, updates   ARB-REQ-001..003, 007, 009, 010, 015
//   cg_grant     per consumed grant: id, weight, wrap, quota,    ARB-REQ-003, 004, 007, 011, 017, 018
//                scan skip distance, wait before the grant, first
//                grant after a refill × skip and × wrap
//   cg_temporal  stall-run length, population and how it ends,   ARB-REQ-006, 008, 011, 012
//                wait length
//   cg_reset     reset cycles: traffic, ack, update, weights     ARB-REQ-012, 013
//   cg_fair      grants to others before a requestor's grant,    ARB-REQ-019
//                by the weight class of the granted requestor
//   cg_round     per requestor at the end of each round: whole    ARB-REQ-011, 018
//                quota used, used interleaved with others, or
//                partly used, by weight class
//   cg_progress  no second no-grant cycle while requesting       ARB-REQ-008
// Each covergroup's FCOV report line carries this component's full path. The
// lines are printed once per run (fcov_dump): in report_phase, or, if the run
// ends early, in pre_abort (UVM_FATAL, error limit) or just before an illegal
// bin stops it.
class wrr_coverage extends uvm_subscriber #(wrr_cycle_item);
  `uvm_component_utils(wrr_coverage)

  typedef enum {EV_GRANT_ACK, EV_GRANT_STALL, EV_NOGRANT_IDLE, EV_NOGRANT_EXHAUSTED} wrr_event_e;
  // How a run of stalled cycles ended (ARB-REQ-006, 012).
  typedef enum {STALL_END_ACK, STALL_END_WITHDRAWN, STALL_END_PREEMPTED, STALL_END_RESET} wrr_stall_end_e;
  // Weight-update context (ARB-REQ-010): which requestor is updated in which kind of cycle.
  typedef enum {UPT_GRANTED_ACK, UPT_GRANTED_STALL, UPT_OTHER_ACK, UPT_OTHER_STALL,
                UPT_OTHER_IDLE, UPT_OTHER_REFILL} wrr_upt_kind_e;
  // Written weight against the weight last written to the same requestor (ARB-REQ-009/010).
  typedef enum {UPT_RAISE, UPT_LOWER, UPT_SAME} wrr_upt_dir_e;

  int unsigned shadow_prio[N];
  int          last_consumed_id;   // -1: none since reset
  int unsigned run_len;            // consecutive consumed grants to one requestor in one round
  int unsigned stall_len;          // length of the current run of stalled cycles
  int unsigned stall_pop;          // request population when the stall run started
  int unsigned wait_len[N];        // cycles requestor i has requested since its last consumed grant
  int unsigned used[N];            // grants consumed by i since the last no-grant cycle (observed)
  int unsigned stall_id;           // requestor held by the current stall run
  bit          refill_seen;        // a refill cycle (requests, no grant) since the last consumed grant
  bit          rewritten[N];       // weight written in a granted cycle since the last no-grant cycle
  longint unsigned n_cycle, n_grant, n_temporal, n_reset;

  // Per-cycle behavior (ARB-REQ-001..010). Every bin and cross bin below is
  // reachable: cross ignore_bins are not supported by this tool (COVERIGN),
  // so impossible combinations are excluded by construction instead.
  covergroup cg_cycle with function sample(wrr_event_e s_ev, int unsigned s_req_pop,
                                           int unsigned s_gnt_pop, bit s_upt, int unsigned s_upt_val,
                                           wrr_upt_kind_e s_upt_kind, int unsigned s_upt_id,
                                           bit s_ack_without_grant, bit s_gnt_to_idle,
                                           bit s_id_mismatch, bit s_upt_in_round,
                                           wrr_upt_dir_e s_upt_dir);
    // ARB-REQ-003/007 (MAS §6.2, §7.1): each arbitration outcome occurs.
    cp_event : coverpoint s_ev {
      bins grant_ack       = {EV_GRANT_ACK};
      bins grant_stall     = {EV_GRANT_STALL};
      bins nogrant_idle    = {EV_NOGRANT_IDLE};
      bins nogrant_refill  = {EV_NOGRANT_EXHAUSTED};
    }
    // ARB-REQ-003/007: the same events while someone requests (idle is
    // impossible there); the cross with the request population uses this one.
    cp_busy_event : coverpoint s_ev iff (s_req_pop != 0) {
      bins grant_ack      = {EV_GRANT_ACK};
      bins grant_stall    = {EV_GRANT_STALL};
      bins nogrant_refill = {EV_NOGRANT_EXHAUSTED};
    }
    // ARB-REQ-002/003 (MAS §5 req): request density from none to all N.
    cp_req_pop : coverpoint s_req_pop {
      bins none = {0};
      bins one  = {1};
      bins some = {[2:N-1]};
      bins all  = {N};
    }
    // ARB-REQ-003/007: request population while busy (one, several, all), for x_req_event.
    cp_busy_req_pop : coverpoint s_req_pop iff (s_req_pop != 0) {
      bins one  = {1};
      bins some = {[2:N-1]};
      bins all  = {N};
    }
    // ARB-REQ-001: one-hot grant; two or more grant bits is illegal.
    cp_gnt_pop : coverpoint s_gnt_pop {
      bins none = {0};
      bins one  = {1};
      illegal_bins multi = {[2:N]};
    }
    // ARB-REQ-002: a grant to a requestor that is not requesting is illegal.
    cp_gnt_to_idle : coverpoint s_gnt_to_idle {
      bins ok = {0};
      illegal_bins to_idle = {1};
    }
    // ARB-REQ-001 (MAS §5): gnt_id must name the gnt_w bit; a grant whose
    // gnt_id bit is clear is illegal. Never vacuous: sampled every cycle.
    cp_id_match : coverpoint s_id_mismatch {
      bins ok = {0};
      illegal_bins id_mismatch = {1};
    }
    // ARB-REQ-009: written weight value classes (MAS §6.1).
    cp_upt_val : coverpoint s_upt_val iff (s_upt) {
      bins zero = {0};
      bins mid  = {[1:MAX_PRIO-1]};
      bins max  = {MAX_PRIO};
    }
    // ARB-REQ-009/015: updated index boundaries.
    cp_upt_id : coverpoint s_upt_id iff (s_upt) {
      bins first = {0};
      bins mid   = {[1:N-2]};
      bins last  = {N-1};
    }
    // ARB-REQ-010: update to the granted requestor or another one, in every
    // kind of cycle (MAS §6.1 "can coincide with ack", §11.1 "at any time").
    cp_upt_kind : coverpoint s_upt_kind iff (s_upt) {
      bins granted_ack   = {UPT_GRANTED_ACK};
      bins granted_stall = {UPT_GRANTED_STALL};
      bins other_ack     = {UPT_OTHER_ACK};
      bins other_stall   = {UPT_OTHER_STALL};
      bins other_idle    = {UPT_OTHER_IDLE};
      bins other_refill  = {UPT_OTHER_REFILL};
    }
    // D7: ack with no grant is legal stimulus with no effect.
    cp_ack_without_grant : coverpoint s_ack_without_grant {
      bins seen = {1};
    }
    // ARB-REQ-010 (D4): the weight of a requestor that has already been
    // granted in the current round (since the last no-grant cycle) is
    // rewritten. The new weight must only apply from the next refill
    // (a_refill, scoreboard).
    cp_upt_in_round : coverpoint s_upt_in_round iff (s_upt) {
      bins in_round = {1};
    }
    // ARB-REQ-009/010: the update raises, lowers or rewrites the requestor's
    // weight (old weight: the one last written on prio_upt, 0 after reset).
    cp_upt_dir : coverpoint s_upt_dir iff (s_upt) {
      bins raise = {UPT_RAISE};
      bins lower = {UPT_LOWER};
      bins same  = {UPT_SAME};
    }
    // ARB-REQ-009/010: each update context with each value class.
    x_upt_kind_val : cross cp_upt_kind, cp_upt_val;
    // ARB-REQ-009/010: each update context with each direction of change.
    x_upt_kind_dir : cross cp_upt_kind, cp_upt_dir;
    // ARB-REQ-003/007: each outcome with one, several and all requestors active.
    x_req_event : cross cp_busy_req_pop, cp_busy_event;
  endgroup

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
    // ARB-REQ-011/018: weight of the requestor served.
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
    // ARB-REQ-011: a requestor's whole quota (weight + 1 grants) consumed back
    // to back within one round, for zero, middle and maximum weights. s_run is
    // passed as 0 (no sample) when the requestor's weight was rewritten in a
    // granted cycle of this round: its credits still come from the weight in
    // force at the last refill, so run == new weight + 1 would not be a quota.
    cp_quota_complete : coverpoint s_weight iff (s_run == s_weight + 1) {
      bins zero = {0};
      bins mid  = {[1:MAX_PRIO-1]};
      bins max  = {MAX_PRIO};
    }
    // ARB-REQ-003 (MAS §6.3): distance from the previous consumed winner to
    // this one, in scan order, minus one (observed from gnt_id only; the
    // first grant after reset counts from N-1): the next index, one skipped,
    // up to half way round, further. The same winner again is cp_quota_complete.
    cp_skip : coverpoint s_skip {
      bins none     = {0};
      bins one      = {1};
      bins near     = {[2:N/2]};
      bins far      = {[N/2+1:N-1]};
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

  // Temporal behavior (ARB-REQ-006, 008, 011).
  covergroup cg_temporal with function sample(bit s_is_stall, int unsigned s_len, int unsigned s_pop,
                                              wrr_stall_end_e s_end);
    // ARB-REQ-006: length of a run of consecutive stalled cycles (grant held, no ack).
    cp_stall_len : coverpoint s_len iff (s_is_stall) {
      bins len_1     = {1};
      bins len_2_3   = {[2:3]};
      bins len_4_7   = {[4:7]};
      bins len_8_up  = {[8:$]};
    }
    // ARB-REQ-008/011: cycles a requestor waited, while requesting, before its
    // grant was consumed, in steps that scale with N: up to half a pass over
    // the requestors, up to a full pass, longer.
    cp_wait_len : coverpoint s_len iff (!s_is_stall) {
      bins wait_0    = {0};
      bins half_pass = {[1:N/2]};
      bins full_pass = {[N/2+1:N]};
      bins longer    = {[N+1:$]};
    }
    // ARB-REQ-006 (MAS §5 ack): a stall with a single requestor and with competing requestors.
    cp_stall_pop : coverpoint s_pop iff (s_is_stall) {
      bins one  = {1};
      bins many = {[2:N]};
    }
    // ARB-REQ-006/012 (D3): a stall ends by ack; by the held requestor
    // withdrawing its request; by a newly arrived requestor earlier in scan
    // order taking the grant while the held one still requests; or by a reset.
    cp_stall_end : coverpoint s_end iff (s_is_stall) {
      bins by_ack       = {STALL_END_ACK};
      bins by_withdrawn = {STALL_END_WITHDRAWN};
      bins by_preempted = {STALL_END_PREEMPTED};
      bins by_reset     = {STALL_END_RESET};
    }
    // ARB-REQ-006: stall runs of each length with a single and with competing requestors.
    x_stall_len_pop : cross cp_stall_len, cp_stall_pop;
    // ARB-REQ-006/012 (D3): every way a stall ends, alone and with competitors.
    // by_preempted x many is unreachable for N = 2 (cov_merge.py lists it n/a).
    x_stall_end_pop : cross cp_stall_end, cp_stall_pop;
    // ARB-REQ-006/012 (D3): stalls of every length end in every way.
    x_stall_len_end : cross cp_stall_len, cp_stall_end;
  endgroup

  // Reset cycles (ARB-REQ-012).
  covergroup cg_reset with function sample(bit s_active, bit s_ack, bit s_upt, bit s_programmed);
    // ARB-REQ-012 (MAS §10.3): reset with no request and with requests pending.
    cp_reset_with_traffic : coverpoint s_active {
      bins idle   = {0};
      bins active = {1};
    }
    // ARB-REQ-012: ack during reset must not consume a credit.
    cp_reset_with_ack : coverpoint s_ack {
      bins with_ack = {1};
    }
    // ARB-REQ-012/013: a weight write during reset must not take effect.
    cp_reset_with_upt : coverpoint s_upt {
      bins with_upt = {1};
    }
    // ARB-REQ-012 (MAS §10.3 "priority registers cleared"): reset while
    // non-zero weights are programmed (they must be cleared).
    cp_reset_programmed : coverpoint s_programmed {
      bins default_weights    = {0};
      bins programmed_weights = {1};
    }
    // ARB-REQ-012: coincident conditions. Reset with and without traffic, each
    // while default and while programmed weights are held, so the clearing of
    // weights is seen both with requests pending and on an idle bus.
    x_reset_traffic_prog : cross cp_reset_with_traffic, cp_reset_programmed;
    // ARB-REQ-012: an ack during reset with and without requests pending.
    x_reset_traffic_ack : cross cp_reset_with_traffic, cp_reset_with_ack;
    // ARB-REQ-012 (D10): a weight write during reset, while default and while
    // programmed weights are held.
    x_reset_upt_prog : cross cp_reset_with_upt, cp_reset_programmed;
  endgroup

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
    // last written to it on prio_upt, observed), so the bound is seen to
    // hold for the lowest, middle and highest weights alike.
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
  // back or interleaved with other requestors' grants. Not sampled for a
  // requestor whose weight was rewritten in a granted cycle of the round (its
  // credits still come from the old weight). Records, does not judge: more
  // grants than weight + 1 fall in no bin, and a_gnt_has_credit / a_consume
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
  int unsigned n_round;
  int unsigned others[N];       // grants to others since requestor i started waiting
  bit          prev_refill;     // previous cycle: requests, no grant
  int unsigned n_fair, n_progress;
  bit          dumped;          // FCOV lines already printed

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_fair     = new();
    cg_progress = new();
    cg_cycle    = new();
    cg_grant    = new();
    cg_temporal = new();
    cg_reset    = new();
    cg_round    = new();
    // Unique instance names, so a merged report keeps each instance apart.
    cg_fair.set_inst_name({get_full_name(), ".cg_fair"});
    cg_progress.set_inst_name({get_full_name(), ".cg_progress"});
    cg_cycle.set_inst_name({get_full_name(), ".cg_cycle"});
    cg_grant.set_inst_name({get_full_name(), ".cg_grant"});
    cg_temporal.set_inst_name({get_full_name(), ".cg_temporal"});
    cg_reset.set_inst_name({get_full_name(), ".cg_reset"});
    cg_round.set_inst_name({get_full_name(), ".cg_round"});
    last_consumed_id = -1;
  endfunction

  function void write(wrr_cycle_item t);
    wrr_event_e    ev;
    wrr_upt_kind_e uk;
    wrr_upt_dir_e  ud;
    bit granted = (t.gnt_w != '0);
    bit stalled;
    if (t.rst) begin
      bit programmed = 0;
      foreach (shadow_prio[i]) if (shadow_prio[i] != 0) programmed = 1;
      cg_reset.sample(t.req != '0, t.ack, t.prio_upt, programmed);
      n_reset++;
      if (stall_len != 0) begin
        cg_temporal.sample(1, stall_len, stall_pop, STALL_END_RESET);
        n_temporal++;
      end
      foreach (used[i]) used[i] = 0;
      foreach (round_used[i]) round_used[i] = 0;
      foreach (round_mixed[i]) round_mixed[i] = 0;
      foreach (shadow_prio[i]) shadow_prio[i] = 0;
      foreach (wait_len[i]) wait_len[i] = 0;
      foreach (others[i]) others[i] = 0;
      foreach (rewritten[i]) rewritten[i] = 0;
      prev_refill = 0;
      refill_seen = 0;
      last_consumed_id = -1;
      run_len = 0;
      stall_len = 0;
      return;
    end
    if (granted) ev = t.ack ? EV_GRANT_ACK : EV_GRANT_STALL;
    else         ev = (t.req == '0) ? EV_NOGRANT_IDLE : EV_NOGRANT_EXHAUSTED;
    stalled = (ev == EV_GRANT_STALL);
    case (ev)
      EV_GRANT_ACK:    uk = (t.prio_id == t.gnt_id) ? UPT_GRANTED_ACK : UPT_OTHER_ACK;
      EV_GRANT_STALL:  uk = (t.prio_id == t.gnt_id) ? UPT_GRANTED_STALL : UPT_OTHER_STALL;
      EV_NOGRANT_IDLE: uk = UPT_OTHER_IDLE;
      default:         uk = UPT_OTHER_REFILL;
    endcase
    ud = (32'(t.prio) > shadow_prio[t.prio_id]) ? UPT_RAISE
       : (32'(t.prio) < shadow_prio[t.prio_id]) ? UPT_LOWER : UPT_SAME;
    // An illegal bin stops the run inside sample(), so print the lines first.
    if ($countones(t.gnt_w) > 1 || (t.gnt_w & ~t.req) != '0 || (granted && !t.gnt_w[t.gnt_id])
        || (prev_refill && !granted && t.req != '0)
        || (granted && others[t.gnt_id] > WAIT_BOUND))
      fcov_dump();
    cg_cycle.sample(ev, $countones(t.req), $countones(t.gnt_w), t.prio_upt, 32'(t.prio), uk,
                    32'(t.prio_id), t.ack && !granted, (t.gnt_w & ~t.req) != '0,
                    granted && !t.gnt_w[t.gnt_id],
                    used[t.prio_id] > 0, ud);
    n_cycle++;
    if (prev_refill) begin
      cg_progress.sample(granted ? (t.ack ? 0 : 1) : (t.req == '0 ? 2 : 3));
      n_progress++;
    end
    prev_refill = !granted && t.req != '0;
    if (prev_refill) refill_seen = 1;
    // Once per grant: a held (stalled) grant continuing from the previous
    // cycle is the same grant, not another sample of `none`.
    if (granted && !(stall_len != 0 && int'(t.gnt_id) == stall_id)) begin
      cg_fair.sample(others[t.gnt_id], shadow_prio[t.gnt_id]);
      n_fair++;
    end
    for (int i = 0; i < N; i++)
      if (!t.req[i] || (granted && int'(t.gnt_id) == i)) others[i] = 0;
      else if (granted && t.ack) others[i]++;

    // Stall runs: sampled when the run ends.
    // The run continues while the same requestor stays granted without ack.
    if (stall_len != 0 && !(stalled && int'(t.gnt_id) == stall_id)) begin
      wrr_stall_end_e how = (granted && int'(t.gnt_id) == stall_id) ? STALL_END_ACK
                          : t.req[stall_id]                         ? STALL_END_PREEMPTED
                                                                    : STALL_END_WITHDRAWN;
      cg_temporal.sample(1, stall_len, stall_pop, how);
      n_temporal++;
      stall_len = 0;
    end
    if (stalled) begin
      if (stall_len == 0) begin
        stall_pop = $countones(t.req);
        stall_id  = int'(t.gnt_id);
      end
      stall_len++;
    end

    if (granted && t.ack) begin
      int id = int'(t.gnt_id);
      // Same id again: the scan went all the way round, so that is a wrap too.
      bit wrap = last_consumed_id >= 0 && id <= last_consumed_id;
      int prev = (last_consumed_id < 0) ? N - 1 : last_consumed_id;
      int unsigned skip = (32'(id) + 2 * N - 32'(prev) - 1) % N;
      run_len = (id == last_consumed_id) ? run_len + 1 : 1;
      used[id]++;
      if (round_used[id] != 0 && last_consumed_id != id) round_mixed[id] = 1;
      round_used[id]++;
      cg_grant.sample(id, shadow_prio[id], wrap, rewritten[id] ? 0 : run_len, skip, wait_len[id], refill_seen);
      refill_seen = 0;
      n_grant++;
      cg_temporal.sample(0, wait_len[id], 0, STALL_END_ACK);
      n_temporal++;
      wait_len[id] = 0;
      last_consumed_id = id;
    end
    for (int i = 0; i < N; i++)
      if (t.req[i] && !(granted && t.ack && int'(t.gnt_id) == i)) wait_len[i]++;
      else if (!t.req[i]) wait_len[i] = 0;
    // Every no-grant cycle refills all credits (MAS §6.2: no eligible
    // requestor; with no request at all nobody is eligible either), so a run
    // of grants cannot continue across one, and weights written before it
    // (or in it: D4) are the weights of the new round.
    if (!granted) begin
      for (int i = 0; i < N; i++) begin
        if (!rewritten[i] && round_used[i] != 0) begin
          cg_round.sample(shadow_prio[i], round_used[i], round_mixed[i]);
          n_round++;
        end
        round_used[i] = 0;
        round_mixed[i] = 0;
      end
      run_len = 0;
      foreach (rewritten[i]) rewritten[i] = 0;
    end
    // A cycle with requests but no grant ends the round (observed).
    if (!granted && t.req != '0) foreach (used[i]) used[i] = 0;
    if (t.prio_upt) begin
      shadow_prio[t.prio_id] = 32'(t.prio);
      // Written in a granted cycle: takes effect at the next refill only.
      if (granted) rewritten[t.prio_id] = 1;
      // The running requestor's quota changed: its run no longer measures one quota.
      if (int'(t.prio_id) == last_consumed_id) run_len = 0;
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
    real c_cycle, c_grant, c_temporal, c_reset;
    string p;
    if (dumped) return;
    dumped = 1;
    // get_inst_coverage(): type-level get_coverage() is not implemented here.
    c_cycle    = cg_cycle.get_inst_coverage();
    c_grant    = cg_grant.get_inst_coverage();
    c_temporal = cg_temporal.get_inst_coverage();
    c_reset    = cg_reset.get_inst_coverage();
    // One machine-readable line per covergroup instance, named by this
    // component's path: samples=0 means the percentage says nothing (the
    // covergroup was never exercised).
    p = get_full_name();
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_cycle samples=%0d pct=%0.1f", p, n_cycle, c_cycle), UVM_NONE)
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_grant samples=%0d pct=%0.1f", p, n_grant, c_grant), UVM_NONE)
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_temporal samples=%0d pct=%0.1f", p, n_temporal, c_temporal), UVM_NONE)
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_reset samples=%0d pct=%0.1f", p, n_reset, c_reset), UVM_NONE)
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_fair samples=%0d pct=%0.1f", p, n_fair, cg_fair.get_inst_coverage()), UVM_NONE)
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_progress samples=%0d pct=%0.1f", p, n_progress, cg_progress.get_inst_coverage()), UVM_NONE)
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_round samples=%0d pct=%0.1f", p, n_round, cg_round.get_inst_coverage()), UVM_NONE)
    `uvm_info("WRR_COV", $sformatf("cg_cycle=%0.1f%% cg_grant=%0.1f%% cg_temporal=%0.1f%% cg_reset=%0.1f%%",
              c_cycle, c_grant, c_temporal, c_reset), UVM_NONE)
  endfunction
endclass
