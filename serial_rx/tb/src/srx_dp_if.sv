`timescale 1ns/1ps
// Read-only view of the serial_dp datapath internals the MAS names, for the
// datapath agent: the §6 `bit_count` the DATA guards use, and the §6.3
// parity checker's input, reset and output (the §4.2 diagram's "Parity bit
// input", "Reset parity" and "Parity result"), with the FSM state, the line
// and the reset pin to place each value in its frame. tb_top assigns them
// from the DUT hierarchy (no RTL edits); nothing here drives the DUT.
//
// Timing: sampled with #1step at the rising edge, like the pin and state
// monitors: the value each signal held during the cycle that ends at this
// edge.
interface srx_dp_if (input logic clk);
  logic       reset;
  logic       in;
  logic [2:0] state;
  logic [3:0] bit_count;
  logic       parity_in;
  logic       parity_reset;
  logic       odd_parity;

  clocking mon_cb @(posedge clk);
    default input #1step;
    input reset, in, state, bit_count, parity_in, parity_reset, odd_parity;
  endclocking
endinterface
