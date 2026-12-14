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

  // Read-only view of the FSM state register and the parity checker for
  // the state agent (srx_state_if.sv).
  srx_state_if svif (clk);
  assign svif.state      = dut.state;
  assign svif.odd_parity = dut.odd_parity;
  assign svif.reset      = dut.reset;

  // Read-only view of the data-bit counter and the parity checker's input,
  // reset and output for the datapath agent (srx_dp_if.sv).
  srx_dp_if dpif (clk);
  assign dpif.reset        = dut.reset;
  assign dpif.in           = dut.in;
  assign dpif.state        = dut.state;
  assign dpif.bit_count    = dut.bit_count;
  assign dpif.parity_in    = dut.parity_in;
  assign dpif.parity_reset = dut.parity_reset;
  assign dpif.odd_parity   = dut.odd_parity;

  // Assertions: srx_output_sva, srx_timing_sva, srx_fsm_sva, srx_stop_sva,
  // srx_reset_sva, srx_bitcount_sva and srx_parity_path_sva each bind
  // themselves to serial_dp; srx_parity_sva binds itself to parity.

  initial begin
    if ($test$plusargs("trace")) begin
      $dumpfile("wave.vcd");
      $dumpvars(0, tb_top);
    end
    uvm_config_db#(virtual srx_if)::set(null, "uvm_test_top", "vif", vif);
    uvm_config_db#(virtual srx_state_if)::set(null, "uvm_test_top", "state_vif", svif);
    uvm_config_db#(virtual srx_dp_if)::set(null, "uvm_test_top", "dp_vif", dpif);
    run_test();
  end
endmodule
