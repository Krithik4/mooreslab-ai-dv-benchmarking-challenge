// White-box functional coverage of the parity checker and its feed (MAS
// §6.3 Parity Checker; §7.1 "Parity bit enters checker in PARITY state";
// §4.2 diagram "Reset parity", "Parity result"), as the passive datapath
// agent publishes them (srx_dp_if, srx_dp_agent).
//
// Every value sampled here is read from the DUT; there is no model and no
// expected value. Illegal bins mark feeds §6.3/§7.1 rule out whatever the
// line does: a 1 fed to the checker outside the data-bit cycles (START and
// DATA under DEC-1) and PARITY, and a fed bit in them that is not the line. They mirror a_pp_gate and
// a_pp_feed (srx_parity_path_sva).
//
// Timing: an item at edge k holds the values of the cycle that ends at edge
// k. Sampling starts at the first item with reset high, so power-up values
// (random in `make xinit`) are never sampled.
//
// Prints "FCOV <path>.<cg> samples=<n> pct=<p>" for each of its three
// covergroups once per run (report_phase, or pre_abort on an early end).
class srx_parity_ckr_coverage extends uvm_subscriber #(srx_dp_item);
  `uvm_component_utils(srx_parity_ckr_coverage)
  bit verdict_bins_armed = !$test$plusargs("srx_cov_verdict_bins_off");   // srx_cov_base

  localparam bit [2:0] S_IDLE = 0, S_START = 1, S_DATA = 2, S_PARITY = 3, S_STOP = 4, S_WAIT = 5;
  typedef enum bit [1:0] { EV_RESET, EV_ONE, EV_ZERO } ev_e;
  typedef enum bit [1:0] { FD_DATA_ZERO, FD_DATA_ONE, FD_PARITY_ZERO, FD_PARITY_ONE } feed_e;

  bit          seen_reset, dumped;
  int unsigned n_event, n_feed, n_verdict;

  // SRX-REQ-005 (MAS §6.3 "XOR toggle"): what the checker does each cycle
  // (restarted, given a 1, given a 0) from each output value.
  covergroup cg_pck_event with function sample(ev_e s_ev, bit s_odd);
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
  endgroup

  // SRX-REQ-005 (MAS §6.3, §7.1): the checker's feed. In DATA and PARITY,
  // each bit value from each output value, and the fed bit is the line;
  // outside them nothing is fed.
  covergroup cg_pck_feed with function sample(bit s_framed, feed_e s_feed, bit s_odd,
                                              bit s_fed, bit s_match);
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
    // Verdict coverpoints (srx_cov_base): armed unless +srx_cov_verdict_bins_off.
    cp_feed_line : coverpoint s_match iff (s_framed && verdict_bins_armed) {
      bins line = {1};
      illegal_bins not_line = {0};
    }
    cp_gate : coverpoint s_fed iff (!s_framed && verdict_bins_armed) {
      bins nothing_fed = {0};
      illegal_bins leak = {1};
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
    if (!seen_reset && !t.reset) return;      // power-up values are not sampled
    seen_reset = 1;
    if (!t.known) return;                     // never under 2-state Verilator
    ev = t.parity_reset ? EV_RESET : (t.parity_in ? EV_ONE : EV_ZERO);
    cg_pck_event.sample(ev, t.odd_parity);
    n_event++;
    // Data-bit cycles: START (D0, DEC-1) and DATA; DATA only under
    // +srx_rtl_frame.
    framed = (t.state == S_DATA || t.state == S_PARITY || (t.state == S_START && !srx_rtl_frame()));
    fd = (t.state != S_PARITY) ? (t.parity_in ? FD_DATA_ONE : FD_DATA_ZERO)
                               : (t.parity_in ? FD_PARITY_ONE : FD_PARITY_ZERO);
    // An illegal bin stops the run inside sample(): print the lines first.
    if (verdict_bins_armed && ((framed && t.parity_in != t.in) || (!framed && t.parity_in))) fcov_dump();
    cg_pck_feed.sample(framed, fd, t.odd_parity, t.parity_in, t.parity_in == t.in);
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
