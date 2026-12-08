class dma_apb_agent extends uvm_agent;
  `uvm_component_utils(dma_apb_agent)
  uvm_sequencer #(dma_apb_item) sqr;
  dma_apb_driver drv;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    sqr = uvm_sequencer#(dma_apb_item)::type_id::create("sqr", this);
    drv = dma_apb_driver::type_id::create("drv", this);
  endfunction
  function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass

class dma_env extends uvm_env;
  `uvm_component_utils(dma_env)
  dma_apb_agent   apb;
  dma_axi_mem     mem;
  dma_sync_driver sync;
  dma_monitor     mon;
  dma_scoreboard  sb;
  dma_coverage    cov;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    apb  = dma_apb_agent::type_id::create("apb", this);
    mem  = dma_axi_mem::type_id::create("mem", this);
    sync = dma_sync_driver::type_id::create("sync", this);
    mon  = dma_monitor::type_id::create("mon", this);
    sb   = dma_scoreboard::type_id::create("sb", this);
    // Scoreboard-alone efficacy runs (+dma_sva_silent, scripts/mutate.py)
    // leave out the coverage collector as well: its illegal bins are checks
    // too, and a hit stops the simulation (Verilator $stop) before the
    // scoreboard has compared that transaction.
    if (!$test$plusargs("dma_sva_silent"))
      cov  = dma_coverage::type_id::create("cov", this);
  endfunction
  function void connect_phase(uvm_phase phase);
    mon.ap.connect(sb.imp);
    if (cov != null) mon.ap.connect(cov.mon_imp);
    sb.mem = mem;
    sb.cov = cov;
  endfunction
endclass
