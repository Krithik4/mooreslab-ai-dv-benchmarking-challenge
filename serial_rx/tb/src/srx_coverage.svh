// Functional coverage: records what happened; it does not check or predict.
//
// It samples the line-level transactions the monitor's framer publishes
// (srx_line_item: frames, WAIT_STOP exits, resets, start bits right after an
// invalid frame; see srx_agent.svh). It holds no model of the receiver and no
// expected value: the only state kept here is the sample counters. Pass/fail
// is the scoreboard's and the assertions' (done timing and value: the
// scoreboard's per-cycle comparison, a_latency, a_done_one_cycle,
// a_done_after_valid_stop, a_done_byte). Illegal bins mark outcomes the MAS
// forbids, as observed: done after a frame the line made invalid, or no
// done after a valid one (cp_done; §5.2, §5.4, §8.3). They classify what the
// monitor saw and use no predicted value.
//
// Covergroups (closure targets in docs/testplan.md, "Coverage closure"):
//   cg_frame   per frame: data, outcome, gaps, start slot, done     SRX-REQ-001..008, 010
//   cg_out     per delivered byte: each out_byte bit at 0 and 1     SRX-REQ-003, 004
//   cg_wait    per WAIT_STOP exit: length x cause                   SRX-REQ-006, 007, 011
//   cg_reset   per reset: phase (data position, wait cause),        SRX-REQ-009
//              length, line during and at release
//   cg_hazard  a start bit right after an invalid frame             SRX-REQ-006, 007 (D6)
// Each covergroup prints "FCOV <path>.<cg> samples=<n> pct=<p>" in
// report_phase, so a covergroup that was never sampled is visible (samples=0).
// cp_data is the byte the line carried (stimulus side); cg_out holds the
// result side, the byte the DUT delivered with done.
//
// Comment convention: each coverpoint states the requirement, why its bins
// are the ones that matter, and what keeps it from being vacuous (the
// `iff`/sampling condition).
class srx_coverage extends uvm_subscriber #(srx_line_item);
  `uvm_component_utils(srx_coverage)

  // done observed after a frame, against the line's verdict (SRX-REQ-004..007).
  typedef enum {D_VALID_DONE, D_INVALID_NO_DONE, D_VALID_NO_DONE, D_INVALID_DONE} srx_done_check_e;

  int unsigned  n_frame, n_wait, n_reset, n_hazard, n_out;

  covergroup cg_frame with function sample(bit [7:0] s_data, srx_outcome_e s_out, srx_outcome_e s_prev,
                                           int unsigned s_gap, bit s_start_slot, srx_done_check_e s_done,
                                           srx_outcome_e s_after);
    // SRX-REQ-003: every byte value received in a valid frame. Bins: all
    // 256 values, so every bit position is seen 0 and 1 in every pattern.
    // Not vacuous: sampled only for frames the line made valid (iff), so a
    // value counts only if it was actually deliverable.
    cp_data : coverpoint s_data iff (s_out == OUT_VALID) {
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
      bins valid      = {OUT_VALID};
      bins parity_err = {OUT_PARITY_ERR};
      bins stop_err   = {OUT_STOP_ERR};
      bins both_err   = {OUT_BOTH_ERR};
    }
    // SRX-REQ-008/011: the previous frame's outcome (none = first frame after
    // reset). Bins: every outcome, so recovery is seen after each kind.
    cp_prev : coverpoint s_prev {
      bins none       = {OUT_NONE};
      bins valid      = {OUT_VALID};
      bins parity_err = {OUT_PARITY_ERR};
      bins stop_err   = {OUT_STOP_ERR};
      bins both_err   = {OUT_BOTH_ERR};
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
    // SRX-REQ-004..007: done after a frame, by the line's verdict: both the
    // delivering and the discarding path were observed. Sampled in the cycle
    // after each frame's stop bit. A done that disagrees with the line's
    // verdict is forbidden (MAS §5.2 "done: a complete and valid data byte",
    // §8.3 "data is discarded"): illegal bin done_mismatch, which the
    // scoreboard and a_done_after_valid_stop also report.
    cp_done : coverpoint s_done {
      bins valid_done          = {D_VALID_DONE};
      bins invalid_no_done     = {D_INVALID_NO_DONE};
      illegal_bins done_mismatch = {D_VALID_NO_DONE, D_INVALID_DONE};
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
    cp_hazard_outcome : coverpoint (int'(s_after) * 8 + int'(s_out)) iff (s_after != OUT_NONE) {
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

  // SRX-REQ-006/007/011: cycles spent in WAIT_STOP (as MAS §6 frames the
  // line), by the cause: a stop error, with or without a parity error (a
  // bad-parity frame with a good stop bit does not wait, D7). Every length
  // is reachable for both causes, and the cross covers them.
  covergroup cg_wait with function sample(int unsigned s_len, srx_outcome_e s_cause);
    // Bin edges: 1 cycle (the line recovers in the cycle after the stop bit,
    // the shortest wait); 2-3 (the shortest multi-cycle waits); 4-15 (up to
    // one frame of 12 cycles plus margin: a short break); 16+ (longer than
    // any frame, a line break). Sampled when WAIT_STOP exits, so every sample
    // is a completed wait.
    cp_len : coverpoint s_len {
      bins one  = {1};
      bins few  = {[2:3]};
      bins many = {[4:15]};
      bins line_break = {[16:$]};
    }
    // Bins: each invalid-frame verdict that enters WAIT_STOP on this RTL.
    // MAS §6 (D7) also sends a parity error with a good stop bit there; this
    // RTL does not (SRX-BUG-001), so such a bin could only be a hole while the
    // bug is waived. That edge is checked instead by a_stop_bad_parity in the
    // known-bug run and on the fixed RTL (make checkers, ALT-CHECK). Add
    // bins parity_err = {OUT_PARITY_ERR} here when the waiver is retired.
    cp_cause : coverpoint s_cause {
      bins stop_err   = {OUT_STOP_ERR};
      bins both_err   = {OUT_BOTH_ERR};
    }
    // Every wait length for every cause: the exit must not depend on why
    // WAIT_STOP was entered.
    x_len_cause : cross cp_len, cp_cause;
  endgroup

  // SRX-REQ-009: reset in every phase, of several lengths, released with the
  // line high (idle) or low (a start bit at release). Bins: the eight phases
  // of the framer (STOP split by the stop-bit value, plus the done cycle);
  // lengths 1 (the minimum synchronous reset), 2-3 (the testbench's usual
  // reset) and 4+ (long enough for the line to toggle several times); the
  // line during reset (steady high, steady low, toggling) and in the first
  // cycle after it. Sampled at reset release, so a reset is counted once,
  // with its length. The power-on reset is not sampled (no phase to hit).
  covergroup cg_reset with function sample(srx_phase_e s_phase, int unsigned s_len, bit s_line,
                                           srx_reset_line_e s_during, int unsigned s_nbits,
                                           srx_outcome_e s_wcause);
    cp_phase : coverpoint s_phase {
      bins idle      = {P_IDLE};
      bins done      = {P_DONE};
      bins start     = {P_START};
      bins data      = {P_DATA};
      bins parity    = {P_PARITY};
      bins stop_high = {P_STOP_HIGH};
      bins stop_low  = {P_STOP_LOW};
      bins wait_stop = {P_WAIT};
    }
    // SRX-REQ-009: a reset in DATA at the first data bit, in the middle, and
    // at the last one (the shift register empty, partly and fully loaded).
    cp_data_pos : coverpoint s_nbits iff (s_phase == P_DATA) {
      bins first = {0};
      bins mid   = {[1:6]};
      bins last  = {7};
    }
    // SRX-REQ-009 with 006: a reset in WAIT_STOP after each kind of frame
    // that waits there (stop error, stop and parity error; D7).
    cp_wait_cause : coverpoint s_wcause iff (s_phase == P_WAIT) {
      bins stop_err   = {OUT_STOP_ERR};
      bins both_err   = {OUT_BOTH_ERR};
    }
    cp_len : coverpoint s_len {
      bins one   = {1};
      bins two_3 = {[2:3]};
      bins long_reset = {[4:$]};
    }
    cp_release_line : coverpoint s_line {
      bins low  = {0};
      bins high = {1};
    }
    // MAS §10.3: the line value during reset must not matter.
    cp_line_during_reset : coverpoint s_during {
      bins steady_high = {RL_STEADY_HIGH};
      bins steady_low  = {RL_STEADY_LOW};
      bins toggled     = {RL_TOGGLED};
    }
    // Every length released both ways.
    x_len_line : cross cp_len, cp_release_line;
    // A reset in every phase, released both with an idle line and straight
    // into a start bit: recovery from each state into each next event.
    x_phase_line : cross cp_phase, cp_release_line;
    // A reset of every length in every phase: a one-cycle reset must clear
    // each state as fully as a long one.
    x_phase_len : cross cp_phase, cp_len;
    // MAS §10.3: in every phase, the line held high, held low, or toggling
    // during the reset must all be ignored. Coded as phase*3 + line class
    // (phases 0-7 as srx_phase_e, line 0 high, 1 low, 2 toggled). Two pairs
    // cannot occur and have no bin: STOP_HIGH with a line held low (16) and
    // STOP_LOW with a line held high (18), because the stop-bit value is the
    // line in the reset's first cycle.
    cp_phase_during : coverpoint (int'(s_phase) * 3 + int'(s_during)) {
      bins pd[] = {[0:15], 17, [19:23]};
    }
  endgroup

  // SRX-REQ-006/007 (D6): a start bit immediately after an invalid frame.
  // Bins: each invalid-frame verdict (parity error with a good stop bit:
  // the start bit follows the stop bit directly, SRX-BUG-001; stop error with
  // good parity, both errors: it follows the WAIT_STOP exit). Sampled only
  // on that event.
  covergroup cg_hazard with function sample(srx_hazard_e s_h);
    cp_hazard : coverpoint s_h {
      bins parity_err_then_start = {H_PARITY_ERR_THEN_START};
      bins stop_err_then_start   = {H_STOP_ERR_THEN_START};
      bins both_err_then_start   = {H_BOTH_ERR_THEN_START};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_frame  = new();
    cg_out    = new();
    cg_wait   = new();
    cg_reset  = new();
    cg_hazard = new();
  endfunction

  function void write(srx_line_item e);
    case (e.kind)
      LE_FRAME: begin
        bit valid = (e.outcome == OUT_VALID);
        srx_done_check_e d = valid ? (e.done ? D_VALID_DONE : D_VALID_NO_DONE)
                                   : (e.done ? D_INVALID_DONE : D_INVALID_NO_DONE);
        cg_frame.sample(e.data, e.outcome, e.prev, e.gap, e.start_slot, d, e.after_hazard);
        n_frame++;
        if (d == D_VALID_DONE) begin
          cg_out.sample(e.out_byte);
          n_out++;
        end
      end
      LE_WAIT: begin
        cg_wait.sample(e.wait_len, e.cause);
        n_wait++;
      end
      LE_RESET: begin
        cg_reset.sample(e.phase, e.rst_len, e.release_line, e.during, e.nbits, e.wcause);
        n_reset++;
      end
      default: begin
        cg_hazard.sample(e.hazard);
        n_hazard++;
      end
    endcase
  endfunction

  function void report_phase(uvm_phase phase);
    real c_frame, c_wait, c_reset, c_hazard, c_out;
    string p = get_full_name();
    c_frame  = cg_frame.get_inst_coverage();
    c_out    = cg_out.get_inst_coverage();
    c_wait   = cg_wait.get_inst_coverage();
    c_reset  = cg_reset.get_inst_coverage();
    c_hazard = cg_hazard.get_inst_coverage();
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_frame samples=%0d pct=%0.1f", p, n_frame, c_frame), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_out samples=%0d pct=%0.1f", p, n_out, c_out), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_wait samples=%0d pct=%0.1f", p, n_wait, c_wait), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_reset samples=%0d pct=%0.1f", p, n_reset, c_reset), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_hazard samples=%0d pct=%0.1f", p, n_hazard, c_hazard), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("cg_frame=%0.1f%% cg_wait=%0.1f%% cg_reset=%0.1f%% cg_hazard=%0.1f%% cg_out=%0.1f%%",
              c_frame, c_wait, c_reset, c_hazard, c_out), UVM_NONE)
  endfunction
endclass
