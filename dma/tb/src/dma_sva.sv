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
  input logic [ID_W-1:0] rid, input logic rvalid, rready, rlast
);
  // Liveness bounds (cycles). The DMA asserts BREADY whenever it can accept
  // a response (addendum §24.1) and issues an AW only for data it already
  // holds (§9.3), so W beats follow without a long stall.
  localparam int unsigned W_STALL_MAX     = 32;
  localparam int unsigned BREADY_STALL_MAX = 8;

  function automatic void sva_fail(string msg);
    uvm_pkg::uvm_report_error("DMA_SVA", msg, uvm_pkg::UVM_NONE);
  endfunction

  wire ar_hs = arvalid && arready, aw_hs = awvalid && awready, w_hs = wvalid && wready;
  wire r_hs = rvalid && rready, b_hs = bvalid && bready;

  // ------------------------------------------------------------ bookkeeping
  // Outstanding bursts per direction, the ID they carry, and the beat count
  // of each accepted AW burst (W beats are matched to AW bursts in order).
  int unsigned rd_out, wr_out;          // AR accepted, last R not seen / AW accepted, B not seen
  logic [ID_W-1:0] rd_id, wr_id;
  int unsigned aw_beats[$];             // beats still owed per AW burst, oldest first
  int unsigned w_in_burst;              // W beats seen of aw_beats[0]
  int unsigned w_owed;                  // W beats owed over all accepted AW bursts
  int unsigned w_stall, b_stall;
  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
      rd_out <= 0; wr_out <= 0; w_owed <= 0; w_in_burst <= 0; w_stall <= 0; b_stall <= 0;
      aw_beats.delete();
    end else begin
      rd_out <= rd_out + 32'(ar_hs) - 32'(r_hs && rlast);
      wr_out <= wr_out + 32'(aw_hs) - 32'(b_hs);
      if (ar_hs) rd_id <= arid;
      if (aw_hs) wr_id <= awid;
      w_owed <= w_owed + (aw_hs ? 32'(awlen) + 1 : 0) - 32'(w_hs && w_owed != 0);
      if (w_hs && aw_beats.size() != 0) begin
        if (w_in_burst + 1 == aw_beats[0]) begin void'(aw_beats.pop_front()); w_in_burst <= 0; end
        else w_in_burst <= w_in_burst + 1;
      end
      if (aw_hs) aw_beats.push_back(32'(awlen) + 1);
      w_stall <= (w_owed != 0 && !w_hs) ? w_stall + 1 : 0;
      b_stall <= (bvalid && !bready) ? b_stall + 1 : 0;
    end
  end
  wire       w_has_aw   = aw_beats.size() != 0;
  wire       w_is_last  = w_has_aw && (w_in_burst + 1 == aw_beats[0]);

  // ------------------------------------------------------ AXI4 handshakes
  // DMA-REQ-007: VALID held, payload stable, until READY.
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

  // DMA-REQ-006 (§5.1, §15, §17.2): INCR, full width, <= MAX_BURST_BEATS, no 4 KB crossing.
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

  // DMA-REQ-007: WLAST exactly on the last beat of the oldest AW burst, and
  // no W beat beyond the beats the accepted AW bursts announced.
  a_wlast: assert property (@(posedge clk) disable iff (!rstn)
      w_hs && w_has_aw |-> wlast == w_is_last)
    else sva_fail($sformatf("%m: WLAST=%0b on beat %0d of a %0d-beat burst",
                            $sampled(wlast), $sampled(w_in_burst) + 1, aw_beats[0]));
  a_w_beats: assert property (@(posedge clk) disable iff (!rstn)
      w_hs |-> w_owed != 0)
    else sva_fail($sformatf("%m: W beat (WLAST=%0b) with no beat owed to an accepted AW burst", $sampled(wlast)));

  // DMA-REQ-005 (addendum §23.3, §26): one descriptor at a time, so a new
  // burst carries the ID of the bursts still outstanding.
  a_one_descriptor_rd: assert property (@(posedge clk) disable iff (!rstn)
      arvalid && rd_out != 0 |-> arid == rd_id)
    else sva_fail($sformatf("%m: ARID=%0d while %0d read bursts with ID %0d are outstanding",
                            $sampled(arid), $sampled(rd_out), $sampled(rd_id)));
  a_one_descriptor_wr: assert property (@(posedge clk) disable iff (!rstn)
      awvalid && wr_out != 0 |-> awid == wr_id)
    else sva_fail($sformatf("%m: AWID=%0d while %0d write bursts with ID %0d are outstanding",
                            $sampled(awid), $sampled(wr_out), $sampled(wr_id)));

  // Environment self-check: the memory model answers only outstanding bursts,
  // with their ID.
  a_r_for_ar: assert property (@(posedge clk) disable iff (!rstn)
      r_hs |-> rd_out != 0 && rid == rd_id)
    else sva_fail($sformatf("%m: R beat RID=%0d with %0d read bursts outstanding (ID %0d)",
                            $sampled(rid), $sampled(rd_out), $sampled(rd_id)));
  a_b_for_aw: assert property (@(posedge clk) disable iff (!rstn)
      b_hs |-> wr_out != 0 && bid == wr_id)
    else sva_fail($sformatf("%m: B response BID=%0d with %0d write bursts outstanding (ID %0d)",
                            $sampled(bid), $sampled(wr_out), $sampled(wr_id)));

  // DMA-REQ-007 liveness (addendum §24.1, §9.3): BREADY follows BVALID, and
  // owed W beats are presented without a long stall.
  a_bready_live: assert property (@(posedge clk) disable iff (!rstn) b_stall <= BREADY_STALL_MAX)
    else sva_fail($sformatf("%m: BVALID waited %0d cycles for BREADY", $sampled(b_stall)));
  a_w_live: assert property (@(posedge clk) disable iff (!rstn) w_stall <= W_STALL_MAX)
    else sva_fail($sformatf("%m: %0d W beats owed, none accepted for %0d cycles (WVALID=%0b WREADY=%0b)",
                            $sampled(w_owed), $sampled(w_stall), $sampled(wvalid), $sampled(wready)));

  // DMA-REQ-014 (§10, AXI4 reset rules): from the first edge of a reset
  // onward, the manager's VALID outputs are low.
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
  c_reset_busy: cover property (@(posedge clk) !rstn && $past(rstn) && $past(rd_out != 0 || wr_out != 0));
  int unsigned n_ar_stall, n_aw_stall, n_w_stall, n_wlast, n_w_mid, n_multi_rd, n_multi_wr;
  int unsigned n_r_hs, n_b_hs, n_reset_cycles, n_reset_busy, n_w_without_aw;
  always @(posedge clk) begin
    if (!rstn) n_reset_cycles <= n_reset_cycles + 1;
    if (!rstn && $past(rstn) && $past(rd_out != 0 || wr_out != 0)) n_reset_busy <= n_reset_busy + 1;
    if (rstn) begin
      if (arvalid && !arready) n_ar_stall <= n_ar_stall + 1;
      if (awvalid && !awready) n_aw_stall <= n_aw_stall + 1;
      if (wvalid && !wready)   n_w_stall  <= n_w_stall + 1;
      if (w_hs && wlast)       n_wlast    <= n_wlast + 1;
      if (w_hs && !wlast)      n_w_mid    <= n_w_mid + 1;
      if (w_hs && !w_has_aw)   n_w_without_aw <= n_w_without_aw + 1;
      if (arvalid && rd_out != 0) n_multi_rd <= n_multi_rd + 1;
      if (awvalid && wr_out != 0) n_multi_wr <= n_multi_wr + 1;
      if (r_hs) n_r_hs <= n_r_hs + 1;
      if (b_hs) n_b_hs <= n_b_hs + 1;
    end
  end
  final $display("DMA_SVA_COVER ar_stall=%0d aw_stall=%0d w_stall=%0d wlast=%0d w_mid=%0d ar_while_outstanding=%0d aw_while_outstanding=%0d r_hs=%0d b_hs=%0d w_without_aw=%0d reset_cycles=%0d reset_with_bursts=%0d",
                 n_ar_stall, n_aw_stall, n_w_stall, n_wlast, n_w_mid, n_multi_rd, n_multi_wr,
                 n_r_hs, n_b_hs, n_w_without_aw, n_reset_cycles, n_reset_busy);
endmodule
