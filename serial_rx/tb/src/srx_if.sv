`timescale 1ns/1ps
// Pin-level interface of serial_dp (MAS §5.2).
//
// Timing contract: the line carries one bit per clock cycle (MAS §2.1, §5.4).
//   posedge + 1ns : driver applies `in` and `reset` for the coming cycle
//   next posedge  : DUT samples them; monitor samples every pin with #1step,
//                   i.e. the values the DUT acts on at that edge, plus the
//                   registered outputs (done, out_byte) from the previous edge.
interface srx_if (input logic clk);
  logic       reset;
  logic       in;
  logic [7:0] out_byte;
  logic       done;

  clocking drv_cb @(posedge clk);
    default input #1step output #1;
    output reset, in;
  endclocking

  clocking mon_cb @(posedge clk);
    default input #1step;
    input reset, in, out_byte, done;
  endclocking
endinterface
