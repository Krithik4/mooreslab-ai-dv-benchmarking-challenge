// Reference model: a cycle-accurate transcription of the MAS §6 FSM diagram
// ("Serial Data Receiver FSM") and §6.2/§6.3/§7.1, written from the spec only.
//
//   IDLE      --in==0-->                         START   (start bit detected)
//   START     --next clock-->                    DATA    (line not examined)
//   DATA      shift in LSB first; after 8 bits-> PARITY  (§3.2, §6.2)
//   PARITY    parity bit sampled -->             STOP
//   STOP      in==1 && odd parity --> IDLE, done pulses with the byte (§5.4)
//             in==0 || even parity --> WAIT_STOP (invalid frame; §6 diagram
//                "in == 0 or odd_parity == 0", §8.3). The RTL instead goes to
//                IDLE on bad parity with the line high: SRX-BUG-001. Only
//                under the waiver (+waive_SRX_BUG_001) does the model take
//                that edge (no done, IDLE), so the regression still checks
//                every other output of those frames.
//   WAIT_STOP --in==1-->                         IDLE
//   reset (synchronous, §10.2/§10.3): IDLE, done = 0.
//
// Outputs are registered: step() at an edge gives done/out_byte for the
// following cycle. Odd parity is over the 8 data bits plus the parity bit (§6.3).
class srx_ref_model extends uvm_object;
  `uvm_object_utils(srx_ref_model)

  srx_state_e  state;
  int unsigned nbits;     // data bits collected in DATA
  bit [7:0]    shreg;
  int unsigned fbits;     // data bits shifted in the current frame (0..8):
                          // shreg[7 -: fbits] are defined by the line. The MAS
                          // does not say whether the register is cleared at a
                          // start bit or at reset, so the other bits are not.
                          // A rejected frame's data "is discarded" (§8.3,
                          // §13.3), which leaves the register open: fbits = 0.
  int unsigned ones;      // ones among data + parity bits
  bit          valid;     // state known (after the first reset)
  // Predicted registered outputs for the coming cycle.
  bit          exp_done;
  bit [7:0]    exp_byte;
  // Set by step() when a frame ended with a good stop bit but even parity
  // (counted by the scoreboard; the SRX-BUG-001 case).
  bit          bad_parity_stop;
  // MAS §6 diagram edge STOP -> WAIT_STOP on "odd_parity == 0", even with
  // the line high, so a start bit right after a bad-parity frame is not
  // taken (D7). On by default; cleared only by the SRX-BUG-001 waiver
  // (+waive_SRX_BUG_001, set by the scoreboard), which accepts the RTL's
  // STOP -> IDLE instead.
  bit          strict_wait_stop = 1;
  // FD-6 alternative reading (+srx_strict_start, tracked expected failure):
  // START "validates start bit" (§6.1), so a line already high again in the
  // START slot is a false start and returns to IDLE. Off by default: the §6
  // diagram leaves START on "next clock" (D11).
  bit          strict_start;

  function new(string name = "srx_ref_model");
    super.new(name);
  endfunction

  function void step(bit reset, bit in);
    exp_done = 1'b0;
    bad_parity_stop = 1'b0;
    if (reset) begin
      state = S_IDLE;
      nbits = 0;
      fbits = 0;
      valid = 1;
      return;
    end
    if (!valid) return;
    case (state)
      S_IDLE:  if (!in) begin state = S_START; fbits = 0; end
      S_START: if (strict_start && in) state = S_IDLE;  // FD-6 alternative: false start
      else begin
        state = S_DATA;
        nbits = 0;
        ones  = 0;
      end
      S_DATA: begin
        shreg = {in, shreg[7:1]};
        if (fbits < 8) fbits++;
        ones += in;
        nbits++;
        if (nbits == 8) state = S_PARITY;
      end
      S_PARITY: begin
        ones += in;
        state = S_STOP;
      end
      S_STOP: begin
        if (in && (ones % 2 == 1)) begin
          exp_done = 1'b1;
          exp_byte = shreg;
          state    = S_IDLE;
        end else begin
          bad_parity_stop = in;
          state = (in && !strict_wait_stop) ? S_IDLE : S_WAIT_STOP;
          fbits = 0;
        end
      end
      S_WAIT_STOP: if (in) state = S_IDLE;
      default: state = S_IDLE;
    endcase
  endfunction
endclass
