// Passive state agent: one item per rising edge with the DUT's FSM state and
// parity-checker output (srx_state_if), for the state scoreboard. It has no
// driver and no sequencer: it never touches the DUT.

class srx_state_item extends uvm_sequence_item;
  `uvm_object_utils(srx_state_item)
  longint unsigned cycle;       // same numbering as srx_cycle_item (edges since run start)
  bit [2:0]        state;       // RTL encoding, MAS §6.1 order (srx_state_if header)
  bit              odd_parity;
  bit              reset;       // the DUT's reset pin, sampled at the same edge
  bit              known;       // no X/Z on either field (always 1 under 2-state Verilator)
  function new(string name = "srx_state_item");
    super.new(name);
  endfunction
  function string convert2string();
    return $sformatf("cyc=%0d state=%0d odd_parity=%0b", cycle, state, odd_parity);
  endfunction
endclass

class srx_state_monitor extends uvm_monitor;
  `uvm_component_utils(srx_state_monitor)
  virtual srx_state_if vif;
  uvm_analysis_port #(srx_state_item) ap;
  longint unsigned n_cycles;
  longint unsigned n_unknown;   // unknown values after the first reset (4-state simulators)
  bit              seen_reset;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    srx_cfg cfg;
    if (!uvm_config_db#(srx_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("SRX_CFG", "no srx_cfg")
    vif = cfg.state_vif;
    if (vif == null)
      `uvm_fatal("SRX_CFG", "srx_cfg.state_vif not set (tb_top must publish \"state_vif\")")
  endfunction

  // One item per rising edge, numbered like the pin monitor so the state
  // scoreboard can pair the two streams by cycle.
  task run_phase(uvm_phase phase);
    forever begin
      srx_state_item t;
      @(vif.mon_cb);
      t = srx_state_item::type_id::create("t");
      t.cycle      = n_cycles++;
      t.state      = vif.mon_cb.state;
      t.odd_parity = vif.mon_cb.odd_parity;
      t.reset      = vif.mon_cb.reset;
      t.known      = !$isunknown({vif.mon_cb.state, vif.mon_cb.odd_parity, vif.mon_cb.reset});
      // 4-state simulators: an unknown state or parity output after the
      // first reset is an error (the item fields are 2-state, so X would
      // read as 0), as in srx_dp_monitor. Never fires in this 2-state flow
      // (toolchain.md).
      if (seen_reset && !t.known) begin
        n_unknown++;
        `uvm_error("SRX_STATE_MON_X", $sformatf("cyc=%0d unknown FSM state or parity output after reset", t.cycle))
      end
      if (vif.mon_cb.reset === 1'b1) seen_reset = 1;
      ap.write(t);
    end
  endtask

  function void report_phase(uvm_phase phase);
    `uvm_info("SRX_STATE_MON", $sformatf("cycles_sampled=%0d unknown_after_reset=%0d", n_cycles, n_unknown), UVM_LOW)
  endfunction
endclass

class srx_state_agent extends uvm_agent;
  `uvm_component_utils(srx_state_agent)
  srx_state_monitor mon;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Always passive: it observes internals only.
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    mon = srx_state_monitor::type_id::create("mon", this);
  endfunction
endclass
