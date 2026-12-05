`timescale 1ns/1ps
package dma_pkg;
  import uvm_pkg::*;
`ifndef UVM_MACROS_SVH
  `include "uvm_macros.svh"
`endif
  import dma_params_pkg::*;

  `include "dma_types.svh"
  `include "dma_agents.svh"
  `include "dma_monitor.svh"
  `include "dma_coverage.svh"
  `include "dma_scoreboard.svh"
  `include "dma_env.svh"
  `include "dma_seqs_tests.svh"
endpackage
