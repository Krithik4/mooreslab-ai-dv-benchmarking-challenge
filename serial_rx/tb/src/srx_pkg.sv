`timescale 1ns/1ps
package srx_pkg;
  import uvm_pkg::*;
`ifndef UVM_MACROS_SVH
  `include "uvm_macros.svh"
`endif

  `include "srx_types.svh"
  `include "srx_items.svh"
  `include "srx_ref_model.svh"
  `include "srx_agent.svh"
  `include "srx_scoreboard.svh"
  `include "srx_state_agent.svh"
  `include "srx_state_scoreboard.svh"
  `include "srx_dp_agent.svh"
  `include "srx_line_framer.svh"
  `include "srx_frame_monitor.svh"
  `include "srx_coverage.svh"
  `include "srx_frame_coverage.svh"
  `include "srx_error_coverage.svh"
  `include "srx_state_coverage.svh"
  `include "srx_bitcount_coverage.svh"
  `include "srx_parity_ckr_coverage.svh"
  `include "srx_env.svh"
  `include "srx_seqs.svh"
  `include "srx_tests.svh"
endpackage
