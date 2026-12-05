`timescale 1ns/1ps
module tb_top;
  import uvm_pkg::*;
  import srx_pkg::*;

  logic clk;
  initial clk = 1'b0;
  always #5ns clk = ~clk;

  srx_if vif (clk);

  serial_dp dut (
    .clk     (clk),
    .in      (vif.in),
    .reset   (vif.reset),
    .out_byte(vif.out_byte),
    .done    (vif.done)
  );

  bind serial_dp srx_sva u_srx_sva (.*);

  initial begin
    if ($test$plusargs("trace")) begin
      $dumpfile("wave.vcd");
      $dumpvars(0, tb_top);
    end
    uvm_config_db#(virtual srx_if)::set(null, "uvm_test_top", "vif", vif);
    run_test();
  end
endmodule
