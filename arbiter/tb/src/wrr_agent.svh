// Active agent for the arbiter pins: sequencer, driver, passive monitor.

class wrr_driver extends uvm_driver #(wrr_stim_item);
  `uvm_component_utils(wrr_driver)
  virtual wrr_if vif;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    wrr_cfg cfg;
    if (!uvm_config_db#(wrr_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("WRR_CFG", "no wrr_cfg")
    vif = cfg.vif;
  endfunction

  // One item per clock cycle (see the timing contract in wrr_if.sv).
  task run_phase(uvm_phase phase);
    vif.rst = 1'b1;
    vif.ack = 1'b0;
    vif.drv_cb.req      <= '0;
    vif.drv_cb.prio_upt <= 1'b0;
    vif.drv_cb.prio_id  <= '0;
    vif.drv_cb.prio     <= '0;
    forever begin
      seq_item_port.get_next_item(req);
      @(vif.drv_cb);
      vif.drv_cb.req      <= req.req_vec;
      vif.drv_cb.prio_upt <= req.upt;
      vif.drv_cb.prio_id  <= req.upt_id;
      vif.drv_cb.prio     <= req.upt_val;
      #1ns vif.rst = req.rst;
      if (req.rst_glitch) begin
        // Pulse rst strictly between two rising edges. A synchronous reset
        // (MAS §10.2) never samples it, so it must have no effect.
        #2ns vif.rst = 1'b1;
        #1ns vif.rst = 1'b0;
      end
      @(negedge vif.clk);
      case (req.ack_mode)
        ACK_ON_GRANT: vif.ack = (vif.gnt_w != '0);
        ACK_NEVER:    vif.ack = 1'b0;
        ACK_ALWAYS:   vif.ack = 1'b1;
        default:      vif.ack = 1'b0;
      endcase
      seq_item_port.item_done();
    end
  endtask
endclass

class wrr_monitor extends uvm_monitor;
  `uvm_component_utils(wrr_monitor)
  virtual wrr_if vif;
  uvm_analysis_port #(wrr_cycle_item) ap;
  longint unsigned n_cycles;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    wrr_cfg cfg;
    if (!uvm_config_db#(wrr_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("WRR_CFG", "no wrr_cfg")
    vif = cfg.vif;
  endfunction

  // Passive: only reads pins, publishes one item per rising edge.
  task run_phase(uvm_phase phase);
    forever begin
      wrr_cycle_item t;
      @(vif.mon_cb);
      t = wrr_cycle_item::type_id::create("t");
      t.cycle    = n_cycles++;
      t.rst      = vif.mon_cb.rst;
      t.req      = vif.mon_cb.req;
      t.ack      = vif.mon_cb.ack;
      t.gnt_w    = vif.mon_cb.gnt_w;
      t.gnt_id   = vif.mon_cb.gnt_id;
      t.prio_upt = vif.mon_cb.prio_upt;
      t.prio_id  = vif.mon_cb.prio_id;
      t.prio     = vif.mon_cb.prio;
      ap.write(t);
    end
  endtask
endclass

class wrr_agent extends uvm_agent;
  `uvm_component_utils(wrr_agent)
  uvm_sequencer #(wrr_stim_item) sqr;
  wrr_driver  drv;
  wrr_monitor mon;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    sqr = uvm_sequencer#(wrr_stim_item)::type_id::create("sqr", this);
    drv = wrr_driver::type_id::create("drv", this);
    mon = wrr_monitor::type_id::create("mon", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass
