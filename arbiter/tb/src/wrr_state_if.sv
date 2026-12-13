`timescale 1ns/1ps
// Debug-state interface of weighted_round_robin: the round-robin pointer, the
// credit counters and the weight registers, which MAS §14.1 lists as
// debug-visible (pointer_r, credit_r[], prio_reg[]). tb_top connects them
// from the DUT by name, read only; nothing here drives the DUT. The arrays
// are carried packed (requestor i in bits [i*W +: W]) so one clocking block
// samples the whole state at once.
//
// Timing: mon_cb samples with #1step input skew at the rising edge, so an
// item holds the state the DUT acts on at that edge (before it updates), the
// same instant the pin monitor's mon_cb samples the inputs of that cycle.
interface wrr_state_if (input logic clk);
  import wrr_params_pkg::*;

  logic                    rst;
  logic [ID_BITS-1:0]      pointer;
  logic [N*CREDIT_W-1:0]   credit;
  logic [N*PRIORITY_W-1:0] prio;

  clocking mon_cb @(posedge clk);
    default input #1step;
    input rst, pointer, credit, prio;
  endclocking
endinterface
