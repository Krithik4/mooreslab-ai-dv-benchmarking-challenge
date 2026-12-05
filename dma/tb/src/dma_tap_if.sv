`timescale 1ns/1ps
// Passive tap on every DMA boundary signal (the supplied AXI4_if/APB_if have no
// clocking blocks and are not edited). mon_cb samples with #1step: the values
// present just before each rising edge.
interface dma_tap_if (input logic clk);
  import dma_params_pkg::*;
  logic                rstn;
  // APB
  logic                psel, penable, pwrite, pready;
  logic [11:0]         paddr;
  logic [31:0]         pwdata, prdata;
  // AXI4 (DMA is the manager)
  logic [ID_W-1:0]     awid;   logic [ADDR_W-1:0] awaddr; logic [7:0] awlen; logic [2:0] awsize;
  logic [1:0]          awburst; logic awvalid, awready;
  logic [DATA_W-1:0]   wdata;  logic [BYTES-1:0] wstrb; logic wlast, wvalid, wready;
  logic [ID_W-1:0]     bid;    logic [1:0] bresp; logic bvalid, bready;
  logic [ID_W-1:0]     arid;   logic [ADDR_W-1:0] araddr; logic [7:0] arlen; logic [2:0] arsize;
  logic [1:0]          arburst; logic arvalid, arready;
  logic [ID_W-1:0]     rid;    logic [DATA_W-1:0] rdata; logic [1:0] rresp; logic rlast, rvalid, rready;
  // Side band
  logic [N_CH-1:0]     ch_sync, ch_irq;
  logic                dma_irq;

  clocking mon_cb @(posedge clk);
    default input #1step;
    input rstn, psel, penable, pwrite, pready, paddr, pwdata, prdata,
          awid, awaddr, awlen, awsize, awburst, awvalid, awready,
          wdata, wstrb, wlast, wvalid, wready, bid, bresp, bvalid, bready,
          arid, araddr, arlen, arsize, arburst, arvalid, arready,
          rid, rdata, rresp, rlast, rvalid, rready, ch_sync, ch_irq, dma_irq;
  endclocking
endinterface
