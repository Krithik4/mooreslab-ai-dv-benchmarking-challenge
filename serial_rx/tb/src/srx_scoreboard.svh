// Scoreboard: every cycle, done must equal the model's prediction, and on a
// done cycle out_byte must equal the received byte (SRX-REQ-002..011).
//
// Readings (srx_types.svh; testplan DEC-1, DEC-2). By default the scoreboard
// checks the MAS I/O statements:
//   - frame timing (DEC-1): the model samples D0 in the START cycle, and
//     every done must be raised exactly 10 cycles after the edge that
//     sampled its frame's start bit (MAS §5.4, §9.2, §12.2), so it is seen
//     at the 11th edge (SRX_SB_LATENCY); back-to-back done pulses are one
//     11-bit frame apart;
//   - out_byte (DEC-2): latched when the stop bit is verified and held
//     between done pulses (MAS §7.1, §5.2). On every non-done cycle out_byte
//     must equal the byte the model delivered with the last done
//     (SRX_SB_OUT_BYTE). After a reset, until the first done, the MAS gives
//     no value (the reset value is unspecified), so out_byte must only stay
//     at the value it shows after the reset (a stability anchor, never a
//     reference for any byte check).
//
// The model is the MAS §6 FSM on every run (nothing adapts to a known bug):
// on the supplied RTL the receptions differ wherever SRX-BUG-001, -002 or -003
// shows. The regression's passing baseline is the reference-fixed RTL copy
// (scripts/fix_rtl.py). For the stimulus, the scoreboard counts the start
// bits that arrive while MAS §6 is in WAIT_STOP right after a bad-parity
// frame (start_in_wait=), the cases srx_parity_b2b_test must create.
class srx_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(srx_scoreboard)

  uvm_analysis_imp #(srx_cycle_item, srx_scoreboard) imp;
  srx_cfg       cfg;
  srx_ref_model model;           // MAS §6 FSM
  bit           checking;        // set once the first reset has been processed
  bit           bad_parity_window; // the previous edge was a bad-parity STOP (MAS §6 now in WAIT_STOP)

  bit [7:0]     rx_bytes[$];     // every byte received (done cycles), in order
  localparam int unsigned LATENCY = 11; // start-bit sample to the edge done is seen at (DEC-1:
                                        // raised 10 cycles after it); also the frame length
  longint unsigned start_cycle;  // cycle of the current frame's start bit (spec model)
  bit [7:0]     delivered;       // byte the model delivered with the last done
  bit           have_byte;       // a done since the last reset
  bit [7:0]     anchor;          // out_byte after a reset, before the first done
  bit           have_anchor;

  longint unsigned n_checked, n_done, n_mismatch, n_resets, n_bad_parity_stops;
  longint unsigned n_start_in_wait;   // start bits right after a bad-parity frame (MAS §6: ignored in WAIT_STOP)
  longint unsigned n_ob_checked, n_ob_held, n_ob_anchor;
  longint unsigned n_latency_ok;
  longint unsigned n_done_period_min;   // done exactly one frame after the previous one
  longint unsigned last_done_cycle;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    imp = new("imp", this);
  endfunction

  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(srx_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("SRX_CFG", "no srx_cfg")
    model = srx_ref_model::type_id::create("model");
  endfunction

  function bit outputs_match(srx_ref_model m, srx_cycle_item t);
    return t.done == m.exp_done && (!t.done || t.out_byte == m.exp_byte);
  endfunction

  // out_byte on a non-done cycle (SRX-REQ-014/015).
  function void check_out_byte(srx_cycle_item t);
    if (!have_byte) begin
      // No byte delivered since the reset: the MAS gives no value, so
      // out_byte must only stay where the reset left it.
      if (!have_anchor) begin anchor = t.out_byte; have_anchor = 1; return; end
      n_ob_checked++;
      if (t.out_byte == anchor) begin n_ob_anchor++; return; end
      n_mismatch++;
      `uvm_error("SRX_SB_OUT_BYTE",
        $sformatf("%s | out_byte left %02h, its value after the reset, with no byte delivered (MAS §7.1: out_byte changes only when a stop bit is verified)",
                  t.convert2string(), anchor))
      return;
    end
    n_ob_checked++;
    if (t.out_byte == delivered) begin n_ob_held++; return; end
    n_mismatch++;
    `uvm_error("SRX_SB_OUT_BYTE",
      $sformatf("%s | out_byte is not %02h, the byte delivered with the last done (MAS §7.1 'out_byte latched when STOP bit is verified'; model state %s)",
                t.convert2string(), delivered, model.state.name()))
  endfunction

  function void write(srx_cycle_item t);
    // 1) Outputs seen at this edge were produced by the previous edge.
    if (checking) begin
      n_checked++;
      if (!outputs_match(model, t)) begin
        n_mismatch++;
        `uvm_error("SRX_SB_MISMATCH",
          $sformatf("%s | expected done=%0b out_byte=%02h (model state %s)",
                    t.convert2string(), model.exp_done, model.exp_byte, model.state.name()))
      end
      if (!t.done && !t.reset) check_out_byte(t);
      if (t.done) begin
        // The predicted byte, not the DUT's: a wrong done byte is reported
        // once above and cannot become the reference for the hold check.
        if (n_done != 0 && t.cycle - last_done_cycle == LATENCY) n_done_period_min++;
        if (t.cycle - start_cycle == LATENCY) n_latency_ok++;
        else
          `uvm_error("SRX_SB_LATENCY",
            $sformatf("%s | done seen %0d edges after the start-bit sample; expected %0d (raised 10 cycles after it: MAS §5.4/§9.2/§12.2, DEC-1)",
                      t.convert2string(), t.cycle - start_cycle, LATENCY))
        last_done_cycle = t.cycle;
        n_done++;
        rx_bytes.push_back(t.out_byte);
        delivered = model.exp_byte;
        have_byte = 1;
      end
    end
    // 2) Stimulus count: a start bit while MAS §6 is in WAIT_STOP right after
    //    a bad-parity frame. MAS §6 ignores it (the frame is lost); a receiver
    //    with SRX-BUG-001 takes it as a start bit, so the compare above fails.
    if (bad_parity_window && !t.reset && !t.in && model.state == S_WAIT_STOP) n_start_in_wait++;
    // 3) Advance the model with the inputs the DUT samples at this edge.
    if (!t.reset && model.state == S_IDLE && !t.in) start_cycle = t.cycle;
    model.step(t.reset, t.in);
    n_bad_parity_stops += model.bad_parity_stop;
    bad_parity_window = model.bad_parity_stop;
    if (t.reset) begin
      // A reset ends the delivered byte's lifetime (the receiver restarts,
      // §10.3); the value after it is the new anchor.
      have_byte = 0;
      have_anchor = 0;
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
    `uvm_info("SRX_SB", $sformatf("checked=%0d done=%0d latency_ok=%0d resets=%0d bad_parity_stops=%0d start_in_wait=%0d out_byte_checked=%0d (held=%0d after_reset=%0d) done_period_min=%0d mismatches=%0d",
              n_checked, n_done, n_latency_ok, n_resets, n_bad_parity_stops, n_start_in_wait, n_ob_checked,
              n_ob_held, n_ob_anchor, n_done_period_min, n_mismatch), UVM_NONE)
  endfunction
endclass
