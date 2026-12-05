// Agents: APB3 requester (register access), AXI4 memory completer, sync driver.
// All drive 1 ns after a rising edge and recognize handshakes at rising edges.

// ------------------------------------------------------------------ APB
class dma_apb_item extends uvm_sequence_item;
  `uvm_object_utils(dma_apb_item)
  bit          write;
  logic [11:0] addr;
  logic [31:0] wdata;
  logic [31:0] rdata;      // filled by the driver (reads)
  function new(string name = "dma_apb_item");
    super.new(name);
  endfunction
  function string convert2string();
    return $sformatf("APB %s %03h %08h", write ? "WR" : "RD", addr, write ? wdata : rdata);
  endfunction
endclass

class dma_apb_driver extends uvm_driver #(dma_apb_item);
  `uvm_component_utils(dma_apb_driver)
  virtual APB_if vif;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    dma_cfg cfg;
    if (!uvm_config_db#(dma_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("DMA_CFG", "no dma_cfg")
    vif = cfg.apb_vif;
  endfunction
  // IHI0024: SETUP (PSEL, !PENABLE) for one cycle, then ACCESS until PREADY.
  task run_phase(uvm_phase phase);
    vif.Psel = 0; vif.Penable = 0; vif.Pwrite = 0; vif.Paddr = '0; vif.Pwdata = '0;
    forever begin
      seq_item_port.get_next_item(req);
      @(posedge vif.Pclk);
      #1ns vif.Psel = 1; vif.Penable = 0; vif.Pwrite = req.write; vif.Paddr = req.addr;
      vif.Pwdata = req.write ? req.wdata : '0;
      @(posedge vif.Pclk);
      #1ns vif.Penable = 1;
      do @(posedge vif.Pclk); while (!vif.Pready);
      req.rdata = vif.Prdata;
      #1ns vif.Psel = 0; vif.Penable = 0;
      seq_item_port.item_done();
    end
  endtask
endclass

// --------------------------------------------------------------- AXI memory
// Reactive AXI4 completer with a byte memory. Read and write bursts are
// queued (multiple outstanding, in-order per channel), READY/VALID timing is
// randomized by knobs, and address ranges can be marked to return SLVERR or
// DECERR. Unwritten bytes read as a function of their address.
class dma_mem_region;
  logic [ADDR_W-1:0] lo, hi;     // [lo, hi)
  logic [1:0]        rresp, bresp;
endclass

class dma_axi_mem extends uvm_component;
  `uvm_component_utils(dma_axi_mem)
  virtual AXI4_if #(.ADDR_W(ADDR_W), .DATA_W(DATA_W), .ID_W(ID_W)) vif;
  logic [7:0]    mem [logic [ADDR_W-1:0]];
  dma_mem_region regions[$];
  // Knobs (percent / cycles).
  int unsigned ready_pct   = 80;   // AR/AW/W READY probability per cycle
  int unsigned r_gap_pct   = 20;   // idle cycle before an R beat
  int unsigned b_delay_max = 3;    // cycles from last W beat to BVALID

  typedef struct { logic [ID_W-1:0] id; logic [ADDR_W-1:0] addr; int beats; } burst_t;
  burst_t rq[$], wq[$];
  typedef struct { logic [ID_W-1:0] id; logic [1:0] resp; } bresp_t;
  bresp_t bq[$];

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    dma_cfg cfg;
    if (!uvm_config_db#(dma_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("DMA_CFG", "no dma_cfg")
    vif = cfg.axi_vif;
  endfunction

  function logic [7:0] read_byte(logic [ADDR_W-1:0] a);
    if (mem.exists(a)) return mem[a];
    return a[7:0] ^ a[15:8] ^ 8'h5A;
  endfunction
  function void add_region(logic [ADDR_W-1:0] lo, logic [ADDR_W-1:0] hi, logic [1:0] rresp, logic [1:0] bresp);
    dma_mem_region r = new();
    r.lo = lo; r.hi = hi; r.rresp = rresp; r.bresp = bresp;
    regions.push_back(r);
  endfunction
  function logic [1:0] resp_for(logic [ADDR_W-1:0] a, bit is_read);
    foreach (regions[i]) if (a >= regions[i].lo && a < regions[i].hi)
      return is_read ? regions[i].rresp : regions[i].bresp;
    return 2'b00;
  endfunction

  task run_phase(uvm_phase phase);
    vif.ARREADY = 0; vif.AWREADY = 0; vif.WREADY = 0; vif.RVALID = 0; vif.BVALID = 0;
    vif.RLAST = 0; vif.RDATA = '0; vif.RRESP = 0; vif.RID = '0; vif.BID = '0; vif.BRESP = 0;
    fork
      addr_channel(1); addr_channel(0); r_channel(); w_channel(); b_channel();
    join
  endtask

  task automatic addr_channel(bit is_read);
    forever begin
      @(posedge vif.ACLK);
      if (!vif.ARESETn) begin rq.delete(); wq.delete(); bq.delete(); end
      else if (is_read && vif.ARVALID && vif.ARREADY) begin
        burst_t b; b.id = vif.ARID; b.addr = vif.ARADDR; b.beats = int'(vif.ARLEN) + 1; rq.push_back(b);
      end else if (!is_read && vif.AWVALID && vif.AWREADY) begin
        burst_t b; b.id = vif.AWID; b.addr = vif.AWADDR; b.beats = int'(vif.AWLEN) + 1; wq.push_back(b);
      end
      #1ns;
      if (is_read) vif.ARREADY = dma_chance(ready_pct);
      else         vif.AWREADY = dma_chance(ready_pct);
    end
  endtask

  task r_channel();
    forever begin
      burst_t b;
      @(posedge vif.ACLK);
      if (rq.size() == 0 || !vif.ARESETn) continue;
      b = rq.pop_front();
      for (int i = 0; i < b.beats && vif.ARESETn; i++) begin
        logic [ADDR_W-1:0] a = (b.addr & ~ADDR_W'(BYTES - 1)) + ADDR_W'(i * BYTES);
        logic [DATA_W-1:0] d;
        while (dma_chance(r_gap_pct)) @(posedge vif.ACLK);
        for (int k = 0; k < BYTES; k++) d[k*8 +: 8] = read_byte(a + k);
        #1ns vif.RVALID = 1; vif.RID = b.id; vif.RDATA = d; vif.RRESP = resp_for(a, 1);
        vif.RLAST = (i == b.beats - 1);
        do @(posedge vif.ACLK); while (!vif.RREADY && vif.ARESETn);
        #1ns vif.RVALID = 0; vif.RLAST = 0;
      end
    end
  endtask

  task w_channel();
    int beat = 0;
    forever begin
      @(posedge vif.ACLK);
      if (!vif.ARESETn) begin beat = 0; #1ns vif.WREADY = 0; continue; end
      if (vif.WVALID && vif.WREADY && wq.size()) begin
        burst_t b = wq[0];
        logic [ADDR_W-1:0] a = (b.addr & ~ADDR_W'(BYTES - 1)) + ADDR_W'(beat * BYTES);
        logic [1:0] r = resp_for(a, 0);
        if (r == 2'b00)
          for (int k = 0; k < BYTES; k++) if (vif.WSTRB[k]) mem[a + k] = vif.WDATA[k*8 +: 8];
        beat++;
        if (beat == b.beats) begin
          bresp_t br; br.id = b.id; br.resp = r;
          void'(wq.pop_front());
          bq.push_back(br);
          beat = 0;
        end
      end
      #1ns vif.WREADY = (wq.size() != 0) && dma_chance(ready_pct);
    end
  endtask

  task b_channel();
    forever begin
      bresp_t br;
      @(posedge vif.ACLK);
      if (bq.size() == 0 || !vif.ARESETn) continue;
      br = bq.pop_front();
      repeat ($urandom_range(0, b_delay_max)) @(posedge vif.ACLK);
      #1ns vif.BVALID = 1; vif.BID = br.id; vif.BRESP = br.resp;
      do @(posedge vif.ACLK); while (!vif.BREADY && vif.ARESETn);
      #1ns vif.BVALID = 0;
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
  // One-cycle pulse on ch_sync_i[ch] (§5.3 external start).
  task pulse(int ch);
    @(posedge vif.clk);
    #1ns vif.ch_sync[ch] = 1'b1;
    @(posedge vif.clk);
    #1ns vif.ch_sync[ch] = 1'b0;
  endtask
endclass
