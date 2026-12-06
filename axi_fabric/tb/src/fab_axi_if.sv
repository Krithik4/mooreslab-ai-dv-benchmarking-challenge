`timescale 1ns/1ps
// One AXI4 port of the fabric, at the widest data/ID width; tb_top connects
// the port's real bits (narrower ports leave the upper bits unused).
// Drivers change signals 1 ns after a rising edge (blocking assignments from
// the agents); monitors and assertions sample with mon_cb (#1step).
interface fab_axi_if (input logic clk);
  import fab_params_pkg::*;
  logic rst;
  logic [M_ID_W-1:0] awid;  logic [ADDR_W-1:0] awaddr; logic [7:0] awlen; logic [2:0] awsize;
  logic [1:0] awburst; logic awlock; logic [3:0] awcache; logic [2:0] awprot; logic [3:0] awqos;
  logic awvalid, awready;
  logic [MAX_DW-1:0] wdata; logic [MAX_SB-1:0] wstrb; logic wlast, wvalid, wready;
  logic [M_ID_W-1:0] bid;   logic [1:0] bresp; logic bvalid, bready;
  logic [M_ID_W-1:0] arid;  logic [ADDR_W-1:0] araddr; logic [7:0] arlen; logic [2:0] arsize;
  logic [1:0] arburst; logic arlock; logic [3:0] arcache; logic [2:0] arprot; logic [3:0] arqos;
  logic arvalid, arready;
  logic [M_ID_W-1:0] rid;   logic [MAX_DW-1:0] rdata; logic [1:0] rresp; logic rlast, rvalid, rready;

  clocking mon_cb @(posedge clk);
    default input #1step;
    input rst, awid, awaddr, awlen, awsize, awburst, awlock, awcache, awprot, awqos, awvalid, awready,
          wdata, wstrb, wlast, wvalid, wready, bid, bresp, bvalid, bready,
          arid, araddr, arlen, arsize, arburst, arlock, arcache, arprot, arqos, arvalid, arready,
          rid, rdata, rresp, rlast, rvalid, rready;
  endclocking
endinterface

// Reset control (MAS §5.4: synchronous, active-high). Reset changes on the
// falling clock edge, so the agents (which react to the level at once) have
// all VALIDs low before the first rising edge that samples it, and the first
// edge after release sees it low.
interface fab_ctl_if (input logic clk);
  logic rst = 1'b1;
  int unsigned n_resets;
  task automatic reset(int unsigned cycles);
    @(negedge clk);
    rst = 1'b1;
    n_resets++;
    repeat (cycles) @(posedge clk);
    @(negedge clk);
    rst = 1'b0;
  endtask
endinterface
