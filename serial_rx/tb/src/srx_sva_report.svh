// Failure reporting shared by the serial_dp checker modules (included inside
// each module body). By default the checkers are plain SystemVerilog with no
// UVM dependency: a failure is $error with the assertion path (%m) and the
// sampled operands. An environment that wants failures in its UVM report
// opts in with +define+SRX_SVA_UVM: this bench does (Makefile TBFLAGS), so a
// failure is UVM_ERROR id SRX_SVA and the end-of-test check fails the run.
// `make sva-standalone` compiles the nine checker modules, the tracker and
// the RTL in the default form, with no UVM package, in every evidence run
// (docs/results/sva_standalone.txt).
function automatic void sva_fail(string msg);
`ifdef SRX_SVA_UVM
  uvm_pkg::uvm_report_error("SRX_SVA", msg, uvm_pkg::UVM_NONE);
`else
  $error("SRX_SVA %s", msg);
`endif
endfunction
