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

  // White-box probes and assertions all attach by bind to the module type,
  // never by hierarchical assigns here: srx_state_if (FSM state register and
  // parity-checker output, for the state agent) and srx_dp_if (data-bit
  // counter and parity-checker input, reset and output, for the datapath
  // agent) bind into serial_dp as u_srx_state_if and u_srx_dp_if;
  // srx_output_sva, srx_timing_sva, srx_fsm_sva, srx_stop_sva, srx_reset_sva,
  // srx_bitcount_sva, srx_parity_path_sva and srx_env_sva bind into
  // serial_dp; srx_parity_sva binds into parity. The checkers report with
  // $error only; srx_sva_bridge turns their failures into UVM errors.
  srx_sva_bridge u_sva_bridge ();

  initial begin
    if ($test$plusargs("trace")) begin
      $dumpfile("wave.vcd");
      $dumpvars(0, tb_top);
    end
    uvm_config_db#(virtual srx_if)::set(null, "uvm_test_top", "vif", vif);
    uvm_config_db#(virtual srx_state_if)::set(null, "uvm_test_top", "state_vif", dut.u_srx_state_if);
    uvm_config_db#(virtual srx_dp_if)::set(null, "uvm_test_top", "dp_vif", dut.u_srx_dp_if);
    run_test();
  end

  // FCOV lines of any collector no UVM phase printed (srx_fcov_registry).
  final srx_pkg::srx_fcov_final();
endmodule
