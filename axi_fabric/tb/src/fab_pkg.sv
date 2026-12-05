`timescale 1ns/1ps
package fab_pkg;
  import uvm_pkg::*;
`ifndef UVM_MACROS_SVH
  `include "uvm_macros.svh"
`endif
  import fab_params_pkg::*;

  `include "fab_types.svh"
  `include "fab_agents.svh"
  `include "fab_coverage.svh"
  `include "fab_scoreboard.svh"
  `include "fab_env_tests.svh"
endpackage
