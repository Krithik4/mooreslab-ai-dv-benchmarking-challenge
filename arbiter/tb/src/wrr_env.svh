class wrr_env extends uvm_env;
  `uvm_component_utils(wrr_env)
  wrr_agent      agent;
  wrr_scoreboard sb;
  wrr_coverage   cov;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    agent = wrr_agent::type_id::create("agent", this);
    sb    = wrr_scoreboard::type_id::create("sb", this);
    cov   = wrr_coverage::type_id::create("cov", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    agent.mon.ap.connect(sb.imp);
    agent.mon.ap.connect(cov.analysis_export);
  endfunction
endclass
