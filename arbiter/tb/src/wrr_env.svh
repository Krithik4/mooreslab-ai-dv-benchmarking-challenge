class wrr_env extends uvm_env;
  `uvm_component_utils(wrr_env)
  wrr_agent             agent;
  wrr_scoreboard        sb;
  wrr_state_agent       sagent;   // passive: debug-visible state (MAS §14.1)
  wrr_state_scoreboard  ssb;      // state vs its own reference model, every cycle
  wrr_coverage          cov;
  wrr_grant_coverage    grant_cov;
  wrr_temporal_coverage temporal_cov;
  wrr_fair_coverage     fair_cov;
  wrr_state_coverage    state_cov; // white-box: pointer, credit and weight registers (MAS §14.1)
  wrr_pin_history       hist;   // one pin history for all four collectors

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    // MAS §15: CREDIT_W must hold the largest refill value MAX_PRIO + 1. One
    // check for the whole bench (reference model, both scoreboards, coverage).
    if (MAX_PRIO + 1 > (1 << CREDIT_W) - 1)
      `uvm_error("WRR_CFG", $sformatf("CREDIT_W=%0d cannot hold prio+1=%0d", CREDIT_W, MAX_PRIO + 1))
    agent = wrr_agent::type_id::create("agent", this);
    sb    = wrr_scoreboard::type_id::create("sb", this);
    sagent = wrr_state_agent::type_id::create("sagent", this);
    ssb    = wrr_state_scoreboard::type_id::create("ssb", this);
    // The four coverage collectors are built in every run and share one pin
    // history. (In the scoreboard-alone efficacy runs, +wrr_sva_silent, they
    // skip the samples that would hit an illegal bin; see wrr_coverage.svh.)
    hist         = new();
    cov          = wrr_coverage::type_id::create("cov", this);
    grant_cov    = wrr_grant_coverage::type_id::create("grant_cov", this);
    temporal_cov = wrr_temporal_coverage::type_id::create("temporal_cov", this);
    fair_cov     = wrr_fair_coverage::type_id::create("fair_cov", this);
    state_cov    = wrr_state_coverage::type_id::create("state_cov", this);
    cov.hist          = hist;
    grant_cov.hist    = hist;
    temporal_cov.hist = hist;
    fair_cov.hist     = hist;
  endfunction

  function void connect_phase(uvm_phase phase);
    agent.mon.ap.connect(sb.imp);
    agent.mon.ap.connect(ssb.pins_imp);
    sagent.mon.ap.connect(ssb.state_imp);
    agent.mon.ap.connect(cov.analysis_export);
    agent.mon.ap.connect(grant_cov.analysis_export);
    agent.mon.ap.connect(temporal_cov.analysis_export);
    agent.mon.ap.connect(fair_cov.analysis_export);
    sagent.mon.ap.connect(state_cov.analysis_export);
  endfunction
endclass
