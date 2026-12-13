// Temporal coverage for the weighted round robin arbiter (ARB-REQ-006, 008,
// 011, 012): runs of stalled cycles (a grant held without ack), how long
// they last, how many requestors compete, and how they end; and how many
// cycles a requestor waited, while requesting, before its grant was
// consumed. One of four subscribers on the monitor's analysis port (see
// wrr_coverage.svh), sampled from observed pin activity only, never from the
// reference model or DUT internals.
//
// Its own state is the current stall run (its length, the requestor held and
// the request population when it started), counted from the pins; how long
// each requestor has been requesting comes from the history shared by all
// four collectors, wrr_pin_history (wrr_pin_history.svh). That state only
// chooses the bin a sample falls in; it never supplies an expected value. It
// has no illegal bins. Pass/fail
// comes from the scoreboard and the assertions (a_hold_without_ack,
// a_credit_frozen_without_ack, a_pointer_frozen_without_ack).
//
// Covergroups (closure targets in docs/testplan.md, "Coverage closure"):
//   cg_temporal  stall-run length, population and how it ends,   ARB-REQ-006, 008, 011, 012
//                wait length
// The FCOV report line carries this component's full path; it is printed
// once per run (fcov_dump), in report_phase or, if the run ends early, in
// pre_abort.
class wrr_temporal_coverage extends uvm_subscriber #(wrr_cycle_item);
  `uvm_component_utils(wrr_temporal_coverage)

  // How a run of stalled cycles ended (ARB-REQ-006, 012).
  typedef enum {STALL_END_ACK, STALL_END_WITHDRAWN, STALL_END_PREEMPTED, STALL_END_RESET} wrr_stall_end_e;

  int unsigned stall_len;          // length of the current run of stalled cycles
  int unsigned stall_pop;          // request population when the stall run started
  int unsigned stall_id;           // requestor held by the current stall run
  wrr_pin_history  hist;           // shared pin-observed history (wrr_pin_history.svh)
  longint unsigned n_temporal;
  bit          dumped;             // FCOV line already printed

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

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_temporal = new();
    // Unique instance name, so a merged report keeps each instance apart.
    cg_temporal.set_inst_name({get_full_name(), ".cg_temporal"});
  endfunction


  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    // The environment hands every collector the same history; used on its
    // own, a collector keeps its own.
    if (hist == null) hist = new();
  endfunction

  function void write(wrr_cycle_item t);
    bit granted = (t.gnt_w != '0);
    bit stalled = granted && !t.ack;
    hist.observe(t);
    if (t.rst) begin
      // A reset ends a stall run (D3).
      if (stall_len != 0) begin
        cg_temporal.sample(1, stall_len, stall_pop, STALL_END_RESET);
        n_temporal++;
      end
      stall_len = 0;
      return;
    end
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
    // Wait before a consumed grant: sampled when the grant is consumed.
    if (granted && t.ack) begin
      cg_temporal.sample(0, hist.wait_len[t.gnt_id], 0, STALL_END_ACK);
      n_temporal++;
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
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_temporal samples=%0d pct=%0.1f", p, n_temporal, cg_temporal.get_inst_coverage()), UVM_NONE)
  endfunction
endclass
