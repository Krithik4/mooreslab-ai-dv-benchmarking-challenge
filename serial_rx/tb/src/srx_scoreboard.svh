// Scoreboard: every cycle, done must equal the model's prediction, and on a
// done cycle out_byte must equal the received byte (SRX-REQ-002..009).
// out_byte is not compared outside done cycles (D3: unspecified there).
class srx_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(srx_scoreboard)

  uvm_analysis_imp #(srx_cycle_item, srx_scoreboard) imp;
  srx_cfg       cfg;
  srx_ref_model model;
  bit           checking;   // set once the first reset has been processed

  longint unsigned n_checked, n_done, n_mismatch, n_resets;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    imp = new("imp", this);
  endfunction

  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(srx_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("SRX_CFG", "no srx_cfg")
    model = srx_ref_model::type_id::create("model");
    model.waive_bug001 = $test$plusargs("waive_SRX_BUG_001");
    if (model.waive_bug001)
      `uvm_warning("SRX_WAIVER", "known-defect waiver SRX-BUG-001 active (docs/bugs.md)")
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
    // 2) Advance the model with the inputs the DUT samples at this edge.
    model.step(t.reset, t.in);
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
    `uvm_info("SRX_SB", $sformatf("checked=%0d done=%0d resets=%0d mismatches=%0d",
              n_checked, n_done, n_resets, n_mismatch), UVM_NONE)
  endfunction
endclass
