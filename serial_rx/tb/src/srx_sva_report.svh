// Failure reporting shared by the serial_dp checker modules (included inside
// each module body). Failures are UVM_ERROR (id SRX_SVA) with the assertion
// path (%m) and the sampled operands, so the end-of-test check fails the run.
// Compiled with +define+SRX_SVA_STANDALONE the checkers need no UVM: failures
// become $error and the waived signature a $warning (same text).
function automatic void sva_fail(string msg);
`ifdef SRX_SVA_STANDALONE
  $error("SRX_SVA %s", msg);
`else
  uvm_pkg::uvm_report_error("SRX_SVA", msg, uvm_pkg::UVM_NONE);
`endif
endfunction
function automatic void sva_waived(string msg);
`ifdef SRX_SVA_STANDALONE
  $warning("SRX_WAIVED_BUG_001 %s", msg);
`else
  uvm_pkg::uvm_report_warning("SRX_WAIVED_BUG_001", msg, uvm_pkg::UVM_NONE);
`endif
endfunction
