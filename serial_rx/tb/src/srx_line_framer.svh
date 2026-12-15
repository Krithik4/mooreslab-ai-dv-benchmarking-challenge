// Line framer of the frame monitor (srx_frame_monitor.svh), which owns the
// only instance and publishes its results as transactions; no coverage
// collector calls it. It classifies what the pins showed; it predicts no
// DUT output and judges nothing.
//
// Frames are delimited from the observed `in`/`reset` pins by following the
// MAS §6 FSM with the frame timing of DEC-1 (D0 in the START cycle; a
// START slot instead under +srx_rtl_frame, srx_types.svh). It does not use the reference model or any DUT signal (coverage
// stays independent of both); frame validity is judged from the line (parity
// over data + parity bit, stop bit), and `done`/`out_byte` are taken from the
// pins. It never decides pass/fail.
//
// out_byte between done pulses (SRX-REQ-014/015, DEC-2): on each non-done
// cycle after a done it records what the out_byte pin showed: the byte the
// done pin last carried (§7.1, OB_HELD), the line bits shifted in the current
// frame (OB_SHREG: the top f_fbits bits), after a rejected frame and before
// the next start bit that frame's bits (OB_REJECTED), or none of them
// (OB_OTHER). Under DEC-2 only OB_HELD is allowed; the scoreboard judges the
// same cycles (SRX_SB_OUT_BYTE), and this is the coverage-side record, from
// the pins.
//
// Timing: observe(t) first applies the item seen before t, then stores t. So
// every event below describes the previous cycle, whichever collector calls
// first, and each step happens exactly once (step_no counts them). The one-
// cycle delay lets the scoreboard, which is called after the collectors for
// the same item, print its diagnostic before an illegal coverage bin stops the
// run. flush() applies the last stored item at the end of the run, so the
// final cycle is sampled too.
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
  // done observed after a frame, against the line's verdict (SRX-REQ-004..007).
  typedef enum {D_VALID_DONE, D_INVALID_NO_DONE, D_VALID_NO_DONE, D_INVALID_DONE} srx_done_check_e;
  // out_byte on a non-done cycle against the MAS readings (SRX-REQ-014/015).
  typedef enum {OB_HELD, OB_SHREG, OB_REJECTED, OB_OTHER} srx_ob_reading_e;
  // Where that cycle lies: in or after a frame whose bits define the shift
  // register (W_FRAME), or in the rejected-frame window (W_REJECTED).
  typedef enum {W_FRAME, W_REJECTED} srx_ob_window_e;

  // ------------------------------------------------ events of the last step
  int unsigned     step_no;           // steps applied so far
  bit              ev_cycle;          // a cycle to sample (after the first reset)
  bit              ev_cyc_done, ev_cyc_prev_done, ev_cyc_reset;
  bit              ev_frame;          // a frame ended at the edge before this cycle
  bit [7:0]        ev_data;
  srx_outcome_e    ev_outcome, ev_prev, ev_after;
  int unsigned     ev_gap;
  bit              ev_start_slot;
  srx_done_check_e ev_done;
  bit [7:0]        ev_out_byte;       // out_byte in the cycle after the stop bit
  bit              ev_wait;           // WAIT_STOP exited
  int unsigned     ev_wait_len;
  srx_outcome_e    ev_wait_cause;
  bit              ev_wait_done;      // done was high in a cycle of that WAIT_STOP interval
  bit              ev_reset;          // a reset was released (power-on reset excluded)
  srx_phase_e      ev_reset_phase;
  int unsigned     ev_reset_len, ev_reset_nbits;
  bit              ev_reset_line;
  srx_reset_line_e ev_reset_during;
  srx_outcome_e    ev_reset_wcause;
  bit              ev_hazard;
  srx_hazard_e     ev_hazard_kind;
  bit              ev_ob;             // out_byte compared on a non-done cycle
  srx_ob_reading_e ev_ob_reading;
  srx_ob_window_e  ev_ob_window;
  int unsigned     ev_ob_fbits;       // line bits shifted in this frame (0 in the rejected window)

  // ------------------------------------------------------ framer state
  srx_state_e   f_state;
  bit           f_valid;          // a reset has been seen
  int unsigned  f_nbits;
  bit [7:0]     f_shreg;
  bit           f_par;            // XOR of data + parity bits (1 = odd = valid)
  bit           f_wait_from_parity;   // WAIT_STOP entered from a bad-parity, good-stop frame
  bit           f_just_done;      // this cycle is the done cycle of a valid frame
  int unsigned  idle_run, gap_before, wait_len;
  bit           wait_done;
  bit           start_slot;
  srx_outcome_e prev_outcome = OUT_NONE, last_outcome = OUT_NONE, wait_cause = OUT_NONE;
  bit [7:0]     frame_data;
  bit           pending_outcome;  // frame just ended: judged with next cycle's done
  srx_outcome_e after_hazard = OUT_NONE, last_after_hazard = OUT_NONE;
  srx_phase_e   reset_phase;
  int unsigned  reset_nbits, reset_len;
  srx_outcome_e reset_wcause = OUT_NONE;
  bit           in_reset, reset_saw0, reset_saw1;
  bit           last_done;
  // out_byte readings: the byte the done pin carried last (cleared by reset),
  // the line bits shifted in the current frame, the rejected frame's bits.
  bit           have_byte;
  bit [7:0]     delivered;
  int unsigned  f_fbits;          // 0..8; 0 after a start bit, a rejection or a reset
  bit           rej_valid;        // rejected-frame window open
  bit [7:0]     rej_bits;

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
    // A frame that ended at the previous edge: done appears now.
    if (pending_outcome) begin
      bit valid = (last_outcome == OUT_VALID);
      ev_frame = 1;
      ev_data = frame_data; ev_outcome = last_outcome; ev_prev = prev_outcome;
      ev_gap = gap_before; ev_start_slot = start_slot; ev_after = last_after_hazard;
      ev_done = valid ? (t.done ? D_VALID_DONE : D_VALID_NO_DONE)
                      : (t.done ? D_INVALID_DONE : D_INVALID_NO_DONE);
      ev_out_byte = t.out_byte;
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
      have_byte = 0; f_fbits = 0; rej_valid = 0;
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
    // out_byte in this cycle shows the framer state before this item's line
    // bit is applied (outputs are registered).
    if (t.done) begin
      delivered = t.out_byte;
      have_byte = 1;
    end else begin
      bit [7:0] mask = f_fbits == 0 ? 8'h00 : 8'hFF << (8 - f_fbits);
      bit sr   = f_fbits != 0 && ((t.out_byte ^ f_shreg) & mask) == 0;
      bit held = have_byte && t.out_byte == delivered;
      bit rwin = rej_valid && f_fbits == 0 && f_state inside {S_IDLE, S_WAIT_STOP};
      // Only after a delivered byte: before it (after a reset) the MAS gives
      // out_byte no value (DEC-2).
      if (have_byte && (f_fbits != 0 || rwin)) begin
        ev_ob = 1;
        ev_ob_fbits  = f_fbits;
        ev_ob_window = rwin ? W_REJECTED : W_FRAME;
        ev_ob_reading = held ? OB_HELD :
                        (rwin && t.out_byte == rej_bits) ? OB_REJECTED :
                        sr ? OB_SHREG : OB_OTHER;
      end
    end
    s = f_state;
    was_just_done = f_just_done;
    f_just_done = 0;
    case (s)
      S_IDLE: begin
        if (!t.in) begin
          gap_before = idle_run;
          f_state = S_START;
          f_fbits = 0;
          rej_valid = 0;
          after_hazard = OUT_NONE;   // set below if this start bit is a hazard
        end else idle_run++;
      end
      S_START: begin
        // DEC-1: the START cycle carries D0. +srx_rtl_frame: a START slot
        // the receiver does not examine. start_slot records the line value
        // in this cycle either way.
        start_slot = t.in;
        f_nbits = 0; f_par = 0;
        if (!srx_rtl_frame()) begin
          f_shreg = {t.in, f_shreg[7:1]};
          f_par ^= t.in;
          f_nbits++;
          if (f_fbits < 8) f_fbits++;
        end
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
          rej_valid = 1;
          rej_bits  = f_shreg;
          f_fbits   = 0;
          wait_cause = last_outcome;
          wait_len = 0;
          wait_done = 0;
        end
      end
      default: begin   // S_WAIT_STOP
        wait_len++;
        if (t.done) wait_done = 1;
        if (f_wait_from_parity && wait_len == 1 && !t.in) begin
          // MAS §6 holds WAIT_STOP and ignores this 0 (SRX-BUG-001 would take
          // it as a start bit).
          ev_hazard = 1; ev_hazard_kind = H_PARITY_ERR_THEN_START;
        end
        if (t.in) begin
          ev_wait = 1; ev_wait_len = wait_len; ev_wait_cause = wait_cause; ev_wait_done = wait_done;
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
