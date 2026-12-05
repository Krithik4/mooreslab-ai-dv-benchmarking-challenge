// Passive monitor: turns every handshake and side-band change seen on the tap
// into a dma_evt, in a fixed order within a cycle (reset, APB, AW, W, B, AR,
// R, sync, irq) so the scoreboard sees requests before their data.
class dma_monitor extends uvm_monitor;
  `uvm_component_utils(dma_monitor)
  virtual dma_tap_if tap;
  uvm_analysis_port #(dma_evt) ap;
  longint unsigned cycle;
  // Completion pulses seen per channel; sequences wait on these counts so a
  // completion that happens before they start waiting is never missed.
  int unsigned irq_cnt[N_CH];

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

  task run_phase(uvm_phase phase);
    forever begin
      dma_evt e;
      @(tap.mon_cb);
      cycle++;
      if (!tap.mon_cb.rstn) begin
        ap.write(mk(EV_RESET));
        continue;
      end
      if (tap.mon_cb.psel && tap.mon_cb.penable && tap.mon_cb.pready) begin
        e = mk(EV_APB); e.write = tap.mon_cb.pwrite; e.paddr = tap.mon_cb.paddr;
        e.pdata = tap.mon_cb.pwrite ? tap.mon_cb.pwdata : tap.mon_cb.prdata;
        ap.write(e);
      end
      if (tap.mon_cb.awvalid && tap.mon_cb.awready) begin
        e = mk(EV_AW); e.id = tap.mon_cb.awid; e.addr = tap.mon_cb.awaddr; e.len = tap.mon_cb.awlen;
        e.size = tap.mon_cb.awsize; e.burst = tap.mon_cb.awburst;
        ap.write(e);
      end
      if (tap.mon_cb.wvalid && tap.mon_cb.wready) begin
        e = mk(EV_W); e.data = tap.mon_cb.wdata; e.strb = tap.mon_cb.wstrb; e.last = tap.mon_cb.wlast;
        ap.write(e);
      end
      if (tap.mon_cb.bvalid && tap.mon_cb.bready) begin
        e = mk(EV_B); e.id = tap.mon_cb.bid; e.resp = tap.mon_cb.bresp;
        ap.write(e);
      end
      if (tap.mon_cb.arvalid && tap.mon_cb.arready) begin
        e = mk(EV_AR); e.id = tap.mon_cb.arid; e.addr = tap.mon_cb.araddr; e.len = tap.mon_cb.arlen;
        e.size = tap.mon_cb.arsize; e.burst = tap.mon_cb.arburst;
        ap.write(e);
      end
      if (tap.mon_cb.rvalid && tap.mon_cb.rready) begin
        e = mk(EV_R); e.id = tap.mon_cb.rid; e.data = tap.mon_cb.rdata; e.resp = tap.mon_cb.rresp;
        e.last = tap.mon_cb.rlast;
        ap.write(e);
      end
      if (tap.mon_cb.ch_sync != '0) begin
        e = mk(EV_SYNC); e.bits = tap.mon_cb.ch_sync;
        ap.write(e);
      end
      if (tap.mon_cb.ch_irq != '0 || tap.mon_cb.dma_irq) begin
        e = mk(EV_IRQ); e.bits = tap.mon_cb.ch_irq; e.dma_irq = tap.mon_cb.dma_irq;
        foreach (irq_cnt[c]) if (tap.mon_cb.ch_irq[c]) irq_cnt[c]++;
        ap.write(e);
      end
    end
  endtask
endclass
