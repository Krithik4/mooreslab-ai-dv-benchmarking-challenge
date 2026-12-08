class srx_env extends uvm_env;
  `uvm_component_utils(srx_env)
  srx_agent      agent;
  srx_scoreboard sb;
  srx_coverage   cov;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    agent = srx_agent::type_id::create("agent", this);
    sb    = srx_scoreboard::type_id::create("sb", this);
    cov   = srx_coverage::type_id::create("cov", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    agent.mon.ap.connect(sb.imp);
    agent.mon.ap.connect(cov.analysis_export);
  endfunction

  // The coverage framer and the scoreboard's model read the same line
  // independently; they must agree on how many frames ended, how many were
  // valid and how many had bad parity with a good stop bit. Both follow
  // +srx_strict_wait_stop (FD-7); skipped only under +srx_strict_start
  // (FD-6), which the framer does not follow.
  function void check_phase(uvm_phase phase);
    if (sb.model.strict_start) return;
    if (64'(cov.n_f_ended) != sb.n_frames_ended || 64'(cov.n_f_valid) != sb.n_model_valid ||
        64'(cov.n_f_bad_parity) != sb.n_bad_parity_stops)
      `uvm_error("SRX_COV_XCHECK",
        $sformatf("coverage framer and model disagree: frames %0d/%0d valid %0d/%0d bad parity %0d/%0d (framer/model)",
                  cov.n_f_ended, sb.n_frames_ended, cov.n_f_valid, sb.n_model_valid,
                  cov.n_f_bad_parity, sb.n_bad_parity_stops))
    else
      `uvm_info("SRX_COV_XCHECK", $sformatf("framer and model agree: %0d frames, %0d valid, %0d bad parity",
                                            cov.n_f_ended, cov.n_f_valid, cov.n_f_bad_parity), UVM_NONE)
  endfunction
endclass
