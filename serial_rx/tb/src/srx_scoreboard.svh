// Scoreboard: every cycle, done must equal the model's prediction, and on a
// done cycle out_byte must equal the received byte (SRX-REQ-002..011).
// out_byte outside done cycles (D2, FD-4): the MAS draws it as don't-care
// there (§17 hatching, §5.2 "after successful reception"), but §7.1 says it is
// "latched when STOP bit is verified". The scoreboard counts every cycle in
// which out_byte moves away from the last byte delivered with done
// (out_byte_moves=, reported in every run). With +srx_strict_out_byte the
// §7.1 reading is enforced: each such move is an SRX_SB_OUT_BYTE error.
//
// Known defect SRX-BUG-001 (docs/bugs.md): nothing here adapts to it. The
// model is the MAS §6 FSM on every run, so on the supplied RTL a frame that
// starts right after a bad-parity frame (MAS §6 holds WAIT_STOP there) is an
// SRX_SB_MISMATCH. The regression's passing baseline is the reference-fixed
// RTL copy (scripts/fix_rtl.py); the supplied RTL must fail exactly where the
// defect shows (scripts/regress.sh). For the stimulus, the scoreboard counts
// the start bits that arrive while MAS §6 is in WAIT_STOP right after a
// bad-parity frame (start_in_wait=), the cases a test such as
// srx_invalid_b2b_test must create.
//
// Latency (FD-2, FD-5): the §6 FSM gives done 12 cycles after the start bit
// (a_latency). MAS §5.4, §9.2, §12.1 and §12.2 state 10. With
// +srx_strict_latency the spec-literal 10 is enforced: every done whose
// frame's start bit was not exactly 10 cycles earlier is an SRX_SB_LATENCY
// error. The regression runs it as a tracked expected failure, so the
// spec-literal reading stays visible until the spec owner rules.
class srx_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(srx_scoreboard)

  uvm_analysis_imp #(srx_cycle_item, srx_scoreboard) imp;
  srx_cfg       cfg;
  srx_ref_model model;           // MAS §6 FSM
  bit           checking;        // set once the first reset has been processed
  bit           bad_parity_window; // the previous edge was a bad-parity STOP (MAS §6 now in WAIT_STOP)

  bit [7:0]     rx_bytes[$];     // every byte received (done cycles), in order
  bit           strict_out_byte; // +srx_strict_out_byte: out_byte must hold between dones (§7.1)
  bit           strict_latency;  // +srx_strict_latency: done exactly 10 cycles after the start bit (§5.4)
  longint unsigned start_cycle;  // cycle of the current frame's start bit (spec model)
  bit [7:0]     last_byte;       // byte the model delivered with the last done
  bit           have_byte;

  longint unsigned n_checked, n_done, n_mismatch, n_resets, n_bad_parity_stops;
  longint unsigned n_start_in_wait;   // start bits right after a bad-parity frame (MAS §6: ignored in WAIT_STOP)
  longint unsigned n_out_byte_moves;
  longint unsigned n_ob_checked, n_ob_held, n_ob_shreg;   // out_byte between dones (D2)
  // After a rejected frame (STOP with stop bit 0 or bad parity) the shift
  // register holds that frame's 8 bits; §8.3/§13.3 "discarded" means not
  // delivered, and the MAS says nothing clears the register. Until the next
  // start bit, out_byte must be the delivered byte (§7.1) or those 8 bits.
  bit              rej_valid;
  bit [7:0]        rej_shreg;
  longint unsigned n_ob_rejected;

  // Bits of out_byte the shift-register reading defines: the top fbits.
  function bit shreg_match(srx_ref_model m, bit [7:0] ob);
    bit [7:0] mask = m.fbits == 0 ? 8'h00 : 8'hFF << (8 - m.fbits);
    return ((ob ^ m.shreg) & mask) == 0;
  endfunction
  bit [7:0]        delivered;    // byte delivered with the last done (§7.1 reading)
  longint unsigned n_done_period_min;   // done exactly 12 cycles after the previous one
  longint unsigned last_done_cycle;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    imp = new("imp", this);
  endfunction

  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(srx_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("SRX_CFG", "no srx_cfg")
    model = srx_ref_model::type_id::create("model");
    strict_out_byte = $test$plusargs("srx_strict_out_byte");
    strict_latency  = $test$plusargs("srx_strict_latency");
    model.strict_start = $test$plusargs("srx_strict_start");   // FD-6 alternative (srx_ref_model)
    model.strict_frame = $test$plusargs("srx_strict_frame");   // FD-1 alternative (srx_ref_model)
  endfunction

  function bit outputs_match(srx_ref_model m, srx_cycle_item t);
    return t.done == m.exp_done && (!t.done || t.out_byte == m.exp_byte);
  endfunction

  function void write(srx_cycle_item t);
    // 1) Outputs seen at this edge were produced by the previous edge.
    if (checking) begin
      bit spec_ok = outputs_match(model, t);
      n_checked++;
      if (!spec_ok) begin
        n_mismatch++;
        `uvm_error("SRX_SB_MISMATCH",
          $sformatf("%s | expected done=%0b out_byte=%02h (model state %s)",
                    t.convert2string(), model.exp_done, model.exp_byte, model.state.name()))
      end
      // D2: out_byte between done pulses, predicted from the spec on every
      // cycle once defined. The MAS gives two readings: §7.1 "out_byte
      // latched when STOP bit is verified" (it holds the delivered byte) and
      // §4/§4.2, whose block diagram drives out_byte from the shift register
      // that "forms the 8-bit output byte" (it shows the shift register, fed
      // LSB first during DATA, §7.1). Under the shift-register reading only
      // the bits shifted in the current frame are defined: the MAS does not
      // say whether the register is cleared at a start bit or at reset, so
      // the top fbits bits are compared and the rest are free. After a
      // rejected frame ("data is discarded", §8.3: not delivered) the
      // register still holds that frame's 8 bits until the next start bit,
      // so out_byte must be the delivered byte or those bits (rej_shreg);
      // after a reset with no byte delivered yet nothing is defined until
      // the next frame shifts. Either reading
      // is accepted by default; any other value is an error. Checked whenever
      // at least one bit of the current frame was shifted (fbits > 0), and in
      // the rejected-frame window once a byte was delivered.
      if (!t.done && !t.reset) begin
        srx_ref_model p = model;
        // A model with no bits shifted defines no shift-register value, so it
        // matches nothing (fbits == 0 is "skip", never "match").
        bit sr_ok   = p.fbits != 0 && shreg_match(p, t.out_byte);
        bit held_ok = have_byte && t.out_byte == delivered;
        // Rejected-frame window (model in WAIT_STOP or IDLE, nothing shifted
        // since): out_byte must be the delivered byte or the rejected frame's
        // 8 bits (rej_shreg), and nothing else.
        bit rej_win = rej_valid && p.fbits == 0 && p.state inside {S_WAIT_STOP, S_IDLE};
        if (rej_win && t.out_byte == rej_shreg) sr_ok = 1;
        if (p.fbits != 0 || (rej_win && have_byte)) begin
          n_ob_checked++;
          if (rej_win) n_ob_rejected++;
          if (held_ok) n_ob_held++;
          else if (sr_ok) n_ob_shreg++;
          else begin
            n_mismatch++;
            `uvm_error("SRX_SB_OUT_BYTE_VALUE",
              $sformatf("%s | out_byte is neither the byte delivered with the last done (%s, MAS §7.1) nor the shift register (top %0d bits of %02h, MAS §4.2/§7.1; model state %s%s)",
                        t.convert2string(), have_byte ? $sformatf("%02h", delivered) : "none since reset",
                        p.fbits, p.shreg, p.state.name(),
                        rej_win ? $sformatf("; rejected-frame window, rejected bits %02h", rej_shreg) : ""))
          end
        end
      end
      if (t.done) begin
        // The predicted byte, not the DUT's: a wrong done byte is reported
        // once above and cannot become the reference for the held check.
        delivered = model.exp_byte;
        if (n_done != 0 && t.cycle - last_done_cycle == 12) n_done_period_min++;
        if (strict_latency && t.cycle - start_cycle != 10)
          `uvm_error("SRX_SB_LATENCY",
            $sformatf("%s | done %0d cycles after the start bit; MAS §5.4/§9.2/§12.2 state 10 (+srx_strict_latency, FD-2)",
                      t.convert2string(), t.cycle - start_cycle))
        last_done_cycle = t.cycle;
        n_done++;
        rx_bytes.push_back(t.out_byte);
        last_byte = delivered;      // the model's byte (equal to out_byte, compared above)
        have_byte = 1;
      end else if (have_byte && !t.reset && t.out_byte != last_byte) begin
        // D2/FD-4 characterization: a cycle where out_byte is not the byte
        // the model delivered with the last done (the reference is the
        // model's, never the DUT's own earlier value).
        n_out_byte_moves++;
        if (strict_out_byte)
          `uvm_error("SRX_SB_OUT_BYTE",
            $sformatf("%s | out_byte left %02h, the byte delivered with the last done (MAS §7.1 'latched', +srx_strict_out_byte)",
                      t.convert2string(), last_byte))
      end
    end
    // 2) Stimulus count: a start bit while MAS §6 is in WAIT_STOP right after
    //    a bad-parity frame. MAS §6 ignores it (the frame is lost); a receiver
    //    with SRX-BUG-001 takes it as a start bit, so the compare above fails.
    if (bad_parity_window && !t.reset && !t.in && model.state == S_WAIT_STOP) n_start_in_wait++;
    // 3) Advance the model with the inputs the DUT samples at this edge.
    begin
      bit was_stop = !t.reset && model.state == S_STOP;
      if (!t.reset && model.state == S_IDLE && !t.in) start_cycle = t.cycle;
      model.step(t.reset, t.in);
      // Rejected-frame register: set when STOP goes to WAIT_STOP, cleared when
      // the next frame starts or at reset.
      if (t.reset || model.state inside {S_START, S_DATA}) rej_valid = 0;
      if (was_stop && model.state == S_WAIT_STOP) begin rej_valid = 1; rej_shreg = model.shreg; end
      n_bad_parity_stops += model.bad_parity_stop;
    end
    bad_parity_window = model.bad_parity_stop;
    if (t.reset) begin
      // A reset ends the delivered byte's lifetime (the receiver restarts,
      // §10.3), so the next out_byte value is not counted as a move.
      have_byte = 0;
      n_resets++;
      checking = 1;
    end
  endfunction

  function void check_phase(uvm_phase phase);
    // End of test: the stimulus must have drained. A frame still in START,
    // DATA, PARITY or STOP was cut off, so its outcome was never checked.
    if (model.state inside {S_START, S_DATA, S_PARITY, S_STOP})
      `uvm_error("SRX_SB_DRAIN", $sformatf("test ended with a frame in flight (model state %s)", model.state.name()))
    if (n_done < 64'(cfg.min_done_frames))
      `uvm_error("SRX_SB_NOCHECK",
        $sformatf("only %0d frames received, need >= %0d", n_done, cfg.min_done_frames))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("SRX_SB", $sformatf("checked=%0d done=%0d resets=%0d bad_parity_stops=%0d start_in_wait=%0d out_byte_moves=%0d out_byte_checked=%0d (held=%0d shreg=%0d rejected_window=%0d) done_period_min=%0d mismatches=%0d",
              n_checked, n_done, n_resets, n_bad_parity_stops, n_start_in_wait, n_out_byte_moves, n_ob_checked,
              n_ob_held, n_ob_shreg, n_ob_rejected, n_done_period_min, n_mismatch), UVM_NONE)
  endfunction
endclass
