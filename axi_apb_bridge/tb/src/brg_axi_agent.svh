// AXI4-Lite master agent: driver (active) and monitor (passive, tap-based).
//
// Driver timing: VALID/data/READY change 1 ns after a rising edge; a handshake
// is recognized from the values present at a rising edge (VALID && READY).
// AW, W and the racing AR are driven by independent threads with independent
// delays, so they arrive in either order or together (§4.2, §8.2).
//
// Responses are collected by two background threads (B and R), each fed by a
// FIFO of expected responses. An item is done once its request channels are
// accepted; the next item's request can then be presented while the previous
// response is still pending (up to max_outstanding transactions issued), which
// exercises the bridge's single-outstanding READY gating (§2, §11).
// READY policy per transaction (brg_axi_item.ready_first):
//   0: wait for VALID, hold READY low for resp_delay cycles, then raise it;
//   1: raise READY before VALID (resp_delay cycles after the request is
//      issued) and keep it high until the handshake.
// Every wait gives up when ARESETn falls (epoch counter).

class brg_resp_req;
  int unsigned delay;
  bit          ready_first;
  int unsigned epoch;
endclass

class brg_axi_driver extends uvm_driver #(brg_axi_item);
  `uvm_component_utils(brg_axi_driver)
  virtual axi4lite_if #(.ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DATA_W)) vif;
  brg_cfg cfg;
  // Incremented on every ARESETn assertion (even between clock edges). Each
  // wait loop gives up when the epoch changes, so a reset never leaves a
  // half-issued transaction (e.g. a W beat landing on the freshly reset bridge).
  int unsigned epoch;
  mailbox #(brg_resp_req) b_fifo, r_fifo;
  int unsigned outstanding;      // responses expected and not yet taken

  function new(string name, uvm_component parent);
    super.new(name, parent);
    b_fifo = new();
    r_fifo = new();
  endfunction

  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(brg_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("BRG_CFG", "no brg_cfg")
    vif = cfg.axi_vif;
  endfunction

  function bit live(int unsigned ep);
    return vif.ARESETn && epoch == ep;
  endfunction

  task idle_outputs();
    vif.AWVALID = 0; vif.WVALID = 0; vif.ARVALID = 0; vif.BREADY = 0; vif.RREADY = 0;
    vif.AWADDR = '0; vif.WDATA = '0; vif.WSTRB = '0; vif.ARADDR = '0;
  endtask

  task automatic wait_cycles(int unsigned n);
    repeat (n) @(posedge vif.ACLK);
  endtask

  // Raise VALID (unless reset arrived meanwhile, re-checked after the 1 ns
  // offset), hold until the handshake edge or reset, then drop it.
  task automatic drive_aw(logic [ADDR_W-1:0] a, int unsigned dly, int unsigned ep);
    wait_cycles(dly);
    #1ns;
    if (!live(ep)) return;
    vif.AWVALID = 1; vif.AWADDR = a;
    do @(posedge vif.ACLK); while (!(vif.AWREADY) && live(ep));
    #1ns vif.AWVALID = 0;
  endtask
  task automatic drive_w(logic [DATA_W-1:0] d, logic [STRB_W-1:0] s, int unsigned dly, int unsigned ep);
    wait_cycles(dly);
    #1ns;
    if (!live(ep)) return;
    vif.WVALID = 1; vif.WDATA = d; vif.WSTRB = s;
    do @(posedge vif.ACLK); while (!(vif.WREADY) && live(ep));
    #1ns vif.WVALID = 0;
  endtask
  task automatic drive_ar(logic [ADDR_W-1:0] a, int unsigned dly, int unsigned ep);
    wait_cycles(dly);
    #1ns;
    if (!live(ep)) return;
    vif.ARVALID = 1; vif.ARADDR = a;
    do @(posedge vif.ACLK); while (!(vif.ARREADY) && live(ep));
    #1ns vif.ARVALID = 0;
  endtask

  // Response collectors. `is_b` selects the B or the R channel.
  task automatic collect(bit is_b);
    forever begin
      brg_resp_req q;
      if (is_b) b_fifo.get(q); else r_fifo.get(q);
      if (q.epoch == epoch) begin
        if (q.ready_first) begin
          wait_cycles(q.delay);
          #1ns;
          if (live(q.epoch)) begin
            if (is_b) vif.BREADY = 1; else vif.RREADY = 1;
            do @(posedge vif.ACLK); while (!(is_b ? vif.BVALID : vif.RVALID) && live(q.epoch));
          end
        end else begin
          do @(posedge vif.ACLK); while (!(is_b ? vif.BVALID : vif.RVALID) && live(q.epoch));
          if (live(q.epoch)) begin
            wait_cycles(q.delay);
            #1ns;
            if (live(q.epoch)) begin
              if (is_b) vif.BREADY = 1; else vif.RREADY = 1;
              do @(posedge vif.ACLK); while (!(is_b ? vif.BVALID : vif.RVALID) && live(q.epoch));
            end
          end
        end
        #1ns if (is_b) vif.BREADY = 0; else vif.RREADY = 0;
      end
      outstanding--;
    end
  endtask

  task automatic expect_resp(bit is_b, brg_axi_item t);
    brg_resp_req q = new();
    q.delay = t.resp_delay; q.ready_first = t.ready_first; q.epoch = epoch;
    outstanding++;
    if (is_b) b_fifo.put(q); else r_fifo.put(q);
  endtask

  // Wait until every issued transaction has been answered (or reset).
  task drain();
    int unsigned ep = epoch;
    while (outstanding != 0 && epoch == ep) @(posedge vif.ACLK);
  endtask

  task run_phase(uvm_phase phase);
    idle_outputs();
    fork
      forever begin @(negedge vif.ARESETn); epoch++; idle_outputs(); end
      collect(1);
      collect(0);
    join_none
    forever begin
      int unsigned ep;
      seq_item_port.get_next_item(req);
      // Issue at most max_outstanding transactions ahead of their responses.
      // After reset, VALID may rise only after a rising edge that sampled
      // ARESETn high (AXI A3.1.2), so wait for one edge past the release.
      // Both waits repeat until they pass together out of reset, so a reset
      // that falls during the throttle wait (or the edge after release) is
      // waited out before the response is expected and the request issued.
      forever begin
        if (!vif.ARESETn) begin @(posedge vif.ARESETn); @(posedge vif.ACLK); end
        while (outstanding >= cfg.max_outstanding && vif.ARESETn) @(posedge vif.ACLK);
        if (vif.ARESETn) break;
      end
      ep = epoch;
      if (req.kind == AXI_WRITE) begin
        expect_resp(1, req);
        if (req.with_read) expect_resp(0, req);
        fork
          drive_aw(req.addr, req.aw_delay, ep);
          drive_w(req.data, req.strb, req.w_delay, ep);
          if (req.with_read) drive_ar(req.race_addr, req.ar_delay, ep);
        join
      end else begin
        expect_resp(0, req);
        drive_ar(req.addr, req.ar_delay, ep);
      end
      if (epoch != ep) idle_outputs();
      seq_item_port.item_done();
    end
  endtask
endclass

// Passive monitor: rebuilds AXI transactions from handshakes seen on the tap.
// Requests are matched to responses in order per channel. Completed
// transactions are published in completion (response) order. At the end of
// the test no accepted request may be left without its response (check_phase).
class brg_axi_monitor extends uvm_monitor;
  `uvm_component_utils(brg_axi_monitor)
  virtual brg_tap_if tap;
  uvm_analysis_port #(brg_axi_item) ap;      // completed transactions
  uvm_analysis_port #(bit)          rst_ap;  // reset observed (1 per reset edge)
  longint unsigned cycle;
  brg_axi_item aw_q[$], w_q[$], wr_q[$], rd_q[$];   // accepted, not yet answered

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
    rst_ap = new("rst_ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    brg_cfg cfg;
    if (!uvm_config_db#(brg_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("BRG_CFG", "no brg_cfg")
    tap = cfg.tap;
  endfunction

  task run_phase(uvm_phase phase);
    int unsigned b_wait, r_wait, aw_stall, ar_stall;
    brg_race_e   race_kind;
    bit          in_reset, wr_during_read, wr_overlap_odd, wr_prior;
    // READY policy as seen on the bus, latched at the first cycle each
    // response is presented (b_new/r_new are re-armed after every handshake).
    bit          b_new = 1, r_new = 1, b_early, r_early;
    forever begin
      @(tap.mon_cb);
      cycle++;
      if (!tap.mon_cb.aresetn) begin
        aw_q.delete(); w_q.delete(); wr_q.delete(); rd_q.delete();
        b_wait = 0; r_wait = 0; aw_stall = 0; ar_stall = 0; race_kind = RACE_NONE; wr_during_read = 0;
        wr_overlap_odd = 0; b_new = 1; r_new = 1;
        if (!in_reset) rst_ap.write(1'b1);      // once per reset, at its first edge
        in_reset = 1;
        continue;
      end
      in_reset = 0;
      if (tap.mon_cb.bvalid && b_new) begin b_early = tap.mon_cb.bready; b_new = 0; end
      if (tap.mon_cb.rvalid && r_new) begin r_early = tap.mon_cb.rready; r_new = 0; end
      // A read presented while a write is in progress: record how far the
      // write had got the first time (brg_race_e).
      if (tap.mon_cb.arvalid && race_kind == RACE_NONE) begin
        if (wr_q.size()) race_kind = RACE_CAPTURED;
        else if (aw_q.size() || w_q.size()) race_kind = RACE_HALF;
        else if (tap.mon_cb.awvalid || tap.mon_cb.wvalid) race_kind = RACE_SAME_CYCLE;
      end
      // A write channel accepted while a read is unanswered. The BRG-BUG-002
      // signature is acceptance while the read waits in IDLE (no APB transfer
      // and no response on the buses); during the read's service it is not.
      if (rd_q.size() && ((tap.mon_cb.awvalid && tap.mon_cb.awready) || (tap.mon_cb.wvalid && tap.mon_cb.wready))) begin
        wr_during_read = 1;
        if (tap.mon_cb.psel || tap.mon_cb.bvalid || tap.mon_cb.rvalid) wr_overlap_odd = 1;
      end
      // A write channel captured before this edge (for the read signature).
      wr_prior = aw_q.size() || w_q.size() || wr_q.size();
      if (tap.mon_cb.awvalid && tap.mon_cb.awready) begin
        brg_axi_item t = brg_axi_item::type_id::create("aw");
        t.kind = AXI_WRITE; t.addr = tap.mon_cb.awaddr; t.t_accept = cycle; t.req_stall = aw_stall;
        aw_q.push_back(t);
        aw_stall = 0;
      end else if (tap.mon_cb.awvalid) aw_stall++;
      if (tap.mon_cb.wvalid && tap.mon_cb.wready) begin
        brg_axi_item t = brg_axi_item::type_id::create("w");
        t.data = tap.mon_cb.wdata; t.strb = tap.mon_cb.wstrb; t.t_accept = cycle;
        w_q.push_back(t);
      end
      while (aw_q.size() && w_q.size()) begin
        brg_axi_item a = aw_q.pop_front(), w = w_q.pop_front();
        a.data = w.data; a.strb = w.strb;
        a.aw_minus_w = int'(a.t_accept) - int'(w.t_accept);
        a.t_accept = (a.t_accept > w.t_accept) ? a.t_accept : w.t_accept;
        wr_q.push_back(a);
      end
      if (tap.mon_cb.arvalid && tap.mon_cb.arready) begin
        brg_axi_item t = brg_axi_item::type_id::create("ar");
        t.kind = AXI_READ; t.addr = tap.mon_cb.araddr; t.t_accept = cycle; t.req_stall = ar_stall;
        // Accepted while a write was captured or presented (write-first, §8.2).
        t.during_write = aw_q.size() || w_q.size() || wr_q.size() ||
                         tap.mon_cb.awvalid || tap.mon_cb.wvalid;
        // BRG-BUG-002 signature: the write was only presented (or accepted at
        // this same edge); a write channel captured before this edge is not it.
        t.overlap_odd = t.during_write && wr_prior;
        rd_q.push_back(t);
        ar_stall = 0;
      end else if (tap.mon_cb.arvalid) ar_stall++;
      if (tap.mon_cb.bvalid && !tap.mon_cb.bready) b_wait++;
      if (tap.mon_cb.rvalid && !tap.mon_cb.rready) r_wait++;
      if (tap.mon_cb.bvalid && tap.mon_cb.bready) begin
        if (wr_q.size() == 0) `uvm_error("BRG_AXI_MON", "B handshake with no accepted write")
        else begin
          brg_axi_item t = wr_q.pop_front();
          t.resp = tap.mon_cb.bresp; t.t_resp = cycle;
          t.backpressure = b_wait; t.ready_early = b_early;
          t.race = (race_kind != RACE_NONE); t.race_kind = race_kind; t.during_read = wr_during_read;
          t.overlap_odd = wr_overlap_odd;
          b_wait = 0; race_kind = RACE_NONE; wr_during_read = 0; wr_overlap_odd = 0; b_new = 1;
          ap.write(t);
        end
      end
      if (tap.mon_cb.rvalid && tap.mon_cb.rready) begin
        if (rd_q.size() == 0) `uvm_error("BRG_AXI_MON", "R handshake with no accepted read")
        else begin
          brg_axi_item t = rd_q.pop_front();
          t.resp = tap.mon_cb.rresp; t.data = tap.mon_cb.rdata; t.t_resp = cycle;
          t.backpressure = r_wait; r_wait = 0; t.ready_early = r_early; r_new = 1;
          ap.write(t);
        end
      end
    end
  endtask

  // Every accepted request must have been answered by the end of the test
  // (requests cut by a reset are discarded at that reset).
  function void check_phase(uvm_phase phase);
    if (aw_q.size() || w_q.size() || wr_q.size() || rd_q.size())
      `uvm_error("BRG_AXI_MON", $sformatf("accepted without a response at end of test: %0d AW, %0d W, %0d writes, %0d reads",
                                          aw_q.size(), w_q.size(), wr_q.size(), rd_q.size()))
  endfunction
endclass

class brg_axi_agent extends uvm_agent;
  `uvm_component_utils(brg_axi_agent)
  uvm_sequencer #(brg_axi_item) sqr;
  brg_axi_driver  drv;
  brg_axi_monitor mon;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    sqr = uvm_sequencer#(brg_axi_item)::type_id::create("sqr", this);
    drv = brg_axi_driver::type_id::create("drv", this);
    mon = brg_axi_monitor::type_id::create("mon", this);
  endfunction
  function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass
