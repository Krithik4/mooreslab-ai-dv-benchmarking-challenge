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
endclass
