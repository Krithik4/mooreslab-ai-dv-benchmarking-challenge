// Functional coverage, sampled from observed pin activity only.
// A shadow copy of the weights is rebuilt from observed prio_upt/reset
// traffic (inputs), so weight-related bins need no DUT internals.
class wrr_coverage extends uvm_subscriber #(wrr_cycle_item);
  `uvm_component_utils(wrr_coverage)

  typedef enum {EV_GRANT_ACK, EV_GRANT_STALL, EV_NOGRANT_IDLE, EV_NOGRANT_EXHAUSTED} wrr_event_e;

  int unsigned shadow_prio[N];
  int          last_consumed_id;   // -1: none since reset
  int unsigned run_len;            // consecutive consumed grants to one requestor

  // Per-cycle behavior (ARB-REQ-001..010). Every bin and cross bin below is
  // reachable: cross ignore_bins are not supported by this tool (COVERIGN),
  // so impossible combinations are excluded by construction instead.
  covergroup cg_cycle with function sample(wrr_event_e s_ev, int unsigned s_req_pop,
                                           int unsigned s_gnt_pop, bit s_upt, int unsigned s_upt_val,
                                           bit s_upt_to_granted, bit s_ack_without_grant);
    cp_event : coverpoint s_ev {
      bins grant_ack       = {EV_GRANT_ACK};
      bins grant_stall     = {EV_GRANT_STALL};
      bins nogrant_idle    = {EV_NOGRANT_IDLE};
      bins nogrant_refill  = {EV_NOGRANT_EXHAUSTED};
    }
    // Same events, only when someone requests (idle is impossible there).
    cp_busy_event : coverpoint s_ev iff (s_req_pop != 0) {
      bins grant_ack      = {EV_GRANT_ACK};
      bins grant_stall    = {EV_GRANT_STALL};
      bins nogrant_refill = {EV_NOGRANT_EXHAUSTED};
    }
    cp_req_pop : coverpoint s_req_pop {
      bins none = {0};
      bins one  = {1};
      bins some = {[2:N-1]};
      bins all  = {N};
    }
    cp_busy_req_pop : coverpoint s_req_pop iff (s_req_pop != 0) {
      bins one  = {1};
      bins some = {[2:N-1]};
      bins all  = {N};
    }
    cp_gnt_pop : coverpoint s_gnt_pop {
      bins none = {0};
      bins one  = {1};
      illegal_bins multi = {[2:N]};   // ARB-REQ-001: one-hot grant
    }
    cp_upt_val : coverpoint s_upt_val iff (s_upt) {
      bins zero = {0};
      bins mid  = {[1:MAX_PRIO-1]};
      bins max  = {MAX_PRIO};
    }
    cp_upt_target : coverpoint s_upt_to_granted iff (s_upt) {
      bins other   = {0};
      bins granted = {1};
    }
    cp_ack_without_grant : coverpoint s_ack_without_grant {
      bins seen = {1};
    }
    // ARB-REQ-010: weight update of each kind during ack, stall, idle and refill.
    x_upt_event : cross cp_event, cp_upt_val;
    // ARB-REQ-003/007: each outcome with one, several and all requestors active.
    x_req_event : cross cp_busy_req_pop, cp_busy_event;
  endgroup

  // Which requestor is granted and consumed, and with what weight (ARB-REQ-011, 017, 018).
  covergroup cg_grant with function sample(int unsigned s_id, int unsigned s_weight, bit s_wrap,
                                           int unsigned s_run);
    cp_id : coverpoint s_id {
      bins ids[] = {[0:N-1]};
    }
    cp_weight : coverpoint s_weight {
      bins zero = {0};
      bins mid  = {[1:MAX_PRIO-1]};
      bins max  = {MAX_PRIO};
    }
    cp_wrap : coverpoint s_wrap {   // ARB-REQ-003: pointer wrap-around
      bins no_wrap = {0};
      bins wrap    = {1};
    }
    // ARB-REQ-011: a requestor's whole quota (weight + 1 grants) consumed back
    // to back, for zero, middle and maximum weights.
    cp_quota_complete : coverpoint s_weight iff (s_run == s_weight + 1) {
      bins zero = {0};
      bins mid  = {[1:MAX_PRIO-1]};
      bins max  = {MAX_PRIO};
    }
  endgroup

  // Reset (ARB-REQ-012, 013).
  covergroup cg_reset with function sample(bit s_active);
    cp_reset_with_traffic : coverpoint s_active {
      bins idle   = {0};
      bins active = {1};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_cycle = new();
    cg_grant = new();
    cg_reset = new();
    last_consumed_id = -1;
  endfunction

  function void write(wrr_cycle_item t);
    wrr_event_e ev;
    bit granted = (t.gnt_w != '0);
    if (t.rst) begin
      cg_reset.sample(t.req != '0);
      foreach (shadow_prio[i]) shadow_prio[i] = 0;
      last_consumed_id = -1;
      run_len = 0;
      return;
    end
    if (granted) ev = t.ack ? EV_GRANT_ACK : EV_GRANT_STALL;
    else         ev = (t.req == '0) ? EV_NOGRANT_IDLE : EV_NOGRANT_EXHAUSTED;
    cg_cycle.sample(ev, $countones(t.req), $countones(t.gnt_w), t.prio_upt, 32'(t.prio),
                    granted && t.prio_id == t.gnt_id, t.ack && !granted);
    if (granted && t.ack) begin
      int id = int'(t.gnt_id);
      run_len = (id == last_consumed_id) ? run_len + 1 : 1;
      cg_grant.sample(id, shadow_prio[id], last_consumed_id >= 0 && id < last_consumed_id, run_len);
      last_consumed_id = id;
    end
    if (t.prio_upt) shadow_prio[t.prio_id] = 32'(t.prio);
  endfunction

  function void report_phase(uvm_phase phase);
    real c_cycle, c_grant, c_reset;
    // get_inst_coverage(): type-level get_coverage() is not implemented here.
    c_cycle = cg_cycle.get_inst_coverage();
    c_grant = cg_grant.get_inst_coverage();
    c_reset = cg_reset.get_inst_coverage();
    `uvm_info("WRR_COV", $sformatf("cg_cycle=%0.1f%% cg_grant=%0.1f%% cg_reset=%0.1f%%",
              c_cycle, c_grant, c_reset), UVM_NONE)
  endfunction
endclass
