`timescale 1ns/1ps
// Read-only view of two serial_dp internals for the state agent: the FSM
// state register and the parity checker's output, plus the DUT's reset pin
// (so the state coverage can tell reset edges apart). tb_top assigns them
// from the DUT hierarchy (no RTL edits); nothing here drives the DUT.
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
interface srx_state_if (input logic clk);
  logic [2:0] state;
  logic       odd_parity;
  logic       reset;

  clocking mon_cb @(posedge clk);
    default input #1step;
    input state, odd_parity, reset;
  endclocking
endinterface
