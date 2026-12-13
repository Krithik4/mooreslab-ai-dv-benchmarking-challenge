class wrr_env extends uvm_env;
  `uvm_component_utils(wrr_env)
  wrr_agent             agent;
  wrr_scoreboard        sb;
  wrr_coverage          cov;
  wrr_grant_coverage    grant_cov;
  wrr_temporal_coverage temporal_cov;
  wrr_fair_coverage     fair_cov;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    agent = wrr_agent::type_id::create("agent", this);
    sb    = wrr_scoreboard::type_id::create("sb", this);
    // Scoreboard-alone efficacy runs (+wrr_sva_silent, scripts/mutate.py)
    // leave out the coverage collectors as well: their illegal bins are checks
    // too, and a hit stops the simulation (Verilator $stop) in the same
    // cycle, before the scoreboard has compared it.
    if (!$test$plusargs("wrr_sva_silent")) begin
      cov          = wrr_coverage::type_id::create("cov", this);
      grant_cov    = wrr_grant_coverage::type_id::create("grant_cov", this);
      temporal_cov = wrr_temporal_coverage::type_id::create("temporal_cov", this);
      fair_cov     = wrr_fair_coverage::type_id::create("fair_cov", this);
    end
  endfunction

  function void connect_phase(uvm_phase phase);
    agent.mon.ap.connect(sb.imp);
    if (cov != null) agent.mon.ap.connect(cov.analysis_export);
    if (grant_cov != null) agent.mon.ap.connect(grant_cov.analysis_export);
    if (temporal_cov != null) agent.mon.ap.connect(temporal_cov.analysis_export);
    if (fair_cov != null) agent.mon.ap.connect(fair_cov.analysis_export);
  endfunction
endclass
