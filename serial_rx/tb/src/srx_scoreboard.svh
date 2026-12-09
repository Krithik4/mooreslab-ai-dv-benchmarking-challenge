// Scoreboard: every cycle, done must equal the model's prediction, and on a
// done cycle out_byte must equal the received byte (SRX-REQ-002..011).
// out_byte outside done cycles (D2, FD-4): the MAS draws it as don't-care
// there (§17 hatching, §5.2 "after successful reception"), but §7.1 says it is
// "latched when STOP bit is verified". The scoreboard counts every cycle in
// which out_byte moves away from the last byte delivered with done
// (out_byte_moves=, reported in every run). With +srx_strict_out_byte the
// §7.1 reading is enforced: each such move is an SRX_SB_OUT_BYTE error.
//
// Bad-parity frame with a good stop bit (D7): the model follows the MAS §6
// diagram, STOP -> WAIT_STOP, and discards the byte. The RTL returns to IDLE
// (SRX-BUG-001), so a start bit right after such a frame is received when
// the MAS says it is not. bp_restart= counts those cases (the only ones in
// which the outputs differ). Under +waive_SRX_BUG_001 the model takes the
// RTL's edge for this case only; the regression applies the waiver to the
// tests that send bad-parity frames, and runs srx_parity_b2b_test without
// it as the bug's tracked expected failure.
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
  srx_ref_model model;           // MAS §6 FSM (D7; the STOP edge of SRX-BUG-001 only under its waiver)
  bit           checking;        // set once the first reset has been processed
  bit           bp_window;       // the previous edge was a bad-parity STOP with a good stop bit

  bit [7:0]     rx_bytes[$];     // every byte received (done cycles), in order
  bit           strict_out_byte; // +srx_strict_out_byte: out_byte must hold between dones (§7.1)
  bit           strict_latency;  // +srx_strict_latency: done exactly 10 cycles after the start bit (§5.4)
  longint unsigned start_cycle;  // cycle of the current frame's start bit (spec model)
  bit [7:0]     last_byte;       // byte delivered with the last done
  bit           have_byte;

  longint unsigned n_checked, n_done, n_mismatch, n_resets, n_bad_parity_stops;
  longint unsigned n_bp_restart;      // start bit right after a bad-parity frame (SRX-BUG-001)
  longint unsigned n_frames_ended, n_model_valid;   // STOP decisions, valid ones (coverage cross-check)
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
    model.strict_start     = $test$plusargs("srx_strict_start");       // FD-6 alternative (srx_ref_model)
    model.strict_wait_stop = !$test$plusargs("waive_SRX_BUG_001");   // SRX-BUG-001 waiver (srx_ref_model)
    if (!model.strict_wait_stop)
      `uvm_warning("SRX_WAIVED_BUG_001", "waiver active: a bad-parity frame may end in IDLE (the RTL edge) instead of WAIT_STOP (MAS §6); count: bad_parity_stops= in the summary")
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
        bit sr_ok   = shreg_match(model, t.out_byte);
        bit held_ok = have_byte && t.out_byte == delivered;
        // Rejected-frame window (model in WAIT_STOP or IDLE, nothing shifted
        // since): the rejected frame's register is the shift-register value.
        bit rej_win = rej_valid && model.fbits == 0 && model.state inside {S_WAIT_STOP, S_IDLE};
        if (rej_win && t.out_byte == rej_shreg) sr_ok = 1;
        if (model.fbits != 0 || (rej_win && have_byte)) begin
          n_ob_checked++;
          if (rej_win) n_ob_rejected++;
          if (held_ok) n_ob_held++;
          else if (sr_ok) n_ob_shreg++;
          else begin
            n_mismatch++;
            `uvm_error("SRX_SB_OUT_BYTE_VALUE",
              $sformatf("%s | out_byte is neither the byte delivered with the last done (%s, MAS §7.1) nor the shift register (top %0d bits of %02h, MAS §4.2/§7.1; model state %s)",
                        t.convert2string(), have_byte ? $sformatf("%02h", delivered) : "none since reset",
                        model.fbits, model.shreg, model.state.name()))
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
        last_byte = t.out_byte;
        have_byte = 1;
      end else if (have_byte && !t.reset && t.out_byte != last_byte) begin
        // D2/FD-4 characterization: out_byte left the delivered byte.
        n_out_byte_moves++;
        if (strict_out_byte)
          `uvm_error("SRX_SB_OUT_BYTE",
            $sformatf("%s | out_byte left %02h, the byte delivered with the last done (MAS §7.1 'latched', +srx_strict_out_byte)",
                      t.convert2string(), last_byte))
        last_byte = t.out_byte;
      end
    end
    // 2) A start bit right after a bad-parity frame (SRX-BUG-001), counted.
    if (bp_window && !t.reset && !t.in) n_bp_restart++;
    // 3) Advance the model with the inputs the DUT samples at this edge.
    if (!t.reset && model.state == S_IDLE && !t.in) start_cycle = t.cycle;
    begin
      bit was_stop = !t.reset && model.state == S_STOP;
      model.step(t.reset, t.in);
      if (was_stop) begin n_frames_ended++; n_model_valid += model.exp_done; end
      if (t.reset || model.state inside {S_START, S_DATA}) rej_valid = 0;
      // A rejected frame (no done): its bits stay in the register until the
      // next start bit, whether the model waits in WAIT_STOP or is in IDLE.
      if (was_stop && !model.exp_done) begin rej_valid = 1; rej_shreg = model.shreg; end
    end
    bp_window = model.bad_parity_stop;
    n_bad_parity_stops += model.bad_parity_stop;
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
    `uvm_info("SRX_SB", $sformatf("checked=%0d done=%0d resets=%0d bad_parity_stops=%0d bp_restart=%0d out_byte_moves=%0d out_byte_checked=%0d (held=%0d shreg=%0d rejected_window=%0d) done_period_min=%0d mismatches=%0d",
              n_checked, n_done, n_resets, n_bad_parity_stops, n_bp_restart, n_out_byte_moves, n_ob_checked, n_ob_held, n_ob_shreg, n_ob_rejected, n_done_period_min, n_mismatch), UVM_NONE)
  endfunction
endclass
