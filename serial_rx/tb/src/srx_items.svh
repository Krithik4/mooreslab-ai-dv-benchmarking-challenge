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

// Observed item: all pins at one rising edge (built by the monitor through
// mon_cb, input #1step: every value is the one just before the edge).
// reset and in are the inputs this edge clocks in; done and out_byte are the
// DUT's registered outputs, so they are the result of the previous edge.
// Every consumer (scoreboard model, framer) steps its model on reset/in and
// compares done/out_byte with the model's outputs from the step before:
// that one-cycle offset is intended, not a misalignment.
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

// Frame descriptor used by sequences (not sent to the driver directly).
// data and start_slot are drawn by randomize(). The error and spacing fields
// are set by the sequence that owns the frame (directed values, or draws
// governed by srx_frames_seq's knobs), so their legal ranges live in one
// place: srx_frames_seq.
class srx_frame extends uvm_object;
  `uvm_object_utils(srx_frame)
  rand bit [7:0]   data;
  rand bit         start_slot;    // +srx_rtl_frame only: line value in the START slot
  bit              bad_parity;    // flip the parity bit
  int unsigned     stop_low;      // cycles of 0 in place of the stop bit (0 = good stop)
  int unsigned     idle_after;    // idle-high cycles after the stop bit
  function new(string name = "srx_frame");
    super.new(name);
  endfunction
  // Line bits, one per cycle (MAS §5.4, §17; DEC-1): start, 8 data LSB
  // first, parity, stop (or stop_low zeros then the line returns high), idle.
  // Under +srx_rtl_frame (alternative-reading runs) a START slot follows the
  // start bit.
  function void to_bits(ref bit q[$]);
    q.push_back(1'b0);
    if (srx_rtl_frame()) q.push_back(start_slot);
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
