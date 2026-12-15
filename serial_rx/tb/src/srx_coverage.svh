// Functional coverage of the stimulus and of the observed outcome, in three
// collectors that sample the frame monitor's transactions
// (srx_frame_monitor.svh: srx_line_event per cycle, srx_frame_item per
// frame); none of them frames the line or classifies anything itself:
//   srx_coverage        cg_cycle  per cycle: done pulse, quiet, reset (pins)   SRX-REQ-004, 009
//                       cg_reset  per reset: phase, length, line              SRX-REQ-009
//   srx_frame_coverage  cg_frame  per frame: data, outcome, gaps, start slot,  SRX-REQ-001..008, 010
//                                 done against the line's verdict
//                       cg_out    per delivered byte: each out_byte bit        SRX-REQ-003, 004
//   srx_error_coverage  cg_wait   per WAIT_STOP exit: length x cause           SRX-REQ-006, 007, 011
//                       cg_hazard a start bit right after an invalid frame     SRX-REQ-006, 007 (D6)
// Closure targets: docs/testplan.md, "Coverage closure".
//
// Each covergroup prints "FCOV <path>.<cg> samples=<n> pct=<p>" (fcov_dump),
// so a covergroup that was never sampled is visible (samples=0). The lines
// are printed once per run: in report_phase, or, if the run ends early, in
// pre_abort (UVM_FATAL, error limit) or just before an illegal bin stops it.
// The monitor publishes the last cycle in extract_phase, so the final cycle
// of the run is sampled too.
//
// Coverage measures; the scoreboard and the assertions judge. Coverage counts
// what happened. Its illegal bins are of two kinds. Values that cannot occur
// by construction (a framer or register contradiction), so the claim checks
// itself:
// cg_cycle.cp_done.held (done high in two consecutive cycles, a pulse that
// never ends), cg_reset.cp_phase_during.impossible, and in the white-box
// collectors state encodings 6/7, undrawn arcs and counter values outside
// their range. Outcomes the MAS forbids are verdict illegal bins (below).
//
// Comment convention: each coverpoint states the requirement, why its bins
// are the ones that matter, and what keeps it from being vacuous (the
// `iff`/sampling condition).

// Common part of the three pin-level collectors: one srx_line_event per
// cycle from the frame monitor (ev_ap), the FCOV dump, and the switch for
// the verdict illegal bins.
//
// Verdict illegal bins: these coverpoints hold the outcomes the MAS allows
// as bins and the ones it forbids as illegal bins: cg_frame.cp_done (a valid
// frame with no done, an invalid one with done); cg_ob.cp_reading (an
// out_byte other than the held byte between dones, DEC-2);
// cg_wait.cp_done_in_wait (done during WAIT_STOP); srx_state_coverage
// cg_stop_exit.cp_exit_verdict (IDLE after a failed parity check);
// srx_bitcount_coverage cg_bc_entry.cp_entry_count and
// srx_parity_ckr_coverage cg_pck_feed.cp_feed_line/cp_gate (the DEC-1 frame
// timing seen on the counter and the parity feed). They are
// an intentional, redundant second check, not the judge: every outcome they
// forbid is a scoreboard or assertion error first (the framer runs one cycle
// late), and they keep a forbidden outcome from ever being counted as
// covered. They are armed on every run of the reference-fixed RTL, the seed
// sweep, `make xinit` and every mutant. +srx_cov_verdict_bins_off disarms
// those coverpoints only (no other bin, no checker); the runs on the
// supplied RTL and the one-bug copies pass it (scripts/regress.sh,
// `make known-bug`, `make run RTL=supplied`), because they violate the bins
// by design and an illegal bin ends the run with $stop before the checkers'
// report the expected-failure checks read. Their coverage is never merged.
//
// Every collector registers itself here at construction. tb_top's final
// block calls srx_fcov_final() (srx_env.svh), which prints each collector's
// FCOV lines if no UVM phase did (fcov_dump is idempotent), so the lines
// appear even when a run ends outside the UVM phases ($stop, $finish from
// elsewhere).
class srx_fcov_registry;
  static uvm_component collectors[$];
endclass

virtual class srx_cov_base extends uvm_subscriber #(srx_line_event);
  bit dumped;                    // FCOV lines already printed
  bit verdict_bins_armed = !$test$plusargs("srx_cov_verdict_bins_off");   // see above

  function new(string name, uvm_component parent);
    super.new(name, parent);
    srx_fcov_registry::collectors.push_back(this);
  endfunction

  pure virtual function void sample_event(srx_line_event e);
  pure virtual function void dump_lines();

  function void write(srx_line_event e);
    sample_event(e);
  endfunction

  function void report_phase(uvm_phase phase);
    fcov_dump();
  endfunction

  // UVM calls this on every component before it ends a run early.
  function void pre_abort();
    fcov_dump();
  endfunction

  function void fcov_dump();
    if (dumped) return;
    dumped = 1;
    dump_lines();
  endfunction
endclass

class srx_coverage extends srx_cov_base;
  `uvm_component_utils(srx_coverage)

  int unsigned n_cycle, n_reset;

  // SRX-REQ-004/009 (MAS §5.4, done "for a single clock cycle on successful
  // reception"; §10.2 reset): occurrence of done in every cycle, from the
  // pins alone (no framer state, no expected slot; whether a done belongs to
  // a valid frame is the scoreboard's and a_done_after_valid_stop's).
  // cp_done: the cycle a pulse rises, and quiet cycles (including the cycle
  // after a pulse). Illegal: done high in two consecutive cycles, which no
  // line can make legal. cp_reset: cycles with reset low and high, so the
  // reset cycles are sampled too. Sampled every cycle after the first reset
  // edge, so it cannot be vacuous.
  covergroup cg_cycle with function sample(bit s_done, bit s_prev_done, bit s_reset);
    cp_done : coverpoint {s_prev_done, s_done} {
      bins quiet         = {2'b00, 2'b10};
      bins pulse         = {2'b01};
      illegal_bins held  = {2'b11};
    }
    cp_reset : coverpoint s_reset {
      bins running  = {0};
      bins in_reset = {1};
    }
    // done x reset (§5.4, §10.2): a pulse and a quiet cycle with reset low,
    // and with reset high (a reset asserted in the cycle a done is shown,
    // and quiet reset cycles). Encoded as one coverpoint on the pair.
    cp_done_reset : coverpoint {s_reset, s_prev_done, s_done} {
      bins running_quiet = {3'b000, 3'b010};
      bins running_pulse = {3'b001};
      bins reset_quiet   = {3'b100, 3'b110};
      bins reset_pulse   = {3'b101};
    }
  endgroup

  // SRX-REQ-009: reset in every phase, of several lengths, released with the
  // line high (idle) or low (a start bit at release). Bins: the eight phases
  // of the framer (STOP split by the stop-bit value, plus the done cycle);
  // lengths 1 (the minimum synchronous reset), 2-3 (the testbench's usual
  // reset) and 4+ (long enough for the line to toggle several times); the
  // line during reset (steady high, steady low, toggling) and in the first
  // cycle after it. Sampled at reset release, so a reset is counted once,
  // with its length. The power-on reset is not sampled (no phase to hit).
  covergroup cg_reset with function sample(srx_line_framer::srx_phase_e s_phase, int unsigned s_len, bit s_line,
                                           srx_line_framer::srx_reset_line_e s_during, int unsigned s_nbits,
                                           srx_line_framer::srx_outcome_e s_wcause);
    cp_phase : coverpoint s_phase {
      bins idle      = {srx_line_framer::P_IDLE};
      bins done      = {srx_line_framer::P_DONE};
      bins start     = {srx_line_framer::P_START};
      bins data      = {srx_line_framer::P_DATA};
      bins parity    = {srx_line_framer::P_PARITY};
      bins stop_high = {srx_line_framer::P_STOP_HIGH};
      bins stop_low  = {srx_line_framer::P_STOP_LOW};
      bins wait_stop = {srx_line_framer::P_WAIT};
    }
    // SRX-REQ-009: a reset in DATA at its first cycle (D1; D0 already taken
    // in START, DEC-1), in the middle, and at its last cycle (D7): the
    // receive register holding 1, some, and 7 bits. s_nbits is the data
    // bits taken before the reset cycle.
    cp_data_pos : coverpoint s_nbits iff (s_phase == srx_line_framer::P_DATA) {
      bins first = {1};
      bins mid   = {[2:6]};
      bins last  = {7};
    }
    // SRX-REQ-009 with 006/007: a reset in WAIT_STOP after each kind of
    // invalid frame (parity error, stop error, both).
    cp_wait_cause : coverpoint s_wcause iff (s_phase == srx_line_framer::P_WAIT) {
      bins parity_err = {srx_line_framer::OUT_PARITY_ERR};
      bins stop_err   = {srx_line_framer::OUT_STOP_ERR};
      bins both_err   = {srx_line_framer::OUT_BOTH_ERR};
    }
    cp_len : coverpoint s_len {
      bins one   = {1};
      bins two_3 = {[2:3]};
      bins long_reset = {[4:$]};
    }
    cp_release_line : coverpoint s_line {
      bins low  = {0};
      bins high = {1};
    }
    // MAS §10.3: the line value during reset must not matter.
    cp_line_during_reset : coverpoint s_during {
      bins steady_high = {srx_line_framer::RL_STEADY_HIGH};
      bins steady_low  = {srx_line_framer::RL_STEADY_LOW};
      bins toggled     = {srx_line_framer::RL_TOGGLED};
    }
    // Every length released both ways.
    x_len_line : cross cp_len, cp_release_line;
    // A reset in every phase, released both with an idle line and straight
    // into a start bit: recovery from each state into each next event.
    x_phase_line : cross cp_phase, cp_release_line;
    // A reset of every length in every phase: a one-cycle reset must clear
    // each state as fully as a long one.
    x_phase_len : cross cp_phase, cp_len;
    // MAS §10.3: in every phase, the line held high, held low, or toggling
    // during the reset must all be ignored. Coded as phase*3 + line class
    // (phases 0-7 as srx_phase_e, line 0 high, 1 low, 2 toggled). Two pairs
    // cannot occur and have no bin: STOP_HIGH with a line held low (16) and
    // STOP_LOW with a line held high (18), because the stop-bit value is the
    // line in the reset's first cycle; they are illegal bins, so the claim
    // checks itself.
    cp_phase_during : coverpoint (int'(s_phase) * 3 + int'(s_during)) {
      bins pd[] = {[0:15], 17, [19:23]};
      illegal_bins impossible = {16, 18};   // framer contradiction if seen
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_cycle = new();
    cg_reset = new();
  endfunction

  function void sample_event(srx_line_event e);
    if (e.reset_ev) begin
      cg_reset.sample(e.reset_phase, e.reset_len, e.reset_line, e.reset_during,
                      e.reset_nbits, e.reset_wcause);
      n_reset++;
    end
    if (e.cycle) begin
      if (e.prev_done && e.done) fcov_dump();  // the sample below stops the run
      cg_cycle.sample(e.done, e.prev_done, e.reset);
      n_cycle++;
    end
  endfunction

  function void dump_lines();
    real c_cycle = cg_cycle.get_inst_coverage();
    real c_reset = cg_reset.get_inst_coverage();
    string p = get_full_name();
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_cycle samples=%0d pct=%0.1f", p, n_cycle, c_cycle), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_reset samples=%0d pct=%0.1f", p, n_reset, c_reset), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("cg_cycle=%0.1f%% cg_reset=%0.1f%%", c_cycle, c_reset), UVM_NONE)
  endfunction
endclass
