`timescale 1ns/1ps
// Testbench-owned control pins: reset and the per-channel external sync inputs.
interface dma_sync_if (input logic clk);
  import dma_params_pkg::*;
  logic            rstn;
  logic [N_CH-1:0] ch_sync;
  // Synchronous reset assertion for `cycles` edges (MAS §10). `mid_cycle`
  // asserts 4 ns after an edge and releases before the next one (glitch).
  task automatic reset(int unsigned cycles);
    @(posedge clk);
    #1ns rstn = 1'b0;
    repeat (cycles) @(posedge clk);
    #1ns rstn = 1'b1;
  endtask
  task automatic glitch();
    @(posedge clk);
    #4ns rstn = 1'b0;
    #2ns rstn = 1'b1;
  endtask
endinterface
