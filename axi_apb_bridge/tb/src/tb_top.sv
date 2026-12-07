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

// Protocol and bridge assertions (brg_sva.sv), bound to the DUT and connected
// through its own interface ports: every instance of axi2apb_bridge is
// checked, whatever testbench instantiates it. The RTL is not edited.
bind axi2apb_bridge brg_sva u_sva (
  .clk(axi4_lite.ACLK), .aresetn(axi4_lite.ARESETn),
  .awaddr(axi4_lite.AWADDR), .awvalid(axi4_lite.AWVALID), .awready(axi4_lite.AWREADY),
  .wdata(axi4_lite.WDATA), .wstrb(axi4_lite.WSTRB), .wvalid(axi4_lite.WVALID), .wready(axi4_lite.WREADY),
  .bresp(axi4_lite.BRESP), .bvalid(axi4_lite.BVALID), .bready(axi4_lite.BREADY),
  .araddr(axi4_lite.ARADDR), .arvalid(axi4_lite.ARVALID), .arready(axi4_lite.ARREADY),
  .rdata(axi4_lite.RDATA), .rresp(axi4_lite.RRESP), .rvalid(axi4_lite.RVALID), .rready(axi4_lite.RREADY),
  .paddr(apb3.PADDR), .psel(apb3.PSEL), .penable(apb3.PENABLE), .pwrite(apb3.PWRITE),
  .pwdata(apb3.PWDATA), .prdata(apb3.PRDATA), .pready(apb3.PREADY), .pslverr(apb3.PSLVERR)
);
