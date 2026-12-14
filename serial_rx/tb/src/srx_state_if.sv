`timescale 1ns/1ps
// Read-only view of two serial_dp internals for the state agent: the FSM
// state register and the parity checker's output, plus the DUT's reset pin
// (so the state coverage can tell reset edges apart). The interface is bound
// into every serial_dp instance (bind at the end of this file, the same way
// the checker modules attach; no RTL edits) and its ports are all inputs, so
// nothing here drives the DUT. tb_top hands the bound instance
// (dut.u_srx_state_if) to the state agent.
//
// Encoding: `state` is the RTL's 3-bit encoding. The checker modules'
// elaboration check (srx_frame_tracker, SRX_SVA_ENC) stops every run whose
// RTL encoding differs from the MAS §6.1 order IDLE=0 ... WAIT_STOP=5, which
// is also the order of srx_state_e, so the state scoreboard can compare
// numerically.
//
// Timing: sampled with #1step at the rising edge, like the pin monitor
// (srx_if.mon_cb): the value the register holds during the cycle that ends
// at this edge.
interface srx_state_if (
  input logic       clk,
  input logic [2:0] state,
  input logic       odd_parity,
  input logic       reset
);

  clocking mon_cb @(posedge clk);
    default input #1step;
    input state, odd_parity, reset;
  endclocking
endinterface

bind serial_dp srx_state_if u_srx_state_if (
  .clk(clk), .state(state), .odd_parity(odd_parity), .reset(reset)
);
