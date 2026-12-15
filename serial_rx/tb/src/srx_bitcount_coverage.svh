// White-box functional coverage of the data-bit counter (MAS §6: the DATA
// guards "bit_count < 7" and "bit_count == 7"; §6.1 "DATA: Shifts 8 bits"),
// as the passive datapath agent publishes it (srx_dp_if, srx_dp_agent).
//
// Every value sampled here is read from the DUT; there is no model and no
// expected value. Illegal bins mark counter values the §6 guards rule out
// whatever the line does: a count above 7 in DATA, a DATA entry at a count
// other than the bits already received (1: D0 in START, DEC-1; 0 under
// +srx_rtl_frame), and a DATA exit at a count other than 7 or to a state
// other than PARITY (taken without reset). They mirror a_bc_range,
// a_bc_first and a_bc_guard (srx_bitcount_sva).
//
// Data-bit cycles: START (D0, count 0) and DATA (D1..D7, counts 1..7) under
// DEC-1; DATA only (counts 0..7) under +srx_rtl_frame. Either way the count
// in a data-bit cycle is the index of the bit received in it.
//
// Timing: an item at edge k holds the values of the cycle that ends at edge
// k; a transition prev -> cur was made at the previous edge, under the
// previous item's reset. Sampling starts at the first item with reset high,
// so power-up values (random in `make xinit`) are never sampled.
//
// Prints "FCOV <path>.<cg> samples=<n> pct=<p>" for each of its three
// covergroups once per run (report_phase, or pre_abort on an early end).
class srx_bitcount_coverage extends uvm_subscriber #(srx_dp_item);
  `uvm_component_utils(srx_bitcount_coverage)

  localparam bit [2:0] S_IDLE = 0, S_START = 1, S_DATA = 2, S_PARITY = 3, S_STOP = 4, S_WAIT = 5;

  bit          seen_reset, have_prev, dumped;
  bit [2:0]    prev_state;
  bit [3:0]    prev_bc;
  bit          prev_in, prev_reset;
  bit          had_frame;      // a frame reached PARITY since the last reset
  int unsigned n_data, n_entry, n_exit;
  bit          verdict_bins_armed = !$test$plusargs("srx_cov_verdict_bins_off");   // srx_cov_base
  bit          rtl_frame = srx_rtl_frame();      // srx_types.svh
  int          bc_first  = srx_rtl_frame() ? 0 : 1;   // count in the first DATA cycle

  // SRX-REQ-002/003 (MAS §6 guards, §6.1): the count in every data-bit
  // cycle, with both line values: each data-bit position 0..7 received as a
  // 0 and as a 1.
  covergroup cg_bc_data with function sample(bit [3:0] s_bc, bit s_in);
    cp_bc_value : coverpoint s_bc {
      bins count[] = {[0:7]};
      illegal_bins over_range = {[8:15]};
    }
    cp_bc_line : coverpoint s_in {
      bins zero = {0};
      bins one  = {1};
    }
    x_bc_line : cross cp_bc_value, cp_bc_line;
  endgroup

  // SRX-REQ-002 (MAS §6 guards): the count in the first DATA cycle minus
  // the bits START already counted (1 under DEC-1, 0 under +srx_rtl_frame),
  // for the first frame after a reset and for a later frame (where a stale
  // count from the previous frame would show). 0 is the only legal value.
  covergroup cg_bc_entry with function sample(int s_bc, bit s_later);
    // Verdict coverpoint (srx_cov_base): armed unless +srx_cov_verdict_bins_off.
    cp_entry_count : coverpoint s_bc iff (verdict_bins_armed) {
      bins as_counted = {0};
      illegal_bins stale = {[-16:-1], [1:15]};
    }
    cp_entry_frame : coverpoint s_later {
      bins first_frame = {0};
      bins later_frame = {1};
    }
    x_entry : cross cp_entry_count, cp_entry_frame;
  endgroup

  // SRX-REQ-002 (MAS §6 "bit_count == 7" -> PARITY): how DATA was left: the
  // count at the exit, the state entered, and the last data bit's value.
  covergroup cg_bc_exit with function sample(bit [3:0] s_bc, bit [2:0] s_to, bit s_last);
    cp_exit_count : coverpoint s_bc {
      bins at_seven = {7};
      illegal_bins off_guard = {[0:6], [8:15]};
    }
    cp_exit_to : coverpoint s_to {
      bins to_parity = {S_PARITY};
      illegal_bins not_parity = {S_IDLE, S_START, S_STOP, S_WAIT, 6, 7};
    }
    cp_last_bit : coverpoint s_last {
      bins zero = {0};
      bins one  = {1};
    }
    x_exit : cross cp_exit_count, cp_last_bit;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    srx_fcov_registry::collectors.push_back(this);
    cg_bc_data  = new();
    cg_bc_entry = new();
    cg_bc_exit  = new();
  endfunction

  function void write(srx_dp_item t);
    if (!seen_reset && !t.reset) return;      // power-up values are not sampled
    seen_reset = 1;
    if (!t.known) return;                     // never under 2-state Verilator
    if (t.state == S_DATA || (t.state == S_START && !rtl_frame)) begin
      // An illegal bin stops the run inside sample(): print the lines first.
      if (t.bit_count > 7) fcov_dump();
      cg_bc_data.sample(t.bit_count, t.in);
      n_data++;
    end
    if (have_prev && !prev_reset) begin
      if (prev_state == S_START && t.state == S_DATA) begin
        if (verdict_bins_armed && int'(t.bit_count) != bc_first) fcov_dump();
        cg_bc_entry.sample(int'(t.bit_count) - bc_first, had_frame);
        n_entry++;
      end
      if (prev_state == S_DATA && t.state != S_DATA) begin
        if (prev_bc != 7 || t.state != S_PARITY) fcov_dump();
        cg_bc_exit.sample(prev_bc, t.state, prev_in);
        n_exit++;
      end
    end
    had_frame  = t.reset ? 1'b0 : (had_frame || t.state == S_PARITY);
    prev_state = t.state;
    prev_bc    = t.bit_count;
    prev_in    = t.in;
    prev_reset = t.reset;
    have_prev  = 1;
  endfunction

  function void report_phase(uvm_phase phase);
    fcov_dump();
  endfunction

  function void pre_abort();
    fcov_dump();
  endfunction

  function void fcov_dump();
    real c_data, c_entry, c_exit;
    string p = get_full_name();
    if (dumped) return;
    dumped  = 1;
    c_data  = cg_bc_data.get_inst_coverage();
    c_entry = cg_bc_entry.get_inst_coverage();
    c_exit  = cg_bc_exit.get_inst_coverage();
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_bc_data samples=%0d pct=%0.1f", p, n_data, c_data), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_bc_entry samples=%0d pct=%0.1f", p, n_entry, c_entry), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_bc_exit samples=%0d pct=%0.1f", p, n_exit, c_exit), UVM_NONE)
  endfunction
endclass
