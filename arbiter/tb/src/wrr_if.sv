`timescale 1ns/1ps
// Pin-level interface of weighted_round_robin (MAS §5).
//
// Timing contract (MAS §5 "Timing Description"; RTL credit/pointer flops
// update 2 time units after the edge):
//   posedge + 1ns : driver applies req, prio, prio_id, prio_upt, rst (drv_cb)
//   negedge       : driver applies ack, decided from the grant now visible
//   next posedge  : monitor samples every signal with #1step input skew, i.e.
//                   the exact values the DUT acts on at that edge (mon_cb)
interface wrr_if (input logic clk);
  import wrr_params_pkg::*;

  logic                  rst;
  logic [N-1:0]          req;
  logic                  ack;
  logic [N-1:0]          gnt_w;
  logic [ID_BITS-1:0]    gnt_id;
  logic [PRIORITY_W-1:0] prio;
  logic [ID_BITS-1:0]    prio_id;
  logic                  prio_upt;

  clocking drv_cb @(posedge clk);
    default input #1step output #1;
    output req, prio, prio_id, prio_upt;
  endclocking

  clocking mon_cb @(posedge clk);
    default input #1step;
    input rst, req, ack, gnt_w, gnt_id, prio, prio_id, prio_upt;
  endclocking
endinterface
