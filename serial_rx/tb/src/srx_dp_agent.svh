// Passive datapath agent: one item per rising edge with the DUT's data-bit
// counter and parity-checker signals (srx_dp_if), for the datapath coverage
// (srx_bitcount_coverage, srx_parity_ckr_coverage). It has no driver and no
// sequencer: it never touches the DUT. What the values should be is checked
// by srx_bitcount_sva, srx_parity_sva and srx_parity_path_sva; the agent
// only reports them.

class srx_dp_item extends uvm_sequence_item;
  `uvm_object_utils(srx_dp_item)
  longint unsigned cycle;       // same numbering as srx_cycle_item (edges since run start)
  bit              reset;       // the DUT's reset pin, sampled at the same edge
  bit              in;          // the line in this cycle
  bit [2:0]        state;       // RTL encoding, MAS §6.1 order (srx_state_if header)
  bit [3:0]        bit_count;   // MAS §6 DATA guard counter
  bit              parity_in;   // the parity checker's input (§4.2 "Parity bit input")
  bit              parity_reset;// the checker's reset (§4.2 "Reset parity")
  bit              odd_parity;  // the checker's output (§4.2 "Parity result")
  bit              known;       // no X/Z on any field (always 1 under 2-state Verilator)
  function new(string name = "srx_dp_item");
    super.new(name);
  endfunction
  function string convert2string();
    return $sformatf("cyc=%0d reset=%0b in=%0b state=%0d bit_count=%0d parity_in=%0b parity_reset=%0b odd=%0b",
                     cycle, reset, in, state, bit_count, parity_in, parity_reset, odd_parity);
  endfunction
endclass

class srx_dp_monitor extends uvm_monitor;
  `uvm_component_utils(srx_dp_monitor)
  virtual srx_dp_if vif;
  uvm_analysis_port #(srx_dp_item) ap;
  longint unsigned n_cycles;
  longint unsigned n_unknown;   // items with X/Z after the first reset (reported as errors)
  bit              seen_reset;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    srx_cfg cfg;
    if (!uvm_config_db#(srx_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("SRX_CFG", "no srx_cfg")
    vif = cfg.dp_vif;
    if (vif == null)
      `uvm_fatal("SRX_CFG", "srx_cfg.dp_vif not set (tb_top must publish \"dp_vif\")")
  endfunction

  // One item per rising edge, numbered like the pin and state monitors.
  task run_phase(uvm_phase phase);
    forever begin
      srx_dp_item t;
      @(vif.mon_cb);
      t = srx_dp_item::type_id::create("t");
      t.cycle        = n_cycles++;
      t.reset        = vif.mon_cb.reset;
      t.in           = vif.mon_cb.in;
      t.state        = vif.mon_cb.state;
      t.bit_count    = vif.mon_cb.bit_count;
      t.parity_in    = vif.mon_cb.parity_in;
      t.parity_reset = vif.mon_cb.parity_reset;
      t.odd_parity   = vif.mon_cb.odd_parity;
      t.known        = !$isunknown({vif.mon_cb.reset, vif.mon_cb.in, vif.mon_cb.state, vif.mon_cb.bit_count,
                                    vif.mon_cb.parity_in, vif.mon_cb.parity_reset, vif.mon_cb.odd_parity});
      // 4-state simulators: an unknown internal after the first reset is an
      // error (the item fields are 2-state, so X would read as 0). Never
      // fires under the 2-state Verilator flow (toolchain.md).
      if (seen_reset && !t.known) begin
        n_unknown++;
        `uvm_error("SRX_DP_MON_X", $sformatf("cyc=%0d unknown datapath value after reset", t.cycle))
      end
      if (vif.mon_cb.reset === 1'b1) seen_reset = 1;
      ap.write(t);
    end
  endtask

  function void report_phase(uvm_phase phase);
    `uvm_info("SRX_DP_MON", $sformatf("cycles_sampled=%0d unknown=%0d", n_cycles, n_unknown), UVM_LOW)
  endfunction
endclass

class srx_dp_agent extends uvm_agent;
  `uvm_component_utils(srx_dp_agent)
  srx_dp_monitor mon;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Always passive: it observes internals only.
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    mon = srx_dp_monitor::type_id::create("mon", this);
  endfunction
endclass
