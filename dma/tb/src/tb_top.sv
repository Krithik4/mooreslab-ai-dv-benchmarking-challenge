`timescale 1ns/1ps
module tb_top;
  import uvm_pkg::*;
  import dma_params_pkg::*;
  import dma_pkg::*;

  logic clk;
  initial clk = 1'b0;
  always #5ns clk = ~clk;

  dma_sync_if ctl (clk);
  // Power-on reset as a falling edge at 1 ps: the RTL's flops reset on
  // `negedge rstn` (asynchronous), and a 2-state simulator sees no edge on a
  // signal that starts at 0 (a 4-state one sees X->0). Without the edge, state
  // keeps its power-up value until the first clock (make xinit shows this:
  // a_reset_idle at the first edge). Nothing samples rstn before that edge.
  initial begin ctl.rstn = 1'b1; ctl.ch_sync = '0; #1ps ctl.rstn = 1'b0; end

  AXI4_if #(.ADDR_W(ADDR_W), .DATA_W(DATA_W), .ID_W(ID_W)) axi ();
  APB_if apb ();
  assign axi.ACLK = clk;  assign axi.ARESETn = ctl.rstn;
  assign apb.Pclk = clk;  assign apb.Presetn = ctl.rstn;

  logic [N_CH-1:0] ch_irq;
  logic            dma_irq;

  dma #(.N_CH(N_CH), .AXI_ADDR_W(ADDR_W), .AXI_DATA_W(DATA_W)) dut (
    .clk(clk), .rstn(ctl.rstn), .axi(axi), .apb(apb),
    .ch_sync_i(ctl.ch_sync), .ch_irq(ch_irq), .dma_irq(dma_irq)
  );

  dma_tap_if tap (clk);
  assign tap.rstn = ctl.rstn;
  assign tap.psel = apb.Psel; assign tap.penable = apb.Penable; assign tap.pwrite = apb.Pwrite;
  assign tap.pready = apb.Pready; assign tap.paddr = apb.Paddr; assign tap.pwdata = apb.Pwdata;
  assign tap.prdata = apb.Prdata;
  assign tap.awid = axi.AWID; assign tap.awaddr = axi.AWADDR; assign tap.awlen = axi.AWLEN;
  assign tap.awsize = axi.AWSIZE; assign tap.awburst = axi.AWBURST; assign tap.awvalid = axi.AWVALID;
  assign tap.awready = axi.AWREADY;
  assign tap.wdata = axi.WDATA; assign tap.wstrb = axi.WSTRB; assign tap.wlast = axi.WLAST;
  assign tap.wvalid = axi.WVALID; assign tap.wready = axi.WREADY;
  assign tap.bid = axi.BID; assign tap.bresp = axi.BRESP; assign tap.bvalid = axi.BVALID; assign tap.bready = axi.BREADY;
  assign tap.arid = axi.ARID; assign tap.araddr = axi.ARADDR; assign tap.arlen = axi.ARLEN;
  assign tap.arsize = axi.ARSIZE; assign tap.arburst = axi.ARBURST; assign tap.arvalid = axi.ARVALID;
  assign tap.arready = axi.ARREADY;
  assign tap.rid = axi.RID; assign tap.rdata = axi.RDATA; assign tap.rresp = axi.RRESP;
  assign tap.rlast = axi.RLAST; assign tap.rvalid = axi.RVALID; assign tap.rready = axi.RREADY;
  assign tap.ch_sync = ctl.ch_sync; assign tap.ch_irq = ch_irq; assign tap.dma_irq = dma_irq;

  dma_sva u_sva (
    .clk(clk), .rstn(ctl.rstn),
    .awid(tap.awid), .awaddr(tap.awaddr), .awlen(tap.awlen), .awsize(tap.awsize), .awburst(tap.awburst),
    .awvalid(tap.awvalid), .awready(tap.awready),
    .wdata(tap.wdata), .wstrb(tap.wstrb), .wlast(tap.wlast), .wvalid(tap.wvalid), .wready(tap.wready),
    .bid(tap.bid), .bvalid(tap.bvalid), .bready(tap.bready),
    .arid(tap.arid), .araddr(tap.araddr), .arlen(tap.arlen), .arsize(tap.arsize), .arburst(tap.arburst),
    .arvalid(tap.arvalid), .arready(tap.arready),
    .rid(tap.rid), .rvalid(tap.rvalid), .rready(tap.rready), .rlast(tap.rlast),
    .ch_irq(tap.ch_irq)
  );

  initial begin
    if ($test$plusargs("trace")) begin
      $dumpfile("wave.vcd");
      $dumpvars(0, tb_top);
    end
    uvm_config_db#(virtual AXI4_if #(.ADDR_W(ADDR_W), .DATA_W(DATA_W), .ID_W(ID_W)))::set(null, "uvm_test_top", "axi_vif", axi);
    uvm_config_db#(virtual APB_if)::set(null, "uvm_test_top", "apb_vif", apb);
    uvm_config_db#(virtual dma_sync_if)::set(null, "uvm_test_top", "sync_vif", ctl);
    uvm_config_db#(virtual dma_tap_if)::set(null, "uvm_test_top", "tap", tap);
    run_test();
  end
endmodule

// White-box FIFO checks (dma_fifo_sva.sv), bound to every data FIFO instance.
bind dma_fifo dma_fifo_sva #(.DEPTH(DEPTH)) u_fifo_sva (
  .clk(clk), .rstn(rstn), .wr_en(wr_en), .rd_en(rd_en), .full(full), .empty(empty), .count(count)
);
