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

  // One item per clock cycle. The next item is fetched at the falling edge,
  // half a cycle after the previous one was taken, so a sequence that is
  // still sending always has it ready (back-to-back frames keep their exact
  // timing). With no item pending, the line returns to idle high (MAS §2.1,
  // "line idles high") with reset low, for exactly that cycle.
  task run_phase(uvm_phase phase);
    // Defined values from time 0 (reset asserted, line idle high): a
    // clocking-block drive only takes effect at the first clock edge, which
    // would leave both pins undriven (X in a 4-state simulator) until then.
    vif.reset = 1'b1;
    vif.in    = 1'b1;
    vif.drv_cb.reset <= 1'b1;
    vif.drv_cb.in    <= 1'b1;
    forever begin
      @(negedge vif.clk);
      seq_item_port.try_next_item(req);
      @(vif.drv_cb);
      if (req == null) begin
        vif.drv_cb.reset <= 1'b0;
        vif.drv_cb.in    <= 1'b1;
        n_idle_cycles++;
      end else begin
        vif.drv_cb.reset <= req.reset;
        vif.drv_cb.in    <= req.in;
        seq_item_port.item_done();
      end
    end
  endtask

  longint unsigned n_idle_cycles;   // cycles driven idle because no item was pending

  // Starvation counter: cycles the sequence did not supply an item (the
  // line idled high). Back-to-back stimulus relies on this staying low
  // inside a sequence; reported so a timing change is visible.
  function void report_phase(uvm_phase phase);
    `uvm_info("SRX_DRV", $sformatf("idle_cycles_no_item=%0d", n_idle_cycles), UVM_LOW)
  endfunction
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
