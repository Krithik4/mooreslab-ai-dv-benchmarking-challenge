`timescale 1ns/1ps
// Shared helper of the five serial_dp checker modules (srx_output_sva,
// srx_timing_sva, srx_fsm_sva, srx_stop_sva, srx_reset_sva): it decodes the
// DUT state once and keeps the frame trackers, so no checker re-implements
// them. It checks nothing itself.
//
// State encoding: the localparams follow the MAS §6.1 state list. The bind
// passes the RTL's own enum constants in as parameters (RTL_IDLE ...), and an
// elaboration-time check stops the run if the two encodings differ, so the
// checkers can never silently decode the wrong state.
//
// Trackers, built from the `in` pin only (never from the DUT's own parity or
// shift register), framed by the DUT state (whose sequence srx_fsm_sva
// asserts). Frame timing DEC-1 (testplan): the START cycle carries D0, so
// the tracker shifts in START and in DATA; under +srx_rtl_frame (the
// supplied RTL's reading, alternative-reading runs only) START carries no
// data bit:
//   tb_nbits  data bits already seen in this frame
//   tb_shreg  data bits LSB first (MAS §2.1, §3.2)
//   tb_par    XOR of the 8 data bits and the parity bit; 1 means odd parity,
//             i.e. a valid frame (§6.3)
//   seen_reset the first reset edge has happened. Before it the RTL state
//             register is uninitialized (X on a 4-state simulator), so the
//             checks that need a known state wait for it.
module srx_frame_tracker #(
  parameter logic [2:0] RTL_IDLE = 3'd0, RTL_START = 3'd1, RTL_DATA = 3'd2,
                        RTL_PARITY = 3'd3, RTL_STOP = 3'd4, RTL_WAIT_STOP = 3'd5
) (
  input  wire       clk,
  input  wire       reset,
  input  wire       in,
  input  wire [2:0] state,
  output logic      st_idle, st_start, st_data, st_parity, st_stop, st_wait,
  output logic      st_legal,
  output logic      seen_reset,
  output logic [3:0] tb_nbits,
  output logic [7:0] tb_shreg,
  output logic      tb_par
);
  localparam logic [2:0] IDLE = 3'd0, START = 3'd1, DATA = 3'd2,
                         PARITY = 3'd3, STOP = 3'd4, WAIT_STOP = 3'd5;

  initial begin
    if (RTL_IDLE != IDLE || RTL_START != START || RTL_DATA != DATA ||
        RTL_PARITY != PARITY || RTL_STOP != STOP || RTL_WAIT_STOP != WAIT_STOP)
      $fatal(1, "SRX_SVA_ENC %m: RTL state encoding %0d/%0d/%0d/%0d/%0d/%0d differs from the checker's 0..5",
             RTL_IDLE, RTL_START, RTL_DATA, RTL_PARITY, RTL_STOP, RTL_WAIT_STOP);
  end

  assign st_idle   = (state == IDLE);
  assign st_start  = (state == START);
  assign st_data   = (state == DATA);
  assign st_parity = (state == PARITY);
  assign st_stop   = (state == STOP);
  assign st_wait   = (state == WAIT_STOP);
  assign st_legal  = !$isunknown(state) && state <= WAIT_STOP;

  bit seen_r;   // 2-state, like the original checker: starts at 0 in every build
  always_ff @(posedge clk) if (reset) seen_r <= 1'b1;
  assign seen_reset = seen_r;

  bit rtl_frame;
  initial rtl_frame = $test$plusargs("srx_rtl_frame");

  always_ff @(posedge clk) begin
    if (reset) begin
      tb_nbits <= '0;
      tb_par   <= 1'b0;
    end else begin
      case (state)
        IDLE: begin
          tb_nbits <= '0;
          tb_par   <= 1'b0;
        end
        START: if (!rtl_frame) begin
          tb_nbits <= 4'd1;
          tb_shreg <= {in, tb_shreg[7:1]};
          tb_par   <= in;
        end
        DATA: begin
          tb_nbits <= tb_nbits + 4'd1;
          tb_shreg <= {in, tb_shreg[7:1]};
          tb_par   <= tb_par ^ in;
        end
        PARITY: tb_par <= tb_par ^ in;
        default: ;
      endcase
    end
  end
endmodule
