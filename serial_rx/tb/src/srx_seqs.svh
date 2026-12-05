// Sequence library. Items are single line bits; frames are expanded here.

class srx_base_seq extends uvm_sequence #(srx_bit_item);
  `uvm_object_utils(srx_base_seq)
  function new(string name = "srx_base_seq");
    super.new(name);
  endfunction

  task send_bit(bit in, bit reset = 0);
    srx_bit_item it = srx_bit_item::type_id::create("it");
    start_item(it);
    it.in    = in;
    it.reset = reset;
    finish_item(it);
  endtask

  task send_frame(srx_frame f);
    bit q[$];
    f.to_bits(q);
    foreach (q[i]) send_bit(q[i]);
  endtask

  // Directed frame helper.
  task frame(bit [7:0] data, bit bad_parity = 0, int unsigned stop_low = 0,
             bit start_slot = 0, int unsigned idle_after = 1);
    srx_frame f = srx_frame::type_id::create("f");
    f.data = data; f.bad_parity = bad_parity; f.stop_low = stop_low;
    f.start_slot = start_slot; f.idle_after = idle_after;
    send_frame(f);
  endtask

  task idle(int unsigned cycles);
    repeat (cycles) send_bit(1'b1);
  endtask
endclass

class srx_reset_seq extends srx_base_seq;
  `uvm_object_utils(srx_reset_seq)
  int unsigned cycles = 2;
  bit line = 1'b1;
  function new(string name = "srx_reset_seq");
    super.new(name);
  endfunction
  task body();
    repeat (cycles) send_bit(line, 1'b1);
  endtask
endclass

// Constrained-random frames; knobs are percentages.
class srx_frames_seq extends srx_base_seq;
  `uvm_object_utils(srx_frames_seq)
  int unsigned n_frames       = 50;
  int unsigned bad_parity_pct = 0;
  int unsigned bad_stop_pct   = 0;
  int unsigned b2b_pct        = 30;   // back-to-back (no idle after stop)
  bit          random_slot    = 1;    // randomize the START-cycle line value
  function new(string name = "srx_frames_seq");
    super.new(name);
  endfunction
  task body();
    repeat (n_frames) begin
      srx_frame f = srx_frame::type_id::create("f");
      if (!f.randomize()) `uvm_fatal("SRX_RAND", "frame randomize failed")
      f.bad_parity = srx_chance(bad_parity_pct);
      f.stop_low   = srx_chance(bad_stop_pct) ? $urandom_range(1, 6) : 0;
      f.idle_after = srx_chance(b2b_pct) ? 0 : $urandom_range(1, 8);
      if (!random_slot) f.start_slot = 0;
      // D5: a frame right after an invalid frame is ambiguous only through
      // the RTL deviation SRX-BUG-001; keep one idle cycle there in normal runs.
      if ((f.bad_parity || f.stop_low != 0) && f.idle_after == 0) f.idle_after = 1;
      send_frame(f);
    end
    idle(3);
  endtask
endclass

// Every byte value, good parity, back to back and with gaps.
class srx_all_bytes_seq extends srx_base_seq;
  `uvm_object_utils(srx_all_bytes_seq)
  function new(string name = "srx_all_bytes_seq");
    super.new(name);
  endfunction
  task body();
    for (int v = 0; v < 256; v++) frame(8'(v), 0, 0, v[0], (v % 3 == 0) ? 0 : 1 + v % 4);
    idle(3);
  endtask
endclass

// Random line noise: arbitrary bits, including false starts and breaks.
class srx_noise_seq extends srx_base_seq;
  `uvm_object_utils(srx_noise_seq)
  int unsigned cycles = 2000;
  int unsigned one_pct = 60;
  function new(string name = "srx_noise_seq");
    super.new(name);
  endfunction
  task body();
    repeat (cycles) send_bit(srx_chance(one_pct));
    idle(15);
  endtask
endclass

// MAS §17 waveform frames re-timed to the §6 FSM (D1): 0x4b and 0x62 with
// good parity, then 0x4b good and 0x62 with failing parity.
class srx_spec_example_seq extends srx_base_seq;
  `uvm_object_utils(srx_spec_example_seq)
  function new(string name = "srx_spec_example_seq");
    super.new(name);
  endfunction
  task body();
    idle(2);
    frame(8'h4b, 0, 0, 0, 0);
    frame(8'h62, 0, 0, 0, 3);
    frame(8'h4b, 0, 0, 0, 0);
    frame(8'h62, 1, 0, 0, 3);
  endtask
endclass

// SRX-REQ-009: a reset landing in each FSM phase, then a clean frame.
class srx_reset_phase_seq extends srx_base_seq;
  `uvm_object_utils(srx_reset_phase_seq)
  function new(string name = "srx_reset_phase_seq");
    super.new(name);
  endfunction
  task body();
    // Offsets into a frame (cycle 0 = start bit): IDLE(before), START, DATA,
    // PARITY, STOP, WAIT_STOP (missing stop).
    int offsets[] = '{0, 1, 2, 6, 10, 11, 13};
    foreach (offsets[k]) begin
      srx_frame f = srx_frame::type_id::create("f");
      bit q[$];
      f.data = 8'h3c; f.bad_parity = 0; f.stop_low = 3; f.start_slot = 0; f.idle_after = 2;
      f.to_bits(q);
      for (int i = 0; i < offsets[k]; i++) send_bit(q[i]);
      send_bit(q[offsets[k]], 1'b1);   // reset asserted in this cycle
      idle(2);
      frame(8'ha5 ^ 8'(k));
    end
  endtask
endclass

// SRX-BUG-001 reproduction: a frame with failing parity (good stop bit)
// followed immediately by a good frame. MAS §6: STOP -> WAIT_STOP on bad
// parity; WAIT_STOP holds while the next start bit is on the line.
class srx_parity_b2b_seq extends srx_base_seq;
  `uvm_object_utils(srx_parity_b2b_seq)
  function new(string name = "srx_parity_b2b_seq");
    super.new(name);
  endfunction
  task body();
    idle(2);
    frame(8'h11, 0, 0, 0, 2);   // reference good frame
    frame(8'h62, 1, 0, 0, 0);   // bad parity, then no idle
    frame(8'h4b, 0, 0, 0, 4);
  endtask
endclass
