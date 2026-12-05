// Agents: initiator driver (subordinate ports), memory responder (manager
// ports), and one passive monitor class used on both sides.

// --------------------------------------------------------------- initiator
// Issues transactions without waiting for their responses (multiple
// outstanding); AW and W of a write run in parallel; B/R back-pressure is
// random. Outstanding limits per port follow MAS §8.3.
class fab_init_driver extends uvm_driver #(fab_txn);
  `uvm_component_utils(fab_init_driver)
  virtual fab_axi_if vif;
  int          port;
  int unsigned ready_pct = 80;
  semaphore    aw_lock, w_lock, ar_lock;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    fab_cfg cfg;
    if (!uvm_config_db#(fab_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("FAB_CFG", "no fab_cfg")
    vif = cfg.s_vif[port];
    aw_lock = new(1); w_lock = new(1); ar_lock = new(1);
  endfunction

  task automatic drive_write(fab_txn t);
    // AW and W are issued in request order: hold W until this AW took its slot.
    aw_lock.get();
    w_lock.get();
    fork
      begin
        repeat (t.aw_delay) @(posedge vif.clk);
        `uvm_info("FAB_HS", $sformatf("S[%0d] issue %s", port, t.convert2string()), UVM_DEBUG)
        #1ns vif.awvalid = 1; vif.awid = t.id; vif.awaddr = t.addr; vif.awlen = t.len;
        vif.awsize = t.size; vif.awburst = t.burst; vif.awcache = t.cache; vif.awlock = 0;
        vif.awprot = 0; vif.awqos = 0;
        do @(posedge vif.clk); while (!vif.awready);
        #1ns vif.awvalid = 0;
        aw_lock.put();
      end
      begin
        foreach (t.data[i]) begin
          while (fab_chance(t.w_gap_pct)) @(posedge vif.clk);
          #1ns vif.wvalid = 1; vif.wdata = t.data[i]; vif.wstrb = t.strb[i]; vif.wlast = (i == t.data.size() - 1);
          do @(posedge vif.clk); while (!vif.wready);
          #1ns vif.wvalid = 0; vif.wlast = 0;
        end
        w_lock.put();
      end
    join
  endtask

  task automatic drive_read(fab_txn t);
    ar_lock.get();
    repeat (t.aw_delay) @(posedge vif.clk);
    `uvm_info("FAB_HS", $sformatf("S[%0d] issue %s", port, t.convert2string()), UVM_DEBUG)
    #1ns vif.arvalid = 1; vif.arid = t.id; vif.araddr = t.addr; vif.arlen = t.len;
    vif.arsize = t.size; vif.arburst = t.burst; vif.arcache = t.cache; vif.arlock = 0;
    vif.arprot = 0; vif.arqos = 0;
    do @(posedge vif.clk); while (!vif.arready);
    #1ns vif.arvalid = 0;
    ar_lock.put();
  endtask

  task run_phase(uvm_phase phase);
    vif.awvalid = 0; vif.wvalid = 0; vif.arvalid = 0; vif.wlast = 0;
    vif.bready = 0; vif.rready = 0;
    fork
      forever begin   // response back-pressure
        @(posedge vif.clk);
        #1ns vif.bready = fab_chance(ready_pct); vif.rready = fab_chance(ready_pct);
      end
    join_none
    forever begin
      fab_txn t;
      seq_item_port.get_next_item(t);
      fork
        automatic fab_txn tt = t;
        if (tt.is_write) drive_write(tt); else drive_read(tt);
      join_none
      #0;   // let the issue threads take their slots in order
      seq_item_port.item_done();
    end
  endtask
endclass

// --------------------------------------------------------------- memory
// Shared byte memory behind all three manager ports (the windows are
// disjoint). Unwritten bytes read as a function of their address.
class fab_mem extends uvm_object;
  `uvm_object_utils(fab_mem)
  logic [7:0] m [logic [ADDR_W-1:0]];
  // [lo, hi) ranges answered with SLVERR (no write performed).
  logic [ADDR_W-1:0] err_lo[$], err_hi[$];
  function new(string name = "fab_mem");
    super.new(name);
  endfunction
  function logic [7:0] rd(logic [ADDR_W-1:0] a);
    if (m.exists(a)) return m[a];
    return a[7:0] ^ a[15:8] ^ a[23:16] ^ 8'hA5;
  endfunction
  function bit is_err(logic [ADDR_W-1:0] a);
    foreach (err_lo[i]) if (a >= err_lo[i] && a < err_hi[i]) return 1;
    return 0;
  endfunction
endclass

class fab_mem_responder extends uvm_component;
  `uvm_component_utils(fab_mem_responder)
  virtual fab_axi_if vif;
  int          port;
  fab_mem      mem;
  int unsigned ready_pct = 80, r_gap_pct = 15, b_delay_max = 3;
  typedef struct { logic [M_ID_W-1:0] id; logic [ADDR_W-1:0] addr; int len; int size; logic [1:0] burst; } b_t;
  b_t rq[$], wq[$];
  typedef struct { logic [M_ID_W-1:0] id; logic [1:0] resp; } br_t;
  br_t bq[$];

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    fab_cfg cfg;
    if (!uvm_config_db#(fab_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("FAB_CFG", "no fab_cfg")
    vif = cfg.m_vif[port];
  endfunction

  task run_phase(uvm_phase phase);
    vif.awready = 0; vif.wready = 0; vif.arready = 0; vif.bvalid = 0; vif.rvalid = 0; vif.rlast = 0;
    fork
      forever begin   // AW / AR acceptance
        @(posedge vif.clk);
        if (vif.rst) begin rq.delete(); wq.delete(); bq.delete(); end
        else begin
          if (vif.awvalid && vif.awready) begin
            b_t b; b.id = vif.awid; b.addr = vif.awaddr; b.len = vif.awlen; b.size = vif.awsize; b.burst = vif.awburst;
            wq.push_back(b);
          end
          if (vif.arvalid && vif.arready) begin
            b_t b; b.id = vif.arid; b.addr = vif.araddr; b.len = vif.arlen; b.size = vif.arsize; b.burst = vif.arburst;
            rq.push_back(b);
          end
        end
        #1ns vif.awready = fab_chance(ready_pct); vif.arready = fab_chance(ready_pct);
      end
      w_channel();
      r_channel();
      b_channel();
    join
  endtask

  task w_channel();
    int beat = 0;
    bit err = 0;
    forever begin
      @(posedge vif.clk);
      if (vif.rst) begin beat = 0; err = 0; end
      else if (vif.wvalid && vif.wready && wq.size()) begin
        b_t b = wq[0];
        logic [ADDR_W-1:0] a = fab_burst::beat_addr(b.addr, b.size, b.len, b.burst, beat);
        logic [ADDR_W-1:0] base = a & ~ADDR_W'(MAX_SB - 1);
        // The target answers SLVERR for any beat addressed to an error page
        // (whatever its strobes); such beats write nothing.
        if (mem.is_err(a)) err = 1;
        else for (int j = 0; j < MAX_SB; j++)
          if (vif.wstrb[j]) mem.m[base + j] = vif.wdata[j*8 +: 8];
        beat++;
        if (beat == b.len + 1) begin
          br_t r; r.id = b.id; r.resp = err ? 2'b10 : 2'b00;
          void'(wq.pop_front()); bq.push_back(r); beat = 0; err = 0;
        end
      end
      #1ns vif.wready = (wq.size() != 0) && fab_chance(ready_pct);
    end
  endtask

  task r_channel();
    forever begin
      b_t b;
      @(posedge vif.clk);
      if (rq.size() == 0 || vif.rst) continue;
      b = rq.pop_front();
      for (int i = 0; i <= b.len && !vif.rst; i++) begin
        logic [ADDR_W-1:0] a = fab_burst::beat_addr(b.addr, b.size, b.len, b.burst, i);
        logic [ADDR_W-1:0] base = a & ~ADDR_W'(MAX_SB - 1);
        logic [MAX_DW-1:0] d;
        bit err = 0;
        for (int j = 0; j < MAX_SB; j++) begin
          d[j*8 +: 8] = mem.rd(base + j);
        end
        for (int k = 0; k < (1 << b.size); k++) if (mem.is_err((a & ~ADDR_W'((1 << b.size) - 1)) + k)) err = 1;
        while (fab_chance(r_gap_pct)) @(posedge vif.clk);
        #1ns vif.rvalid = 1; vif.rid = b.id; vif.rdata = d; vif.rresp = err ? 2'b10 : 2'b00; vif.rlast = (i == b.len);
        do @(posedge vif.clk); while (!vif.rready && !vif.rst);
        #1ns vif.rvalid = 0; vif.rlast = 0;
      end
    end
  endtask

  task b_channel();
    forever begin
      br_t r;
      @(posedge vif.clk);
      if (bq.size() == 0 || vif.rst) continue;
      r = bq.pop_front();
      repeat ($urandom_range(0, b_delay_max)) @(posedge vif.clk);
      #1ns vif.bvalid = 1; vif.bid = r.id; vif.bresp = r.resp;
      do @(posedge vif.clk); while (!vif.bready && !vif.rst);
      #1ns vif.bvalid = 0;
    end
  endtask
endclass

// --------------------------------------------------------------- monitor
// Passive: rebuilds complete transactions from handshakes. W beats belong to
// the oldest AW whose data is incomplete (AXI4 has no WID); B and R are
// matched to the oldest outstanding transaction with the same ID.
class fab_monitor extends uvm_monitor;
  `uvm_component_utils(fab_monitor)
  virtual fab_axi_if vif;
  bit  is_mgr;
  int  port;
  uvm_analysis_port #(fab_txn) ap;        // completed transactions
  uvm_analysis_port #(fab_txn) req_ap;    // requests as accepted (AW/AR)
  int unsigned n_done;
  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
    req_ap = new("req_ap", this);
  endfunction
  function void build_phase(uvm_phase phase);
    fab_cfg cfg;
    if (!uvm_config_db#(fab_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("FAB_CFG", "no fab_cfg")
    if (is_mgr) vif = cfg.m_vif[port]; else vif = cfg.s_vif[port];
  endfunction

  task run_phase(uvm_phase phase);
    fab_txn wdata_q[$], wresp_q[$], rd_q[$];
    // AXI4 allows W beats before their AW (A3.3.1); hold them until it arrives.
    logic [MAX_DW-1:0] early_d[$];
    logic [MAX_SB-1:0] early_s[$];
    bit                early_l[$];
    forever begin
      @(vif.mon_cb);
      if (vif.mon_cb.rst) begin
        wdata_q.delete(); wresp_q.delete(); rd_q.delete(); early_d.delete(); early_s.delete(); early_l.delete();
        continue;
      end
      if (uvm_report_enabled(UVM_DEBUG, UVM_INFO, "FAB_HS")) begin
        string h = "";
        if (vif.mon_cb.awvalid && vif.mon_cb.awready) h = {h, $sformatf(" AW(id=%0h a=%010h len=%0d sz=%0d b=%0d)", vif.mon_cb.awid, vif.mon_cb.awaddr, vif.mon_cb.awlen, vif.mon_cb.awsize, vif.mon_cb.awburst)};
        if (vif.mon_cb.wvalid && vif.mon_cb.wready) h = {h, $sformatf(" W(last=%0b strb=%0h)", vif.mon_cb.wlast, vif.mon_cb.wstrb)};
        if (vif.mon_cb.bvalid && vif.mon_cb.bready) h = {h, $sformatf(" B(id=%0h r=%0d)", vif.mon_cb.bid, vif.mon_cb.bresp)};
        if (vif.mon_cb.arvalid && vif.mon_cb.arready) h = {h, $sformatf(" AR(id=%0h a=%010h len=%0d sz=%0d b=%0d)", vif.mon_cb.arid, vif.mon_cb.araddr, vif.mon_cb.arlen, vif.mon_cb.arsize, vif.mon_cb.arburst)};
        if (vif.mon_cb.rvalid && vif.mon_cb.rready) h = {h, $sformatf(" R(id=%0h r=%0d last=%0b d=%0h)", vif.mon_cb.rid, vif.mon_cb.rresp, vif.mon_cb.rlast, vif.mon_cb.rdata)};
        if (h != "") `uvm_info("FAB_HS", $sformatf("%s[%0d]%s", is_mgr ? "M" : "S", port, h), UVM_DEBUG)
      end
      if (vif.mon_cb.awvalid && vif.mon_cb.awready) begin
        fab_txn t = fab_txn::type_id::create("aw");
        t.port_is_mgr = is_mgr; t.port = port; t.is_write = 1; t.id = vif.mon_cb.awid;
        t.addr = vif.mon_cb.awaddr; t.len = vif.mon_cb.awlen; t.size = vif.mon_cb.awsize;
        t.burst = vif.mon_cb.awburst; t.cache = vif.mon_cb.awcache;
        wdata_q.push_back(t);
        req_ap.write(t);
      end
      if (vif.mon_cb.wvalid && vif.mon_cb.wready) begin
        early_d.push_back(vif.mon_cb.wdata); early_s.push_back(vif.mon_cb.wstrb); early_l.push_back(vif.mon_cb.wlast);
      end
      // Attach buffered W beats, in order, to the oldest write still missing data.
      while (early_d.size() && wdata_q.size()) begin
        fab_txn t = wdata_q[0];
        t.data.push_back(early_d.pop_front()); t.strb.push_back(early_s.pop_front());
        if (early_l.pop_front() != (t.data.size() == int'(t.len) + 1)) t.last_ok = 0;
        if (t.data.size() == int'(t.len) + 1) begin
          void'(wdata_q.pop_front());
          if (t.b_early >= 0) begin n_done++; ap.write(t); end   // B already seen
          else wresp_q.push_back(t);
        end
      end
      if (vif.mon_cb.bvalid && vif.mon_cb.bready) begin
        int k = -1;
        foreach (wresp_q[i]) if (wresp_q[i].id == vif.mon_cb.bid) begin k = i; break; end
        if (k < 0) begin
          // AXI4 A3.3.1: B only after the last W beat. Attribute an early B to
          // the oldest incomplete write with that ID; the scoreboard reports it.
          foreach (wdata_q[i]) if (wdata_q[i].id == vif.mon_cb.bid && wdata_q[i].b_early < 0) begin k = i; break; end
          if (k < 0) `uvm_error("FAB_MON", $sformatf("%s[%0d]: B id=%0h with no outstanding write", is_mgr ? "M" : "S", port, vif.mon_cb.bid))
          else begin
            wdata_q[k].b_early = wdata_q[k].data.size();
            wdata_q[k].resp.push_back(vif.mon_cb.bresp);
          end
        end else begin
          fab_txn t = wresp_q[k];
          wresp_q.delete(k);
          t.resp.push_back(vif.mon_cb.bresp);
          n_done++;
          ap.write(t);
        end
      end
      if (vif.mon_cb.arvalid && vif.mon_cb.arready) begin
        fab_txn t = fab_txn::type_id::create("ar");
        t.port_is_mgr = is_mgr; t.port = port; t.is_write = 0; t.id = vif.mon_cb.arid;
        t.addr = vif.mon_cb.araddr; t.len = vif.mon_cb.arlen; t.size = vif.mon_cb.arsize;
        t.burst = vif.mon_cb.arburst; t.cache = vif.mon_cb.arcache;
        rd_q.push_back(t);
        req_ap.write(t);
      end
      if (vif.mon_cb.rvalid && vif.mon_cb.rready) begin
        int k = -1;
        foreach (rd_q[i]) if (rd_q[i].id == vif.mon_cb.rid) begin k = i; break; end
        if (k < 0) `uvm_error("FAB_MON", $sformatf("%s[%0d]: R id=%0h with no outstanding read", is_mgr ? "M" : "S", port, vif.mon_cb.rid))
        else begin
          fab_txn t = rd_q[k];
          t.data.push_back(vif.mon_cb.rdata); t.resp.push_back(vif.mon_cb.rresp);
          if (vif.mon_cb.rlast != (t.data.size() == int'(t.len) + 1)) t.last_ok = 0;
          if (vif.mon_cb.rlast || t.data.size() == int'(t.len) + 1) begin
            rd_q.delete(k);
            n_done++;
            ap.write(t);
          end
        end
      end
    end
  endtask
endclass
