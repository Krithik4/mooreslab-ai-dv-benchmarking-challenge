// APB3 completer (slave) agent: reactive responder plus passive monitor.
//
// The responder models a peripheral backed by a shared word-addressed memory
// (brg_apb_mem, created by the test and published through config_db, so tests
// can preload it and other components can inspect it). Per transfer it picks a
// wait-state count, an error, or a hang (no PREADY at all) from the knobs
// below, or from a queue of directed plans. Outputs change 1 ns after a rising
// edge; the bridge samples them at the next edge. When PRESETn falls they are
// idled at once, between edges (§4.1: PRESETn follows ARESETn).

// Peripheral memory: one DATA_W word per aligned address. Words never written
// read back a value derived from their address.
class brg_apb_mem extends uvm_object;
  `uvm_object_utils(brg_apb_mem)
  logic [DATA_W-1:0] mem [logic [ADDR_W-1:0]];
  function new(string name = "brg_apb_mem");
    super.new(name);
  endfunction
  static function logic [ADDR_W-1:0] key(logic [ADDR_W-1:0] a);
    return a & ~ADDR_W'(STRB_W - 1);
  endfunction
  function logic [DATA_W-1:0] read_word(logic [ADDR_W-1:0] a);
    logic [ADDR_W-1:0] k = key(a);
    if (mem.exists(k)) return mem[k];
    return {(DATA_W / 32){k ^ 32'h5A5A_C3C3}};
  endfunction
  function void write_word(logic [ADDR_W-1:0] a, logic [DATA_W-1:0] d);
    mem[key(a)] = d;
  endfunction
  // Preload, e.g. so a read-modify-write merges into a known word.
  function void preload(logic [ADDR_W-1:0] a, logic [DATA_W-1:0] d);
    write_word(a, d);
  endfunction
endclass

class brg_apb_plan;
  int unsigned waits;    // ACCESS cycles with PREADY low before PREADY high
  bit          slverr;
  bit          hang;     // never assert PREADY (bridge must time out or stall)
  bit          noisy;    // during wait states drive PSLVERR=1 and junk PRDATA, which
                         // the bridge must ignore (IHI0024: sampled only with PREADY)
endclass

class brg_apb_resp_cfg extends uvm_object;
  `uvm_object_utils(brg_apb_resp_cfg)
  int unsigned wait_max   = 2;    // random waits 0..wait_max
  int unsigned long_pct   = 0;    // chance of 5..40 waits
  int unsigned slverr_pct = 0;
  int unsigned hang_pct   = 0;
  int unsigned noisy_pct  = 0;    // wait states with PSLVERR/PRDATA noise
  brg_apb_plan plans[$];          // directed plans take priority, in order
  function new(string name = "brg_apb_resp_cfg");
    super.new(name);
  endfunction
  function brg_apb_plan next_plan();
    brg_apb_plan p;
    if (plans.size()) return plans.pop_front();
    p = new();
    p.waits  = brg_chance(long_pct) ? $urandom_range(5, 40) : $urandom_range(0, wait_max);
    p.slverr = brg_chance(slverr_pct);
    p.hang   = brg_chance(hang_pct);
    p.noisy  = brg_chance(noisy_pct);
    return p;
  endfunction
  function void add_plan(int unsigned waits, bit slverr = 0, bit hang = 0, bit noisy = 0);
    brg_apb_plan p = new();
    p.waits = waits; p.slverr = slverr; p.hang = hang; p.noisy = noisy;
    plans.push_back(p);
  endfunction
endclass

class brg_apb_responder extends uvm_component;
  `uvm_component_utils(brg_apb_responder)
  virtual apb3_if #(.ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DATA_W)) vif;
  brg_apb_resp_cfg rcfg;
  brg_apb_mem      mem;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    brg_cfg cfg;
    if (!uvm_config_db#(brg_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("BRG_CFG", "no brg_cfg")
    vif = cfg.apb_vif;
    // No private fallbacks: the test owns the responder's knobs and memory.
    if (!uvm_config_db#(brg_apb_resp_cfg)::get(this, "", "rcfg", rcfg))
      `uvm_fatal("BRG_CFG", "no brg_apb_resp_cfg (rcfg) in config_db")
    if (!uvm_config_db#(brg_apb_mem)::get(this, "", "apb_mem", mem))
      `uvm_fatal("BRG_CFG", "no brg_apb_mem (apb_mem) in config_db")
  endfunction

  task run_phase(uvm_phase phase);
    vif.PREADY = 0; vif.PSLVERR = 0; vif.PRDATA = '0;
    fork
      forever begin @(negedge vif.PRESETn); vif.PREADY = 0; vif.PSLVERR = 0; vif.PRDATA = '0; end
    join_none
    forever begin
      brg_apb_plan p;
      int unsigned n;
      // Wait for a SETUP phase (PSEL && !PENABLE) sampled at an edge.
      do @(posedge vif.PCLK); while (!(vif.PSEL && !vif.PENABLE) || !vif.PRESETn);
      p = rcfg.next_plan();
      n = 0;
      // ACCESS phase: PREADY low for p.waits cycles, then high with the result.
      forever begin
        bit done = !p.hang && (n == p.waits);
        #1ns;
        if (!vif.PRESETn) break;                          // reset fell inside the offset: drive nothing
        vif.PREADY  = done;
        vif.PSLVERR = done ? p.slverr : p.noisy;
        vif.PRDATA  = done ? mem.read_word(vif.PADDR) : (p.noisy ? DATA_W'({(DATA_W / 32){$urandom}}) : '0);
        @(posedge vif.PCLK);
        if (!vif.PSEL || !vif.PRESETn) break;            // aborted by the bridge or reset
        if (done) begin
          if (vif.PWRITE && !p.slverr) mem.write_word(vif.PADDR, vif.PWDATA);
          break;
        end
        n++;
      end
      #1ns vif.PREADY = 0; vif.PSLVERR = 0; vif.PRDATA = '0;
    end
  endtask
endclass

// Passive APB monitor: one item per transfer, completed or aborted.
class brg_apb_monitor extends uvm_monitor;
  `uvm_component_utils(brg_apb_monitor)
  virtual brg_tap_if tap;
  uvm_analysis_port #(brg_apb_item) ap;
  longint unsigned cycle;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    brg_cfg cfg;
    if (!uvm_config_db#(brg_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("BRG_CFG", "no brg_cfg")
    tap = cfg.tap;
  endfunction

  task run_phase(uvm_phase phase);
    brg_apb_item cur;
    longint unsigned last_end;
    bit had_transfer;
    forever begin
      @(tap.mon_cb);
      cycle++;
      if (!tap.mon_cb.aresetn) begin
        cur = null; had_transfer = 0;
        continue;
      end
      if (cur != null && !tap.mon_cb.psel) begin
        // The bridge left ACCESS without PREADY: timeout abort (§8.1).
        cur.aborted = 1; cur.t_end = cycle;
        ap.write(cur);
        cur = null; last_end = cycle; had_transfer = 1;
      end
      if (tap.mon_cb.psel && !tap.mon_cb.penable && cur == null) begin
        // SETUP: idle cycles since the previous transfer ended (0 = back to
        // back, as in the read-modify-write write leg).
        cur = brg_apb_item::type_id::create("apb");
        cur.addr = tap.mon_cb.paddr; cur.write = tap.mon_cb.pwrite; cur.wdata = tap.mon_cb.pwdata;
        cur.gap = had_transfer ? int'(cycle - last_end - 1) : 0;
        cur.gap_valid = had_transfer;
      end
      if (tap.mon_cb.psel && tap.mon_cb.penable) begin
        if (cur == null) begin       // ACCESS without SETUP (a_access_after_setup reports it)
          cur = brg_apb_item::type_id::create("apb");
          cur.addr = tap.mon_cb.paddr; cur.write = tap.mon_cb.pwrite; cur.wdata = tap.mon_cb.pwdata;
          cur.gap = 0; cur.gap_valid = 0;
        end
        if (tap.mon_cb.pready) begin
          // PWDATA as the completer takes it: at the completing ACCESS edge
          // (IHI0024 §3.1), not the SETUP value (a_setup_stable checks that
          // the two are equal), so the scoreboard sees what was written.
          cur.wdata = tap.mon_cb.pwdata;
          cur.rdata = tap.mon_cb.prdata; cur.slverr = tap.mon_cb.pslverr; cur.t_end = cycle;
          ap.write(cur);
          cur = null; last_end = cycle; had_transfer = 1;
        end else begin
          cur.waits++;
          if (tap.mon_cb.pslverr) cur.noisy = 1;
        end
      end
    end
  endtask
endclass

class brg_apb_agent extends uvm_agent;
  `uvm_component_utils(brg_apb_agent)
  brg_apb_responder rsp;
  brg_apb_monitor   mon;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    rsp = brg_apb_responder::type_id::create("rsp", this);
    mon = brg_apb_monitor::type_id::create("mon", this);
  endfunction
endclass
