// Agents: initiator driver (subordinate ports), memory responder (manager
// ports), and one passive monitor class used on both sides.
//
// Timing convention for every agent: handshakes are recognized from the
// #1step samples of mon_cb at a rising edge; outputs change 1 ns after it.
// Reset (MAS §5.4, AXI A3.1.2): every agent drops its VALID outputs as soon as
// rst rises (the control interface raises it on a falling edge) and discards
// everything not yet handshaken.

// --------------------------------------------------------------- initiator
// Per channel one state machine, advanced once per cycle:
//   AW: requests in order, optional delay before each, back to back otherwise
//       (an AW may run ahead of earlier writes' data);
//   W:  bursts in AW order, optional gaps; a burst marked w_first may start
//       before its AW handshake (AXI4 A3.3.1 allows it);
//   AR: requests in order;
//   B/R ready: random per cycle; with ready_after_valid, only in a cycle
//   whose VALID was already high at the previous edge (see below).
//
// ready_after_valid (MAS §8.1, AXI A3.2.1 "a source must not wait for READY
// before asserting VALID"): the READY this agent drives rises only in a cycle
// that follows an edge where the fabric's VALID was sampled high and not
// taken, so READY is never high before VALID. A fabric whose VALID waited for
// READY would then never present it and stall, which the liveness assertions
// (a_b_live, a_r_live, a_bready_live, a_rready_live, a_w_live, a_*_accept)
// and the sequences' completion timeout report.
class fab_init_driver extends uvm_driver #(fab_txn);
  `uvm_component_utils(fab_init_driver)
  virtual fab_axi_if vif;
  int          port;
  int unsigned ready_pct = 80;
  bit          ready_after_valid = 0;
  int unsigned epoch;                 // incremented at every reset
  int unsigned n_discarded;           // items discarded by a reset before their handshake
  fab_txn      awq[$], wq[$], arq[$];
  fab_txn      aw_cur, w_cur, ar_cur;
  int unsigned aw_wait, ar_wait, w_beat;
  bit          w_gap;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    fab_cfg cfg;
    if (!uvm_config_db#(fab_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("FAB_CFG", "no fab_cfg")
    vif = cfg.s_vif[port];
  endfunction

  function void idle();
    vif.awvalid = 0; vif.wvalid = 0; vif.arvalid = 0; vif.wlast = 0;
  endfunction
  task reset_watch();
    forever begin
      @(posedge vif.rst);
      idle();
      epoch++;
      n_discarded += awq.size() + arq.size();
      awq.delete(); wq.delete(); arq.delete();
      aw_cur = null; w_cur = null; ar_cur = null; w_beat = 0;
      aw_wait = 0; ar_wait = 0; w_gap = 0;   // no request delay carried across the reset
    end
  endtask

  task aw_channel();
    forever begin
      @(vif.mon_cb);
      if (vif.rst) continue;
      if (aw_cur != null && vif.mon_cb.awvalid && vif.mon_cb.awready) begin
        aw_cur.drv_aw_done = 1;
        if (awq.size() && awq[0] == aw_cur) void'(awq.pop_front());
        aw_cur = null;
      end
      if (aw_cur == null && awq.size()) begin
        if (aw_wait < awq[0].aw_delay) aw_wait++;
        else begin aw_cur = awq[0]; aw_wait = 0; end
      end
      #1ns;
      if (vif.rst) continue;
      if (aw_cur != null) begin
        vif.awid = aw_cur.id; vif.awaddr = aw_cur.addr; vif.awlen = aw_cur.len; vif.awsize = aw_cur.size;
        vif.awburst = aw_cur.burst; vif.awlock = aw_cur.lock; vif.awcache = aw_cur.cache;
        vif.awprot = aw_cur.prot; vif.awqos = aw_cur.qos;
      end
      vif.awvalid = (aw_cur != null);
    end
  endtask

  task w_channel();
    forever begin
      bit holding;
      @(vif.mon_cb);
      if (vif.rst) continue;
      // A presented beat not yet accepted stays on the bus unchanged (A3.2.1).
      holding = vif.wvalid && !(vif.mon_cb.wvalid && vif.mon_cb.wready);
      if (w_cur != null && vif.mon_cb.wvalid && vif.mon_cb.wready) begin
        w_beat++;
        if (w_beat == w_cur.data.size()) begin
          if (wq.size() && wq[0] == w_cur) void'(wq.pop_front());
          w_cur = null; w_beat = 0;
        end
      end
      // W starts with its AW (AWVALID driven), after the AW handshake, or
      // before the AW for w_first bursts (A3.3.1: no W-to-AW dependency).
      if (w_cur == null && wq.size() && (wq[0].w_first || wq[0].drv_aw_done || aw_cur == wq[0])) w_cur = wq[0];
      // A gap is decided only between beats (never while a beat waits for READY).
      w_gap = !holding && (w_cur != null) && fab_chance(w_cur.w_gap_pct);
      #1ns;
      if (vif.rst) continue;
      if (w_cur != null && !w_gap) begin
        vif.wdata = w_cur.data[w_beat]; vif.wstrb = w_cur.strb[w_beat];
        vif.wlast = (w_beat == w_cur.data.size() - 1);
        vif.wvalid = 1;
      end else begin
        vif.wvalid = 0; vif.wlast = 0;
      end
    end
  endtask

  task ar_channel();
    forever begin
      @(vif.mon_cb);
      if (vif.rst) continue;
      if (ar_cur != null && vif.mon_cb.arvalid && vif.mon_cb.arready) begin
        if (arq.size() && arq[0] == ar_cur) void'(arq.pop_front());
        ar_cur = null;
      end
      if (ar_cur == null && arq.size()) begin
        if (ar_wait < arq[0].aw_delay) ar_wait++;
        else begin ar_cur = arq[0]; ar_wait = 0; end
      end
      #1ns;
      if (vif.rst) continue;
      if (ar_cur != null) begin
        vif.arid = ar_cur.id; vif.araddr = ar_cur.addr; vif.arlen = ar_cur.len; vif.arsize = ar_cur.size;
        vif.arburst = ar_cur.burst; vif.arlock = ar_cur.lock; vif.arcache = ar_cur.cache;
        vif.arprot = ar_cur.prot; vif.arqos = ar_cur.qos;
      end
      vif.arvalid = (ar_cur != null);
    end
  endtask

  task run_phase(uvm_phase phase);
    idle();
    vif.bready = 0; vif.rready = 0;
    fork
      reset_watch();
      aw_channel();
      w_channel();
      ar_channel();
      forever begin   // response back-pressure
        @(vif.mon_cb);
        #1ns;
        vif.bready = fab_chance(ready_pct) && (!ready_after_valid || (vif.mon_cb.bvalid && !vif.mon_cb.bready));
        vif.rready = fab_chance(ready_pct) && (!ready_after_valid || (vif.mon_cb.rvalid && !vif.mon_cb.rready));
      end
    join_none
    forever begin
      fab_txn t;
      seq_item_port.get_next_item(t);
      t.epoch = epoch;
      t.drv_aw_done = 0;
      if (vif.rst) n_discarded++;
      else if (t.is_write) begin awq.push_back(t); wq.push_back(t); end
      else arq.push_back(t);
      seq_item_port.item_done();
    end
  endtask
endclass

// --------------------------------------------------------------- memory
// Shared byte memory behind all three manager ports (the windows are
// disjoint). Unwritten bytes read as a function of their address. Regions
// [lo, hi) answer with a fixed error response (SLVERR or DECERR from the
// target); such beats neither write nor read memory.
class fab_mem extends uvm_object;
  `uvm_object_utils(fab_mem)
  logic [7:0] m [logic [ADDR_W-1:0]];
  logic [ADDR_W-1:0] err_lo[$], err_hi[$];
  logic [1:0]        err_resp[$];
  function new(string name = "fab_mem");
    super.new(name);
  endfunction
  // Unwritten bytes: a multiplicative hash of the full 40-bit address, so
  // nearby addresses and addresses differing only in bits 39:32 differ.
  static function logic [7:0] init_val(logic [ADDR_W-1:0] a);
    logic [63:0] h = 64'(a) * 64'h9E37_79B9_7F4A_7C15;
    return h[63:56] ^ h[39:32] ^ 8'hA5;
  endfunction
  function logic [7:0] rd(logic [ADDR_W-1:0] a);
    if (m.exists(a)) return m[a];
    return init_val(a);
  endfunction
  function void add_err(logic [ADDR_W-1:0] lo, logic [ADDR_W-1:0] hi, logic [1:0] resp);
    err_lo.push_back(lo); err_hi.push_back(hi); err_resp.push_back(resp);
  endfunction
  // Response of the target for an access of 2^size bytes at a.
  function logic [1:0] region_resp(logic [ADDR_W-1:0] a, int size);
    logic [ADDR_W-1:0] lo = a & ~ADDR_W'((1 << size) - 1);
    foreach (err_lo[i]) if (lo < err_hi[i] && lo + ADDR_W'(1 << size) > err_lo[i]) return err_resp[i];
    return 2'b00;
  endfunction
endclass

// Worst response of a write burst (AXI A3.4.4 gives one BRESP per burst).
function automatic logic [1:0] fab_worse(logic [1:0] a, logic [1:0] b);
  return (a == 2'b11 || b == 2'b11) ? 2'b11 : (a == 2'b10 || b == 2'b10) ? 2'b10 : (a == 2'b01 || b == 2'b01) ? 2'b01 : 2'b00;
endfunction

class fab_rsp_req;
  logic [M_ID_W-1:0] id;
  logic [ADDR_W-1:0] addr;
  int                len, size;
  logic [1:0]        burst;
  bit                lock;
  int                beat;
  logic [1:0]        resp;
  bit                excl_ok;     // exclusive write: reservation matched
  longint unsigned   ready_at;    // B: earliest cycle to respond
endclass

// Reactive AXI4 target on one manager port. Knobs: READY probabilities, R
// gaps, B delay, reordering of responses across IDs (per-ID order kept, AXI
// A6.2), interleaving of R beats of different IDs, WREADY before AW.
// Exclusive access (AXI A7.2): an exclusive read records a reservation for its
// ID, address, length and size and answers EXOKAY; an exclusive write with a
// matching reservation when it is performed (its first data beat, after
// every earlier write) answers EXOKAY and writes; otherwise OKAY without a
// write. A normal write overlapping a reservation clears it.
class fab_mem_responder extends uvm_component;
  `uvm_component_utils(fab_mem_responder)
  virtual fab_axi_if vif;
  int          port;
  fab_mem      mem;
  int unsigned ready_pct = 80, r_gap_pct = 15, b_delay_max = 3;
  bit          ready_after_valid = 0;   // AWREADY/WREADY/ARREADY only after VALID (see fab_init_driver)
  int unsigned reorder_pct = 30, interleave_pct = 20;
  int unsigned beat_err_pct = 0;     // per-beat random SLVERR/DECERR on non-exclusive accesses
  bit          early_w = 1;
  fab_rsp_req  wq[$], rq[$], bq[$];
  fab_rsp_req  r_cur, b_cur;
  logic [MAX_DW-1:0] wb_d[$];
  logic [MAX_SB-1:0] wb_s[$];
  longint unsigned cyc;
  // Exclusive monitor: one reservation per ID.
  fab_rsp_req  rsv [logic [M_ID_W-1:0]];
  int unsigned n_reordered, n_interleaved, n_exokay;
  int          reo_force, ilv_force;
  bit          waive4;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    fab_cfg cfg;
    if (!uvm_config_db#(fab_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("FAB_CFG", "no fab_cfg")
    vif = cfg.m_vif[port];
    // Debug overrides of the test's settings (+fab_reorder_pct=N, +fab_interleave_pct=N).
    if (!$value$plusargs("fab_reorder_pct=%d", reo_force)) reo_force = -1;
    if (!$value$plusargs("fab_interleave_pct=%d", ilv_force)) ilv_force = -1;
    waive4 = fab_waived(4);
  endfunction

  function void clear();
    wq.delete(); rq.delete(); bq.delete(); wb_d.delete(); wb_s.delete(); rsv.delete();
    r_cur = null; b_cur = null;
  endfunction
  task reset_watch();
    forever begin
      @(posedge vif.rst);
      vif.bvalid = 0; vif.rvalid = 0; vif.rlast = 0;
      vif.awready = 0; vif.wready = 0; vif.arready = 0;
      clear();
    end
  endtask

  function fab_rsp_req capture(bit wr);
    fab_rsp_req q = new();
    if (wr) begin
      q.id = vif.mon_cb.awid; q.addr = vif.mon_cb.awaddr; q.len = vif.mon_cb.awlen;
      q.size = vif.mon_cb.awsize; q.burst = vif.mon_cb.awburst; q.lock = vif.mon_cb.awlock;
    end else begin
      q.id = vif.mon_cb.arid; q.addr = vif.mon_cb.araddr; q.len = vif.mon_cb.arlen;
      q.size = vif.mon_cb.arsize; q.burst = vif.mon_cb.arburst; q.lock = vif.mon_cb.arlock;
    end
    q.resp = 2'b00;
    return q;
  endfunction
  function bit same_shape(fab_rsp_req a, fab_rsp_req b);
    return a.addr == b.addr && a.len == b.len && a.size == b.size && a.burst == b.burst;
  endfunction
  // Bytes a request may touch, as [lo, hi).
  function void span(fab_rsp_req q, output logic [ADDR_W-1:0] lo, output logic [ADDR_W-1:0] hi);
    lo = '1; hi = '0;
    for (int i = 0; i <= q.len; i++) begin
      logic [ADDR_W-1:0] a = fab_burst::beat_addr(q.addr, q.size, q.len, q.burst, i) & ~ADDR_W'((1 << q.size) - 1);
      if (a < lo) lo = a;
      if (a + ADDR_W'(1 << q.size) > hi) hi = a + ADDR_W'(1 << q.size);
    end
  endfunction

  task accept();
    forever begin
      @(vif.mon_cb);
      cyc++;
      if (vif.rst) continue;
      if (vif.mon_cb.awvalid && vif.mon_cb.awready) begin
        wq.push_back(capture(1));
      end
      if (vif.mon_cb.arvalid && vif.mon_cb.arready) rq.push_back(capture(0));
      #1ns;
      if (vif.rst) continue;
      // ready_after_valid: READY only after the fabric's VALID (see fab_init_driver).
      vif.awready = fab_chance(ready_pct) && (!ready_after_valid || (vif.mon_cb.awvalid && !vif.mon_cb.awready));
      vif.arready = fab_chance(ready_pct) && (!ready_after_valid || (vif.mon_cb.arvalid && !vif.mon_cb.arready));
    end
  endtask

  // Apply buffered W beats, in order, to the oldest write still missing data.
  function void apply_w();
    while (wb_d.size() && wq.size()) begin
      fab_rsp_req q = wq[0];
      logic [MAX_DW-1:0] d = wb_d.pop_front();
      logic [MAX_SB-1:0] s = wb_s.pop_front();
      logic [ADDR_W-1:0] a = fab_burst::beat_addr(q.addr, q.size, q.len, q.burst, q.beat);
      logic [ADDR_W-1:0] base = a & ~ADDR_W'(MAX_SB - 1);
      logic [1:0] r = mem.region_resp(a, q.size);
      // An exclusive write passes or fails when the target performs it, i.e.
      // at its first data beat: writes are performed in AW order, so every
      // earlier write (which may have cleared the reservation) is done.
      if (q.beat == 0 && q.lock) q.excl_ok = rsv.exists(q.id) && same_shape(rsv[q.id], q);
      if (r == 2'b00 && !q.lock && fab_chance(beat_err_pct)) r = fab_chance(50) ? 2'b10 : 2'b11;   // not written
      q.resp = fab_worse(q.resp, r);
      if (r == 2'b00 && (!q.lock || q.excl_ok))
        for (int j = 0; j < MAX_SB; j++) if (s[j]) mem.m[base + j] = d[j*8 +: 8];
      q.beat++;
      if (q.beat == q.len + 1) begin
        logic [ADDR_W-1:0] lo, hi;
        void'(wq.pop_front());
        if (q.lock) begin
          if (q.resp == 2'b00 && q.excl_ok) begin q.resp = 2'b01; n_exokay++; end
          rsv.delete(q.id);
        end else begin
          // A normal write to reserved bytes clears the reservation.
          span(q, lo, hi);
          foreach (rsv[k]) begin
            logic [ADDR_W-1:0] rl, rh;
            span(rsv[k], rl, rh);
            if (lo < rh && hi > rl) rsv.delete(k);
          end
        end
        q.ready_at = cyc + longint'($urandom_range(0, b_delay_max));
        bq.push_back(q);
      end
    end
  endfunction

  task w_channel();
    forever begin
      @(vif.mon_cb);
      if (vif.rst) continue;
      if (vif.mon_cb.wvalid && vif.mon_cb.wready) begin
        wb_d.push_back(vif.mon_cb.wdata); wb_s.push_back(vif.mon_cb.wstrb);
      end
      apply_w();
      #1ns;
      if (vif.rst) continue;
      vif.wready = (wq.size() != 0 || (early_w && wb_d.size() < 256)) && fab_chance(ready_pct) &&
                   (!ready_after_valid || (vif.mon_cb.wvalid && !vif.mon_cb.wready));
    end
  endtask

  // Candidates: the oldest entry of each ID (per-ID order, AXI A6.2).
  // Oldest request of each ID (same-ID order kept); with probability
  // reorder_pct a random one of them. src >= 0: only IDs of that source port.
  function int pick(ref fab_rsp_req q[$], input bit need_ready, input int src = -1);
    int heads[$];
    foreach (q[i]) begin
      bit older = 0;
      for (int k = 0; k < i; k++) if (q[k].id == q[i].id) begin older = 1; break; end
      if (src >= 0 && int'(q[i].id[S_ID_W +: 3]) != src) continue;
      if (!older && (!need_ready || q[i].ready_at <= cyc)) heads.push_back(i);
    end
    if (heads.size() == 0) return -1;
    if (heads.size() > 1 && fab_chance(reo_force >= 0 ? reo_force : reorder_pct)) begin
      int k = heads[$urandom_range(0, heads.size() - 1)];
      if (k != heads[0]) n_reordered++;
      return k;
    end
    return heads[0];
  endfunction

  task b_channel();
    forever begin
      @(vif.mon_cb);
      if (vif.rst) continue;
      if (b_cur != null && vif.mon_cb.bvalid && vif.mon_cb.bready) b_cur = null;
      if (b_cur == null) begin
        int k = pick(bq, 1);
        if (k >= 0) begin b_cur = bq[k]; bq.delete(k); end
      end
      #1ns;
      if (vif.rst) continue;
      if (b_cur != null) begin vif.bid = b_cur.id; vif.bresp = b_cur.resp; end
      vif.bvalid = (b_cur != null);
    end
  endtask

  function void present_r();
    logic [ADDR_W-1:0] a = fab_burst::beat_addr(r_cur.addr, r_cur.size, r_cur.len, r_cur.burst, r_cur.beat);
    logic [ADDR_W-1:0] base = a & ~ADDR_W'(MAX_SB - 1);
    logic [1:0] r = mem.region_resp(a, r_cur.size);
    logic [MAX_DW-1:0] d;
    // Per-beat target error (beat_err_pct): a burst can mix OKAY and error
    // beats (AXI A3.4.4 allows a different RRESP on every beat).
    if (r == 2'b00 && !r_cur.lock && fab_chance(beat_err_pct)) r = fab_chance(50) ? 2'b10 : 2'b11;
    for (int j = 0; j < MAX_SB; j++) d[j*8 +: 8] = (r == 2'b00) ? mem.rd(base + j) : 8'h00;
    if (r == 2'b00 && r_cur.lock) r = 2'b01;
    vif.rid = r_cur.id; vif.rdata = d; vif.rresp = r; vif.rlast = (r_cur.beat == r_cur.len);
  endfunction

  task r_channel();
    bit presenting = 0, fresh = 0;
    forever begin
      @(vif.mon_cb);
      if (vif.rst) begin presenting = 0; continue; end
      if (presenting && vif.mon_cb.rvalid && vif.mon_cb.rready) begin
        presenting = 0;
        if (r_cur.beat == 0 && r_cur.lock) rsv[r_cur.id] = r_cur;   // reservation at the first beat
        r_cur.beat++;
        if (r_cur.beat > r_cur.len) begin
          foreach (rq[i]) if (rq[i] == r_cur) begin rq.delete(i); break; end
          r_cur = null;
        end else if (fab_chance(ilv_force >= 0 ? ilv_force : interleave_pct)) begin
          // Another ID may continue next (interleaving, AXI A5.3.5 / A6).
          // With the FAB-BUG-004 waiver only IDs of the same source port.
          fab_rsp_req prev = r_cur;
          int k = pick(rq, 0, waive4 ? int'(prev.id[S_ID_W +: 3]) : -1);
          if (k >= 0 && rq[k] != prev) begin r_cur = rq[k]; n_interleaved++; end
        end
      end
      fresh = 0;
      if (!presenting) begin
        if (r_cur == null) begin
          int k = pick(rq, 0);
          if (k >= 0) r_cur = rq[k];
        end
        if (r_cur != null && !fab_chance(r_gap_pct)) begin presenting = 1; fresh = 1; end
      end
      #1ns;
      if (vif.rst) begin presenting = 0; continue; end
      // The beat's payload is computed once, when it is first presented, and
      // held unchanged until RREADY (A3.2.1), even if memory changes meanwhile.
      if (presenting && fresh) present_r();
      vif.rvalid = presenting;
      if (!presenting) vif.rlast = 0;
    end
  endtask

  task run_phase(uvm_phase phase);
    vif.awready = 0; vif.wready = 0; vif.arready = 0; vif.bvalid = 0; vif.rvalid = 0; vif.rlast = 0;
    fork
      reset_watch();
      accept();
      w_channel();
      r_channel();
      b_channel();
    join
  endtask
endclass

// --------------------------------------------------------------- monitor
// Passive: rebuilds complete transactions from handshakes. W beats belong to
// the oldest AW whose data is incomplete (AXI4 has no WID; W may lead its AW,
// A3.3.1); B and R are matched to the oldest outstanding transaction with
// the same ID. A reset drops every outstanding transaction (reported on
// drop_ap); a response after it, for a transaction issued before it, has no
// match and is an error (MAS §12.3 "no orphaned responses").
class fab_monitor extends uvm_monitor;
  `uvm_component_utils(fab_monitor)
  virtual fab_axi_if vif;
  bit  is_mgr;
  int  port;
  uvm_analysis_port #(fab_txn) ap;        // completed transactions
  uvm_analysis_port #(fab_txn) req_ap;    // requests as accepted (AW/AR)
  uvm_analysis_port #(fab_txn) drop_ap;   // outstanding transactions dropped by a reset
  int unsigned n_done, n_dropped, n_resets;
  longint unsigned cyc;
  fab_txn wdata_q[$], wresp_q[$], rd_q[$];
  logic [MAX_DW-1:0] early_d[$];
  logic [MAX_SB-1:0] early_s[$];
  bit                early_l[$];
  longint unsigned   early_c[$];          // cycle of each early W beat
  int unsigned       early_stall;         // W stall cycles before the AW of that data was seen
  fab_txn            r_open;              // read whose burst has started and not ended
  int unsigned       aw_wait, ar_wait;
  longint unsigned   last_aw_cyc, last_ar_cyc;  // previous request handshakes (timing coverage)
  bit                have_aw, have_ar;
  logic [1:0]        prev_aw_burst, prev_ar_burst;
  int unsigned       aw_outst0, ar_outst0;   // outstanding when the waiting VALID rose

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
    req_ap = new("req_ap", this);
    drop_ap = new("drop_ap", this);
  endfunction
  function void build_phase(uvm_phase phase);
    fab_cfg cfg;
    if (!uvm_config_db#(fab_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("FAB_CFG", "no fab_cfg")
    if (is_mgr) vif = cfg.m_vif[port]; else vif = cfg.s_vif[port];
  endfunction
  function string side();
    return $sformatf("%s[%0d]", is_mgr ? "M" : "S", port);
  endfunction
  function int unsigned outstanding();
    return wdata_q.size() + wresp_q.size() + rd_q.size();
  endfunction
  function int unsigned out_rd();
    return rd_q.size();
  endfunction
  function int unsigned out_wr();
    return wdata_q.size() + wresp_q.size();
  endfunction

  function fab_txn capture(bit wr);
    fab_txn t = fab_txn::type_id::create(wr ? "aw" : "ar");
    t.port_is_mgr = is_mgr; t.port = port; t.is_write = wr; t.t_req = cyc;
    if (wr) begin
      t.id = vif.mon_cb.awid; t.addr = vif.mon_cb.awaddr; t.len = vif.mon_cb.awlen; t.size = vif.mon_cb.awsize;
      t.burst = vif.mon_cb.awburst; t.lock = vif.mon_cb.awlock; t.cache = vif.mon_cb.awcache;
      t.prot = vif.mon_cb.awprot; t.qos = vif.mon_cb.awqos; t.req_wait = aw_wait;
      t.outst_at_req = wdata_q.size() + wresp_q.size();
      t.outst_at_valid = (aw_wait == 0) ? t.outst_at_req : aw_outst0;
      foreach (wdata_q[i]) if (wdata_q[i].id == t.id) begin
        t.same_id_at_req++;
        if (win_of(wdata_q[i].addr) != win_of(t.addr)) t.same_id_other_win++;
      end
      foreach (wresp_q[i]) if (wresp_q[i].id == t.id) begin
        t.same_id_at_req++;
        if (win_of(wresp_q[i].addr) != win_of(t.addr)) t.same_id_other_win++;
      end
      t.other_outst = rd_q.size();
      t.has_prev = have_aw; t.prev_burst = prev_aw_burst;
      t.req_gap = have_aw ? int'(cyc - last_aw_cyc) : 0;
      have_aw = 1; last_aw_cyc = cyc; prev_aw_burst = t.burst;
    end else begin
      t.id = vif.mon_cb.arid; t.addr = vif.mon_cb.araddr; t.len = vif.mon_cb.arlen; t.size = vif.mon_cb.arsize;
      t.burst = vif.mon_cb.arburst; t.lock = vif.mon_cb.arlock; t.cache = vif.mon_cb.arcache;
      t.prot = vif.mon_cb.arprot; t.qos = vif.mon_cb.arqos; t.req_wait = ar_wait;
      t.outst_at_req = rd_q.size();
      t.outst_at_valid = (ar_wait == 0) ? t.outst_at_req : ar_outst0;
      foreach (rd_q[i]) if (rd_q[i].id == t.id) begin
        t.same_id_at_req++;
        if (win_of(rd_q[i].addr) != win_of(t.addr)) t.same_id_other_win++;
      end
      t.other_outst = wdata_q.size() + wresp_q.size();
      t.has_prev = have_ar; t.prev_burst = prev_ar_burst;
      t.req_gap = have_ar ? int'(cyc - last_ar_cyc) : 0;
      have_ar = 1; last_ar_cyc = cyc; prev_ar_burst = t.burst;
    end
    return t;
  endfunction

  function void complete(fab_txn t, ref fab_txn older_a[$], ref fab_txn older_b[$]);
    t.t_done = cyc;
    foreach (older_a[i]) if (older_a[i] != t && older_a[i].t_req < t.t_req) t.ooo = 1;
    foreach (older_b[i]) if (older_b[i] != t && older_b[i].t_req < t.t_req) t.ooo = 1;
    t.done = 1;
    n_done++;
    ap.write(t);
  endfunction

  function void drop_all();
    fab_txn all[$];
    all = {wdata_q, wresp_q, rd_q};
    foreach (all[i]) begin all[i].dropped = 1; all[i].t_done = cyc; n_dropped++; drop_ap.write(all[i]); end
    wdata_q.delete(); wresp_q.delete(); rd_q.delete();
    early_d.delete(); early_s.delete(); early_l.delete(); early_c.delete(); early_stall = 0;
    r_open = null; aw_wait = 0; ar_wait = 0; have_aw = 0; have_ar = 0;
  endfunction

  task run_phase(uvm_phase phase);
    fab_txn none[$];
    bit in_rst = 0;
    forever begin
      @(vif.mon_cb);
      cyc++;
      if (vif.mon_cb.rst) begin
        if (!in_rst) begin n_resets++; drop_all(); end
        in_rst = 1;
        continue;
      end
      in_rst = 0;
      if (uvm_report_enabled(UVM_DEBUG, UVM_INFO, "FAB_HS")) begin
        string h = "";
        if (vif.mon_cb.awvalid && vif.mon_cb.awready) h = {h, $sformatf(" AW(id=%0h a=%010h len=%0d sz=%0d b=%0d)", vif.mon_cb.awid, vif.mon_cb.awaddr, vif.mon_cb.awlen, vif.mon_cb.awsize, vif.mon_cb.awburst)};
        if (vif.mon_cb.wvalid && vif.mon_cb.wready) h = {h, $sformatf(" W(last=%0b strb=%0h)", vif.mon_cb.wlast, vif.mon_cb.wstrb)};
        if (vif.mon_cb.bvalid && vif.mon_cb.bready) h = {h, $sformatf(" B(id=%0h r=%0d)", vif.mon_cb.bid, vif.mon_cb.bresp)};
        if (vif.mon_cb.arvalid && vif.mon_cb.arready) h = {h, $sformatf(" AR(id=%0h a=%010h len=%0d sz=%0d b=%0d)", vif.mon_cb.arid, vif.mon_cb.araddr, vif.mon_cb.arlen, vif.mon_cb.arsize, vif.mon_cb.arburst)};
        if (vif.mon_cb.rvalid && vif.mon_cb.rready) h = {h, $sformatf(" R(id=%0h r=%0d last=%0b)", vif.mon_cb.rid, vif.mon_cb.rresp, vif.mon_cb.rlast)};
        if (h != "") `uvm_info("FAB_HS", {side(), h}, UVM_DEBUG)
      end
      // Write address.
      if (vif.mon_cb.awvalid && vif.mon_cb.awready) begin
        fab_txn t = capture(1);
        if (wdata_q.size() == 0 && early_d.size() != 0) t.w_before_aw = 1;
        if (wdata_q.size() == 0) begin t.data_stall += early_stall; early_stall = 0; end
        wdata_q.push_back(t);
        req_ap.write(t);
        aw_wait = 0;
      end else if (vif.mon_cb.awvalid) begin
        if (aw_wait == 0) aw_outst0 = wdata_q.size() + wresp_q.size();
        aw_wait++;
      end
      // Write data, attached in order to the oldest write still missing data.
      if (vif.mon_cb.wvalid && vif.mon_cb.wready) begin
        early_d.push_back(vif.mon_cb.wdata); early_s.push_back(vif.mon_cb.wstrb); early_l.push_back(vif.mon_cb.wlast);
        early_c.push_back(cyc);
      end else if (vif.mon_cb.wvalid) begin
        if (wdata_q.size()) wdata_q[0].data_stall++; else early_stall++;
      end
      while (early_d.size() && wdata_q.size()) begin
        fab_txn t = wdata_q[0];
        longint unsigned c = early_c.pop_front();
        if (t.data.size() && c - t.last_beat_cyc > t.beat_gap_max) t.beat_gap_max = int'(c - t.last_beat_cyc);
        t.last_beat_cyc = c;
        t.data.push_back(early_d.pop_front()); t.strb.push_back(early_s.pop_front());
        if (early_l.pop_front() != (t.data.size() == t.beats())) t.last_ok = 0;
        if (t.data.size() == t.beats()) begin
          void'(wdata_q.pop_front());
          if (t.b_early >= 0) complete(t, wresp_q, wdata_q);   // B already seen
          else wresp_q.push_back(t);
        end
      end
      // Write response; a B waiting for BREADY counts against its write.
      if (vif.mon_cb.bvalid && !vif.mon_cb.bready) begin
        bit found = 0;
        foreach (wresp_q[i]) if (!found && wresp_q[i].id == vif.mon_cb.bid) begin wresp_q[i].resp_stall++; found = 1; end
        foreach (wdata_q[i]) if (!found && wdata_q[i].id == vif.mon_cb.bid) begin wdata_q[i].resp_stall++; found = 1; end
      end
      if (vif.mon_cb.bvalid && vif.mon_cb.bready) begin
        int k = -1;
        foreach (wresp_q[i]) if (wresp_q[i].id == vif.mon_cb.bid) begin k = i; break; end
        if (k < 0) begin
          // AXI4 A3.3.1: B only after the last W beat. Attribute an early B to
          // the oldest incomplete write with that ID; the scoreboard reports it.
          foreach (wdata_q[i]) if (wdata_q[i].id == vif.mon_cb.bid && wdata_q[i].b_early < 0) begin k = i; break; end
          if (k < 0) `uvm_error("FAB_MON", $sformatf("%s: B id=%0h with no outstanding write", side(), vif.mon_cb.bid))
          else begin
            wdata_q[k].b_early = wdata_q[k].data.size();
            wdata_q[k].resp.push_back(vif.mon_cb.bresp);
          end
        end else begin
          fab_txn t = wresp_q[k];
          wresp_q.delete(k);
          t.resp.push_back(vif.mon_cb.bresp);
          complete(t, wresp_q, wdata_q);
        end
      end
      // Read address.
      if (vif.mon_cb.arvalid && vif.mon_cb.arready) begin
        fab_txn t = capture(0);
        rd_q.push_back(t);
        req_ap.write(t);
        ar_wait = 0;
      end else if (vif.mon_cb.arvalid) begin
        if (ar_wait == 0) ar_outst0 = rd_q.size();
        ar_wait++;
      end
      // Read data; an R beat waiting for RREADY counts against its read.
      if (vif.mon_cb.rvalid && !vif.mon_cb.rready) begin
        bit found = 0;
        foreach (rd_q[i]) if (!found && rd_q[i].id == vif.mon_cb.rid) begin rd_q[i].data_stall++; found = 1; end
      end
      if (vif.mon_cb.rvalid && vif.mon_cb.rready) begin
        int k = -1;
        foreach (rd_q[i]) if (rd_q[i].id == vif.mon_cb.rid) begin k = i; break; end
        if (k < 0) `uvm_error("FAB_MON", $sformatf("%s: R id=%0h with no outstanding read", side(), vif.mon_cb.rid))
        else begin
          fab_txn t = rd_q[k];
          if (r_open != null && r_open != t) begin r_open.interleaved = 1; t.interleaved = 1; end
          if (t.data.size() && cyc - t.last_beat_cyc > t.beat_gap_max) t.beat_gap_max = int'(cyc - t.last_beat_cyc);
          t.last_beat_cyc = cyc;
          t.data.push_back(vif.mon_cb.rdata); t.resp.push_back(vif.mon_cb.rresp);
          if (vif.mon_cb.rlast != (t.data.size() == t.beats())) t.last_ok = 0;
          if (vif.mon_cb.rlast || t.data.size() == t.beats()) begin
            rd_q.delete(k);
            if (r_open == t) r_open = null;
            complete(t, rd_q, none);
          end else r_open = t;
        end
      end
    end
  endtask
endclass
