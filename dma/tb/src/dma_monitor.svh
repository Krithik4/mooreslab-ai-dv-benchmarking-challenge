// Passive monitor: turns every handshake and side-band pulse seen on the tap
// into a dma_evt. Within one sampled cycle the order is fixed: TICK, SYNC,
// APB, AW, W, B, AR, R, IRQ. The scoreboard relies on it: a register read
// sees the state before this cycle's completion pulse, and an external start
// latches the registers as they were before this cycle's APB write.
class dma_monitor extends uvm_monitor;
  `uvm_component_utils(dma_monitor)
  virtual dma_tap_if tap;
  uvm_analysis_port #(dma_evt) ap;
  longint unsigned cycle;
  // Completion pulses seen per channel; sequences wait on these counts so a
  // completion that happens before they start waiting is never missed.
  int unsigned irq_cnt[N_CH];
  int unsigned dma_irq_cnt;
  // Cycles each VALID has been waiting for READY.
  int unsigned w_ar, w_aw, w_w, w_r, w_b;
  bit          in_reset;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction
  function void build_phase(uvm_phase phase);
    dma_cfg cfg;
    if (!uvm_config_db#(dma_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("DMA_CFG", "no dma_cfg")
    tap = cfg.tap;
  endfunction

  function dma_evt mk(dma_ev_e k);
    dma_evt e = dma_evt::type_id::create("e");
    e.kind = k; e.cycle = cycle;
    return e;
  endfunction

  // Wait-cycle bookkeeping: returns the count for a handshake, then restarts.
  function int unsigned stall(ref int unsigned cnt, input bit valid, input bit ready);
    int unsigned r = cnt;
    if (valid && ready) cnt = 0;
    else if (valid) cnt++;
    return r;
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      dma_evt e;
      int unsigned s_ar, s_aw, s_w, s_r, s_b;
      @(tap.mon_cb);
      cycle++;
      if (!tap.mon_cb.rstn) begin
        e = mk(EV_RESET); e.first = !in_reset;
        in_reset = 1;
        w_ar = 0; w_aw = 0; w_w = 0; w_r = 0; w_b = 0;
        ap.write(e);
        continue;
      end
      in_reset = 0;
      s_ar = stall(w_ar, tap.mon_cb.arvalid, tap.mon_cb.arready);
      s_aw = stall(w_aw, tap.mon_cb.awvalid, tap.mon_cb.awready);
      s_w  = stall(w_w,  tap.mon_cb.wvalid,  tap.mon_cb.wready);
      s_r  = stall(w_r,  tap.mon_cb.rvalid,  tap.mon_cb.rready);
      s_b  = stall(w_b,  tap.mon_cb.bvalid,  tap.mon_cb.bready);
      ap.write(mk(EV_TICK));
      if (tap.mon_cb.ch_sync != '0) begin
        e = mk(EV_SYNC); e.bits = tap.mon_cb.ch_sync;
        ap.write(e);
      end
      if (tap.mon_cb.psel && tap.mon_cb.penable && tap.mon_cb.pready) begin
        e = mk(EV_APB); e.write = tap.mon_cb.pwrite; e.paddr = tap.mon_cb.paddr;
        e.pdata = tap.mon_cb.pwrite ? tap.mon_cb.pwdata : tap.mon_cb.prdata;
        ap.write(e);
      end
      if (tap.mon_cb.awvalid && tap.mon_cb.awready) begin
        e = mk(EV_AW); e.id = tap.mon_cb.awid; e.addr = tap.mon_cb.awaddr; e.len = tap.mon_cb.awlen;
        e.size = tap.mon_cb.awsize; e.burst = tap.mon_cb.awburst; e.wait_cycles = s_aw;
        ap.write(e);
      end
      if (tap.mon_cb.wvalid && tap.mon_cb.wready) begin
        e = mk(EV_W); e.data = tap.mon_cb.wdata; e.strb = tap.mon_cb.wstrb; e.last = tap.mon_cb.wlast;
        e.wait_cycles = s_w;
        ap.write(e);
      end
      if (tap.mon_cb.bvalid && tap.mon_cb.bready) begin
        e = mk(EV_B); e.id = tap.mon_cb.bid; e.resp = tap.mon_cb.bresp; e.wait_cycles = s_b;
        ap.write(e);
      end
      if (tap.mon_cb.arvalid && tap.mon_cb.arready) begin
        e = mk(EV_AR); e.id = tap.mon_cb.arid; e.addr = tap.mon_cb.araddr; e.len = tap.mon_cb.arlen;
        e.size = tap.mon_cb.arsize; e.burst = tap.mon_cb.arburst; e.wait_cycles = s_ar;
        ap.write(e);
      end
      if (tap.mon_cb.rvalid && tap.mon_cb.rready) begin
        e = mk(EV_R); e.id = tap.mon_cb.rid; e.data = tap.mon_cb.rdata; e.resp = tap.mon_cb.rresp;
        e.last = tap.mon_cb.rlast; e.wait_cycles = s_r;
        ap.write(e);
      end
      if (tap.mon_cb.ch_irq != '0 || tap.mon_cb.dma_irq) begin
        e = mk(EV_IRQ); e.bits = tap.mon_cb.ch_irq; e.dma_irq = tap.mon_cb.dma_irq;
        foreach (irq_cnt[c]) if (tap.mon_cb.ch_irq[c]) irq_cnt[c]++;
        if (tap.mon_cb.dma_irq) dma_irq_cnt++;
        ap.write(e);
      end
    end
  endtask
endclass
