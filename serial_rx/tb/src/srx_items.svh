// Stimulus item: one clock cycle of line value and reset.
class srx_bit_item extends uvm_sequence_item;
  `uvm_object_utils(srx_bit_item)
  bit in;
  bit reset;
  function new(string name = "srx_bit_item");
    super.new(name);
  endfunction
  function string convert2string();
    return $sformatf("in=%0b reset=%0b", in, reset);
  endfunction
endclass

// Observed item: all pins at one rising edge (built by the monitor).
class srx_cycle_item extends uvm_sequence_item;
  `uvm_object_utils(srx_cycle_item)
  longint unsigned cycle;
  bit              reset;
  bit              in;
  bit              done;
  bit [7:0]        out_byte;
  function new(string name = "srx_cycle_item");
    super.new(name);
  endfunction
  function string convert2string();
    return $sformatf("cyc=%0d reset=%0b in=%0b done=%0b out_byte=%02h", cycle, reset, in, done, out_byte);
  endfunction
endclass

// Observed line-level transaction, built by the monitor's framer from the
// pins (srx_line_framer). One kind per item:
//   LE_FRAME  a frame ended; published in the cycle after its stop bit, with
//             done and out_byte as observed in that cycle
//   LE_WAIT   the line returned high after a stop error (WAIT_STOP exit)
//   LE_RESET  a reset was released (where it hit, its length, the line)
//   LE_HAZARD a start bit right after an invalid frame
class srx_line_item extends uvm_sequence_item;
  `uvm_object_utils(srx_line_item)
  srx_line_kind_e  kind;
  longint unsigned cycle;
  // LE_FRAME
  bit [7:0]        data;           // byte the line carried (LSB first)
  srx_outcome_e    outcome;        // verdict of the line: parity, stop bit
  srx_outcome_e    prev;           // previous frame's outcome (OUT_NONE: first since reset)
  int unsigned     gap;            // idle-high cycles before this frame's start bit
  bit              start_slot;     // line value in the START cycle
  srx_outcome_e    after_hazard;   // start bit came right after this stop error (else OUT_NONE)
  bit              done;           // done observed in the cycle after the stop bit
  bit [7:0]        out_byte;       // out_byte observed in that cycle
  // LE_WAIT
  int unsigned     wait_len;
  srx_outcome_e    cause;
  // LE_RESET
  srx_phase_e      phase;
  int unsigned     rst_len;
  bit              release_line;   // line in the first cycle after reset
  srx_reset_line_e during;
  int unsigned     nbits;          // data bits already shifted (P_DATA)
  srx_outcome_e    wcause;         // why the line was waiting (P_WAIT)
  // LE_HAZARD
  srx_hazard_e     hazard;
  function new(string name = "srx_line_item");
    super.new(name);
  endfunction
  function string convert2string();
    case (kind)
      LE_FRAME:  return $sformatf("cyc=%0d frame data=%02h %s prev=%s gap=%0d done=%0b out_byte=%02h",
                                  cycle, data, outcome.name(), prev.name(), gap, done, out_byte);
      LE_WAIT:   return $sformatf("cyc=%0d wait len=%0d cause=%s", cycle, wait_len, cause.name());
      LE_RESET:  return $sformatf("cyc=%0d reset phase=%s len=%0d release=%0b", cycle, phase.name(), rst_len, release_line);
      default:   return $sformatf("cyc=%0d hazard %s", cycle, hazard.name());
    endcase
  endfunction
endclass

// Frame descriptor used by sequences (not sent to the driver directly).
// data and start_slot are drawn by randomize(). The error and spacing fields
// are set by the sequence that owns the frame (directed values, or draws
// governed by srx_frames_seq's knobs), so their legal ranges live in one
// place: srx_frames_seq.
class srx_frame extends uvm_object;
  `uvm_object_utils(srx_frame)
  rand bit [7:0]   data;
  rand bit         start_slot;    // line value in the START-state cycle (MAS §6: not examined)
  bit              bad_parity;    // flip the parity bit
  int unsigned     stop_low;      // cycles of 0 in place of the stop bit (0 = good stop)
  int unsigned     idle_after;    // idle-high cycles after the stop bit
  function new(string name = "srx_frame");
    super.new(name);
  endfunction
  // Line bits, one per cycle (D1, testplan): start, START slot, 8 data LSB
  // first, parity, stop (or stop_low zeros then the line returns high), idle.
  function void to_bits(ref bit q[$]);
    q.push_back(1'b0);
    q.push_back(start_slot);
    for (int i = 0; i < 8; i++) q.push_back(data[i]);
    q.push_back(srx_odd_parity_bit(data) ^ bad_parity);
    if (stop_low == 0) q.push_back(1'b1);
    else begin
      repeat (stop_low) q.push_back(1'b0);
      q.push_back(1'b1);
    end
    repeat (idle_after) q.push_back(1'b1);
  endfunction
  function string convert2string();
    return $sformatf("data=%02h bad_parity=%0b stop_low=%0d start_slot=%0b idle_after=%0d",
                     data, bad_parity, stop_low, start_slot, idle_after);
  endfunction
endclass
