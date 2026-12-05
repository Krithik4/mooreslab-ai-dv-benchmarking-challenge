// Reference model and scoreboard (MAS §6-§11, addendum §22-§26, register XML).
//
// Registers: every APB read is compared with the model (BUSY and SYNC_LATCH
// are not compared, D3/D4). Transfers: each start (CTRL.START, SYNC_LATCH
// write-one, or an external sync pulse with SYNC_ENABLE) captures length,
// source and destination (§11.4). AXI bursts are attributed to a channel by
// ID (addendum §23.3) and checked against that transfer: INCR, full-width
// size, at most MAX_BURST_BEATS, no 4 KB crossing (§17.2), consecutive
// addresses inside the source/destination windows, and write strobes only on
// destination bytes. At completion (ch_irq pulse) the destination must hold
// the source bytes, and DONE/ERROR follow the observed AXI responses.

class dma_xfer;
  int                ch;
  logic [31:0]       len;            // effective bytes (block cap or packet size)
  logic [ADDR_W-1:0] src, dst;
  logic [ADDR_W-1:0] next_ar, next_aw;
  logic [7:0]        src_bytes[$];   // source snapshot at start
  logic [7:0]        wstream[$];     // bytes written (strobed lanes) in write order
  bit                axi_error;
  int unsigned       r_beats_due, r_beats_got, w_beats_got;
  int unsigned       bursts;
endclass

class dma_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(dma_scoreboard)
  uvm_analysis_imp #(dma_evt, dma_scoreboard) imp;
  dma_cfg     cfg;
  dma_axi_mem mem;
  dma_coverage cov;

  // Register model.
  bit          enable[N_CH], irq_en[N_CH], mode_block[N_CH], sync_en[N_CH];
  logic [31:0] len_r[N_CH], src_r[N_CH], dst_r[N_CH];
  bit          done_sticky[N_CH], err_sticky[N_CH], pending_irq[N_CH];
  logic [N_CH-1:0] irq_mask;
  bit          start_next[N_CH];      // START/SYNC write-one seen: pulse next cycle

  dma_xfer     q[N_CH][$];             // started transfers per channel, oldest first
  // AW bursts awaiting their W beats, oldest first.
  typedef struct { dma_xfer x; logic [ADDR_W-1:0] start; int unsigned total; int unsigned done; } wburst_t;
  wburst_t     wq[$];
  bit          waive[1:7];
  longint unsigned n_apb_reads, n_xfers, n_done, n_err, n_mismatch, n_waived;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    imp = new("imp", this);
  endfunction
  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(dma_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("DMA_CFG", "no dma_cfg")
    for (int b = 1; b <= 7; b++) waive[b] = dma_waived(b);
    reset_model();
  endfunction

  function void reset_model();
    foreach (enable[c]) begin
      enable[c] = 0; irq_en[c] = 0; mode_block[c] = 0; sync_en[c] = 0;
      len_r[c] = 0; src_r[c] = 0; dst_r[c] = 0;
      done_sticky[c] = 0; err_sticky[c] = 0; pending_irq[c] = 0;
      start_next[c] = 0; q[c].delete();
    end
    irq_mask = '0;
    wq.delete();
  endfunction

  function void fail(string id, string msg);
    n_mismatch++;
    `uvm_error(id, msg)
  endfunction
  // Known-defect check: error, or a counted warning under its waiver.
  function void known(int bug, string msg);
    if (waive[bug]) begin
      n_waived++;
      `uvm_warning($sformatf("DMA_WAIVED_BUG_%03d", bug), msg)
    end else fail("DMA_SB_MISMATCH", $sformatf("%s (DMA-BUG-%03d)", msg, bug));
  endfunction

  // ------------------------------------------------------------- transfers
  function void start(int c, string how);
    dma_xfer x = new();
    x.ch  = c;
    x.src = src_r[c]; x.dst = dst_r[c];
    // MAS §6.1: block mode uses LENGTH_BYTES (capped, XML); packet mode moves
    // one data-bus word ("packet-aligned ... AXI data bus granularity").
    x.len = mode_block[c] ? len_r[c] : 32'(BYTES);
    x.next_ar = x.src; x.next_aw = x.dst;
    for (int i = 0; i < x.len; i++) x.src_bytes.push_back(mem.read_byte(x.src + i));
    q[c].push_back(x);
    n_xfers++;
    `uvm_info("DMA_SB", $sformatf("start ch %0d (%s): src=%08h dst=%08h len=%0d", c, how, x.src, x.dst, x.len), UVM_HIGH)
    if (cov != null) cov.sample_start(x, how, mode_block[c], c);
  endfunction

  function dma_xfer cur(logic [ID_W-1:0] id, string what);
    int c = int'(id);
    if (c >= N_CH || q[c].size() == 0) begin
      fail("DMA_SB_MISMATCH", $sformatf("%s with ID %0d but channel %0d has no transfer", what, id, c));
      return null;
    end
    return q[c][0];
  endfunction

  function void check_burst(dma_evt e, dma_xfer x, bit is_read);
    longint unsigned bytes = (longint'(e.len) + 1) * BYTES;
    logic [ADDR_W-1:0] exp_a = is_read ? x.next_ar : x.next_aw;
    string kind = is_read ? "AR" : "AW";
    if (e.burst != 2'b01) fail("DMA_SB_MISMATCH", $sformatf("%s burst type %0d, expected INCR", kind, e.burst));
    if (e.size != 3'($clog2(BYTES))) fail("DMA_SB_MISMATCH", $sformatf("%s size %0d", kind, e.size));
    if (int'(e.len) + 1 > MAX_BURST_BEATS) fail("DMA_SB_MISMATCH", $sformatf("%s %0d beats > %0d", kind, e.len + 1, MAX_BURST_BEATS));
    if ((e.addr % 4096) + bytes > 4096)
      fail("DMA_SB_MISMATCH", $sformatf("%s %08h + %0d bytes crosses a 4 KB boundary (§17.2)", kind, e.addr, bytes));
    if (e.addr != exp_a) begin
      if (is_read) fail("DMA_SB_MISMATCH", $sformatf("AR address %08h, expected %08h (ch %0d)", e.addr, exp_a, x.ch));
      else known(1, $sformatf("AW address %08h, expected %08h (ch %0d): destination not advanced for an outstanding burst", e.addr, exp_a, x.ch));
    end
    if (is_read) begin
      x.next_ar = e.addr + ADDR_W'(bytes);
      if (x.next_ar > x.src + ((x.len + BYTES - 1) / BYTES) * BYTES)
        fail("DMA_SB_MISMATCH", $sformatf("AR %08h reads past the source window", e.addr));
      x.r_beats_due += e.len + 1;
    end else begin
      wburst_t wb;
      x.next_aw = e.addr + ADDR_W'(bytes);
      wb.x = x; wb.start = e.addr; wb.total = e.len + 1; wb.done = 0;
      wq.push_back(wb);
    end
    x.bursts++;
    if (cov != null) cov.sample_burst(is_read, e.len + 1, (e.addr % 4096) + bytes == 4096);
  endfunction

  function void on_w(dma_evt e);
    logic [ADDR_W-1:0] a;
    if (wq.size() == 0) begin
      fail("DMA_SB_MISMATCH", "W beat with no outstanding AW burst");
      return;
    end
    a = wq[0].start + ADDR_W'(wq[0].done * BYTES);
    for (int k = 0; k < BYTES; k++)
      if (e.strb[k] && !(a + k >= wq[0].x.dst && a + k < wq[0].x.dst + wq[0].x.len))
        known(2, $sformatf("W strobe writes byte %08h outside destination [%08h, %08h)",
                           a + k, wq[0].x.dst, wq[0].x.dst + wq[0].x.len));
    for (int k = 0; k < BYTES; k++) if (e.strb[k]) wq[0].x.wstream.push_back(e.data[k*8 +: 8]);
    wq[0].x.w_beats_got++;
    wq[0].done++;
    if (e.last != (wq[0].done == wq[0].total))
      fail("DMA_SB_MISMATCH", $sformatf("WLAST=%0b on beat %0d of %0d", e.last, wq[0].done, wq[0].total));
    if (wq[0].done == wq[0].total) void'(wq.pop_front());
  endfunction

  function void complete(int c, bit is_error);
    dma_xfer x;
    if (q[c].size() == 0) begin
      known(3, $sformatf("channel %0d completion (irq) with no transfer outstanding", c));
      return;
    end
    x = q[c].pop_front();
    `uvm_info("DMA_SB", $sformatf("end   ch %0d: %s, bursts=%0d", c, is_error ? "ERROR" : "DONE", x.bursts), UVM_HIGH)
    // The DUT's DONE/ERROR outcome is checked where it is visible: the
    // CHANNEL_STATUS read after completion is compared with the model (which
    // predicts ERROR for zero length or an AXI error response). Here the
    // transfer's bus activity and data are checked.
    if (x.len == 0) begin
      // MAS §6.1 error policy: zero length is a configuration error, no bursts.
      if (x.bursts != 0) fail("DMA_SB_MISMATCH", $sformatf("ch %0d zero-length transfer issued %0d bursts", c, x.bursts));
    end else if (!x.axi_error) begin
      // Strobe count (§7.2: write strobes follow AXI4 byte-lane semantics):
      // a transfer of len bytes enables exactly len byte lanes in total. This
      // holds whatever addresses the bursts used (see DMA-BUG-001).
      if (x.wstream.size() > x.len)
        known(2, $sformatf("ch %0d enabled %0d write strobes for a %0d-byte transfer (partial last beat written in full)",
                           c, x.wstream.size(), x.len));
      // Datapath check: the bytes written, in order, are the source bytes.
      if (x.wstream.size() < x.len)
        fail("DMA_SB_MISMATCH", $sformatf("ch %0d wrote %0d bytes, expected %0d (read beats requested %0d, received %0d; write beats %0d)",
                                          c, x.wstream.size(), x.len, x.r_beats_due, x.r_beats_got, x.w_beats_got));
      else for (int i = 0; i < x.len; i++) if (x.wstream[i] != x.src_bytes[i]) begin
        fail("DMA_SB_MISMATCH", $sformatf("ch %0d write stream byte %0d = %02h, expected %02h", c, i, x.wstream[i], x.src_bytes[i]));
        break;
      end
      // Placement check (§6.4, addendum §24.2): destination memory holds the
      // source. Under the DMA-BUG-001 waiver the write addresses are known to
      // be wrong, so only the stream check above applies.
      if (!waive[1]) for (int i = 0; i < x.len; i++) begin
        logic [7:0] got = mem.read_byte(x.dst + i);
        if (got != x.src_bytes[i]) begin
          fail("DMA_SB_MISMATCH", $sformatf("ch %0d dst[%0d] @%08h = %02h, expected %02h (len %0d)",
                                            c, i, x.dst + i, got, x.src_bytes[i], x.len));
          break;
        end
      end
    end
    if (is_error) n_err++; else n_done++;
    if (cov != null) cov.sample_end(x, is_error);
  endfunction

  // ------------------------------------------------------------- registers
  function logic [31:0] reg_read(logic [11:0] a, output bit chk_mask_busy);
    int c = int'(a[11:8]);
    logic [7:0] off = a[7:0];
    chk_mask_busy = 0;
    if (a[11:8] == 4'hF) begin
      if (off == 8'h00) return 32'(pending_mask());
      if (off == 8'h04) return 32'(irq_mask);
      return 0;
    end
    if (c >= N_CH) return 0;
    case (off)
      8'h00: return {27'd0, 1'b0, sync_en[c], mode_block[c], irq_en[c], enable[c]};
      8'h04: return len_r[c];
      8'h08: return src_r[c];
      8'h0C: return dst_r[c];
      8'h10: begin chk_mask_busy = 1; return {20'd0, 8'h00, 1'b0, err_sticky[c], done_sticky[c], 1'b0}; end
      default: return 0;
    endcase
  endfunction
  function logic [N_CH-1:0] pending_mask();
    logic [N_CH-1:0] m;
    foreach (pending_irq[c]) m[c] = pending_irq[c];
    return m;
  endfunction

  function void on_apb(dma_evt e);
    int c = int'(e.paddr[11:8]);
    logic [7:0] off = e.paddr[7:0];
    if (e.write) begin
      if (e.paddr[11:8] == 4'hF) begin
        if (off == 8'h04) irq_mask = e.pdata[N_CH-1:0];
      end else if (c < N_CH) begin
        case (off)
          8'h00: begin
            enable[c] = e.pdata[C_ENABLE]; irq_en[c] = e.pdata[C_IRQ_EN];
            mode_block[c] = e.pdata[C_MODE_BLOCK]; sync_en[c] = e.pdata[C_SYNC_EN];
            if (e.pdata[C_START]) start_next[c] = 1;
          end
          8'h04: len_r[c] = (e.pdata > MAX_BLOCK_BYTES) ? MAX_BLOCK_BYTES : e.pdata;
          8'h08: src_r[c] = e.pdata;
          8'h0C: dst_r[c] = e.pdata;
          8'h14: if (e.pdata[0]) start_next[c] = 1;
          default: ;
        endcase
      end
      if (cov != null) cov.sample_reg(e.paddr, 1);
    end else begin
      bit busy_bit;
      logic [31:0] exp = reg_read(e.paddr, busy_bit);
      logic [31:0] got = e.pdata;
      n_apb_reads++;
      if (busy_bit) begin
        got[0] = 1'b0;                                       // D3: BUSY not compared
        // D5: ERR_CODE values are not enumerated by the spec; with ERROR set
        // the code must be nonzero, otherwise it is not compared.
        if (got[2] && got[11:4] == 8'h00)
          fail("DMA_SB_MISMATCH", $sformatf("STATUS %03h: ERROR set with ERR_CODE 0", e.paddr));
        got[11:4] = 8'h00;
      end
      if (c < N_CH && e.paddr[11:8] != 4'hF && off == 8'h14) got = exp;  // D4: SYNC_LATCH not compared
      if (got != exp) fail("DMA_SB_MISMATCH", $sformatf("APB read %03h = %08h, expected %08h", e.paddr, e.pdata, exp));
      // Read-to-clear (XML): CHANNEL_STATUS DONE/ERROR, IRQ_STATUS pending bits.
      if (c < N_CH && e.paddr[11:8] != 4'hF && off == 8'h10) begin done_sticky[c] = 0; err_sticky[c] = 0; end
      if (e.paddr == R_IRQ_STATUS) foreach (pending_irq[i]) pending_irq[i] = 0;
      if (cov != null) cov.sample_reg(e.paddr, 0);
    end
  endfunction

  // ------------------------------------------------------------- dispatch
  function void write(dma_evt e);
    dma_xfer x;
    case (e.kind)
      EV_RESET: reset_model();
      EV_APB: begin
        // Start pulses from the previous cycle's write take effect first.
        on_apb(e);
      end
      EV_AR: begin x = cur(e.id, "AR"); if (x != null) check_burst(e, x, 1); end
      EV_AW: begin x = cur(e.id, "AW"); if (x != null) check_burst(e, x, 0); end
      EV_W:  on_w(e);
      EV_R: begin
        x = cur(e.id, "R");
        if (x != null) begin
          x.r_beats_got++;
          if (e.resp != 2'b00) x.axi_error = 1;
        end
      end
      EV_B: begin
        x = cur(e.id, "B");
        if (x != null && e.resp != 2'b00) x.axi_error = 1;
      end
      EV_SYNC: foreach (enable[c]) if (e.bits[c] && enable[c] && sync_en[c]) start(c, "sync");
      EV_IRQ: begin
        for (int c = 0; c < N_CH; c++) if (e.bits[c]) begin
          // ch_irq = IRQ_ENABLE & (done | error); the outcome comes from the
          // model of the transfer, the pulse only marks completion time.
          bit is_err = (q[c].size() != 0) && (q[c][0].len == 0 || q[c][0].axi_error);
          if (!irq_en[c]) fail("DMA_SB_MISMATCH", $sformatf("ch_irq[%0d] while IRQ_ENABLE=0", c));
          complete(c, is_err);
          if (is_err) err_sticky[c] = 1; else done_sticky[c] = 1;
          pending_irq[c] = 1;
        end
      end
      default: ;
    endcase
  endfunction

  // A write-one start pulse becomes a transfer one cycle after the APB write
  // (registered pulse, then the channel latches the parameters).
  task run_phase(uvm_phase phase);
    forever begin
      @(cfg.tap.mon_cb);
      foreach (start_next[c]) if (start_next[c]) begin
        start_next[c] = 0;
        if (enable[c]) start(c, "sw");
      end
    end
  endtask

  function void check_phase(uvm_phase phase);
    if (n_done + n_err < 64'(cfg.min_transfers))
      `uvm_error("DMA_SB_NOCHECK", $sformatf("only %0d transfers completed, need >= %0d", n_done + n_err, cfg.min_transfers))
    foreach (q[c]) if (q[c].size() != 0)
      `uvm_error("DMA_SB_NOCHECK", $sformatf("channel %0d: %0d started transfers never completed", c, q[c].size()))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("DMA_SB", $sformatf("checked=%0d started=%0d done=%0d error=%0d apb_reads=%0d waived=%0d mismatches=%0d",
              n_done + n_err, n_xfers, n_done, n_err, n_apb_reads, n_waived, n_mismatch), UVM_NONE)
  endfunction
endclass
