`timescale 1ns/1ps
// Pin-only frame tracker for the pin-level checkers (srx_output_sva,
// srx_timing_sva, and the STOP timing check in srx_stop_sva). It frames the
// line from the `in` and `reset` pins alone, following the MAS §6 receive
// sequence under testplan DEC-1, and never looks at any DUT signal:
//   idle:      a low line is a start bit (pf_start_bit)
//   start:     the next cycle carries D0 (DEC-1)
//   data:      D1..D7, LSB first (MAS §2.1, §3.2)
//   parity:    the parity bit
//   stop:      the stop bit (pf_stop); a high stop bit with odd parity over
//              data + parity (§6.3) ends the frame, anything else waits
//   wait_stop: until the line is high (§6, §8.3)
// A reset edge returns it to idle (§10.2). It checks nothing itself.
//   seen_reset  the first reset edge has happened; before it nothing is framed
//   pf_shreg    data bits received, LSB first
//   pf_par      XOR of the data bits and the parity bit received so far; at
//               the stop bit, 1 means odd parity, i.e. a valid frame
module srx_pin_framer (
  input  wire        clk,
  input  wire        reset,
  input  wire        in,
  output logic       seen_reset,
  output logic       pf_start_bit,   // this edge samples a start bit
  output logic       pf_stop,        // this edge samples the stop bit
  output logic [7:0] pf_shreg,
  output logic       pf_par
);
  typedef enum logic [2:0] {P_IDLE, P_START, P_DATA, P_PARITY, P_STOP, P_WAIT} phase_e;
  phase_e     ph;
  logic [3:0] nbits;   // data bits received in this frame

  bit seen_r;   // 2-state: starts at 0 in every build
  always_ff @(posedge clk) if (reset) seen_r <= 1'b1;
  assign seen_reset   = seen_r;
  assign pf_start_bit = seen_r && !reset && ph == P_IDLE && !in;
  assign pf_stop      = seen_r && !reset && ph == P_STOP;

  always_ff @(posedge clk) begin
    if (reset) begin
      ph     <= P_IDLE;
      nbits  <= '0;
      pf_par <= 1'b0;
    end else begin
      case (ph)
        P_IDLE:   if (!in) ph <= P_START;
        P_START:  begin
          pf_shreg <= {in, pf_shreg[7:1]};
          pf_par   <= in;
          nbits    <= 4'd1;
          ph       <= P_DATA;
        end
        P_DATA:   begin
          pf_shreg <= {in, pf_shreg[7:1]};
          pf_par   <= pf_par ^ in;
          nbits    <= nbits + 4'd1;
          if (nbits == 4'd7) ph <= P_PARITY;
        end
        P_PARITY: begin
          pf_par <= pf_par ^ in;
          ph     <= P_STOP;
        end
        P_STOP:   ph <= (in && pf_par) ? P_IDLE : P_WAIT;
        P_WAIT:   if (in) ph <= P_IDLE;
        default:  ph <= P_IDLE;
      endcase
    end
  end
endmodule
