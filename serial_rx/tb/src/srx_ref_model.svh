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
  int unsigned ones;      // ones among data + parity bits
  bit          valid;     // state known (after the first reset)
  // Predicted registered outputs for the coming cycle.
  bit          exp_done;
  bit [7:0]    exp_byte;
  // Phase in which the most recent reset hit (for coverage).
  srx_state_e  state_at_reset;
  // Known-defect waiver (+waive_SRX_BUG_001, docs/bugs.md). Default 0 = spec.
  // When set, a bad-parity frame with a good stop bit returns to IDLE (the
  // RTL's behavior) instead of WAIT_STOP, so regressions can keep checking
  // everything else. Never set in the bug reproduction.
  bit          waive_bug001;

  function new(string name = "srx_ref_model");
    super.new(name);
  endfunction

  function void step(bit reset, bit in);
    exp_done = 1'b0;
    if (reset) begin
      state_at_reset = state;
      state = S_IDLE;
      nbits = 0;
      valid = 1;
      return;
    end
    if (!valid) return;
    case (state)
      S_IDLE:  if (!in) state = S_START;
      S_START: begin
        state = S_DATA;
        nbits = 0;
        ones  = 0;
      end
      S_DATA: begin
        shreg = {in, shreg[7:1]};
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
        end else if (in && waive_bug001) begin
          state = S_IDLE;
        end else begin
          state = S_WAIT_STOP;
        end
      end
      S_WAIT_STOP: if (in) state = S_IDLE;
      default: state = S_IDLE;
    endcase
  endfunction
endclass
