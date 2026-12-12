// Functional coverage of the stimulus and of the observed outcome.
//
// Frames are delimited from the observed `in`/`reset` pins by a small private
// framer that follows the MAS §6 FSM (it does not use the reference model or
// any DUT signal). Frame validity is judged by the framer from the line
// (parity over data + parity bit, stop bit); `done` is taken from the pins.
// Covergroups (closure targets in docs/testplan.md, "Coverage closure"):
//   cg_cycle   per cycle: done pulse, quiet, reset (pins only)      SRX-REQ-004, 009
//   cg_frame   per frame: data, outcome, gaps, start slot, done     SRX-REQ-001..008, 010
//   cg_out     per delivered byte: each out_byte bit at 0 and 1     SRX-REQ-003, 004
//   cg_wait    per WAIT_STOP exit: length x cause                   SRX-REQ-006, 007, 011
//   cg_reset   per reset: phase (data position, wait cause),        SRX-REQ-009
//              length, line during and at release
//   cg_hazard  a start bit right after an invalid frame             SRX-REQ-006, 007 (D6)
// Each covergroup prints "FCOV <path>.<cg> samples=<n> pct=<p>" (fcov_dump),
// so a covergroup that was never sampled is visible (samples=0). The lines are
// printed once per run: in report_phase, or, if the run ends early, in
// pre_abort (UVM_FATAL, error limit) or just before an illegal bin stops it.
//
// Coverage measures; the scoreboard and the assertions judge. Whether done
// came in the right cycle is not judged here: no covergroup compares done
// with an expected slot. The one illegal bin is on observed pins alone:
// cg_cycle.cp_done.held, done high in two consecutive cycles, which MAS §5.4
// ("for a single clock cycle") rules out whatever the line carried. It is
// sampled one cycle late so that the scoreboard and a_done_one_cycle report
// first. cg_frame.cp_done only records the outcome classes; it has no illegal
// bins (they would repeat the scoreboard). cp_data is the byte the line carried
// (stimulus side); cg_out holds the result side, the byte the DUT
// delivered with done.
//
// SRX-BUG-001 under the waiver (D8): the framer always follows MAS §6. At
// the defect's signature (a start bit right after a bad-parity frame with a
// good stop bit) the frame the DUT receives depends on whether the DUT has
// the defect, which only the outputs reveal. So the framer goes "blind": it
// keeps following §6, and until the two possible paths agree again it
// samples only what the line alone decides (frame data, outcome, gaps, waits,
// hazards, as §6 frames the line). What pairs the DUT's done with a frame
// (cg_frame.cp_done, cg_out) is not sampled in the window; cg_cycle uses the
// pins only, so it is sampled there too. Knowing when they agree needs the RTL path, which lives in a
// separate waiver-only helper (srx_bug001_shadow, below), not in the framer.
// It is deleted with the waiver once the RTL is fixed (testplan, "Retiring
// the SRX-BUG-001 waiver"). This is correct for both the defective and a
// fixed RTL (fix check in scripts/mutate.py); frames inside the window are
// checked by the scoreboard and the assertions, and counted (blind_windows=).
//
// Comment convention: each coverpoint states the requirement, why its bins
// are the ones that matter, and what keeps it from being vacuous (the
// `iff`/sampling condition).
// WAIVER-ONLY HELPER for SRX-BUG-001 (used only with +waive_SRX_BUG_001;
// remove together with the waiver). It follows the defective RTL path,
// STOP -> IDLE on a high stop bit whatever the parity, from the defect's
// signature on, so that coverage knows when the MAS §6 path and the RTL path
// are back in the same state. It never decides pass/fail and is never
// sampled into a covergroup.
class srx_bug001_shadow;
  srx_state_e  state;
  int unsigned nbits;
  bit          par, just_done;
  // The RTL takes the signature's 0 as a start bit.
  function void start();
    state = S_START; just_done = 0;
  endfunction
  function void step(bit in);
    just_done = 0;
    case (state)
      S_IDLE:   if (!in) state = S_START;
      S_START:  begin state = S_DATA; nbits = 0; par = 0; end
      S_DATA:   begin par ^= in; nbits++; if (nbits == 8) state = S_PARITY; end
      S_PARITY: begin par ^= in; state = S_STOP; end
      S_STOP:   if (in) begin state = S_IDLE; just_done = par; end
                else state = S_WAIT_STOP;
      default:  if (in) state = S_IDLE;
    endcase
  endfunction
  // Same state as the framer: same frame position (DATA: same bit count, so
  // the same start bit) and the same done expectation.
  function bit agrees(srx_state_e f_state, bit f_just_done, int unsigned f_nbits);
    return f_state == state && f_just_done == just_done && (f_state != S_DATA || f_nbits == nbits);
  endfunction
endclass

class srx_coverage extends uvm_subscriber #(srx_cycle_item);
  `uvm_component_utils(srx_coverage)

  // Frame outcome as judged from the line (MAS §6, §8.3).
  typedef enum {OUT_VALID, OUT_PARITY_ERR, OUT_STOP_ERR, OUT_BOTH_ERR, OUT_NONE} srx_outcome_e;
  // Where a reset lands (SRX-REQ-009). P_DONE is the IDLE cycle in which done
  // is high for the frame just received; STOP is split by the stop-bit value.
  typedef enum {P_IDLE, P_DONE, P_START, P_DATA, P_PARITY, P_STOP_HIGH, P_STOP_LOW, P_WAIT} srx_phase_e;
  // Line events right after an invalid frame (SRX-REQ-006/007, D6).
  typedef enum {H_PARITY_ERR_THEN_START, H_STOP_ERR_THEN_START, H_BOTH_ERR_THEN_START} srx_hazard_e;
  // Line value over all cycles of one reset (SRX-REQ-009, MAS §10.3).
  typedef enum {RL_STEADY_HIGH, RL_STEADY_LOW, RL_TOGGLED} srx_reset_line_e;
  // done observed after a frame, against the line's verdict (SRX-REQ-004..007).
  typedef enum {D_VALID_DONE, D_INVALID_NO_DONE, D_VALID_NO_DONE, D_INVALID_DONE} srx_done_check_e;

  // ------------------------------------------------------ private framer
  srx_state_e   f_state;
  bit           f_valid;          // a reset has been seen
  int unsigned  f_nbits;
  bit [7:0]     f_shreg;
  bit           f_par;            // XOR of data + parity bits (1 = odd = valid)
  bit           f_wait_from_parity;   // WAIT_STOP entered from a bad-parity, good-stop frame
  bit           f_just_done;      // this cycle is the done cycle of a valid frame

  // Frame bookkeeping.
  int unsigned  idle_run, gap_before, wait_len;
  bit           start_slot;
  srx_outcome_e prev_outcome = OUT_NONE, last_outcome = OUT_NONE, wait_cause = OUT_NONE;
  bit [7:0]     frame_data;
  bit           pending_outcome;  // frame just ended: sample with next cycle's done
  // Reset bookkeeping.
  srx_phase_e   reset_phase;
  int unsigned  reset_nbits;
  srx_outcome_e reset_wcause = OUT_NONE;
  int unsigned  reset_len;
  bit           in_reset;
  bit           reset_saw0, reset_saw1;   // line values seen during this reset

  int unsigned  n_frame, n_wait, n_reset, n_hazard, n_cycle, n_out;
  bit           dumped;           // FCOV lines already printed
  // cg_cycle is sampled one cycle late: a hit illegal bin stops the run
  // ($stop), and this subscriber is called before the scoreboard, so the
  // delay lets the scoreboard print its diagnostic for that cycle first.
  bit           cyc_pending;
  bit           cyc_done, cyc_prev_done, cyc_reset;   // pins of the pending cycle
  bit           last_done;        // done in the previous cycle
  // +waive_SRX_BUG_001: go blind at the defect's signature (see header).
  bit           waive_bug001;
  bit           blind;            // done-dependent sampling suspended until the paths agree
  bit           pending_sample;   // the frame in pending_outcome ended outside a blind window (done known)
  srx_outcome_e after_hazard = OUT_NONE;  // this frame's start bit came right after a stop error (D6)
  srx_outcome_e last_after_hazard = OUT_NONE;
  int unsigned  n_blind;
  srx_bug001_shadow shadow = new();  // waiver-only helper (see above)

  covergroup cg_frame with function sample(bit [7:0] s_data, srx_outcome_e s_out, srx_outcome_e s_prev,
                                           int unsigned s_gap, bit s_start_slot, srx_done_check_e s_done,
                                           bit s_done_known, srx_outcome_e s_after);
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
    // after each frame's stop bit. A wrong done is not judged here (it is a
    // scoreboard mismatch and an assertion failure), so those two values
    // are ignored, not counted.
    cp_done : coverpoint s_done iff (s_done_known) {
      bins valid_done          = {D_VALID_DONE};
      bins invalid_no_done     = {D_INVALID_NO_DONE};
      ignore_bins judged_elsewhere = {D_VALID_NO_DONE, D_INVALID_DONE};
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
  // done was observed for a valid frame, outside an SRX-BUG-001 blind window.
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
  // line), by the cause. After a bad-parity frame with a good stop bit,
  // WAIT_STOP lasts one cycle unless 0s follow the stop bit; that start is
  // the SRX-BUG-001 hazard (cg_hazard). Waits depend only on the line, so
  // they are sampled inside blind windows too (see header): every length is
  // reachable for every cause, and the cross covers all three.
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
    // Bins: each invalid-frame verdict that enters WAIT_STOP.
    cp_cause : coverpoint s_cause {
      bins parity_err = {OUT_PARITY_ERR};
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
    // SRX-REQ-009 with 006/007: a reset in WAIT_STOP after each kind of
    // invalid frame (parity error, stop error, both).
    cp_wait_cause : coverpoint s_wcause iff (s_phase == P_WAIT) {
      bins parity_err = {OUT_PARITY_ERR};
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
  // Bins: each invalid-frame verdict (parity error with a good stop bit,
  // stop error with good parity, both errors); the parity-only case exits
  // WAIT_STOP differently (its stop bit was high). Sampled only on that event.
  covergroup cg_hazard with function sample(srx_hazard_e s_h);
    cp_hazard : coverpoint s_h {
      bins parity_err_then_start = {H_PARITY_ERR_THEN_START};
      bins stop_err_then_start   = {H_STOP_ERR_THEN_START};
      bins both_err_then_start   = {H_BOTH_ERR_THEN_START};
    }
  endgroup

  // SRX-REQ-004/009 (MAS §5.4, done "for a single clock cycle on successful
  // reception"; §10.2 reset): occurrence of done in every cycle, from the
  // pins alone (no framer state, no expected slot; whether a done belongs to
  // a valid frame is the scoreboard's and a_done_after_valid_stop's).
  // cp_done: the cycle a pulse rises, and quiet cycles (including the cycle
  // after a pulse). Illegal: done high in two consecutive cycles, which no
  // line can make legal. cp_reset: cycles with reset low and high, so the
  // reset cycles are sampled too. Sampled every cycle after the first reset
  // edge, so it cannot be vacuous.
  covergroup cg_cycle with function sample(bit s_done, bit s_prev_done, bit s_reset);
    cp_done : coverpoint {s_prev_done, s_done} {
      bins quiet         = {2'b00, 2'b10};
      bins pulse         = {2'b01};
      illegal_bins held  = {2'b11};
    }
    cp_reset : coverpoint s_reset {
      bins running  = {0};
      bins in_reset = {1};
    }
    // done x reset (§5.4, §10.2): a pulse and a quiet cycle with reset low,
    // and with reset high (a reset asserted in the cycle a done is shown,
    // and quiet reset cycles). Encoded as one coverpoint on the pair.
    cp_done_reset : coverpoint {s_reset, s_prev_done, s_done} {
      bins running_quiet = {3'b000, 3'b010};
      bins running_pulse = {3'b001};
      bins reset_quiet   = {3'b100, 3'b110};
      bins reset_pulse   = {3'b101};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_cycle  = new();
    cg_frame  = new();
    cg_out    = new();
    cg_wait   = new();
    cg_reset  = new();
    cg_hazard = new();
  endfunction

  function void build_phase(uvm_phase phase);
    waive_bug001 = $test$plusargs("waive_SRX_BUG_001");
  endfunction

  function srx_phase_e phase_of(bit in);
    case (f_state)
      S_IDLE:   return f_just_done ? P_DONE : P_IDLE;
      S_START:  return P_START;
      S_DATA:   return P_DATA;
      S_PARITY: return P_PARITY;
      S_STOP:   return in ? P_STOP_HIGH : P_STOP_LOW;
      default:  return P_WAIT;
    endcase
  endfunction

  function void write(srx_cycle_item t);
    srx_state_e s;
    bit was_just_done;
    bit was_blind;
    bit prev_done;
    if (cyc_pending) begin
      if (cyc_prev_done && cyc_done) fcov_dump();  // the sample below stops the run
      cg_cycle.sample(cyc_done, cyc_prev_done, cyc_reset);
      n_cycle++;
      cyc_pending = 0;
    end
    prev_done = last_done;
    last_done = t.done;
    // A frame that ended at the previous edge: done appears now.
    if (pending_outcome) begin
      bit valid = (last_outcome == OUT_VALID);
      srx_done_check_e d = valid ? (t.done ? D_VALID_DONE : D_VALID_NO_DONE)
                                 : (t.done ? D_INVALID_DONE : D_INVALID_NO_DONE);
      cg_frame.sample(frame_data, last_outcome, prev_outcome, gap_before, start_slot, d,
                      pending_sample, last_after_hazard);
      n_frame++;
      if (pending_sample && d == D_VALID_DONE) begin
        cg_out.sample(t.out_byte);
        n_out++;
      end
      prev_outcome = last_outcome;
      pending_outcome = 0;
    end
    // Reset: record the phase it hit and its length; sample at release.
    if (t.reset) begin
      // Reset cycles are sampled too (cp_reset.in_reset).
      if (f_valid) begin
        cyc_done = t.done; cyc_prev_done = prev_done; cyc_reset = 1;
        cyc_pending = 1;
      end
      if (!in_reset) begin
        reset_phase = phase_of(t.in);
        reset_nbits  = f_nbits;       // data bits already shifted (P_DATA)
        reset_wcause = wait_cause;    // why the framer waits (P_WAIT)
        reset_len = 0;
        reset_saw0 = 0; reset_saw1 = 0;
      end
      if (t.in) reset_saw1 = 1; else reset_saw0 = 1;
      in_reset = 1;
      reset_len++;
      f_state = S_IDLE; f_just_done = 0; f_wait_from_parity = 0;
      blind = 0;
      idle_run = 0; prev_outcome = OUT_NONE; after_hazard = OUT_NONE;
      return;
    end
    if (in_reset) begin
      if (f_valid) begin
        cg_reset.sample(reset_phase, reset_len, t.in,
                        (reset_saw0 && reset_saw1) ? RL_TOGGLED : reset_saw1 ? RL_STEADY_HIGH : RL_STEADY_LOW,
                        reset_nbits, reset_wcause);
        n_reset++;
      end
      f_valid = 1;
      in_reset = 0;
    end
    if (!f_valid) return;
    // Per-cycle done occurrence (pins only, so also inside blind windows).
    cyc_done = t.done; cyc_prev_done = prev_done; cyc_reset = 0;
    cyc_pending = 1;
    was_blind = blind;
    if (was_blind) shadow.step(t.in);
    s = f_state;
    was_just_done = f_just_done;
    f_just_done = 0;
    case (s)
      S_IDLE: begin
        if (!t.in) begin
          gap_before = idle_run;
          f_state = S_START;
          after_hazard = OUT_NONE;   // set below if this start bit is a hazard
        end else idle_run++;
      end
      S_START: begin
        start_slot = t.in;
        f_nbits = 0; f_par = 0;
        f_state = S_DATA;
      end
      S_DATA: begin
        f_shreg = {t.in, f_shreg[7:1]};
        f_par ^= t.in;
        f_nbits++;
        if (f_nbits == 8) f_state = S_PARITY;
      end
      S_PARITY: begin
        f_par ^= t.in;
        f_state = S_STOP;
      end
      S_STOP: begin
        frame_data = f_shreg;
        last_after_hazard = after_hazard;
        if (f_par && t.in)       last_outcome = OUT_VALID;
        else if (!f_par && t.in) last_outcome = OUT_PARITY_ERR;
        else if (f_par)          last_outcome = OUT_STOP_ERR;
        else                     last_outcome = OUT_BOTH_ERR;
        pending_outcome = 1;
        pending_sample = !blind;
        idle_run = 0;
        if (last_outcome == OUT_VALID) begin
          f_state = S_IDLE;
          f_just_done = 1;
        end else begin
          f_state = S_WAIT_STOP;
          f_wait_from_parity = t.in;
          wait_cause = last_outcome;
          wait_len = 0;
        end
      end
      default: begin   // S_WAIT_STOP
        wait_len++;
        if (f_wait_from_parity && wait_len == 1 && !t.in) begin
          cg_hazard.sample(H_PARITY_ERR_THEN_START);
          n_hazard++;
          if (waive_bug001 && !blind) begin
            // SRX-BUG-001 signature: MAS §6 holds WAIT_STOP (this path);
            // the RTL takes this bit as a start bit (the shadow).
            blind = 1;
            n_blind++;
            shadow.start();
          end
        end
        if (t.in) begin
          cg_wait.sample(wait_len, wait_cause);
          n_wait++;
          f_state = S_IDLE;
          f_wait_from_parity = 0;
          idle_run = 0;
        end
      end
    endcase
    // A start bit in the first IDLE cycle after leaving WAIT_STOP on a stop
    // error: the next frame follows the recovering high bit with no gap.
    if (s == S_IDLE && !t.in && gap_before == 0 && !was_just_done &&
        (prev_outcome == OUT_STOP_ERR || prev_outcome == OUT_BOTH_ERR)) begin
      cg_hazard.sample(prev_outcome == OUT_STOP_ERR ? H_STOP_ERR_THEN_START : H_BOTH_ERR_THEN_START);
      n_hazard++;
      after_hazard = prev_outcome;
    end
    // Leave the blind window once the §6 path and the RTL path agree.
    if (was_blind && shadow.agrees(f_state, f_just_done, f_nbits)) blind = 0;
  endfunction

  function void report_phase(uvm_phase phase);
    fcov_dump();
  endfunction

  // UVM calls this on every component before it ends a run early.
  function void pre_abort();
    fcov_dump();
  endfunction

  function void fcov_dump();
    real c_frame, c_wait, c_reset, c_hazard, c_cycle, c_out;
    string p = get_full_name();
    if (dumped) return;
    dumped = 1;
    c_cycle  = cg_cycle.get_inst_coverage();
    c_frame  = cg_frame.get_inst_coverage();
    c_out    = cg_out.get_inst_coverage();
    c_wait   = cg_wait.get_inst_coverage();
    c_reset  = cg_reset.get_inst_coverage();
    c_hazard = cg_hazard.get_inst_coverage();
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_cycle samples=%0d pct=%0.1f", p, n_cycle, c_cycle), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_frame samples=%0d pct=%0.1f", p, n_frame, c_frame), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_out samples=%0d pct=%0.1f", p, n_out, c_out), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_wait samples=%0d pct=%0.1f", p, n_wait, c_wait), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_reset samples=%0d pct=%0.1f", p, n_reset, c_reset), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV %s.cg_hazard samples=%0d pct=%0.1f", p, n_hazard, c_hazard), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("blind_windows=%0d (SRX-BUG-001 signature, waiver %s)", n_blind, waive_bug001 ? "on" : "off"), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("cg_frame=%0.1f%% cg_wait=%0.1f%% cg_reset=%0.1f%% cg_hazard=%0.1f%% cg_cycle=%0.1f%% cg_out=%0.1f%%",
              c_frame, c_wait, c_reset, c_hazard, c_cycle, c_out), UVM_NONE)
  endfunction
endclass
