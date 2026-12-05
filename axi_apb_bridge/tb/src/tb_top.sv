`timescale 1ns/1ps
module tb_top;
  import uvm_pkg::*;
  import brg_params_pkg::*;
  import brg_pkg::*;

  logic clk;
  initial clk = 1'b0;
  always #5ns clk = ~clk;   // ACLK = PCLK (single clock domain, MAS §4.1)

  brg_rst_if rst (clk);
  initial rst.aresetn = 1'b0;

  axi4lite_if #(.ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DATA_W)) axi (.ACLK(clk), .ARESETn(rst.aresetn));
  apb3_if     #(.ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DATA_W)) apb (.PCLK(clk), .PRESETn(rst.aresetn));

  axi2apb_bridge #(.ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DATA_W)) dut (
    .axi4_lite(axi.slave),
    .apb3     (apb.master)
  );

  // Passive tap for monitors and assertions.
  brg_tap_if tap (clk);
  assign tap.aresetn = rst.aresetn;
  assign tap.awaddr = axi.AWADDR;  assign tap.awvalid = axi.AWVALID; assign tap.awready = axi.AWREADY;
  assign tap.wdata  = axi.WDATA;   assign tap.wstrb   = axi.WSTRB;   assign tap.wvalid  = axi.WVALID;
  assign tap.wready = axi.WREADY;
  assign tap.bresp  = axi.BRESP;   assign tap.bvalid  = axi.BVALID;  assign tap.bready  = axi.BREADY;
  assign tap.araddr = axi.ARADDR;  assign tap.arvalid = axi.ARVALID; assign tap.arready = axi.ARREADY;
  assign tap.rdata  = axi.RDATA;   assign tap.rresp   = axi.RRESP;   assign tap.rvalid  = axi.RVALID;
  assign tap.rready = axi.RREADY;
  assign tap.paddr  = apb.PADDR;   assign tap.psel    = apb.PSEL;    assign tap.penable = apb.PENABLE;
  assign tap.pwrite = apb.PWRITE;  assign tap.pwdata  = apb.PWDATA;  assign tap.prdata  = apb.PRDATA;
  assign tap.pready = apb.PREADY;  assign tap.pslverr = apb.PSLVERR;

  brg_sva u_sva (
    .clk(clk), .aresetn(tap.aresetn),
    .awaddr(tap.awaddr), .awvalid(tap.awvalid), .awready(tap.awready),
    .wdata(tap.wdata), .wstrb(tap.wstrb), .wvalid(tap.wvalid), .wready(tap.wready),
    .bresp(tap.bresp), .bvalid(tap.bvalid), .bready(tap.bready),
    .araddr(tap.araddr), .arvalid(tap.arvalid), .arready(tap.arready),
    .rdata(tap.rdata), .rresp(tap.rresp), .rvalid(tap.rvalid), .rready(tap.rready),
    .paddr(tap.paddr), .psel(tap.psel), .penable(tap.penable), .pwrite(tap.pwrite),
    .pwdata(tap.pwdata), .prdata(tap.prdata), .pready(tap.pready), .pslverr(tap.pslverr)
  );

  initial begin
    if ($test$plusargs("trace")) begin
      $dumpfile("wave.vcd");
      $dumpvars(0, tb_top);
    end
    uvm_config_db#(virtual axi4lite_if #(.ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DATA_W)))::set(null, "uvm_test_top", "axi_vif", axi);
    uvm_config_db#(virtual apb3_if #(.ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DATA_W)))::set(null, "uvm_test_top", "apb_vif", apb);
    uvm_config_db#(virtual brg_tap_if)::set(null, "uvm_test_top", "tap", tap);
    uvm_config_db#(virtual brg_rst_if)::set(null, "uvm_test_top", "rst", rst);
    run_test();
  end
endmodule
