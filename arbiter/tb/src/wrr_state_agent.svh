// Passive agent for the arbiter's debug-visible state (MAS §14.1): a monitor
// that publishes the pointer, every credit counter and every weight register
// once per rising edge, read through wrr_state_if. It has no driver and no
// sequencer: the state is an output of the DUT, never stimulus.

// Observed state at one rising edge, before the DUT updates it there. The
// fields are 4-state (logic) so an X or Z reaches the state scoreboard,
// which compares with !==, instead of being turned into 0 here.
class wrr_state_item extends uvm_sequence_item;
  `uvm_object_utils(wrr_state_item)

  longint unsigned       cycle;      // rising edges since time 0 (same count as wrr_cycle_item)
  logic                  rst;
  logic [ID_BITS-1:0]    pointer;
  logic [CREDIT_W-1:0]   credit[N];
  logic [PRIORITY_W-1:0] prio[N];

  function new(string name = "wrr_state_item");
    super.new(name);
  endfunction

  function string convert2string();
    string s = $sformatf("cyc=%0d rst=%0b pointer=%0d credit/prio:", cycle, rst, pointer);
    for (int i = 0; i < N && i < 8; i++) s = {s, $sformatf(" %0d:%0d/%0d", i, credit[i], prio[i])};
    if (N > 8) s = {s, " ..."};
    return s;
  endfunction
endclass

class wrr_state_monitor extends uvm_monitor;
  `uvm_component_utils(wrr_state_monitor)
  virtual wrr_state_if vif;
  uvm_analysis_port #(wrr_state_item) ap;
  longint unsigned n_cycles;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    wrr_cfg cfg;
    if (!uvm_config_db#(wrr_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("WRR_CFG", "no wrr_cfg")
    if (cfg.state_vif == null)
      `uvm_fatal("WRR_CFG", "no state interface (wrr_state_if) in wrr_cfg")
    vif = cfg.state_vif;
  endfunction

  // Passive: only reads the interface, publishes one item per rising edge.
  task run_phase(uvm_phase phase);
    forever begin
      wrr_state_item s;
      logic [N*CREDIT_W-1:0]   cv;
      logic [N*PRIORITY_W-1:0] pv;
      @(vif.mon_cb);
      s = wrr_state_item::type_id::create("s");
      s.cycle   = n_cycles++;
      s.rst     = vif.mon_cb.rst;
      s.pointer = vif.mon_cb.pointer;
      cv        = vif.mon_cb.credit;
      pv        = vif.mon_cb.prio;
      for (int i = 0; i < N; i++) begin
        s.credit[i] = cv[i*CREDIT_W +: CREDIT_W];
        s.prio[i]   = pv[i*PRIORITY_W +: PRIORITY_W];
      end
      ap.write(s);
    end
  endtask
endclass

class wrr_state_agent extends uvm_agent;
  `uvm_component_utils(wrr_state_agent)
  wrr_state_monitor mon;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Always passive: the monitor only.
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    mon = wrr_state_monitor::type_id::create("mon", this);
  endfunction
endclass
