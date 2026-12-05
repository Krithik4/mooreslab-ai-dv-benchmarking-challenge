`timescale 1ns/1ps
// Reset control owned by the testbench (ARESETn = PRESETn, MAS §4.1).
interface brg_rst_if (input logic clk);
  logic aresetn;
  // Assert for `cycles` rising edges. `mid_cycle` asserts 4 ns after an edge
  // (asynchronous assertion, §4.1); release is always 1 ns after an edge.
  task automatic pulse(int unsigned cycles, bit mid_cycle = 0);
    @(posedge clk);
    if (mid_cycle) #4ns; else #1ns;
    aresetn = 1'b0;
    repeat (cycles) @(posedge clk);
    #1ns aresetn = 1'b1;
  endtask
endinterface
