`timescale 1ns/1ps
// Bench-side bridge from the serial_dp checker modules to the UVM report.
// The checkers stay free of UVM (srx_sva_report.svh: $error, a failure count
// and a message queue); this module, instantiated in tb_top only, watches each
// bound checker's count and reports every queued message as UVM_ERROR id
// SRX_SVA, so a checker failure fails the UVM test. It is not part of the
// checkers and `make sva-standalone` does not compile it.
module srx_sva_bridge;
  `define SRX_SVA_BRIDGE(P) \
    always @(P.sva_n_fail) \
      while (P.sva_msgs.size() > 0) uvm_pkg::uvm_report_error("SRX_SVA", P.sva_msgs.pop_front(), uvm_pkg::UVM_NONE);
  `SRX_SVA_BRIDGE(tb_top.dut.u_output_sva)
  `SRX_SVA_BRIDGE(tb_top.dut.u_timing_sva)
  `SRX_SVA_BRIDGE(tb_top.dut.u_fsm_sva)
  `SRX_SVA_BRIDGE(tb_top.dut.u_stop_sva)
  `SRX_SVA_BRIDGE(tb_top.dut.u_reset_sva)
  `SRX_SVA_BRIDGE(tb_top.dut.u_bitcount_sva)
  `SRX_SVA_BRIDGE(tb_top.dut.u_parity_path_sva)
  `SRX_SVA_BRIDGE(tb_top.dut.u_env_sva)
  `SRX_SVA_BRIDGE(tb_top.dut.p0.u_parity_sva)
  `undef SRX_SVA_BRIDGE
endmodule
