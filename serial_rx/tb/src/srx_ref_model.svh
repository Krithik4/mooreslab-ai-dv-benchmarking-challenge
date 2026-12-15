// Reference model: a cycle-accurate transcription of the MAS §6 FSM diagram
// ("Serial Data Receiver FSM") and §6.2/§6.3/§7.1, written from the spec only,
// with the frame timing of MAS §5.4/§9.2/§12.2/§17 (testplan DEC-1):
//
//   IDLE      --in==0-->                         START   (start bit, edge 0)
//   START     samples D0, next clock -->         DATA    (edge 1)
//   DATA      shift in D1..D7 LSB first; after 8 bits -> PARITY (edges 2-8)
//   PARITY    parity bit sampled -->             STOP    (edge 9)
//   STOP      in==1 && odd parity --> IDLE, done pulses with the byte
//             (edge 10: done is high 10 cycles after the start bit)
//             in==0 || even parity --> WAIT_STOP (invalid frame, §8.3)
//   WAIT_STOP --in==1-->                         IDLE
//   reset (synchronous, §10.2/§10.3): IDLE, done = 0.
//
// Alternative reading (+srx_rtl_frame, srx_types.svh; alternative-reading
// runs only): START does not look at the line, so D0 is the cycle after
// START and done comes 11 cycles after the start bit (12-cycle frame). This is the supplied
// RTL's reading (SRX-BUG-002).
//
// Outputs are registered: step() at an edge gives done/out_byte for the
// following cycle. Odd parity is over the 8 data bits plus the parity bit (§6.3).
class srx_ref_model extends uvm_object;
  `uvm_object_utils(srx_ref_model)

  srx_state_e  state;
  int unsigned nbits;     // data bits collected in this frame
  bit [7:0]    shreg;
  int unsigned fbits;     // data bits shifted in the current frame (0..8):
                          // shreg[7 -: fbits] are defined by the line. Used
                          // only under +srx_ob_shreg (§4.2 reading).
  int unsigned ones;      // ones among data + parity bits
  bit          valid;     // state known (after the first reset)
  // Predicted registered outputs for the coming cycle.
  bit          exp_done;
  bit [7:0]    exp_byte;
  // Set by step() when a frame ended with a good stop bit but even parity:
  // the spec FSM goes to WAIT_STOP (MAS §6), where a receiver with
  // SRX-BUG-001 goes to IDLE instead. The model only reports this.
  bit          bad_parity_stop;
  // +srx_rtl_frame alternative reading (see above).
  bit          rtl_frame;

  function new(string name = "srx_ref_model");
    super.new(name);
    rtl_frame = srx_rtl_frame();
  endfunction

  local function void shift_in(bit in);
    shreg = {in, shreg[7:1]};
    if (fbits < 8) fbits++;
    ones += in;
    nbits++;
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
      S_IDLE: if (!in) begin
        fbits = 0;
        nbits = 0;
        ones  = 0;
        state = S_START;
      end
      S_START: begin
        if (!rtl_frame) shift_in(in);   // D0 (DEC-1)
        state = S_DATA;
      end
      S_DATA: begin
        shift_in(in);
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
