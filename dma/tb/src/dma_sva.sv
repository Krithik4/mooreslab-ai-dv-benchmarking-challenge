`timescale 1ns/1ps
// AXI4 manager-side protocol assertions on the DMA's AXI port, plus the
// single-descriptor rule (addendum §23.3/§26). Instantiated on the tap.
// Failures are UVM_ERRORs (id DMA_SVA).
module dma_sva import dma_params_pkg::*; (
  input logic clk, rstn,
  input logic [ID_W-1:0] awid, input logic [ADDR_W-1:0] awaddr, input logic [7:0] awlen,
  input logic [2:0] awsize, input logic [1:0] awburst, input logic awvalid, awready,
  input logic [DATA_W-1:0] wdata, input logic [BYTES-1:0] wstrb, input logic wlast, wvalid, wready,
  input logic bvalid, bready,
  input logic [ID_W-1:0] arid, input logic [ADDR_W-1:0] araddr, input logic [7:0] arlen,
  input logic [2:0] arsize, input logic [1:0] arburst, input logic arvalid, arready,
  input logic [ID_W-1:0] rid, input logic rvalid, rready, rlast
);
  function automatic void sva_fail(string msg);
    uvm_pkg::uvm_report_error("DMA_SVA", msg, uvm_pkg::UVM_NONE);
  endfunction

  // DMA-REQ-012 (AXI4 handshake rules): VALID held until READY, payload stable.
  a_ar_hold: assert property (@(posedge clk) disable iff (!rstn)
      (arvalid && !arready) |=> (arvalid && $stable(araddr) && $stable(arlen) && $stable(arid) && $stable(arsize) && $stable(arburst)))
    else sva_fail("a_ar_hold: AR changed before ARREADY");
  a_aw_hold: assert property (@(posedge clk) disable iff (!rstn)
      (awvalid && !awready) |=> (awvalid && $stable(awaddr) && $stable(awlen) && $stable(awid) && $stable(awsize) && $stable(awburst)))
    else sva_fail("a_aw_hold: AW changed before AWREADY");
  a_w_hold: assert property (@(posedge clk) disable iff (!rstn)
      (wvalid && !wready) |=> (wvalid && $stable(wdata) && $stable(wstrb) && $stable(wlast)))
    else sva_fail("a_w_hold: W changed before WREADY");
  // DMA-REQ-006/007 (§17.2, §15): legal burst shape on issue.
  a_ar_shape: assert property (@(posedge clk) disable iff (!rstn)
      arvalid |-> (arburst == 2'b01 && arsize == 3'($clog2(BYTES)) && 32'(arlen) < MAX_BURST_BEATS &&
                   (32'(araddr % 4096) + (32'(arlen) + 1) * BYTES <= 4096)))
    else sva_fail($sformatf("a_ar_shape: ARADDR=%08h ARLEN=%0d", araddr, arlen));
  a_aw_shape: assert property (@(posedge clk) disable iff (!rstn)
      awvalid |-> (awburst == 2'b01 && awsize == 3'($clog2(BYTES)) && 32'(awlen) < MAX_BURST_BEATS &&
                   (32'(awaddr % 4096) + (32'(awlen) + 1) * BYTES <= 4096)))
    else sva_fail($sformatf("a_aw_shape: AWADDR=%08h AWLEN=%0d", awaddr, awlen));

  // Outstanding-burst bookkeeping for the single-descriptor rule.
  int unsigned rd_out, wr_out;
  logic [ID_W-1:0] rd_id, wr_id;
  always_ff @(posedge clk) begin
    if (!rstn) begin rd_out <= 0; wr_out <= 0; end
    else begin
      rd_out <= rd_out + 32'(arvalid && arready) - 32'(rvalid && rready && rlast);
      wr_out <= wr_out + 32'(awvalid && awready) - 32'(bvalid && bready);
      if (arvalid && arready) rd_id <= arid;
      if (awvalid && awready) wr_id <= awid;
    end
  end
  // DMA-REQ-013 (addendum §23.3): one descriptor at a time, so a new burst
  // carries the ID of the bursts still outstanding.
  a_one_descriptor_rd: assert property (@(posedge clk) disable iff (!rstn)
      (arvalid && rd_out != 0) |-> arid == rd_id)
    else sva_fail("a_one_descriptor_rd: read burst of another channel while bursts are outstanding");
  a_one_descriptor_wr: assert property (@(posedge clk) disable iff (!rstn)
      (awvalid && wr_out != 0) |-> awid == wr_id)
    else sva_fail("a_one_descriptor_wr: write burst of another channel while bursts are outstanding");
  // Responses always accepted (addendum §24.1: BREADY when able).
  a_no_response_without_burst: assert property (@(posedge clk) disable iff (!rstn)
      ((rvalid && rready) |-> rd_out != 0) and ((bvalid && bready) |-> wr_out != 0))
    else sva_fail("a_no_response_without_burst: response with no outstanding burst");

  // Antecedent counters (cover action blocks are not executed by this tool).
  c_ar_stall: cover property (@(posedge clk) disable iff (!rstn) arvalid && !arready);
  c_w_stall:  cover property (@(posedge clk) disable iff (!rstn) wvalid && !wready);
  int unsigned n_ar_stall, n_aw_stall, n_w_stall, n_multi_rd, n_multi_wr;
  always @(posedge clk) if (rstn) begin
    if (arvalid && !arready) n_ar_stall <= n_ar_stall + 1;
    if (awvalid && !awready) n_aw_stall <= n_aw_stall + 1;
    if (wvalid && !wready)   n_w_stall  <= n_w_stall + 1;
    if (arvalid && rd_out != 0) n_multi_rd <= n_multi_rd + 1;
    if (awvalid && wr_out != 0) n_multi_wr <= n_multi_wr + 1;
  end
  final $display("DMA_SVA_COVER ar_stall=%0d aw_stall=%0d w_stall=%0d ar_while_outstanding=%0d aw_while_outstanding=%0d",
                 n_ar_stall, n_aw_stall, n_w_stall, n_multi_rd, n_multi_wr);
endmodule
