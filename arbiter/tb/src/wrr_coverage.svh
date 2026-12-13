// Cycle and reset coverage for the weighted round robin arbiter: what
// happens on every clock cycle (arbitration outcome, request population,
// weight updates and the kind of cycle they land in) and on reset cycles.
// One of four subscribers on the monitor's analysis port, each sampled from
// observed pin activity only (the monitor's items), never from the reference
// model or DUT internals:
//   wrr_coverage           cg_cycle, cg_reset      (this file)
//   wrr_grant_coverage     cg_grant                (wrr_grant_coverage.svh)
//   wrr_temporal_coverage  cg_temporal             (wrr_temporal_coverage.svh)
//   wrr_fair_coverage      cg_fair, cg_round, cg_progress (wrr_fair_coverage.svh)
//
// The coverage records what happened; it does not model the arbiter. It
// keeps no credits, no round quota and no pointer: refill, selection and
// pointer movement live only in the reference model (scoreboard) and the
// assertions. The pin history it reads (the weights last written on
// prio_upt, grants consumed by each requestor since the last no-grant cycle)
// is kept once for all four collectors in wrr_pin_history
// (wrr_pin_history.svh). It only chooses the bin a sample falls in; it
// never supplies an expected value.
// Pass/fail comes from the scoreboard and the assertions. Illegal bins mark
// outcomes the MAS forbids, read off the pins in one cycle: two grant bits,
// a grant to a requestor that is not requesting, gnt_id not naming the gnt_w
// bit (they mirror a_gnt_onehot0, a_gnt_to_requestor, a_gnt_id_match). They
// classify what was observed; none uses a predicted value.
//
// Covergroups (closure targets in docs/testplan.md, "Coverage closure"):
//   cg_cycle     per-cycle event, request population, updates   ARB-REQ-001..003, 007, 009, 010, 015
//   cg_reset     reset cycles: traffic, ack, update, weights     ARB-REQ-012, 013
// The collectors are built in every run. In the scoreboard-alone efficacy
// runs (+wrr_sva_silent, scripts/mutate.py; such a run never passes) a cycle
// that would hit an illegal bin is not sampled, so the run reaches the
// scoreboard's compare instead of stopping in the covergroup; those cycles
// are counted (illegal_skipped= on the FCOV line).
// Each covergroup's FCOV report line carries this component's full path. The
// lines are printed once per run (fcov_dump): in report_phase, or, if the run
// ends early, in pre_abort (UVM_FATAL, error limit) or just before an illegal
// bin stops it.
class wrr_coverage extends uvm_subscriber #(wrr_cycle_item);
  `uvm_component_utils(wrr_coverage)

  typedef enum {EV_GRANT_ACK, EV_GRANT_STALL, EV_NOGRANT_IDLE, EV_NOGRANT_EXHAUSTED} wrr_event_e;
  // Weight-update context (ARB-REQ-010): which requestor is updated in which kind of cycle.
  typedef enum {UPT_GRANTED_ACK, UPT_GRANTED_STALL, UPT_OTHER_ACK, UPT_OTHER_STALL,
                UPT_OTHER_IDLE, UPT_OTHER_REFILL} wrr_upt_kind_e;
  // Written weight against the weight last written to the same requestor (ARB-REQ-009/010).
  typedef enum {UPT_RAISE, UPT_LOWER, UPT_SAME} wrr_upt_dir_e;

  wrr_pin_history  hist;           // shared pin-observed history (wrr_pin_history.svh)
  bit              checks_silent;  // +wrr_sva_silent: skip cycles that would hit an illegal bin
  longint unsigned n_cycle, n_reset, n_illegal_skipped;
  bit          dumped;             // FCOV lines already printed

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
    // Weight 1 (the smallest nonzero quota, 2 grants) has its own bin; it is
    // the largest weight on PRIORITY_W = 1, where it falls in max only.
    cp_upt_val : coverpoint s_upt_val iff (s_upt) {
      bins zero = {0};
      bins one  = {[1:(MAX_PRIO > 1 ? 1 : 0)]};
      bins mid  = {[2:MAX_PRIO-1]};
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

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_cycle    = new();
    cg_reset    = new();
    // Unique instance names, so a merged report keeps each instance apart.
    cg_cycle.set_inst_name({get_full_name(), ".cg_cycle"});
    cg_reset.set_inst_name({get_full_name(), ".cg_reset"});
  endfunction


  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    // The environment hands every collector the same history; used on its
    // own, a collector keeps its own.
    if (hist == null) hist = new();
    checks_silent = $test$plusargs("wrr_sva_silent");
  endfunction

  function void write(wrr_cycle_item t);
    wrr_event_e    ev;
    wrr_upt_kind_e uk;
    wrr_upt_dir_e  ud;
    bit granted = (t.gnt_w != '0);
    bit illegal;
    hist.observe(t);
    if (t.rst) begin
      bit programmed = 0;
      foreach (hist.shadow_prio[i]) if (hist.shadow_prio[i] != 0) programmed = 1;
      cg_reset.sample(t.req != '0, t.ack, t.prio_upt, programmed);
      n_reset++;
      return;
    end
    if (granted) ev = t.ack ? EV_GRANT_ACK : EV_GRANT_STALL;
    else         ev = (t.req == '0) ? EV_NOGRANT_IDLE : EV_NOGRANT_EXHAUSTED;
    case (ev)
      EV_GRANT_ACK:    uk = (t.prio_id == t.gnt_id) ? UPT_GRANTED_ACK : UPT_OTHER_ACK;
      EV_GRANT_STALL:  uk = (t.prio_id == t.gnt_id) ? UPT_GRANTED_STALL : UPT_OTHER_STALL;
      EV_NOGRANT_IDLE: uk = UPT_OTHER_IDLE;
      default:         uk = UPT_OTHER_REFILL;
    endcase
    ud = (32'(t.prio) > hist.shadow_prio[t.prio_id]) ? UPT_RAISE
       : (32'(t.prio) < hist.shadow_prio[t.prio_id]) ? UPT_LOWER : UPT_SAME;
    illegal = $countones(t.gnt_w) > 1 || (t.gnt_w & ~t.req) != '0 || (granted && !t.gnt_w[t.gnt_id]);
    if (illegal && checks_silent) begin
      n_illegal_skipped++;
      return;
    end
    // An illegal bin stops the run inside sample(), so print the lines first.
    if (illegal) fcov_dump();
    cg_cycle.sample(ev, $countones(t.req), $countones(t.gnt_w), t.prio_upt, 32'(t.prio), uk,
                    32'(t.prio_id), t.ack && !granted, (t.gnt_w & ~t.req) != '0,
                    granted && !t.gnt_w[t.gnt_id],
                    hist.used[t.prio_id] > 0, ud);
    n_cycle++;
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
    // get_inst_coverage(): type-level get_coverage() is not implemented here.
    // One machine-readable line per covergroup instance, named by this
    // component's path: samples=0 means the percentage says nothing (the
    // covergroup was never exercised).
    p = get_full_name();
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_cycle samples=%0d pct=%0.1f illegal_skipped=%0d", p, n_cycle, cg_cycle.get_inst_coverage(), n_illegal_skipped), UVM_NONE)
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_reset samples=%0d pct=%0.1f", p, n_reset, cg_reset.get_inst_coverage()), UVM_NONE)
  endfunction
endclass
