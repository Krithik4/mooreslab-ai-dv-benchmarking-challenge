// Failure reporting shared by the serial_dp checker modules (included inside
// each module body). Failures are UVM_ERROR (id SRX_SVA) with the assertion
// path (%m) and the sampled operands, so the end-of-test check fails the run.
// Compiled with +define+SRX_SVA_STANDALONE the checkers need no UVM: failures
// become $error (same text). That build is checked in every evidence run:
// `make sva-standalone` compiles the nine checker modules, the tracker and
// the RTL alone, with no UVM package (docs/results/sva_standalone.txt), so
// the checkers can be bound into any other environment.
function automatic void sva_fail(string msg);
`ifdef SRX_SVA_STANDALONE
  $error("SRX_SVA %s", msg);
`else
  uvm_pkg::uvm_report_error("SRX_SVA", msg, uvm_pkg::UVM_NONE);
`endif
endfunction
