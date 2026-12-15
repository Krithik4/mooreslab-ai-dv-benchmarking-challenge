// Line framer of the frame monitor (srx_frame_monitor.svh), which owns the
// only instance and publishes its results as transactions; no coverage
// collector calls it. It classifies what the pins showed; it predicts no
// DUT output and judges nothing.
//
// Frames are delimited from the observed `in`/`reset` pins by following the
// MAS §6 FSM with the frame timing of DEC-1 (D0 in the START cycle). It does
// not use the reference model or any DUT-internal signal; a frame's outcome
// (valid, parity error, stop error, both) is what the line carried (parity
// over data + parity bit, stop bit). The DUT's outputs are only recorded as
// observed: the done pin each cycle, out_byte on a done cycle, and whether
// out_byte kept its previous value on a non-done cycle. Nothing here compares
// an output with an expected value; that is the scoreboard's and the
// assertions' job.
//
// Timing: observe(t) first applies the item seen before t, then stores t. So
// every event below describes the previous cycle, whichever collector calls
// first, and each step happens exactly once (step_no counts them). The one-
// cycle delay means a cycle is sampled after the scoreboard has checked it.
// flush() applies the last stored item at the end of the run, so the final
// cycle is sampled too.
//
// Known defect SRX-BUG-001: the framer follows MAS §6 on every run and never
// adapts to the DUT. On the supplied RTL the frame the DUT receives after a
// bad-parity frame can differ from the line's §6 frame; those runs fail at the
// scoreboard and assertions, and coverage is closed on the reference-fixed
// RTL (docs/testplan.md, "Known defect handling").

class srx_line_framer;
  // Frame outcome as judged from the line (MAS §6, §8.3).
  typedef enum {OUT_VALID, OUT_PARITY_ERR, OUT_STOP_ERR, OUT_BOTH_ERR, OUT_NONE} srx_outcome_e;
  // Where a reset lands (SRX-REQ-009). P_DONE is the IDLE cycle in which done
  // is high for the frame just received; STOP is split by the stop-bit value.
  typedef enum {P_IDLE, P_DONE, P_START, P_DATA, P_PARITY, P_STOP_HIGH, P_STOP_LOW, P_WAIT} srx_phase_e;
  // Line events right after an invalid frame (SRX-REQ-006/007, D6).
  typedef enum {H_PARITY_ERR_THEN_START, H_STOP_ERR_THEN_START, H_BOTH_ERR_THEN_START} srx_hazard_e;
  // Line value over all cycles of one reset (SRX-REQ-009, MAS §10.3).
  typedef enum {RL_STEADY_HIGH, RL_STEADY_LOW, RL_TOGGLED} srx_reset_line_e;

  // ------------------------------------------------ events of the last step
  int unsigned     step_no;           // steps applied so far
  bit              ev_cycle;          // a cycle to sample (after the first reset)
  bit              ev_cyc_done, ev_cyc_prev_done, ev_cyc_reset;
  bit [7:0]        ev_cyc_out_byte;   // out_byte pin this cycle
  bit              ev_frame;          // a frame ended at the edge before this cycle
  bit [7:0]        ev_data;
  srx_outcome_e    ev_outcome, ev_prev, ev_after;
  int unsigned     ev_gap;
  bit              ev_d0;             // line value in the START cycle (D0, DEC-1)
  bit              ev_wait;           // WAIT_STOP exited
  int unsigned     ev_wait_len;
  srx_outcome_e    ev_wait_cause;
  bit              ev_reset;          // a reset was released (power-on reset excluded)
  srx_phase_e      ev_reset_phase;
  int unsigned     ev_reset_len, ev_reset_nbits;
  bit              ev_reset_line;
  srx_reset_line_e ev_reset_during;
  srx_outcome_e    ev_reset_wcause;
  bit              ev_hazard;
  srx_hazard_e     ev_hazard_kind;
  bit              ev_ob;             // out_byte kept its previous value on a non-done
                                      // cycle after a done (SRX-REQ-014/015)
  srx_phase_e      ev_ob_phase;       // where that cycle lies in the line's frame
  int unsigned     ev_ob_fbits;       // line bits received in the current frame (0..8)

  // ------------------------------------------------------ framer state
  srx_state_e   f_state;
  bit           f_valid;          // a reset has been seen
  int unsigned  f_nbits;
  bit [7:0]     f_shreg;
  bit           f_par;            // XOR of data + parity bits (1 = odd = valid)
  bit           f_wait_from_parity;   // WAIT_STOP entered from a bad-parity, good-stop frame
  bit           f_just_done;      // this cycle is the done cycle of a valid frame
  int unsigned  idle_run, gap_before, wait_len;
  bit           d0;
  srx_outcome_e prev_outcome = OUT_NONE, last_outcome = OUT_NONE, wait_cause = OUT_NONE;
  bit [7:0]     frame_data;
  bit           pending_outcome;  // frame just ended: judged with next cycle's done
  srx_outcome_e after_hazard = OUT_NONE, last_after_hazard = OUT_NONE;
  srx_phase_e   reset_phase;
  int unsigned  reset_nbits, reset_len;
  srx_outcome_e reset_wcause = OUT_NONE;
  bit           in_reset, reset_saw0, reset_saw1;
  bit           last_done;
  bit           have_byte;        // the done pin has pulsed since the last reset
  bit [7:0]     last_ob;          // out_byte pin in the previous cycle
  int unsigned  f_fbits;          // line bits received in this frame, 0..8

  srx_cycle_item held;            // stored item, applied at the next observe/flush

  // Returns 1 when a new step was applied (the caller then samples the ev_*).
  function bit observe(srx_cycle_item t);
    bit stepped = 0;
    if (held != null && held != t) begin
      apply(held);
      stepped = 1;
    end
    held = t;
    return stepped;
  endfunction

  // Apply the stored item (end of run). Idempotent.
  function void flush();
    if (held == null) return;
    apply(held);
    held = null;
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

  local function void apply(srx_cycle_item t);
    srx_state_e s;
    bit was_just_done, prev_done;
    step_no++;
    ev_cycle = 0; ev_frame = 0; ev_wait = 0; ev_reset = 0; ev_hazard = 0; ev_ob = 0;
    prev_done = last_done;
    last_done = t.done;
    ev_cyc_out_byte = t.out_byte;
    // A frame that ended at the previous edge (its stop bit).
    if (pending_outcome) begin
      ev_frame = 1;
      ev_data = frame_data; ev_outcome = last_outcome; ev_prev = prev_outcome;
      ev_gap = gap_before; ev_d0 = d0; ev_after = last_after_hazard;
      prev_outcome = last_outcome;
      pending_outcome = 0;
    end
    // Reset: record the phase it hit and its length; report at release.
    if (t.reset) begin
      if (f_valid) begin
        ev_cycle = 1; ev_cyc_done = t.done; ev_cyc_prev_done = prev_done; ev_cyc_reset = 1;
      end
      if (!in_reset) begin
        reset_phase  = phase_of(t.in);
        reset_nbits  = f_nbits;       // data bits already shifted (P_DATA)
        reset_wcause = wait_cause;    // why the framer waits (P_WAIT)
        reset_len = 0;
        reset_saw0 = 0; reset_saw1 = 0;
      end
      if (t.in) reset_saw1 = 1; else reset_saw0 = 1;
      in_reset = 1;
      reset_len++;
      f_state = S_IDLE; f_just_done = 0; f_wait_from_parity = 0;
      idle_run = 0; prev_outcome = OUT_NONE; after_hazard = OUT_NONE;
      have_byte = 0; f_fbits = 0;
      last_ob = t.out_byte;
      return;
    end
    if (in_reset) begin
      if (f_valid) begin
        ev_reset = 1;
        ev_reset_phase = reset_phase; ev_reset_len = reset_len; ev_reset_line = t.in;
        ev_reset_during = (reset_saw0 && reset_saw1) ? RL_TOGGLED : reset_saw1 ? RL_STEADY_HIGH : RL_STEADY_LOW;
        ev_reset_nbits = reset_nbits; ev_reset_wcause = reset_wcause;
      end
      f_valid = 1;
      in_reset = 0;
    end
    if (!f_valid) return;
    ev_cycle = 1; ev_cyc_done = t.done; ev_cyc_prev_done = prev_done; ev_cyc_reset = 0;
    // out_byte on a non-done cycle after a done pulse: recorded only when it
    // kept its previous value, with the frame phase of this cycle (the framer
    // state before this item's line bit is applied; outputs are registered).
    if (t.done) have_byte = 1;
    else if (have_byte && t.out_byte == last_ob) begin
      ev_ob = 1;
      ev_ob_phase = phase_of(t.in);
      ev_ob_fbits = f_fbits;
    end
    last_ob = t.out_byte;
    s = f_state;
    was_just_done = f_just_done;
    f_just_done = 0;
    case (s)
      S_IDLE: begin
        if (!t.in) begin
          gap_before = idle_run;
          f_state = S_START;
          f_fbits = 0;
          after_hazard = OUT_NONE;   // set below if this start bit is a hazard
        end else idle_run++;
      end
      S_START: begin
        // DEC-1: the START cycle carries D0.
        d0 = t.in;
        f_shreg = {t.in, f_shreg[7:1]};
        f_par = t.in;
        f_nbits = 1;
        f_fbits = 1;
        f_state = S_DATA;
      end
      S_DATA: begin
        f_shreg = {t.in, f_shreg[7:1]};
        f_par ^= t.in;
        f_nbits++;
        if (f_fbits < 8) f_fbits++;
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
        idle_run = 0;
        if (last_outcome == OUT_VALID) begin
          f_state = S_IDLE;
          f_just_done = 1;
        end else begin
          f_state = S_WAIT_STOP;
          f_wait_from_parity = t.in;
          f_fbits   = 0;
          wait_cause = last_outcome;
          wait_len = 0;
        end
      end
      default: begin   // S_WAIT_STOP
        wait_len++;
        if (f_wait_from_parity && wait_len == 1 && !t.in) begin
          // MAS §6 holds WAIT_STOP and ignores this 0 (SRX-BUG-001 would take
          // it as a start bit).
          ev_hazard = 1; ev_hazard_kind = H_PARITY_ERR_THEN_START;
        end
        if (t.in) begin
          ev_wait = 1; ev_wait_len = wait_len; ev_wait_cause = wait_cause;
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
      ev_hazard = 1;
      ev_hazard_kind = (prev_outcome == OUT_STOP_ERR) ? H_STOP_ERR_THEN_START : H_BOTH_ERR_THEN_START;
      after_hazard = prev_outcome;
    end
  endfunction
endclass
