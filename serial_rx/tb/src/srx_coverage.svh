// Functional coverage of the stimulus and of the observed outcome.
//
// Frames are delimited from the observed `in`/`reset` pins by a small private
// framer that follows the MAS §6 FSM (it does not use the reference model or
// any DUT signal). Frame validity is judged by the framer from the line
// (parity over data + parity bit, stop bit); `done` is taken from the pins.
// Each covergroup prints "FCOV <cg> samples=<n> pct=<p>" in report_phase, so
// a covergroup that was never sampled is visible (samples=0).
//
// Redundancy, on purpose: the framer re-derives the frame verdict and the
// done cycle independently of the scoreboard, so the illegal bins in
// cg_frame.cp_done and cg_cycle.cp_done_slot are a second, independent check
// of SRX-REQ-004..007 (a framer and a reference model written separately
// from the spec must both agree with the DUT). Nothing is shared with the
// scoreboard.
//
// SRX-BUG-001 under the waiver (D8): the framer always follows MAS §6 and
// never encodes the defect. At the defect's signature (a start bit right
// after a bad-parity frame with a good stop bit) the frame the DUT receives
// depends on whether the DUT has the defect, which only the outputs reveal.
// So the framer goes "blind": it keeps following §6 but samples nothing,
// while a shadow of the RTL path (STOP -> IDLE on a high stop bit, whatever
// the parity) runs beside it. As soon as both paths are in the same state,
// they predict the same future and sampling resumes. This is correct for
// both the defective and a fixed RTL (shown by the fix check in
// scripts/mutate.py); the frames inside the window are checked by the
// scoreboard and the assertions, and counted (blind_windows=).
//
// Comment convention: each coverpoint states the requirement, why its bins
// are the ones that matter, and what keeps it from being vacuous (the
// `iff`/sampling condition).
class srx_coverage extends uvm_subscriber #(srx_cycle_item);
  `uvm_component_utils(srx_coverage)

  // Frame outcome as judged from the line (MAS §6, §8.3).
  typedef enum {OUT_VALID, OUT_PARITY_ERR, OUT_STOP_ERR, OUT_BOTH_ERR, OUT_NONE} srx_outcome_e;
  // Where a reset lands (SRX-REQ-009). P_DONE is the IDLE cycle in which done
  // is high for the frame just received; STOP is split by the stop-bit value.
  typedef enum {P_IDLE, P_DONE, P_START, P_DATA, P_PARITY, P_STOP_HIGH, P_STOP_LOW, P_WAIT} srx_phase_e;
  // Line events right after an invalid frame (SRX-REQ-006/007, D6).
  typedef enum {H_PARITY_ERR_THEN_START, H_STOP_ERR_THEN_START} srx_hazard_e;
  // done observed after a frame, against the line's verdict (SRX-REQ-004..007).
  typedef enum {D_VALID_DONE, D_INVALID_NO_DONE, D_VALID_NO_DONE, D_INVALID_DONE} srx_done_check_e;
  // done in one cycle, against the framer's expected done slot (SRX-REQ-004).
  typedef enum {DS_DONE_IN_SLOT, DS_QUIET, DS_MISSING_IN_SLOT, DS_DONE_OUTSIDE_SLOT} srx_done_slot_e;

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
  int unsigned  reset_len;
  bit           in_reset;

  int unsigned  n_frame, n_wait, n_reset, n_hazard, n_cycle;
  // cg_cycle is sampled one cycle late: a hit illegal bin stops the run
  // ($stop), and this subscriber is called before the scoreboard, so the
  // delay lets the scoreboard print its diagnostic for that cycle first.
  bit             slot_pending;
  srx_done_slot_e slot_value;
  // +waive_SRX_BUG_001: go blind at the defect's signature (see header).
  bit           waive_bug001;
  bit           blind;            // sampling suspended until the paths agree
  bit           pending_sample;   // the frame in pending_outcome ended outside a blind window
  int unsigned  n_blind;
  // Shadow of the RTL path during a blind window.
  srx_state_e   sh_state;
  int unsigned  sh_nbits;
  bit           sh_par, sh_just_done;

  covergroup cg_frame with function sample(bit [7:0] s_data, srx_outcome_e s_out, srx_outcome_e s_prev,
                                           int unsigned s_gap, bit s_start_slot, srx_done_check_e s_done);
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
    // SRX-REQ-008: idle cycles between the previous frame's end and this
    // start bit (0 = back to back). Bins: 0 and 1 are the timing corners of
    // the FSM's return to IDLE; 2-4 and 5+ are ordinary and long gaps.
    cp_gap : coverpoint s_gap {
      bins back_to_back = {0};
      bins one          = {1};
      bins short_gap    = {[2:4]};
      bins long_gap     = {[5:$]};
    }
    // SRX-REQ-010: the line value during START is not examined. Bins: both
    // values, crossed with the outcome (x_slot_outcome) so a slot value that
    // changed the verdict would show as a missing or extra outcome.
    cp_start_slot : coverpoint s_start_slot {
      bins zero = {0};
      bins one  = {1};
    }
    // SRX-REQ-004..007: done after the frame agrees with the line's verdict.
    // A disagreement is also a scoreboard error; here it is an illegal bin
    // (independent check, see the header). Sampled in the cycle after each
    // frame's stop bit, when done must or must not appear.
    cp_done : coverpoint s_done {
      bins valid_done          = {D_VALID_DONE};
      bins invalid_no_done     = {D_INVALID_NO_DONE};
      illegal_bins valid_no_done = {D_VALID_NO_DONE};
      illegal_bins invalid_done  = {D_INVALID_DONE};
    }
    x_outcome_gap   : cross cp_outcome, cp_gap;
    x_class_outcome : cross cp_data_class, cp_outcome;
    x_slot_outcome  : cross cp_start_slot, cp_outcome;
    // Recovery after each kind of frame, at every spacing.
    x_prev_gap      : cross cp_prev, cp_gap;
    // Outcome transitions frame to frame.
    x_prev_outcome  : cross cp_prev, cp_outcome;
  endgroup

  // SRX-REQ-006/007/011: cycles spent in WAIT_STOP, by the cause.
  // After a bad-parity frame with a good stop bit, WAIT_STOP lasts one cycle
  // unless a 0 follows the stop bit; that case is the SRX-BUG-001 hazard
  // (cg_hazard), where under the waiver the framer is blind (see header) and
  // no wait is sampled. So the length is crossed with the stop-error causes
  // only (cp_stop_cause); a parity-error wait has its own bin.
  covergroup cg_wait with function sample(int unsigned s_len, srx_outcome_e s_cause);
    // Bins: 1 cycle (the stop error ends at once), 2-3 and 4-15 (short
    // breaks), 16+ (a line break). Sampled when WAIT_STOP exits, so every
    // sample is a completed wait.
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
    cp_stop_cause : coverpoint s_cause {
      bins stop_err = {OUT_STOP_ERR};
      bins both_err = {OUT_BOTH_ERR};
    }
    x_len_cause : cross cp_len, cp_stop_cause;
  endgroup

  // SRX-REQ-009: reset in every phase, of several lengths, released with the
  // line high (idle) or low (a start bit at release). Bins: the eight phases
  // of the framer (STOP split by the stop-bit value, plus the done cycle);
  // lengths 1, 2-3 and 4+; the line value in the first cycle after reset.
  // Sampled at reset release, so a reset is counted once, with its length.
  covergroup cg_reset with function sample(srx_phase_e s_phase, int unsigned s_len, bit s_line);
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
    cp_len : coverpoint s_len {
      bins one   = {1};
      bins two_3 = {[2:3]};
      bins long_reset = {[4:$]};
    }
    cp_release_line : coverpoint s_line {
      bins low  = {0};
      bins high = {1};
    }
    x_len_line : cross cp_len, cp_release_line;
    // A reset in every phase, released both with an idle line and straight
    // into a start bit: recovery from each state into each next event.
    x_phase_line : cross cp_phase, cp_release_line;
  endgroup

  // SRX-REQ-006/007 (D6): a start bit immediately after an invalid frame.
  // Bins: the two invalid-frame kinds whose exit timing differs (parity
  // error with a good stop bit, stop error). Sampled only on that event.
  covergroup cg_hazard with function sample(srx_hazard_e s_h);
    cp_hazard : coverpoint s_h {
      bins parity_err_then_start = {H_PARITY_ERR_THEN_START};
      bins stop_err_then_start   = {H_STOP_ERR_THEN_START};
    }
  endgroup

  // SRX-REQ-004 (MAS §5.4, done "for a single clock cycle on successful
  // reception"): every cycle, done against the framer's expected done slot
  // (the cycle after a valid stop bit). Bins: done in its slot, and quiet
  // cycles; done outside the slot (a spurious or late pulse, a second cycle)
  // and no done in the slot (a dropped frame) are illegal. Sampled every
  // non-reset cycle once the framer is synchronized, so it cannot be vacuous.
  covergroup cg_cycle with function sample(srx_done_slot_e s_slot);
    cp_done_slot : coverpoint s_slot {
      bins done_in_slot          = {DS_DONE_IN_SLOT};
      bins quiet                 = {DS_QUIET};
      illegal_bins missing       = {DS_MISSING_IN_SLOT};
      illegal_bins done_outside  = {DS_DONE_OUTSIDE_SLOT};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_cycle  = new();
    cg_frame  = new();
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

  // One edge of the RTL path (SRX-BUG-001: STOP with a high stop bit goes to
  // IDLE whatever the parity).
  function void sh_step(bit in);
    sh_just_done = 0;
    case (sh_state)
      S_IDLE:   if (!in) sh_state = S_START;
      S_START:  begin sh_state = S_DATA; sh_nbits = 0; sh_par = 0; end
      S_DATA:   begin sh_par ^= in; sh_nbits++; if (sh_nbits == 8) sh_state = S_PARITY; end
      S_PARITY: begin sh_par ^= in; sh_state = S_STOP; end
      S_STOP:   if (in) begin sh_state = S_IDLE; sh_just_done = sh_par; end
                else sh_state = S_WAIT_STOP;
      default:  if (in) sh_state = S_IDLE;
    endcase
  endfunction

  // Both paths in the same state: same frame position (DATA: same bit
  // count, so the same start bit) and the same done expectation.
  function bit paths_agree();
    return f_state == sh_state && f_just_done == sh_just_done &&
           (f_state != S_DATA || f_nbits == sh_nbits);
  endfunction

  function void write(srx_cycle_item t);
    srx_state_e s;
    bit was_just_done;
    bit was_blind;
    if (slot_pending) begin
      cg_cycle.sample(slot_value);
      n_cycle++;
      slot_pending = 0;
    end
    // A frame that ended at the previous edge: done appears now.
    if (pending_outcome) begin
      bit valid = (last_outcome == OUT_VALID);
      srx_done_check_e d = valid ? (t.done ? D_VALID_DONE : D_VALID_NO_DONE)
                                 : (t.done ? D_INVALID_DONE : D_INVALID_NO_DONE);
      if (pending_sample) begin
        cg_frame.sample(frame_data, last_outcome, prev_outcome, gap_before, start_slot, d);
        n_frame++;
      end
      prev_outcome = last_outcome;
      pending_outcome = 0;
    end
    // Reset: record the phase it hit and its length; sample at release.
    if (t.reset) begin
      if (!in_reset) begin
        reset_phase = phase_of(t.in);
        reset_len = 0;
      end
      in_reset = 1;
      reset_len++;
      f_state = S_IDLE; f_just_done = 0; f_wait_from_parity = 0;
      blind = 0;
      idle_run = 0; prev_outcome = OUT_NONE;
      return;
    end
    if (in_reset) begin
      if (f_valid) begin
        cg_reset.sample(reset_phase, reset_len, t.in);
        n_reset++;
      end
      f_valid = 1;
      in_reset = 0;
    end
    if (!f_valid) return;
    // Per-cycle done check: f_just_done marks this cycle as the done slot.
    if (!blind) begin
      slot_value = f_just_done ? (t.done ? DS_DONE_IN_SLOT : DS_MISSING_IN_SLOT)
                               : (t.done ? DS_DONE_OUTSIDE_SLOT : DS_QUIET);
      slot_pending = 1;
    end
    was_blind = blind;
    if (was_blind) sh_step(t.in);
    s = f_state;
    was_just_done = f_just_done;
    f_just_done = 0;
    case (s)
      S_IDLE: begin
        if (!t.in) begin
          gap_before = idle_run;
          f_state = S_START;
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
        if (f_wait_from_parity && wait_len == 1 && !t.in && !blind) begin
          cg_hazard.sample(H_PARITY_ERR_THEN_START);
          n_hazard++;
          if (waive_bug001) begin
            // SRX-BUG-001 signature: MAS §6 holds WAIT_STOP (this path);
            // the RTL takes this bit as a start bit (the shadow).
            blind = 1;
            n_blind++;
            sh_state = S_START;
            sh_just_done = 0;
          end
        end
        if (t.in) begin
          if (!blind) begin
            cg_wait.sample(wait_len, wait_cause);
            n_wait++;
          end
          f_state = S_IDLE;
          f_wait_from_parity = 0;
          idle_run = 0;
        end
      end
    endcase
    // A start bit in the first IDLE cycle after leaving WAIT_STOP on a stop
    // error: the next frame follows the recovering high bit with no gap.
    if (!blind && s == S_IDLE && !t.in && gap_before == 0 && !was_just_done &&
        (prev_outcome == OUT_STOP_ERR || prev_outcome == OUT_BOTH_ERR)) begin
      cg_hazard.sample(H_STOP_ERR_THEN_START);
      n_hazard++;
    end
    // Leave the blind window once the §6 path and the RTL path agree.
    if (was_blind && paths_agree()) blind = 0;
  endfunction

  function void report_phase(uvm_phase phase);
    real c_frame, c_wait, c_reset, c_hazard, c_cycle;
    c_cycle  = cg_cycle.get_inst_coverage();
    c_frame  = cg_frame.get_inst_coverage();
    c_wait   = cg_wait.get_inst_coverage();
    c_reset  = cg_reset.get_inst_coverage();
    c_hazard = cg_hazard.get_inst_coverage();
    `uvm_info("SRX_COV", $sformatf("FCOV cg_cycle samples=%0d pct=%0.1f", n_cycle, c_cycle), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV cg_frame samples=%0d pct=%0.1f", n_frame, c_frame), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV cg_wait samples=%0d pct=%0.1f", n_wait, c_wait), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV cg_reset samples=%0d pct=%0.1f", n_reset, c_reset), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("FCOV cg_hazard samples=%0d pct=%0.1f", n_hazard, c_hazard), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("blind_windows=%0d (SRX-BUG-001 signature, waiver on)", n_blind), UVM_NONE)
    `uvm_info("SRX_COV", $sformatf("cg_frame=%0.1f%% cg_wait=%0.1f%% cg_reset=%0.1f%% cg_hazard=%0.1f%%",
              c_frame, c_wait, c_reset, c_hazard), UVM_NONE)
  endfunction
endclass
