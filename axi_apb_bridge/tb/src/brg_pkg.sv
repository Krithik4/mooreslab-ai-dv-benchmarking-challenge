`timescale 1ns/1ps
package brg_pkg;
  import uvm_pkg::*;
`ifndef UVM_MACROS_SVH
  `include "uvm_macros.svh"
`endif
  import brg_params_pkg::*;

  `include "brg_types.svh"
  `include "brg_items.svh"
  `include "brg_axi_agent.svh"
  `include "brg_apb_agent.svh"
  `include "brg_model.svh"
  `include "brg_coverage.svh"
  `include "brg_scoreboard.svh"
  `include "brg_seqs.svh"
  `include "brg_env_tests.svh"
endpackage
