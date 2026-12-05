// Active agent for the serial line: sequencer, driver, passive monitor.

class srx_driver extends uvm_driver #(srx_bit_item);
  `uvm_component_utils(srx_driver)
  virtual srx_if vif;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    srx_cfg cfg;
    if (!uvm_config_db#(srx_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("SRX_CFG", "no srx_cfg")
    vif = cfg.vif;
  endfunction

  // One item per clock cycle; the line idles high when no item is pending.
  task run_phase(uvm_phase phase);
    vif.drv_cb.reset <= 1'b1;
    vif.drv_cb.in    <= 1'b1;
    forever begin
      seq_item_port.get_next_item(req);
      @(vif.drv_cb);
      vif.drv_cb.reset <= req.reset;
      vif.drv_cb.in    <= req.in;
      seq_item_port.item_done();
    end
  endtask
endclass

class srx_monitor extends uvm_monitor;
  `uvm_component_utils(srx_monitor)
  virtual srx_if vif;
  uvm_analysis_port #(srx_cycle_item) ap;
  longint unsigned n_cycles;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    srx_cfg cfg;
    if (!uvm_config_db#(srx_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("SRX_CFG", "no srx_cfg")
    vif = cfg.vif;
  endfunction

  // Passive: reads pins only, one item per rising edge.
  task run_phase(uvm_phase phase);
    forever begin
      srx_cycle_item t;
      @(vif.mon_cb);
      t = srx_cycle_item::type_id::create("t");
      t.cycle    = n_cycles++;
      t.reset    = vif.mon_cb.reset;
      t.in       = vif.mon_cb.in;
      t.done     = vif.mon_cb.done;
      t.out_byte = vif.mon_cb.out_byte;
      ap.write(t);
    end
  endtask
endclass

class srx_agent extends uvm_agent;
  `uvm_component_utils(srx_agent)
  uvm_sequencer #(srx_bit_item) sqr;
  srx_driver  drv;
  srx_monitor mon;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    sqr = uvm_sequencer#(srx_bit_item)::type_id::create("sqr", this);
    drv = srx_driver::type_id::create("drv", this);
    mon = srx_monitor::type_id::create("mon", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass
