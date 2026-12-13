// Active agent for the arbiter pins: sequencer, driver, passive monitor.

class wrr_driver extends uvm_driver #(wrr_stim_item);
  `uvm_component_utils(wrr_driver)
  virtual wrr_if vif;
  // Cycles with no pending item. The driver then drives a defined idle cycle:
  // no weight update and ack low; req and rst keep their last values, so a
  // gap in the stimulus never invents a request change or a reset edge.
  longint unsigned n_idle_cycles;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    wrr_cfg cfg;
    if (!uvm_config_db#(wrr_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("WRR_CFG", "no wrr_cfg")
    vif = cfg.vif;
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("WRR_DRV", $sformatf("idle_cycles_no_item=%0d", n_idle_cycles), UVM_LOW)
  endfunction

  // One item per clock cycle (see the timing contract in wrr_if.sv).
  task run_phase(uvm_phase phase);
    vif.rst = 1'b1;
    vif.ack = 1'b0;
    // Known values from time 0 (no X before the first edge on a 4-state
    // simulator); the clocking drives below keep them after that edge.
    vif.req      = '0;
    vif.prio_upt = 1'b0;
    vif.prio_id  = '0;
    vif.prio     = '0;
    vif.drv_cb.req      <= '0;
    vif.drv_cb.prio_upt <= 1'b0;
    vif.drv_cb.prio_id  <= '0;
    vif.drv_cb.prio     <= '0;
    forever begin
      // An item that a sequence posts at any time before the next rising
      // edge (sequence start-up takes a few delta cycles) is driven at that
      // edge, exactly as with a blocking get. The retries run at most 4 ns
      // after the falling edge, so they end before the rising edge.
      seq_item_port.try_next_item(req);
      for (int k = 0; k < 4 && req == null; k++) begin
        #1ns;
        seq_item_port.try_next_item(req);
      end
      if (req == null) begin
        @(vif.drv_cb);
        vif.drv_cb.prio_upt <= 1'b0;
        @(negedge vif.clk);
        vif.ack = 1'b0;
        n_idle_cycles++;
        continue;
      end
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
        #1ns vif.rst = req.rst;        // back to the item's own reset level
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

  // Active (default): sequencer, driver and monitor. Passive (uvm_config_db
  // "is_active" = UVM_PASSIVE, e.g. the arbiter inside a larger design whose
  // own logic drives req/ack/prio): the monitor only, so the scoreboard,
  // coverage and assertions still check the real traffic.
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    mon = wrr_monitor::type_id::create("mon", this);
    if (get_is_active() == UVM_ACTIVE) begin
      sqr = uvm_sequencer#(wrr_stim_item)::type_id::create("sqr", this);
      drv = wrr_driver::type_id::create("drv", this);
    end
  endfunction

  function void connect_phase(uvm_phase phase);
    if (get_is_active() == UVM_ACTIVE)
      drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass
