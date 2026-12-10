// Reference model: a cycle-accurate transcription of the MAS §6 FSM diagram
// ("Serial Data Receiver FSM") and §6.2/§6.3/§7.1, written from the spec only.
//
//   IDLE      --in==0-->                         START   (start bit detected)
//   START     --next clock-->                    DATA    (line not examined)
//   DATA      shift in LSB first; after 8 bits-> PARITY  (§3.2, §6.2)
//   PARITY    parity bit sampled -->             STOP
//   STOP      in==1 && odd parity --> IDLE, done pulses with the byte (§5.4)
//             in==0 || even parity --> WAIT_STOP (invalid frame, §8.3)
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
  // Set by step() when a frame ended with a good stop bit but even parity:
  // the spec FSM goes to WAIT_STOP (MAS §6). The model only reports this;
  // the known-defect handling (SRX-BUG-001) is in the scoreboard compare.
  bit          bad_parity_stop;
  // FD-6 alternative reading (+srx_strict_start, tracked expected failure):
  // START "validates start bit" (§6.1), so a line already high again in the
  // START slot is a false start and returns to IDLE. Off by default: the §6
  // diagram leaves START on "next clock" (D11).
  bit          strict_start;

  function new(string name = "srx_ref_model");
    super.new(name);
  endfunction

  // Copy the whole state from another model. The scoreboard uses it only to
  // start its second hypothesis from the spec model at the SRX-BUG-001
  // signature, never to write the spec model.
  function void copy_state(srx_ref_model o);
    state = o.state; nbits = o.nbits; shreg = o.shreg; fbits = o.fbits; ones = o.ones; valid = o.valid;
    exp_done = o.exp_done; exp_byte = o.exp_byte; bad_parity_stop = o.bad_parity_stop;
  endfunction

  // True when both models will predict the same outputs from now on.
  function bit same_state(srx_ref_model o);
    if (state != o.state || valid != o.valid || exp_done != o.exp_done) return 0;
    if (exp_done && exp_byte != o.exp_byte) return 0;
    if (state == S_DATA || state == S_PARITY || state == S_STOP)
      return nbits == o.nbits && shreg == o.shreg && ones == o.ones;
    return 1;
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
          state = S_WAIT_STOP;
          fbits = 0;
        end
      end
      S_WAIT_STOP: if (in) state = S_IDLE;
      default: state = S_IDLE;
    endcase
  endfunction
endclass
