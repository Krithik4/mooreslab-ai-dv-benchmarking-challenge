// Error-path coverage: how long WAIT_STOP lasted and why (cg_wait), and a
// start bit right after an invalid frame (cg_hazard). Events come from the
// frame monitor's srx_line_event stream; see srx_coverage.svh for the
// collector structure and the sampling timing. Both groups depend only on
// the line.
class srx_error_coverage extends srx_cov_base;
  `uvm_component_utils(srx_error_coverage)

  int unsigned n_wait, n_hazard;

  // SRX-REQ-006/007/011: cycles spent in WAIT_STOP (as MAS §6 frames the
  // line), by the cause. After a bad-parity frame with a good stop bit,
  // WAIT_STOP lasts one cycle unless 0s follow the stop bit; that start is
  // the SRX-BUG-001 hazard (cg_hazard). Every length is reachable for every
  // cause, and the cross covers all three.
  covergroup cg_wait with function sample(int unsigned s_len, srx_line_framer::srx_outcome_e s_cause, bit s_done);
    // Bin edges: 1 cycle (the line recovers in the cycle after the stop bit,
    // the shortest wait); 2-3 (the shortest multi-cycle waits); 4-15 (up to
    // one frame of 11 cycles plus margin: a short break); 16+ (longer than
    // any frame, a line break). Sampled when WAIT_STOP exits, so every sample
    // is a completed wait.
    cp_len : coverpoint s_len {
      bins one  = {1};
      bins few  = {[2:3]};
      bins many = {[4:15]};
      bins line_break = {[16:$]};
    }
    // Bins: each invalid-frame verdict that enters WAIT_STOP.
    cp_cause : coverpoint s_cause {
      bins parity_err = {srx_line_framer::OUT_PARITY_ERR};
      bins stop_err   = {srx_line_framer::OUT_STOP_ERR};
      bins both_err   = {srx_line_framer::OUT_BOTH_ERR};
      // Only an invalid frame enters WAIT_STOP under MAS §6: a valid or no
      // outcome here is a framer contradiction, so it stops the run.
      illegal_bins not_invalid = {srx_line_framer::OUT_VALID, srx_line_framer::OUT_NONE};
    }
    // Every wait length for every cause: the exit must not depend on why
    // WAIT_STOP was entered.
    x_len_cause : cross cp_len, cp_cause;
    // SRX-REQ-004/007 (MAS §6, §7.2): no done is raised while the receiver
    // waits in WAIT_STOP after an invalid frame. Verdict bin: an intentional
    // redundant check behind the scoreboard and a_done_after_valid_stop,
    // which report it first (srx_cov_base); armed unless
    // +srx_cov_verdict_bins_off.
    cp_done_in_wait : coverpoint s_done iff (verdict_bins_armed) {
      bins no_done             = {0};
      illegal_bins done_in_wait = {1};
    }
  endgroup

  // SRX-REQ-006/007 (D6): a start bit immediately after an invalid frame.
  // Bins: each invalid-frame verdict (parity error with a good stop bit,
  // stop error with good parity, both errors); the parity-only case exits
  // WAIT_STOP differently (its stop bit was high). Sampled only on that event.
  covergroup cg_hazard with function sample(srx_line_framer::srx_hazard_e s_h);
    cp_hazard : coverpoint s_h {
      bins parity_err_then_start = {srx_line_framer::H_PARITY_ERR_THEN_START};
      bins stop_err_then_start   = {srx_line_framer::H_STOP_ERR_THEN_START};
      bins both_err_then_start   = {srx_line_framer::H_BOTH_ERR_THEN_START};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_wait   = new();
    cg_hazard = new();
  endfunction

  function void sample_event(srx_line_event e);
    if (e.hazard_ev) begin
      cg_hazard.sample(e.hazard);
      n_hazard++;
    end
    if (e.wait_ev) begin
      if (verdict_bins_armed && e.wait_done) fcov_dump();   // the sample below stops the run
      cg_wait.sample(e.wait_len, e.wait_cause, e.wait_done);
      n_wait++;
    end
  endfunction

  function void dump_lines();
    real c_wait   = cg_wait.get_inst_coverage();
    real c_hazard = cg_hazard.get_inst_coverage();
    string p = get_full_name();
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_wait samples=%0d pct=%0.1f", p, n_wait, c_wait), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_hazard samples=%0d pct=%0.1f", p, n_hazard, c_hazard), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("cg_wait=%0.1f%% cg_hazard=%0.1f%%", c_wait, c_hazard), UVM_NONE)
  endfunction
endclass
