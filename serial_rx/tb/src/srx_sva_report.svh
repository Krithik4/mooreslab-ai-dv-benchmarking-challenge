// Failure reporting shared by the serial_dp checker modules (included inside
// each module body). The checkers are plain SystemVerilog with no UVM
// dependency: a failure is $error with the assertion path (%m) and the
// sampled operands. Each failure is also counted (sva_n_fail) and its message
// queued (sva_msgs), so an environment can pick failures up from outside the
// checker without changing it: this bench's srx_sva_bridge (bound in tb_top)
// turns each queued message into a UVM_ERROR, id SRX_SVA, and the runs pass
// +verilator+error+limit so a $error does not stop the simulation before the
// end-of-test report. `make sva-standalone` compiles the nine checker modules,
// the tracker and the RTL with no UVM package and no bridge, in every
// evidence run (docs/results/sva_standalone.txt).
int unsigned sva_n_fail;   // failures so far
string       sva_msgs[$];  // messages a bridge has not taken yet
function automatic void sva_fail(string msg);
  $error("SRX_SVA %s", msg);
  sva_msgs.push_back(msg);
  sva_n_fail++;
endfunction
