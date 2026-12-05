`timescale 1ns/1ps
// Passive tap on both buses. The supplied axi4lite_if/apb3_if have no clocking
// blocks and must not be edited, so tb_top wires every signal into this tap.
// Monitors and assertions sample through mon_cb (#1step: the values present
// just before each rising ACLK edge, i.e. what the DUT and the peers act on).
interface brg_tap_if (input logic clk);
  import brg_params_pkg::*;
  logic              aresetn;
  // AXI4-Lite
  logic [ADDR_W-1:0] awaddr;   logic awvalid, awready;
  logic [DATA_W-1:0] wdata;    logic [STRB_W-1:0] wstrb; logic wvalid, wready;
  logic [1:0]        bresp;    logic bvalid, bready;
  logic [ADDR_W-1:0] araddr;   logic arvalid, arready;
  logic [DATA_W-1:0] rdata;    logic [1:0] rresp; logic rvalid, rready;
  // APB3
  logic [ADDR_W-1:0] paddr;    logic psel, penable, pwrite;
  logic [DATA_W-1:0] pwdata, prdata;
  logic              pready, pslverr;

  clocking mon_cb @(posedge clk);
    default input #1step;
    input aresetn,
          awaddr, awvalid, awready, wdata, wstrb, wvalid, wready,
          bresp, bvalid, bready, araddr, arvalid, arready, rdata, rresp, rvalid, rready,
          paddr, psel, penable, pwrite, pwdata, prdata, pready, pslverr;
  endclocking
endinterface
