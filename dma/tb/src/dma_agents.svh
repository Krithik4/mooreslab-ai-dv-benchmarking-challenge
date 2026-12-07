// Agents: APB3 requester (register access), AXI4 memory completer, sync driver.
// All drive 1 ns after a rising edge. Handshakes are recognized from the tap's
// #1step samples (dma_tap_if.mon_cb), never from values read in the same time
// step as the edge, so the agents and the monitor agree on every handshake.
// All agents are reset-aware: when rstn falls they drop their outputs at once,
// discard in-flight work and restart after reset.

// ------------------------------------------------------------------ APB
class dma_apb_item extends uvm_sequence_item;
  `uvm_object_utils(dma_apb_item)
  bit          write;
  logic [11:0] addr;
  logic [31:0] wdata;
  logic [31:0] rdata;      // filled by the driver (reads)
  bit          aborted;    // set by the driver: a reset cut the transfer short
  function new(string name = "dma_apb_item");
    super.new(name);
  endfunction
  function string convert2string();
    return $sformatf("APB %s %03h %08h%s", write ? "WR" : "RD", addr, write ? wdata : rdata,
                     aborted ? " (aborted by reset)" : "");
  endfunction
endclass

class dma_apb_driver extends uvm_driver #(dma_apb_item);
  `uvm_component_utils(dma_apb_driver)
  virtual APB_if     vif;
  virtual dma_tap_if tap;
  int unsigned       epoch;        // incremented when Presetn falls
  int unsigned       idle_pct = 30;   // chance of an IDLE cycle between transfers
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    dma_cfg cfg;
    if (!uvm_config_db#(dma_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("DMA_CFG", "no dma_cfg")
    vif = cfg.apb_vif;
    tap = cfg.tap;
  endfunction
  function void idle();
    vif.Psel = 0; vif.Penable = 0;
  endfunction
  task reset_watch();
    forever begin
      @(negedge vif.Presetn);
      epoch++;
      idle();
    end
  endtask
  // IHI0024: SETUP (PSEL, !PENABLE) for one cycle, then ACCESS until PREADY.
  // When the next item is already waiting at the completion edge, its SETUP
  // follows immediately (ACCESS -> SETUP, no IDLE cycle), unless idle_pct
  // inserts one.
  task run_phase(uvm_phase phase);
    idle(); vif.Pwrite = 0; vif.Paddr = '0; vif.Pwdata = '0;
    fork reset_watch(); join_none
    forever begin
      seq_item_port.get_next_item(req);
      @(tap.mon_cb);
      while (req != null) begin
        transfer(req);
        if (req.aborted) @(tap.mon_cb);   // an abort may return between edges
        seq_item_port.item_done();
        req = null;
        if (!dma_chance(idle_pct)) seq_item_port.try_next_item(req);
      end
      #1ns idle();
    end
  endtask
  // Called at a rising edge; returns at the completion (or abort) edge.
  task transfer(dma_apb_item t);
    int unsigned ep;
    while (!tap.rstn) @(tap.mon_cb);
    ep = epoch;
    #1ns;
    if (ep != epoch) begin t.aborted = 1; return; end
    vif.Psel = 1; vif.Penable = 0; vif.Pwrite = t.write; vif.Paddr = t.addr;
    vif.Pwdata = t.write ? t.wdata : '0;
    @(tap.mon_cb);
    if (ep != epoch || !tap.mon_cb.rstn) begin t.aborted = 1; idle(); return; end
    #1ns;
    if (ep != epoch) begin t.aborted = 1; idle(); return; end   // reset inside the 1 ns
    vif.Penable = 1;
    do @(tap.mon_cb); while (!tap.mon_cb.pready && ep == epoch);
    if (ep != epoch || !tap.mon_cb.rstn) begin t.aborted = 1; idle(); return; end
    t.rdata = tap.mon_cb.prdata;
  endtask
endclass

// --------------------------------------------------------------- AXI memory
// Reactive AXI4 completer with a byte memory. Read and write bursts are
// queued (multiple outstanding, in order per channel) and served back to back.
// READY/VALID timing is randomized by knobs. Address ranges can be marked to
// return SLVERR or DECERR, per beat; BRESP is the worst response of the
// burst's beats. Unwritten bytes read as a function of their address.
class dma_mem_region;
  logic [ADDR_W-1:0] lo, hi;     // [lo, hi)
  logic [1:0]        rresp, bresp;
endclass

class dma_axi_mem extends uvm_component;
  `uvm_component_utils(dma_axi_mem)
  virtual AXI4_if #(.ADDR_W(ADDR_W), .DATA_W(DATA_W), .ID_W(ID_W)) vif;
  virtual dma_tap_if tap;
  logic [7:0]    mem [logic [ADDR_W-1:0]];
  dma_mem_region regions[$];
  // Knobs (percent / cycles).
  int unsigned ready_pct   = 80;   // AR/AW/W READY probability per cycle
  int unsigned r_gap_pct   = 20;   // idle cycle before an R beat
  int unsigned b_delay_max = 3;    // cycles from last W beat to BVALID
  bit          early_w     = 0;    // WREADY may be high before the AW is accepted
  int          aw_ready_pct = -1; // AWREADY probability; -1: ready_pct
  bit          aw_waits_for_w = 0; // AWREADY only once WVALID has been seen (a legal
                                   // subordinate choice, AXI A3.3.1); needs early_w
  int unsigned epoch;              // incremented when ARESETn falls
  int unsigned n_bursts_dropped;   // bursts discarded by a reset

  typedef struct { logic [ID_W-1:0] id; logic [ADDR_W-1:0] addr; int beats; logic [1:0] worst; } burst_t;
  burst_t rq[$], wq[$];
  typedef struct { logic [DATA_W-1:0] data; logic [BYTES-1:0] strb; } wbeat_t;
  wbeat_t wdq[$];                  // accepted W beats not yet matched to an AW
  int     w_beat;                  // beats of wq[0] already written
  typedef struct { logic [ID_W-1:0] id; logic [1:0] resp; } bresp_t;
  bresp_t bq[$];

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    dma_cfg cfg;
    if (!uvm_config_db#(dma_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("DMA_CFG", "no dma_cfg")
    vif = cfg.axi_vif;
    tap = cfg.tap;
  endfunction

  // Unwritten bytes read a background pattern of the whole address, so a
  // destination area never starts out equal to its source (the channel areas
  // differ in bit 16 and above): a missing write shows in the placement
  // compare.
  function logic [7:0] read_byte(logic [ADDR_W-1:0] a);
    logic [31:0] w = 32'(a);
    if (mem.exists(a)) return mem[a];
    return w[7:0] ^ w[15:8] ^ w[23:16] ^ w[31:24] ^ 8'h5A;
  endfunction
  function void add_region(logic [ADDR_W-1:0] lo, logic [ADDR_W-1:0] hi, logic [1:0] rresp, logic [1:0] bresp);
    dma_mem_region r = new();
    r.lo = lo; r.hi = hi; r.rresp = rresp; r.bresp = bresp;
    regions.push_back(r);
  endfunction
  function void clear_regions();
    regions.delete();
  endfunction
  function logic [1:0] resp_for(logic [ADDR_W-1:0] a, bit is_read);
    foreach (regions[i]) if (a >= regions[i].lo && a < regions[i].hi)
      return is_read ? regions[i].rresp : regions[i].bresp;
    return 2'b00;
  endfunction
  // DECERR (11) > SLVERR (10) > OKAY (00).
  function logic [1:0] worse(logic [1:0] a, logic [1:0] b);
    return (a > b) ? a : b;
  endfunction

  task run_phase(uvm_phase phase);
    drive_idle();
    fork
      reset_watch(); addr_channel(1); addr_channel(0); r_channel(); w_channel(); b_channel();
    join
  endtask

  function void drive_idle();
    vif.ARREADY = 0; vif.AWREADY = 0; vif.WREADY = 0; vif.RVALID = 0; vif.BVALID = 0;
    vif.RLAST = 0; vif.RDATA = '0; vif.RRESP = 0; vif.RID = '0; vif.BID = '0; vif.BRESP = 0;
  endfunction
  task reset_watch();
    forever begin
      @(negedge vif.ARESETn);
      epoch++;
      n_bursts_dropped += rq.size() + wq.size() + bq.size();
      rq.delete(); wq.delete(); bq.delete(); wdq.delete(); w_beat = 0;
      drive_idle();
    end
  endtask

  task automatic addr_channel(bit is_read);
    forever begin
      @(tap.mon_cb);
      if (!tap.mon_cb.rstn) continue;
      if (is_read && tap.mon_cb.arvalid && tap.mon_cb.arready) begin
        burst_t b; b.id = tap.mon_cb.arid; b.addr = tap.mon_cb.araddr; b.beats = int'(tap.mon_cb.arlen) + 1;
        rq.push_back(b);
      end else if (!is_read && tap.mon_cb.awvalid && tap.mon_cb.awready) begin
        burst_t b; b.id = tap.mon_cb.awid; b.addr = tap.mon_cb.awaddr; b.beats = int'(tap.mon_cb.awlen) + 1;
        b.worst = 2'b00;
        wq.push_back(b);
        match_w();
      end
      #1ns;
      if (!vif.ARESETn) continue;
      if (is_read) vif.ARREADY = dma_chance(ready_pct);
      else         vif.AWREADY = dma_chance(aw_ready_pct < 0 ? ready_pct : aw_ready_pct) &&
                                 (!aw_waits_for_w || tap.mon_cb.wvalid || wdq.size() != 0);
    end
  endtask

  // Read data. Invariant at the top of the loop: the process is at a rising
  // edge. Beats and bursts follow back to back; with r_gap_pct a beat is
  // preceded by an idle cycle (RVALID low).
  task r_channel();
    @(tap.mon_cb);
    forever begin
      burst_t b;
      int unsigned ep;
      if (rq.size() == 0 || !tap.mon_cb.rstn) begin
        #1ns vif.RVALID = 0; vif.RLAST = 0;
        @(tap.mon_cb);
        continue;
      end
      b = rq.pop_front();
      ep = epoch;
      for (int i = 0; i < b.beats && ep == epoch; i++) begin
        logic [ADDR_W-1:0] a = (b.addr & ~ADDR_W'(BYTES - 1)) + ADDR_W'(i * BYTES);
        logic [DATA_W-1:0] d;
        while (ep == epoch && dma_chance(r_gap_pct)) begin
          #1ns if (ep == epoch) begin vif.RVALID = 0; vif.RLAST = 0; end
          @(tap.mon_cb);
        end
        #1ns;
        if (ep != epoch) break;
        for (int k = 0; k < BYTES; k++) d[k*8 +: 8] = read_byte(a + k);
        vif.RVALID = 1; vif.RID = b.id; vif.RDATA = d; vif.RRESP = resp_for(a, 1);
        vif.RLAST = (i == b.beats - 1);
        do @(tap.mon_cb); while (!tap.mon_cb.rready && ep == epoch);
      end
      if (ep != epoch) @(tap.mon_cb);   // realign to an edge after a reset
    end
  endtask

  // Apply buffered W beats to the oldest AW burst(s).
  function void match_w();
    while (wq.size() != 0 && wdq.size() != 0) begin
      wbeat_t wb = wdq.pop_front();
      logic [ADDR_W-1:0] a = (wq[0].addr & ~ADDR_W'(BYTES - 1)) + ADDR_W'(w_beat * BYTES);
      logic [1:0] r = resp_for(a, 0);
      if (r == 2'b00)
        for (int k = 0; k < BYTES; k++) if (wb.strb[k]) mem[a + k] = wb.data[k*8 +: 8];
      wq[0].worst = worse(wq[0].worst, r);
      w_beat++;
      if (w_beat == wq[0].beats) begin
        bresp_t br; br.id = wq[0].id; br.resp = wq[0].worst;
        void'(wq.pop_front());
        bq.push_back(br);
        w_beat = 0;
      end
    end
  endfunction

  task w_channel();
    forever begin
      @(tap.mon_cb);
      if (!tap.mon_cb.rstn) continue;
      if (tap.mon_cb.wvalid && tap.mon_cb.wready) begin
        wbeat_t wb; wb.data = tap.mon_cb.wdata; wb.strb = tap.mon_cb.wstrb;
        wdq.push_back(wb);
        match_w();
      end
      #1ns;
      if (!vif.ARESETn) continue;
      vif.WREADY = (early_w || wq.size() != 0) && dma_chance(ready_pct);
    end
  endtask

  // Write responses. Same invariant as r_channel: at a rising edge at the top.
  task b_channel();
    @(tap.mon_cb);
    forever begin
      bresp_t br;
      int unsigned ep, d;
      if (bq.size() == 0 || !tap.mon_cb.rstn) begin
        #1ns vif.BVALID = 0;
        @(tap.mon_cb);
        continue;
      end
      br = bq.pop_front();
      ep = epoch;
      d = $urandom_range(0, b_delay_max);
      if (d != 0) begin
        #1ns if (ep == epoch) vif.BVALID = 0;
        while (d != 0 && ep == epoch) begin @(tap.mon_cb); d--; end
        if (ep != epoch) begin @(tap.mon_cb); continue; end
      end
      #1ns;
      if (ep != epoch) begin @(tap.mon_cb); continue; end
      vif.BVALID = 1; vif.BID = br.id; vif.BRESP = br.resp;
      do @(tap.mon_cb); while (!tap.mon_cb.bready && ep == epoch);
      if (ep != epoch) @(tap.mon_cb);
    end
  endtask
endclass

// ---------------------------------------------------------------- sync pins
class dma_sync_driver extends uvm_component;
  `uvm_component_utils(dma_sync_driver)
  virtual dma_sync_if vif;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    dma_cfg cfg;
    if (!uvm_config_db#(dma_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("DMA_CFG", "no dma_cfg")
    vif = cfg.sync_vif;
  endfunction
  // One-cycle pulses on ch_sync_i (§5.3 external start). A per-cycle
  // scheduler drives the OR of every request made for the next cycle, 1 ns
  // after each rising edge, so concurrent callers merge their bits instead of
  // overwriting each other, and a caller can pulse in consecutive cycles
  // (pulse_mask returns at the edge that samples its pulse; a call made then
  // lands in the very next cycle).
  logic [N_CH-1:0] next_mask;
  int unsigned     slot;            // cycles driven so far
  task run_phase(uvm_phase phase);
    vif.ch_sync = '0; next_mask = '0;
    forever begin
      @(posedge vif.clk);
      #1ns vif.ch_sync = next_mask;
      next_mask = '0;
      slot++;
    end
  endtask
  task pulse_mask(logic [N_CH-1:0] m);
    int unsigned mine;
    next_mask |= m;
    mine = slot + 1;                 // driven at the next slot
    wait (slot >= mine);
    @(posedge vif.clk);              // the edge that samples the pulse
  endtask
  task pulse(int ch);
    pulse_mask(N_CH'(1) << ch);
  endtask
endclass
