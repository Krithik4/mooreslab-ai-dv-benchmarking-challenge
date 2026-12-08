`timescale 1ns/1ps
// White-box checks on the engine's data FIFO (ref/rtl/dma_fifo.sv), bound to
// every dma_fifo instance from tb_top (`bind`; the RTL is not edited). They
// see the FIFO's own handshake, so a lost beat is reported where it is lost,
// not only later by the scoreboard's write-stream compare.
//
// Requirement: DMA-REQ-008 (the destination receives exactly the source
// bytes; MAS §6.4, §7.1, §9.3 "data FIFO"). The FIFO drops a write while it
// is full and ignores a read while it is empty, so either request is a lost or
// invented beat.
//
// Failures are UVM errors (id DMA_FIFO_SVA); with +define+DMA_SVA_STANDALONE
// they are plain $error. Covers are counted and printed at the end
// (DMA_FIFO_COVER), like DMA_SVA_COVER.
module dma_fifo_sva #(parameter int DEPTH = 64) (
  input logic clk,
  input logic rstn,
  input logic wr_en,
  input logic rd_en,
  input logic full,
  input logic empty,
  input logic [$clog2(DEPTH+1)-1:0] count
);
  int unsigned n_err;
  // +dma_sva_silent: as in dma_sva (scripts/mutate.py scoreboard-alone runs).
  bit          sva_silent = $test$plusargs("dma_sva_silent");
  function automatic void sva_fail(string msg);
    n_err++;
    if (sva_silent) return;
`ifdef DMA_SVA_STANDALONE
    $error("DMA_FIFO_SVA %s", msg);
`else
    uvm_pkg::uvm_report_error("DMA_FIFO_SVA", msg, uvm_pkg::UVM_NONE);
`endif
  endfunction

  // a_fifo_no_overflow. Intent: the engine never presents a beat to a full
  // FIFO (it must hold RREADY low, or not issue the read, instead). Failure:
  // wr_en while full: the beat is dropped (DMA-BUG-005). Cover: c_fifo_full.
  a_fifo_no_overflow: assert property (@(posedge clk) disable iff (!rstn) wr_en |-> !full)
    else sva_fail($sformatf("%m: write into a full FIFO (count=%0d of %0d): the beat is dropped", count, DEPTH));

  // a_fifo_no_underflow. Intent: the engine only pops a beat that is there.
  // Failure: rd_en while empty: a W beat would carry stale data.
  a_fifo_no_underflow: assert property (@(posedge clk) disable iff (!rstn) rd_en |-> !empty)
    else sva_fail($sformatf("%m: read from an empty FIFO (count=%0d)", count));

  // a_fifo_count_range. Intent: the occupancy never exceeds the depth.
  a_fifo_count_range: assert property (@(posedge clk) disable iff (!rstn) count <= DEPTH)
    else sva_fail($sformatf("%m: count=%0d exceeds the depth %0d", count, DEPTH));

  // Covers: the FIFO filled to its depth (reached by dma_fifo_fill_test, a
  // FIFO-sized transfer whose write side is held off), and a pop and a push
  // in the same cycle.
  c_fifo_full:    cover property (@(posedge clk) disable iff (!rstn) full);
  c_fifo_push_pop: cover property (@(posedge clk) disable iff (!rstn) wr_en && rd_en && !full && !empty);

  int unsigned n_full, n_push_pop, max_count;
  always @(posedge clk) if (rstn) begin
    if (full) n_full++;
    if (wr_en && rd_en && !full && !empty) n_push_pop++;
    if (count > max_count) max_count = count;
  end
  final $display("DMA_FIFO_COVER %m full_cycles=%0d push_pop=%0d max_count=%0d depth=%0d errors=%0d",
                 n_full, n_push_pop, max_count, DEPTH, n_err);
endmodule
