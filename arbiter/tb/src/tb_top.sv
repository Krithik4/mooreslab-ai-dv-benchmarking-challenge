`timescale 1ns/1ps
module tb_top;
  import uvm_pkg::*;
  import wrr_params_pkg::*;
  import wrr_pkg::*;

  logic clk;
  initial clk = 1'b0;
  always #5ns clk = ~clk;   // 100 MHz; the RTL's #2 flop delay fits well inside a cycle

  wrr_if vif (clk);
  // Debug-visible state (MAS §14.1), read from the DUT by name for the state
  // agent and scoreboard; nothing is driven into the DUT here.
  wrr_state_if svif (clk);
  assign svif.rst     = vif.rst;
  assign svif.pointer = dut.pointer_r;
  for (genvar i = 0; i < N; i++) begin : g_state
    assign svif.credit[i*CREDIT_W +: CREDIT_W]     = dut.credit_r[i];
    assign svif.prio[i*PRIORITY_W +: PRIORITY_W]   = dut.prio_reg[i];
  end

  weighted_round_robin #(
    .N(N), .PRIORITY_W(PRIORITY_W), .ID_BITS(ID_BITS), .CREDIT_W(CREDIT_W)
  ) dut (
    .clk     (clk),
    .rst     (vif.rst),
    .req     (vif.req),
    .ack     (vif.ack),
    .gnt_w   (vif.gnt_w),
    .gnt_id  (vif.gnt_id),
    .prio    (vif.prio),
    .prio_id (vif.prio_id),
    .prio_upt(vif.prio_upt)
  );

  // The checkers are bound by src/wrr_pin_sva_bind.sv (pin checker, to the DUT ports)
  // and src/wrr_sva_bind.sv (internal-state checker, into the DUT).

  initial begin
    if ($test$plusargs("trace")) begin
      $dumpfile("wave.vcd");
      $dumpvars(0, tb_top);
    end
    uvm_config_db#(virtual wrr_if)::set(null, "uvm_test_top", "vif", vif);
    uvm_config_db#(virtual wrr_state_if)::set(null, "uvm_test_top", "state_vif", svif);
    run_test();
  end
endmodule
