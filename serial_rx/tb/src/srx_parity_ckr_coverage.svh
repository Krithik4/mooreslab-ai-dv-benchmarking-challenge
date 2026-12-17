// White-box functional coverage of the parity checker and its feed (MAS
// §6.3 Parity Checker; §7.1 "Parity bit enters checker in PARITY state";
// §4.2 diagram "Reset parity", "Parity result"), as the passive datapath
// agent publishes them (srx_dp_if, srx_dp_agent).
//
// Every value sampled here is read from the DUT; there is no model and no
// expected value. Two observed conditions the MAS rules out are illegal bins
// (they mirror srx_parity_path_sva): a restart inside a frame (START to
// STOP), which would lose received bits (a_pp_no_reset_midframe), and a bit
// fed to the checker outside the data-bit and parity cycles (a_pp_gate).
// Data-bit cycles (DEC-1): START (D0) and DATA.
//
// Timing: an item at edge k holds the values of the cycle that ends at edge
// k. Sampling starts at the first item with reset high, so power-up values
// (random in `make xinit`) are never sampled.
//
// Prints "FCOV <path>.<cg> samples=<n> pct=<p>" for each of its three
// covergroups once per run (report_phase, or pre_abort on an early end).
class srx_parity_ckr_coverage extends uvm_subscriber #(srx_dp_item);
  `uvm_component_utils(srx_parity_ckr_coverage)

  localparam bit [2:0] S_IDLE = 0, S_START = 1, S_DATA = 2, S_PARITY = 3, S_STOP = 4, S_WAIT = 5;
  typedef enum bit [1:0] { EV_RESET, EV_ONE, EV_ZERO } ev_e;
  typedef enum bit [1:0] { FD_DATA_ZERO, FD_DATA_ONE, FD_PARITY_ZERO, FD_PARITY_ONE } feed_e;
  // Where a restart (parity_reset high) happened.
  typedef enum bit [2:0] { RC_UNDER_RESET, RC_IDLE_LINE, RC_AFTER_VALID, RC_WAIT_STOP, RC_AFTER_WAIT, RC_MID_FRAME } rctx_e;
  bit [2:0]    prev_state;

  bit          seen_reset, dumped;
  int unsigned n_event, n_feed, n_verdict;

  // SRX-REQ-005 (MAS §6.3 "XOR toggle"): what the checker does each cycle
  // (restarted, given a 1, given a 0) from each output value, and where each
  // restart happened (cp_restart_ctx, §4.2 "Reset parity"): during a system
  // reset, while IDLE sees a high line (held restarted until the start bit),
  // in the IDLE cycle after a valid frame's STOP, in WAIT_STOP after an
  // invalid frame, and in the IDLE cycle after WAIT_STOP. A restart inside a
  // frame (START to STOP) is illegal: it would lose received bits.
  covergroup cg_pck_event with function sample(ev_e s_ev, bit s_odd, rctx_e s_ctx);
    cp_event : coverpoint s_ev {
      bins restart  = {EV_RESET};
      bins fed_one  = {EV_ONE};
      bins fed_zero = {EV_ZERO};
    }
    cp_odd_before : coverpoint s_odd {
      bins even = {0};
      bins odd  = {1};
    }
    x_event_odd : cross cp_event, cp_odd_before;
    cp_restart_ctx : coverpoint s_ctx iff (s_ev == EV_RESET) {
      bins under_reset = {RC_UNDER_RESET};
      bins idle_line   = {RC_IDLE_LINE};
      bins after_valid = {RC_AFTER_VALID};
      bins wait_stop   = {RC_WAIT_STOP};
      bins after_wait  = {RC_AFTER_WAIT};
      illegal_bins mid_frame = {RC_MID_FRAME};
    }
  endgroup

  // SRX-REQ-005 (MAS §6.3, §7.1): the checker's feed. In the data-bit cycles
  // and PARITY, each bit value fed from each output value. Whether the fed
  // bit is the line, and that nothing is fed outside them, is judged by
  // srx_parity_path_sva (a_pp_feed, a_pp_gate), not here.
  covergroup cg_pck_feed with function sample(bit s_framed, feed_e s_feed, bit s_odd, bit s_fed);
    cp_feed : coverpoint s_feed iff (s_framed) {
      bins data_zero   = {FD_DATA_ZERO};
      bins data_one    = {FD_DATA_ONE};
      bins parity_zero = {FD_PARITY_ZERO};
      bins parity_one  = {FD_PARITY_ONE};
    }
    cp_feed_odd : coverpoint s_odd iff (s_framed) {
      bins even = {0};
      bins odd  = {1};
    }
    x_feed_odd : cross cp_feed, cp_feed_odd;
    // Outside the data-bit and parity cycles nothing is fed (MAS §6.3, §7.1).
    cp_unframed : coverpoint s_fed iff (!s_framed) {
      bins nothing_fed = {0};
      illegal_bins fed_outside = {1};
    }
  endgroup

  // SRX-REQ-005/006/007 (MAS §6 STOP "in == 1 && odd_parity == 1"): the two
  // inputs of the STOP decision, every combination.
  covergroup cg_pck_verdict with function sample(bit s_odd, bit s_stop_bit);
    cp_verdict : coverpoint s_odd {
      bins parity_fail = {0};
      bins parity_ok   = {1};
    }
    cp_stop_bit : coverpoint s_stop_bit {
      bins low  = {0};
      bins high = {1};
    }
    x_verdict_stop : cross cp_verdict, cp_stop_bit;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    srx_fcov_registry::collectors.push_back(this);
    cg_pck_event   = new();
    cg_pck_feed    = new();
    cg_pck_verdict = new();
  endfunction

  function void write(srx_dp_item t);
    bit framed;
    feed_e fd;
    ev_e ev;
    rctx_e ctx;
    if (!seen_reset && !t.reset) return;      // power-up values are not sampled
    if (!seen_reset) prev_state = S_IDLE;
    seen_reset = 1;
    if (!t.known) return;                     // never under 2-state Verilator
    ev = t.parity_reset ? EV_RESET : (t.parity_in ? EV_ONE : EV_ZERO);
    ctx = t.reset                 ? RC_UNDER_RESET :
          t.state == S_WAIT       ? RC_WAIT_STOP :
          t.state != S_IDLE       ? RC_MID_FRAME :
          prev_state == S_STOP    ? RC_AFTER_VALID :
          prev_state == S_WAIT    ? RC_AFTER_WAIT : RC_IDLE_LINE;
    // An illegal bin stops the run inside sample(): print the lines first.
    if (ev == EV_RESET && ctx == RC_MID_FRAME) fcov_dump();
    cg_pck_event.sample(ev, t.odd_parity, ctx);
    n_event++;
    prev_state = t.state;
    // Data-bit cycles: START (D0, DEC-1) and DATA.
    framed = (t.state == S_DATA || t.state == S_PARITY || t.state == S_START);
    fd = (t.state != S_PARITY) ? (t.parity_in ? FD_DATA_ONE : FD_DATA_ZERO)
                               : (t.parity_in ? FD_PARITY_ONE : FD_PARITY_ZERO);
    if (!framed && t.parity_in) fcov_dump();
    cg_pck_feed.sample(framed, fd, t.odd_parity, t.parity_in);
    n_feed++;
    if (t.state == S_STOP && !t.reset) begin
      cg_pck_verdict.sample(t.odd_parity, t.in);
      n_verdict++;
    end
  endfunction

  function void report_phase(uvm_phase phase);
    fcov_dump();
  endfunction

  function void pre_abort();
    fcov_dump();
  endfunction

  function void fcov_dump();
    real c_event, c_feed, c_verdict;
    string p = get_full_name();
    if (dumped) return;
    dumped    = 1;
    c_event   = cg_pck_event.get_inst_coverage();
    c_feed    = cg_pck_feed.get_inst_coverage();
    c_verdict = cg_pck_verdict.get_inst_coverage();
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_pck_event samples=%0d pct=%0.1f", p, n_event, c_event), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_pck_feed samples=%0d pct=%0.1f", p, n_feed, c_feed), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_pck_verdict samples=%0d pct=%0.1f", p, n_verdict, c_verdict), UVM_NONE)
  endfunction
endclass
