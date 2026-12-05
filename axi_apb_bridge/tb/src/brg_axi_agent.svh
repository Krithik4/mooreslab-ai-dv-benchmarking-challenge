// AXI4-Lite master agent: driver (active) and monitor (passive, tap-based).
//
// Driver timing: VALID/data/READY change 1 ns after a rising edge; a handshake
// is recognized from the values present at a rising edge (VALID && READY).
// AW and W are driven by independent threads with independent delays, so they
// arrive in either order or together (§4.2, §8.2). Responses are accepted after
// `resp_delay` cycles of back-pressure. Every wait gives up when ARESETn falls.

class brg_axi_driver extends uvm_driver #(brg_axi_item);
  `uvm_component_utils(brg_axi_driver)
  virtual axi4lite_if #(.ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DATA_W)) vif;
  // Incremented on every ARESETn assertion (even between clock edges). Each
  // wait loop gives up when the epoch changes, so a reset never leaves a
  // half-issued transaction (e.g. a W beat landing on the freshly reset bridge).
  int unsigned epoch, ep;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    brg_cfg cfg;
    if (!uvm_config_db#(brg_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("BRG_CFG", "no brg_cfg")
    vif = cfg.axi_vif;
  endfunction

  function bit live();
    return vif.ARESETn && epoch == ep;
  endfunction

  task idle_outputs();
    vif.AWVALID = 0; vif.WVALID = 0; vif.ARVALID = 0; vif.BREADY = 0; vif.RREADY = 0;
    vif.AWADDR = '0; vif.WDATA = '0; vif.WSTRB = '0; vif.ARADDR = '0;
  endtask

  task automatic wait_cycles(int unsigned n);
    repeat (n) @(posedge vif.ACLK);
  endtask

  // Raise VALID, hold until the handshake edge (or reset), then drop it.
  task automatic drive_aw(logic [ADDR_W-1:0] a, int unsigned dly);
    wait_cycles(dly);
    if (!live()) return;
    #1ns vif.AWVALID = 1; vif.AWADDR = a;
    do @(posedge vif.ACLK); while (!(vif.AWREADY) && live());
    #1ns vif.AWVALID = 0;
  endtask
  task automatic drive_w(logic [DATA_W-1:0] d, logic [STRB_W-1:0] s, int unsigned dly);
    wait_cycles(dly);
    if (!live()) return;
    #1ns vif.WVALID = 1; vif.WDATA = d; vif.WSTRB = s;
    do @(posedge vif.ACLK); while (!(vif.WREADY) && live());
    #1ns vif.WVALID = 0;
  endtask
  task automatic drive_ar(logic [ADDR_W-1:0] a, int unsigned dly);
    wait_cycles(dly);
    if (!live()) return;
    #1ns vif.ARVALID = 1; vif.ARADDR = a;
    do @(posedge vif.ACLK); while (!(vif.ARREADY) && live());
    #1ns vif.ARVALID = 0;
  endtask
  task automatic take_b(int unsigned dly);
    do @(posedge vif.ACLK); while (!vif.BVALID && live());
    if (!live()) return;
    wait_cycles(dly);
    #1ns vif.BREADY = 1;
    do @(posedge vif.ACLK); while (!vif.BVALID && live());
    #1ns vif.BREADY = 0;
  endtask
  task automatic take_r(int unsigned dly);
    do @(posedge vif.ACLK); while (!vif.RVALID && live());
    if (!live()) return;
    wait_cycles(dly);
    #1ns vif.RREADY = 1;
    do @(posedge vif.ACLK); while (!vif.RVALID && live());
    #1ns vif.RREADY = 0;
  endtask

  task run_phase(uvm_phase phase);
    idle_outputs();
    fork forever begin @(negedge vif.ARESETn); epoch++; idle_outputs(); end join_none
    forever begin
      seq_item_port.get_next_item(req);
      if (!vif.ARESETn) @(posedge vif.ARESETn);
      ep = epoch;
      if (req.kind == AXI_WRITE) begin
        // Requests and responses run concurrently: a response may arrive before
        // every request channel has been accepted (e.g. a racing read that the
        // bridge serves first), and must not deadlock the driver.
        fork
          drive_aw(req.addr, req.aw_delay);
          drive_w(req.data, req.strb, req.w_delay);
          take_b(req.resp_delay);
          if (req.with_read) begin
            drive_ar(req.race_addr, req.aw_delay);
          end
          if (req.with_read) begin
            take_r(req.resp_delay);
          end
        join
      end else begin
        drive_ar(req.addr, 0);
        take_r(req.resp_delay);
      end
      if (epoch != ep) idle_outputs();
      seq_item_port.item_done();
    end
  endtask
endclass

// Passive monitor: rebuilds AXI transactions from handshakes seen on the tap.
// Requests are matched to responses in order per channel. Completed
// transactions are published in completion (response) order.
class brg_axi_monitor extends uvm_monitor;
  `uvm_component_utils(brg_axi_monitor)
  virtual brg_tap_if tap;
  uvm_analysis_port #(brg_axi_item) ap;      // completed transactions
  uvm_analysis_port #(bit)          rst_ap;  // reset observed (1 per reset edge)
  longint unsigned cycle;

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
    brg_axi_item aw_q[$], w_q[$], wr_q[$], rd_q[$];
    int unsigned b_wait, r_wait;
    bit          ar_seen_in_write;
    forever begin
      @(tap.mon_cb);
      cycle++;
      if (!tap.mon_cb.aresetn) begin
        aw_q.delete(); w_q.delete(); wr_q.delete(); rd_q.delete();
        b_wait = 0; r_wait = 0; ar_seen_in_write = 0;
        rst_ap.write(1'b1);
        continue;
      end
      if (tap.mon_cb.awvalid && tap.mon_cb.awready) begin
        brg_axi_item t = brg_axi_item::type_id::create("aw");
        t.kind = AXI_WRITE; t.addr = tap.mon_cb.awaddr; t.t_accept = cycle;
        aw_q.push_back(t);
      end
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
        t.kind = AXI_READ; t.addr = tap.mon_cb.araddr; t.t_accept = cycle;
        rd_q.push_back(t);
      end
      if (tap.mon_cb.arvalid && (aw_q.size() || w_q.size() || wr_q.size() ||
                                 tap.mon_cb.awvalid || tap.mon_cb.wvalid))
        ar_seen_in_write = 1;
      if (tap.mon_cb.bvalid && !tap.mon_cb.bready) b_wait++;
      if (tap.mon_cb.rvalid && !tap.mon_cb.rready) r_wait++;
      if (tap.mon_cb.bvalid && tap.mon_cb.bready) begin
        if (wr_q.size() == 0) `uvm_error("BRG_AXI_MON", "B handshake with no accepted write")
        else begin
          brg_axi_item t = wr_q.pop_front();
          t.resp = tap.mon_cb.bresp; t.t_resp = cycle;
          t.backpressure = b_wait; t.race = ar_seen_in_write;
          b_wait = 0; ar_seen_in_write = 0;
          ap.write(t);
        end
      end
      if (tap.mon_cb.rvalid && tap.mon_cb.rready) begin
        if (rd_q.size() == 0) `uvm_error("BRG_AXI_MON", "R handshake with no accepted read")
        else begin
          brg_axi_item t = rd_q.pop_front();
          t.resp = tap.mon_cb.rresp; t.data = tap.mon_cb.rdata; t.t_resp = cycle;
          t.backpressure = r_wait; r_wait = 0;
          ap.write(t);
        end
      end
    end
  endtask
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
