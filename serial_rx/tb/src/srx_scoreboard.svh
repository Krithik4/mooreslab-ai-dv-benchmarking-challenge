// Scoreboard: every cycle, done must equal the model's prediction, and on a
// done cycle out_byte must equal the received byte (SRX-REQ-002..011).
// out_byte is not compared outside done cycles (D2: unspecified there).
//
// Known-defect handling (SRX-BUG-001, docs/bugs.md, decision D7). The model
// is the spec FSM and is never altered by the waiver. With
// +waive_SRX_BUG_001, the compare recognizes the defect's signature and
// resynchronizes: the model just took STOP -> WAIT_STOP on a bad-parity frame
// with a good stop bit (MAS §6), and the very next line bit is a start bit,
// which the spec's WAIT_STOP ignores but the RTL (already in IDLE) accepts.
// Only then is the model moved to IDLE before that bit is applied. Every such
// event is reported (SRX_WAIVED_BUG_001) and counted (waived_bug001= in the
// summary line). If the next bit is high, spec and RTL agree again and
// nothing is waived. Without the plusarg the divergence fails the run.
class srx_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(srx_scoreboard)

  uvm_analysis_imp #(srx_cycle_item, srx_scoreboard) imp;
  srx_cfg       cfg;
  srx_ref_model model;
  bit           checking;        // set once the first reset has been processed
  bit           waive_bug001;
  bit           bug001_window;   // the previous edge was a bad-parity STOP

  longint unsigned n_checked, n_done, n_mismatch, n_resets, n_waived_bug001, n_bad_parity_stops;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    imp = new("imp", this);
  endfunction

  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(srx_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("SRX_CFG", "no srx_cfg")
    model = srx_ref_model::type_id::create("model");
    waive_bug001 = $test$plusargs("waive_SRX_BUG_001");
    if (waive_bug001)
      `uvm_warning("SRX_WAIVER", "known-defect waiver SRX-BUG-001 active at the compare (docs/bugs.md)")
  endfunction

  function void write(srx_cycle_item t);
    // 1) Outputs seen at this edge were produced by the previous edge.
    if (checking) begin
      n_checked++;
      if (t.done != model.exp_done || (t.done && t.out_byte != model.exp_byte)) begin
        n_mismatch++;
        `uvm_error("SRX_SB_MISMATCH",
          $sformatf("%s | expected done=%0b out_byte=%02h (model state %s)",
                    t.convert2string(), model.exp_done, model.exp_byte, model.state.name()))
      end
      if (t.done) n_done++;
    end
    // 2) SRX-BUG-001 signature check, before the model takes this bit.
    if (bug001_window && !t.reset && !t.in && model.state == S_WAIT_STOP && waive_bug001) begin
      n_waived_bug001++;
      `uvm_warning("SRX_WAIVED_BUG_001",
        $sformatf("cyc=%0d start bit right after a bad-parity frame: spec holds WAIT_STOP, RTL accepts it; model resynchronized to IDLE (waived)",
                  t.cycle))
      model.state = S_IDLE;
    end
    // 3) Advance the model with the inputs the DUT samples at this edge.
    model.step(t.reset, t.in);
    bug001_window = model.bad_parity_stop;
    n_bad_parity_stops += model.bad_parity_stop;
    if (t.reset) begin
      n_resets++;
      checking = 1;
    end
  endfunction

  function void check_phase(uvm_phase phase);
    if (n_done < 64'(cfg.min_done_frames))
      `uvm_error("SRX_SB_NOCHECK",
        $sformatf("only %0d frames received, need >= %0d", n_done, cfg.min_done_frames))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("SRX_SB", $sformatf("checked=%0d done=%0d resets=%0d bad_parity_stops=%0d waived_bug001=%0d mismatches=%0d",
              n_checked, n_done, n_resets, n_bad_parity_stops, n_waived_bug001, n_mismatch), UVM_NONE)
  endfunction
endclass
