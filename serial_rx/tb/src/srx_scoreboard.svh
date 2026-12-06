// Scoreboard: every cycle, done must equal the model's prediction, and on a
// done cycle out_byte must equal the received byte (SRX-REQ-002..011).
// out_byte is not compared outside done cycles (D2: unspecified there).
//
// Known-defect handling (SRX-BUG-001, docs/bugs.md, decision D7). The model
// is the spec FSM and is never altered by the waiver. The defect's signature
// is: the model just took STOP -> WAIT_STOP on a bad-parity frame with a good
// stop bit (MAS §6), and the very next line bit is a start bit, which the
// spec's WAIT_STOP ignores but the RTL (already in IDLE) accepts.
//
// With +waive_SRX_BUG_001 the waiver is self-retiring: at the signature the
// scoreboard starts a second model, `alt`, that follows the RTL's behavior
// (IDLE before that bit, and again at every later signature on its own
// path, as the RTL does), and steps both. From then on each cycle is checked
// against both hypotheses:
//   - only `alt` matches the pins: the DUT showed the defect. Counted as
//     waived (SRX_WAIVED_BUG_001, waived_bug001=), and the spec model takes
//     the alt state so the rest of the run is still checked.
//   - only the spec model matches: the DUT followed MAS §6 here, so the
//     waiver was not needed (SRX_BUG001_NOT_SEEN, bug001_spec=). Once the RTL
//     is fixed this count replaces waived_bug001, which then stays 0.
//   - both match until the two models reach the same state (or a reset):
//     the outputs could not tell them apart (bug001_undecided=).
//   - neither matches: SRX_SB_MISMATCH against the spec model.
// Without the plusarg the spec model alone is used and any divergence fails.
class srx_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(srx_scoreboard)

  uvm_analysis_imp #(srx_cycle_item, srx_scoreboard) imp;
  srx_cfg       cfg;
  srx_ref_model model;           // MAS §6 FSM
  srx_ref_model alt;             // RTL-behavior hypothesis after the signature
  bit           alt_active;
  bit           checking;        // set once the first reset has been processed
  bit           waive_bug001;
  bit           bug001_window;   // the previous edge was a bad-parity STOP (spec model)
  bit           alt_window;      // the same, on the alt model's path

  bit [7:0]     rx_bytes[$];     // every byte received (done cycles), in order

  longint unsigned n_checked, n_done, n_mismatch, n_resets, n_bad_parity_stops;
  longint unsigned n_bug001_windows, n_waived_bug001, n_bug001_spec, n_bug001_undecided;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    imp = new("imp", this);
  endfunction

  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(srx_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("SRX_CFG", "no srx_cfg")
    model = srx_ref_model::type_id::create("model");
    alt   = srx_ref_model::type_id::create("alt");
    waive_bug001 = $test$plusargs("waive_SRX_BUG_001");
    if (waive_bug001)
      `uvm_warning("SRX_WAIVER", "known-defect waiver SRX-BUG-001 active at the compare (docs/bugs.md)")
  endfunction

  function bit outputs_match(srx_ref_model m, srx_cycle_item t);
    return t.done == m.exp_done && (!t.done || t.out_byte == m.exp_byte);
  endfunction

  function void write(srx_cycle_item t);
    // 1) Outputs seen at this edge were produced by the previous edge.
    if (checking) begin
      bit spec_ok = outputs_match(model, t);
      n_checked++;
      if (alt_active) begin
        bit alt_ok = outputs_match(alt, t);
        if (alt_ok && !spec_ok) begin
          n_waived_bug001++;
          `uvm_warning("SRX_WAIVED_BUG_001",
            $sformatf("%s | DUT accepted the start bit right after a bad-parity frame (MAS §6 holds WAIT_STOP): SRX-BUG-001, waived",
                      t.convert2string()))
          model.copy_state(alt);
          alt_active = 0;
          spec_ok = 1;
        end else if (spec_ok && !alt_ok) begin
          n_bug001_spec++;
          `uvm_info("SRX_BUG001_NOT_SEEN",
            $sformatf("cyc=%0d DUT followed MAS §6 after a bad-parity frame: SRX-BUG-001 not shown, waiver not needed here",
                      t.cycle), UVM_LOW)
          alt_active = 0;
        end else if (!spec_ok && !alt_ok) begin
          alt_active = 0;
        end
      end
      if (!spec_ok) begin
        n_mismatch++;
        `uvm_error("SRX_SB_MISMATCH",
          $sformatf("%s | expected done=%0b out_byte=%02h (model state %s)",
                    t.convert2string(), model.exp_done, model.exp_byte, model.state.name()))
      end
      if (t.done) begin
        n_done++;
        rx_bytes.push_back(t.out_byte);
      end
    end
    // 2) SRX-BUG-001 signature, before the models take this bit.
    if (bug001_window && !t.reset && !t.in && model.state == S_WAIT_STOP) begin
      n_bug001_windows++;
      if (waive_bug001 && !alt_active) begin
        alt.copy_state(model);
        alt.state = S_IDLE;
        alt_active = 1;
        alt_window = 0;
      end
    end
    // 3) Advance the models with the inputs the DUT samples at this edge.
    model.step(t.reset, t.in);
    if (alt_active) begin
      if (alt_window && !t.reset && !t.in && alt.state == S_WAIT_STOP) alt.state = S_IDLE;
      alt.step(t.reset, t.in);
      alt_window = alt.bad_parity_stop;
      if (t.reset || model.same_state(alt)) begin
        n_bug001_undecided++;
        alt_active = 0;
      end
    end
    bug001_window = model.bad_parity_stop;
    n_bad_parity_stops += model.bad_parity_stop;
    if (t.reset) begin
      n_resets++;
      checking = 1;
    end
  endfunction

  function void check_phase(uvm_phase phase);
    // End of test: the stimulus must have drained. A frame still in START,
    // DATA, PARITY or STOP was cut off, so its outcome was never checked.
    if (model.state inside {S_START, S_DATA, S_PARITY, S_STOP})
      `uvm_error("SRX_SB_DRAIN", $sformatf("test ended with a frame in flight (model state %s)", model.state.name()))
    // An SRX-BUG-001 window still open at the end could not be decided.
    if (alt_active) begin
      n_bug001_undecided++;
      alt_active = 0;
    end
    if (n_done < 64'(cfg.min_done_frames))
      `uvm_error("SRX_SB_NOCHECK",
        $sformatf("only %0d frames received, need >= %0d", n_done, cfg.min_done_frames))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("SRX_SB", $sformatf("checked=%0d done=%0d resets=%0d bad_parity_stops=%0d bug001_windows=%0d waived_bug001=%0d bug001_spec=%0d bug001_undecided=%0d mismatches=%0d",
              n_checked, n_done, n_resets, n_bad_parity_stops, n_bug001_windows, n_waived_bug001,
              n_bug001_spec, n_bug001_undecided, n_mismatch), UVM_NONE)
  endfunction
endclass
