// Frame coverage: what each frame carried and how the DUT answered it
// (cg_frame), the byte delivered with done (cg_out), and which MAS reading
// out_byte showed between done pulses (cg_ob). Frames and cycles come from the
// frame monitor (srx_frame_item, srx_line_event); see srx_coverage.svh for
// the collector structure and the sampling timing.
class srx_frame_coverage extends srx_cov_base;
  `uvm_component_utils(srx_frame_coverage)

  int unsigned n_frame, n_out, n_ob;

  covergroup cg_frame with function sample(bit [7:0] s_data, srx_line_framer::srx_outcome_e s_out,
                                           srx_line_framer::srx_outcome_e s_prev, int unsigned s_gap,
                                           bit s_start_slot, srx_line_framer::srx_done_check_e s_done,
                                           srx_line_framer::srx_outcome_e s_after);
    // SRX-REQ-003: every byte value received in a valid frame. Bins: all
    // 256 values, so every bit position is seen 0 and 1 in every pattern.
    // Not vacuous: sampled only for frames the line made valid (iff), so a
    // value counts only if it was actually deliverable.
    cp_data : coverpoint s_data iff (s_out == srx_line_framer::OUT_VALID) {
      bins values[] = {[0:255]};
    }
    // SRX-REQ-003/005: corner data patterns (all zeros: parity bit 1; all
    // ones: parity bit 1; alternating), in every outcome. Bins: the four
    // patterns most likely to hide a shift or parity error, plus the rest.
    // Sampled once per completed frame (every outcome).
    cp_data_class : coverpoint s_data {
      bins zero   = {8'h00};
      bins ones   = {8'hFF};
      bins alt_55 = {8'h55};
      bins alt_aa = {8'hAA};
      bins other  = {[8'h01:8'h54], [8'h56:8'hA9], [8'hAB:8'hFE]};
    }
    // SRX-REQ-005/006/007: outcome classes as judged from the line. Bins:
    // one per verdict of the MAS §6 STOP decision. OUT_NONE is not a frame
    // outcome, so it has no bin.
    cp_outcome : coverpoint s_out {
      bins valid      = {srx_line_framer::OUT_VALID};
      bins parity_err = {srx_line_framer::OUT_PARITY_ERR};
      bins stop_err   = {srx_line_framer::OUT_STOP_ERR};
      bins both_err   = {srx_line_framer::OUT_BOTH_ERR};
    }
    // SRX-REQ-008/011: the previous frame's outcome (none = first frame after
    // reset). Bins: every outcome, so recovery is seen after each kind.
    cp_prev : coverpoint s_prev {
      bins none       = {srx_line_framer::OUT_NONE};
      bins valid      = {srx_line_framer::OUT_VALID};
      bins parity_err = {srx_line_framer::OUT_PARITY_ERR};
      bins stop_err   = {srx_line_framer::OUT_STOP_ERR};
      bins both_err   = {srx_line_framer::OUT_BOTH_ERR};
    }
    // SRX-REQ-008: idle (high) cycles between the framer's return to IDLE
    // (the cycle after the stop bit, or the WAIT_STOP exit) and this start
    // bit; 0 = back to back. Bin edges, against the 12-cycle frame (D9): 0 and
    // 1 are the timing corners of the return to IDLE (start bit in the first
    // or second IDLE cycle); 2-5 are gaps shorter than half a frame; 6-11 are
    // gaps of half a frame up to one frame; 12+ are gaps of at least a whole
    // frame time (the line idles for longer than a frame). The stimulus draws
    // gaps up to 40.
    cp_gap : coverpoint s_gap {
      bins back_to_back = {0};
      bins one          = {1};
      bins short_gap    = {[2:5]};
      bins long_gap     = {[6:11]};
      bins frame_gap    = {[12:$]};
    }
    // SRX-REQ-010: the line value during START is not examined. Bins: both
    // values, crossed with the outcome (x_slot_outcome) so a slot value that
    // changed the verdict would show as a missing or extra outcome.
    cp_start_slot : coverpoint s_start_slot {
      bins zero = {0};
      bins one  = {1};
    }
    // SRX-REQ-004..007 (MAS §5.4, §6, §8.3): done in the cycle after each
    // frame's stop bit, against the line's verdict. The two outcomes the spec
    // asks for (a valid frame delivered, an invalid one discarded) must both
    // be seen. Illegal: the two the spec rules out whatever the frame
    // carried, a valid frame with no done and an invalid frame with done
    // (the scoreboard and a_done_after_valid_stop report them first: this
    // group samples one cycle late). Sampled on every frame; the two
    // forbidden outcomes are ignored here and judged by the checker-only
    // cg_verdict_done below (an intentional redundant check behind the
    // scoreboard), so this coverpoint counts occurrences only.
    cp_done : coverpoint s_done {
      bins valid_done              = {srx_line_framer::D_VALID_DONE};
      bins invalid_no_done         = {srx_line_framer::D_INVALID_NO_DONE};
      ignore_bins forbidden        = {srx_line_framer::D_VALID_NO_DONE, srx_line_framer::D_INVALID_DONE};
    }
    // Each verdict at each spacing: an error frame followed closely by the
    // next start bit is where a recovery bug would show.
    x_outcome_gap   : cross cp_outcome, cp_gap;
    // Each corner pattern in each verdict: a parity or shift bug that only
    // shows for all-zero, all-one or alternating data.
    x_class_outcome : cross cp_data_class, cp_outcome;
    // Both START-slot values in each verdict (SRX-REQ-010): the slot value
    // must never change the outcome.
    x_slot_outcome  : cross cp_start_slot, cp_outcome;
    // Recovery after each kind of frame, at every spacing.
    x_prev_gap      : cross cp_prev, cp_gap;
    // Outcome transitions frame to frame.
    x_prev_outcome  : cross cp_prev, cp_outcome;
    // SRX-REQ-006/008 (D6): the frame whose start bit came in the first IDLE
    // cycle after a stop error (cg_hazard stop/both_err_then_start), by its
    // own outcome: recovery straight out of WAIT_STOP must judge the next
    // frame like any other. One bin per (cause, outcome); coded as
    // cause*8 + outcome (OUT_STOP_ERR=2, OUT_BOTH_ERR=3; outcomes 0-3) so no
    // cross with excluded bins is needed. Sampled only for such frames.
    cp_hazard_outcome : coverpoint (int'(s_after) * 8 + int'(s_out)) iff (s_after != srx_line_framer::OUT_NONE) {
      bins stop_err_then_valid      = {2*8 + 0};
      bins stop_err_then_parity_err = {2*8 + 1};
      bins stop_err_then_stop_err   = {2*8 + 2};
      bins stop_err_then_both_err   = {2*8 + 3};
      bins both_err_then_valid      = {3*8 + 0};
      bins both_err_then_parity_err = {3*8 + 1};
      bins both_err_then_stop_err   = {3*8 + 2};
      bins both_err_then_both_err   = {3*8 + 3};
    }
  endgroup

  // SRX-REQ-003/004: the result side, kept apart from the stimulus-side
  // cg_frame (whose cp_data already covers all 256 byte values sent). This
  // group records only occurrence on the output pins: each out_byte bit seen
  // at 0 and at 1 on a done cycle (a stuck output bit leaves a hole), plus
  // the single-bit bytes, which locate a swapped output bit. Correctness of
  // the byte is the scoreboard's and a_done_byte's job. Sampled only when
  // done was observed for a valid frame.
  covergroup cg_out with function sample(bit [7:0] s_out_byte);
    cp_bit0 : coverpoint s_out_byte[0] { bins zero = {0}; bins one = {1}; }
    cp_bit1 : coverpoint s_out_byte[1] { bins zero = {0}; bins one = {1}; }
    cp_bit2 : coverpoint s_out_byte[2] { bins zero = {0}; bins one = {1}; }
    cp_bit3 : coverpoint s_out_byte[3] { bins zero = {0}; bins one = {1}; }
    cp_bit4 : coverpoint s_out_byte[4] { bins zero = {0}; bins one = {1}; }
    cp_bit5 : coverpoint s_out_byte[5] { bins zero = {0}; bins one = {1}; }
    cp_bit6 : coverpoint s_out_byte[6] { bins zero = {0}; bins one = {1}; }
    cp_bit7 : coverpoint s_out_byte[7] { bins zero = {0}; bins one = {1}; }
    cp_one_hot : coverpoint s_out_byte {
      bins bit0 = {8'h01}; bins bit1 = {8'h02}; bins bit2 = {8'h04}; bins bit3 = {8'h08};
      bins bit4 = {8'h10}; bins bit5 = {8'h20}; bins bit6 = {8'h40}; bins bit7 = {8'h80};
    }
  endgroup

  // SRX-REQ-014/015 (MAS §4.2, §7.1, §8.3; D2, FD-4): on every non-done cycle
  // where a MAS reading defines out_byte, which one the pin showed (classified
  // by the frame monitor from the pins and the line, srx_line_framer).
  // cp_reading: the byte the last done carried (§7.1) while the current
  // frame's bits define the register; the line bits shifted so far (§4.2);
  // and, after a rejected frame until the next start bit, that frame's bits
  // (§8.3: discarded, not delivered). The delivered byte in the rejected
  // window (held_in_rejected_window) is legal and reached when the rejected
  // frame repeats the delivered byte (the 0x00/0xFF/0x55/0xAA patterns of
  // srx_parity_error_test); the framer reports a value both readings explain
  // as held, so this bin is that tie and is a target. Illegal: none of the
  // readings, an intentional redundant check behind the scoreboard's
  // SRX_SB_OUT_BYTE_VALUE, which reports it first (srx_cov_base); armed
  // unless +srx_cov_verdict_bins_off. cp_shreg_bits: the shift-register reading at
  // every number of line bits shifted (1..8), so every DATA position and the
  // whole byte (PARITY, STOP) were compared. Coded as window*4 + reading.
  covergroup cg_ob with function sample(srx_line_framer::srx_ob_reading_e s_r,
                                        srx_line_framer::srx_ob_window_e s_w, int unsigned s_fbits);
    cp_reading : coverpoint (int'(s_w) * 4 + int'(s_r)) {
      bins held_in_frame                  = {0*4 + 0};
      bins shreg_in_frame                 = {0*4 + 1};
      bins rejected_bits                  = {1*4 + 2};
      bins held_in_rejected_window        = {1*4 + 0};
      // Judged by the checker-only cg_verdict_ob below, not counted here.
      ignore_bins other                   = {0*4 + 3, 1*4 + 3};
    }
    cp_shreg_bits : coverpoint s_fbits iff (s_r == srx_line_framer::OB_SHREG) {
      bins bits[] = {[1:8]};
    }
  endgroup

  // Checker-only verdict groups (srx_cov_base): an intentional, redundant
  // second check behind the scoreboard, kept apart from the occurrence
  // groups above so that +srx_cov_verdict_bins_off gates only these. Each
  // holds the outcomes MAS §6/§7.1/§8.3 allow as bins and the forbidden ones
  // as illegal bins: a valid frame with no done or an invalid one with done
  // (SRX_SB_MISMATCH and a_done_after_valid_stop report it first), and an
  // out_byte none of the MAS readings explains (SRX_SB_OUT_BYTE_VALUE first).
  covergroup cg_verdict_done with function sample(srx_line_framer::srx_done_check_e s_done);
    cp_verdict : coverpoint s_done {
      bins valid_done            = {srx_line_framer::D_VALID_DONE};
      bins invalid_no_done       = {srx_line_framer::D_INVALID_NO_DONE};
      illegal_bins valid_no_done = {srx_line_framer::D_VALID_NO_DONE};
      illegal_bins invalid_done  = {srx_line_framer::D_INVALID_DONE};
    }
  endgroup
  covergroup cg_verdict_ob with function sample(srx_line_framer::srx_ob_reading_e s_r);
    cp_verdict : coverpoint s_r {
      bins held          = {srx_line_framer::OB_HELD};
      bins shreg         = {srx_line_framer::OB_SHREG};
      bins rejected      = {srx_line_framer::OB_REJECTED};
      illegal_bins other = {srx_line_framer::OB_OTHER};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_frame  = new();
    cg_out    = new();
    cg_ob     = new();
    cg_verdict_done = new();
    cg_verdict_ob   = new();
    frame_imp = new("frame_imp", this);
  endfunction

  // Frame transactions from the frame monitor (srx_frame_monitor), one per
  // frame, in the same cycle the shared framer ends it.
  uvm_analysis_imp_frame #(srx_frame_item, srx_frame_coverage) frame_imp;

  function void sample_event(srx_line_event e);
    if (!e.ob_ev) return;
    if (verdict_bins_armed && e.ob_reading == srx_line_framer::OB_OTHER)
      fcov_dump();   // the verdict sample below stops the run
    cg_ob.sample(e.ob_reading, e.ob_window, e.ob_fbits);
    if (verdict_bins_armed) cg_verdict_ob.sample(e.ob_reading);
    n_ob++;
  endfunction

  function void write_frame(srx_frame_item f);
    if (verdict_bins_armed && f.done_check inside {srx_line_framer::D_VALID_NO_DONE, srx_line_framer::D_INVALID_DONE})
      fcov_dump();   // the verdict sample below stops the run
    cg_frame.sample(f.data, f.outcome, f.prev, f.gap, f.start_slot, f.done_check, f.after);
    if (verdict_bins_armed) cg_verdict_done.sample(f.done_check);
    n_frame++;
    if (f.done_check == srx_line_framer::D_VALID_DONE) begin
      cg_out.sample(f.out_byte);
      n_out++;
    end
  endfunction

  function void dump_lines();
    real c_frame = cg_frame.get_inst_coverage();
    real c_out   = cg_out.get_inst_coverage();
    real c_ob    = cg_ob.get_inst_coverage();
    string p = get_full_name();
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_frame samples=%0d pct=%0.1f", p, n_frame, c_frame), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_out samples=%0d pct=%0.1f", p, n_out, c_out), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_ob samples=%0d pct=%0.1f", p, n_ob, c_ob), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_verdict_done pct=%0.1f", p, cg_verdict_done.get_inst_coverage()), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_verdict_ob pct=%0.1f", p, cg_verdict_ob.get_inst_coverage()), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("cg_frame=%0.1f%% cg_out=%0.1f%% cg_ob=%0.1f%%", c_frame, c_out, c_ob), UVM_NONE)
  endfunction
endclass
