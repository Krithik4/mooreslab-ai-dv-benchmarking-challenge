// Scoreboard: compares every observed cycle with the reference model.
// Checks gnt_w and gnt_id each non-reset cycle (ARB-REQ-001..008, 011).
// Outputs are not compared while rst is asserted (the MAS gives no output
// values during reset). On a cycle with no grant expected, gnt_id is
// compared with 0 (D6, from MAS §17 Scenario A); +wrr_d6_dontcare turns that
// one compare off, for use if the spec owner rules gnt_id a don't-care there.
// Compares use !==, so an X or Z on an output (4-state simulator) is a
// mismatch, not a silent pass.
class wrr_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(wrr_scoreboard)

  uvm_analysis_imp #(wrr_cycle_item, wrr_scoreboard) imp;
  wrr_cfg       cfg;
  wrr_ref_model model;
  bit           d6_dontcare;   // +wrr_d6_dontcare: gnt_id not compared on no-grant cycles

  longint unsigned n_checked, n_grants, n_consumed, n_refills, n_resets, n_mismatch;
  longint unsigned consumed_per_id[N];
  // After a divergence the model and the DUT no longer share state, so later
  // compares mostly restate the first one. The first MAX_REPORTED mismatches
  // are reported in full; the rest are counted, and report_phase raises one
  // more WRR_SB_MISMATCH error with their number and the first failing cycle.
  localparam int unsigned MAX_REPORTED = 10;
  string           first_mismatch;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    imp = new("imp", this);
  endfunction

  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(wrr_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("WRR_CFG", "no wrr_cfg")
    model = wrr_ref_model::type_id::create("model");
    d6_dontcare = $test$plusargs("wrr_d6_dontcare");
    if (d6_dontcare)
      `uvm_info("WRR_SB_MODE", "D6 don't-care (+wrr_d6_dontcare): gnt_id is not compared on cycles with no grant", UVM_NONE)
    // MAS §15: CREDIT_W must hold the largest refill value MAX_PRIO + 1.
    if (MAX_PRIO + 1 > (1 << CREDIT_W) - 1)
      `uvm_error("WRR_CFG", $sformatf("CREDIT_W=%0d cannot hold prio+1=%0d", CREDIT_W, MAX_PRIO + 1))
  endfunction

  function void write(wrr_cycle_item t);
    int unsigned idx;
    bit found;
    bit [N-1:0] exp_w;
    if (t.rst) begin
      model.reset();
      n_resets++;
      return;
    end
    if (!model.valid) return;   // before the first reset the state is unknown
    found = model.select(t.req, idx);
    exp_w = '0;
    if (found) exp_w[idx] = 1'b1;
    n_checked++;
    // gnt_id is compared on every cycle: the winner when there is a grant,
    // 0 when there is none (MAS §17 Scenario A shows gnt_id 0x0 with no
    // grant; testplan D6), unless +wrr_d6_dontcare.
    if (t.gnt_w !== exp_w ||
        ((found || !d6_dontcare) && t.gnt_id !== (found ? ID_BITS'(idx) : ID_BITS'(0)))) begin
      string msg = $sformatf("%s | expected gnt_w=%h gnt_id=%s (ptr=%0d %s)",
                  t.convert2string(), exp_w, found ? $sformatf("%0d", idx) : "0 (no grant)",
                  model.ptr, found ? $sformatf("credit[exp]=%0d", model.credit[idx]) : "no eligible requestor: refill");
      n_mismatch++;
      if (n_mismatch == 1) first_mismatch = t.convert2string();
      if (n_mismatch <= MAX_REPORTED) `uvm_error("WRR_SB_MISMATCH", msg)
    end
    if (found) begin
      n_grants++;
      if (t.ack) begin
        n_consumed++;
        consumed_per_id[idx]++;
      end
    end else begin
      n_refills++;
    end
    model.step(t.req, t.ack, t.prio_upt, 32'(t.prio_id), 32'(t.prio));
  endfunction

  function void check_phase(uvm_phase phase);
    if (n_checked < 64'(cfg.min_checked_cycles))
      `uvm_error("WRR_SB_NOCHECK",
        $sformatf("only %0d cycles compared, need >= %0d", n_checked, cfg.min_checked_cycles))
  endfunction

  function void report_phase(uvm_phase phase);
    string s = "";
    foreach (consumed_per_id[i]) if (consumed_per_id[i] != 0) s = {s, $sformatf(" %0d:%0d", i, consumed_per_id[i])};
    `uvm_info("WRR_SB", $sformatf("checked=%0d grants=%0d consumed=%0d refills=%0d resets=%0d mismatches=%0d",
              n_checked, n_grants, n_consumed, n_refills, n_resets, n_mismatch), UVM_NONE)
    if (n_mismatch > MAX_REPORTED)
      `uvm_error("WRR_SB_MISMATCH", $sformatf("%0d further mismatches not printed (first divergence: %s)",
                 n_mismatch - MAX_REPORTED, first_mismatch))
    `uvm_info("WRR_SB", {"consumed grants per id:", s}, UVM_LOW)
  endfunction
endclass
