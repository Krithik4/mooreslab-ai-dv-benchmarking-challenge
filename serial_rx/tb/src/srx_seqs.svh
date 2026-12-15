// Sequence library. Items are single line bits; frames are expanded here.
// Frame layout on the line (MAS §5.4, §17; DEC-1): start bit, 8 data bits LSB
// first, parity, stop (or stop_low zeros, then the line returns high);
// srx_frame.to_bits.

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
             int unsigned idle_after = 1);
    srx_frame f = srx_frame::type_id::create("f");
    f.data = data; f.bad_parity = bad_parity; f.stop_low = stop_low;
    f.idle_after = idle_after;
    send_frame(f);
  endtask

  task idle(int unsigned cycles);
    repeat (cycles) send_bit(1'b1);
  endtask

  // Synchronous reset for `cycles` edges with the line at `line` (MAS §10.3).
  task reset(int unsigned cycles = 2, bit line = 1'b1);
    repeat (cycles) send_bit(line, 1'b1);
  endtask

  // Reset with the line toggling at random during it (MAS §10.3: the line
  // value during reset must not matter).
  task reset_noisy(int unsigned cycles);
    repeat (cycles) send_bit(1'($urandom_range(1)), 1'b1);
  endtask

  // Reset with the line alternating 0, 1, 0, ... every cycle (deterministic
  // toggling, cg_reset.cp_line_during_reset.toggled).
  task reset_toggle(int unsigned cycles);
    for (int i = 0; i < cycles; i++) send_bit(1'(i % 2), 1'b1);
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
    reset(cycles, line);
  endtask
endclass

// Constrained-random frames. Every knob is rand with its legal range in a
// constraint: the error and spacing percentages (c_ranges) and the frame
// shapes (c_shapes: how long a missing stop bit lasts, how often it is a line
// break longer than a frame and how long that is, the idle gap and how often
// it is longer than a frame, and the reset length). srx_random_test
// randomizes them; the focused tests set values outside c_ranges
// (testplan.md, per-test table). Each frame draws its own values within the
// knobs with srx_chance()/$urandom_range, because `dist` weights are ignored
// (toolchain.md rule 8). The defaults are the values the focused tests use.
class srx_frames_seq extends srx_base_seq;
  `uvm_object_utils(srx_frames_seq)
  int unsigned      n_frames          = 50;
  rand int unsigned bad_parity_pct    = 0;
  rand int unsigned bad_stop_pct      = 0;
  rand int unsigned b2b_pct           = 30;   // no idle after the stop bit
  rand bit          b2b_after_invalid = 0;    // allow a start bit right after an invalid frame (D6)
  rand int unsigned reset_pct         = 0;    // frames cut by a reset at a random bit
  // Frame shapes.
  rand int unsigned stop_short_max    = 6;    // a missing stop bit lasts 1..stop_short_max cycles,
  rand int unsigned long_break_pct    = 5;    // or, for this share of them, a line break
  rand int unsigned break_max         = 64;   // of 7..break_max cycles (longer than a frame)
  rand int unsigned gap_max           = 8;    // an idle gap is 1..gap_max cycles,
  rand int unsigned long_gap_pct      = 5;    // or, for this share of the gaps,
  rand int unsigned long_gap_max      = 40;   // gap_max+1..long_gap_max cycles
  rand int unsigned reset_len_max     = 4;    // a mid-frame reset lasts 1..reset_len_max cycles
  constraint c_ranges {
    bad_parity_pct inside {[0:40]};
    bad_stop_pct   inside {[0:30]};
    b2b_pct        inside {[0:90]};
    reset_pct      inside {[0:5]};
  }
  constraint c_shapes {
    stop_short_max inside {[2:6]};
    long_break_pct inside {[2:10]};
    break_max      inside {[16:64]};
    gap_max        inside {[4:8]};
    long_gap_pct   inside {[2:10]};
    long_gap_max   inside {[12:40]};
    reset_len_max  inside {[2:4]};
  }
  function new(string name = "srx_frames_seq");
    super.new(name);
  endfunction
  function string knobs();
    return $sformatf("frames=%0d bad_parity=%0d bad_stop=%0d b2b=%0d b2b_after_invalid=%0b reset=%0d stop<=%0d break=%0d%%<=%0d gap<=%0d long_gap=%0d%%<=%0d reset_len<=%0d",
                     n_frames, bad_parity_pct, bad_stop_pct, b2b_pct, b2b_after_invalid, reset_pct,
                     stop_short_max, long_break_pct, break_max, gap_max, long_gap_pct, long_gap_max, reset_len_max);
  endfunction
  task body();
    `uvm_info("SRX_SEQ", {"frames ", knobs()}, UVM_LOW)
    repeat (n_frames) begin
      srx_frame f = srx_frame::type_id::create("f");
      if (f.randomize() == 0) `uvm_fatal("SRX_RAND", "frame randomize failed")
      f.bad_parity = srx_chance(bad_parity_pct);
      f.stop_low   = !srx_chance(bad_stop_pct)  ? 0
                   : srx_chance(long_break_pct)   ? $urandom_range(7, break_max)
                   :                                $urandom_range(1, stop_short_max);
      f.idle_after = srx_chance(b2b_pct)        ? 0
                   : srx_chance(long_gap_pct)     ? $urandom_range(gap_max + 1, long_gap_max)
                   :                                $urandom_range(1, gap_max);
      // D6: without b2b_after_invalid, keep one idle cycle after an invalid
      // frame (with a bad-parity frame, a start bit right after it is where
      // SRX-BUG-001 shows).
      if (!b2b_after_invalid && (f.bad_parity || f.stop_low != 0) && f.idle_after == 0)
        f.idle_after = 1;
      if (srx_chance(reset_pct)) begin
        // SRX-REQ-009: cut the frame by a reset at a random bit, 1 to
        // reset_len_max cycles long, with the line toggling at random during
        // it; the next frame may start at release.
        bit q[$];
        int unsigned cut;
        f.to_bits(q);
        cut = $urandom_range(q.size() - 1);
        for (int i = 0; i < cut; i++) send_bit(q[i]);
        reset_noisy($urandom_range(1, reset_len_max));
        idle($urandom_range(0, 2));
      end else
        send_frame(f);
    end
    idle(3);
  endtask
endclass

// SRX-REQ-003: every byte value, good parity, back to back and with gaps.
class srx_all_bytes_seq extends srx_base_seq;
  `uvm_object_utils(srx_all_bytes_seq)
  function new(string name = "srx_all_bytes_seq");
    super.new(name);
  endfunction
  task body();
    for (int v = 0; v < 256; v++) frame(8'(v), 0, 0, (v % 3 == 0) ? 0 : 1 + v % 4);
    idle(3);
  endtask
endclass

// SRX-REQ-001/011: random line bits (false starts, breaks of a few cycles).
// Length and density are rand: srx_noise_test randomizes them, so each seed
// sees a different mix of false starts (low density) and frames (high).
class srx_noise_seq extends srx_base_seq;
  `uvm_object_utils(srx_noise_seq)
  rand int unsigned cycles = 2000;
  rand int unsigned one_pct = 60;   // percentage of line bits at 1
  constraint c_ranges {
    cycles  inside {[1000:4000]};
    one_pct inside {[30:90]};
  }
  function new(string name = "srx_noise_seq");
    super.new(name);
  endfunction
  task body();
    `uvm_info("SRX_SEQ", $sformatf("noise cycles=%0d one_pct=%0d", cycles, one_pct), UVM_LOW)
    repeat (cycles) send_bit(srx_chance(one_pct));
    idle(15);
  endtask
endclass

// SRX-REQ-003/005/006/008: the corner data patterns (0x00, 0xFF, 0x55, 0xAA)
// in every outcome, after a long first gap (first frame after reset).
class srx_corner_seq extends srx_base_seq;
  `uvm_object_utils(srx_corner_seq)
  function new(string name = "srx_corner_seq");
    super.new(name);
  endfunction
  task body();
    bit [7:0] pats[4] = '{8'h00, 8'hFF, 8'h55, 8'hAA};
    idle(6);
    foreach (pats[k]) begin
      frame(pats[k], 0, 0, 2);   // valid
      frame(pats[k], 1, 0, 2);   // parity error
      frame(pats[k], 0, 2, 2);   // stop error
      frame(pats[k], 1, 3, 2);   // both
    end
  endtask
endclass

// MAS §17 example frames through the frame helper: 0x4b and 0x62 with good
// parity, then 0x4b good and 0x62 with failing parity, with idle gaps.
class srx_spec_example_seq extends srx_base_seq;
  `uvm_object_utils(srx_spec_example_seq)
  function new(string name = "srx_spec_example_seq");
    super.new(name);
  endfunction
  task body();
    idle(2);
    frame(8'h4b, 0, 0, 0);
    frame(8'h62, 0, 0, 3);
    frame(8'h4b, 0, 0, 0);
    frame(8'h62, 1, 0, 3);
  endtask
endclass

// The bytes the MAS §17 waveforms label, re-framed with a parity bit and
// driven bit by bit with the drawn spacing (not through srx_frame): a
// one-cycle start bit, the 8 data bits LSB first in the following cycles,
// parity, stop. The first waveform draws no parity cycle (a 10-bit frame;
// erratum request ISSUE-002), so its frames get the parity bit the rest of
// the MAS requires; it draws one high cycle (the done cycle) before the
// second start bit. The second waveform draws the 0x62 start bit right after
// the 0x4b frame, so they are driven back to back.
// Error-free example: 0x4b then 0x62, both good parity. Second example: 0x4b
// good, 0x62 with failing parity. The test checks the received bytes against
// the bytes the waveforms label (an independent golden list).
class srx_spec_as_drawn_seq extends srx_base_seq;
  `uvm_object_utils(srx_spec_as_drawn_seq)
  function new(string name = "srx_spec_as_drawn_seq");
    super.new(name);
  endfunction
  task drawn_frame(bit [7:0] data, bit bad_parity, int unsigned high_after);
    send_bit(1'b0);                                   // start bit (one cycle)
    for (int i = 0; i < 8; i++) send_bit(data[i]);    // data
    send_bit(srx_odd_parity_bit(data) ^ bad_parity);  // parity
    send_bit(1'b1);                                   // stop
    repeat (high_after) send_bit(1'b1);               // high cycles before the next start
  endtask
  task body();
    idle(3);
    drawn_frame(8'h4b, 0, 1);   // first waveform: one high cycle, then 0x62
    drawn_frame(8'h62, 0, 1);
    idle(6);
    drawn_frame(8'h4b, 0, 0);   // second waveform: 0x62 starts right after
    drawn_frame(8'h62, 1, 1);
    idle(6);
  endtask
endclass

// SRX-REQ-009: a reset landing in every phase, with every length class
// (1, 2, 4 cycles), released with the line high or low, and with the line
// steady high, steady low or toggling during the reset; a clean frame after
// each proves recovery (cg_reset.x_phase_line, x_phase_len,
// cp_line_during_reset).
class srx_reset_phase_seq extends srx_base_seq;
  `uvm_object_utils(srx_reset_phase_seq)
  function new(string name = "srx_reset_phase_seq");
    super.new(name);
  endfunction
  // Send the first `offset` bits of a frame, then reset in bit `offset` for
  // `len` cycles. The first reset cycle carries the frame's own bit there
  // (so a reset in STOP sees the stop bit's value: STOP high or low); the
  // remaining cycles carry `line`.
  task cut(bit [7:0] data, int unsigned stop_low, int unsigned offset, int unsigned len, bit line,
           bit bad_parity = 0);
    srx_frame f = srx_frame::type_id::create("f");
    bit q[$];
    f.data = data; f.bad_parity = bad_parity; f.stop_low = stop_low; f.idle_after = 2;
    f.to_bits(q);
    for (int i = 0; i < offset; i++) send_bit(q[i]);
    if (len > 0) begin
      send_bit(q[offset], 1'b1);
      reset(len - 1, line);
    end
  endtask
  task body();
    // A: bit offsets (0 = start bit; DEC-1 frame: D0 at 1 in START, D1..D7
    // at 2..8 in DATA, parity 9, stop 10) into a frame whose stop bit is
    // missing for 3 cycles: IDLE (start bit), START, DATA (first, middle,
    // last), PARITY, STOP with the line low (10), WAIT_STOP with the line
    // still low (12), and WAIT_STOP as the line returns high (13: the
    // reset's first cycle carries that high bit, so a reset in WAIT_STOP is
    // also seen with a high line). DATA is cut at D1 (2), D4 (5) and D7 (8).
    int a_offsets[] = '{0, 1, 2, 5, 8, 9, 10, 12, 13};
    // B: a valid frame: STOP with the stop bit high (10) and the done cycle (11).
    int b_offsets[] = '{10, 11};
    // Each phase, each length, released twice: into an idle line (reset
    // held with the line high), and straight into the next frame's start bit
    // (reset held with the line low).
    int unsigned lens3[3] = '{1, 2, 4};
    foreach (lens3[l])
      for (int rel = 1; rel >= 0; rel--) begin
        foreach (a_offsets[k]) begin
          cut(8'h3c, 3, a_offsets[k], lens3[l], 1'(rel));
          if (rel != 0) idle(2);
          frame(8'ha5 ^ 8'(k));
        end
        foreach (b_offsets[k]) begin
          cut(8'h3c, 0, b_offsets[k], lens3[l], 1'(rel));
          if (rel != 0) idle(2);
          frame(8'h5a ^ 8'(k));
        end
      end
    // Resets in WAIT_STOP after the other two invalid-frame kinds
    // (cg_reset.cp_wait_cause; the loop above covers the stop error): a
    // parity error with a good stop bit (offset 11, the first line-high
    // cycle after it) and a parity error with a missing stop bit (12).
    cut(8'h3c, 0, 11, 2, 1'b1, 1'b1);
    idle(2);
    frame(8'hc3);
    cut(8'h3c, 3, 12, 2, 1'b1, 1'b1);
    idle(2);
    frame(8'h96);
    // A reset in PARITY with the line held low throughout
    // (cg_reset.cp_phase_during, PARITY x steady low): 0x07 has three ones,
    // so its odd-parity bit is 0, and the reset keeps the line at 0.
    cut(8'h07, 0, 9, 2, 1'b0);
    frame(8'h78);
    // A reset in START with the line held high throughout
    // (cg_reset.cp_phase_during, START x steady high): the START cycle
    // carries D0 (DEC-1), so the byte needs D0 = 1; 0x3d's is, and the
    // reset keeps the line at 1.
    cut(8'h3d, 0, 1, 2, 1'b1);
    idle(2);
    frame(8'h87);
    // A reset followed by an idle line longer than a frame (14 cycles, the
    // frame is 11) before the first frame: the first frame after reset at
    // the longest gap class (cg_frame.x_prev_gap none x frame_gap).
    cut(8'h3c, 0, 5, 2, 1'b1);
    idle(14);
    frame(8'h69);
    // 4-cycle resets in DATA with the line toggling during them: alternating,
    // then random.
    cut(8'h0f, 0, 5, 0, 1'b1);
    reset_toggle(4);
    idle(1);
    frame(8'hf0);
    cut(8'h0f, 0, 5, 0, 1'b1);
    reset_noisy(4);
    idle(1);
    frame(8'he1);
    // C: reset lengths 1, 2, 3, 5 in DATA, released with the line low (the
    // next frame's start bit is the first bit after reset) or high.
    begin
      int unsigned lens[6]  = '{1, 1, 2, 3, 5, 5};
      bit          lines[6] = '{0, 1, 1, 0, 0, 1};
      foreach (lens[k]) begin
        cut(8'hc3, 0, 4, lens[k], lines[k]);
        if (lines[k]) idle(1);
        frame(8'h99 ^ 8'(k), 0, 0, 2);
      end
    end
  endtask
endclass

// SRX-REQ-006/007 (D6): a start bit right after each kind of invalid frame.
// After a stop error the line goes high for one cycle (WAIT_STOP -> IDLE),
// then the next start bit follows. After a bad-parity frame with a good stop
// bit, the next start bit follows the stop bit directly: MAS §6 holds
// WAIT_STOP there, so that frame is lost; the supplied RTL accepts it
// (SRX-BUG-001: this stimulus passes on the reference-fixed RTL and fails on
// the supplied one).
class srx_invalid_b2b_seq extends srx_base_seq;
  `uvm_object_utils(srx_invalid_b2b_seq)
  function new(string name = "srx_invalid_b2b_seq");
    super.new(name);
  endfunction
  task body();
    idle(2);
    for (int k = 0; k < 8; k++) begin
      frame(8'h20 + 8'(k), 0, 1 + k % 4, 0);   // stop error, then start at once
      frame(8'h40 + 8'(k), 1, 2, 0);           // parity and stop error, then start at once
      frame(8'h60 + 8'(k), 0, 0, 2);           // valid frame after the recovery
      frame(8'h80 + 8'(k), 1, 0, 0);           // bad parity, good stop, start at once
      // MAS §6 loses this frame (its start bit arrives in WAIT_STOP) and
      // frames the rest of its bits from the first 0 after the line rises;
      // 12 idle cycles let that frame end before the next iteration.
      frame(8'ha0 + 8'(k), 0, 0, 12);
    end
  endtask
endclass

// SRX-REQ-006/011: long line breaks (line held low for many cycles) after
// each kind of frame, then clean frames to prove recovery.
class srx_line_break_seq extends srx_base_seq;
  `uvm_object_utils(srx_line_break_seq)
  int unsigned break_len = 40;
  function new(string name = "srx_line_break_seq");
    super.new(name);
  endfunction
  task brk();
    repeat (break_len) send_bit(1'b0);
    idle(3);
  endtask
  task body();
    idle(2);
    frame(8'h11, 0, 0, 2);
    brk();                                   // from IDLE: an all-zero "frame", then WAIT_STOP
    frame(8'h22, 0, break_len, 2);        // stop error held for the break
    frame(8'h33, 1, break_len, 2);        // parity and stop error held for the break
    frame(8'h44, 1, 0, 0);                // bad parity, good stop ...
    brk();                                   // ... then the break
    repeat (4) frame(8'h55, 0, 0, 1);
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
    frame(8'h11, 0, 0, 2);   // reference good frame
    frame(8'h62, 1, 0, 0);   // bad parity, then no idle
    frame(8'h4b, 0, 0, 4);
  endtask
endclass
