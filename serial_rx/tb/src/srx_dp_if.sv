`timescale 1ns/1ps
// Read-only view of the serial_dp datapath internals the MAS names, for the
// datapath agent: the §6 `bit_count` the DATA guards use, and the §6.3
// parity checker's input, reset and output (the §4.2 diagram's "Parity bit
// input", "Reset parity" and "Parity result"), with the FSM state, the line
// and the reset pin to place each value in its frame. The interface
// is bound into every serial_dp instance (bind at the end of this file, the
// same way the checker modules attach; no RTL edits) and its ports are all
// inputs, so nothing here drives the DUT. tb_top hands the bound instance
// (dut.u_srx_dp_if) to the datapath agent.
//
// Timing: sampled with #1step at the rising edge, like the pin and state
// monitors: the value each signal held during the cycle that ends at this
// edge.
interface srx_dp_if (
  input logic       clk,
  input logic       reset,
  input logic       in,
  input logic [2:0] state,
  input logic [3:0] bit_count,
  input logic       parity_in,
  input logic       parity_reset,
  input logic       odd_parity
);

  clocking mon_cb @(posedge clk);
    default input #1step;
    input reset, in, state, bit_count, parity_in, parity_reset, odd_parity;
  endclocking
endinterface

bind serial_dp srx_dp_if u_srx_dp_if (
  .clk(clk), .reset(reset), .in(in), .state(state), .bit_count(bit_count),
  .parity_in(parity_in), .parity_reset(parity_reset), .odd_parity(odd_parity)
);
