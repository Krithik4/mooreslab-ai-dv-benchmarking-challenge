// White-box functional coverage of the receiver FSM (MAS §6, §6.1, §8.1):
// the DUT's own `state` register and parity-checker output, as the passive
// state agent publishes them (srx_state_if, srx_state_agent). The pin-level
// collectors (srx_coverage, srx_frame_coverage, srx_error_coverage) see only
// what the line and the outputs show; this one shows which states and arcs
// the design itself went through.
//
// Occurrence only: every value sampled here is read from the DUT; this
// collector keeps no model and predicts nothing. Whether a state or an arc
// was right is the state scoreboard's (srx_state_scoreboard) and the FSM
// assertions' (srx_fsm_sva, srx_stop_sva) job. Illegal bins mark register
// values and arcs no input can make legal: an encoding no MAS §6.1 state has
// (6, 7), and an arc the §6 diagram does not draw, taken at an edge without
// reset (cg_arc.cp_arc.undrawn). Both are read off the DUT register, not
// predicted; they mirror a_state_legal and srx_fsm_sva's arc assertions.
//
// Timing: an item at edge k holds the register as it was in the cycle that
// ends at edge k, and `reset` as sampled at that edge. The arc prev -> cur
// was therefore made at the previous edge, under the previous item's reset.
// Sampling starts at the first item with reset high, so power-up values
// (random in `make xinit`) are never sampled.
//
// Prints "FCOV <path>.<cg> samples=<n> pct=<p>" for each of its five
// covergroups once per run (report_phase, or pre_abort on an early end).
class srx_state_coverage extends uvm_subscriber #(srx_state_item);
  `uvm_component_utils(srx_state_coverage)

  localparam bit [2:0] S_IDLE = 0, S_START = 1, S_DATA = 2, S_PARITY = 3, S_STOP = 4, S_WAIT = 5;

  bit          seen_reset;   // a reset edge has been sampled
  bit          verdict_bins_armed = !$test$plusargs("srx_cov_verdict_bins_off");
  bit          have_prev;    // prev_* hold a sampled item
  bit [2:0]    prev_state;
  bit          prev_reset;
  bit          prev_odd;     // odd_parity in the previous cycle
  int unsigned run_len;      // cycles prev_state has lasted so far
  int unsigned n_state, n_arc, n_reset_from, n_dwell, n_stop_exit;
  bit          dumped;

  // SRX-REQ-001..011 (MAS §6, §6.1, §8.1): the FSM register.
  covergroup cg_state with function sample(bit [2:0] s_state, bit s_odd);
    // Every MAS §6.1 state is entered. 6 and 7 encode no state.
    cp_state : coverpoint s_state {
      bins idle      = {S_IDLE};
      bins start     = {S_START};
      bins data      = {S_DATA};
      bins parity    = {S_PARITY};
      bins stop      = {S_STOP};
      bins wait_stop = {S_WAIT};
      illegal_bins bad_encoding = {6, 7};
    }
    // SRX-REQ-005/006/007 (MAS §6, §7): the parity checker's verdict as the
    // FSM judges the stop bit, both values (a good and a bad parity frame).
    cp_parity_at_stop : coverpoint s_odd iff (s_state == S_STOP) {
      bins even = {0};
      bins odd  = {1};
    }
  endgroup

  // SRX-REQ-001..008 (MAS §6 transitions): every arc the §6 diagram draws,
  // as the DUT took it at an edge without reset ({from, to}, 3 bits each).
  // Every other value, including arcs to or from encodings 6 and 7, is an
  // arc the diagram does not draw: illegal (srx_fsm_sva fails on it too).
  covergroup cg_arc with function sample(bit [5:0] s_arc);
    cp_arc : coverpoint s_arc {
      bins idle_hold      = {{S_IDLE,   S_IDLE}};
      bins idle_to_start  = {{S_IDLE,   S_START}};
      bins start_to_data  = {{S_START,  S_DATA}};
      bins data_hold      = {{S_DATA,   S_DATA}};
      bins data_to_parity = {{S_DATA,   S_PARITY}};
      bins parity_to_stop = {{S_PARITY, S_STOP}};
      bins stop_to_idle   = {{S_STOP,   S_IDLE}};
      bins stop_to_wait   = {{S_STOP,   S_WAIT}};
      bins wait_hold      = {{S_WAIT,   S_WAIT}};
      bins wait_to_idle   = {{S_WAIT,   S_IDLE}};
      // The complement of the ten arcs above (legal values 0, 1, 10, 18, 19,
      // 28, 32, 37, 40, 45).
      illegal_bins undrawn = {[2:9], [11:17], [20:27], [29:31], [33:36], [38:39], [41:44], [46:63]};
    }
  endgroup

  // SRX-REQ-005/006/007 (MAS §6, §7; SRX-BUG-001): how the DUT left STOP
  // (to IDLE or to WAIT_STOP) against the parity checker's verdict in that
  // STOP cycle (odd_parity 1: the data and parity bits hold an odd number of
  // ones, the MAS odd-parity success). cp_exit_verdict is the exit x verdict
  // cross restricted to the three combinations MAS §6 allows: a valid frame
  // (IDLE), a bad-parity frame and a missing stop bit with good parity (both
  // WAIT_STOP). IDLE after a failed parity check (idle_after_fail,
  // SRX-BUG-001's path) is not counted here: it is an illegal bin of the
  // checker-only cg_verdict_exit below, judged in the same cycle by
  // a_stop_bad_parity and the state scoreboard, which report first. That
  // group is armed unless +srx_cov_verdict_bins_off, which only the
  // supplied-RTL runs pass (srx_coverage.svh, srx_cov_base), so the SRX-BUG-001
  // reproduction reaches the frame the RTL wrongly receives 12 cycles later
  // (bugs.md) instead of stopping here.
  //   parity (odd_parity)  stop bit  MAS §6 destination  bin
  //   pass (1)             1         IDLE, done          idle_after_pass
  //   pass (1)             0         WAIT_STOP           wait_after_pass
  //   fail (0)             1         WAIT_STOP           wait_after_fail
  //   fail (0)             0         WAIT_STOP           wait_after_fail
  // (The state agent carries no line value, so the two failed-parity rows
  // share a bin; the pin-level cg_frame.cp_outcome separates them.)
  covergroup cg_stop_exit with function sample(bit s_to_wait, bit s_odd);
    cp_exit : coverpoint s_to_wait {
      bins to_idle = {0};
      bins to_wait = {1};
    }
    cp_verdict : coverpoint s_odd {
      bins parity_fail = {0};
      bins parity_ok   = {1};
    }
    cp_exit_verdict : coverpoint {s_to_wait, s_odd} {
      bins idle_after_pass         = {2'b01};
      bins wait_after_fail         = {2'b10};
      bins wait_after_pass         = {2'b11};
      // Judged by the checker-only cg_verdict_exit below, not counted here.
      ignore_bins idle_after_fail  = {2'b00};
    }
  endgroup

  // Checker-only verdict group (srx_cov_base): the same exit x verdict with
  // IDLE after a failed parity check as an illegal bin, an intentional
  // redundant check behind a_stop_bad_parity and the state scoreboard,
  // which report it first. +srx_cov_verdict_bins_off gates only this group.
  covergroup cg_verdict_exit with function sample(bit s_to_wait, bit s_odd);
    cp_verdict : coverpoint {s_to_wait, s_odd} {
      bins idle_after_pass         = {2'b01};
      bins wait_after_fail         = {2'b10};
      bins wait_after_pass         = {2'b11};
      illegal_bins idle_after_fail = {2'b00};
    }
  endgroup

  // SRX-REQ-009 (MAS §10.2, §10.3): a reset edge taken from each state.
  covergroup cg_reset_from with function sample(bit [2:0] s_from);
    cp_reset_from : coverpoint s_from {
      bins idle      = {S_IDLE};
      bins start     = {S_START};
      bins data      = {S_DATA};
      bins parity    = {S_PARITY};
      bins stop      = {S_STOP};
      bins wait_stop = {S_WAIT};
    }
  endgroup

  // SRX-REQ-002/003/007/009: how long the FSM stayed in DATA (8 cycles for a
  // whole byte; fewer only when a reset cut the frame) and in WAIT_STOP (one
  // cycle when the line rose at once, more while it stayed low), counted on
  // the DUT register when it leaves the state.
  covergroup cg_dwell with function sample(bit [2:0] s_state, int unsigned s_len);
    cp_data_len : coverpoint s_len iff (s_state == S_DATA) {
      bins whole_byte   = {8};
      bins cut_by_reset = {[1:7]};
    }
    cp_wait_len : coverpoint s_len iff (s_state == S_WAIT) {
      bins one     = {1};
      bins several = {[2:$]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_state      = new();
    cg_arc        = new();
    cg_reset_from = new();
    cg_dwell      = new();
    cg_stop_exit  = new();
    cg_verdict_exit = new();
  endfunction

  // The ten arcs the MAS §6 diagram draws.
  function bit drawn_arc(bit [2:0] f, bit [2:0] t);
    return (f == S_IDLE && t inside {S_IDLE, S_START}) || (f == S_START && t == S_DATA) ||
           (f == S_DATA && t inside {S_DATA, S_PARITY}) || (f == S_PARITY && t == S_STOP) ||
           (f == S_STOP && t inside {S_IDLE, S_WAIT}) || (f == S_WAIT && t inside {S_WAIT, S_IDLE});
  endfunction

  function void write(srx_state_item t);
    if (!seen_reset && !t.reset) return;      // power-up values are not sampled
    seen_reset = 1;
    if (!t.known) return;                     // never under 2-state Verilator
    // An illegal bin stops the run inside sample(): print the lines first.
    if (t.state > S_WAIT) fcov_dump();
    cg_state.sample(t.state, t.odd_parity);
    n_state++;
    if (have_prev) begin
      if (prev_reset) begin
        cg_reset_from.sample(prev_state);
        n_reset_from++;
      end else begin
        if (!drawn_arc(prev_state, t.state)) fcov_dump();
        cg_arc.sample({prev_state, t.state});
        n_arc++;
        if (prev_state == S_STOP && t.state inside {S_IDLE, S_WAIT}) begin
          if (verdict_bins_armed && t.state == S_IDLE && !prev_odd) fcov_dump();
          cg_stop_exit.sample(t.state == S_WAIT, prev_odd);
          if (verdict_bins_armed) cg_verdict_exit.sample(t.state == S_WAIT, prev_odd);
          n_stop_exit++;
        end
      end
      if (t.state != prev_state || prev_reset) begin
        if (prev_state == S_DATA || prev_state == S_WAIT) begin
          cg_dwell.sample(prev_state, run_len);
          n_dwell++;
        end
        run_len = 1;
      end else run_len++;
    end else run_len = 1;
    prev_state = t.state;
    prev_reset = t.reset;
    prev_odd   = t.odd_parity;
    have_prev  = 1;
  endfunction

  function void report_phase(uvm_phase phase);
    fcov_dump();
  endfunction

  function void pre_abort();
    fcov_dump();
  endfunction

  function void fcov_dump();
    real c_state, c_arc, c_reset, c_dwell, c_exit;
    string p = get_full_name();
    if (dumped) return;
    dumped  = 1;
    c_state = cg_state.get_inst_coverage();
    c_arc   = cg_arc.get_inst_coverage();
    c_reset = cg_reset_from.get_inst_coverage();
    c_dwell = cg_dwell.get_inst_coverage();
    c_exit  = cg_stop_exit.get_inst_coverage();
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_state samples=%0d pct=%0.1f", p, n_state, c_state), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_arc samples=%0d pct=%0.1f", p, n_arc, c_arc), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_reset_from samples=%0d pct=%0.1f", p, n_reset_from, c_reset), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_dwell samples=%0d pct=%0.1f", p, n_dwell, c_dwell), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_stop_exit samples=%0d pct=%0.1f", p, n_stop_exit, c_exit), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_verdict_exit pct=%0.1f", p, cg_verdict_exit.get_inst_coverage()), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("cg_state=%0.1f%% cg_arc=%0.1f%% cg_reset_from=%0.1f%% cg_dwell=%0.1f%% cg_stop_exit=%0.1f%%",
                                   c_state, c_arc, c_reset, c_dwell, c_exit), UVM_NONE)
  endfunction
endclass
