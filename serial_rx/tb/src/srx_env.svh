class srx_env extends uvm_env;
  `uvm_component_utils(srx_env)
  srx_agent          agent;
  srx_scoreboard     sb;
  // DUT FSM state against the MAS §6 model (srx_state_scoreboard.svh).
  srx_state_agent      sagent;
  srx_state_scoreboard ssb;
  // Pin-level coverage: three collectors sampling the frame monitor's
  // transactions (srx_coverage.svh header).
  srx_frame_monitor  frame_mon; // pin cycles -> line events and frame items (owns the framer)
  srx_coverage       cov;       // cg_cycle, cg_reset
  srx_frame_coverage frame_cov; // cg_frame, cg_out, cg_ob
  srx_error_coverage err_cov;   // cg_wait, cg_hazard
  srx_state_coverage state_cov; // cg_state, cg_arc, cg_reset_from, cg_dwell, cg_stop_exit (DUT FSM register)
  // DUT datapath internals: data-bit counter and parity checker (srx_dp_agent.svh).
  srx_dp_agent            dpagent;
  srx_bitcount_coverage   bc_cov;   // cg_bc_data, cg_bc_entry, cg_bc_exit
  srx_parity_ckr_coverage pck_cov;  // cg_pck_event, cg_pck_feed, cg_pck_verdict

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    agent     = srx_agent::type_id::create("agent", this);
    sb        = srx_scoreboard::type_id::create("sb", this);
    sagent    = srx_state_agent::type_id::create("sagent", this);
    ssb       = srx_state_scoreboard::type_id::create("ssb", this);
    cov       = srx_coverage::type_id::create("cov", this);
    frame_cov = srx_frame_coverage::type_id::create("frame_cov", this);
    err_cov   = srx_error_coverage::type_id::create("err_cov", this);
    state_cov = srx_state_coverage::type_id::create("state_cov", this);
    dpagent   = srx_dp_agent::type_id::create("dpagent", this);
    bc_cov    = srx_bitcount_coverage::type_id::create("bc_cov", this);
    pck_cov   = srx_parity_ckr_coverage::type_id::create("pck_cov", this);
    frame_mon = srx_frame_monitor::type_id::create("frame_mon", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    agent.mon.ap.connect(sb.imp);
    agent.mon.ap.connect(ssb.pins_imp);
    sagent.mon.ap.connect(ssb.state_imp);
    agent.mon.ap.connect(frame_mon.cyc_imp);
    frame_mon.ev_ap.connect(cov.analysis_export);
    frame_mon.ev_ap.connect(frame_cov.analysis_export);
    frame_mon.ev_ap.connect(err_cov.analysis_export);
    frame_mon.ap.connect(frame_cov.frame_imp);
    sagent.mon.ap.connect(state_cov.analysis_export);
    dpagent.mon.ap.connect(bc_cov.analysis_export);
    dpagent.mon.ap.connect(pck_cov.analysis_export);
  endfunction
endclass

// FCOV fallback for tb_top's final block (srx_fcov_registry): prints the
// FCOV lines of every collector that has not printed them yet.
function automatic void srx_fcov_final();
  foreach (srx_fcov_registry::collectors[i]) begin
    srx_cov_base             b;
    srx_state_coverage       s;
    srx_bitcount_coverage    c;
    srx_parity_ckr_coverage  p;
    if ($cast(b, srx_fcov_registry::collectors[i])) b.fcov_dump();
    else if ($cast(s, srx_fcov_registry::collectors[i])) s.fcov_dump();
    else if ($cast(c, srx_fcov_registry::collectors[i])) c.fcov_dump();
    else if ($cast(p, srx_fcov_registry::collectors[i])) p.fcov_dump();
  end
endfunction
