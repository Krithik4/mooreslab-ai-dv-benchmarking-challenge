`timescale 1ns/1ps
// AXI4 manager-side assertions on the DMA's AXI port (on the tap; no DUT
// internals). Failures are UVM_ERRORs (id DMA_SVA) carrying the property path
// (%m) and the sampled operands. Protocol properties are disabled in reset;
// the reset-idle property is not.
//
// Requirement IDs refer to docs/testplan.md.
module dma_sva import dma_params_pkg::*; (
  input logic clk, rstn,
  input logic [ID_W-1:0] awid, input logic [ADDR_W-1:0] awaddr, input logic [7:0] awlen,
  input logic [2:0] awsize, input logic [1:0] awburst, input logic awvalid, awready,
  input logic [DATA_W-1:0] wdata, input logic [BYTES-1:0] wstrb, input logic wlast, wvalid, wready,
  input logic [ID_W-1:0] bid, input logic bvalid, bready,
  input logic [ID_W-1:0] arid, input logic [ADDR_W-1:0] araddr, input logic [7:0] arlen,
  input logic [2:0] arsize, input logic [1:0] arburst, input logic arvalid, arready,
  input logic [ID_W-1:0] rid, input logic rvalid, rready, rlast,
  input logic [N_CH-1:0] ch_irq
);
  // Liveness bounds (cycles). The DMA asserts BREADY whenever it can accept
  // a response (addendum §24.1) and issues an AW only for data it already
  // holds (§9.3), so W beats follow without a long stall.
  localparam int unsigned W_STALL_MAX     = 32;
  localparam int unsigned BREADY_STALL_MAX = 8;
  // AWVALID waiting for AWREADY with WVALID low (a_w_not_after_awready).
  localparam int unsigned AW_W_DEP_MAX    = 16;

  // Failure report. Inside the UVM testbench it is a UVM_ERROR (id DMA_SVA),
  // counted by the report server and failing the run; compiled with
  // +define+DMA_SVA_STANDALONE (no UVM) it is a plain $error.
  // +dma_sva_silent (checker-efficacy runs only, scripts/mutate.py): failures
  // are counted (DMA_SVA_SILENCED at the end of a run that completes) but not
  // reported, so a mutant run shows what the scoreboard catches on its own.
  bit          sva_silent = $test$plusargs("dma_sva_silent");
  int unsigned n_sva_silenced;
  function automatic void sva_fail(string msg);
    if (sva_silent) begin
      n_sva_silenced++;
      return;
    end
`ifdef DMA_SVA_STANDALONE
    $error("DMA_SVA %s", msg);
`else
    uvm_pkg::uvm_report_error("DMA_SVA", msg, uvm_pkg::UVM_NONE);
`endif
  endfunction

  // Known-defect waiver (testplan D9): +waive_DMA_BUG_007 turns exactly the
  // a_w_not_after_awready symptom into a counted warning.
  bit          waive7;
  int unsigned n_waived7;
  initial waive7 = $test$plusargs("waive_DMA_BUG_007");
  function automatic void sva_known7(string msg);
`ifdef DMA_SVA_STANDALONE
    $warning("DMA_WAIVED_DMA_BUG_007 %s", msg);
`else
    uvm_pkg::uvm_report_warning("DMA_WAIVED_DMA_BUG_007", msg, uvm_pkg::UVM_NONE);
`endif
  endfunction

  wire ar_hs = arvalid && arready, aw_hs = awvalid && awready, w_hs = wvalid && wready;
  wire r_hs = rvalid && rready, b_hs = bvalid && bready;

  // ------------------------------------------------------------ bookkeeping
  // Outstanding bursts per direction and the ID they carry. W beats and AW
  // bursts are matched in order, whichever arrives first: AXI4 lets a manager
  // send write data before, with or after its address (A3.3.1). aw_beats holds
  // the beat counts of accepted AW bursts not yet fully matched; w_last_q the
  // WLAST of W beats that arrived ahead of their AW. A beat and an address in
  // the same cycle are queued first and matched after, so the order within a
  // cycle does not matter.
  int unsigned rd_out, wr_out;          // AR accepted, last R not seen / AW accepted, B not seen
  logic [ID_W-1:0] rd_id, wr_id;
  int unsigned aw_beats[$];             // beat counts of AW bursts, oldest first
  bit          w_last_q[$];             // WLAST of W beats not yet matched to an AW burst
  int unsigned w_in_burst;              // beats of aw_beats[0] already matched
  int          w_balance;               // beats announced by AW minus W beats sent (< 0: W ahead)
  int unsigned w_stall, b_stall, aw_wait_no_w;
  int unsigned n_w_ahead;               // W beats accepted before their AW (counter)
  // Temporaries of the always block below. Declared here and assigned before
  // use: a variable declared with an initializer inside a static always
  // block is initialized once, at time zero, not on every pass.
  bit          wl_last, wl_exp;
  always @(posedge clk or negedge rstn) begin
    if (!rstn) begin
      rd_out <= 0; wr_out <= 0; w_balance = 0; w_in_burst = 0; w_stall <= 0; b_stall <= 0;
      aw_wait_no_w <= 0;
      aw_beats.delete(); w_last_q.delete();
    end else begin
      rd_out <= rd_out + 32'(ar_hs) - 32'(r_hs && rlast);
      wr_out <= wr_out + 32'(aw_hs) - 32'(b_hs);
      if (ar_hs) rd_id <= arid;
      if (aw_hs) wr_id <= awid;
      w_stall <= (w_balance > 0 && !w_hs) ? w_stall + 1 : 0;
      b_stall <= (bvalid && !bready) ? b_stall + 1 : 0;
      aw_wait_no_w <= (awvalid && !awready && !wvalid) ? aw_wait_no_w + 1 : 0;
      if (w_hs && aw_beats.size() == 0) n_w_ahead <= n_w_ahead + 1;
      if (aw_hs) begin aw_beats.push_back(32'(awlen) + 1); w_balance += int'(awlen) + 1; end
      if (w_hs)  begin w_last_q.push_back(wlast); w_balance -= 1; end
      // DMA-REQ-007 a_wlast. Intent: WLAST is set on exactly the last beat
      // of each AW burst, in either arrival order. Failure: a beat whose WLAST
      // disagrees with its position. (Immediate check: the beat's burst may be
      // announced after the beat, so it is judged when the two are matched.)
      while (aw_beats.size() != 0 && w_last_q.size() != 0) begin
        wl_last = w_last_q.pop_front();
        wl_exp  = (w_in_burst + 1 == aw_beats[0]);
        if (wl_last != wl_exp)
          sva_fail($sformatf("%m.a_wlast: WLAST=%0b on beat %0d of a %0d-beat burst", wl_last, w_in_burst + 1, aw_beats[0]));
        if (wl_exp) begin void'(aw_beats.pop_front()); w_in_burst = 0; end
        else w_in_burst++;
      end
    end
  end
  // DMA-REQ-007 beat conservation. Intent: every announced beat is sent and
  // no beat is sent beyond the bursts announced. Failure: beats left over at
  // the end of the run, on either side.
  final begin
    if (rstn && (aw_beats.size() != 0 || w_last_q.size() != 0))
      sva_fail($sformatf("a_w_conserved: at the end %0d AW bursts still owed beats, %0d W beats had no AW burst",
                         aw_beats.size(), w_last_q.size()));
  end

  // ------------------------------------------------------ AXI4 handshakes
  // DMA-REQ-007 a_ar_hold / a_aw_hold / a_w_hold. Intent: once VALID is
  // high it stays high, with the payload unchanged, until READY. Failure:
  // VALID dropped or a payload field changed while READY was low.
  // Cover: c_ar_stall, c_aw_stall, c_w_stall.
  a_ar_hold: assert property (@(posedge clk) disable iff (!rstn)
      arvalid && !arready |=> arvalid && $stable(araddr) && $stable(arlen) && $stable(arid) && $stable(arsize) && $stable(arburst))
    else sva_fail($sformatf("%m: AR changed before ARREADY: ARVALID=%0b ARADDR %08h->%08h ARLEN %0d->%0d",
                            $sampled(arvalid), $past(araddr), $sampled(araddr), $past(arlen), $sampled(arlen)));
  a_aw_hold: assert property (@(posedge clk) disable iff (!rstn)
      awvalid && !awready |=> awvalid && $stable(awaddr) && $stable(awlen) && $stable(awid) && $stable(awsize) && $stable(awburst))
    else sva_fail($sformatf("%m: AW changed before AWREADY: AWVALID=%0b AWADDR %08h->%08h AWLEN %0d->%0d",
                            $sampled(awvalid), $past(awaddr), $sampled(awaddr), $past(awlen), $sampled(awlen)));
  a_w_hold: assert property (@(posedge clk) disable iff (!rstn)
      wvalid && !wready |=> wvalid && $stable(wdata) && $stable(wstrb) && $stable(wlast))
    else sva_fail($sformatf("%m: W changed before WREADY: WVALID=%0b WDATA %h->%h WLAST %0b->%0b",
                            $sampled(wvalid), $past(wdata), $sampled(wdata), $past(wlast), $sampled(wlast)));

  // DMA-REQ-006 a_ar_shape / a_aw_shape (§5.1, §15, §17.2). Intent: every
  // burst is INCR, full bus width, at most MAX_BURST_BEATS beats, and stays
  // inside one 4 KB page. Failure: any other burst while VALID is high.
  // Cover: cg_burst (beats max, ends_at_page).
  a_ar_shape: assert property (@(posedge clk) disable iff (!rstn)
      arvalid |-> (arburst == 2'b01 && arsize == 3'($clog2(BYTES)) && 32'(arlen) < MAX_BURST_BEATS &&
                   (32'(araddr % 4096) + (32'(arlen) + 1) * BYTES <= 4096)))
    else sva_fail($sformatf("%m: ARADDR=%08h ARLEN=%0d ARSIZE=%0d ARBURST=%0d",
                            $sampled(araddr), $sampled(arlen), $sampled(arsize), $sampled(arburst)));
  a_aw_shape: assert property (@(posedge clk) disable iff (!rstn)
      awvalid |-> (awburst == 2'b01 && awsize == 3'($clog2(BYTES)) && 32'(awlen) < MAX_BURST_BEATS &&
                   (32'(awaddr % 4096) + (32'(awlen) + 1) * BYTES <= 4096)))
    else sva_fail($sformatf("%m: AWADDR=%08h AWLEN=%0d AWSIZE=%0d AWBURST=%0d",
                            $sampled(awaddr), $sampled(awlen), $sampled(awsize), $sampled(awburst)));

  // DMA-REQ-005 a_one_descriptor_rd / _wr (addendum §23.3, §26). Intent: one
  // descriptor at a time, so a new burst carries the ID of the bursts still
  // outstanding. Failure: a different ID while bursts are outstanding.
  // Cover: c_ar_outst, c_aw_outst.
  a_one_descriptor_rd: assert property (@(posedge clk) disable iff (!rstn)
      arvalid && rd_out != 0 |-> arid == rd_id)
    else sva_fail($sformatf("%m: ARID=%0d while %0d read bursts with ID %0d are outstanding",
                            $sampled(arid), $sampled(rd_out), $sampled(rd_id)));
  a_one_descriptor_wr: assert property (@(posedge clk) disable iff (!rstn)
      awvalid && wr_out != 0 |-> awid == wr_id)
    else sva_fail($sformatf("%m: AWID=%0d while %0d write bursts with ID %0d are outstanding",
                            $sampled(awid), $sampled(wr_out), $sampled(wr_id)));

  // a_r_for_ar / a_b_for_aw (environment self-check). Intent: the memory
  // model answers only outstanding bursts, with their ID. Failure: an R beat
  // or B response with nothing outstanding or the wrong ID. Cover: c_r_hs, c_b_hs.
  a_r_for_ar: assert property (@(posedge clk) disable iff (!rstn)
      r_hs |-> rd_out != 0 && rid == rd_id)
    else sva_fail($sformatf("%m: R beat RID=%0d with %0d read bursts outstanding (ID %0d)",
                            $sampled(rid), $sampled(rd_out), $sampled(rd_id)));
  a_b_for_aw: assert property (@(posedge clk) disable iff (!rstn)
      b_hs |-> wr_out != 0 && bid == wr_id)
    else sva_fail($sformatf("%m: B response BID=%0d with %0d write bursts outstanding (ID %0d)",
                            $sampled(bid), $sampled(wr_out), $sampled(wr_id)));

  // DMA-REQ-007 a_bready_live / a_w_live (addendum §24.1, §9.3). Intent:
  // BREADY follows BVALID, and owed W beats are presented without a long
  // stall. Failure: BVALID waiting over BREADY_STALL_MAX cycles; beats owed
  // and none accepted for W_STALL_MAX cycles. Cover: c_w_stall.
  a_bready_live: assert property (@(posedge clk) disable iff (!rstn) b_stall <= BREADY_STALL_MAX)
    else sva_fail($sformatf("%m: BVALID waited %0d cycles for BREADY", $sampled(b_stall)));
  a_w_live: assert property (@(posedge clk) disable iff (!rstn) w_stall <= W_STALL_MAX)
    else sva_fail($sformatf("%m: %0d W beats owed, none accepted for %0d cycles (WVALID=%0b WREADY=%0b)",
                            $sampled(w_balance), $sampled(w_stall), $sampled(wvalid), $sampled(wready)));

  // DMA-REQ-017 (AXI A3.3.1 channel dependencies; MAS §5.1 AXI4 manager).
  // Intent: the manager must not wait for AWREADY before asserting WVALID;
  // a subordinate may legally hold AWREADY until it sees WVALID. The DMA
  // issues an AW only for data it already holds (§9.3, §7.3), so WVALID can
  // be offered. Failure: AWVALID has waited AW_W_DEP_MAX cycles for AWREADY
  // with WVALID low throughout (reported once per such
  // stall). Cover: c_aw_wait_no_w.
  // DMA-REQ-012 a_ch_irq_pulse (§8.1, §11.2; testplan D10). Intent: ch_irq[c]
  // is a one-cycle completion pulse, and a channel cannot complete again in
  // the next cycle (a new transfer needs its own bursts, or for a zero-length
  // start at least the start and grant). Failure: ch_irq[c] high in two
  // consecutive cycles. Cover: c_ch_irq.
  a_ch_irq_pulse: assert property (@(posedge clk) disable iff (!rstn) (ch_irq & $past(ch_irq)) == '0)
    else sva_fail($sformatf("a_ch_irq_pulse: ch_irq=%b high in two consecutive cycles (previous %b)",
                            ch_irq, $past(ch_irq)));
  c_ch_irq: cover property (@(posedge clk) disable iff (!rstn) ch_irq != '0);

  // Reported once per stall, on the cycle the wait reaches the bound.
  string m7;
  a_w_not_after_awready: assert property (@(posedge clk) disable iff (!rstn)
      aw_wait_no_w != AW_W_DEP_MAX)
    else begin
      m7 = $sformatf("a_w_not_after_awready: AWVALID has waited %0d cycles for AWREADY (AWADDR=%08h) with WVALID low: write data withheld until the address is accepted",
                     AW_W_DEP_MAX, awaddr);
      if (waive7) begin n_waived7++; sva_known7(m7); end
      else sva_fail(m7);
    end

  // DMA-REQ-014 a_reset_idle (§10, AXI4 reset rules). Intent: from the
  // first edge of a reset onward, the manager's VALID outputs are low.
  // Failure: ARVALID, AWVALID or WVALID high at a reset edge after the first.
  // Cover: c_reset_busy.
  a_reset_idle: assert property (@(posedge clk) disable iff (1'b0)
      !rstn && $past(!rstn) |-> !arvalid && !awvalid && !wvalid)
    else sva_fail($sformatf("%m: in reset ARVALID=%0b AWVALID=%0b WVALID=%0b",
                            $sampled(arvalid), $sampled(awvalid), $sampled(wvalid)));

  // ------------------------------------------------------ antecedent witnesses
  // cover action blocks do not run under this tool (toolchain.md rule 7), so
  // each antecedent also has a clocked counter printed at the end of the run.
  c_ar_stall:   cover property (@(posedge clk) disable iff (!rstn) arvalid && !arready);
  c_aw_stall:   cover property (@(posedge clk) disable iff (!rstn) awvalid && !awready);
  c_w_stall:    cover property (@(posedge clk) disable iff (!rstn) wvalid && !wready);
  // No B-wait cover: the RTL drives BREADY as a constant 1
  // (dma_axi_mm_engine.sv), so BVALID && !BREADY is unreachable.
  c_wlast:      cover property (@(posedge clk) disable iff (!rstn) w_hs && wlast);
  c_w_mid:      cover property (@(posedge clk) disable iff (!rstn) w_hs && !wlast);
  c_ar_outst:   cover property (@(posedge clk) disable iff (!rstn) arvalid && rd_out != 0);
  c_aw_outst:   cover property (@(posedge clk) disable iff (!rstn) awvalid && wr_out != 0);
  c_r_hs:       cover property (@(posedge clk) disable iff (!rstn) r_hs);
  c_b_hs:       cover property (@(posedge clk) disable iff (!rstn) b_hs);
  c_aw_wait_no_w: cover property (@(posedge clk) disable iff (!rstn) awvalid && !awready && !wvalid);
  c_w_before_aw: cover property (@(posedge clk) disable iff (!rstn) w_hs && aw_beats.size() == 0 && !aw_hs);
  c_reset_busy: cover property (@(posedge clk) !rstn && $past(rstn) && $past(rd_out != 0 || wr_out != 0));
  int unsigned n_ar_stall, n_aw_stall, n_w_stall, n_wlast, n_w_mid, n_multi_rd, n_multi_wr;
  int unsigned n_r_hs, n_b_hs, n_reset_cycles, n_reset_busy;
  always @(posedge clk) begin
    if (!rstn) n_reset_cycles <= n_reset_cycles + 1;
    if (!rstn && $past(rstn) && $past(rd_out != 0 || wr_out != 0)) n_reset_busy <= n_reset_busy + 1;
    if (rstn) begin
      if (arvalid && !arready) n_ar_stall <= n_ar_stall + 1;
      if (awvalid && !awready) n_aw_stall <= n_aw_stall + 1;
      if (wvalid && !wready)   n_w_stall  <= n_w_stall + 1;
      if (w_hs && wlast)       n_wlast    <= n_wlast + 1;
      if (w_hs && !wlast)      n_w_mid    <= n_w_mid + 1;
      if (arvalid && rd_out != 0) n_multi_rd <= n_multi_rd + 1;
      if (awvalid && wr_out != 0) n_multi_wr <= n_multi_wr + 1;
      if (r_hs) n_r_hs <= n_r_hs + 1;
      if (b_hs) n_b_hs <= n_b_hs + 1;
    end
  end
  final if (sva_silent) $display("DMA_SVA_SILENCED failures=%0d (+dma_sva_silent: assertion failures counted, not reported)", n_sva_silenced);
  final $display("DMA_SVA_COVER ar_stall=%0d aw_stall=%0d w_stall=%0d wlast=%0d w_mid=%0d ar_while_outstanding=%0d aw_while_outstanding=%0d r_hs=%0d b_hs=%0d w_before_aw=%0d reset_cycles=%0d reset_with_bursts=%0d waived007=%0d",
                 n_ar_stall, n_aw_stall, n_w_stall, n_wlast, n_w_mid, n_multi_rd, n_multi_wr,
                 n_r_hs, n_b_hs, n_w_ahead, n_reset_cycles, n_reset_busy, n_waived7);
endmodule
