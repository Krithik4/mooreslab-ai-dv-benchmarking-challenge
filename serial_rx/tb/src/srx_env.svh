class srx_env extends uvm_env;
  `uvm_component_utils(srx_env)
  srx_agent          agent;
  srx_scoreboard     sb;
  // Coverage: three collectors reading one shared line framer
  // (srx_coverage.svh header).
  srx_line_framer    framer;
  srx_coverage       cov;       // cg_cycle, cg_reset
  srx_frame_coverage frame_cov; // cg_frame, cg_out
  srx_error_coverage err_cov;   // cg_wait, cg_hazard

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    agent     = srx_agent::type_id::create("agent", this);
    sb        = srx_scoreboard::type_id::create("sb", this);
    cov       = srx_coverage::type_id::create("cov", this);
    frame_cov = srx_frame_coverage::type_id::create("frame_cov", this);
    err_cov   = srx_error_coverage::type_id::create("err_cov", this);
    framer    = new();
    cov.fr       = framer;
    frame_cov.fr = framer;
    err_cov.fr   = framer;
  endfunction

  function void connect_phase(uvm_phase phase);
    agent.mon.ap.connect(sb.imp);
    agent.mon.ap.connect(cov.analysis_export);
    agent.mon.ap.connect(frame_cov.analysis_export);
    agent.mon.ap.connect(err_cov.analysis_export);
  endfunction
endclass
